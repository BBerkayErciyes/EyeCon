import '../entities/detection.dart';
import '../entities/direction.dart';
import '../localization/app_language.dart';
import 'detection_policy.dart';
import 'fusion_config.dart';
import 'obstacle_announcement_formatter.dart';

/// One object of a recognition result, as it is spoken and listed.
class RecognisedObject {
  final String className;
  final double confidence;

  /// Medium confidence: "muhtemelen masa".
  final bool hedged;

  /// Null only for records saved before directions were stored.
  final Direction? direction;

  /// Measured by a ToF sensor of the glasses; null when none measured it.
  final int? distanceMm;

  const RecognisedObject({
    required this.className,
    required this.confidence,
    this.hedged = false,
    this.direction,
    this.distanceMm,
  });

  Map<String, Object?> toPayload() => {
    'class': className,
    'confidence': confidence,
    'hedged': hedged,
    if (direction != null) 'direction': direction!.name,
    if (distanceMm != null) 'distanceMm': distanceMm,
  };

  /// Null for a row that cannot be read.
  static RecognisedObject? fromPayload(Object? raw) {
    if (raw is! Map) return null;

    final name = raw['class'];
    final confidence = raw['confidence'];
    final distance = raw['distanceMm'];

    if (name is! String || confidence is! num) return null;

    return RecognisedObject(
      className: name,
      confidence: confidence.toDouble(),
      hedged: raw['hedged'] == true,
      direction: Direction.values.asNameMap()['${raw['direction']}'],
      distanceMm: distance is num ? distance.round() : null,
    );
  }

  String get _label {
    final label = const ObstacleAnnouncementFormatter().labelForClass(
      className,
    );

    return hedged ? tr('muhtemelen $label', 'probably $label') : label;
  }

  /// "Masa, önde, yaklaşık 2 metre": a row of the result list.
  String get rowText {
    final distance = distanceMm;

    return [
      capitalizeFirst(_label),
      if (direction != null) directionWord(direction!),
      if (distance != null)
        tr(
          'yaklaşık ${const ObstacleAnnouncementFormatter().distanceText(distance)}',
          'about ${const ObstacleAnnouncementFormatter().distanceText(distance)}',
        ),
    ].join(', ');
  }
}

/// The detections worth telling, nearest first and then by confidence.
///
/// Direction comes from the box. A ToF sensor measures one distance, so it is
/// given to the single object that fills most of that sensor's cone; every
/// other object has no distance rather than a guessed one.
List<RecognisedObject> recognisedObjects(
  List<Detection> detections, {
  required DetectionPolicy policy,
  int? tofLeftMm,
  int? tofRightMm,
}) {
  final config = policy.toFusionConfig();
  final spoken = [
    for (final d in detections)
      if (d.confidence >= policy.mediumConfidence) d,
  ];
  final distances = Map<Detection, int>.identity();

  void assign(int? mm, HorizontalZone zone) {
    if (mm == null || mm < config.minRangeMm || mm > config.maxRangeMm) return;

    Detection? best;
    var bestOverlap = config.minZoneOverlap;

    for (final d in spoken) {
      final overlap = zone.overlap(d.box);

      if (overlap > bestOverlap ||
          (overlap == bestOverlap &&
              (best == null || d.confidence > best.confidence))) {
        best = d;
        bestOverlap = overlap;
      }
    }

    if (best == null) return;

    final other = distances[best];

    if (other == null || mm < other) distances[best] = mm;
  }

  assign(tofLeftMm, config.leftZone);
  assign(tofRightMm, config.rightZone);

  Direction directionOf(Detection d) => d.box.centerX < config.centerBandStart
      ? Direction.left
      : d.box.centerX > config.centerBandEnd
      ? Direction.right
      : Direction.center;

  return [
    for (final d in spoken)
      RecognisedObject(
        className: d.className,
        confidence: d.confidence,
        hedged: d.confidence < policy.highFor(d.className),
        direction: directionOf(d),
        distanceMm: distances[d],
      ),
  ]..sort((a, b) {
    final byDistance = (a.distanceMm ?? 1 << 30).compareTo(
      b.distanceMm ?? 1 << 30,
    );

    return byDistance != 0 ? byDistance : b.confidence.compareTo(a.confidence);
  });
}

