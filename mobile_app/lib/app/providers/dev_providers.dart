import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dev/dev_monitor.dart';
import '../../application/dev/dev_phone_vision_controller.dart';
import '../../application/dev/dev_recorder.dart';
import '../../application/device/last_frame_controller.dart';
import '../../application/pipeline/obstacle_report.dart';
import '../../data/device/ws_device_ports.dart';
import '../../data/local/dataset_file_storage.dart';
import '../../data/local/dev_file_export.dart';
import '../../data/mocks/dev_mock_source.dart';
import '../../domain/entities/dev_feed.dart';
import '../../domain/ports/dataset_storage_port.dart';
import '../../domain/ports/dev_export_port.dart';
import '../../domain/ports/device_ports.dart';
import '../app_environment.dart';
import 'device_providers.dart';
import 'diagnostics_providers.dart';
import 'phone_providers.dart';

/// Where the developer screen reads its frames, ToF and buttons from.
enum DevSource { glasses, phone, mock }

/// Update period of the numeric texts (four per second). Box overlays refresh at most ten per
/// second (the last-frame controller publishes at most five).
const Duration kDevNumbersEvery = Duration(milliseconds: 250);

DevSource _defaultSource(AppEnvironment environment) {
  switch (environment) {
    case AppEnvironment.device:
      return DevSource.glasses;
    case AppEnvironment.phone:
      return DevSource.phone;
    case AppEnvironment.mock:
      return DevSource.mock;
  }
}

final StateProvider<DevSource> devSourceProvider = StateProvider<DevSource>(
  (ref) => _defaultSource(ref.watch(appEnvironmentProvider)),
);

/// The glasses source needs the device build (the WebSocket link only exists there).
final Provider<bool> devGlassesAvailableProvider = Provider<bool>(
  (ref) => ref.watch(appEnvironmentProvider) == AppEnvironment.device,
);

final Provider<DevExportPort> devExportPortProvider = Provider<DevExportPort>(
  (ref) => DevFileExport(),
);

/// Images of the developer dataset recorder (`dataset_recorder.dart`).
final Provider<DatasetStoragePort> datasetStorageProvider =
    Provider<DatasetStoragePort>((ref) => DatasetFileStorage());

final Provider<StreamControlPort> streamControlPortProvider =
    Provider<StreamControlPort>((ref) {
      if (ref.watch(appEnvironmentProvider) == AppEnvironment.device) {
        return WsStreamControl(ref.watch(webSocketClientLinkProvider));
      }

      return const NoStreamControl();
    });

/// Detection events (one per analysed frame) for the detection fps. Empty when the source is
/// not the one the assistant analyses.
Stream<void> _detections(Ref ref) => ref
    .watch(lastFrameReportsProvider)
    .where((report) => report.kind == ReportKind.vision)
    .map((_) {});

final AutoDisposeProvider<DevFeed>
devFeedProvider = Provider.autoDispose<DevFeed>((ref) {
  final environment = ref.watch(appEnvironmentProvider);
  var source = ref.watch(devSourceProvider);

  if (source == DevSource.glasses && environment != AppEnvironment.device) {
    source = DevSource.mock;
  }

  switch (source) {
    case DevSource.mock:
      final mock = DevMockSource(clock: ref.watch(diagnosticsClockProvider))
        ..start();

      ref.onDispose(mock.dispose);

      return mock.asFeed();

    case DevSource.glasses:
      final link = ref.watch(webSocketClientLinkProvider);

      return DevFeed(
        label: 'Gözlük',
        isMock: false,
        readings: link.readings,
        frames: link.frames,
        buttons: link.buttons,
        sosEvents: link.sosEvents,
        statuses: link.statuses,
        connectionStates: link.connectionStates,
        connection: () => link.connectionState,
        detections: _detections(ref),
        linkInfo: () => DevLinkInfo(
          helloVersion: link.hello?.protocolVersion,
          helloMinCompatible: link.hello?.minCompatible,
          firmware: link.hello?.firmware,
          reconnectAttempts: link.reconnectAttempts,
          lastCloseCode: link.lastCloseCode,
          frameDoneSent: link.frameDoneSent,
          unknownMessages: link.unknownMessages,
        ),
      );

    case DevSource.phone:
      // The developer screen's own isolated phone-camera YOLO test (any environment):
      // its camera and its inferences, never the assistant's.
      final vision = ref.watch(devPhoneVisionProvider.notifier);

      return DevFeed(
        label: 'Telefon kamerası',
        isMock: false,
        frames: ref.watch(devPhoneCameraProvider).frames,
        detections: vision.inferences,
      );
  }
});

final AutoDisposeProvider<DevMonitor> devMonitorProvider =
    Provider.autoDispose<DevMonitor>((ref) {
      final monitor = DevMonitor(
        feed: ref.watch(devFeedProvider),
        clock: ref.watch(diagnosticsClockProvider),
        log: ref.watch(diagnosticsLogProvider),
      );

      ref.onDispose(monitor.dispose);

      return monitor;
    });

final Provider<DevRecorder> devRecorderProvider = Provider<DevRecorder>(
  (ref) => DevRecorder(),
);

/// Bumped when a recording starts or stops, so the controls rebuild.
final StateProvider<int> devRecorderRevisionProvider = StateProvider<int>(
  (ref) => 0,
);

/// A fresh [DevSnapshot] four times per second while the developer screen is open. This is
/// also the recording clock: one CSV row per tick.
final AutoDisposeStreamProvider<DevSnapshot>
devSnapshotProvider = StreamProvider.autoDispose<DevSnapshot>((ref) {
  final monitor = ref.watch(devMonitorProvider);
  final recorder = ref.watch(devRecorderProvider);
  final controller = StreamController<DevSnapshot>();

  final buttonSub = monitor.buttonEntries.listen(recorder.noteButton);
  final timer = Timer.periodic(kDevNumbersEvery, (_) {
    final snapshot = monitor.snapshot();

    recorder.sample(snapshot);
    controller.add(snapshot);
  });

  ref.onDispose(() {
    timer.cancel();
    unawaited(buttonSub.cancel());
    unawaited(controller.close());

    // A recording needs this screen alive; leaving ends it (the text stays exportable).
    if (recorder.recording) recorder.stop();
  });

  controller.add(monitor.snapshot());

  return controller.stream;
});
