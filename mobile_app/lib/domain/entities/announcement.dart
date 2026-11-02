enum AnnouncementPriority {
  low,
  normal,
  high,

  /// Konuşan düşük öncelikli mesajı keser.
  critical,
}

class Announcement {
  /// Tekrar önleme anahtarı (ör. `left:chair`).
  final String key;
  final String text;
  final AnnouncementPriority priority;

  /// Mesajı doğuran olayın zamanı (kare telefona ulaştığı an); gecikme
  /// ölçümü içindir. Sistem mesajlarında null.
  final DateTime? triggeredAt;

  /// Bilgi amaçlı sistem mesajı: engel uyarısı gelince okunurken kesilir,
  /// uyarı onun bitmesini beklemez.
  final bool interruptible;

  /// Yakın tehlike (Danger): okuma gibi `exclusive` bir konuşmayı bile keser.
  final bool urgent;

  /// Bölünmemesi gereken uzun okuma (OCR, barkod): yalnızca `urgent` mesaj
  /// keser ve bekleme süresi nedeniyle bayat sayılıp atılmaz.
  final bool exclusive;

  const Announcement({
    required this.key,
    required this.text,
    this.priority = AnnouncementPriority.normal,
    this.triggeredAt,
    this.interruptible = false,
    this.urgent = false,
    this.exclusive = false,
  });

  Announcement withTrigger(DateTime? triggeredAt) {
    return Announcement(
      key: key,
      text: text,
      priority: priority,
      triggeredAt: triggeredAt,
      interruptible: interruptible,
      urgent: urgent,
      exclusive: exclusive,
    );
  }
}
