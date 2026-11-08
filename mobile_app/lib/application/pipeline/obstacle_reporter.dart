import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/detection.dart';
import '../../domain/entities/direction.dart';
import '../../domain/entities/fused_obstacle.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/threat_level.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/item_finder.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
import '../../domain/services/obstacle_announcement_policy.dart';
import '../../domain/services/spatial_haptic_decider.dart';
import '../logging/event_logger.dart';
import '../speech/announcement_queue.dart';
import 'obstacle_report.dart';

/// `ObstacleReport` akışını titreşime ve sesli kuyruğa yönlendirir.
///
/// **Normal mod**
/// - Titreşim hem `sensor` (hızlı refleks) hem `vision` raporlarında üretilir.
/// - Sesli mesaj yalnızca `vision` raporlarında üretilir: sınıf bilgisi kareyle
///   gelir; "engel" + "sandalye" gibi iki ayrı mesaj okunmasın diye.
/// - Aynı titreşim, süresi dolana kadar tekrar gönderilmez (ToF akışı sıktır).
///
/// **Arama modu** (`searchTarget` bir sınıf adı döndürürse)
/// - Diğer tüm engeller yok sayılır: titreşim ve ses yoktur.
/// - Aranan sınıf kadrajdaysa yönü ve mesafesi söylenir ve ona özel (`pulse`)
///   dikkat çekici bir titreşim çalınır. Engel eşiğine bakılmaz; nesne kaç metre
///   uzakta olursa olsun görüldüğünde bildirilir.
class ObstacleReporter {
  final Stream<ObstacleReport> _reports;
  final HapticPort _haptic;
  final AnnouncementQueue _announcements;
  final SpatialHapticDecider _decider;
  final ObstacleAnnouncementFormatter _formatter;
  final ItemFinder _itemFinder;
  final String? Function()? _searchTarget;

  /// Doğruysa (uzun bir okuma sürüyor) yalnızca Danger anonsları geçer.
  final bool Function()? _isHeld;
  final int? Function(Detection detection)? _distanceOf;
  final DateTime Function() _clock;

  /// Tek raporda kuyruğa alınacak en fazla mesaj (en ağır engeller).
  final int maxAnnouncementsPerReport;

  /// Aranan nesne için titreşimin tekrar edebileceği en kısa aralık.
  final Duration foundHapticInterval;

  /// Null = every vision report is announced (mock mode). Set: unchanged obstacles
  /// are not repeated on every report (see [ObstacleAnnouncementPolicy]).
  final ObstacleAnnouncementPolicy? _policy;

  final EventLogger? _logger;

  /// Debug-only trace of what the reporter did with each policy decision.
  final void Function(String message)? debugLog;

  /// Aynı engelin olay günlüğüne tekrar yazılabilmesi için gereken süre.
  final Duration logCooldown;

  final Map<String, DateTime> _lastLogged = {};
  final Map<(HapticSide, HapticPattern), DateTime> _lastSent = {};
  DateTime? _lastFoundHapticAt;

  StreamSubscription<ObstacleReport>? _subscription;
  StreamSubscription<Announcement>? _droppedSubscription;

  /// Queue key -> directions of the obstacles this reporter announced under it
  /// (two for a merged left+right Danger).
  final Map<String, List<Direction>> _announcedDirections = {};

  int hapticSent = 0;
  int hapticFailures = 0;

  ObstacleReporter({
    required Stream<ObstacleReport> reports,
    required HapticPort haptic,
    required AnnouncementQueue announcements,
    SpatialHapticDecider decider = const SpatialHapticDecider(),
    ObstacleAnnouncementFormatter formatter =
        const ObstacleAnnouncementFormatter(),
    ItemFinder itemFinder = const ItemFinder(),
    String? Function()? searchTarget,
    bool Function()? isHeld,
    int? Function(Detection detection)? distanceOf,
    EventLogger? logger,
    ObstacleAnnouncementPolicy? announcementPolicy,
    this.debugLog,
    this.maxAnnouncementsPerReport = 2,
    this.foundHapticInterval = const Duration(milliseconds: 1500),
    this.logCooldown = const Duration(seconds: 4),
    DateTime Function()? clock,
  }) : _reports = reports,
       _logger = logger,
       _policy = announcementPolicy,
       _haptic = haptic,
       _announcements = announcements,
       _decider = decider,
       _formatter = formatter,
       _itemFinder = itemFinder,
       _searchTarget = searchTarget,
       _isHeld = isHeld,
       _distanceOf = distanceOf,
       _clock = clock ?? DateTime.now;

