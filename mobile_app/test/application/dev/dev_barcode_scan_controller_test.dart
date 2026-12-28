import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/phone_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/dev/dev_barcode_scan_controller.dart';
import 'package:mobile_app/application/product/product_lookup_controller.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/dev_camera_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/presentation/widgets/dev/dev_barcode_scan_section.dart';

import '../../support/test_container.dart';

class _Camera implements DevCameraPort {
  final controller = StreamController<CameraFrame>.broadcast();
  final List<int> acknowledged = [];
  int starts = 0;
  int stops = 0;
  Object? failStart;
  Completer<void>? opening;
  bool running = false;

  @override
  bool get isRunning => running;

  @override
  Stream<CameraFrame> get frames => controller.stream;

  @override
  Future<void> start() async {
    starts++;
    if (failStart != null) throw failStart!;
    await opening?.future;
    running = true;
  }

  @override
  Future<void> stop() async {
    if (!running) return;
    stops++;
    running = false;
  }

  @override
  Future<void> acknowledge(int sequence) async => acknowledged.add(sequence);
}

class _Reader implements BarcodeReaderPort {
  List<BarcodeResult> next = const [];
  bool fail = false;

  @override
  Future<List<BarcodeResult>> read(Uint8List jpegBytes) async {
    if (fail) throw StateError('x');
    return next;
  }

  @override
  Future<void> dispose() async {}
}

class _Port implements ProductInfoPort {
  final List<String> asked = [];

  @override
  Future<ProductInfoResult> lookup(String barcode) async {
    asked.add(barcode);
    return ProductFound(
      barcode: barcode,
      name: 'Nutella',
      allergenTags: const ['en:milk'],
      traceTags: const [],
    );
  }
}

class _Assistant extends AssistantController {
  final AssistantPhase initial;

  _Assistant(this.initial);

  @override
  AssistantState build() => AssistantState(phase: initial);

  void setPhase(AssistantPhase phase) => state = AssistantState(phase: phase);
}

const _ean = BarcodeResult(value: '3017620422003', format: 'ean13');

class _Rig {
  final camera = _Camera();
  final reader = _Reader();
  final port = _Port();
  final _Assistant assistant;
  final bool lookupOn;
  bool sharedBusy = false;
  int _seq = 0;
  late final ProviderContainer container = makeContainer(overrides: overrides);

  _Rig({AssistantPhase phase = AssistantPhase.idle, this.lookupOn = true})
    : assistant = _Assistant(phase);

  List<Override> get overrides => [
    devPhoneCameraProvider.overrideWith((ref) => camera),
    sharedPhoneCameraBusyProvider.overrideWithValue(() => sharedBusy),
    barcodeReaderProvider.overrideWithValue(reader),
    assistantControllerProvider.overrideWith(() => assistant),
    productLookupControllerProvider.overrideWithValue(
      ProductLookupController(
        port: port,
        settings: () => UserSettings(
          productLookupEnabled: lookupOn,
          allergenProfile: const ['en:milk'],
        ),
      ),
    ),
  ];

  late final ProviderSubscription<DevBarcodeScanState> sub = container.listen(
    devBarcodeScanProvider,
    (_, _) {},
  );

  DevBarcodeScanState get state => sub.read();

  DevBarcodeScanController get controller {
    sub;
    return container.read(devBarcodeScanProvider.notifier);
  }

  Future<void> emit() async {
    push();
    await pumpEventQueue();
  }

  void push() => camera.controller.add(
    CameraFrame(
      sequence: ++_seq,
      receivedAt: DateTime(2026),
      jpegBytes: Uint8List.fromList([1, 2, 3]),
      width: 480,
      height: 640,
    ),
  );
}

