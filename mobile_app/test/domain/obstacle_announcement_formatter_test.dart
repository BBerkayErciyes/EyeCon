import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';

FusedObstacle _obstacle(
  Direction direction,
  ThreatLevel level, {
  String? className,
  int? distanceMm,
}) {
  return FusedObstacle(
    direction: direction,
    level: level,
    source: ObstacleSource.fused,
    className: className,
    distanceMm: distanceMm,
  );
}

void main() {
  const formatter = ObstacleAnnouncementFormatter();

  test('uyarı: yön, Türkçe sınıf adı ve santim', () {
    final announcement = formatter.format(
      _obstacle(
        Direction.left,
        ThreatLevel.warning,
        className: 'chair',
        distanceMm: 400,
      ),
    )!;

    expect(announcement.text, 'Solda sandalye, 40 santim');
    expect(announcement.priority, AnnouncementPriority.high);
    expect(announcement.key, 'left:sandalye');
  });

  test('tehlike: "Dikkat!" öneki ve kritik öncelik', () {
    final announcement = formatter.format(
      _obstacle(
        Direction.right,
        ThreatLevel.danger,
        className: 'person',
        distanceMm: 300,
      ),
    )!;

    expect(announcement.text, 'Dikkat! Sağda insan, 30 santim');
    expect(announcement.priority, AnnouncementPriority.critical);
  });

  test('orta engel "Önde", sınıfsız engel "engel" der', () {
    final announcement = formatter.format(
      _obstacle(Direction.center, ThreatLevel.warning, distanceMm: 800),
    )!;

    expect(announcement.text, 'Önde engel, 80 santim');
    expect(announcement.key, 'center:engel');
  });

  test('mesafe yoksa (yalnız görüntü) mesafe söylenmez', () {
    final announcement = formatter.format(
      _obstacle(Direction.left, ThreatLevel.info, className: 'dog'),
    )!;

    expect(announcement.text, 'Solda köpek');
    expect(announcement.priority, AnnouncementPriority.normal);
  });

  test('bilinmeyen sınıf adı olduğu gibi söylenir', () {
    final announcement = formatter.format(
      _obstacle(Direction.left, ThreatLevel.info, className: 'kite'),
    )!;

    expect(announcement.text, 'Solda kite');
  });

  test('none seviyesi mesaj üretmez', () {
    expect(
      formatter.format(_obstacle(Direction.left, ThreatLevel.none)),
      isNull,
    );
  });

  test('mesafe yuvarlama: santim, 1 metre, yarım metre adımları', () {
    expect(formatter.distanceText(30), '10 santim');
    expect(formatter.distanceText(430), '40 santim');
    expect(formatter.distanceText(960), '1 metre');
    expect(formatter.distanceText(1000), '1 metre');
    expect(formatter.distanceText(1400), '1,5 metre');
    expect(formatter.distanceText(2000), '2 metre');
    expect(formatter.distanceText(2300), '2,5 metre');
  });
}
