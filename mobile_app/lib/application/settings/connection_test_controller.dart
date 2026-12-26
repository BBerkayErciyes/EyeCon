import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_providers.dart';
import '../../domain/ports/device_network_port.dart';
import '../../domain/services/wifi_credentials.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_state.dart';
import '../../domain/localization/app_language.dart';

enum ConnectionTestStatus { idle, testing, success, failed }

class ConnectionTestState {
  final ConnectionTestStatus status;

  /// Kullanıcıya gösterilen ve okunan sonuç; SSID ya da parola içermez.
  final String? message;

  const ConnectionTestState({
    this.status = ConnectionTestStatus.idle,
    this.message,
  });

  bool get testing => status == ConnectionTestStatus.testing;
}

/// Eşleştirmede "Bağlantıyı dene": girilen SSID/parolayla gözlüğün ağına TEK
/// bir katılma denemesi yapar ve sonuç ne olursa olsun ağdan ayrılır
/// (`leave`, `finally`). Asistan çalışırken (gözlük bağlantısı kullanılıyorken)
/// deneme yapılmaz; deneme sürerken ikinci çağrı yok sayılır.
///
/// Hiçbir şey günlüğe yazılmaz; mesajlar sabit metinlerdir, girilen değerleri
/// içermez.
class ConnectionTestController extends Notifier<ConnectionTestState> {
  static const Duration timeout = Duration(seconds: 20);

  static String get successMessage =>
      tr('Gözlük ağına bağlanıldı.', 'Connected to the glasses network.');
  static String get failedMessage => tr(
    'Gözlük ağına katılınamadı. Ağ adını ve parolayı, gözlüğün açık ve '
        'yakında olduğunu kontrol edin. Ağ adında büyük ve küçük harfe dikkat '
        'edin.',
    'Could not join the glasses network. Check the name and password, and that the glasses are on and nearby. The network name is case sensitive.',
  );
  static String get unsupportedMessage => tr(
    'Bu telefon sürümü gözlük bağlantısını desteklemiyor.',
    'This phone version does not support the glasses connection.',
  );

  /// Platformun `invalid` yanıtı (Dart doğrulaması geçtiği hâlde).
  static String get invalidMessage => tr(
    'Gözlük ağ adı veya parolası geçersiz.',
    'Invalid glasses network name or password.',
  );

  @override
  ConnectionTestState build() => const ConnectionTestState();

  /// Asistan başlıyor, çalışıyor ya da duruyorsa true: deneme çalışan
  /// bağlantıyı bozar.
  bool get blocked =>
      isAssistantActive(ref.read(assistantControllerProvider).phase);

  static bool isAssistantActive(AssistantPhase phase) =>
      phase == AssistantPhase.starting ||
      phase == AssistantPhase.running ||
      phase == AssistantPhase.stopping;

  /// Gerçek katılma yalnızca Android'de vardır (başka platformda ağ portu
  /// her zaman "başarılı" döner) ve `EYECON_NET=none` iken kapalıdır.
  bool get available =>
      ref.read(connectionTestPlatformSupportedProvider) &&
      !ref.read(deviceConnectionConfigProvider).skipNetwork;

  /// Önceki sonucu siler (deneme sürüyorsa etkisiz).
  void reset() {
    if (state.testing) return;

    state = const ConnectionTestState();
  }

  Future<void> test({required String ssid, required String passphrase}) async {
    if (state.testing || blocked || !available) return;

    final invalid = describeWifiCredentialErrors(
      validateWifiCredentials(ssid: ssid, passphrase: passphrase),
    );

    if (invalid != null) {
      state = ConnectionTestState(
        status: ConnectionTestStatus.failed,
        message: invalid,
      );
      return;
    }

    state = const ConnectionTestState(status: ConnectionTestStatus.testing);

    final network = ref.read(deviceNetworkPortProvider);
    var joined = false;
    var message = failedMessage;

    try {
      await network
          .join(ssid: ssid.trim(), passphrase: passphrase)
          .timeout(timeout);

      joined = true;
      message = successMessage;
    } on NetworkJoinException catch (error) {
      message = _messageFor(error.reason);
    } catch (_) {
      // Zaman aşımı ya da beklenmeyen hata: genel "katılınamadı".
      message = failedMessage;
    } finally {
      try {
        await network.leave();
      } catch (_) {
        // Ayrılırken hata önemsizdir.
      }
    }

    state = ConnectionTestState(
      status: joined
          ? ConnectionTestStatus.success
          : ConnectionTestStatus.failed,
      message: message,
    );
  }

  static String _messageFor(String reason) {
    switch (reason) {
      case 'unsupported':
        return unsupportedMessage;
      case 'invalid':
        return invalidMessage;
      default:
        // unavailable, denied, timeout ve bilinmeyenler.
        return failedMessage;
    }
  }
}

/// "Bağlantıyı dene" bu platformda anlamlı mı (yalnızca Android: diğerlerinde
/// `PassthroughNetwork` katılmadan "başarılı" der). Testlerde geçersiz kılınır.
final connectionTestPlatformSupportedProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
);

final connectionTestControllerProvider =
    NotifierProvider<ConnectionTestController, ConnectionTestState>(
      ConnectionTestController.new,
    );
