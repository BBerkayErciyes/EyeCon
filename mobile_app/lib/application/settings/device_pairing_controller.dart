import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/persistence_providers.dart';
import '../../domain/services/wifi_credentials.dart';

class DevicePairingState {
  /// Kayıtlı gözlüğün ağ adı; yoksa null.
  final String? ssid;

  /// Parola güvenli depoda kayıtlı mı (değeri arayüze asla verilmez).
  final bool hasPassphrase;

  const DevicePairingState({this.ssid, this.hasPassphrase = false});

  bool get isPaired => ssid != null && hasPassphrase;
}

/// Gözlüğün SSID ve parolasının kaydı (Ayarlar). Parola yalnızca güvenli depoya yazılır.
class DevicePairingController extends Notifier<DevicePairingState> {
  @override
  DevicePairingState build() {
    unawaited(load());

    return const DevicePairingState();
  }

  Future<void> load() async {
    try {
      final credentials = await ref
          .read(pairedDeviceStoreProvider)
          .credentials();

      state = credentials == null
          ? const DevicePairingState()
          : DevicePairingState(ssid: credentials.ssid, hasPassphrase: true);
    } catch (_) {
      // Okunamazsa eşleşmemiş sayılır.
    }
  }

  /// Geçerliyse kaydeder ve her iki hata alanı da null döner.
  Future<({WifiCredentialError? ssid, WifiCredentialError? passphrase})> save({
    required String ssid,
    required String passphrase,
  }) async {
    final errors = validateWifiCredentials(ssid: ssid, passphrase: passphrase);

    if (errors.ssid != null || errors.passphrase != null) return errors;

    await ref
        .read(pairedDeviceStoreProvider)
        .save(ssid: ssid, passphrase: passphrase);

    state = DevicePairingState(ssid: ssid.trim(), hasPassphrase: true);

    return errors;
  }

  Future<void> forget() async {
    await ref.read(pairedDeviceStoreProvider).forget();
    await load();
  }
}

final devicePairingControllerProvider =
    NotifierProvider<DevicePairingController, DevicePairingState>(
      DevicePairingController.new,
    );
