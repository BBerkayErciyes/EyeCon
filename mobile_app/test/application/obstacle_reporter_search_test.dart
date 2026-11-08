import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';

import '../fakes/fakes.dart';

void main() {
  var now = DateTime(2026, 1, 1, 12);
  String? target;
  late StreamController<ObstacleReport> reports;
  late FakeHaptic haptic;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late ObstacleReporter reporter;

  ObstacleReport vision({
    List<FusedObstacle> obstacles = const [],
    List<Detection> detections = const [],
  }) {
    return ObstacleReport(
      kind: ReportKind.vision,
      obstacles: obstacles,
      detections: detections,
      frameSequence: 1,
      triggeredAt: now,
    );
  }

  const danger = FusedObstacle(
    direction: Direction.left,
    level: ThreatLevel.danger,
    source: ObstacleSource.fused,
    distanceMm: 400,
    className: 'chair',
  );

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    target = 'bottle';
    reports = StreamController<ObstacleReport>.broadcast();
    haptic = FakeHaptic();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
    reporter = ObstacleReporter(
      reports: reports.stream,
      haptic: haptic,
      announcements: queue,
      searchTarget: () => target,
      distanceOf: (_) => 1000,
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await reporter.stop();
    await reports.close();
  });

  test(
    'arama modunda diğer engeller yok sayılır: titreşim ve ses yok',
    () async {
      reports.add(
        vision(
          obstacles: [danger],
          detections: [detectionAt('chair', 0.05, 0.4)],
        ),
      );
      reports.add(
        const ObstacleReport(kind: ReportKind.sensor, obstacles: [danger]),
      );
      await pumpEventQueue();

      expect(haptic.sent, isEmpty);
      expect(tts.spoken, isEmpty);
    },
  );

  test(
    'aranan nesne kadrajdaysa yönü ve mesafesi söylenir, özel titreşim çalar',
    () async {
      reports.add(vision(detections: [detectionAt('bottle', 0.7, 0.9)]));
      await pumpEventQueue();

      expect(tts.spoken, ['Aranan şişe sağda, 1 metre']);
      expect(haptic.sent, hasLength(1));
      expect(haptic.sent.single.side, HapticSide.right);
      expect(haptic.sent.single.pattern, HapticPattern.pulse);
      expect(haptic.sent.single.intensity, 255);
    },
  );

  test(
    'nesne eşik dışında (engel olmayan) bir mesafedeyse de bulunur',
    () async {
      // Tehdit listesi boş: nesne 2 m'den uzakta olsa da kadrajdaysa bildirilir.
      reports.add(
        vision(
          obstacles: const [],
          detections: [detectionAt('bottle', 0.4, 0.6)],
        ),
      );
      await pumpEventQueue();

      expect(tts.spoken, ['Aranan şişe önde, 1 metre']);
      expect(haptic.sent.single.side, HapticSide.both);
    },
  );

  test('füzyonun ölçtüğü mesafe varsa tahmin yerine o kullanılır', () async {
    reports.add(
      vision(
        obstacles: const [
          FusedObstacle(
            direction: Direction.right,
            level: ThreatLevel.warning,
            source: ObstacleSource.fused,
            distanceMm: 1500,
            className: 'bottle',
          ),
        ],
        detections: [detectionAt('bottle', 0.7, 0.9)],
      ),
    );
    await pumpEventQueue();

    expect(tts.spoken, ['Aranan şişe sağda, 1,5 metre']);
  });

  test('aranan nesne yoksa hiçbir şey olmaz', () async {
    reports.add(vision(detections: [detectionAt('person', 0.4, 0.6)]));
    await pumpEventQueue();

    expect(haptic.sent, isEmpty);
    expect(tts.spoken, isEmpty);
  });

  test('titreşim aralık dolmadan tekrarlanmaz, dolunca tekrarlanır', () async {
    final report = vision(detections: [detectionAt('bottle', 0.7, 0.9)]);

    reports.add(report);
    await pumpEventQueue();

    now = now.add(const Duration(milliseconds: 600));
    reports.add(report);
    await pumpEventQueue();

    expect(haptic.sent, hasLength(1));

    now = now.add(const Duration(seconds: 1));
    reports.add(report);
    await pumpEventQueue();

    expect(haptic.sent, hasLength(2));
  });

  test('arama kapanınca normal engel davranışı geri gelir', () async {
    target = null;

    reports.add(
      vision(
        obstacles: [danger],
        detections: [detectionAt('chair', 0.05, 0.4)],
      ),
    );
    await pumpEventQueue();

    expect(haptic.sent.single.side, HapticSide.left);
    expect(tts.spoken, ['Dikkat! Solda sandalye, 40 santim']);
  });

  test('hedef çalışırken değiştirilebilir', () async {
    target = 'chair';

    reports.add(vision(detections: [detectionAt('bottle', 0.7, 0.9)]));
    await pumpEventQueue();

    expect(tts.spoken, isEmpty);

    reports.add(vision(detections: [detectionAt('chair', 0.05, 0.3)]));
    await pumpEventQueue();

    expect(tts.spoken, ['Aranan sandalye solda, 1 metre']);
  });
}
