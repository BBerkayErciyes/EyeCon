import 'dart:collection';

import '../entities/detection.dart';
import 'detection_policy.dart';

/// Ham YOLO tespitlerinden "engel olarak duyurulabilecek" olanları seçer:
/// 1. sınıf izin listesinde ve yasak listesinde değil,
/// 2. sınıfa özel güven eşiğini geçiyor,
/// 3. zamansal doğrulama: sınıf son M karenin en az N'inde görülmüş
///    (güveni `instantConfidence` üstündeyse beklemeden geçer).
///
/// Durumludur (kare geçmişi tutar); her kare için, tespit olmasa bile bir kez
/// çağrılmalıdır. Yeni çalışmada [reset] ya da yeni örnek kullanılır.
class ObstacleDetectionFilter {
  final DetectionPolicy policy;

  final Queue<Set<String>> _history = Queue<Set<String>>();

  ObstacleDetectionFilter([this.policy = DetectionPolicy.defaults]);

  void reset() => _history.clear();

  List<Detection> apply(List<Detection> detections) {
    final passed = [
      for (final d in detections)
        if (policy.isObstacleClass(d.className) &&
            d.confidence >= policy.minConfidenceFor(d.className))
          d,
    ];

    _history.addLast({for (final d in passed) d.className});

    while (_history.length > policy.smoothingWindow) {
      _history.removeFirst();
    }

    return [
      for (final d in passed)
        if (d.confidence >= policy.instantConfidence || _seenEnough(d.className))
          d,
    ];
  }

  bool _seenEnough(String className) =>
      _history.where((frame) => frame.contains(className)).length >=
      policy.smoothingRequired;
}
