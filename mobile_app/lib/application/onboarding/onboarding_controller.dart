import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/background_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/ports/background_ports.dart';
import '../../domain/services/wifi_credentials.dart';
import '../settings/device_pairing_controller.dart';
import '../settings/user_settings_controller.dart';
import '../speech/announcement_keys.dart';

enum OnboardingStep { welcome, permissions, battery, glasses, finish }

/// Her adımın girişte sesli okunan açıklaması (görme engelli kullanıcı için
/// ekran okuyucudan bağımsız, aynı metin ekranda da gösterilir).
const Map<OnboardingStep, String> onboardingExplanations = {
  OnboardingStep.welcome:
      'EyeCon kurulumuna hoş geldiniz. Dört kısa adım var: izinler, pil ayarı, '
      'gözlük eşleştirme ve bitiş. Her adımda Devam ya da Atla düğmesine '
      'dokunabilirsiniz.',
  OnboardingStep.permissions:
      'Birinci adım: izinler. Kamera izni, çevrenizi görebilmek için gerekir. '
      'Bildirim izni, ekran kapalıyken uygulamanın çalıştığını göstermek için '
      'gerekir. Devam düğmesine dokununca sistem izin pencereleri açılır; her '
      'birinde İzin ver düğmesine dokunun.',
  OnboardingStep.battery:
      'İkinci adım: pil ayarı. Telefon, uygulamayı arka planda durdurabilir; '
      'bu durumda ekran kapalıyken engel uyarıları ve acil durum araması '
      'çalışmaz. Devam düğmesine dokununca açılan pencerede İzin ver '
      'seçeneğini seçerek pil kısıtlamasını kaldırın.',
  OnboardingStep.glasses:
      'Üçüncü adım: gözlük eşleştirme. Gözlüğün Wi-Fi ağ adını ve parolasını '
      'girin. Gözlüğünüz yoksa ya da şimdi eşleştirmek istemiyorsanız Atla '
      'düğmesine dokunun; sonra Ayarlar bölümünden ekleyebilirsiniz.',
  OnboardingStep.finish:
      'Kurulum tamamlandı. Asistanı başlatmak için ana ekrandaki Başlat '
      'düğmesine dokunun.',
};

class OnboardingState {
  final OnboardingStep step;
  final bool busy;

  /// Son eylemin sonucu (ekranda ve sesli); yoksa null.
  final String? message;

  /// Kurulum tamamlandı ve kalıcı işaretlendi.
  final bool completed;

  const OnboardingState({
    this.step = OnboardingStep.welcome,
    this.busy = false,
    this.message,
    this.completed = false,
  });

  OnboardingState copyWith({
    OnboardingStep? step,
    bool? busy,
    String? message,
    bool clearMessage = false,
    bool? completed,
  }) {
    return OnboardingState(
      step: step ?? this.step,
      busy: busy ?? this.busy,
      message: clearMessage ? null : (message ?? this.message),
      completed: completed ?? this.completed,
    );
  }
}

/// İlk açılış kurulumu: izinler (sesli açıklamayla), pil kısıtlamasını
/// kaldırma isteği ve gözlük eşleştirme. Bitince `onboardingDone` kalıcı
/// işaretlenir; kurulum bir daha kendiliğinden açılmaz. Atlanan adımlar
/// Ayarlar'dan sonra yapılabilir.
class OnboardingController extends Notifier<OnboardingState> {
  @override
  OnboardingState build() => const OnboardingState();

  /// İlk adımın açıklamasını okutur (sayfa açılınca bir kez çağrılır).
  void begin() => _speak(onboardingExplanations[OnboardingStep.welcome]!);

  /// Welcome/permissions/battery/glasses adımlarında sonraki adıma geçer.
  void next() => _goTo(OnboardingStep.values[_nextIndex()]);

  /// Adımı yapmadan geçer (izin istenmez); `next` ile aynıdır, ayrı anlamlıdır.
  void skip() => next();

  int _nextIndex() {
    final index = state.step.index + 1;

    return index < OnboardingStep.values.length
        ? index
        : OnboardingStep.values.length - 1;
  }

