import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';

import '../fakes/fakes.dart';

FusedObstacle _obstacle(
  Direction direction,
  ThreatLevel level, {
  String? className,
  int distanceMm = 400,
}) {
  return FusedObstacle(
    direction: direction,
    level: level,
    source: className == null ? ObstacleSource.tofOnly : ObstacleSource.fused,
    className: className,
    distanceMm: distanceMm,
  );
}

ObstacleReport _sensor(List<FusedObstacle> obstacles) =>
    ObstacleReport(kind: ReportKind.sensor, obstacles: obstacles);

ObstacleReport _vision(List<FusedObstacle> obstacles) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: obstacles,
  frameSequence: 1,
);

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late StreamController<ObstacleReport> reports;
  late FakeHaptic haptic;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late ObstacleReporter reporter;
  var held = false;

  setUp(() {
    held = false;
    now = DateTime(2026, 1, 1, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    haptic = FakeHaptic();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, clock: () => now);
    reporter = ObstacleReporter(
      reports: reports.stream,
      haptic: haptic,
      announcements: queue,
      isHeld: () => held,
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await reporter.stop();
    await reports.close();
  });

  test('sensor raporu: titreşim gider, ses okunmaz', () async {
    reports.add(_sensor([_obstacle(Direction.left, ThreatLevel.danger)]));
    await pumpEventQueue();

    expect(haptic.sent.single.side, HapticSide.left);
    expect(haptic.sent.single.pattern, HapticPattern.rapid);
    expect(tts.spoken, isEmpty);
  });

  test('anons, raporu doğuran kare zamanını taşır; titreşim sayılır', () async {
    final started = <DateTime?>[];
    queue.started.listen(
      (event) => started.add(event.announcement.triggeredAt),
    );

    final trigger = DateTime(2026, 1, 1, 11, 59, 59);

    reports.add(
      ObstacleReport(
        kind: ReportKind.vision,
        obstacles: [
          _obstacle(Direction.left, ThreatLevel.danger, className: 'chair'),
        ],
        frameSequence: 1,
        triggeredAt: trigger,
      ),
    );
    await pumpEventQueue();

    expect(started, [trigger]);
    expect(reporter.hapticSent, 1);
  });

  test('vision raporu: hem titreşim hem Türkçe sesli mesaj', () async {
    reports.add(
      _vision([
        _obstacle(Direction.left, ThreatLevel.danger, className: 'chair'),
      ]),
    );
    await pumpEventQueue();

    expect(haptic.sent.single.side, HapticSide.left);
    expect(tts.spoken, ['Dikkat! Solda sandalye, 40 santim']);
  });

  test('aynı titreşim süresi dolmadan tekrar gönderilmez', () async {
    final report = _sensor([_obstacle(Direction.left, ThreatLevel.danger)]);

    reports.add(report);
    await pumpEventQueue();

    now = now.add(const Duration(milliseconds: 100));
    reports.add(report);
    await pumpEventQueue();

    expect(haptic.sent, hasLength(1));

    now = now.add(const Duration(milliseconds: 600));
    reports.add(report);
    await pumpEventQueue();

    expect(haptic.sent, hasLength(2));
  });

  test('seviye yükselince farklı desen hemen gönderilir', () async {
    reports.add(_sensor([_obstacle(Direction.left, ThreatLevel.warning)]));
    await pumpEventQueue();

    now = now.add(const Duration(milliseconds: 50));
    reports.add(_sensor([_obstacle(Direction.left, ThreatLevel.danger)]));
    await pumpEventQueue();

    expect(haptic.sent.map((c) => c.pattern), [
      HapticPattern.doublePulse,
      HapticPattern.rapid,
    ]);
  });

  test('cihaz bağlı değilken titreşim hatası sesi engellemez', () async {
    haptic.connected = false;

    reports.add(
      _vision([
        _obstacle(Direction.right, ThreatLevel.warning, className: 'person'),
      ]),
    );
    await pumpEventQueue();

    expect(reporter.hapticFailures, 1);
    expect(tts.spoken, ['Sağda insan, 40 santim']);
  });

  test(
    'rapor başına en fazla maxAnnouncementsPerReport mesaj kuyruğa girer',
    () async {
      reports.add(
        _vision([
          _obstacle(Direction.left, ThreatLevel.danger, className: 'chair'),
          _obstacle(Direction.center, ThreatLevel.warning, className: 'person'),
          _obstacle(Direction.right, ThreatLevel.info, className: 'dog'),
        ]),
      );
      await pumpEventQueue();

      // 1 konuşuluyor + 1 bekliyor; üçüncü hiç kuyruğa girmedi.
      expect(tts.spoken, hasLength(1));
      expect(queue.pendingCount, 1);
    },
  );

  test('engel yoksa hiçbir şey gönderilmez', () async {
    reports.add(_vision([]));
    await pumpEventQueue();

    expect(haptic.sent, isEmpty);
    expect(tts.spoken, isEmpty);
  });

  group('okuma sürerken tutma', () {
    test(
      'uyarı ve bilgi anonsları tutulur, Danger geçer, titreşim sürer',
      () async {
        held = true;

        reports.add(
          _vision([
            _obstacle(Direction.left, ThreatLevel.warning, className: 'chair'),
            _obstacle(Direction.right, ThreatLevel.info, className: 'person'),
            _obstacle(Direction.center, ThreatLevel.danger, className: 'door'),
          ]),
        );
        await pumpEventQueue();

        expect(tts.spoken, hasLength(1));
        expect(tts.spoken.single, startsWith('Dikkat!'));
        expect(haptic.sent, isNotEmpty);
      },
    );

    test('tutma bırakılınca anonslar yeniden konuşulur', () async {
      held = true;
      reports.add(
        _vision([
          _obstacle(Direction.left, ThreatLevel.warning, className: 'chair'),
        ]),
      );
      await pumpEventQueue();

      expect(tts.spoken, isEmpty);

      held = false;
      reports.add(
        _vision([
          _obstacle(Direction.left, ThreatLevel.warning, className: 'chair'),
        ]),
      );
      await pumpEventQueue();

      expect(tts.spoken, hasLength(1));
    });
  });
}
