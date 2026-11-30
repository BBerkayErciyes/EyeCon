import '../entities/persistence.dart';
import 'obstacle_announcement_formatter.dart';
import '../localization/app_language.dart';

/// Olay günlüğü satırının ana ekranda gösterilen kısa Türkçe metni.
/// [detailed] (debug/profile builds only) adds the source and kind of an error event on a second
/// line; release keeps the bare "Hata". Only fixed labels are read from the payload.
String describeEvent(EventLogEntry entry, {bool detailed = false}) {
  final p = entry.payload;

  switch (entry.type) {
    case EventType.connect:
      return tr('Gözlük bağlandı', 'Glasses connected');
    case EventType.disconnect:
      return tr('Gözlük bağlantısı koptu', 'Glasses disconnected');
    case EventType.handshakeFail:
      return tr('Uyumsuz gözlük yazılımı', 'Incompatible glasses software');
    case EventType.modeChange:
      return '${tr('Mod', 'Mode')}: ${_mode('${p['effective'] ?? p['user'] ?? ''}')}';
    case EventType.override:
      return switch ('${p['to']}') {
        'lowBattery' => tr(
          'Pil düşük: tasarruf sınırı',
          'Battery low: saver limit',
        ),
        'critical' => tr(
          'Pil kritik: yalnızca engel uyarısı',
          'Battery critical: obstacle warnings only',
        ),
        'offlineReflex' => tr('Telefon bağlantısı yok', 'No phone connection'),
        _ => tr('Otomatik mod sona erdi', 'Automatic mode ended'),
      };
    case EventType.button:
      return '${tr('Düğme', 'Button')}: ${switch ('${p['gesture']}') {
        'single' => tr('tek basış', 'single press'),
        'double' => tr('çift basış', 'double press'),
        'triple' => tr('üçlü basış', 'triple press'),
        final other => other,
      }}';
    case EventType.sos:
      return switch ('${p['outcome']}') {
        'callPlaced' => tr('SOS: arama başlatıldı', 'SOS: call started'),
        'awaitingUser' => tr(
          'SOS: arama onay bekliyor',
          'SOS: call awaiting confirmation',
        ),
        _ => tr('SOS: arama yapılamadı', 'SOS: call failed'),
      };
    case EventType.battery:
      return p['level'] == 'critical'
          ? tr(
              'Pil kritik: %${p['percent']}',
              'Battery critical: ${p['percent']}%',
            )
          : tr('Pil düşük: %${p['percent']}', 'Battery low: ${p['percent']}%');
    case EventType.obstacle:
      final name = p['class'];

      final mm = p['distanceMm'];
      final distance = mm is int
          ? ', ${const ObstacleAnnouncementFormatter().distanceText(mm)}'
          : '';

      final direction = _direction('${p['direction']}');
      // "Engel: solda sandalye" / "Obstacle: chair on the left".
      final what = L10n.isEnglish
          ? [if (name != null) '$name', direction].join(' ')
          : '$direction${name == null ? '' : ' $name'}';

      return '${tr('Engel', 'Obstacle')}: $what$distance';
    case EventType.barcode:
      return tr('Barkod okundu', 'Barcode read');
    case EventType.error:
      return detailed ? _errorText(p) : tr('Hata', 'Error');
  }
}

String _mode(String name) => switch (name) {
  'home' => tr('ev', 'home'),
  'saver' => tr('tasarruf', 'saver'),
  'full' => tr('tam', 'full'),
  _ => name,
};

String _direction(String name) => switch (name) {
  'left' => tr('solda', 'on the left'),
  'right' => tr('sağda', 'on the right'),
  'center' => tr('önde', 'ahead'),
  _ => '',
};

/// "Hata" plus the source: `protokol: <short decoder message>` (ProtocolErrorMonitor) or
/// `<component>: <kind>` (FailureReporter). The text is cut to letters, digits and a few
/// separators and to 48 characters, so a payload can never carry anything else onto the screen.
String _errorText(Map<String, Object?> payload) {
  String safe(Object? value) {
    final text = '${value ?? ''}'
        .replaceAll(RegExp(r'[^A-Za-zÇĞİÖŞÜçğıöşü0-9 .:_-]'), '')
        .trim();

    return text.length > 48 ? text.substring(0, 48) : text;
  }

  final source = payload['source'];

  if (source == 'protocol') {
    final message = safe(payload['message']);

    return message.isEmpty ? 'Hata\n  protokol' : 'Hata\n  protokol: $message';
  }

  final component = safe(payload['component']);
  final kind = safe(payload['kind']);

  if (component.isEmpty) return 'Hata';

  return kind.isEmpty ? 'Hata\n  $component' : 'Hata\n  $component: $kind';
}

/// "az önce" / "2 dk önce" / "1 sa önce" (display only; never read aloud).
String relativeTimeText(DateTime now, DateTime at) {
  final diff = now.difference(at);

  if (diff.inSeconds < 60) return tr('az önce', 'just now');
  if (diff.inMinutes < 60) {
    return tr('${diff.inMinutes} dk önce', '${diff.inMinutes} min ago');
  }
  if (diff.inHours < 24) {
    return tr('${diff.inHours} sa önce', '${diff.inHours} h ago');
  }

  return tr('${diff.inDays} gün önce', '${diff.inDays} d ago');
}

/// "14:05" biçimi.
String clockText(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String recognitionKindLabel(RecognitionKind kind) => switch (kind) {
  RecognitionKind.object => tr('Nesne', 'Object'),
  RecognitionKind.text => tr('Metin', 'Text'),
  RecognitionKind.barcode => tr('Barkod', 'Barcode'),
};

/// Where a recognition was started from; null when the trigger says nothing
/// reliable (automatic mode triggers).
String? recognitionSourceLabel(RecognitionTrigger trigger) => switch (trigger) {
  RecognitionTrigger.buttonSingle || RecognitionTrigger.buttonDouble => tr(
    'Gözlükten başlatıldı',
    'Started from the glasses',
  ),
  RecognitionTrigger.ui => tr(
    'Telefondan başlatıldı',
    'Started from the phone',
  ),
  RecognitionTrigger.saver || RecognitionTrigger.full => null,
};
