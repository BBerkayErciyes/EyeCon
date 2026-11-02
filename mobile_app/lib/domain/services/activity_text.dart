import '../entities/persistence.dart';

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

      return 'Engel: ${_direction('${p['direction']}')}'
          '${name == null ? '' : ' $name'}';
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

/// "14:05" biçimi.
String clockText(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String recognitionKindLabel(RecognitionKind kind) => switch (kind) {
      RecognitionKind.object => 'Nesne',
      RecognitionKind.text => 'Metin',
      RecognitionKind.barcode => 'Barkod',
    };
