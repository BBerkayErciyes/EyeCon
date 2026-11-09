import '../entities/persistence.dart';
import 'obstacle_announcement_formatter.dart';

/// Olay günlüğü satırının ana ekranda gösterilen kısa Türkçe metni.
String describeEvent(EventLogEntry entry) {
  final p = entry.payload;

  switch (entry.type) {
    case EventType.connect:
      return 'Gözlük bağlandı';
    case EventType.disconnect:
      return 'Gözlük bağlantısı koptu';
    case EventType.handshakeFail:
      return 'Uyumsuz gözlük yazılımı';
    case EventType.modeChange:
      return 'Mod: ${_mode('${p['effective'] ?? p['user'] ?? ''}')}';
    case EventType.override:
      return switch ('${p['to']}') {
        'lowBattery' => 'Pil düşük: tasarruf sınırı',
        'critical' => 'Pil kritik: yalnızca engel uyarısı',
        'offlineReflex' => 'Telefon bağlantısı yok',
        _ => 'Otomatik mod sona erdi',
      };
    case EventType.button:
      return 'Düğme: ${switch ('${p['gesture']}') {
        'single' => 'tek basış',
        'double' => 'çift basış',
        'triple' => 'üçlü basış',
        final other => other,
      }}';
    case EventType.sos:
      return switch ('${p['outcome']}') {
        'callPlaced' => 'SOS: arama başlatıldı',
        'awaitingUser' => 'SOS: arama onay bekliyor',
        _ => 'SOS: arama yapılamadı',
      };
    case EventType.battery:
      return p['level'] == 'critical'
          ? 'Pil kritik: %${p['percent']}'
          : 'Pil düşük: %${p['percent']}';
    case EventType.obstacle:
      final name = p['class'];

      final mm = p['distanceMm'];
      final distance = mm is int
          ? ', ${const ObstacleAnnouncementFormatter().distanceText(mm)}'
          : '';

      return 'Engel: ${_direction('${p['direction']}')}'
          '${name == null ? '' : ' $name'}$distance';
    case EventType.barcode:
      return 'Barkod okundu';
    case EventType.error:
      return 'Hata';
  }
}

String _mode(String name) => switch (name) {
  'home' => 'ev',
  'saver' => 'tasarruf',
  'full' => 'tam',
  _ => name,
};

String _direction(String name) => switch (name) {
  'left' => 'solda',
  'right' => 'sağda',
  'center' => 'önde',
  _ => '',
};

/// "az önce" / "2 dk önce" / "1 sa önce" (display only; never read aloud).
String relativeTimeText(DateTime now, DateTime at) {
  final diff = now.difference(at);

  if (diff.inSeconds < 60) return 'az önce';
  if (diff.inMinutes < 60) return '${diff.inMinutes} dk önce';
  if (diff.inHours < 24) return '${diff.inHours} sa önce';

  return '${diff.inDays} gün önce';
}

/// "14:05" biçimi.
String clockText(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String recognitionKindLabel(RecognitionKind kind) => switch (kind) {
  RecognitionKind.object => 'Nesne',
  RecognitionKind.text => 'Metin',
  RecognitionKind.barcode => 'Barkod',
};

/// Where a recognition was started from; null when the trigger says nothing
/// reliable (automatic mode triggers).
String? recognitionSourceLabel(RecognitionTrigger trigger) => switch (trigger) {
  RecognitionTrigger.buttonSingle ||
  RecognitionTrigger.buttonDouble => 'Gözlükten başlatıldı',
  RecognitionTrigger.ui => 'Telefondan başlatıldı',
  RecognitionTrigger.saver || RecognitionTrigger.full => null,
};