/// "İki nesne. Önde masa, 2 metre. Solda sandalye." One object has no count.
/// Equal objects on the same side are one group; at most [maxGroups] are said
/// and the rest are counted ("2 nesne daha.").
String recognitionSummary(List<RecognisedObject> objects, {int maxGroups = 5}) {
  if (objects.isEmpty) {
    return tr('Tanınan nesne yok.', 'No objects recognized.');
  }

  final groups = <(String, Direction?), List<RecognisedObject>>{};

  for (final o in objects) {
    groups.putIfAbsent((o._label, o.direction), () => []).add(o);
  }

  final told = groups.entries.take(maxGroups).toList();
  final left =
      objects.length - told.fold<int>(0, (sum, g) => sum + g.value.length);

  return [
    if (objects.length > 1)
      tr(
        '${capitalizeFirst(_countWord(objects.length))} nesne.',
        '${capitalizeFirst(_countWord(objects.length))} objects.',
      ),
    for (final g in told) _groupText(g.key.$1, g.key.$2, g.value),
    if (left > 0)
      tr(
        '$left nesne daha.',
        left == 1 ? '1 more object.' : '$left more objects.',
      ),
  ].join(' ');
}

String _groupText(
  String label,
  Direction? direction,
  List<RecognisedObject> group,
) {
  final count = group.length;
  final noun = count == 1
      ? label
      : '$count ${L10n.isEnglish ? englishPlural(label) : label}';
  final side = direction == null ? null : directionWord(direction);
  // Sorted by distance: the first one is the nearest.
  final mm = group.first.distanceMm;
  final distance = mm == null
      ? null
      : const ObstacleAnnouncementFormatter().distanceText(mm);

  return '${capitalizeFirst([
    // Word order differs: "Önde masa" / "Table ahead".
    L10n.isEnglish ? [noun, ?side].join(' ') : [?side, noun].join(' '),
    if (distance != null) count == 1 ? distance : tr('en yakını $distance', 'nearest $distance'),
  ].join(', '))}.';
}

String _countWord(int n) {
  final words = L10n.isEnglish
      ? const [
          'one', 'two', 'three', 'four', 'five', //
          'six', 'seven', 'eight', 'nine', 'ten',
        ]
      : const [
          'bir', 'iki', 'üç', 'dört', 'beş', //
          'altı', 'yedi', 'sekiz', 'dokuz', 'on',
        ];

  return n >= 1 && n <= words.length ? words[n - 1] : '$n';
}

String directionWord(Direction direction) => switch (direction) {
  Direction.left => tr('solda', 'on the left'),
  Direction.right => tr('sağda', 'on the right'),
  Direction.center => tr('önde', 'ahead'),
};

/// Turkish capital of "i" is "İ", which [String.toUpperCase] does not know.
String capitalizeFirst(String text) {
  if (text.isEmpty) return text;

  final first = !L10n.isEnglish && text[0] == 'i' ? 'İ' : text[0].toUpperCase();

  return '$first${text.substring(1)}';
}

/// Plural of a COCO class name, possibly with a "probably " prefix.
String englishPlural(String noun) {
  if (noun.endsWith('person')) {
    return '${noun.substring(0, noun.length - 'person'.length)}people';
  }

  if (noun.endsWith('knife')) {
    return '${noun.substring(0, noun.length - 2)}ves';
  }

  if (noun.endsWith('mouse')) {
    return '${noun.substring(0, noun.length - 'mouse'.length)}mice';
  }

  if (noun.endsWith('sheep') ||
      noun.endsWith('skis') ||
      noun.endsWith('scissors')) {
    return noun;
  }

  final sibilant = ['s', 'ch', 'sh', 'x'].any(noun.endsWith);

  return sibilant ? '${noun}es' : '${noun}s';
}
