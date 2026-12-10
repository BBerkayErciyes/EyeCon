import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/capture/last_capture_controller.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _Settings extends UserSettingsController {
  final bool initial;

  _Settings(this.initial);

  @override
  UserSettings build() => UserSettings(developerMode: initial);

  void setDeveloper(bool on) => state = UserSettings(developerMode: on);
}

CameraFrame _frame(int seq, {int? requestId, int bytes = 100}) => CameraFrame(
  sequence: seq,
  receivedAt: DateTime(2026, 12, 11, 12, 0, seq),
  jpegBytes: Uint8List(bytes),
  width: 800,
  height: 600,
  requestId: requestId,
);

void main() {
  late FakeFrameSource source;
  late ProviderContainer container;

  ProviderContainer build({required bool developer}) {
    container = makeContainer(
      overrides: [
        userSettingsControllerProvider.overrideWith(() => _Settings(developer)),
      ],
    );
    container.listen(lastCaptureProvider, (_, _) {});

    return container;
  }

  Future<void> capture(CaptureMode? mode, CameraFrame frame) async {
    source.onRequestCapture = () => source.controller.add(frame);
    await captureFrame(
      source,
      CaptureResolution.svga,
      timeout: const Duration(milliseconds: 100),
      mode: mode,
    );
  }

  setUp(() => source = FakeFrameSource());

  tearDown(() {
    container.dispose();
    expect(capturedFrameObserver, isNull, reason: 'hook removed on dispose');
  });

  test(
    'developer mode off: nothing is kept and no hook is installed',
    () async {
      build(developer: false);

      expect(capturedFrameObserver, isNull);

      await capture(CaptureMode.text, _frame(1));

      expect(container.read(lastCaptureProvider), isEmpty);
    },
  );

  test('developer mode on: the latest capture per mode', () async {
    build(developer: true);

    await capture(CaptureMode.text, _frame(1, bytes: 10));
    await capture(CaptureMode.text, _frame(2, requestId: 9, bytes: 20));
    await capture(CaptureMode.object, _frame(3, bytes: 30));
    await capture(CaptureMode.barcode, _frame(4, bytes: 40));

    final map = container.read(lastCaptureProvider);

    expect(map.keys, unorderedEquals(CaptureMode.values));
    expect(map[CaptureMode.text]!.byteSize, 20, reason: 'only the latest');
    expect(map[CaptureMode.text]!.fromGlasses, isTrue);
    expect(map[CaptureMode.text]!.capturedAt, DateTime(2026, 12, 11, 12, 0, 2));
    expect(map[CaptureMode.object]!.fromGlasses, isFalse);
    expect(map[CaptureMode.object]!.width, 800);
    expect(map[CaptureMode.object]!.height, 600);
    expect(map[CaptureMode.barcode]!.byteSize, 40);
  });

  test('a capture without a mode (no analysis named) is not kept', () async {
    build(developer: true);

    await capture(null, _frame(1));

    expect(container.read(lastCaptureProvider), isEmpty);
  });

  test('turning developer mode off drops the frames and the hook', () async {
    build(developer: true);
    await capture(CaptureMode.object, _frame(1));
    expect(container.read(lastCaptureProvider), hasLength(1));

    (container.read(userSettingsControllerProvider.notifier) as _Settings)
        .setDeveloper(false);
    container.read(lastCaptureProvider);

    expect(container.read(lastCaptureProvider), isEmpty);
    expect(capturedFrameObserver, isNull);

    await capture(CaptureMode.object, _frame(2));
    expect(container.read(lastCaptureProvider), isEmpty);
  });
}
