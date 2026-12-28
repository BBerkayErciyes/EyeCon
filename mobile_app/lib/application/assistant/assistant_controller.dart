import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/background_providers.dart';
import '../../app/providers/device_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../domain/entities/operating_mode.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/resilience_providers.dart';
import '../../domain/entities/failure.dart';
import '../../app/providers/pipeline_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../settings/user_settings_controller.dart';
import '../device/stream_rate_controller.dart';
import '../status/device_status_controller.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/tts_port.dart';
import '../../app/providers/metrics_providers.dart';
import '../metrics/run_metrics.dart';
import '../pipeline/obstacle_report.dart';
import '../../app/providers/device_ui_providers.dart'
    show deviceJoinFailureStreakProvider;
import 'assistant_state.dart';
import 'connection_announcer.dart';
import 'reconnect_guidance.dart';
import '../../domain/localization/app_language.dart';

/// Tüm sistemi ayağa kaldıran orkestratör: TTS sağlık kontrolü, pipeline,
/// reporter ve sinyal kaynağı (senaryo motoru ya da WebSocket sunucusu).
///
/// TTS sorunu başlatmayı engellemez (titreşim hâlâ değerlidir) ama durumda
/// `issues` olarak yüzeye çıkar; arayüz bunu kullanıcıya göstermelidir.
class AssistantController extends Notifier<AssistantState> {
  StreamSubscription<ObstacleReport>? _reportSubscription;
  StreamSubscription<PipelineFailure>? _failureSubscription;

  /// Consecutive failed frames; a run of [_unavailableAfter] marks the detector
  /// unavailable, the next good frame recovers it.
  int _failedInARow = 0;
  static const int _unavailableAfter = 3;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  StreamSubscription<int>? _guidanceSubscription;
  StreamSubscription<({Announcement announcement, DateTime at})>?
  _speechSubscription;

  /// Her çalışmada artar; eski çalışmanın `finished` sinyali yenisini durdurmasın.
  int _runId = 0;
  DateTime _startedAt = DateTime.now();
  RunMetrics _metrics = RunMetrics();

  bool _speechEnabled = false;
  int _detectLogged = 0;

  /// When connection sentences are spoken (never-connected watch).
  late final ConnectionAnnouncer _announcer = ConnectionAnnouncer(
    say: _say,
    clock: () => ref.read(diagnosticsClockProvider)(),
    onUnreachable: () => state = state.copyWith(glassesUnreachable: true),
    unreachableText: () => glassesUnreachableText(
      manualWifiJoin: ref.read(manualGlassesWifiJoinProvider),
    ),
  );

  /// Voice guidance while the glasses cannot be reached (device environment). The
  /// first sentence also counts as "the user was told" for the never-connected
  /// watch, so the two never speak back to back.
  late final ReconnectGuidance _guidance = ReconnectGuidance(
    say: _say,
    onFirstSentence: _announcer.markTold,
  );

  /// The link was lost since it last connected in this run.
  bool _linkDropped = false;

  /// Senaryo bittiğinde son anonsun bitmesi için beklenecek en uzun süre.
  static const Duration _drainTimeout = Duration(seconds: 5);

  @override
  AssistantState build() {
    ref.onDispose(_cancelSubscriptions);

    return const AssistantState();
  }

