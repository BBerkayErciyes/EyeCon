import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../application/diagnostics/diagnostics.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/status/device_status_controller.dart';
import '../app_environment.dart';
import 'device_providers.dart';
import 'device_ui_providers.dart';
import 'mode_providers.dart';

/// Clock for the event log timestamps (overridable in tests).
final Provider<DateTime Function()> diagnosticsClockProvider =
    Provider<DateTime Function()>((ref) => DateTime.now);

/// Debug and profile builds always offer the developer screen; release builds
/// only when the user turned developer mode on. Overridable in tests.
final Provider<bool> debugOrProfileBuildProvider = Provider<bool>(
  (ref) => kDebugMode || kProfileMode,
);

/// Whether the "Geliştirici seçenekleri" entry is visible.
final Provider<bool> developerOptionsVisibleProvider = Provider<bool>(
  (ref) =>
      ref.watch(debugOrProfileBuildProvider) ||
      ref.watch(userSettingsControllerProvider.select((s) => s.developerMode)),
);

final Provider<DiagnosticsLog> diagnosticsLogProvider =
    Provider<DiagnosticsLog>(
      (ref) => DiagnosticsLog(clock: ref.watch(diagnosticsClockProvider)),
    );

/// Read-only observer; created when first read (the home page reads it once).
final Provider<DiagnosticsCollector> diagnosticsCollectorProvider =
    Provider<DiagnosticsCollector>((ref) {
      final isDevice =
          ref.watch(appEnvironmentProvider) == AppEnvironment.device;
      final collector = DiagnosticsCollector(
        log: ref.watch(diagnosticsLogProvider),
        link: isDevice ? ref.watch(webSocketClientLinkProvider) : null,
        sosStatuses: ref.watch(sosControllerProvider).statuses,
      );

      // Observe the already measured inference time of each new vision report.
      ref.listen(assistantControllerProvider.select((s) => s.lastReport), (
        previous,
        next,
      ) {
        final ms = next?.timings?.inference.inMilliseconds;

        if (ms != null && !identical(previous, next)) {
          collector.recordInference(ms);
        }
      });

      ref.onDispose(collector.dispose);

      return collector;
    });

/// Read-only snapshot. The counters are plain ints, so the screen re-reads this
/// with a timer (`ref.invalidate`).
final AutoDisposeProvider<DiagnosticsSnapshot> diagnosticsSnapshotProvider =
    Provider.autoDispose<DiagnosticsSnapshot>((ref) {
      final collector = ref.watch(diagnosticsCollectorProvider);
      final link = collector.link;
      final device = ref.watch(deviceStatusControllerProvider);
      final settings = ref.watch(userSettingsControllerProvider);
      final inferenceMs = ref.watch(
        assistantControllerProvider.select(
          (s) => s.lastReport?.timings?.inference.inMilliseconds,
        ),
      );
      final mode = collector.lastModeState;
      final sos = collector.lastSos;
      final hello = link?.hello;

      return DiagnosticsSnapshot(
        connection:
            (link?.connectionState ?? collector.lastConnection)?.name ??
            'gözlük yok',
        hostPort: link == null ? null : '${link.uri.host}:${link.uri.port}',
        ssid: ref.watch(pairedSsidProvider).valueOrNull,
        protocolVersion: hello == null
            ? null
            : 'v${hello.protocolVersion} (min ${hello.minCompatible})',
        firmware: hello?.firmware,
        lastModeState: mode == null
            ? null
            : 'kullanıcı=${mode.userMode.name} etkin=${mode.effective.name} '
                  'geçersiz kılma=${mode.overrideKind.name} '
                  'neden=${mode.cause.name}',
        sos: sos == null ? null : 'bölüm ${sos.episode}: ${sos.phase.name}',
        framesReceived: collector.counters.framesReceived,
        frameDoneSent: (link?.frameDoneSent ?? 0) - collector.frameDoneBase,
        tofReceived: collector.counters.tofReceived,
        statusReceived: collector.counters.statusReceived,
        unknownMessages: (link?.unknownMessages ?? 0) - collector.unknownBase,
        captureOk: collector.counters.captureOk,
        captureTimeouts: collector.counters.captureTimeouts,
        lastCaptureMs: collector.counters.lastCaptureMs,
        lastTofLeftMm: collector.counters.lastTofLeftMm,
        lastTofRightMm: collector.counters.lastTofRightMm,
        batteryPercent: device.batteryPercent,
        signal: device.signal.name,
        mode: ref.watch(modePortProvider).state.effective.name,
        modelProfile: settings.modelProfile.name,
        lastInferenceMs: inferenceMs,
        captureStats: collector.captureStats,
        inferenceStats: collector.inferenceStats,
        burstStats: collector.burstStatsWithOpen,
        barcodeScanStats: collector.barcodeScanStats,
        barcodeScansFound: collector.barcodeScansFound,
        productOutcomes: Map.of(collector.productOutcomes),
        productCacheHits: collector.productCacheHits,
        lastBarcodeSession: collector.lastBarcodeSession,
      );
    });
