import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/haptic_command.dart';
import '../speech/announcement_keys.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/services/phone_number.dart';
import '../../domain/services/allergen_labels.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/haptic_strength.dart';

enum ContactSaveResult { saved, invalidNumber, failed }

/// Kullanıcı ayarları (konuşma hızı/sesi, titreşim şiddeti, acil durum kişisi).
///
/// Depo tek doğruluk kaynağıdır: her değişiklik depodan okunan son değer
/// üzerine uygulanır; böylece `ModeObserver`'ın yazdığı `lastUserMode` ezilmez.
class UserSettingsController extends Notifier<UserSettings> {
  static const double minRate = 0.3;
  static const double maxRate = 1.0;
  static const int minHaptic = kMinHapticLevel;
  static const int maxHaptic = kMaxHapticLevel;

  static String get hapticNotConnectedMessage => tr(
    'Ayar kaydedildi. Gözlük bağlı değil, örnek titreşim gönderilemedi.',
    'Setting saved. Glasses not connected, the sample was not sent.',
  );
  static String get hapticFailedMessage => tr(
    'Ayar kaydedildi. Örnek titreşim çalınamadı.',
    'Setting saved. The sample vibration could not be played.',
  );

  /// Spoken when a settings write fails (same text on screen).
  static String get saveFailedMessage =>
      tr('Kaydedilemedi. Tekrar deneyin.', 'Could not save. Please try again.');

  /// A failed write is announced at most once per window (burst guard, like
  /// the global error handler); the failure itself is always handled.
  static const Duration failureAnnounceWindow = Duration(seconds: 10);

  /// Replaceable clock (tests).
  DateTime Function() clock = DateTime.now;

  DateTime? _lastFailureAnnounced;

  /// Writes that failed since the app started (count only, no content).
  int failedWrites = 0;

  @override
  UserSettings build() {
    unawaited(load());

    return const UserSettings();
  }

  /// Kayıtlı ayarları okur ve TTS'e uygular. Uygulama açılışında da çağrılır.
  Future<void> load() async {
    try {
      final stored = await ref.read(settingsRepositoryProvider).load();

      // Set before the state changes, so listeners already see it.
      L10n.current = stored.language;
      state = stored;

      await _applyAudio(stored);
    } catch (_) {
      // Okunamazsa varsayılanlarla devam edilir.
    }
  }

  /// Changes the text on screen and the spoken language together.
  Future<void> setLanguage(AppLanguage language) =>
      _update((s) => s.copyWith(language: language));

  Future<void> setSpeechRate(double rate) =>
      _update((s) => s.copyWith(ttsRate: rate.clamp(minRate, maxRate)));

  /// Turning speech off also cuts what is being said.
  Future<void> setSpeechEnabled(bool on) async {
    final saved = await _update((s) => s.copyWith(speechEnabled: on));

    if (saved && !on) {
      ref.read(announcementQueueProvider).stopWhere((a) => !a.always);
    }
  }

  Future<void> setVibrationEnabled(bool on) =>
      _update((s) => s.copyWith(vibrationEnabled: on));

  /// Null is the phone's default voice.
  Future<void> setVoice(String? voice) => _update(
    (s) => voice == null
        ? s.copyWith(clearTtsVoice: true)
        : s.copyWith(ttsVoice: voice),
  );

  Future<void> setVolume(double volume) =>
      _update((s) => s.copyWith(ttsVolume: volume.clamp(0.0, 1.0)));

  /// A mode the user picked on screen. Saved here, not only by `ModeObserver`:
  /// the observer runs only while the assistant does, and at the next start it
  /// would restore the previous mode over this choice. Returns false (nothing
  /// saved) when the mode port rejects it.
  Future<bool> selectMode(OperatingMode mode) async {
    final accepted = await ref.read(modePortProvider).setMode(mode);

    if (accepted) await _update((s) => s.copyWith(lastUserMode: mode));

    return accepted;
  }

  /// Puts [mode] back after a temporary change (dataset recording). Saved also when the
  /// glasses cannot be reached now, so the next start or reboot does not bring back the
  /// temporary mode. True when the glasses accepted it.
  Future<bool> restoreMode(OperatingMode mode) async {
    final accepted = await ref.read(modePortProvider).setMode(mode);

    await _update((s) => s.copyWith(lastUserMode: mode));

    return accepted;
  }

  /// Profili ELLE sabitler (otomatik seçimi kapatır). `accurate` yalnızca böyle seçilir.
  /// Clears the model variant: it would override the file of every profile.
  Future<void> setModelProfile(ModelProfile profile) => _update(
    (s) => s.copyWith(
      modelProfile: profile,
      modelProfileAuto: false,
      clearModelVariant: true,
    ),
  );

  /// Açık: profil güç moduna göre seçilir; kapalı: [setModelProfile] ile sabitlenen profil.
  /// Turning it on clears the model variant, like [setModelProfile].
  Future<void> setModelProfileAuto(bool auto) => _update(
    (s) => s.copyWith(modelProfileAuto: auto, clearModelVariant: auto),
  );

  /// `null` profilin varsayılan modeline döner.
  Future<void> setModelVariant(String? fileName) => _update(
    (s) => fileName == null
        ? s.copyWith(clearModelVariant: true)
        : s.copyWith(modelVariant: fileName),
  );

