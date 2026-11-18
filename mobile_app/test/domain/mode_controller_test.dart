import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/services/mode_controller.dart';

void main() {
  late DateTime now;
  late ModeController controller;

  void advance(Duration d) {
    now = now.add(d);
    controller.tick();
  }

  /// Etkin duruma getirir: istemci bağlı, kullanıcı modu `mode`.
  void goActive([OperatingMode mode = OperatingMode.home]) {
    controller.onClientConnected();
    controller.setUserMode(mode);
  }

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    controller = ModeController(clock: () => now);
  });

  tearDown(() => controller.dispose());

  group('başlangıç ve bağlantı', () {
    test('açılış: Grace, Home, geçersiz kılma yok', () {
      expect(controller.state.power, PowerState.grace);
      expect(controller.state.userMode, OperatingMode.home);
      expect(controller.state.effective, OperatingMode.home);
      expect(controller.state.overrideKind, ModeOverride.none);
      expect(controller.state.cause, ModeCause.boot);
    });

    test('Grace -> Active: istemci bağlanınca', () {
      controller.onClientConnected();

      expect(controller.state.power, PowerState.active);
    });

    test('T6 Active -> Grace: istemci kopunca; kullanıcı modu korunur', () {
      goActive(OperatingMode.saver);
      controller.onClientLost();

      expect(controller.state.power, PowerState.grace);
      expect(controller.state.userMode, OperatingMode.saver);
      // İstemci yokken kamera kullanılamaz.
      expect(controller.state.effective, OperatingMode.home);
      expect(controller.state.cameraAllowed, isFalse);
    });

    test('yeniden bağlanınca kullanıcı modu geri gelir', () {
      goActive(OperatingMode.full);
      controller.onClientLost();
      controller.onClientConnected();

      expect(controller.state.effective, OperatingMode.full);
    });
  });

  group('kullanıcı modu (T1-T3)', () {
    test('T1 Home -> Saver', () {
      goActive();

      expect(controller.setUserMode(OperatingMode.saver), isTrue);
      expect(controller.state.effective, OperatingMode.saver);
      expect(controller.state.cause, ModeCause.phone);
    });

    test('T2 Saver -> Full', () {
      goActive(OperatingMode.saver);

      expect(controller.setUserMode(OperatingMode.full), isTrue);
      expect(controller.state.effective, OperatingMode.full);
      expect(controller.state.cameraAllowed, isTrue);
    });

    test('T3 Full -> Home', () {
      goActive(OperatingMode.full);

      expect(controller.setUserMode(OperatingMode.home), isTrue);
      expect(controller.state.effective, OperatingMode.home);
      expect(controller.state.cameraAllowed, isFalse);
    });

    test('aynı mod yeniden istenirse değişiklik yayınlanmaz', () async {
      goActive(OperatingMode.saver);

      final events = <ModeState>[];
      final sub = controller.changes.listen(events.add);

      expect(controller.setUserMode(OperatingMode.saver), isTrue);
      await pumpEventQueue();
      await sub.cancel();

      expect(events, isEmpty);
    });

    test('tetik düğmeden gelirse neden = button', () {
      goActive();
      controller.setUserMode(OperatingMode.saver, cause: ModeCause.button);

      expect(controller.state.cause, ModeCause.button);
    });

    test('Grace sırasında da değiştirilebilir (düğme çevrimdışıyken)', () {
      expect(controller.setUserMode(OperatingMode.saver), isTrue);
      expect(controller.state.userMode, OperatingMode.saver);
    });
  });

  group('üçlü basış döngüsü', () {
    test('Home -> Saver -> Full -> Home', () {
      goActive();

      expect(controller.cycle(), OperatingMode.saver);
      expect(controller.cycle(), OperatingMode.full);
      expect(controller.cycle(), OperatingMode.home);
      expect(controller.state.cause, ModeCause.button);
    });

    test('düşük pilde Full atlanır: Home -> Saver -> Home', () {
      goActive();
      controller.onBattery(14);

      expect(controller.cycle(), OperatingMode.saver);
      expect(controller.cycle(), OperatingMode.home);
    });

    test('düşük pilde kullanıcı modu Full ise sıradaki Home olur', () {
      goActive(OperatingMode.full);
      controller.onBattery(14);

      expect(controller.cycle(), OperatingMode.home);
    });
  });

  group('düşük pil (T4)', () {
    test('<%15: Full, Saver\'a düşürülür; kullanıcı modu korunur', () {
      goActive(OperatingMode.full);
      controller.onBattery(14);

      expect(controller.state.overrideKind, ModeOverride.lowBattery);
      expect(controller.state.userMode, OperatingMode.full);
      expect(controller.state.effective, OperatingMode.saver);
      expect(controller.state.cause, ModeCause.override);
    });

    test('Home ve Saver düşük pilden etkilenmez', () {
      goActive(OperatingMode.saver);
      controller.onBattery(10);

      expect(controller.state.effective, OperatingMode.saver);

      controller.setUserMode(OperatingMode.home);

      expect(controller.state.effective, OperatingMode.home);
    });

    test('Full düşük pilde istenemez (reddedilir)', () {
      goActive(OperatingMode.saver);
      controller.onBattery(14);

      expect(controller.setUserMode(OperatingMode.full), isFalse);
      expect(controller.state.userMode, OperatingMode.saver);
    });

    test('histerezis: %15-17 aralığında düşük kalır, >=%18\'de çıkar', () {
      goActive(OperatingMode.full);
      controller.onBattery(14);
      controller.onBattery(16);
      controller.onBattery(17);

      expect(controller.state.overrideKind, ModeOverride.lowBattery);
      expect(controller.state.effective, OperatingMode.saver);

      controller.onBattery(18);

      expect(controller.state.overrideKind, ModeOverride.none);
      expect(controller.state.effective, OperatingMode.full);
    });

    test('tam %15 düşük sayılmaz', () {
      goActive(OperatingMode.full);
      controller.onBattery(15);

      expect(controller.state.overrideKind, ModeOverride.none);
    });

    test('bilinmeyen pil (255) yok sayılır', () {
      goActive(OperatingMode.full);
      controller.onBattery(255);

      expect(controller.state.overrideKind, ModeOverride.none);
    });
  });

  group('kritik pil (T5, T9-T11)', () {
    test('T5 <%5: erişim noktası kapanır; anında CriticalStandby', () {
      goActive(OperatingMode.full);
      controller.onBattery(4);

      expect(controller.state.power, PowerState.criticalStandby);
      expect(controller.state.overrideKind, ModeOverride.critical);
      expect(controller.state.effective, OperatingMode.home);
      expect(controller.state.cameraAllowed, isFalse);
      expect(controller.state.userMode, OperatingMode.full);
    });

    test('kritik durumda mod değiştirilemez, döngü reddedilir', () {
      goActive();
      controller.onBattery(4);

      expect(controller.setUserMode(OperatingMode.saver), isFalse);
      expect(controller.cycle(), isNull);
    });

    test('kritik durumda istemci bağlantısı yok sayılır', () {
      controller.onBattery(4);
      controller.onClientConnected();

      expect(controller.state.power, PowerState.criticalStandby);
    });

    test('Grace ve OfflineReflex\'ten de CriticalStandby\'a geçilir', () {
      controller.onBattery(3);
      expect(controller.state.power, PowerState.criticalStandby);

      final other = ModeController(clock: () => now);
      addTearDown(other.dispose);
      now = now.add(const Duration(minutes: 3));
      other.tick();
      expect(other.state.power, PowerState.offlineReflex);

      other.onBattery(2);
      expect(other.state.power, PowerState.criticalStandby);
    });

    test('T9 düğme: CriticalStandby -> SosWindow', () {
      controller.onBattery(4);

      expect(controller.onButtonPress(), isTrue);
      expect(controller.state.power, PowerState.sosWindow);
      expect(controller.state.overrideKind, ModeOverride.critical);
      expect(controller.state.effective, OperatingMode.home);
    });

    test('SosWindow: istemci bağlanabilir ama kamera/mod yine kapalı', () {
      controller.onBattery(4);
      controller.onButtonPress();
      controller.onClientConnected();

      expect(controller.state.power, PowerState.sosWindow);
      expect(controller.setUserMode(OperatingMode.full), isFalse);
      expect(controller.state.cameraAllowed, isFalse);
    });

    test('T10 SOS onayından 30 sn sonra CriticalStandby\'a döner', () {
      controller.onBattery(4);
      controller.onButtonPress();
      controller.onClientConnected();
      controller.onSosAcked();

      advance(const Duration(seconds: 29));
      expect(controller.state.power, PowerState.sosWindow);

      advance(const Duration(seconds: 1));
      expect(controller.state.power, PowerState.criticalStandby);
    });

    test('T10 istemci yoksa 2 dk sonra CriticalStandby\'a döner', () {
      controller.onBattery(4);
      controller.onButtonPress();

      advance(const Duration(minutes: 1, seconds: 59));
      expect(controller.state.power, PowerState.sosWindow);

      advance(const Duration(seconds: 1));
      expect(controller.state.power, PowerState.criticalStandby);
    });

    test('SosWindow: istemci bağlı ve onay yoksa pencere açık kalır', () {
      controller.onBattery(4);
      controller.onButtonPress();
      controller.onClientConnected();

      advance(const Duration(minutes: 10));

      expect(controller.state.power, PowerState.sosWindow);
    });

    test(
      'T11 pil >=%8: CriticalStandby -> Grace; kullanıcı modu geri gelir',
      () {
        goActive(OperatingMode.saver);
        controller.onBattery(4);
        controller.onBattery(7);

        expect(controller.state.power, PowerState.criticalStandby);

        controller.onBattery(8);

        expect(controller.state.power, PowerState.grace);
        expect(controller.state.userMode, OperatingMode.saver);
        expect(controller.state.overrideKind, ModeOverride.lowBattery);

        controller.onClientConnected();

        expect(controller.state.effective, OperatingMode.saver);
      },
    );

    test('SosWindow\'dan da pil yükselince Grace\'e geçilir', () {
      controller.onBattery(4);
      controller.onButtonPress();
      controller.onBattery(20);

      expect(controller.state.power, PowerState.grace);
      expect(controller.state.overrideKind, ModeOverride.none);
    });
  });

  group('Offline-Reflex (T7, T8)', () {
    test('T7 istemcisiz 2 dk sonra OfflineReflex', () {
      advance(const Duration(minutes: 1, seconds: 59));
      expect(controller.state.power, PowerState.grace);

      advance(const Duration(seconds: 1));

      expect(controller.state.power, PowerState.offlineReflex);
      expect(controller.state.overrideKind, ModeOverride.offlineReflex);
      expect(controller.state.effective, OperatingMode.home);
    });

    test('istemci kopunca sayaç kopma anından başlar', () {
      goActive(OperatingMode.saver);
      advance(const Duration(minutes: 5));
      controller.onClientLost();

      advance(const Duration(minutes: 1, seconds: 59));
      expect(controller.state.power, PowerState.grace);

      advance(const Duration(seconds: 1));
      expect(controller.state.power, PowerState.offlineReflex);
    });

    test('istemci 2 dk dolmadan dönerse OfflineReflex\'e girilmez', () {
      advance(const Duration(minutes: 1));
      controller.onClientConnected();
      advance(const Duration(minutes: 5));

      expect(controller.state.power, PowerState.active);
    });

    test('OfflineReflex\'te mod değiştirilemez', () {
      advance(const Duration(minutes: 2));

      expect(controller.setUserMode(OperatingMode.saver), isFalse);
      expect(controller.cycle(), isNull);
    });

    test(
      'OfflineReflex\'te istemci olayı yok sayılır (erişim noktası kapalı)',
      () {
        advance(const Duration(minutes: 2));
        controller.onClientConnected();

        expect(controller.state.power, PowerState.offlineReflex);
      },
    );

    test('T8 düğme: Grace\'e döner, önceki kullanıcı modu geri gelir', () {
      goActive(OperatingMode.full);
      controller.onClientLost();
      advance(const Duration(minutes: 2));

      expect(controller.state.power, PowerState.offlineReflex);
      expect(controller.onButtonPress(), isTrue);
      expect(controller.state.power, PowerState.grace);
      expect(controller.state.userMode, OperatingMode.full);

      controller.onClientConnected();

      expect(controller.state.effective, OperatingMode.full);
    });

    test('T8 sonrası sayaç yeniden başlar', () {
      advance(const Duration(minutes: 2));
      controller.onButtonPress();

      advance(const Duration(minutes: 1, seconds: 59));
      expect(controller.state.power, PowerState.grace);

      advance(const Duration(seconds: 1));
      expect(controller.state.power, PowerState.offlineReflex);
    });

    test('Active\'te düğme uyandırma sayılmaz', () {
      goActive();

      expect(controller.onButtonPress(), isFalse);
      expect(controller.state.power, PowerState.active);
    });

    test('SosWindow ikinci basış uyandırma sayılmaz, pencere değişmez', () {
      controller.onBattery(4);
      expect(controller.onButtonPress(), isTrue);

      final before = controller.state;

      expect(controller.onButtonPress(), isFalse);
      expect(controller.state.power, PowerState.sosWindow);
      expect(controller.state.overrideKind, ModeOverride.critical);
      expect(controller.state.effective, before.effective);
    });

    test('Grace durumunda düğme uyandırma sayılmaz', () {
      expect(controller.state.power, PowerState.grace);
      expect(controller.onButtonPress(), isFalse);
      expect(controller.state.power, PowerState.grace);
    });
  });
}
