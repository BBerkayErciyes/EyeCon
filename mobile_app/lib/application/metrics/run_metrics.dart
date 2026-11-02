import '../../core/metrics/latency_stats.dart';
import '../../domain/entities/announcement.dart';
import '../pipeline/obstacle_report.dart';

/// Çalışma sonunda toplanan sayaçlar.
class RunCounters {
  final int framesOffered;
  final int framesProcessed;
  final int framesOverwritten;
  final int framesStale;
  final int framesFailed;
  final int hapticSent;
  final int hapticFailed;
  final int announcementsSuppressed;
  final int announcementsStale;

  const RunCounters({
    this.framesOffered = 0,
    this.framesProcessed = 0,
    this.framesOverwritten = 0,
    this.framesStale = 0,
    this.framesFailed = 0,
    this.hapticSent = 0,
    this.hapticFailed = 0,
    this.announcementsSuppressed = 0,
    this.announcementsStale = 0,
  });
}

/// Bir çalışma boyunca gecikme örneklerini toplar ve `[METRICS]` satırları üretir.
///
/// Uçtan uca gecikme: kare telefona ulaştığı an (ToF tetiklemesinin vekili) →
/// TTS'e `speak` komutunun verildiği an. TTS motorunun kendi ses başlatma
/// süresi dahil değildir.
class RunMetrics {
  static const String _tag = '[METRICS]';

  final List<Duration> _detection = [];
  final List<Duration> _inference = [];
  final List<Duration> _speech = [];

  int announcementsStarted = 0;

  List<Duration> get speechLatencies => List.unmodifiable(_speech);

  void addReport(ObstacleReport report) {
    if (report.kind != ReportKind.vision) return;

    final latency = report.latency;
    final timings = report.timings;

    if (latency != null) _detection.add(latency);
    if (timings != null) _inference.add(timings.inference);
  }

  void addSpeech(Announcement announcement, DateTime startedAt) {
    announcementsStarted++;

    final trigger = announcement.triggeredAt;

    if (trigger != null) _speech.add(startedAt.difference(trigger));
  }

  List<String> format({
    required String source,
    required Duration elapsed,
    required RunCounters counters,
    String? thresholds,
    String? model,
  }) {
    final seconds = (elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    final first = _speech.isEmpty ? '' : '  ilk anons=${_ms(_speech.first)} ms';

    return [
      '$_tag ==== Çalışma özeti ====',
      '$_tag kaynak: $source | süre: $seconds sn',
      if (model != null) '$_tag model: $model',
      if (thresholds != null) '$_tag eşikler: $thresholds',
      '$_tag kare: alınan=${counters.framesOffered} '
          'işlenen=${counters.framesProcessed} '
          'atılan(üzerine yazılan)=${counters.framesOverwritten} '
          'atılan(bayat)=${counters.framesStale} '
          'hatalı=${counters.framesFailed}',
      '$_tag tespit gecikmesi (kare→rapor): ${_stats(_detection)}',
      '$_tag model çıkarımı: ${_stats(_inference)}',
      '$_tag uçtan uca (tetik→anons komutu): ${_stats(_speech)}$first',
      '$_tag titreşim: gönderilen=${counters.hapticSent} '
          'hatalı=${counters.hapticFailed}',
      '$_tag anons: başlatılan=$announcementsStarted '
          'cooldown ile bastırılan=${counters.announcementsSuppressed} '
          'bayatlayan=${counters.announcementsStale}',
      '$_tag ======================',
    ];
  }

  static String _stats(List<Duration> samples) =>
      samples.isEmpty ? 'veri yok' : LatencyStats.from(samples).toString();

  static String _ms(Duration d) =>
      (d.inMicroseconds / 1000).toStringAsFixed(1);
}
