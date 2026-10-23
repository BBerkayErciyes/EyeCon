import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/direction.dart';
import 'package:mobile_app/domain/services/item_finder.dart';
import 'package:mobile_app/domain/services/obstacle_announcement_formatter.dart';

void main() {
  const formatter = ObstacleAnnouncementFormatter();

  FoundItem item(String className, Direction direction, {int? distanceMm}) {
    return FoundItem(
      className: className,
      direction: direction,
      confidence: 0.8,
      distanceMm: distanceMm,
    );
  }

  test('yön ve mesafeyle: "Aranan şişe sağda, 1 metre"', () {
    final announcement = formatter.formatFound(
      item('bottle', Direction.right, distanceMm: 1000),
    );

    expect(announcement.text, 'Aranan şişe sağda, 1 metre');
    expect(announcement.priority, AnnouncementPriority.critical);
    expect(announcement.key, 'find:bottle:right');
  });

  test('mesafe bilinmiyorsa yalnızca yön söylenir', () {
    expect(
      formatter.formatFound(item('chair', Direction.left)).text,
      'Aranan sandalye solda',
    );
  });

  test('orta yön "önde" olarak söylenir; santim mesafesi kullanılır', () {
    expect(
      formatter
          .formatFound(item('cell phone', Direction.center, distanceMm: 450))
          .text,
      'Aranan telefon önde, 50 santim',
    );
  });

  test('labelForClass: Türkçe ad, bilinmeyen sınıf aynen, null "engel"', () {
    expect(formatter.labelForClass('person'), 'insan');
    expect(formatter.labelForClass('kite'), 'kite');
    expect(formatter.labelForClass(null), 'engel');
  });
}
