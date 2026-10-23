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

  const Announcement({
    required this.key,
    required this.text,
    this.priority = AnnouncementPriority.normal,
    this.triggeredAt,
    this.interruptible = false,
  });

  Announcement withTrigger(DateTime? triggeredAt) {
    return Announcement(
      key: key,
      text: text,
      priority: priority,
      triggeredAt: triggeredAt,
      interruptible: interruptible,
    );
  }
}
