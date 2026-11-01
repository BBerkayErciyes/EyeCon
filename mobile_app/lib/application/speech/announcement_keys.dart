/// Benzersiz bildirim anahtarı üretir.
///
/// Anahtarlar `AnnouncementQueue`'da tekrar önleme (cooldown) için kullanılır;
/// zamana dayalı anahtarlar kaba saatlerde (Windows'ta ~15 ms) çakışır ve ikinci
/// mesajı sessizce yutar. Sayaç tek bir sürecin içinde asla tekrar etmez.
///
/// Aynı mesajın bilerek bastırılması isteniyorsa (ör. `left:chair`) sabit bir
/// anahtar kullanılır, bu fabrika kullanılmaz.
class AnnouncementKeyFactory {
  /// Uygulama genelinde paylaşılan örnek.
  static final AnnouncementKeyFactory shared = AnnouncementKeyFactory();

  int _next = 0;

  /// `prefix:<sayaç>`.
  String next(String prefix) => '$prefix:${_next++}';
}