  void start() {
    _subscription ??= _reports.listen(_onReport);

    // An announcement the queue never speaks (stale, cooldown, dropPending): the
    // policy must not treat that obstacle as announced, or it stays silent until
    // the 10 s repeat.
    _droppedSubscription ??= _announcements.dropped.listen((dropped) {
      final directions = _announcedDirections[dropped.key];

      if (directions == null) return;

      debugLog?.call(
        '[REPORTER] unspoken ${dropped.key}; policy forgets $directions',
      );

      for (final direction in directions) {
        _policy?.forget(direction);
      }
    });
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _droppedSubscription?.cancel();
    _droppedSubscription = null;
  }

  void _onReport(ObstacleReport report) {
    final target = _searchTarget?.call();

    if (target != null) {
      if (report.kind == ReportKind.vision) {
        // ignore: avoid_print
        print('[FINDER] arama modu AÇIK, rapor=vision -> _onSearchReport');
      }
      _onSearchReport(report, target);
      return;
    }

    _sendHaptics(report.obstacles);

    if (report.kind == ReportKind.vision) {
      _announce(report.obstacles, report.triggeredAt);
    } else {
      // Not spoken, but it tells the policy when an obstacle is gone.
      _policy?.observe(report.obstacles, _clock());
    }
  }

  bool get _held => _isHeld?.call() ?? false;

  // --- Arama modu ---

  void _onSearchReport(ObstacleReport report, String target) {
    // Yalnızca ToF'a dayanan raporlarda sınıf bilgisi yoktur.
    if (report.kind != ReportKind.vision) return;

    // Okuma sürerken "bulundu" anonsu da bekler (okumayı kesmesin).
    if (_held) return;

    // ignore: avoid_print
    print(
      '[FINDER] hedef="$target" | kare tespitleri: ${report.detections.isEmpty ? '(yok)' : report.detections.map((d) => '${d.className}@${d.confidence.toStringAsFixed(2)}').join(', ')}',
    );

    final found = _itemFinder.find(
      report.detections,
      target,
      distanceOf: (detection) => _distanceFor(report, detection),
    );

    if (found == null) {
      // ignore: avoid_print
      print(
        '[FINDER] -> hedef kadrajda değil (ya da güven < ${_itemFinder.minConfidence}); sessiz.',
      );
      return;
    }

    // ignore: avoid_print
    print(
      '[FINDER] -> BULUNDU ${found.className} yön=${found.direction.name} mesafe=${found.distanceMm}mm güven=${found.confidence.toStringAsFixed(2)}; anons+titreşim.',
    );

    _announcements.enqueue(
      _formatter.formatFound(found).withTrigger(report.triggeredAt),
    );
    _sendFoundHaptic(found);
  }

  /// Füzyonun ölçtüğü mesafe varsa o (gerçek ToF), yoksa tahmin kullanılır.
  int? _distanceFor(ObstacleReport report, Detection detection) {
    int? measured;

    for (final obstacle in report.obstacles) {
      final distance = obstacle.distanceMm;

      if (obstacle.className != detection.className || distance == null) {
        continue;
      }

      if (measured == null || distance < measured) measured = distance;
    }

    return measured ?? _distanceOf?.call(detection);
  }

  void _sendFoundHaptic(FoundItem item) {
    final now = _clock();
    final last = _lastFoundHapticAt;

    if (last != null && now.difference(last) < foundHapticInterval) return;

    _lastFoundHapticAt = now;
    hapticSent++;

    final command = HapticCommand(
      side: _sideOf(item.direction),
      pattern: HapticPattern.pulse,
      intensity: 255,
      duration: const Duration(milliseconds: 500),
    );

    unawaited(
      _haptic.send(command).catchError((Object _) {
        hapticFailures++;
      }),
    );
  }

  HapticSide _sideOf(Direction direction) {
    switch (direction) {
      case Direction.left:
        return HapticSide.left;
      case Direction.right:
        return HapticSide.right;
      case Direction.center:
        return HapticSide.both;
    }
  }

  // --- Normal mod ---