void main() {
  test('nothing opens before start', () async {
    final rig = _Rig();

    expect(rig.state.status, DevBarcodeScanStatus.idle);
    await pumpEventQueue();
    expect(rig.camera.starts, 0);
  });

  test(
    'keeps scanning empty frames, then reads, closes and looks up',
    () async {
      final rig = _Rig();

      await rig.controller.start();
      await rig.emit();
      expect(rig.state.status, DevBarcodeScanStatus.scanning);
      expect(rig.state.frames, 1);
      expect(rig.camera.acknowledged, [1]);

      rig.reader.next = const [_ean];
      await rig.emit();

      expect(rig.state.status, DevBarcodeScanStatus.done);
      expect(rig.state.barcode?.value, _ean.value);
      expect(rig.state.speech, contains('Dikkat: süt var.'));
      expect(rig.state.speech, contains('Nutella'));
      expect(rig.port.asked, [_ean.value]);
      expect(rig.camera.running, isFalse);
    },
  );

  test('lookup off: says so and sends nothing', () async {
    final rig = _Rig(lookupOn: false)..reader.next = const [_ean];

    await rig.controller.start();
    await rig.emit();

    expect(rig.state.speech, contains('kapalı'));
    expect(rig.port.asked, isEmpty);
  });

  test('a QR code is never sent', () async {
    final rig = _Rig()
      ..reader.next = const [
        BarcodeResult(value: '12345678', format: 'qrCode'),
      ];

    await rig.controller.start();
    await rig.emit();

    expect(rig.state.status, DevBarcodeScanStatus.done);
    expect(rig.port.asked, isEmpty);
  });

  test('several codes: only the product code is looked up', () async {
    final rig = _Rig()
      ..reader.next = const [
        BarcodeResult(value: '12345678901234', format: 'itf'),
        _ean,
      ];

    await rig.controller.start();
    await rig.emit();

    expect(rig.state.barcode, _ean);
    expect(rig.port.asked, [_ean.value]);
  });

  test('a non-product format with digits is never sent', () async {
    final rig = _Rig()
      ..reader.next = const [
        BarcodeResult(value: '3017620422003', format: 'code128'),
      ];

    await rig.controller.start();
    await rig.emit();

    expect(rig.state.status, DevBarcodeScanStatus.done);
    expect(rig.port.asked, isEmpty);
  });

  test('a failed read does not end the scan', () async {
    final rig = _Rig()..reader.fail = true;

    await rig.controller.start();
    await rig.emit();
    expect(rig.state.status, DevBarcodeScanStatus.scanning);

    rig.reader
      ..fail = false
      ..next = const [_ean];
    await rig.emit();
    expect(rig.state.status, DevBarcodeScanStatus.done);
  });

  test('busy: assistant, its camera or the other test', () async {
    final running = _Rig(phase: AssistantPhase.running);
    final shared = _Rig()..sharedBusy = true;
    final other = _Rig()..camera.running = true;

    for (final rig in [running, shared, other]) {
      await rig.controller.start();
      expect(rig.state.status, DevBarcodeScanStatus.busy);
      expect(rig.camera.starts, 0);
      expect(rig.camera.stops, 0);
    }
  });

  test('assistant starting closes the camera', () async {
    final rig = _Rig();

    await rig.controller.start();
    rig.assistant.setPhase(AssistantPhase.starting);
    await pumpEventQueue();

    expect(rig.camera.running, isFalse);
    expect(rig.state.status, DevBarcodeScanStatus.idle);
  });

  test('stopped while opening: camera is closed again', () async {
    final rig = _Rig()..camera.opening = Completer<void>();
    final start = rig.controller.start();

    rig.controller.stop();
    rig.camera.opening!.complete();
    await start;

    expect(rig.camera.running, isFalse);
    expect(rig.state.status, DevBarcodeScanStatus.idle);
  });

  test('camera error shows the reason', () async {
    final rig = _Rig()..camera.failStart = StateError('izin yok');

    await rig.controller.start();

    expect(rig.state.status, DevBarcodeScanStatus.cameraError);
    expect(rig.state.message, 'izin yok');
  });

  test('dispose closes the camera', () async {
    final rig = _Rig();

    await rig.controller.start();
    rig.sub.close();
    await pumpEventQueue();

    expect(rig.camera.running, isFalse);
  });

  test('no barcode: closes after the limit', () {
    fakeAsync((async) {
      final rig = _Rig();

      rig.controller.start();
      async.flushMicrotasks();
      async.elapse(kDevBarcodeScanLimit);

      expect(rig.state.status, DevBarcodeScanStatus.notFound);
      expect(rig.camera.running, isFalse);
    });
  });

  testWidgets('section: hidden without developer options, else button', (
    tester,
  ) async {
    for (final visible in [false, true]) {
      final rig = _Rig();

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ...rig.overrides,
            developerOptionsVisibleProvider.overrideWithValue(visible),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DevBarcodeScanSection()),
          ),
        ),
      );

      expect(
        find.text('Barkod testini başlat'),
        visible ? findsOneWidget : findsNothing,
      );

      if (visible) {
        await tester.tap(find.text('Barkod testini başlat'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Barkod testini durdur'), findsOneWidget);

        await tester.tap(find.text('Barkod testini durdur'));
        await tester.pump();
        expect(rig.camera.running, isFalse);
      }
    }
  });
}
