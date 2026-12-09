import '../entities/announcement.dart';
import '../entities/direction.dart';
import '../entities/distance_band.dart';
import '../entities/fused_obstacle.dart';
import '../entities/threat_level.dart';
import 'item_finder.dart';
import '../localization/app_language.dart';

const Map<String, String> _turkishLabels = {
  'person': 'insan',
  'bicycle': 'bisiklet',
  'car': 'araba',
  'motorcycle': 'motosiklet',
  'bus': 'otobüs',
  'truck': 'kamyon',
  'traffic light': 'trafik ışığı',
  'fire hydrant': 'yangın musluğu',
  'stop sign': 'dur levhası',
  'bench': 'bank',
  'dog': 'köpek',
  'cat': 'kedi',
  'backpack': 'sırt çantası',
  'umbrella': 'şemsiye',
  'suitcase': 'bavul',
  'bottle': 'şişe',
  'cup': 'bardak',
  'chair': 'sandalye',
  'couch': 'koltuk',
  'potted plant': 'saksı',
  'bed': 'yatak',
  'dining table': 'masa',
  'toilet': 'tuvalet',
  'tv': 'televizyon',
  'laptop': 'bilgisayar',
  'cell phone': 'telefon',
  'book': 'kitap',
  'sink': 'lavabo',
  'refrigerator': 'buzdolabı',
  // EyeCon 89-class model (spoken short forms). Trained: classes 80-83.
  'stairs_up': 'merdiven yukarı',
  'stairs_down': 'merdiven aşağı',
  'curb': 'kaldırım kenarı',
  'pole': 'direk',
  // UNTRAINED (84-88): never spoken (policy.untrainedClasses); names kept for later.
  'sign': 'tabela',
  'pothole': 'çukur',
  'open_manhole': 'açık rögar',
  'barrier_bollard': 'bariyer',
  'trash_bin': 'çöp kutusu',
};

/// English names of the EyeCon classes; COCO names are already English and only
/// lose their underscores. Untrained classes are never spoken (kept for later).
const Map<String, String> _englishLabels = {
  'stairs_up': 'stairs up',
  'stairs_down': 'stairs down',
  'curb': 'curb',
  'pole': 'pole',
  'sign': 'sign',
  'pothole': 'pothole',
  'open_manhole': 'open manhole',
  'barrier_bollard': 'barrier',
  'trash_bin': 'trash bin',
};

/// Engelden Türkçe sesli mesaj üretir (ör. "Solda sandalye, 40 santim").
/// Saf iş mantığı: TTS veya kuyruk bilmez.
class ObstacleAnnouncementFormatter {
  /// Sınıfı bilinmeyen (yalnız ToF) engellerin adı.
  static String get unknownLabel => tr('engel', 'obstacle');

  const ObstacleAnnouncementFormatter();

  /// `none` seviyesi için null döner.
  Announcement? format(FusedObstacle obstacle) {
    final priority = _priorityOf(obstacle.level);

    if (priority == null) return null;

    final label = labelOf(obstacle);
    final parts = [
      // Word order differs: "Solda sandalye" / "Chair on the left".
      L10n.isEnglish
          ? '${_capitalized(label)} ${_directionWord(obstacle.direction)}'
          : '${_directionPhrase(obstacle.direction)} $label',
      if (obstacle.distanceMm != null)
        distanceText(obstacle.distanceMm!)
      else if (obstacle.estimatedBand != null)
        bandText(obstacle.estimatedBand!),
    ];
    final sentence = parts.join(', ');

    return Announcement(
      key: '${obstacle.direction.name}:$label',
      text: obstacle.level == ThreatLevel.danger
          ? tr('Dikkat! $sentence', 'Watch out! $sentence')
          : sentence,
      priority: priority,
      urgent: obstacle.level == ThreatLevel.danger,
    );
  }

