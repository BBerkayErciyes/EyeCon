import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/metrics/run_metrics.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/detection_result.dart';

ObstacleReport _vision(int latencyMs, int inferenceMs) {
  return ObstacleReport(
    kind: ReportKind.vision,
    obstacles: const [],
    frameSequence: 1,
    latency: Duration(milliseconds: latencyMs),
    timings: StageTimings(inference: Duration(milliseconds: inferenceMs)),
  );
}

void main() {
  final trigger = DateTime(2026, 1, 1, 12);

  test('veri yokken satırlar "veri yok" der ve hepsi [METRICS] ile başlar', () {
    final lines = RunMetrics().format(
      source: 'test',
      elapsed: const Duration(seconds: 3),
      counters: const RunCounters(),
    );

    expect(lines.every((line) => line.startsWith('[METRICS]')), isTrue);
    expect(lines.join('\n'), contains('veri yok'));
    expect(lines.join('\n'), contains('süre: 3.0 sn'));
  });

  test('etkin eşikler özet satırına yazılır; verilmezse satır yok', () {
    final withThresholds = RunMetrics().format(
      source: 'test',
      elapsed: Duration.zero,
      counters: const RunCounters(),
      thresholds: 'overlay=0.40 medium=0.40',
    );
    final without = RunMetrics().format(
      source: 'test',
      elapsed: Duration.zero,
      counters: const RunCounters(),
    );

    expect(
      withThresholds,
      contains('[METRICS] eşikler: overlay=0.40 medium=0.40'),
    );
    expect(without.where((l) => l.contains('eşikler')), isEmpty);
  });

  test('vision raporlarından tespit gecikmesi ve çıkarım süresi toplanır', () {
    final metrics = RunMetrics()
      ..addReport(_vision(200, 150))
      ..addReport(_vision(300, 180))
      ..addReport(
        const ObstacleReport(kind: ReportKind.sensor, obstacles: []),
      );

    final text = metrics
        .format(
          source: 'test',
          elapsed: Duration.zero,
          counters: const RunCounters(),
        )
        .join('\n');

    expect(text, contains('tespit gecikmesi (kare→rapor): n=2'));
    expect(text, contains('model çıkarımı: n=2'));
  });

  test('uçtan uca gecikme tetik zamanı olan anonslardan hesaplanır', () {
    final metrics = RunMetrics()
      ..addSpeech(
        const Announcement(key: 'system', text: 'Asistan hazır.'),
        trigger,
      )
      ..addSpeech(
        Announcement(key: 'a', text: 'bir', triggeredAt: trigger),
        trigger.add(const Duration(milliseconds: 250)),
      )
      ..addSpeech(
        Announcement(key: 'b', text: 'iki', triggeredAt: trigger),
        trigger.add(const Duration(milliseconds: 450)),
      );

    expect(metrics.announcementsStarted, 3);
    expect(metrics.speechLatencies, [
      const Duration(milliseconds: 250),
      const Duration(milliseconds: 450),
    ]);

    final text = metrics
        .format(
          source: 'test',
          elapsed: Duration.zero,
          counters: const RunCounters(),
        )
        .join('\n');

    expect(text, contains('uçtan uca (tetik→anons komutu): n=2'));
    expect(text, contains('ilk anons=250.0 ms'));
    expect(text, contains('anons: başlatılan=3'));
  });

  test('sayaçlar özet satırlarına yansır', () {
    final text = RunMetrics()
        .format(
          source: 'Senaryo: X',
          elapsed: Duration.zero,
          counters: const RunCounters(
            framesOffered: 12,
            framesProcessed: 10,
            framesOverwritten: 1,
            framesStale: 1,
            framesFailed: 2,
            hapticSent: 5,
            hapticFailed: 1,
            announcementsSuppressed: 4,
            announcementsStale: 3,
          ),
        )
        .join('\n');

    expect(text, contains('kaynak: Senaryo: X'));
    expect(
      text,
      contains('kare: alınan=12 işlenen=10 atılan(üzerine yazılan)=1 '
          'atılan(bayat)=1 hatalı=2'),
    );
    expect(text, contains('titreşim: gönderilen=5 hatalı=1'));
    expect(text, contains('cooldown ile bastırılan=4 bayatlayan=3'));
  });
}
