import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/app_theme.dart';
import '../../app/providers/device_providers.dart'
    show manualGlassesWifiJoinProvider;
import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/resilience_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/assistant/connection_announcer.dart';
import '../../application/resilience/failure_reporter.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/status/device_status_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/failure.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/battery_warning_policy.dart';
import '../widgets/activity_cards.dart';
import '../widgets/device_extras.dart';
import '../widgets/device_status_card.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/last_frame_card.dart';
import '../widgets/mode_selector.dart' show modeLabel;
import '../widgets/phone_actions.dart';
import '../widgets/settings_parts.dart';
import '../widgets/sos_status_card.dart';
import '../widgets/voice_command_button.dart';

import 'settings/contact_page.dart';
import 'settings/help_page.dart';
import 'settings_page.dart';

export '../widgets/phone_actions.dart' show phoneActionButtonsProvider;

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

/// UI-01 Ana ekran. Top to bottom (also the screen-reader order): title, status,
/// warnings, Başlat/Durdur, actions, last result, recent activity; Settings
/// (device environment only, elsewhere it is a tab) is read last.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // `lastReport` changes with every frame; the page watches only the fields
    // it shows.
    final view = ref.watch(
      assistantControllerProvider.select(
        (s) => (
          phase: s.phase,
          issues: s.issues,
          connection: s.connection,
          stopReason: s.stopReason,
          glassesUnreachable: s.glassesUnreachable,
        ),
      ),
    );
    final state = AssistantState(
      phase: view.phase,
      issues: view.issues,
      connection: view.connection,
      stopReason: view.stopReason,
      glassesUnreachable: view.glassesUnreachable,
    );
    // Read-only developer diagnostics observer (starts listening; no behaviour).
    ref.read(diagnosticsCollectorProvider);
    ref.listen<AssistantState>(
      assistantControllerProvider,
      (previous, next) => _announceChange(context, ref, previous, next),
    );

    final environment = ref.watch(appEnvironmentProvider);
    final isDevice = environment == AppEnvironment.device;
    final status = _statusOf(state);
    final linkError =
        status == _HomeStatus.disconnected ||
        status == _HomeStatus.unreachable ||
        status == _HomeStatus.networkFailed ||
        status == _HomeStatus.incompatible;
    // The phone environment has no SOS source, so a contact changes nothing.
    final noContact =
        environment != AppEnvironment.phone &&
        !ref.watch(
          userSettingsControllerProvider.select((s) => s.hasVerifiedContact),
        );

    return Scaffold(
      appBar: _HomeHeader(showSettings: isDevice),
      // One group between the title and the Settings button of the header.
      body: Semantics(
        container: true,
        explicitChildNodes: true,
        sortKey: const OrdinalSortKey(1),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              EyeConSpace.screen,
              EyeConSpace.xs,
              EyeConSpace.screen,
              EyeConSpace.l,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SosStatusCard(),
                _HomeStatusCard(status: status, stopReason: state.stopReason),
                if (isDevice && linkError) ...const [
                  ConnectionRetryButton(),
                  SizedBox(height: EyeConSpace.xs),
                ],
                if (noContact)
                  EyeConBanner(
                    message: tr(
                      'Acil kişi kayıtlı değil. SOS arama yapamaz.',
                      'No emergency contact saved. SOS cannot call.',
                    ),
                    actionLabel: tr('Ekle', 'Add'),
                    onAction: () => openPage(context, const ContactPage()),
                  ),
                // Shown from the first frame (not only after Start): contact and
                // pairing will not be saved.
                if (ref.watch(persistenceDegradedProvider))
                  EyeConBanner(message: persistenceDegradedBannerText),
                for (final issue in state.issues)
                  EyeConBanner(message: issue.message),
                // Runtime loss of the detector; the startup case is already one
                // of the issues above.
                if ((ref
                            .watch(unavailableComponentsProvider)
                            .valueOrNull
                            ?.contains(FailureComponent.detector) ??
                        false) &&
                    !state.issues.contains(
                      AssistantIssue.visionModelUnavailable,
                    ))
                  EyeConBanner(
                    message: FailureReporter.unavailableMessage(
                      FailureComponent.detector,
                      glasses:
                          isDevice &&
                          state.connection == DeviceConnectionState.connected &&
                          !_glassesWarningOff(
                            ref,
                            ref.watch(deviceModeStateProvider).valueOrNull,
                          ),
                    ),
                  ),
                const SizedBox(height: EyeConSpace.s),
                _SessionButton(phase: state.phase),
                if (ref.watch(phoneActionButtonsProvider)) ...[
                  const SizedBox(height: EyeConSpace.betweenTargets),
                  EyeConButton(
                    label: tr('Nesne tanı', 'Recognize objects'),
                    icon: Icons.center_focus_strong,
                    hint: tr(
                      'Gözlükteki tek basışla aynı işi yapar',
                      'Does the same as a single press on the glasses',
                    ),
                    onPressed: () => runWhenReady(
                      context,
                      ref,
                      () => ref
                          .read(recognitionControllerProvider)
                          .recognise(trigger: RecognitionTrigger.ui),
                    ),
                  ),
                  const SizedBox(height: EyeConSpace.betweenTargets),
                  EyeConButton(
                    label: tr('Metin oku', 'Read text'),
                    icon: Icons.text_fields,
                    hint: tr(
                      'Gözlükteki çift basışla aynı işi yapar',
                      'Does the same as a double press on the glasses',
                    ),
                    onPressed: () => runWhenReady(
                      context,
                      ref,
                      () => ref
                          .read(textReadingControllerProvider.notifier)
                          .readText(),
                    ),
                  ),
                ],
                _VoiceCommand(status: status, stopReason: state.stopReason),
                const SizedBox(height: EyeConSpace.betweenTargets),
                const _RepeatButton(),
                const LastResultCard(),
                const RecentActivityCard(),
                // Developer aid (debug/profile + switch); builds nothing otherwise.
                if (isDevice) const LastFrameCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// State changes nothing else speaks. Start and connection changes are spoken
  /// by the app itself, so they are not repeated here.
  void _announceChange(
    BuildContext context,
    WidgetRef ref,
    AssistantState? previous,
    AssistantState next,
  ) {
    if (previous == null) return;

    if (previous.phase != next.phase) {
      switch (next.phase) {
        case AssistantPhase.starting:
          announceToScreenReader(context, tr('Başlatılıyor.', 'Starting.'));
        case AssistantPhase.stopped:
          announceToScreenReader(context, tr('Durduruldu.', 'Stopped.'));
        case AssistantPhase.failed:
          giveFeedback(
            context,
            ref,
            tr(
              'Başlatılamadı. Tekrar deneyin.',
              'Could not start. Please try again.',
            ),
          );
        case AssistantPhase.idle:
        case AssistantPhase.running:
        case AssistantPhase.stopping:
          break;
      }
    }

    // Without a speech engine the app cannot say this itself.
    for (final issue in next.issues) {
      final speechLost =
          issue == AssistantIssue.ttsEngineMissing ||
          issue == AssistantIssue.ttsLanguageMissing ||
          issue == AssistantIssue.ttsUnavailable;

      if (speechLost && !previous.issues.contains(issue)) {
        announceToScreenReader(context, issue.message);
      }
    }
  }
}

/// Title and, in the device environment, the Help and Settings buttons. Not an [AppBar]:
/// that is one semantics group, and Settings has to be read after the body.
/// Text grows up to 1.3x here, as in an AppBar, so the header keeps its height.
class _HomeHeader extends StatelessWidget implements PreferredSizeWidget {
  final bool showSettings;

  const _HomeHeader({required this.showSettings});

  @override
  Size get preferredSize => const Size.fromHeight(EyeConTargets.action);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: EyeConSpace.screen),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  namesRoute: true,
                  sortKey: const OrdinalSortKey(0),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'EyeCon',
                      style: theme.textTheme.headlineMedium,
                    ),
                  ),
                ),
              ),
              if (showSettings) ...[
                _HeaderButton(
                  label: tr('Yardım', 'Help'),
                  icon: Icons.help_outline,
                  order: 2,
                  page: const HelpPage(),
                ),
                const SizedBox(width: EyeConSpace.s),
                _HeaderButton(
                  label: tr('Ayarlar', 'Settings'),
                  icon: Icons.settings,
                  order: 3,
                  page: const SettingsPage(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final double order;
  final Widget page;

  const _HeaderButton({
    required this.label,
    required this.icon,
    required this.order,
    required this.page,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    flex: 2,
    child: Semantics(
      sortKey: OrdinalSortKey(order),
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: EyeConSpace.xs),
          minimumSize: const Size.square(EyeConTargets.min),
        ),
        onPressed: () => openPage(context, page),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              // A narrow screen needs the room for the word.
              if (MediaQuery.sizeOf(context).width >= 400) ...[
                Icon(icon),
                const SizedBox(width: EyeConSpace.xs),
              ],
              Text(label),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One button for both: Başlat turns into Durdur in place, so the screen
/// reader's focus stays on it.
class _SessionButton extends ConsumerWidget {
  final AssistantPhase phase;

  const _SessionButton({required this.phase});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(assistantControllerProvider.notifier);
    final (label, icon, onPressed) = switch (phase) {
      AssistantPhase.idle || AssistantPhase.stopped || AssistantPhase.failed =>
        (tr('Başlat', 'Start'), Icons.play_arrow, controller.start),
      AssistantPhase.starting => (
        tr('Başlatılıyor…', 'Starting…'),
        Icons.hourglass_top,
        null,
      ),
      AssistantPhase.running => (
        tr('Durdur', 'Stop'),
        Icons.stop,
        controller.stop,
      ),
      AssistantPhase.stopping => (
        tr('Durduruluyor…', 'Stopping…'),
        Icons.hourglass_bottom,
        null,
      ),
    };
    final glasses = ref.watch(appEnvironmentProvider) != AppEnvironment.phone;
    final warningOff =
        glasses &&
        _glassesWarningOff(ref, ref.watch(deviceModeStateProvider).valueOrNull);
    // Before Start the glasses' mode is unknown: the saved one is what gets restored.
    final savedHome =
        ref.watch(appEnvironmentProvider) == AppEnvironment.device &&
        ref.watch(
          userSettingsControllerProvider.select(
            (s) => s.lastUserMode == OperatingMode.home,
          ),
        );

    return EyeConButton(
      label: label,
      icon: icon,
      kind: EyeConButtonKind.primary,
      size: EyeConButtonSize.critical,
      // Always a hint, so the widget keeps its shape (and focus) on a change.
      hint: phase != AssistantPhase.running
          ? savedHome
                ? tr(
                    'Ev modunda engel uyarısı kapalıdır',
                    'In Home mode the obstacle warning is off',
                  )
                : tr('Engel uyarılarını açar', 'Turns on obstacle warnings')
          : warningOff
          ? tr(
              'Gözlük Ev modunda, engel uyarısı kapalı',
              'The glasses are in Home mode, the obstacle warning is off',
            )
          : glasses
          ? tr(
              'Gözlüğün engel titreşimi çalışmaya devam eder',
              'The obstacle vibration of the glasses keeps working',
            )
          : tr('Engel uyarılarını kapatır', 'Turns off obstacle warnings'),
      onPressed: onPressed,
    );
  }
}

/// "Son sonucu tekrar oku".
class _RepeatButton extends ConsumerWidget {
  const _RepeatButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(
      recentActivityControllerProvider.select((s) => s.lastResult?.summary),
    );

    return EyeConButton(
      label: tr('Son sonucu tekrar oku', 'Repeat the last result'),
      icon: Icons.replay,
      size: EyeConButtonSize.critical,
      hint: summary == null
          ? tr('Henüz sonuç yok', 'No result yet')
          : tr('Sesli okur', 'Reads it aloud'),
      onPressed: summary == null ? null : () => repeatResult(ref, summary),
    );
  }
}

/// Watches the status on its own, so the page is not rebuilt with every one.
class _VoiceCommand extends ConsumerWidget {
  final _HomeStatus status;
  final AssistantStopReason? stopReason;

  const _VoiceCommand({required this.status, required this.stopReason});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (title, lines, _) = _describeStatus(ref, status, stopReason);

    return VoiceCommandButton(statusText: _spoken([title, ...lines]));
  }
}

/// The status card: one screen-reader stop, never a live region.
class _HomeStatusCard extends ConsumerWidget {
  final _HomeStatus status;
  final AssistantStopReason? stopReason;

  const _HomeStatusCard({required this.status, required this.stopReason});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (title, lines, tone) = _describeStatus(ref, status, stopReason);

    return EyeConStatusCard(
      title: title,
      lines: lines,
      tone: tone,
      semanticsLabel: _spoken([title, ...lines]),
    );
  }
}

