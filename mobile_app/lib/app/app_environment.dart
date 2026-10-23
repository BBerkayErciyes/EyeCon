import 'package:flutter_riverpod/flutter_riverpod.dart';

enum AppEnvironment {
  /// Phone-Only MVP: telefonun arka kamerası, kendi titreşimi ve YOLO
  /// tespitlerinden kaba mesafe tahmini. Gözlük gerekmez. (Varsayılan)
  phone,

  /// ESP32 yok: sinyaller `ScenarioEngine`'den gelir.
  mock,

  /// Gerçek gözlük: WebSocket sunucusu.
  device,
}

/// `flutter run --dart-define=EYECON_ENV=mock|device` ile değiştirilir;
/// verilmezse `phone`.
final appEnvironmentProvider = Provider<AppEnvironment>((ref) {
  const name = String.fromEnvironment('EYECON_ENV', defaultValue: 'phone');

  return AppEnvironment.values.firstWhere(
    (environment) => environment.name == name,
    orElse: () => AppEnvironment.phone,
  );
});
