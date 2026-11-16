import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/bench/model_bench_runner.dart';
import 'package:mobile_app/application/bench/model_bench_table.dart';
import 'package:mobile_app/application/bench/model_comparison.dart'
    show BenchTarget;
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';
import 'package:mobile_app/domain/ports/object_detector_port.dart';

const _box = BoundingBox(left: 0, top: 0, right: 1, bottom: 1);

/// Shared record of what the fake detectors did, in order.
class _Journal {
  final events = <String>[];
  var alive = 0;
  var maxAlive = 0;
  var inFlight = 0;
  var maxInFlight = 0;
}

class _FakeDetector implements ObjectDetectorPort {
  final String path;
  final _Journal journal;
  final Duration Function(int callIndex) inference;
  final List<Detection> Function(int callIndex) detections;
  final bool Function(int callIndex)? busyAt;
  final bool failOnDetect;
  final void Function(int callIndex)? onDetect;

  int calls = 0;

  _FakeDetector(
    this.path,
    this.journal, {
    required this.inference,
    required this.detections,
    this.busyAt,
    this.failOnDetect = false,
    this.onDetect,
  }) {
    journal.alive++;
    if (journal.alive > journal.maxAlive) journal.maxAlive = journal.alive;
    journal.events.add('create $path');
  }

  @override
  String get name => 'fake';

  @override
  bool get isBusy => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) async {
    final index = calls++;

    journal.events.add('detect $path');
    journal.inFlight++;
    if (journal.inFlight > journal.maxInFlight) {
      journal.maxInFlight = journal.inFlight;
    }

    await Future<void>.delayed(Duration.zero);

    journal.inFlight--;
    onDetect?.call(index);

    if (failOnDetect) throw StateError('model dosyası /secret/path bozuk');
    if (busyAt?.call(index) ?? false) return null;

    return DetectionResult(
      detections: detections(index),
      timings: StageTimings(inference: inference(index)),
    );
  }

  @override
  Future<void> dispose() async {
    journal.alive--;
    journal.events.add('dispose $path');
  }
}

List<Detection> _one(int _) => const [
  Detection(className: 'chair', confidence: 0.71, box: _box),
  Detection(className: 'microwave', confidence: 0.30, box: _box),
  Detection(className: 'tv', confidence: 0.55, box: _box),
];

const _targets = [
  BenchTarget(
    'variants/yolo26n_int8',
    'assets/models/variants/yolo26n_int8.tflite',
  ),
  BenchTarget(
    'variants/yolo26n_w8a32',
    'assets/models/variants/yolo26n_w8a32.tflite',
  ),
  BenchTarget(
    'variants/yolo26s_int8',
    'assets/models/variants/yolo26s_int8.tflite',
  ),
  BenchTarget(
    'variants/yolo26s_w8a32',
    'assets/models/variants/yolo26s_w8a32.tflite',
  ),
];