  void _sendHaptics(List<FusedObstacle> obstacles) {
    final now = _clock();

    for (final command in _decider.decide(obstacles)) {
      final key = (command.side, command.pattern);
      final last = _lastSent[key];

      if (last != null && now.difference(last) < command.duration) continue;

      _lastSent[key] = now;
      hapticSent++;

      // Cihaz bağlı değilse titreşim kaybolur; ses hattı yine çalışmalı.
      unawaited(
        _haptic.send(command).catchError((Object _) {
          hapticFailures++;
        }),
      );
    }
  }

  void _announce(List<FusedObstacle> obstacles, DateTime? triggeredAt) {
    var queued = 0;
    final held = _held;
    final policy = _policy;

    // Busy speech engine: stale ToF announcements are dropped, never queued.
    final candidates = policy == null
        ? obstacles
        : policy.select(
            obstacles,
            _clock(),
            busy:
                held ||
                _announcements.isSpeaking ||
                _announcements.pendingCount > 0,
            limit: maxAnnouncementsPerReport,
          );

    final log = debugLog;
    final staleBefore = _announcements.droppedStale;
    final cooldownBefore = _announcements.suppressedByCooldown;

    if (log != null && candidates.isNotEmpty) {
      log(
        '[REPORTER] speaking=${_announcements.isSpeaking} '
        'pending=${_announcements.pendingCount} held=$held '
        'candidates=${candidates.map((o) => '${o.direction.name}:${o.level.name}').join(',')}',
      );
    }

    // Okuma sürerken yalnızca Danger (<= danger eşiği) konuşur.
    final eligible = [
      for (final obstacle in candidates)
        if (!held || obstacle.level == ThreatLevel.danger) obstacle,
    ];

    // Left and right Danger in the same report: one utterance, so one Danger never
    // waits behind (or interrupts) the other.
    final leftDanger = _dangerOn(eligible, Direction.left);
    final rightDanger = _dangerOn(eligible, Direction.right);

    if (leftDanger != null && rightDanger != null) {
      final merged = _formatter.formatDangerPair(leftDanger, rightDanger);

      _announcedDirections[merged.key] = const [
        Direction.left,
        Direction.right,
      ];
      _announcements.enqueue(merged.withTrigger(triggeredAt));

      for (final obstacle in [leftDanger, rightDanger]) {
        final single = _formatter.format(obstacle);

        if (single != null) _logObstacle(obstacle, single.key);
      }

      eligible
        ..remove(leftDanger)
        ..remove(rightDanger);
      queued++;
    }

    for (final obstacle in eligible) {
      if (queued >= maxAnnouncementsPerReport) break;

      final announcement = _formatter.format(obstacle);

      if (announcement == null) continue;

      _announcedDirections[announcement.key] = [obstacle.direction];
      _announcements.enqueue(announcement.withTrigger(triggeredAt));
      _logObstacle(obstacle, announcement.key);
      queued++;
    }

    if (log != null &&
        (_announcements.suppressedByCooldown != cooldownBefore)) {
      log(
        '[REPORTER] queue suppressed by cooldown: '
        '${_announcements.suppressedByCooldown - cooldownBefore}',
      );
    }

    // Stale drops happen later, inside the queue; report them on the next report.
    if (log != null && _announcements.droppedStale != _lastStaleLogged) {
      log(
        '[REPORTER] queue stale drops total=${_announcements.droppedStale} '
        '(was $_lastStaleLogged, before this report $staleBefore)',
      );
      _lastStaleLogged = _announcements.droppedStale;
    }
  }

  int _lastStaleLogged = 0;

  static FusedObstacle? _dangerOn(
    List<FusedObstacle> obstacles,
    Direction direction,
  ) {
    for (final obstacle in obstacles) {
      if (obstacle.direction == direction &&
          obstacle.level == ThreatLevel.danger) {
        return obstacle;
      }
    }

    return null;
  }

  void _logObstacle(FusedObstacle obstacle, String key) {
    final logger = _logger;

    if (logger == null) return;

    final now = _clock();
    final last = _lastLogged[key];

    if (last != null && now.difference(last) < logCooldown) return;

    _lastLogged[key] = now;

    logger.log(
      EventType.obstacle,
      severity: switch (obstacle.level) {
        ThreatLevel.danger => EventSeverity.critical,
        ThreatLevel.warning => EventSeverity.warning,
        _ => EventSeverity.info,
      },
      payload: {
        'direction': obstacle.direction.name,
        'level': obstacle.level.name,
        'class': obstacle.className,
        'distanceMm': obstacle.distanceMm,
        'source': obstacle.source.name,
      },
    );
  }
}