  Future<void> start() async {
    final phase = state.phase;

    if (phase == AssistantPhase.starting ||
        phase == AssistantPhase.running ||
        phase == AssistantPhase.stopping) {
      return;
    }

    state = const AssistantState(phase: AssistantPhase.starting);

    try {
      // Kayıtlı model profili ve çözünürlük, bağımlı sağlayıcılar kurulmadan önce.
      await ref.read(userSettingsControllerProvider.notifier).load();

      // Model profili bu çalıştırma için SABİTLENİR (güç moduna göre otomatikse
      // burada çözülür); mod/pil sonradan değişse de çalışan model değişmez.
      _latchModelProfile();

      final status = await ref.read(ttsProvider).checkStatus();
      final issues = [..._issuesFor(status)];
      final reporter = ref.read(failureReporterProvider);

      _failedInARow = 0;

      if (ref.read(persistenceDegradedProvider)) {
        issues.add(AssistantIssue.persistenceUnavailable);
        reporter.report(FailureComponent.database, FailureKind.fatalStartup);
      }
      final connection = ref.read(deviceConnectionProvider);
      final pipeline = ref.read(obstaclePipelineProvider);
      final queue = ref.read(announcementQueueProvider);
      final source = ref.read(signalSourceProvider);

      _speechEnabled = status == TtsStatus.ready;

      // Ekran kapalıyken çalışma: izinler (sesli açıklamayla), sonra ön plan
      // servisi. Başlat'a basılmış olması servisin güvenle başlatılabildiği
      // "ön plan" anıdır.
      await ref
          .read(backgroundPermissionCoordinatorProvider)
          .ensure(speak: _speechEnabled);
      final serviceStarted = await ref.read(backgroundServiceProvider).start();

      _warnIfServiceFailed(serviceStarted);
      _metrics = RunMetrics();
      _startedAt = DateTime.now();
      _detectLogged = 0;
      queue.resetCounters();

      final log = ref.read(metricsLogProvider);

      log('[METRICS] TTS durumu: ${status.name}');
      log('[DETECT] model: ${_modelTag()}');
      log('[DETECT] eşikler: ${ref.read(activePolicyProvider).describe()}');

      // Model yükleme ve ısınma, sinyal kaynağı başlamadan (sistem boştayken)
      // yapılır; ilk gerçek kare ısınma maliyetini ödemez.
      final modelWatch = Stopwatch()..start();

      try {
        await ref.read(objectDetectorProvider).initialize();

        log(
          '[METRICS] model yükleme+ısınma: '
          '${modelWatch.elapsedMilliseconds} ms',
        );
      } catch (error) {
        issues.add(AssistantIssue.visionModelUnavailable);
        reporter.report(
          FailureComponent.detector,
          FailureKind.componentUnavailable,
        );
        log('[METRICS] model hazırlanamadı: $error');
      }

      ref.read(obstacleReporterProvider).start();
      pipeline.start();

      _reportSubscription = pipeline.reports.listen((report) {
        _metrics.addReport(report);

        if (report.kind == ReportKind.vision) {
          _failedInARow = 0;
          reporter.recovered(FailureComponent.detector);
          state = state.copyWith(lastReport: report);
          _logDetect(report);
        }
      });
      _failureSubscription = pipeline.failures.listen((_) {
        _failedInARow++;
        reporter.report(
          FailureComponent.detector,
          _failedInARow >= _unavailableAfter
              ? FailureKind.componentUnavailable
              : FailureKind.recoverable,
        );
      });
      _speechSubscription = queue.started.listen(
        (event) => _metrics.addSpeech(event.announcement, event.at),
      );
      _connectionSubscription = connection.states.listen(_onConnection);
      _guidanceSubscription = ref
          .read(deviceJoinFailureStreakProvider)
          ?.listen(_guidance.onJoinFailureStreak);

      // Kaynak başlamadan dinlemeye geçilir; ilk düğme/SOS olayı kaçmasın.
      await _startInteraction();

      await source.start();

      final runId = ++_runId;

      unawaited(source.finished.then((_) => _onSourceFinished(runId)));

      state = AssistantState(
        phase: AssistantPhase.running,
        issues: issues,
        connection: connection.state,
      );
      _logLifecycle('basladi');

      _linkDropped = false;
      _watchFirstConnection(connection);

      _say(
        'system:ready',
        _readyText(connection),
        AnnouncementPriority.normal,
        interruptible: true,
      );
    } catch (error) {
      await _shutdown();
      _logLifecycle('durdu neden=error');

      state = AssistantState(
        phase: AssistantPhase.failed,
        errorMessage: tr(
          'EyeCon başlatılamadı: $error',
          'EyeCon could not start: $error',
        ),
      );
    }
  }

  Future<void> stop() => _stop(AssistantStopReason.user);

  /// Kaynak (ör. senaryo) bitince son anonsu bekler, sonra `stopped`a geçer.
  Future<void> _onSourceFinished(int runId) async {
    if (runId != _runId || !state.isRunning) return;

    await ref
        .read(announcementQueueProvider)
        .whenIdle
        .timeout(_drainTimeout, onTimeout: () {});

    if (runId != _runId || !state.isRunning) return;

    await _stop(AssistantStopReason.sourceFinished);
  }

  Future<void> _stop(AssistantStopReason reason) async {
    final phase = state.phase;

    if (phase != AssistantPhase.running && phase != AssistantPhase.failed) {
      return;
    }

    state = state.copyWith(phase: AssistantPhase.stopping);

    // Stopping from `failed` means the run had already ended with an error.
    _logLifecycle(
      'durdu neden=${phase == AssistantPhase.failed ? 'error' : reason.name}',
    );

    if (phase == AssistantPhase.running) _logMetrics();

    await _shutdown();

    state = AssistantState(
      phase: AssistantPhase.stopped,
      stopReason: reason,
      lastReport: state.lastReport,
    );
  }