  /// Left and right are both Danger in the same report: one utterance with the
  /// nearer distance ("Dikkat! Solda ve sağda engel, 40 santim"), so the second
  /// Danger does not wait behind (or cut) the first. Class names are not spoken.
  Announcement formatDangerPair(FusedObstacle left, FusedObstacle right) {
    final distances = [
      if (left.distanceMm != null) left.distanceMm!,
      if (right.distanceMm != null) right.distanceMm!,
    ];
    final nearest = distances.isEmpty
        ? null
        : distances.reduce((a, b) => a < b ? a : b);
    final sentence = [
      tr('Solda ve sağda $unknownLabel', 'Obstacles on the left and right'),
      if (nearest != null) distanceText(nearest),
    ].join(', ');

    return Announcement(
      key: 'left+right:$unknownLabel',
      text: tr('Dikkat! $sentence', 'Watch out! $sentence'),
      priority: AnnouncementPriority.critical,
      urgent: true,
    );
  }

  String labelOf(FusedObstacle obstacle) {
    final label = labelForClass(obstacle.className);

    return obstacle.hedged && obstacle.className != null
        ? tr('muhtemelen $label', 'probably $label')
        : label;
  }

  /// COCO sınıf adının Türkçesi; bilinmeyen sınıf olduğu gibi, null "engel".
  String labelForClass(String? className) {
    if (className == null) return unknownLabel;

    // COCO class names are already English.
    if (L10n.isEnglish) {
      return _englishLabels[className] ?? className.replaceAll('_', ' ');
    }

    return _turkishLabels[className] ?? className.replaceAll('_', ' ');
  }

  /// "Eşya bul" modunda bulunan nesne için mesaj ("Aranan şişe sağda, 1 metre").
  /// Aranan nesne kullanıcının ilgilendiği tek şey olduğundan kritik önceliktedir.
  Announcement formatFound(FoundItem item) {
    final label = labelForClass(item.className);
    final parts = [
      tr(
        'Aranan $label ${_directionWord(item.direction)}',
        '${_capitalized(label)} found ${_directionWord(item.direction)}',
      ),
      if (item.distanceMm != null) distanceText(item.distanceMm!),
    ];

    return Announcement(
      key: 'find:${item.className}:${item.direction.name}',
      text: parts.join(', '),
      priority: AnnouncementPriority.critical,
    );
  }

  String _directionWord(Direction direction) {
    switch (direction) {
      case Direction.left:
        return tr('solda', 'on the left');
      case Direction.right:
        return tr('sağda', 'on the right');
      case Direction.center:
        return tr('önde', 'ahead');
    }
  }

  /// Image-based distance is always "yaklaşık" and always a range, never a point.
  String bandText(DistanceBand band) {
    switch (band) {
      case DistanceBand.veryClose:
        return tr('yaklaşık 1 metreden yakın', 'closer than about 1 meter');
      case DistanceBand.close:
        return tr('yaklaşık 1 ile 2 metre', 'about 1 to 2 meters');
      case DistanceBand.medium:
        return tr('yaklaşık 2 ile 4 metre', 'about 2 to 4 meters');
      case DistanceBand.far:
        return tr('yaklaşık 4 metreden uzak', 'farther than about 4 meters');
    }
  }

  /// 1 m altı 10 cm adımlarla "santim", üstü yarım metre adımlarla "metre".
  String distanceText(int mm) {
    if (mm < 1000) {
      final cm = ((mm / 100).round() * 10).clamp(10, 100);

      return cm >= 100
          ? tr('1 metre', '1 meter')
          : tr('$cm santim', '$cm centimeters');
    }

    final meters = (mm / 500).round() / 2;
    final whole = meters == meters.truncate();

    if (L10n.isEnglish) {
      final value = whole ? '${meters.truncate()}' : '$meters';

      return value == '1' ? '1 meter' : '$value meters';
    }

    return '${whole ? meters.truncate() : meters.toString().replaceAll('.', ',')} metre';
  }

  String _directionPhrase(Direction direction) {
    switch (direction) {
      case Direction.left:
        return tr('Solda', 'On the left');
      case Direction.right:
        return tr('Sağda', 'On the right');
      case Direction.center:
        return tr('Önde', 'Ahead');
    }
  }

  static String _capitalized(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

  AnnouncementPriority? _priorityOf(ThreatLevel level) {
    switch (level) {
      case ThreatLevel.danger:
        return AnnouncementPriority.critical;
      case ThreatLevel.warning:
        return AnnouncementPriority.high;
      case ThreatLevel.info:
        return AnnouncementPriority.normal;
      case ThreatLevel.none:
        return null;
    }
  }
}