(String, List<String>, EyeConTone) _describeStatus(
  WidgetRef ref,
  _HomeStatus status,
  AssistantStopReason? stopReason,
) {
  final hasGlasses = ref.watch(appEnvironmentProvider) != AppEnvironment.phone;
  return switch (status) {
    _HomeStatus.idle => (
      tr('Hazır değil', 'Not ready'),
      [tr("Başlat'a basın.", 'Press Start.')],
      EyeConTone.neutral,
    ),
    _HomeStatus.stopped => (
      tr('Durduruldu', 'Stopped'),
      [
        if (stopReason == AssistantStopReason.sourceFinished)
          tr('Senaryo tamamlandı.', 'Scenario finished.'),
        tr("Başlat'a basın.", 'Press Start.'),
      ],
      EyeConTone.neutral,
    ),
    _HomeStatus.starting => (
      tr('Başlatılıyor…', 'Starting…'),
      [tr('Lütfen bekleyin.', 'Please wait.')],
      EyeConTone.neutral,
    ),
    _HomeStatus.stopping => (
      tr('Durduruluyor…', 'Stopping…'),
      <String>[],
      EyeConTone.neutral,
    ),
    _HomeStatus.running =>
      hasGlasses
          ? _describeGlasses(ref)
          : (
              tr('Çalışıyor', 'Running'),
              [tr('Engel uyarısı açık', 'Obstacle warnings on')],
              EyeConTone.ok,
            ),
    _HomeStatus.disconnected => (
      tr('Bağlantı hatası', 'Connection error'),
      [
        tr(
          'Gözlük bağlı değil. Gözlükten gelen uyarılar alınamıyor.',
          'The glasses are not connected. Warnings from them cannot be '
              'received.',
        ),
        if (ref.watch(manualGlassesWifiJoinProvider))
          kGlassesManualJoinHintText,
      ],
      EyeConTone.error,
    ),
    _HomeStatus.unreachable => (
      tr('Bağlantı hatası', 'Connection error'),
      [
        glassesUnreachableText(
          manualWifiJoin: ref.watch(manualGlassesWifiJoinProvider),
        ),
      ],
      EyeConTone.error,
    ),
    _HomeStatus.networkFailed => (
      tr('Bağlantı hatası', 'Connection error'),
      [
        tr(
          'Gözlük ağına katılınamadı. Gözlüğün açık olduğunu ve Wi-Fi '
              'parolasını kontrol edip Yeniden dene düğmesine basın.',
          'Could not join the glasses network. Check that the glasses are on '
              'and the Wi-Fi password is correct, then press Retry.',
        ),
      ],
      EyeConTone.error,
    ),
    _HomeStatus.incompatible => (
      tr('Uyumsuz gözlük', 'Incompatible glasses'),
      [
        tr(
          'Gözlük yazılımı bu uygulamayla uyumlu değil. Uygulamayı veya '
              'gözlük yazılımını güncelleyin.',
          'The glasses software does not work with this app. Update the app '
              'or the glasses software.',
        ),
      ],
      EyeConTone.error,
    ),
    _HomeStatus.failed => (
      tr('Başlatılamadı', 'Could not start'),
      // Raw error text is for the developer screen only.
      [tr('Lütfen tekrar deneyin.', 'Please try again.')],
      EyeConTone.error,
    ),
  };
}

