import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/pipeline/obstacle_reporter.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';

import '../fakes/fakes.dart';

FusedObstacle _obstacle(
  Direction direction,
  ThreatLevel level, {
  String? className,
}) {
  return FusedObstacle(
    direction: direction,
    level: level,
    source: className == null ? ObstacleSource.tofOnly : ObstacleSource.fused,
    className: className,
    distanceMm: 400,
  );
}

ObstacleReport _vision(List<FusedObstacle> obstacles) => ObstacleReport(
  kind: ReportKind.vision,
  obstacles: obstacles,
  frameSequence: 1,
);

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late StreamController<ObstacleReport> reports;
  late InMemoryEventLogRepository log;
  late AnnouncementQueue queue;
  late ObstacleReporter reporter;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    reports = StreamController<ObstacleReport>.broadcast();
    log = InMemoryEventLogRepository();
    queue = AnnouncementQueue(tts: FakeTts(), clock: () => now);
    reporter = ObstacleReporter(
      reports: reports.stream,
      haptic: FakeHaptic(),
      announcements: queue,
      logger: EventLogger(log, clock: () => now),
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await reporter.stop();
    await reports.close();
  });

  test('duyurulan engel olay günlüğüne yazılır', () async {
    reports.add(
      _vision([
        _obstacle(Direction.left, ThreatLevel.danger, className: 'chair'),
      ]),
    );
    await pumpEventQueue();

    final entry = log.entries.single;

    expect(entry.type, EventType.obstacle);
    expect(entry.severity, EventSeverity.critical);
    expect(entry.payload, {
      'direction': 'left',
      'level': 'danger',
      'class': 'chair',
      'distanceMm': 400,
      'source': 'fused',
    });
  });

  test('aynı engel cooldown içinde tekrar yazılmaz, sonra yazılır', () async {
    final report = _vision([
      _obstacle(Direction.left, ThreatLevel.warning, className: 'chair'),
    ]);

    reports.add(report);
    await pumpEventQueue();
    now = now.add(const Duration(seconds: 2));
    reports.add(report);
    await pumpEventQueue();

    expect(log.entries, hasLength(1));
    expect(log.entries.single.severity, EventSeverity.warning);

    now = now.add(const Duration(seconds: 3));
    reports.add(report);
    await pumpEventQueue();

    expect(log.entries, hasLength(2));
  });

  test('farklı yöndeki engel ayrı kayıt olur', () async {
    reports.add(
      _vision([
        _obstacle(Direction.left, ThreatLevel.warning, className: 'chair'),
        _obstacle(Direction.right, ThreatLevel.warning, className: 'chair'),
      ]),
    );
    await pumpEventQueue();

    expect(log.entries, hasLength(2));
  });

  test(
    'yalnızca sensör raporu (sınıfsız anons yok) günlüğe yazılmaz',
    () async {
      reports.add(
        ObstacleReport(
          kind: ReportKind.sensor,
          obstacles: [_obstacle(Direction.left, ThreatLevel.danger)],
        ),
      );
      await pumpEventQueue();

      expect(log.entries, isEmpty);
    },
  );
}
