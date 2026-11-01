import '../entities/device_events.dart';

/// Acil durum kişisini arar. Android'de onaysız doğrudan arama, iOS'ta sistem
/// onay ekranı (kullanıcı onaylamadan arama başlamaz).
abstract class EmergencyCallPort {
  /// Aramanın başlatılması denemesinin sonucu; hata atmaz.
  Future<SosOutcome> call(String number);
}