  /// One developer-log line per lifecycle change; fixed words only (no event
  /// log, no speech, no user-visible text).
  void _logLifecycle(String what) =>
      ref.read(metricsLogProvider)('[ASSISTANT] $what');

  void _logMetrics() {
    final pipeline = ref.read(obstaclePipelineProvider);
    final reporter = ref.read(obstacleReporterProvider);
    final queue = ref.read(announcementQueueProvider);
    final log = ref.read(metricsLogProvider);

    final lines = _metrics.format(
      model: _modelTag(),
      thresholds: ref.read(activePolicyProvider).describe(),
      source: ref.read(signalSourceProvider).label,
      elapsed: DateTime.now().difference(_startedAt),
      counters: RunCounters(
        framesOffered: pipeline.slot.offered,
        framesProcessed: pipeline.processedFrames,
        framesOverwritten: pipeline.slot.overwritten,
        framesStale: pipeline.slot.stale,
        framesFailed: pipeline.failedFrames,
        hapticSent: reporter.hapticSent,
        hapticFailed: reporter.hapticFailures,
        announcementsSuppressed: queue.suppressedByCooldown,
        announcementsStale: queue.droppedStale,
      ),
    );

    lines.forEach(log);
  }

  List<AssistantIssue> _issuesFor(TtsStatus status) {
    switch (status) {
      case TtsStatus.ready:
        return const [];
      case TtsStatus.engineMissing:
        return const [AssistantIssue.ttsEngineMissing];
      case TtsStatus.languageMissing:
        return const [AssistantIssue.ttsLanguageMissing];
      case TtsStatus.unavailable:
        return const [AssistantIssue.ttsUnavailable];
    }
  }

  /// Kare başına tek `[DETECT]` satırı: ham aday sayısı, gösterilen (overlay
  /// eşiği üstü) ve anons katmanlarına göre sayılar, en yüksek aday ve etkin
  /// eşikler. Sonuçlar farklı eşiklerle karşılaştırılabilsin diye her satırda
  /// kısa eşik özeti vardır.
  void _logDetect(ObstacleReport report) {
    final policy = ref.read(activePolicyProvider);
    final raw = report.detections;
    final shown = raw
        .where((d) => d.confidence >= policy.overlayMinConfidence)
        .length;
    final medium = raw
        .where((d) => d.confidence >= policy.mediumConfidence)
        .length;
    final high = raw
        .where((d) => d.confidence >= policy.highFor(d.className))
        .length;
    final top = raw.isEmpty
        ? '-'
        : (raw.toList()..sort((a, b) => b.confidence.compareTo(a.confidence)))
              .take(3)
              .map((d) => '${d.className}@${d.confidence.toStringAsFixed(2)}')
              .join(',');

    _detectLogged++;

    ref.read(metricsLogProvider)(
      '[DETECT] #${report.frameSequence ?? _detectLogged} ham=${raw.length} '
      'overlay=$shown >=medium=$medium >=high=$high '
      'engel=${report.obstacles.length} en-yüksek=$top | '
      'v=${ref.read(activeModelNameProvider)} '
      'ov=${policy.overlayMinConfidence.toStringAsFixed(2)} '
      'med=${policy.mediumConfidence.toStringAsFixed(2)} '
      'hi=${policy.highConfidence.toStringAsFixed(2)} '
      'ölçek=${ref.read(activeConfidenceScaleProvider).toStringAsFixed(2)}',
    );
  }

  /// Etkin model dosyası ve güven ölçeği: `yolo26n_int8 (ölçek 1.00, kapalı)`.
  String _modelTag() {
    final scale = ref.read(activeConfidenceScaleProvider);
    final enabled = ref.read(confidenceScaleEnabledProvider);

    final settings = ref.read(userSettingsControllerProvider);
    final profile = ref.read(modelProfileProvider);
    final how = settings.modelProfileAuto
        ? 'otomatik: mod=${(settings.lastUserMode ?? OperatingMode.home).name}'
              '${ref.read(profileOverrideProvider) == ModeOverride.lowBattery ? ' düşük-pil' : ''}'
        : 'elle';

    return '${ref.read(activeModelNameProvider)} '
        '(profil ${profile.name} [$how], '
        'dosya: ${ref.read(activeModelPathProvider)}, '
        'güven ölçeği ${scale.toStringAsFixed(2)}, ${enabled ? 'AÇIK' : 'kapalı'})';
  }

