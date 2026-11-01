import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeFrameSource frames;
  late FakeDetector detector;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late InMemoryRecognitionRepository repository;
  late RecognitionController controller;

  setUp(() {
    frames = FakeFrameSource();
    frames.onRequestCapture = () => frames.controller.add(
          frameAt(1, DateTime.now(), tofLeftMm: 900, tofRightMm: 1500),
        );
    detector = FakeDetector();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts);
    repository = InMemoryRecognitionRepository();
    controller = RecognitionController(
      frames: frames,
      detector: detector,
      announcements: queue,
      repository: repository,
      mode: FakeModePort()
        ..state = const ModeState(
          power: PowerState.active,
          effective: OperatingMode.saver,
        ),
      frameTimeout: const Duration(milliseconds: 200),
    );
  });

  tearDown(() => queue.dispose());

  test('nesneleri sayıp Türkçe özetler, sesli okur ve kaydeder', () async {
    detector.autoResult = [
      detectionAt('person', 0.1, 0.3),
      detectionAt('person', 0.5, 0.7),
      detectionAt('chair', 0.4, 0.6),
    ];

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ['Görüntüde: 2 insan, sandalye.']);

    final record = repository.records.single;

    expect(record.kind, RecognitionKind.object);
    expect(record.trigger, RecognitionTrigger.buttonSingle);
    expect(record.mode, OperatingMode.saver);
    expect(record.summary, 'Görüntüde: 2 insan, sandalye.');
    expect(record.confidence, 0.8);
    expect(record.tofLeftMm, 900);
    expect(record.tofRightMm, 1500);
    expect(record.latencyMs, isNotNull);
    expect((record.payload['detections'] as List), hasLength(3));
  });

  test('hiçbir şey bulunamazsa bunu söyler ve yine kaydeder', () async {
    detector.autoResult = [];

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ['Tanınan bir şey yok.']);
    expect(repository.records.single.confidence, isNull);
  });

  test('dedektör meşgulse kaydetmez ve söyler', () async {
    final pending = controller.recognise();
    await pumpEventQueue();

    detector.calls.single.complete(null);
    await pending;
    await pumpEventQueue();

    expect(tts.spoken, ['Analiz meşgul, tekrar deneyin.']);
    expect(repository.records, isEmpty);
  });

  test('kare gelmezse zaman aşımı bildirilir', () async {
    frames.onRequestCapture = null;

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ['Kamera karesi alınamadı.']);
    expect(repository.records, isEmpty);
  });

  test('kamera çalışmıyorsa (StateError) asistanı başlatmayı söyler', () async {
    frames.requestCaptureError = StateError('Cihaz bağlı değil.');

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ['Önce asistanı başlatın.']);
  });

  test('sürerken gelen ikinci çağrı yok sayılır', () async {
    detector.autoResult = [detectionAt('cup', 0.1, 0.2)];

    final first = controller.recognise();
    final second = controller.recognise();

    await Future.wait([first, second]);
    await pumpEventQueue();

    expect(repository.records, hasLength(1));
  });

  test('en çok beş grup okunur', () async {
    detector.autoResult = [
      for (final name in ['person', 'chair', 'cup', 'book', 'bottle', 'bed'])
        detectionAt(name, 0.1, 0.2),
    ];

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken.single.split(',').length, 5);
  });
}
