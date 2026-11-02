import 'dart:collection';

import '../entities/detection.dart';
import 'detection_policy.dart';

/// Ham YOLO tespitlerini güven katmanlarına ayırır ve zamansal doğrular:
///
/// 1. İzin listesindeki sınıf: `>= high` -> adlı, `medium..high` -> "muhtemelen"
///    ya da genel (politikaya göre), `< medium` -> atılır.
/// 2. İzin listesi dışındaki sınıf (ör. mikrodalga): `>= genericMinConfidence`
///    -> sınıf adı söylenmeyen genel "engel" (mesafe/titreşim için korunur);
///    altı atılır.
/// 3. Zamansal doğrulama: sınıf son M karenin en az N'inde görülmüş olmalı;
///    güveni `instantConfidence` üstündeyse ya da tahmini mesafesi Danger
///    bandındaysa (`dangerBypassMm`) beklenmez.
///
/// Durumludur (kare geçmişi tutar); her kare için, tespit olmasa bile bir kez
/// çağrılmalıdır. Yeni çalışmada [reset] ya da yeni örnek kullanılır.
class ObstacleDetectionFilter {
  final DetectionPolicy policy;

  /// Tespitin tahmini mesafesi (mm); Danger bandı için doğrulamayı atlatır.
  /// Telefon modunda kutu boyutundan, gözlükte ToF zaten füzyonda Danger üretir.
  final int? Function(Detection detection)? distanceMm;

  final Queue<Set<String>> _history = Queue<Set<String>>();

  ObstacleDetectionFilter([
    this.policy = DetectionPolicy.defaults,
    this.distanceMm,
  ]);

  void reset() => _history.clear();

  List<Detection> apply(List<Detection> detections) {
    final candidates = <Detection>[];

    for (final d in detections) {
      final mode = _modeFor(d);

      if (mode != null) candidates.add(d.withNameMode(mode));
    }

    _history.addLast({for (final d in candidates) d.className});

    while (_history.length > policy.smoothingWindow) {
      _history.removeFirst();
    }

    return [
      for (final d in candidates)
        if (d.confidence >= policy.instantConfidence ||
            _isDanger(d) ||
            _seenEnough(d.className))
          d,
    ];
  }

  NameMode? _modeFor(Detection d) {
    if (!policy.isObstacleClass(d.className)) {
      return d.confidence >= policy.genericMinConfidence
          ? NameMode.anonymous
          : null;
    }

    if (d.confidence >= policy.highFor(d.className)) return NameMode.named;

    if (d.confidence >= policy.mediumConfidence) {
      return policy.mediumStyle == MediumStyle.hedged
          ? NameMode.hedged
          : NameMode.anonymous;
    }

    return null;
  }

  bool _isDanger(Detection d) {
    final mm = distanceMm?.call(d);

    return mm != null && mm <= policy.dangerBypassMm;
  }

  bool _seenEnough(String className) =>
      _history.where((frame) => frame.contains(className)).length >=
      policy.smoothingRequired;
}