  /// Gözlük modu: ön plan servisi başlatılamadıysa (ör. Android 12+ kısıtı) bir
  /// kez söyler ve günlüğe yazar. Servisi olmayan platformlarda sessizdir.
  void _warnIfServiceFailed(bool serviceStarted) {
    if (serviceStarted ||
        ref.read(appEnvironmentProvider) != AppEnvironment.device ||
        !ref.read(backgroundServiceSupportedProvider)) {
      return;
    }

    ref.read(metricsLogProvider)('[BACKGROUND] ön plan servisi başlatılamadı');
    _say(
      'system:background_failed',
      tr(
        'Arka plan servisi başlatılamadı. Ekran kapanınca bağlantı kopabilir.',
        'The background service could not start. The connection may drop when the screen turns off.',
      ),
      AnnouncementPriority.high,
    );
  }

  /// Device environment: "ready" must not suggest the glasses are connected
  /// when they are not (yet). Phone and mock keep the plain sentence.
  String _readyText(DeviceConnectionPort connection) {
    final waitingForGlasses =
        ref.read(appEnvironmentProvider) == AppEnvironment.device &&
        connection.state != DeviceConnectionState.connected;

    return waitingForGlasses
        ? tr(
            'EyeCon başlatıldı. Gözlüğe bağlanılıyor.',
            'EyeCon started. Connecting to the glasses.',
          )
        : tr('EyeCon hazır.', 'EyeCon is ready.');
  }

  /// Device environment only: the glasses must reach `connected` in time.
  void _watchFirstConnection(DeviceConnectionPort connection) {
    if (ref.read(appEnvironmentProvider) != AppEnvironment.device ||
        connection.state == DeviceConnectionState.connected) {
      return;
    }

    _announcer.watch(
      () =>
          state.isRunning &&
          ref.read(deviceConnectionProvider).state ==
              DeviceConnectionState.listening,
    );
  }

  void _onConnection(DeviceConnectionState connection) {
    final previous = state.connection;

    state = state.copyWith(
      connection: connection,
      // Any state other than "still listening" ends the unreachable notice.
      glassesUnreachable: connection == DeviceConnectionState.listening
          ? null
          : false,
    );

    if (!state.isRunning) return;

    final logger = ref.read(eventLoggerProvider);

    switch (connection) {
      case DeviceConnectionState.connected:
        final announce = _announcer.onConnected();
        final reconnected = _linkDropped;

        _linkDropped = false;

        logger.log(EventType.connect);

        if (announce) {
          _say(
            'system:connected',
            reconnected ? kGlassesReconnectedText : kGlassesFirstConnectedText,
            AnnouncementPriority.high,
            interruptible: true,
          );
        }
      case DeviceConnectionState.listening:
        // "Yeniden dene" ağ hatasından çıkışı: kopma değildir.
        if (previous == DeviceConnectionState.networkFailed) {
          _announcer.rewatch();
          return;
        }

        if (previous == DeviceConnectionState.incompatible) {
          _announcer.rewatch();
        }

        _linkDropped = true;
        logger.log(EventType.disconnect, severity: EventSeverity.warning);

        if (_announcer.onDropped() == DropVerdict.normal) {
          _say(
            'system:disconnected',
            glassesWarningOff(
                  ref.read(appEnvironmentProvider),
                  ref.read(modePortProvider).state,
                )
                ? kGlassesLostHomeText
                : kGlassesLostText,
            AnnouncementPriority.critical,
          );
        }
      case DeviceConnectionState.incompatible:
        _announcer.markTold();

        // Sürüm uyuşmazlığı yeniden denemeyle düzelmez: kullanıcı bilgilendirilir.
        logger.log(EventType.handshakeFail, severity: EventSeverity.critical);
        _say(
          'system:incompatible',
          tr(
            'Gözlük yazılımı bu uygulamayla uyumlu değil. Uygulamayı veya '
                'gözlük yazılımını güncelleyin.',
            'The glasses software does not work with this app. Update the app or the glasses software.',
          ),
          AnnouncementPriority.critical,
        );
      case DeviceConnectionState.networkFailed:
        // Otomatik deneme durdu. Aynı hata döneminde (yeniden dene ya da başarılı
        // katılmaya kadar) tekrar söylenmez.
        if (previous == DeviceConnectionState.networkFailed) return;

        _announcer.markTold();
        logger.log(
          EventType.disconnect,
          severity: EventSeverity.critical,
          payload: const {'reason': 'network'},
        );
        _say(
          'system:network_failed',
          tr(
            'Gözlük ağına katılınamadı. Gözlükte bir düğmeye basın; gözlüğün '
                'açık olduğunu ve Wi-Fi parolasını kontrol edin.',
            'Could not join the glasses network. Press a button on the glasses, and check that they are on and the Wi-Fi password is correct.',
          ),
          AnnouncementPriority.critical,
        );
    }
  }

