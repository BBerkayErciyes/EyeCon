import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/domain/entities/announcement.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeFrameSource frames;
  late FakeTextReader reader;
  late FakeTts tts;
  late ProviderContainer container;

  TextReadingController controller() =>
      container.read(textReadingControllerProvider.notifier);

  TextReadingState current() => container.read(textReadingControllerProvider);

  setUp(() {
    frames = FakeFrameSource()
      ..onRequestCapture =
          () => frames.controller.add(frameAt(1, DateTime.now()));
    reader = FakeTextReader();
    tts = FakeTts();
    container = ProviderContainer(
      overrides: [
        frameSourceProvider.overrideWithValue(frames),
        textReaderProvider.overrideWithValue(reader),
        ttsProvider.overrideWithValue(tts),
      ],
    );
  });

  tearDown(() {
    TextReadingController.frameTimeout = const Duration(seconds: 4);
    container.dispose();
  });

  test('başlangıçta boşta', () {
    expect(current().phase, TextReadingPhase.idle);
    expect(current().isBusy, isFalse);
  });

  test('kareyi alır, OCR\'dan geçirir, metni temizleyip kritik öncelikle okutur',
      () async {
    reader.result = 'Merhaba\n  dünya  ';

    await controller().readText();
    await pumpEventQueue();

    expect(current().phase, TextReadingPhase.done);
    expect(current().text, 'Merhaba dünya');
    expect(reader.seen.single, [1]);
    expect(tts.spoken, ['Merhaba dünya']);
  });

  test('okuma, konuşan düşük öncelikli mesajı keser', () async {
    final queue = container.read(announcementQueueProvider);

    queue.enqueue(
      const Announcement(key: 'info', text: 'Önde sandalye, 2 metre'),
    );
    reader.result = 'Yazı';

    await controller().readText();
    await pumpEventQueue();

    expect(tts.stopCount, 1);
    expect(tts.spoken, ['Önde sandalye, 2 metre', 'Yazı']);
  });

  test('metin yoksa "Metin bulunamadı." gösterilir ve okunur', () async {
    reader.result = '  \n ';

    await controller().readText();
    await pumpEventQueue();

    expect(current().phase, TextReadingPhase.done);
    expect(current().text, isEmpty);
    expect(current().message, 'Metin bulunamadı.');
    expect(tts.spoken, ['Metin bulunamadı.']);
  });

  test('çok uzun metin sesli okumada kısaltılır, ekranda tam kalır', () async {
    final longText = List.filled(200, 'kelime').join(' ');

    reader.result = longText;

    await controller().readText();
    await pumpEventQueue();

    expect(current().text, longText);
    expect(tts.spoken.single.length, lessThan(560));
    expect(tts.spoken.single, endsWith('Metnin devamı ekranda.'));
  });

  test('kamera çalışmıyorsa "Önce asistanı başlatın." denir', () async {
    frames.requestCaptureError = StateError('Telefon kamerası çalışmıyor.');

    await controller().readText();
    await pumpEventQueue();

    expect(current().phase, TextReadingPhase.failed);
    expect(current().message, 'Önce asistanı başlatın.');
    expect(tts.spoken, ['Önce asistanı başlatın.']);
    expect(reader.calls, 0);
  });

  test('kare gelmezse zaman aşımı hatası verir', () async {
    TextReadingController.frameTimeout = const Duration(milliseconds: 30);
    frames.onRequestCapture = null;

    await controller().readText();
    await pumpEventQueue();

    expect(current().phase, TextReadingPhase.failed);
    expect(current().message, 'Kamera karesi alınamadı.');
  });

  test('OCR hatası "Metin okunamadı." olarak bildirilir', () async {
    reader.failWith = Exception('ml kit çöktü');

    await controller().readText();
    await pumpEventQueue();

    expect(current().phase, TextReadingPhase.failed);
    expect(current().message, 'Metin okunamadı.');
  });

  test('meşgulken ikinci istek yok sayılır', () async {
    reader.gate = Completer<void>();
    reader.result = 'Yazı';

    final first = controller().readText();
    await pumpEventQueue();

    expect(current().isBusy, isTrue);

    await controller().readText();

    reader.gate!.complete();
    await first;

    expect(reader.calls, 1);
  });

  test('art arda okumalar cooldown\'a takılmaz', () async {
    reader.result = 'Yazı';

    await controller().readText();
    tts.finishCurrent();
    await pumpEventQueue();

    await controller().readText();
    await pumpEventQueue();

    expect(tts.spoken, ['Yazı', 'Yazı']);
  });
}
