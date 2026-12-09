import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/entities/fused_obstacle.dart';
import 'package:mobile_app/domain/entities/threat_level.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';

/// English mode: class names are spoken without underscores.
void main() {
  const formatter = ObstacleAnnouncementFormatter();

  tearDown(() => L10n.current = AppLanguage.tr);

  FusedObstacle obstacle(String className) => FusedObstacle(
    direction: Direction.center,
    level: ThreatLevel.warning,
    source: ObstacleSource.fused,
    className: className,
    distanceMm: 800,
  );

  test('English: the EyeCon classes have plain names, no underscore', () {
    L10n.current = AppLanguage.en;

    expect(formatter.labelForClass('stairs_up'), 'stairs up');
    expect(formatter.labelForClass('stairs_down'), 'stairs down');
    expect(formatter.labelForClass('curb'), 'curb');
    expect(formatter.labelForClass('pole'), 'pole');
    expect(formatter.labelForClass('traffic light'), 'traffic light');
  });

  test('English: an unlisted class loses its underscores', () {
    L10n.current = AppLanguage.en;

    expect(formatter.labelForClass('some_new_class'), 'some new class');
  });

  test('English: the spoken sentence has no underscore', () {
    L10n.current = AppLanguage.en;

    final text = formatter.format(obstacle('stairs_down'))!.text;

    expect(text, contains('tairs down'));
    expect(text, isNot(contains('_')));
  });

  test('Turkish: names unchanged; unknown class has no underscore', () {
    expect(formatter.labelForClass('stairs_down'), 'merdiven aşağı');
    expect(formatter.labelForClass('some_new_class'), 'some new class');
  });
}
