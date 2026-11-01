import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeFrameSource source;
  final now = DateTime(2026, 5, 1);

  setUp(() => source = FakeFrameSource());

  const timeout = Duration(milliseconds: 100);

  test('kimlik kullanmayan kaynak: istekten sonraki ilk kare alınır', () async {
    source.onRequestCapture = () => source.controller.add(frameAt(1, now));

    final frame = await captureFrame(
      source,
      CaptureResolution.vga,
      timeout: timeout,
    );

    expect(frame.sequence, 1);
  });

  test('kimlikli kaynak: akış kareleri atlanır, istenen kare alınır', () async {
    source.captureRequestId = 7;
    source.onRequestCapture = () {
      // Akıştan gelen ilgisiz kareler (Full mod) ve başka bir isteğin karesi.
      source.controller
        ..add(frameAt(1, now))
        ..add(frameAt(2, now, requestId: 3))
        ..add(frameAt(3, now, requestId: 7))
        ..add(frameAt(4, now));
    };

    final frame = await captureFrame(
      source,
      CaptureResolution.svga,
      timeout: timeout,
    );

    expect(frame.sequence, 3);
    expect(frame.requestId, 7);
  });

  test('istek döndükten sonra gelen kare de eşleşir', () async {
    source.captureRequestId = 9;

    final future = captureFrame(
      source,
      CaptureResolution.svga,
      timeout: timeout,
    );

    await pumpEventQueue();

    source.controller
      ..add(frameAt(1, now))
      ..add(frameAt(2, now, requestId: 9));

    expect((await future).sequence, 2);
  });

  test('yalnızca ilgisiz kareler gelirse zaman aşımı', () async {
    source.captureRequestId = 5;
    source.onRequestCapture = () => source.controller.add(frameAt(1, now));

    await expectLater(
      captureFrame(source, CaptureResolution.svga, timeout: timeout),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('istek hatası olduğu gibi iletilir', () async {
    source.requestCaptureError = StateError('Cihaz bağlı değil.');

    await expectLater(
      captureFrame(source, CaptureResolution.vga, timeout: timeout),
      throwsA(isA<StateError>()),
    );
  });

  test('iş bitince kare akışı dinlemesi bırakılır', () async {
    source.onRequestCapture = () => source.controller.add(frameAt(1, now));

    await captureFrame(source, CaptureResolution.vga, timeout: timeout);
    await pumpEventQueue();

    expect(source.controller.hasListener, isFalse);
  });
}
