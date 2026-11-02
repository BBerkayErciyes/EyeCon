import 'dart:async';

import '../../domain/entities/detection.dart';
import '../../domain/entities/direction.dart';
import '../../domain/entities/fused_obstacle.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/threat_level.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/item_finder.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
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

  final EventLogger? _logger;

  /// Aynı engelin olay günlüğüne tekrar yazılabilmesi için gereken süre.
  final Duration logCooldown;

  final Map<String, DateTime> _lastLogged = {};
  final Map<(HapticSide, HapticPattern), DateTime> _lastSent = {};
  DateTime? _lastFoundHapticAt;

  StreamSubscription<ObstacleReport>? _subscription;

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
    this.maxAnnouncementsPerReport = 2,
    this.foundHapticInterval = const Duration(milliseconds: 1500),
    this.logCooldown = const Duration(seconds: 4),
    DateTime Function()? clock,
  })  : _reports = reports,
        _logger = logger,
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
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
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
    print('[FINDER] hedef="$target" | kare tespitleri: ${report.detections.isEmpty ? '(yok)' : report.detections.map((d) => '${d.className}@${d.confidence.toStringAsFixed(2)}').join(', ')}');

    final found = _itemFinder.find(
      report.detections,
      target,
      distanceOf: (detection) => _distanceFor(report, detection),
    );

    if (found == null) {
      // ignore: avoid_print
      print('[FINDER] -> hedef kadrajda değil (ya da güven < ${_itemFinder.minConfidence}); sessiz.');
      return;
    }

    // ignore: avoid_print
    print('[FINDER] -> BULUNDU ${found.className} yön=${found.direction.name} mesafe=${found.distanceMm}mm güven=${found.confidence.toStringAsFixed(2)}; anons+titreşim.');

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

    for (final obstacle in obstacles) {
      if (queued >= maxAnnouncementsPerReport) break;

      // Okuma sürerken yalnızca Danger (<= danger eşiği) konuşur.
      if (held && obstacle.level != ThreatLevel.danger) continue;

      final announcement = _formatter.format(obstacle);

      if (announcement == null) continue;

      _announcements.enqueue(announcement.withTrigger(triggeredAt));
      _logObstacle(obstacle, announcement.key);
      queued++;
    }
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
