import '../entities/announcement.dart';
import '../entities/direction.dart';
import '../entities/distance_band.dart';
import '../entities/fused_obstacle.dart';
import '../entities/threat_level.dart';
import 'item_finder.dart';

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

/// Engelden Türkçe sesli mesaj üretir (ör. "Solda sandalye, 40 santim").
/// Saf iş mantığı: TTS veya kuyruk bilmez.
class ObstacleAnnouncementFormatter {
  /// Sınıfı bilinmeyen (yalnız ToF) engellerin adı.
  static const String unknownLabel = 'engel';

  const ObstacleAnnouncementFormatter();

  /// `none` seviyesi için null döner.
  Announcement? format(FusedObstacle obstacle) {
    final priority = _priorityOf(obstacle.level);

    if (priority == null) return null;

    final label = labelOf(obstacle);
    final parts = [
      '${_directionPhrase(obstacle.direction)} $label',
      if (obstacle.distanceMm != null)
        distanceText(obstacle.distanceMm!)
      else if (obstacle.estimatedBand != null)
        bandText(obstacle.estimatedBand!),
    ];
    final sentence = parts.join(', ');

    return Announcement(
      key: '${obstacle.direction.name}:$label',
      text: obstacle.level == ThreatLevel.danger
          ? 'Dikkat! $sentence'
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
      'Solda ve sağda $unknownLabel',
      if (nearest != null) distanceText(nearest),
    ].join(', ');

    return Announcement(
      key: 'left+right:$unknownLabel',
      text: 'Dikkat! $sentence',
      priority: AnnouncementPriority.critical,
      urgent: true,
    );
  }

  String labelOf(FusedObstacle obstacle) {
    final label = labelForClass(obstacle.className);

    return obstacle.hedged && obstacle.className != null
        ? 'muhtemelen $label'
        : label;
  }

  /// COCO sınıf adının Türkçesi; bilinmeyen sınıf olduğu gibi, null "engel".
  String labelForClass(String? className) {
    if (className == null) return unknownLabel;

    return _turkishLabels[className] ?? className;
  }

  /// "Eşya bul" modunda bulunan nesne için mesaj ("Aranan şişe sağda, 1 metre").
  /// Aranan nesne kullanıcının ilgilendiği tek şey olduğundan kritik önceliktedir.
  Announcement formatFound(FoundItem item) {
    final label = labelForClass(item.className);
    final parts = [
      'Aranan $label ${_directionWord(item.direction)}',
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
        return 'solda';
      case Direction.right:
        return 'sağda';
      case Direction.center:
        return 'önde';
    }
  }

  /// Image-based distance is always "yaklaşık" and always a range, never a point.
  String bandText(DistanceBand band) {
    switch (band) {
      case DistanceBand.veryClose:
        return 'yaklaşık 1 metreden yakın';
      case DistanceBand.close:
        return 'yaklaşık 1 ile 2 metre';
      case DistanceBand.medium:
        return 'yaklaşık 2 ile 4 metre';
      case DistanceBand.far:
        return 'yaklaşık 4 metreden uzak';
    }
  }

  /// 1 m altı 10 cm adımlarla "santim", üstü yarım metre adımlarla "metre".
  String distanceText(int mm) {
    if (mm < 1000) {
      final cm = ((mm / 100).round() * 10).clamp(10, 100);

      return cm >= 100 ? '1 metre' : '$cm santim';
    }

    final meters = (mm / 500).round() / 2;
    final whole = meters == meters.truncate();

    return '${whole ? meters.truncate() : meters.toString().replaceAll('.', ',')} metre';
  }

  String _directionPhrase(Direction direction) {
    switch (direction) {
      case Direction.left:
        return 'Solda';
      case Direction.right:
        return 'Sağda';
      case Direction.center:
        return 'Önde';
    }
  }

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