/// "Gözlük bağlı / Pil %72 / Tasarruf modu / Engel uyarısı açık"; signal and
/// temperature only when they are a problem.
(String, List<String>, EyeConTone) _describeGlasses(WidgetRef ref) {
  final device = ref.watch(deviceStatusControllerProvider);
  final mode = ref.watch(deviceModeStateProvider).valueOrNull;
  final low = isDeviceBatteryLow(device);
  final thermal = describeThermalNotice(device.thermalLevel);
  final percent = device.batteryPercent;
  final note = device.charging
      ? tr(', şarj oluyor', ', charging')
      : low
      ? tr(', düşük', ', low')
      : '';

  return (
    tr('Gözlük bağlı', 'Glasses connected'),
    [
      percent == null
          ? tr('Pil bilinmiyor', 'Battery unknown')
          : tr('Pil %$percent$note', 'Battery $percent%$note'),
      if (mode != null) _modeLine(mode),
      if (device.signal == SignalQuality.weak)
        tr('Sinyal zayıf', 'Signal weak'),
      // Warming / protection mode: the glasses stay connected, only the camera is limited.
      if (thermal != null) thermal.text,
      _glassesWarningOff(ref, mode)
          ? tr('Engel uyarısı kapalı', 'Obstacle warnings off')
          : tr('Engel uyarısı açık', 'Obstacle warnings on'),
    ],
    thermal?.protection ?? false
        ? EyeConTone.error
        : low || thermal != null || _glassesWarningOff(ref, mode)
        ? EyeConTone.warning
        : EyeConTone.ok,
  );
}

/// [streamed] is null until the port publishes a change; the port knows the current state.
bool _glassesWarningOff(WidgetRef ref, ModeState? streamed) =>
    glassesWarningOff(
      ref.watch(appEnvironmentProvider),
      streamed ?? ref.read(modePortProvider).state,
    );

String _modeLine(ModeState mode) {
  final name = modeLabel(mode.effective);
  final reason = switch (mode.overrideKind) {
    ModeOverride.none => '',
    ModeOverride.lowBattery => tr(', pil düşük', ', low battery'),
    ModeOverride.critical => tr(', pil çok düşük', ', battery very low'),
    ModeOverride.offlineReflex => tr(', bağlantı yok', ', no connection'),
  };

  return tr('$name modu$reason', '$name mode$reason');
}

String _spoken(List<String> parts) => parts
    .map((p) => p.replaceAll(RegExp(r'[.…]+$'), ''))
    .join('. ')
    .replaceAllMapped(RegExp(r'%(\d+)'), (m) => 'yüzde ${m[1]}')
    .replaceAllMapped(RegExp(r'(\d+)%'), (m) => '${m[1]} percent');
