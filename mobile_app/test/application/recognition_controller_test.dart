import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/recognition/recognition_controller.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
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

  test('varsayılan frameTimeout uygulama sabitine eşit', () {
    final defaults = RecognitionController(
      frames: frames,
      detector: detector,
      announcements: queue,
      repository: repository,
      mode: FakeModePort(),
    );

    expect(defaults.frameTimeout, kAppCaptureTimeout);
  });

  test('nesneleri sayıp Türkçe özetler, sesli okur ve kaydeder', () async {
    detector.autoResult = [
      detectionAt('person', 0.1, 0.3),
      detectionAt('person', 0.5, 0.7),
      detectionAt('chair', 0.4, 0.6),
    ];

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, [
      'Üç nesne. Solda insan, 90 santim. Önde insan, 1,5 metre. '
          'Önde sandalye.',
    ]);

    final record = repository.records.single;

    expect(record.kind, RecognitionKind.object);
    expect(record.trigger, RecognitionTrigger.buttonSingle);
    expect(record.mode, OperatingMode.saver);
    expect(
      record.summary,
      'Üç nesne. Solda insan, 90 santim. Önde insan, 1,5 metre. '
      'Önde sandalye.',
    );
    expect(record.confidence, 0.8);
    expect(record.tofLeftMm, 900);
    expect(record.tofRightMm, 1500);
    expect(record.latencyMs, isNotNull);
    expect((record.payload['detections'] as List), hasLength(3));
    expect((record.payload['objects'] as List).first, {
      'class': 'person',
      'confidence': 0.8,
      'hedged': false,
      'direction': 'left',
      'distanceMm': 900,
    });
  });

  test('hiçbir şey bulunamazsa bunu söyler ve yine kaydeder', () async {
    detector.autoResult = [];

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ['Tanınan nesne yok.']);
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

    expect(tts.spoken, ['Görüntü alınamadı. Tekrar deneyin.']);
    expect(controller.lastFailure, 'Görüntü alınamadı. Tekrar deneyin.');
    expect(repository.records, isEmpty);
  });

  test('kamera çalışmıyorsa (StateError) asistanı başlatmayı söyler', () async {
    frames.requestCaptureError = StateError('Cihaz bağlı değil.');

    await controller.recognise();
    await pumpEventQueue();

    expect(tts.spoken, ["Önce Başlat'a basın."]);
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

    expect(tts.spoken.single, startsWith('Altı nesne. '));
    expect(tts.spoken.single, endsWith(' 1 nesne daha.'));
  });

  group('güven katmanları', () {
    Detection at(String name, double confidence) => Detection(
      className: name,
      confidence: confidence,
      box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.9),
    );

    test('düşük güvenli (0.26) tespit okunmaz; "Tanınan nesne yok."', () async {
      detector.autoResult = [at('microwave', 0.26), at('person', 0.26)];

      await controller.recognise();
      await pumpEventQueue();

      expect(tts.spoken, ['Tanınan nesne yok.']);
    });

    test('orta bant "muhtemelen", yüksek bant düz söylenir', () async {
      detector.autoResult = [at('chair', 0.40), at('couch', 0.70)];

      await controller.recognise();
      await pumpEventQueue();

      expect(tts.spoken.single, contains('muhtemelen sandalye'));
      expect(tts.spoken.single, contains('koltuk'));
      expect(tts.spoken.single, isNot(contains('muhtemelen koltuk')));
    });

    test('sınıfa özel yüksek eşik: insan 0.52 yalnızca "muhtemelen"', () async {
      detector.autoResult = [at('person', 0.52)];

      await controller.recognise();
      await pumpEventQueue();

      expect(tts.spoken.single, contains('muhtemelen insan'));
    });
  });
}
