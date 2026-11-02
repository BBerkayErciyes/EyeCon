import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/vision/policy_detector.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';
import 'package:mobile_app/domain/services/obstacle_detection_filter.dart';

import '../fakes/fakes.dart';

Detection det(String name, double confidence) => Detection(
      className: name,
      confidence: confidence,
      box: const BoundingBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.9),
    );

List<String> names(List<Detection> list) => list.map((d) => d.className).toList();

void main() {
  group('DetectionPolicy', () {
    test('assets/config/detection_policy.json derlenmiş varsayılanlarla aynıdır',
        () {
      final file = File('assets/config/detection_policy.json');
      final fromFile = DetectionPolicy.fromJsonString(file.readAsStringSync());
      const defaults = DetectionPolicy.defaults;

      expect(fromFile.modelConfidence, defaults.modelConfidence);
      expect(fromFile.defaultMinConfidence, defaults.defaultMinConfidence);
      expect(fromFile.visionOnlyMinConfidence, defaults.visionOnlyMinConfidence);
      expect(fromFile.classMinConfidence, defaults.classMinConfidence);
      expect(fromFile.obstacleClasses, defaults.obstacleClasses);
      expect(fromFile.ignoredClasses, defaults.ignoredClasses);
      expect(fromFile.smoothingWindow, defaults.smoothingWindow);
      expect(fromFile.smoothingRequired, defaults.smoothingRequired);
      expect(fromFile.instantConfidence, defaults.instantConfidence);
    });

    test('mikrodalga gibi sınıflar engel değildir, sandalye engeldir', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.isObstacleClass('microwave'), isFalse);
      expect(policy.isObstacleClass('oven'), isFalse);
      expect(policy.isObstacleClass('chair'), isTrue);
      expect(policy.isObstacleClass('person'), isTrue);
      expect(policy.isObstacleClass('banana'), isFalse, reason: 'izin listesinde yok');
    });

    test('yasak listesi izin listesine baskındır', () {
      const policy = DetectionPolicy(
        obstacleClasses: {'tv', 'clock'},
        ignoredClasses: {'clock'},
      );

      expect(policy.isObstacleClass('tv'), isTrue);
      expect(policy.isObstacleClass('clock'), isFalse);
    });

    test('sınıfa özel eşik yoksa varsayılan eşik kullanılır', () {
      const policy = DetectionPolicy.defaults;

      expect(policy.minConfidenceFor('person'), 0.45);
      expect(policy.minConfidenceFor('chair'), policy.defaultMinConfidence);
    });

    test('eksik JSON alanları varsayılana düşer; bozuk JSON atar', () {
      final policy = DetectionPolicy.fromJson({'smoothingRequired': 1});

      expect(policy.smoothingRequired, 1);
      expect(policy.obstacleClasses, DetectionPolicy.defaults.obstacleClasses);
      expect(() => DetectionPolicy.fromJsonString('{bozuk'), throwsFormatException);
    });

    test('füzyon eşikleri politikadan türetilir', () {
      final fusion = const DetectionPolicy(
        defaultMinConfidence: 0.31,
        visionOnlyMinConfidence: 0.52,
      ).toFusionConfig();

      expect(fusion.minDetectionConfidence, 0.31);
      expect(fusion.visionOnlyMinConfidence, 0.52);
    });

    test('JSON dosyası geçerli JSON ve beklenen anahtarları içerir', () {
      final map = jsonDecode(File('assets/config/detection_policy.json').readAsStringSync())
          as Map<String, dynamic>;

      expect(
        map.keys,
        containsAll([
          'modelConfidence',
          'classMinConfidence',
          'obstacleClasses',
          'ignoredClasses',
          'smoothingWindow',
          'smoothingRequired',
          'instantConfidence',
        ]),
      );
    });
  });

  group('ObstacleDetectionFilter', () {
    late ObstacleDetectionFilter filter;

    setUp(() => filter = ObstacleDetectionFilter());

    test('izin dışı sınıf (mikrodalga) yüksek güvenle bile geçmez', () {
      expect(filter.apply([det('microwave', 0.9)]), isEmpty);
      expect(filter.apply([det('microwave', 0.9)]), isEmpty);
    });

    test('sınıf eşiğinin altındaki insan geçmez; üstündeki sandalye ikinci karede geçer',
        () {
      expect(filter.apply([det('person', 0.40)]), isEmpty);
      expect(filter.apply([det('chair', 0.40)]), isEmpty, reason: '1/3 kare');
      expect(names(filter.apply([det('chair', 0.40)])), ['chair'], reason: '2/3');
    });

    test('tek karelik görünüş (parazit) duyurulmaz', () {
      expect(filter.apply([det('chair', 0.50)]), isEmpty);
      expect(filter.apply(const []), isEmpty);
      expect(filter.apply(const []), isEmpty);
      expect(filter.apply([det('chair', 0.50)]), isEmpty, reason: 'pencere kaydı');
    });

    test('yüksek güven zamansal doğrulamayı beklemeden geçer', () {
      expect(names(filter.apply([det('person', 0.70)])), ['person']);
    });

    test('N/M penceresi kayar: eski görünüş süresi dolunca yeniden beklenir', () {
      filter.apply([det('chair', 0.5)]);
      expect(names(filter.apply([det('chair', 0.5)])), ['chair']);

      filter.apply(const []);
      filter.apply(const []);
      filter.apply(const []);

      expect(filter.apply([det('chair', 0.5)]), isEmpty);
    });

    test('reset geçmişi siler', () {
      filter.apply([det('chair', 0.5)]);
      filter.reset();

      expect(filter.apply([det('chair', 0.5)]), isEmpty);
    });

    test('sınıflar birbirinden bağımsız sayılır', () {
      filter.apply([det('chair', 0.5), det('couch', 0.5)]);
      final out = filter.apply([det('chair', 0.5)]);

      expect(names(out), ['chair']);
    });
  });

  group('PolicyDetector', () {
    test('ham tespitler korunur, obstacleDetections filtrelenir', () async {
      final inner = FakeDetector()..autoResult = [det('microwave', 0.9), det('person', 0.8)];
      final detector = PolicyDetector(inner, DetectionPolicy.defaults);

      final result = (await detector.detect(Uint8List.fromList([1])))!;

      expect(names(result.detections), ['microwave', 'person']);
      expect(names(result.obstacleDetections), ['person']);
    });

    test('DetectionResult: politika yoksa obstacleDetections ham listedir', () {
      final raw = [det('microwave', 0.9)];
      final result = DetectionResult(
        detections: raw,
        timings: const StageTimings(inference: Duration.zero),
      );

      expect(result.obstacleDetections, same(raw));
    });
  });
}
