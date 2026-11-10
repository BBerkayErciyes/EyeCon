import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/resilience_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/pipeline/obstacle_report.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/resilience/failure_reporter.dart';
import '../../domain/entities/failure.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
import '../widgets/activity_cards.dart';
import '../widgets/big_button.dart';
import 'settings_page.dart';
import '../widgets/developer_panel.dart';
import '../widgets/device_status_card.dart';
import '../widgets/device_extras.dart';
import '../widgets/live_vision_panel.dart';
import '../widgets/manual_start_section.dart';
import '../widgets/screens_section.dart';
import '../widgets/sos_status_card.dart';

enum _HomeStatus {
  idle,
  starting,
  running,
  disconnected,
  networkFailed,
  incompatible,
  stopping,
  stopped,
  failed,
}

_HomeStatus _statusOf(AssistantState state) {
  switch (state.phase) {
    case AssistantPhase.idle:
      return _HomeStatus.idle;
    case AssistantPhase.starting:
      return _HomeStatus.starting;
    case AssistantPhase.running:
      switch (state.connection) {
        case DeviceConnectionState.listening:
          return _HomeStatus.disconnected;
        case DeviceConnectionState.incompatible:
          return _HomeStatus.incompatible;
        case DeviceConnectionState.networkFailed:
          return _HomeStatus.networkFailed;
        case DeviceConnectionState.connected:
        case null:
          return _HomeStatus.running;
      }
    case AssistantPhase.stopping:
      return _HomeStatus.stopping;
    case AssistantPhase.stopped:
      return _HomeStatus.stopped;
    case AssistantPhase.failed:
      return _HomeStatus.failed;
  }
}