  Future<void> setCapturePreset(CapturePreset preset) =>
      _update((s) => s.copyWith(capturePreset: preset));

  /// Dark or light screen; the choice is stored and kept across restarts.
  Future<void> setAppearance(AppAppearance appearance) =>
      _update((s) => s.copyWith(appearance: appearance));

  Future<void> setDeveloperMode(bool on) =>
      _update((s) => s.copyWith(developerMode: on));

  /// Developer: "Son kare" card on the device home screen (debug/profile only).
  Future<void> setFramePreviewEnabled(bool on) =>
      _update((s) => s.copyWith(framePreviewEnabled: on));

  /// Privacy: when on, scanned barcode numbers are sent to Open Food Facts.
  Future<void> setProductLookupEnabled(bool on) =>
      _update((s) => s.copyWith(productLookupEnabled: on));

  /// Normalized allergen tags the user wants warnings for.
  Future<void> setAllergenProfile(List<String> tags) =>
      _update((s) => s.copyWith(allergenProfile: normalizeAllergenTags(tags)));

  Future<void> setOnboardingDone(bool done) =>
      _update((s) => s.copyWith(onboardingDone: done));

  /// Returns false when the write failed (already announced).
  Future<bool> setHapticIntensity(int percent) => _update(
    (s) => s.copyWith(hapticIntensity: percent.clamp(minHaptic, maxHaptic)),
  );

  /// Sample vibration at the stored strength, so the user can feel the choice. In
  /// device mode it goes to the glasses; when it cannot be sent the user is told.
  Future<void> previewHaptic() async {
    try {
      await ref
          .read(scaledHapticProvider)
          .send(
            const HapticCommand(
              side: HapticSide.both,
              pattern: HapticPattern.doublePulse,
              intensity: kMaxHapticIntensity,
              duration: Duration(milliseconds: 400),
            ),
          );
    } catch (_) {
      final glasses = ref.read(appEnvironmentProvider) == AppEnvironment.device;

      ref
          .read(announcementQueueProvider)
          .enqueue(
            Announcement(
              key: AnnouncementKeyFactory.shared.next('settings:haptic'),
              text: glasses ? hapticNotConnectedMessage : hapticFailedMessage,
              priority: AnnouncementPriority.high,
            ),
          );
    }
  }

  /// Numarayı doğrular, arama iznini şimdiden ister ve kişiyi kaydeder.
  /// Çağıran, kullanıcıdan onay aldıktan sonra çağırmalıdır: kaydedilen kişi
  /// doğrulanmış sayılır ve SOS'ta aranır.
  Future<ContactSaveResult> saveEmergencyContact({
    required String name,
    required String number,
  }) async {
    final normalized = normalizePhoneNumber(number);

    if (normalized == null) return ContactSaveResult.invalidNumber;

    await ref.read(emergencyCallPortProvider).prepare();

    final written = await _update(
      (s) => s.copyWith(
        emergencyName: name.trim(),
        emergencyNumber: normalized,
        emergencyVerifiedAt: DateTime.now(),
      ),
    );

    return written ? ContactSaveResult.saved : ContactSaveResult.failed;
  }

  Future<void> clearEmergencyContact() => _update(
    (s) => s.copyWith(
      emergencyName: '',
      emergencyNumber: '',
      clearVerification: true,
    ),
  );

  /// Güncel hız ve ses düzeyiyle örnek cümle okutur.
  void previewSpeech() {
    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('settings:preview'),
            text: tr(
              'Bu, konuşma hızı ve ses düzeyi örneğidir.',
              'This is a sample of the speech speed and volume.',
            ),
            priority: AnnouncementPriority.high,
            always: true,
          ),
        );
  }

  /// Applies [change] to the stored settings. Returns false when the write
  /// failed: the in-memory state is then NOT changed (it must not claim a value
  /// that was not stored) and the failure is announced, rate limited.
  Future<bool> _update(UserSettings Function(UserSettings) change) async {
    try {
      final repository = ref.read(settingsRepositoryProvider);
      final next = change(await repository.load());

      await repository.save(next);

      L10n.current = next.language;
      state = next;

      await _applyAudio(next);

      return true;
    } catch (_) {
      _reportWriteFailure();

      return false;
    }
  }

  void _reportWriteFailure() {
    failedWrites++;

    final now = clock();
    final last = _lastFailureAnnounced;

    if (last != null && now.difference(last) < failureAnnounceWindow) return;

    _lastFailureAnnounced = now;

    try {
      ref
          .read(announcementQueueProvider)
          .enqueue(
            Announcement(
              key: AnnouncementKeyFactory.shared.next('settings:save_failed'),
              text: saveFailedMessage,
              priority: AnnouncementPriority.critical,
            ),
          );
    } catch (_) {
      // Reporting must never throw out of the controller.
    }
  }

  Future<void> _applyAudio(UserSettings settings) async {
    try {
      await ref
          .read(ttsProvider)
          .configure(
            rate: settings.ttsRate,
            volume: settings.ttsVolume,
            voice: settings.ttsVoice,
          );
    } catch (_) {
      // Ses ayarı uygulanamazsa uyarılar yine mevcut ayarla okunur.
    }
  }
}

final userSettingsControllerProvider =
    NotifierProvider<UserSettingsController, UserSettings>(
      UserSettingsController.new,
    );
