/// Uzun bir okuma (Metin Oku, barkod) sürerken engel anonslarını bekletmek için
/// sayaç. Birden fazla okuma iç içe geçse de biri sürdükçe tutma açık kalır.
/// Titreşim etkilenmez; yalnızca sesli anonslar tutulur ve Danger (`urgent`)
/// anonsları yine de geçer.
class AnnouncementHold {
  int _count = 0;

  bool get active => _count > 0;

  /// Tutmayı açar; dönen işlev tutmayı (bir kez) bırakır.
  void Function() acquire() {
    _count++;

    var released = false;

    return () {
      if (released) return;

      released = true;
      _count--;
    };
  }
}
