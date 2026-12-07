import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/resilience_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/assistant/connection_announcer.dart';
import '../../application/resilience/failure_reporter.dart';
import '../../domain/entities/failure.dart';
import '../../domain/ports/device_ports.dart';
import '../widgets/dev/dev_mode_switch.dart';
import '../widgets/activity_cards.dart';
import '../widgets/big_button.dart';
import 'settings_page.dart';
import '../widgets/device_status_card.dart';
import '../widgets/device_extras.dart';
import '../widgets/last_frame_card.dart';
import '../widgets/sos_status_card.dart';

enum _HomeStatus {
  idle,
  starting,
  running,
  disconnected,
  unreachable,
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
          return state.glassesUnreachable
              ? _HomeStatus.unreachable
              : _HomeStatus.disconnected;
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

/// Persistent banner while the app runs on in-memory stores (SQLite failed).
const String persistenceDegradedBannerText =
    'Kayıtlar açılamadı. Acil durum kişisi ve gözlük eşleşmesi '
    'kaydedilmeyecek.';

/// UI-01 Ana ekran / Durum: asistan durumu (Başlat / Durdur içinde), uyarılar,
/// son etkinlikler ve son sonuç. Başka kart ya da düğme yok.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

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
          glassesUnreachable: s.glassesUnreachable,
        ),
      ),
    );
    final state = AssistantState(
      phase: view.phase,
      issues: view.issues,
      connection: view.connection,
      errorMessage: view.errorMessage,
      stopReason: view.stopReason,
      glassesUnreachable: view.glassesUnreachable,
    );
    final controller = ref.read(assistantControllerProvider.notifier);
    // Read-only developer diagnostics observer (starts listening; no behaviour).
    ref.read(diagnosticsCollectorProvider);
    final environment = ref.watch(appEnvironmentProvider);

    final canStart =
        state.phase == AssistantPhase.idle ||
        state.phase == AssistantPhase.stopped ||
        state.phase == AssistantPhase.failed;
    final canStop = state.phase == AssistantPhase.running;

    // UI-01 and nothing else: status card (with Başlat / Durdur), warnings,
    // recent activity, last result (and, on device, the glasses note). Object,
    // text and search actions live on their own screens.
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SosStatusCard(),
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
                _statusOf(state) == _HomeStatus.unreachable ||
                _statusOf(state) == _HomeStatus.networkFailed ||
                _statusOf(state) == _HomeStatus.incompatible))
          const ConnectionRetryButton(),
        const DeviceStatusCard(),
        const DeviceModeIndicator(),
        // Shown from the first frame (not only after Start): the database
        // could not be opened, so contact and pairing will not be saved.
        // Silent live region; the spoken notice still comes with Start.
        if (ref.watch(persistenceDegradedProvider))
          const _IssueBanner(text: persistenceDegradedBannerText),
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
              if (environment == AppEnvironment.device)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Tüm işlemler gözlükten başlar'),
                ),
            ],
          ),
        ),
        const LastResultCard(showReplay: false),
        // Developer aid (debug/profile + switch); builds nothing otherwise.
        if (environment == AppEnvironment.device) const LastFrameCard(),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('EyeCon'),
        // Phone/mock: Settings is a tab of the bottom bar (no second way in).
        actions: [
          const DevModeSwitch(),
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: controls,
        ),
      ),
    );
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
      case _HomeStatus.unreachable:
        return kGlassesUnreachableText;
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
      case _HomeStatus.unreachable:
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
