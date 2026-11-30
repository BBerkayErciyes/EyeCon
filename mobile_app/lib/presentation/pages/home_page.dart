import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/app_theme.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/resilience_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/assistant/connection_announcer.dart';
import '../../application/resilience/failure_reporter.dart';
import '../../domain/entities/failure.dart';
import '../../domain/ports/device_ports.dart';
import '../widgets/activity_cards.dart';
import '../widgets/big_button.dart';
import 'settings_page.dart';
import '../widgets/device_status_card.dart';
import '../widgets/device_extras.dart';
import '../widgets/last_frame_card.dart';
import '../widgets/sos_status_card.dart';
import '../widgets/beacon_emblem.dart';
import '../../domain/localization/app_language.dart';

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
String get persistenceDegradedBannerText => tr(
  'Kayıtlar açılamadı. Acil durum kişisi ve gözlük eşleşmesi '
      'kaydedilmeyecek.',
  'Saved data could not be opened. The emergency contact and glasses '
      'pairing will not be saved.',
);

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
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BigButton(
                label: tr('Başlat', 'Start'),
                compact: true,
                icon: Icons.play_arrow,
                semanticsLabel: tr(
                  'Asistanı başlat. Sesli ve titreşimli engel uyarılarını açar.',
                  'Start the assistant. Turns on spoken and vibration obstacle warnings.',
                ),
                onPressed: canStart ? controller.start : null,
              ),
              const SizedBox(height: 12),
              BigButton(
                label: tr('Durdur', 'Stop'),
                compact: true,
                icon: Icons.stop,
                semanticsLabel: tr(
                  'Asistanı durdur. Tüm uyarıları kapatır.',
                  'Stop the assistant. Turns off all warnings.',
                ),
                onPressed: canStop ? controller.stop : null,
                destructive: true,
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
          _IssueBanner(text: persistenceDegradedBannerText),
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
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    tr(
                      'Tüm işlemler gözlükten başlar',
                      'All actions start from the glasses',
                    ),
                  ),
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
          if (environment == AppEnvironment.device)
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: tr('Ayarlar', 'Settings'),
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

    final theme = Theme.of(context).textTheme;

    // A tinted band with a left-aligned headline, and the session buttons on a
    // white panel inside it: one glance for the state, one place to act.
    return Card(
      color: look.background,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              label: '${look.title}. $subtitle',
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BeaconEmblem(
                        icon: look.icon,
                        color: look.foreground,
                        onColor: look.background,
                        size: 72,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        look.title,
                        style: theme.headlineLarge?.copyWith(
                          color: look.foreground,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: theme.titleMedium?.copyWith(
                          color: look.foreground,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (footer != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(EyeConShapes.control),
                ),
                child: footer,
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _subtitle(_HomeStatus status) {
    switch (status) {
      case _HomeStatus.idle:
        return tr(
          'Başlat düğmesiyle asistanı açın.',
          'Press Start to turn on the assistant.',
        );
      case _HomeStatus.starting:
        return tr(
          'Model yükleniyor ve sistem hazırlanıyor.',
          'Loading the model and getting ready.',
        );
      case _HomeStatus.running:
        return tr('Engel uyarıları açık.', 'Obstacle warnings are on.');
      case _HomeStatus.disconnected:
        return tr(
          'Gözlük bağlı değil; gözlükten gelen uyarılar alınamıyor.',
          'The glasses are not connected; warnings from them cannot be received.',
        );
      case _HomeStatus.unreachable:
        return kGlassesUnreachableText;
      case _HomeStatus.networkFailed:
        return tr(
          'Gözlük ağına katılınamadı. Gözlüğün açık olduğunu ve Wi-Fi '
              'parolasını kontrol edip Yeniden dene düğmesine basın.',
          'Could not join the glasses network. Check that the glasses are on and the Wi-Fi password is correct, then press Retry.',
        );
      case _HomeStatus.incompatible:
        return tr(
          'Gözlük yazılımı bu uygulamayla uyumlu değil. Uygulamayı veya '
              'gözlük yazılımını güncelleyin.',
          'The glasses software does not work with this app. Update the app or the glasses software.',
        );
      case _HomeStatus.stopping:
        return tr('Sistem kapatılıyor.', 'Shutting down.');
      case _HomeStatus.stopped:
        return state.stopReason == AssistantStopReason.sourceFinished
            ? tr('Senaryo tamamlandı.', 'Scenario finished.')
            : tr('Asistan durduruldu.', 'Assistant stopped.');
      case _HomeStatus.failed:
        // Raw error text is for the developer screen only.
        return tr(
          'Asistan başlatılamadı. Lütfen tekrar deneyin.',
          'The assistant could not start. Please try again.',
        );
    }
  }

  ({String title, IconData icon, Color background, Color foreground}) _look(
    _HomeStatus status,
    ColorScheme scheme,
  ) {
    switch (status) {
      case _HomeStatus.idle:
        return (
          title: tr('Beklemede', 'Standing by'),
          icon: Icons.pause_circle_outline,
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurface,
        );
      case _HomeStatus.starting:
        return (
          title: tr('Başlatılıyor…', 'Starting…'),
          icon: Icons.hourglass_top,
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
        );
      case _HomeStatus.running:
        return (
          title: tr('Çalışıyor', 'Running'),
          icon: Icons.visibility,
          background: scheme.primaryContainer,
          foreground: scheme.onPrimaryContainer,
        );
      case _HomeStatus.disconnected:
      case _HomeStatus.unreachable:
      case _HomeStatus.networkFailed:
        return (
          title: tr('Bağlantı hatası', 'Connection error'),
          icon: Icons.wifi_off,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        );
      case _HomeStatus.incompatible:
        return (
          title: tr('Uyumsuz gözlük', 'Incompatible glasses'),
          icon: Icons.system_update,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        );
      case _HomeStatus.stopping:
        return (
          title: tr('Durduruluyor…', 'Stopping…'),
          icon: Icons.hourglass_bottom,
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
        );
      case _HomeStatus.stopped:
        return (
          title: tr('Durduruldu', 'Stopped'),
          icon: Icons.stop_circle_outlined,
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurface,
        );
      case _HomeStatus.failed:
        return (
          title: tr('Başlatılamadı', 'Could not start'),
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
      label: tr('Uyarı. $text', 'Warning. $text'),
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
