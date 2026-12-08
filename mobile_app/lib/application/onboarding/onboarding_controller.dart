import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/background_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/ports/background_ports.dart';
import '../settings/user_settings_controller.dart';
import '../speech/announcement_keys.dart';
import '../../domain/localization/app_language.dart';

enum OnboardingStep {
  language,
  appearance,
  permissions,
  battery,
  glasses,
  contact,
  finish;

  bool get isFirst => index == 0;

  String get title => switch (this) {
    language => tr('Hoş geldiniz', 'Welcome'),
    appearance => tr('Koyu ekran mı, açık ekran mı?', 'Dark or light screen?'),
    permissions => tr('İzinler', 'Permissions'),
    battery => tr('Pil ayarı', 'Battery setting'),
    glasses => tr('Gözlüğü eşleştirin', 'Pair the glasses'),
    contact => tr('Acil kişi', 'Emergency contact'),
    finish => tr('Kurulum bitti', 'Setup is complete'),
  };

  /// Shown on the screen; also spoken when no screen reader is on.
  String get explanation => switch (this) {
    language => tr(
      'Kurulum yedi kısa adımdan oluşur. Önce dilinizi seçin, sonra Devam '
          'düğmesine basın.',
      'Setup has seven short steps. Choose your language first, then press '
          'Continue.',
    ),
    appearance => tr(
      'Size rahat gelen görünümü seçin. Sonra Ayarlar bölümünden '
          'değiştirebilirsiniz.',
      'Choose the look that is comfortable for you. You can change it later '
          'in Settings.',
    ),
    permissions => tr(
      'Devam düğmesine basınca telefon izin pencerelerini gösterir. Her '
          'birinde İzin ver seçeneğini seçin.',
      'When you press Continue, the phone shows permission windows. Choose '
          'Allow in each one.',
    ),
    battery => tr(
      'Telefon, pil için uygulamayı durdurabilir. O zaman ekran kapalıyken '
          'engel uyarıları ve SOS çalışmaz. Devam düğmesine basın ve açılan '
          'pencerede İzin ver seçeneğini seçin.',
      'The phone may stop the app to save battery. Then obstacle warnings and '
          'SOS do not work with the screen off. Press Continue and choose '
          'Allow in the window.',
    ),
    glasses => tr(
      'Bu adımı bir yardımcıyla yapabilirsiniz. Gözlük yanınızda değilse '
          'atlayın; sonra Ayarlar bölümünden eklenir.',
      'You can do this step with a helper. If the glasses are not with you, '
          'skip it and add them later in Settings.',
    ),
    contact => tr(
      'Gözlüğün düğmesini 5 saniye basılı tutunca bu kişi aranır. Kişi '
          'yoksa SOS arama yapamaz.',
      'Holding the glasses button for 5 seconds calls this person. Without '
          'a contact, SOS cannot call.',
    ),
    finish => tr(
      'Gözlüğün nasıl kullanıldığını sesli tanıtımdan dinleyebilirsiniz. '
          'Tanıtım, Yardım bölümünde de vardır.',
      'Listen to the introduction to learn how to use the glasses. It is '
          'also in Help.',
    ),
  };

  /// "Adım 2 / 7".
  String get counter => tr(
    'Adım ${index + 1} / ${values.length}',
    'Step ${index + 1} of ${values.length}',
  );
}

class OnboardingState {
  final OnboardingStep step;
  final bool busy;

  /// Son eylemin sonucu (ekranda ve sesli); yoksa null.
  final String? message;

  /// [message] bir sorunu anlatıyor (uyarı olarak gösterilir).
  final bool problem;

  /// Kurulum tamamlandı ve kalıcı işaretlendi.
  final bool completed;

  /// Bir izin "bir daha sorma" durumunda: tek yol sistem ayarlarıdır, ekranda
  /// "Ayarları aç" eylemi gösterilir.
  final bool offerSettings;

  const OnboardingState({
    this.step = OnboardingStep.language,
    this.busy = false,
    this.message,
    this.problem = false,
    this.completed = false,
    this.offerSettings = false,
  });

  OnboardingState copyWith({
    OnboardingStep? step,
    bool? busy,
    String? message,
    bool? problem,
    bool clearMessage = false,
    bool? completed,
    bool? offerSettings,
  }) {
    return OnboardingState(
      step: step ?? this.step,
      busy: busy ?? this.busy,
      message: clearMessage ? null : (message ?? this.message),
      problem: problem ?? this.problem,
      completed: completed ?? this.completed,
      offerSettings: offerSettings ?? this.offerSettings,
    );
  }
}

/// İlk açılış kurulumu: izinler (sesli açıklamayla), pil kısıtlamasını
/// kaldırma isteği ve gözlük eşleştirme. Bitince `onboardingDone` kalıcı
/// işaretlenir; kurulum bir daha kendiliğinden açılmaz. Atlanan adımlar
/// Ayarlar'dan sonra yapılabilir.
class OnboardingController extends Notifier<OnboardingState> {
  /// Set by the page: with a screen reader on, it reads the page and the app
  /// stays silent (one channel).
  bool screenReader = false;

  @override
  OnboardingState build() => const OnboardingState();

  /// Reads the current step (when the page opens, after a language change).
  void begin() => _speakStep(state.step);

  void next() {
    if (!state.busy) _goTo(OnboardingStep.values[_nextIndex()]);
  }

  /// Adımı yapmadan geçer (izin istenmez); `next` ile aynıdır, ayrı anlamlıdır.
  void skip() => next();

