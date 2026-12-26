import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/application/mode/mode_observer.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/localization/app_language.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeModePort mode;
  late FakeTts tts;
  late AnnouncementQueue queue;
  late InMemorySettingsRepository settings;
  late InMemoryEventLogRepository log;
  late ModeObserver observer;

  /// Her bildirimin bitmesini bekleyerek sırayla okunanları toplar.
  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await pumpEventQueue();
      tts.finishCurrent();
    }
  }

  setUp(() async {
    mode = FakeModePort();
    tts = FakeTts();
    queue = AnnouncementQueue(tts: tts, cooldown: Duration.zero);
    settings = InMemorySettingsRepository();
    log = InMemoryEventLogRepository();
    observer = ModeObserver(
      mode: mode,
      announcements: queue,
      logger: EventLogger(log),
      settings: settings,
    );
    await observer.start();
  });

  tearDown(() async {
    await observer.stop();
    await queue.dispose();
  });

  ModeState state({
    OperatingMode user = OperatingMode.home,
    ModeOverride override = ModeOverride.none,
    PowerState power = PowerState.active,
    OperatingMode? effective,
    ModeCause cause = ModeCause.button,
  }) {
    return ModeState(
      userMode: user,
      overrideKind: override,
      power: power,
      effective: effective ?? user,
      cause: cause,
    );
  }

  group('Ev modu: engel uyarısı kapalı', () {
    test('the announcement says so in English too', () async {
      L10n.current = AppLanguage.en;
      addTearDown(() => L10n.current = AppLanguage.tr);

      mode.emit(state(user: OperatingMode.saver));
      await settle();
      mode.emit(state());
      await settle();

      expect(tts.spoken.last, 'Home mode. Camera off, obstacle warning off.');
    });

    for (final onConnect in [true, false]) {
      test(
        'glasses already in Home at connect (announce=$onConnect)',
        () async {
          await observer.stop();
          mode.state = const ModeState(power: PowerState.grace);

          final other = ModeObserver(
            mode: mode,
            announcements: queue,
            announceHomeOnConnect: onConnect,
          );
          addTearDown(other.stop);
          await other.start();

          mode.emit(state(cause: ModeCause.sync));
          await settle();

          expect(
            tts.spoken,
            onConnect
                ? ['Ev modu. Kamera kapalı, engel uyarısı kapalı.']
                : isEmpty,
          );
        },
      );
    }

    test(
      'fresh install: no mode is sent to the glasses, none is saved',
      () async {
        mode.emit(state(user: OperatingMode.saver, cause: ModeCause.boot));
        await settle();

        expect(mode.setModes, isEmpty);
        expect((await settings.load()).lastUserMode, isNull);
      },
    );

    test('the placeholder state before any report is not "warning off"', () {
      expect(const ModeState().obstacleWarningOff, isFalse);
      expect(state(cause: ModeCause.boot).obstacleWarningOff, isTrue);
      expect(
        state(
          power: PowerState.grace,
          cause: ModeCause.sync,
        ).obstacleWarningOff,
        isTrue,
      );
      expect(state(user: OperatingMode.saver).obstacleWarningOff, isFalse);
    });
  });

  group('mod bildirimleri', () {
    test('Home -> Saver -> Full -> Home', () async {
      mode.emit(state(user: OperatingMode.saver));
      await settle();
      mode.emit(state(user: OperatingMode.full));
      await settle();
      mode.emit(state());
      await settle();

      expect(tts.spoken, [
        'Tasarruf modu. Yakın engelde görüntü alınır.',
        'Tam mod. Kamera sürekli açık.',
        'Ev modu. Kamera kapalı, engel uyarısı kapalı.',
      ]);
    });

    test('değişiklik yoksa bildirim yok', () async {
      mode.emit(state(cause: ModeCause.sync));
      await settle();

      expect(tts.spoken, isEmpty);
    });

    test('Grace sırasında seçilen mod (kullanıcı modu) bildirilir', () async {
      mode.emit(state(user: OperatingMode.saver, power: PowerState.grace));
      await settle();

      expect(tts.spoken.single, startsWith('Tasarruf modu'));
    });
  });

  group('otomatik geçersiz kılma bildirimleri', () {
    test('düşük pil: Full ise tasarrufa düşüş söylenir', () async {
      mode.emit(
        state(
          user: OperatingMode.full,
          override: ModeOverride.lowBattery,
          effective: OperatingMode.saver,
          cause: ModeCause.override,
        ),
      );
      await settle();

      expect(tts.spoken.single, contains('tasarruf modu kullanılıyor'));
    });

    test('düşük pil: Home/Saver için yalnızca "Pil düşük."', () async {
      mode.emit(
        state(
          user: OperatingMode.saver,
          override: ModeOverride.lowBattery,
          cause: ModeCause.override,
        ),
      );
      await settle();

      expect(tts.spoken, ['Pil düşük.']);
    });

    test(
      'kritik pil kritik öncelikle ve SOS yönlendirmesiyle bildirilir',
      () async {
        mode.emit(
          state(
            override: ModeOverride.critical,
            power: PowerState.criticalStandby,
            cause: ModeCause.override,
          ),
        );
        await settle();

        expect(tts.spoken.single, contains('Pil kritik'));
        expect(tts.spoken.single, contains('basılı tutun'));
      },
    );

    test('SosWindow açılışı bildirilir', () async {
      mode.emit(
        state(
          override: ModeOverride.critical,
          power: PowerState.criticalStandby,
        ),
      );
      await settle();
      tts.spoken.clear();

      mode.emit(
        state(override: ModeOverride.critical, power: PowerState.sosWindow),
      );
      await settle();

      expect(tts.spoken.single, contains('Acil durum penceresi'));
    });

    test('Offline-Reflex ve uyanma', () async {
      mode.emit(
        state(
          override: ModeOverride.offlineReflex,
          power: PowerState.offlineReflex,
          cause: ModeCause.override,
        ),
      );
      await settle();

      expect(tts.spoken.single, contains('Telefon bağlantısı yok'));

      mode.emit(state(power: PowerState.grace));
      await settle();

      expect(tts.spoken.last, 'Gözlük uyandı.');
    });

    test('kritikten çıkış düşük bölgeye ise bunu söyler', () async {
      mode.emit(
        state(
          override: ModeOverride.critical,
          power: PowerState.criticalStandby,
        ),
      );
      await settle();
      mode.emit(
        state(override: ModeOverride.lowBattery, power: PowerState.grace),
      );
      await settle();

      expect(tts.spoken.last, contains('hâlâ düşük'));
      expect(tts.spoken.last, contains('yeniden bağlanıyor'));
    });

    test('pil toparlanınca bildirilir', () async {
      mode.emit(
        state(
          override: ModeOverride.critical,
          power: PowerState.criticalStandby,
        ),
      );
      await settle();
      mode.emit(state(power: PowerState.grace));
      await settle();

      expect(tts.spoken.last, 'Pil yeterli. Gözlük yeniden bağlanıyor.');
    });
  });

  group('günlük ve kalıcılık', () {
    test('mod ve override değişimi günlüğe yazılır', () async {
      mode.emit(
        state(
          user: OperatingMode.full,
          override: ModeOverride.lowBattery,
          effective: OperatingMode.saver,
          cause: ModeCause.override,
        ),
      );
      await pumpEventQueue();

      final types = log.entries.map((e) => e.type).toList();

      expect(types, containsAll([EventType.override, EventType.modeChange]));
      expect(
        log.entries.firstWhere((e) => e.type == EventType.override).severity,
        EventSeverity.warning,
      );
    });

    test('son kullanıcı modu kalıcılaştırılır', () async {
      mode.emit(state(user: OperatingMode.saver));
      await pumpEventQueue();

      expect((await settings.load()).lastUserMode, OperatingMode.saver);
    });

    test('başlangıçta kayıtlı mod cihaza uygulanır', () async {
      await observer.stop();
      await settings.save(const UserSettings(lastUserMode: OperatingMode.full));

      final other = ModeObserver(
        mode: mode,
        announcements: queue,
        settings: settings,
      );
      addTearDown(other.stop);

      await other.start();

      expect(mode.setModes, [OperatingMode.full]);
    });

    group('firmware yeniden başlatması (cause=boot)', () {
      setUp(() async {
        await settings.save(
          const UserSettings(lastUserMode: OperatingMode.full),
        );
        mode.setModes.clear();
      });

      test('kayıtlı kullanıcı modu boot sonrası geri verilir', () async {
        mode.emit(state(cause: ModeCause.boot));
        await pumpEventQueue();

        expect(mode.setModes, [OperatingMode.full]);
      });

      test('boot durumu kayıtlı modu ezmez', () async {
        mode.emit(state(cause: ModeCause.boot));
        await pumpEventQueue();
        mode.emit(state(user: OperatingMode.saver, cause: ModeCause.boot));
        await pumpEventQueue();

        expect((await settings.load()).lastUserMode, OperatingMode.full);
      });

      test('boot dışındaki nedenlerde geri verilmez', () async {
        for (final cause in [
          ModeCause.phone,
          ModeCause.button,
          ModeCause.override,
          ModeCause.sync,
        ]) {
          mode.emit(state(cause: cause));
          mode.emit(state(user: OperatingMode.saver, cause: cause));
          await pumpEventQueue();
        }

        expect(mode.setModes, isEmpty);
      });

      test('pil kritik/SOS penceresinde (aktif değil) geri verilmez', () async {
        mode.emit(
          state(
            override: ModeOverride.critical,
            power: PowerState.sosWindow,
            cause: ModeCause.boot,
          ),
        );
        await pumpEventQueue();

        expect(mode.setModes, isEmpty);
      });

      test('kayıtlı mod zaten güncelse geri verme gönderilmez', () async {
        mode.emit(state(user: OperatingMode.full, cause: ModeCause.boot));
        await pumpEventQueue();

        expect(mode.setModes, isEmpty);
      });
    });

    test('kayıtlı mod zaten güncelse MODE_SET gönderilmez', () async {
      await observer.stop();

      final other = ModeObserver(
        mode: mode,
        announcements: queue,
        settings: settings,
      );
      addTearDown(other.stop);

      await other.start();

      expect(mode.setModes, isEmpty);
    });
  });
}
