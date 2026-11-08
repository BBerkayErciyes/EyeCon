import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/data/device/ws_device_ports.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:mobile_app/domain/services/battery_warning_policy.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

class _Statuses implements DeviceStatusPort {
  final StreamController<DeviceStatus> controller =
      StreamController<DeviceStatus>.broadcast();

  @override
  Stream<DeviceStatus> get statuses => controller.stream;
}

class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

/// Decision D9 (2026-11-08): in device mode the battery warnings follow the glasses' flags
/// (STATUS lowBattery / critical, MODE_STATE override). The app's own 15 % / 5 % thresholds
/// are only a fallback when no flags are available.
void main() {
  group('BatteryFlagWarningPolicy', () {
    late BatteryFlagWarningPolicy policy;

    setUp(() => policy = BatteryFlagWarningPolicy());

    test('speaks only when the level gets worse', () {
      expect(policy.update(BatteryFlag.normal), BatteryWarning.none);
      expect(policy.update(BatteryFlag.low), BatteryWarning.low);
      expect(
        policy.update(BatteryFlag.low),
        BatteryWarning.none,
        reason: 'once',
      );
      expect(policy.update(BatteryFlag.critical), BatteryWarning.critical);
      expect(policy.update(BatteryFlag.critical), BatteryWarning.none);
    });

    test('normal -> critical speaks only critical', () {
      expect(policy.update(BatteryFlag.critical), BatteryWarning.critical);
    });

    test(
      'getting better is silent and re-arms: critical -> low -> normal -> low speaks again',
      () {
        policy.update(BatteryFlag.critical);

        expect(
          policy.update(BatteryFlag.low),
          BatteryWarning.none,
          reason: 'recovery, not a new warning',
        );
        expect(policy.update(BatteryFlag.normal), BatteryWarning.none);
        expect(policy.update(BatteryFlag.low), BatteryWarning.low);
      },
    );

    test(
      'critical -> low -> critical speaks critical again (the glasses re-entered Critical)',
      () {
        policy.update(BatteryFlag.critical);
        policy.update(BatteryFlag.low);

        expect(policy.update(BatteryFlag.critical), BatteryWarning.critical);
      },
    );

    test('charging re-arms and stays silent', () {
      expect(policy.update(BatteryFlag.critical), BatteryWarning.critical);
      expect(
        policy.update(BatteryFlag.critical, charging: true),
        BatteryWarning.none,
      );
      expect(policy.update(BatteryFlag.critical), BatteryWarning.critical);
    });
  });

  group('DeviceStatusController follows the glasses\' flags (device mode)', () {
    late _Statuses statuses;
    late FakeConnection connection;
    late FakeModePort mode;
    late _InstantTts tts;
    late ProviderContainer container;

    DeviceStatusController controller() =>
        container.read(deviceStatusControllerProvider.notifier);

    Future<void> push(
      int? percent,
      BatteryFlag? flag, {
      bool charging = false,
    }) async {
      statuses.controller.add(
        DeviceStatus(
          batteryPercent: percent,
          charging: charging,
          batteryFlag: flag,
        ),
      );
      await pumpEventQueue();
    }

    Future<void> override(ModeOverride kind) async {
      mode.emit(ModeState(overrideKind: kind, power: PowerState.active));
      await pumpEventQueue();
    }

    void build({AppEnvironment env = AppEnvironment.device}) {
      statuses = _Statuses();
      connection = FakeConnection();
      mode = FakeModePort();
      tts = _InstantTts();
      container = ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          deviceStatusPortProvider.overrideWithValue(statuses),
          deviceConnectionProvider.overrideWithValue(connection),
          modePortProvider.overrideWithValue(mode),
          ttsProvider.overrideWithValue(tts),
          eventLogRepositoryProvider.overrideWithValue(
            InMemoryEventLogRepository(),
          ),
        ],
      );
      controller().start();
    }

    tearDown(() async {
      await controller().stop();
      container.dispose();
    });

    test(
      'the STATUS lowBattery flag speaks, whatever the percent says',
      () async {
        build();

        await push(50, BatteryFlag.normal);
        expect(tts.spoken, isEmpty);

        await push(50, BatteryFlag.low); // percent far above the app's own 15 %
        expect(tts.spoken, ['Gözlük pili yüzde 50, düşük.']);
      },
    );

    test(
      'a low PERCENT without the flag does not speak (the glasses decide)',
      () async {
        build();

        await push(14, BatteryFlag.normal);
        await push(4, BatteryFlag.normal);

        expect(tts.spoken, isEmpty);
      },
    );

    test(
      'critical flag speaks critical; recovery to low and normal is silent',
      () async {
        build();

        await push(4, BatteryFlag.critical);
        await push(10, BatteryFlag.low);
        await push(30, BatteryFlag.normal);

        expect(tts.spoken, ['Gözlük pili yüzde 4, kritik. Hemen şarj edin.']);
      },
    );

    test(
      'Low in Home/Saver (override=0) still speaks: the flag follows the battery, not the mode',
      () async {
        build();

        await override(ModeOverride.none);
        await push(14, BatteryFlag.low);

        expect(tts.spoken, ['Gözlük pili yüzde 14, düşük.']);
      },
    );

    test(
      'MODE_STATE override=2 speaks critical even before a STATUS flag arrives; the STATUS then adds nothing',
      () async {
        build();

        await push(null, null); // no percent, no flags yet
        await override(ModeOverride.critical);
        await push(4, BatteryFlag.critical);

        expect(tts.spoken, ['Gözlük pili kritik. Hemen şarj edin.']);
      },
    );

    test('MODE_STATE override=1 speaks low', () async {
      build();

      await push(14, BatteryFlag.normal);
      await override(ModeOverride.lowBattery);

      expect(tts.spoken, ['Gözlük pili yüzde 14, düşük.']);
    });

    test(
      'flags win over the percent fallback once the glasses sent any',
      () async {
        build();

        await push(50, BatteryFlag.normal);
        await push(
          3,
          null,
        ); // a status without flags must not wake the percent policy

        expect(tts.spoken, isEmpty);
      },
    );

    test(
      'fallback: a source without flags uses the app\'s own 15 % / 5 % thresholds',
      () async {
        build(env: AppEnvironment.mock);

        await push(14, null);
        await push(4, null);

        expect(tts.spoken, [
          'Gözlük pili yüzde 14, düşük.',
          'Gözlük pili yüzde 4, kritik. Hemen şarj edin.',
        ]);
      },
    );

    test(
      'charging re-arms: a flag that stays critical speaks again after charging',
      () async {
        build();

        await push(4, BatteryFlag.critical);
        await push(5, BatteryFlag.critical, charging: true);
        await push(4, BatteryFlag.critical);

        expect(tts.spoken.where((t) => t.contains('kritik')), hasLength(2));
      },
    );
  });

  group('the link decodes the STATUS flags', () {
    DeviceStatus? statusFor(int flags) {
      DeviceStatus? seen;

      fakeAsync((async) {
        final connector = FakeWsConnector();
        final link = WebSocketClientLink(connector: connector.call);
        final status = WsDeviceStatus(link);

        status.statuses.listen((s) => seen = s);
        link.start();
        async.flushMicrotasks();
        connector.last.receive(helloBytes());
        async.flushMicrotasks();
        connector.last.receive(statusBytes(battery: 14, flags: flags));
        async.flushMicrotasks();
        unawaited(link.dispose());
        async.flushMicrotasks();
      });

      return seen;
    }

    test('bit1 low, bit2 critical, neither normal; critical wins', () {
      expect(statusFor(0x30)!.batteryFlag, BatteryFlag.normal);
      expect(statusFor(0x32)!.batteryFlag, BatteryFlag.low);
      expect(statusFor(0x34)!.batteryFlag, BatteryFlag.critical);
      expect(statusFor(0x36)!.batteryFlag, BatteryFlag.critical);
      expect(statusFor(0x32)!.batteryPercent, 14);
    });
  });
}