/// Canlı kamera + tespit kaplaması, asistan durumu, Başlat / Durdur, Metin Oku
/// ve Eşya Bul. Yatay ekranda görüntü solda, denetimler sağda; dikeyde alt alta.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const ObstacleAnnouncementFormatter _formatter =
      ObstacleAnnouncementFormatter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // `lastReport` her karede değişir; sayfa yalnızca durumu gösteren alanları
    // izler, son analiz kartı kendi başına dinler (kare başına yeniden çizim yok).
    final view = ref.watch(
      assistantControllerProvider.select(
        (s) => (
          phase: s.phase,
          issues: s.issues,
          connection: s.connection,
          errorMessage: s.errorMessage,
          stopReason: s.stopReason,
        ),
      ),
    );
    final state = AssistantState(
      phase: view.phase,
      issues: view.issues,
      connection: view.connection,
      errorMessage: view.errorMessage,
      stopReason: view.stopReason,
    );
    final controller = ref.read(assistantControllerProvider.notifier);
    // Read-only developer diagnostics observer (starts listening; no behaviour).
    ref.read(diagnosticsCollectorProvider);
    final environment = ref.watch(appEnvironmentProvider);
    final isMock = environment == AppEnvironment.mock;

    final canStart =
        state.phase == AssistantPhase.idle ||
        state.phase == AssistantPhase.stopped ||
        state.phase == AssistantPhase.failed;
    final canStop = state.phase == AssistantPhase.running;

    // Wireframe UI-01 order: status (with the session buttons) -> warnings ->
    // recent activity -> last result -> manual start (phone/mock only) -> the
    // rest (live view, last analysis, developer tools).
    Widget controlsFor({required bool landscape}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusCard(
          state: state,
          footer: Row(
            children: [
              Expanded(
                child: BigButton(
                  label: 'Başlat',
                  compact: true,
                  icon: Icons.play_arrow,
                  semanticsLabel:
                      'Asistanı başlat. Sesli ve titreşimli engel uyarılarını açar.',
                  onPressed: canStart ? controller.start : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: BigButton(
                  label: 'Durdur',
                  compact: true,
                  icon: Icons.stop,
                  semanticsLabel: 'Asistanı durdur. Tüm uyarıları kapatır.',
                  onPressed: canStop ? controller.stop : null,
                  destructive: true,
                ),
              ),
            ],
          ),
        ),
        if (environment == AppEnvironment.device &&
            (_statusOf(state) == _HomeStatus.disconnected ||
                _statusOf(state) == _HomeStatus.networkFailed ||
                _statusOf(state) == _HomeStatus.incompatible))
          const ConnectionRetryButton(),
        const DeviceStatusCard(),
        const DeviceModeIndicator(),
        const DeviceFramePreview(),
        for (final issue in state.issues) _IssueBanner(text: issue.message),
        // Runtime loss of a component (e.g. detector failing on every frame);
        // the startup case is already covered by the issue banners above.
        if (ref
                .watch(unavailableComponentsProvider)
                .valueOrNull
                ?.contains(FailureComponent.detector) ??
            false)
          if (!state.issues.contains(AssistantIssue.visionModelUnavailable))
            _IssueBanner(
              text: FailureReporter.unavailableMessage(
                FailureComponent.detector,
                glasses:
                    environment == AppEnvironment.device &&
                    state.connection == DeviceConnectionState.connected,
              ),
            ),
        // Recent activity (and, in the device environment, the glasses note) is
        // one screen-reader stop.
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const RecentActivityCard(),
              const _AnalysisCard(),
              if (environment == AppEnvironment.device)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Tüm işlemler gözlükten başlar'),
                ),
            ],
          ),
        ),
        const LastResultCard(),
        // Device environment: every action starts from the glasses (UI-01).
        if (environment != AppEnvironment.device) ...[
          const SizedBox(height: 24),
          const ScreensSection(),
          const SizedBox(height: 24),
          const ManualStartSection(),
        ],
        const SizedBox(height: 16),
        // Portrait: the live view sits below the summaries (landscape keeps it
        // in the left column).
        if (!landscape) ...[
          const SizedBox(height: 16),
          const SizedBox(height: 280, child: LiveVisionPanel()),
        ],
        if (isMock) ...[
          const SizedBox(height: 24),
          DeveloperPanel(
            locked:
                state.phase != AssistantPhase.idle &&
                state.phase != AssistantPhase.stopped &&
                state.phase != AssistantPhase.failed,
          ),
        ],
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('EyeCon'),
        // Phone/mock: Settings is a tab of the bottom bar (no second way in).
        actions: [
          if (environment == AppEnvironment.device)
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Ayarlar',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // SOS kartı her yerleşimde en üstte (okuma sırasında ilk); SOS
            // yokken yer kaplamaz.
            if (constraints.maxWidth > constraints.maxHeight) {
              return Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
                    child: SosStatusCard(),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        const Expanded(
                          flex: 3,
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: LiveVisionPanel(),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: controlsFor(landscape: true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const SosStatusCard(),
                  controlsFor(landscape: false),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// One row per announced obstacle; [percent] is shown on screen only.
  static List<({String text, int? percent})> _analysisRows(
    ObstacleReport? report,
  ) {
    if (report == null) return const [];

    return [
      for (final obstacle in report.obstacles)
        if ((_formatter.format(obstacle)?.text ?? '').isNotEmpty)
          (
            text: _formatter.format(obstacle)!.text,
            percent: obstacle.confidence == null
                ? null
                : (obstacle.confidence! * 100).round(),
          ),
    ];
  }

  static String _analysisText(ObstacleReport? report) {
    if (report == null) return 'Henüz analiz yok.';
    if (report.obstacles.isEmpty) return 'Engel yok.';

    return report.obstacles
        .map((obstacle) => _formatter.format(obstacle)?.text ?? '')
        .where((text) => text.isNotEmpty)
        .join('\n');
  }
}

class _StatusCard extends StatelessWidget {
  final AssistantState state;

  /// Session buttons shown inside the card (kept outside the excluded
  /// semantics so they stay reachable).
  final Widget? footer;

  const _StatusCard({required this.state, this.footer});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = _statusOf(state);
    final look = _look(status, scheme);
    final subtitle = _subtitle(status);

    return Card(
      color: look.background,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              label: '${look.title}. $subtitle',
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    Icon(look.icon, size: 48, color: look.foreground),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            look.title,
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(
                                  color: look.foreground,
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(color: look.foreground),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (footer != null) ...[const SizedBox(height: 16), footer!],
          ],
        ),
      ),
    );
  }

  String _subtitle(_HomeStatus status) {
    switch (status) {
      case _HomeStatus.idle:
        return 'Başlat düğmesiyle asistanı açın.';
      case _HomeStatus.starting:
        return 'Model yükleniyor ve sistem hazırlanıyor.';
      case _HomeStatus.running:
        return 'Engel uyarıları açık.';
      case _HomeStatus.disconnected:
        return 'Gözlük bağlı değil; gözlükten gelen uyarılar alınamıyor.';
      case _HomeStatus.networkFailed:
        return 'Gözlük ağına katılınamadı. Gözlüğün açık olduğunu ve Wi-Fi '
            'parolasını kontrol edip Yeniden dene düğmesine basın.';
      case _HomeStatus.incompatible:
        return 'Gözlük yazılımı bu uygulamayla uyumlu değil. Uygulamayı veya '
            'gözlük yazılımını güncelleyin.';
      case _HomeStatus.stopping:
        return 'Sistem kapatılıyor.';
      case _HomeStatus.stopped:
        return state.stopReason == AssistantStopReason.sourceFinished
            ? 'Senaryo tamamlandı.'
            : 'Asistan durduruldu.';
      case _HomeStatus.failed:
        // Raw error text is for the developer screen only.
        return 'Asistan başlatılamadı. Lütfen tekrar deneyin.';
    }
  }

  ({String title, IconData icon, Color background, Color foreground}) _look(
    _HomeStatus status,
    ColorScheme scheme,
  ) {
    switch (status) {
      case _HomeStatus.idle:
        return (
          title: 'Beklemede',
          icon: Icons.pause_circle_outline,
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurface,
        );
      case _HomeStatus.starting:
        return (
          title: 'Başlatılıyor…',
          icon: Icons.hourglass_top,
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
        );
      case _HomeStatus.running:
        return (
          title: 'Çalışıyor',
          icon: Icons.visibility,
          background: scheme.primaryContainer,
          foreground: scheme.onPrimaryContainer,
        );
      case _HomeStatus.disconnected:
      case _HomeStatus.networkFailed:
        return (
          title: 'Bağlantı hatası',
          icon: Icons.wifi_off,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        );
      case _HomeStatus.incompatible:
        return (
          title: 'Uyumsuz gözlük',
          icon: Icons.system_update,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        );
      case _HomeStatus.stopping:
        return (
          title: 'Durduruluyor…',
          icon: Icons.hourglass_bottom,
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
        );
      case _HomeStatus.stopped:
        return (
          title: 'Durduruldu',
          icon: Icons.stop_circle_outlined,
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurface,
        );
      case _HomeStatus.failed:
        return (
          title: 'Başlatılamadı',
          icon: Icons.error_outline,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        );
    }
  }
}

class _IssueBanner extends StatelessWidget {
  final String text;

  const _IssueBanner({required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Uyarı. $text',
      child: ExcludeSemantics(
        child: Card(
          color: scheme.tertiaryContainer,
          margin: const EdgeInsets.only(top: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber, color: scheme.onTertiaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnalysisCard extends ConsumerWidget {
  const _AnalysisCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(
      assistantControllerProvider.select((s) => s.lastReport),
    );
    final text = HomePage._analysisText(report);
    final rows = HomePage._analysisRows(report);
    final speaking = ref.watch(isSpeakingProvider);

    return Semantics(
      container: true,
      header: true,
      label: 'Son analiz. $text',
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Son analiz',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                // Visual only (the whole card is excluded from semantics): the
                // screen reader already hears the spoken text itself.
                if (speaking)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.volume_up, size: 20),
                        const SizedBox(width: 6),
                        Text(
                          'Konuşuyor…',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                if (rows.isEmpty)
                  Text(text, style: Theme.of(context).textTheme.bodyLarge)
                else
                  // Confidence is visual only: the card's single semantics label
                  // above never contains it (the spoken text is unchanged).
                  for (final row in rows)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            row.text,
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                        if (row.percent != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              'Güven %${row.percent}',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                      ],
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