void main() {
  late _Journal journal;
  late List<String> logs;
  late Map<String, _FakeDetector> made;

  ModelBenchRunner runner({
    Duration Function(int callIndex)? inference,
    bool Function(String path, int callIndex)? busyAt,
    Set<String> failing = const {},
    void Function(String path, int callIndex)? onDetect,
    int warmup = 3,
    int measures = 15,
  }) {
    return ModelBenchRunner(
      warmup: warmup,
      measures: measures,
      log: logs.add,
      detectorFor: (path) {
        final fake = _FakeDetector(
          path,
          journal,
          inference: inference ?? (i) => Duration(milliseconds: 10 + i),
          detections: _one,
          busyAt: busyAt == null ? null : (i) => busyAt(path, i),
          failOnDetect: failing.contains(path),
          onDetect: onDetect == null ? null : (i) => onDetect(path, i),
        );

        made[path] = fake;

        return fake;
      },
    );
  }

  setUp(() {
    journal = _Journal();
    logs = [];
    made = {};
  });

  test(
    'sıra: dört varyant ileri, sonra ters; satırlar tur etiketlidir',
    () async {
      final rows = await runner().run(jpeg: Uint8List(8), targets: _targets);

      expect(rows.map((r) => '${r.variant}/${r.round}').toList(), [
        'yolo26n_int8/ileri',
        'yolo26n_w8a32/ileri',
        'yolo26s_int8/ileri',
        'yolo26s_w8a32/ileri',
        'yolo26s_w8a32/ters',
        'yolo26s_int8/ters',
        'yolo26n_w8a32/ters',
        'yolo26n_int8/ters',
      ]);
      expect(journal.events.where((e) => e.startsWith('create')).toList(), [
        for (final t in [..._targets, ..._targets.reversed])
          'create ${t.assetPath}',
      ]);
    },
  );

  test('ısınma: varyant başına 3 + 15 çıkarım; yalnız 15 ölçülür', () async {
    final rows = await runner().run(jpeg: Uint8List(8), targets: _targets);

    for (final row in rows) {
      expect(row.measured, 15);
      expect(row.skipped, 0);
    }

    // 4 variants x 2 rounds x 18 inferences.
    expect(journal.events.where((e) => e.startsWith('detect')).length, 144);
  });

  test('medyan ve p95: ısınma çıkarımları hesaba girmez', () async {
    // Call i takes (i + 1) ms: warm-up = 1,2,3 ms; measured = 4..18 ms.
    final rows = await runner(
      inference: (i) => Duration(milliseconds: i + 1),
    ).run(jpeg: Uint8List(8), targets: [_targets.first]);

    expect(rows.first.median, const Duration(milliseconds: 11));
    expect(rows.first.p95, const Duration(milliseconds: 18));
  });

  test(
    'tespit sayısı, sınıflar (güvene göre azalan) ve ort. en yüksek güven',
    () async {
      final rows = await runner().run(
        jpeg: Uint8List(8),
        targets: [_targets.first],
      );
      final row = rows.first;

      expect(row.detectionCount, 3);
      expect(row.meanTopConfidence, closeTo(0.71, 1e-9));
      expect(row.classes.map((c) => c.className).toList(), [
        'chair',
        'tv',
        'microwave',
      ]);
      expect(row.classSummary(), 'chair 0.71, tv 0.55, microwave 0.30');
      expect(row.classSummary(max: 2), 'chair 0.71, tv 0.55 (+1)');
    },
  );

  test(
    'bir anda tek çıkarım; önceki yorumlayıcı sonrakinden önce kapanır',
    () async {
      await runner().run(jpeg: Uint8List(8), targets: _targets);

      expect(journal.maxInFlight, 1);
      expect(journal.maxAlive, 1);
      expect(journal.alive, 0);
    },
  );

  test(
    'meşgul (null) sonuçlar atlanan olarak sayılır, ölçüme girmez',
    () async {
      final rows = await runner(
        busyAt: (path, i) => i == 5 || i == 6,
      ).run(jpeg: Uint8List(8), targets: [_targets.first]);

      expect(rows.first.measured, 13);
      expect(rows.first.skipped, 2);
    },
  );

  test('bir varyant hata verirse diğerlerine geçilir (iki turda da)', () async {
    final bad = _targets[1].assetPath;
    final rows = await runner(
      failing: {bad},
    ).run(jpeg: Uint8List(8), targets: _targets);

    expect(rows, hasLength(8));
    expect(rows.where((r) => r.failed).map((r) => r.variant).toSet(), {
      'yolo26n_w8a32',
    });
    expect(rows.where((r) => !r.failed), hasLength(6));
    expect(journal.alive, 0);
  });

  test(
    'iptal: tamamlanan satırlar döner, yarım satır yok, yorumlayıcı kapanır',
    () async {
      var seen = 0;
      var cancelled = false;

      // Cancel during the 2nd variant (18 inferences each, so after call 20).
      final rows =
          await runner(
            onDetect: (path, i) {
              seen++;
              if (seen == 20) cancelled = true;
            },
          ).run(
            jpeg: Uint8List(8),
            targets: _targets,
            isCancelled: () => cancelled,
          );

      expect(rows, hasLength(1));
      expect(rows.single.variant, 'yolo26n_int8');
      expect(journal.alive, 0);
      expect(logs.any((l) => l.contains('iptal')), isTrue);
    },
  );

  test('iptal ilk çıkarımdan önce: hiç dedektör üretilmez', () async {
    final rows = await runner().run(
      jpeg: Uint8List(8),
      targets: _targets,
      isCancelled: () => true,
    );

    expect(rows, isEmpty);
    expect(made, isEmpty);
  });

  test('ilerleme: 8 adım bildirilir ve sonunda 8/8', () async {
    final steps = <String>[];

    await runner().run(
      jpeg: Uint8List(8),
      targets: _targets,
      onProgress: (done, total, label) => steps.add('$done/$total $label'),
    );

    expect(steps.first, '0/8 yolo26n_int8 (ileri)');
    expect(steps.last, '8/8 bitti');
  });

  test(
    'günlük: yalnız [MODEL-BENCH]; varyant adı ve sayılar, sınıf/yol/hata metni yok',
    () async {
      await runner(
        failing: {_targets[1].assetPath},
      ).run(jpeg: Uint8List(8), targets: _targets);

      expect(logs, isNotEmpty);
      expect(logs.every((l) => l.startsWith('[MODEL-BENCH]')), isTrue);

      final all = logs.join('\n');

      expect(all, contains('varyant=yolo26n_int8 tur=ileri'));
      expect(all, isNot(contains('chair')));
      expect(all, isNot(contains('microwave')));
      expect(all, isNot(contains('/secret/path')));
      expect(all, isNot(contains('assets/')));
    },
  );

  test('geçersiz ayar reddedilir', () {
    expect(
      () => ModelBenchRunner(
        detectorFor: (_) => throw 0,
        log: (_) {},
        measures: 0,
      ),
      throwsArgumentError,
    );
  });

  group('Markdown tablosu', () {
    test('başlık, ayırıcı ve satırlar; başarısız satır işaretlenir', () {
      const rows = [
        ModelBenchRow(
          variant: 'yolo26n_int8',
          round: 'ileri',
          measured: 15,
          median: Duration(microseconds: 143500),
          p95: Duration(milliseconds: 170),
          detectionCount: 2,
          meanTopConfidence: 0.693,
          classes: [BenchClassHit('chair', 0.71), BenchClassHit('tv', 0.5)],
        ),
        ModelBenchRow(variant: 'yolo26s_int8', round: 'ters', error: 'hata'),
      ];

      final text = formatModelBenchMarkdown(
        rows,
        frame: 'Kare: 640x480, 61 KB',
      );
      final lines = text.split('\n');

      expect(lines.first, 'Kare: 640x480, 61 KB');
      expect(
        lines[2],
        '| varyant | tur | medyan ms | p95 ms | tespit | ort. güven | sınıflar |',
      );
      expect(lines[3], '|---|---|---|---|---|---|---|');
      expect(
        lines[4],
        '| yolo26n_int8 | ileri | 144 | 170 | 2 | 0.69 | chair 0.71, tv 0.50 |',
      );
      expect(lines[5], '| yolo26s_int8 | ters | - | - | - | - | hata |');
    });

    test('çerçevesiz ve boş: yalnız başlık; | karakteri hücreyi bozmaz', () {
      expect(formatModelBenchMarkdown(const []).split('\n'), hasLength(2));

      final text = formatModelBenchMarkdown(const [
        ModelBenchRow(
          variant: 'a|b',
          round: 'ileri',
          measured: 1,
          median: Duration(milliseconds: 1),
          p95: Duration(milliseconds: 1),
        ),
      ]);

      expect(text, contains('| a/b |'));
    });
  });
}