  void back() {
    if (!state.busy && !state.step.isFirst) {
      _goTo(OnboardingStep.values[state.step.index - 1]);
    }
  }

  /// The glasses or the contact of this step were saved.
  void saved(String message) => _advance(message);

  int _nextIndex() {
    final index = state.step.index + 1;

    return index < OnboardingStep.values.length
        ? index
        : OnboardingStep.values.length - 1;
  }

  /// İzinleri sırayla ister, sonucu söyler ve ilerler.
  Future<void> grantPermissions() async {
    if (state.busy) return;

    state = state.copyWith(
      busy: true,
      clearMessage: true,
      offerSettings: false,
    );

    // With the glasses, their camera is used, not the phone's.
    final camera =
        ref.read(appEnvironmentProvider) == AppEnvironment.device ||
        await ref.read(cameraPermissionProvider).request();
    var notifications = true;

    if (await ref.read(notificationPermissionProvider).status() ==
        NotificationPermission.denied) {
      notifications = await ref.read(notificationPermissionProvider).request();
    }

    final call = await ref.read(emergencyCallPortProvider).prepare();

    final settings = ref.read(permissionSettingsProvider);
    final cameraBlocked =
        !camera &&
        await settings.isPermanentlyDenied(
          AppPermission.camera,
          assumeAsked: true,
        );
    final notificationsBlocked =
        !notifications &&
        await settings.isPermanentlyDenied(
          AppPermission.notifications,
          assumeAsked: true,
        );

    final callBlocked =
        !call &&
        await settings.isPermanentlyDenied(
          AppPermission.callPhone,
          assumeAsked: true,
        );

    // When the system will not ask again, "try again" is wrong: only the
    // system settings can grant the permission.
    final problems = [
      if (!camera)
        cameraBlocked
            ? tr(
                'Kamera izni verilmedi; EyeCon görüntü alamaz. Sistem artık '
                    'izin sormayacak; Ayarları aç düğmesine dokunup izni verin.',
                'Camera permission was not granted; EyeCon cannot see. The system will not ask again; tap Open settings and grant it.',
              )
            : tr(
                'Kamera izni verilmedi; EyeCon görüntü alamaz. İzni telefon '
                    'ayarlarından açabilirsiniz.',
                'Camera permission was not granted; EyeCon cannot see. You can grant it in the phone settings.',
              ),
      if (!notifications)
        notificationsBlocked
            ? tr(
                'Bildirim izni verilmedi; uygulama arka planda yine çalışır ama '
                    'bildirim görünmez. İzin için Ayarları aç düğmesine dokunun.',
                'Notification permission was not granted; the app still works in the background but shows no notification. To allow it, tap Open settings.',
              )
            : tr(
                'Bildirim izni verilmedi; uygulama arka planda yine çalışır ama '
                    'bildirim görünmez.',
                'Notification permission was not granted; the app still works in the background but shows no notification.',
              ),
      if (!call)
        callBlocked
            ? tr(
                'Telefon izni verilmedi; SOS arama yapamaz. İzin için Ayarları '
                    'aç düğmesine basın.',
                'Phone permission was not granted; SOS cannot call. To allow it, press Open settings.',
              )
            : tr(
                'Telefon izni verilmedi; SOS arama yapamaz.',
                'Phone permission was not granted; SOS cannot call.',
              ),
    ];

    state = state.copyWith(busy: false);

    _advance(
      problems.isEmpty
          ? tr('İzinler tamam.', 'Permissions are set.')
          : problems.join(' '),
      problem: problems.isNotEmpty,
      offerSettings: cameraBlocked || notificationsBlocked || callBlocked,
    );
  }

  /// Sistem uygulama ayarlarını açar ("Ayarları aç" eylemi).
  Future<void> openAppSettings() async {
    await ref.read(permissionSettingsProvider).openAppSettings();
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
          ? tr(
              'Pil kısıtlaması kaldırılmadı. Ekran kapalıyken uygulama durabilir; '
                  'telefon ayarlarından pil kısıtlamasını kaldırabilirsiniz.',
              'The battery restriction was not removed. The app may stop with the screen off; you can remove the restriction in the phone settings.',
            )
          : tr('Pil ayarı tamam.', 'Battery setting done.'),
      problem: status == BatteryOptimization.restricted,
    );
  }

  /// Kurulumu bitirir ve bir daha açılmaması için kalıcı işaretler.
  Future<void> finish() async {
    if (state.completed) return;

    await ref
        .read(userSettingsControllerProvider.notifier)
        .setOnboardingDone(true);

    ref
        .read(announcementQueueProvider)
        .stopWhere((a) => a.key.startsWith('onboarding'));
    state = state.copyWith(completed: true);
  }

  /// Sonucu söyleyip gösterir, sonra sonraki adıma geçer.
  void _advance(
    String result, {
    bool problem = false,
    bool offerSettings = false,
  }) {
    final next = OnboardingStep.values[_nextIndex()];

    state = state.copyWith(
      step: next,
      message: result,
      problem: problem,
      offerSettings: offerSettings,
    );
    _speakStep(next, before: result);
  }

  void _goTo(OnboardingStep step) {
    state = state.copyWith(
      step: step,
      clearMessage: true,
      offerSettings: false,
    );
    _speakStep(step);
  }

  void _speakStep(OnboardingStep step, {String? before}) {
    if (screenReader) return;

    final title = step.title;

    _speak(
      [
        ?before,
        tr('Adım ${step.index + 1}.', 'Step ${step.index + 1}.'),
        title.endsWith('?') ? title : '$title.',
        step.explanation,
      ].join(' '),
    );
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
            always: true,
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
