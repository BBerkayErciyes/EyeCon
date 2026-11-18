import '../entities/device_events.dart';

/// Acil durum kişisini arar. Android'de onaysız doğrudan arama, iOS'ta sistem
/// onay ekranı (kullanıcı onaylamadan arama başlamaz).
abstract class EmergencyCallPort {
  /// Arama izni şu an var mı? İzin istemez; hata atmaz.
  Future<bool> hasPermission();

  /// Arama izni gibi önkoşulları SOS anından önce, kişi kaydedilirken ister.
  /// Hazırsa true; hata atmaz.
  Future<bool> prepare();

  /// Aramanın başlatılması denemesinin sonucu; hata atmaz.
  /// - `callPlaced`: arama onaysız başlatıldı (Android).
  /// - `awaitingUser`: arama ekranı/sistem onayı açıldı, kullanıcı onaylamalı (iOS,
  ///   ya da izinsiz Android'de çevirici; SosController izinsiz Android'de
  ///   bunu `failed` sayar).
  /// - `failed`: hiçbir şey başlatılamadı.
  Future<SosOutcome> call(String number);
}