  /// Spoken even with the announcements turned off.
  static const _linkLostKeys = {
    'system:disconnected',
    'system:network_failed',
    'system:unreachable',
    'system:unstable',
  };

  void _say(
    String key,
    String text,
    AnnouncementPriority priority, {
    bool interruptible = false,
  }) {
    if (!_speechEnabled) return;

    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: key,
            text: text,
            priority: priority,
            interruptible: interruptible,
            always: _linkLostKeys.contains(key),
          ),
        );
  }

  /// Mod simülasyonu, mod bildirimi, düğme eylemleri ve SOS.
  Future<void> _startInteraction() async {
    ref.read(modePortProvider).start();
    await ref.read(modeObserverProvider).start();
    ref.read(buttonActionControllerProvider).start();
    ref.read(sosControllerProvider).start();
    ref.read(deviceStatusControllerProvider.notifier).start();
    ref.read(streamRateControllerProvider)?.start();
    ref.read(protocolErrorMonitorProvider)?.start();
  }

  Future<void> _stopInteraction() async {
    try {
      await ref.read(protocolErrorMonitorProvider)?.stop();
      await ref.read(streamRateControllerProvider)?.stop();
      await ref.read(deviceStatusControllerProvider.notifier).stop();
      await ref.read(sosControllerProvider).stop();
      await ref.read(buttonActionControllerProvider).stop();
      await ref.read(modeObserverProvider).stop();
      await ref.read(modePortProvider).stop();
    } catch (_) {
      // Kapatma sırasında hata temizliği durdurmamalı.
    }

    try {
      await ref.read(backgroundServiceProvider).stop();
    } catch (_) {
      // Servis kapatılamazsa uygulama kapanırken sistem temizler.
    }
  }

  Future<void> _shutdown() async {
    _cancelSubscriptions();
    await _stopInteraction();

    try {
      await ref.read(signalSourceProvider).stop();
    } catch (_) {
      // Kapatma sırasında kaynak hatası temizliği durdurmamalı.
    }

    await ref.read(announcementQueueProvider).clear();

    // Pipeline ve reporter tek kullanımlıktır; yeni başlatma yenilerini kurar.
    ref.invalidate(obstacleReporterProvider);
    ref.invalidate(obstaclePipelineProvider);

    // Profil kilidi kalkar: boşta profil yeniden ayar/moddan çözülür.
    ref.read(modelProfileLatchProvider.notifier).state = null;
    ref.read(modelVariantLatchProvider.notifier).state = null;
  }

  void _latchModelProfile() {
    ref.read(profileOverrideProvider.notifier).state = ref
        .read(modePortProvider)
        .state
        .overrideKind;
    ref.read(modelProfileLatchProvider.notifier).state = ref.read(
      resolvedModelProfileProvider,
    );
    ref.read(modelVariantLatchProvider.notifier).state = (
      file: ref.read(userSettingsControllerProvider).modelVariant,
    );
  }

  void _cancelSubscriptions() {
    final report = _reportSubscription;
    final failure = _failureSubscription;
    final connection = _connectionSubscription;
    final speech = _speechSubscription;
    final guidance = _guidanceSubscription;

    _announcer.reset();
    _guidance.reset();
    _guidanceSubscription = null;
    _reportSubscription = null;
    _failureSubscription = null;
    _connectionSubscription = null;
    _speechSubscription = null;

    // İptalin tamamlanmasını beklemek gerekmez; sonuç kullanılmıyor.
    unawaited(report?.cancel());
    unawaited(failure?.cancel());
    unawaited(connection?.cancel());
    unawaited(speech?.cancel());
    unawaited(guidance?.cancel());
  }
}

final assistantControllerProvider =
    NotifierProvider<AssistantController, AssistantState>(
      AssistantController.new,
    );