  /// Kamera ve bildirim izinlerini sırayla ister, sonucu söyler ve ilerler.
  Future<void> grantPermissions() async {
    if (state.busy) return;

    state = state.copyWith(busy: true, clearMessage: true);

    final camera = await ref.read(cameraPermissionProvider).request();
    var notifications = true;

    if (await ref.read(notificationPermissionProvider).status() ==
        NotificationPermission.denied) {
      notifications = await ref.read(notificationPermissionProvider).request();
    }

    final problems = [
      if (!camera)
        'Kamera izni verilmedi; asistan görüntü alamaz. İzni telefon '
            'ayarlarından açabilirsiniz.',
      if (!notifications)
        'Bildirim izni verilmedi; uygulama arka planda yine çalışır ama '
            'bildirim görünmez.',
    ];

    state = state.copyWith(busy: false);

    _advance(problems.isEmpty ? 'İzinler tamam.' : problems.join(' '));
  }

  /// Pil kısıtlamasını kaldırma penceresini açar; dönüşte durumu okuyup söyler.
  Future<void> requestBatteryExemption() async {
    if (state.busy) return;

    state = state.copyWith(busy: true, clearMessage: true);

    final port = ref.read(batteryOptimizationProvider);

    if (await port.optimizationStatus() == BatteryOptimization.restricted) {
      await port.requestExemption();
    }

    final status = await port.optimizationStatus();

    state = state.copyWith(busy: false);

    _advance(
      status == BatteryOptimization.restricted
          ? 'Pil kısıtlaması kaldırılmadı. Ekran kapalıyken uygulama durabilir; '
                'telefon ayarlarından pil kısıtlamasını kaldırabilirsiniz.'
          : 'Pil ayarı tamam.',
    );
  }

  /// Gözlük bilgilerini doğrular ve kaydeder; hata varsa null olmayan mesajı
  /// döner (adım değişmez), başarıda null döner ve ilerler.
  Future<String?> pairGlasses({
    required String ssid,
    required String passphrase,
  }) async {
    if (state.busy) return null;

    state = state.copyWith(busy: true, clearMessage: true);

    final errors = await ref
        .read(devicePairingControllerProvider.notifier)
        .save(ssid: ssid, passphrase: passphrase);

    state = state.copyWith(busy: false);

    final message = _credentialMessage(errors);

    if (message != null) {
      state = state.copyWith(message: message);
      _speak(message);

      return message;
    }

    _advance('Gözlük kaydedildi.');

    return null;
  }

  /// Kurulumu bitirir ve bir daha açılmaması için kalıcı işaretler.
  Future<void> finish() async {
    if (state.completed) return;

    await ref
        .read(userSettingsControllerProvider.notifier)
        .setOnboardingDone(true);

    state = state.copyWith(completed: true);
  }

  String? _credentialMessage(
    ({WifiCredentialError? ssid, WifiCredentialError? passphrase}) errors,
  ) {
    final ssid = switch (errors.ssid) {
      WifiCredentialError.emptySsid => 'Gözlüğün ağ adını girin.',
      WifiCredentialError.ssidTooLong => 'Ağ adı en fazla 32 bayt olabilir.',
      _ => null,
    };
    final passphrase = switch (errors.passphrase) {
      WifiCredentialError.passphraseLength =>
        'Parola 8 ile 63 karakter arasında olmalı.',
      WifiCredentialError.passphraseCharacters =>
        'Parolada yalnızca standart harf, rakam ve işaret kullanın.',
      _ => null,
    };
    final all = [ssid, passphrase].whereType<String>().toList();

    return all.isEmpty ? null : all.join(' ');
  }

  /// Sonucu söyleyip gösterir, sonra sonraki adımın açıklamasını okutur.
  void _advance(String result) {
    final next = OnboardingStep.values[_nextIndex()];

    state = state.copyWith(step: next, message: result);
    _speak('$result ${onboardingExplanations[next]!}');
  }

  void _goTo(OnboardingStep step) {
    state = state.copyWith(step: step, clearMessage: true);
    _speak(onboardingExplanations[step]!);
  }

  void _speak(String text) {
    final queue = ref.read(announcementQueueProvider);

    // Önceki adımın açıklaması yeni adımla çakışmasın.
    unawaited(
      queue.clear().then<void>((_) {
        queue.enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('onboarding'),
            text: text,
            priority: AnnouncementPriority.critical,
          ),
        );
      }),
    );
  }
}

final onboardingControllerProvider =
    NotifierProvider<OnboardingController, OnboardingState>(
      OnboardingController.new,
    );

/// Kayıtlı ayara göre kurulumun tamamlanıp tamamlanmadığı (uygulama açılışı).
final onboardingDoneProvider = FutureProvider<bool>((ref) async {
  try {
    return (await ref.read(settingsRepositoryProvider).load()).onboardingDone;
  } catch (_) {
    // Okunamazsa kullanıcıyı kuruluma zorlamayız.
    return true;
  }
});
