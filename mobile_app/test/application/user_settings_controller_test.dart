import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/settings/scaled_haptic_port.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/haptic_strength.dart';

import '../fakes/fakes.dart';

void main() {
  late InMemorySettingsRepository repository;
  late FakeTts tts;
  late FakeEmergencyCall call;
  late ProviderContainer container;

  UserSettingsController controller() =>
      container.read(userSettingsControllerProvider.notifier);

  UserSettings current() => container.read(userSettingsControllerProvider);

  setUp(() {
    repository = InMemorySettingsRepository();
    tts = FakeTts();
    call = FakeEmergencyCall();
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repository),
        ttsProvider.overrideWithValue(tts),
        emergencyCallPortProvider.overrideWithValue(call),
      ],
    );
  });

  tearDown(() => container.dispose());

  test('depodaki ayarlar yüklenir ve TTS\'e uygulanır', () async {
    await repository.save(const UserSettings(ttsRate: 0.8, ttsVolume: 0.5));

    container.read(userSettingsControllerProvider);
    await pumpEventQueue();

    expect(current().ttsRate, 0.8);
    expect(tts.configured.last, (0.8, 0.5));
  });

  test(
    'konuşma hızı ve ses sınırlanır, kaydedilir ve TTS\'e iletilir',
    () async {
      await controller().setSpeechRate(5);
      await controller().setVolume(-1);

      expect(current().ttsRate, UserSettingsController.maxRate);
      expect(current().ttsVolume, 0.0);
      expect((await repository.load()).ttsRate, UserSettingsController.maxRate);
      expect(tts.configured.last, (UserSettingsController.maxRate, 0.0));
    },
  );

  test('titreşim şiddeti 10-100 aralığına sınırlanır', () async {
    await controller().setHapticIntensity(3);
    expect(current().hapticIntensity, 10);

    await controller().setHapticIntensity(250);
    expect(current().hapticIntensity, 100);

    await controller().setHapticIntensity(55);
    expect((await repository.load()).hapticIntensity, 55);
  });

  group('acil durum kişisi', () {
    test('geçersiz numara reddedilir, kaydedilmez', () async {
      final result = await controller().saveEmergencyContact(
        name: 'Ayşe',
        number: 'abc',
      );

      expect(result, ContactSaveResult.invalidNumber);
      expect((await repository.load()).emergencyNumber, isEmpty);
      expect(call.prepareCount, 0);
    });

    test(
      'geçerli numara normalize edilir, doğrulanır ve arama izni istenir',
      () async {
        final result = await controller().saveEmergencyContact(
          name: '  Ayşe ',
          number: '+90 (555) 111 22 33',
        );

        expect(result, ContactSaveResult.saved);

        final stored = await repository.load();

        expect(stored.emergencyName, 'Ayşe');
        expect(stored.emergencyNumber, '+905551112233');
        expect(stored.hasVerifiedContact, isTrue);
        expect(call.prepareCount, 1);
      },
    );

    test('kişi silinince doğrulama da kalkar', () async {
      await controller().saveEmergencyContact(
        name: 'Ayşe',
        number: '+905551112233',
      );
      await controller().clearEmergencyContact();

      final stored = await repository.load();

      expect(stored.emergencyNumber, isEmpty);
      expect(stored.hasVerifiedContact, isFalse);
    });
  });

  test('ayar değişikliği ModeObserver\'ın yazdığı son modu ezmez', () async {
    controller();
    await pumpEventQueue();

    // ModeObserver depoya doğrudan yazar (denetleyicinin bayat durumu dışında).
    await repository.save(
      (await repository.load()).copyWith(lastUserMode: OperatingMode.full),
    );

    await controller().setVolume(0.4);

    expect((await repository.load()).lastUserMode, OperatingMode.full);
  });

  group('ScaledHapticPort', () {
    late FakeHaptic inner;
    var percent = 100;

    setUp(() {
      inner = FakeHaptic();
      percent = 100;
    });

    HapticCommand command(int intensity) => HapticCommand(
      side: HapticSide.left,
      pattern: HapticPattern.rapid,
      intensity: intensity,
      duration: const Duration(milliseconds: 300),
    );

    test(
      'seçilen seviyenin şiddetini gönderir, diğer alanları korur',
      () async {
        percent = 50;

        await ScaledHapticPort(inner, () => percent).send(command(200));

        expect(inner.sent.single.intensity, hapticIntensityForLevel(50));
        expect(inner.sent.single.side, HapticSide.left);
        expect(inner.sent.single.pattern, HapticPattern.rapid);
        expect(inner.sent.single.duration, const Duration(milliseconds: 300));
      },
    );

    test('komutun kendi şiddeti ne olursa olsun seviye belirler', () async {
      final port = ScaledHapticPort(inner, () => percent);

      await port.send(command(140));
      percent = 10;
      await port.send(command(3));

      expect(inner.sent.map((c) => c.intensity), [255, 128]);
    });

    test('ayar her gönderimde güncel okunur', () async {
      final port = ScaledHapticPort(inner, () => percent);

      await port.send(command(100));
      percent = 20;
      await port.send(command(100));

      expect(inner.sent.map((c) => c.intensity), [255, 142]);
    });
  });
}
