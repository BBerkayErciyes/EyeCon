import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/data/mocks/frame_image_source.dart';
import 'package:mobile_app/data/mocks/mock_device_ports.dart';
import 'package:mobile_app/data/mocks/scenario.dart';
import 'package:mobile_app/data/mocks/scenario_engine.dart';
import 'package:mobile_app/data/mocks/scenarios.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:mobile_app/domain/services/battery_warning_policy.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';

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

void main() {
  group('BatteryWarningPolicy', () {
    late BatteryWarningPolicy policy;

    setUp(() => policy = BatteryWarningPolicy());

    test('%15 ve üstü uyarı yok; %14 düşük (bir kez)', () {
      expect(policy.update(40), BatteryWarning.none);
      expect(policy.update(15), BatteryWarning.none);
      expect(policy.update(14), BatteryWarning.low);
      expect(policy.update(13), BatteryWarning.none, reason: 'tekrar yok');
      expect(policy.update(12), BatteryWarning.none);
    });

    test('%5 altı kritik; doğrudan düşüşte yalnızca kritik', () {
      expect(policy.update(30), BatteryWarning.none);
      expect(policy.update(4), BatteryWarning.critical);
      expect(policy.update(3), BatteryWarning.none);
    });

    test('önce düşük, sonra kritik; ikisi de birer kez', () {
      expect(policy.update(14), BatteryWarning.low);
      expect(policy.update(5), BatteryWarning.none, reason: '%5 kritik değil');
      expect(policy.update(4), BatteryWarning.critical);
    });

    test('histerezis: %17\'ye çıkmak yeniden kurmaz, %18 kurar', () {
      expect(policy.update(14), BatteryWarning.low);
      expect(policy.update(17), BatteryWarning.none);
      expect(
        policy.update(14),
        BatteryWarning.none,
        reason: '%17 yeniden kurmadı',
      );
      expect(policy.update(18), BatteryWarning.none);
      expect(policy.update(14), BatteryWarning.low);
    });

    test('kritik histerezisi: %7 kurmaz, %8 kurar', () {
      expect(policy.update(4), BatteryWarning.critical);
      expect(policy.update(7), BatteryWarning.none);
      expect(policy.update(4), BatteryWarning.none);
      expect(policy.update(8), BatteryWarning.none);
      expect(policy.update(4), BatteryWarning.critical);
    });

    test('şarj olurken uyarı yok ve yeniden kurulur', () {
      expect(policy.update(3, charging: true), BatteryWarning.none);
      expect(policy.update(3), BatteryWarning.critical);
      expect(policy.update(3, charging: true), BatteryWarning.none);
      expect(policy.update(12), BatteryWarning.low);
    });

    test('signalQualityOf', () {
      expect(signalQualityOf(null), SignalQuality.unknown);
      expect(signalQualityOf(0), SignalQuality.unknown);
      expect(signalQualityOf(-50), SignalQuality.good);
      expect(signalQualityOf(-60), SignalQuality.good);
      expect(signalQualityOf(-70), SignalQuality.fair);
      expect(signalQualityOf(-75), SignalQuality.fair);
      expect(signalQualityOf(-80), SignalQuality.weak);
    });
  });

  group('DeviceStatusController', () {
    late _Statuses statuses;
    late FakeConnection connection;
    late _InstantTts tts;
    late InMemoryEventLogRepository log;
    late ProviderContainer container;

    DeviceStatusController controller() =>
        container.read(deviceStatusControllerProvider.notifier);

    DeviceStatusState state() => container.read(deviceStatusControllerProvider);

    Future<void> push(int percent, {bool charging = false, int? rssi}) async {
      statuses.controller.add(
        DeviceStatus(
          batteryPercent: percent,
          charging: charging,
          rssiDbm: rssi,
        ),
      );
      await pumpEventQueue();
    }

    setUp(() {
      statuses = _Statuses();
      connection = FakeConnection();
      tts = _InstantTts();
      log = InMemoryEventLogRepository();
      container = ProviderContainer(
        overrides: [
          deviceStatusPortProvider.overrideWithValue(statuses),
          deviceConnectionProvider.overrideWithValue(connection),
          ttsProvider.overrideWithValue(tts),
          eventLogRepositoryProvider.overrideWithValue(log),
        ],
      );
      controller().start();
    });

    tearDown(() => container.dispose());

    test('pil, şarj, RSSI ve bağlantı durumu güncellenir', () async {
      expect(state().link, DeviceConnectionState.connected);

      await push(72, charging: true, rssi: -55);

      expect(state().batteryPercent, 72);
      expect(state().charging, isTrue);
      expect(state().rssiDbm, -55);
      expect(state().signal, SignalQuality.good);

      connection.emit(DeviceConnectionState.listening);
      await pumpEventQueue();

      expect(state().link, DeviceConnectionState.listening);
    });

    test('düşük pil yüzdeyle bir kez söylenir ve günlüğe yazılır', () async {
      await push(40);
      await push(14);
      await push(13);

      expect(tts.spoken, ['Gözlük pili yüzde 14, düşük.']);

      final entry = log.entries.single;

      expect(entry.type, EventType.battery);
      expect(entry.severity, EventSeverity.warning);
      expect(entry.payload, {'percent': 14, 'level': 'low'});
    });

    test(
      'kritik pil kritik önceliktedir ve kritik olay günlüğe yazılır',
      () async {
        await push(4);

        expect(tts.spoken.single, contains('yüzde 4, kritik'));
        expect(log.entries.single.severity, EventSeverity.critical);
      },
    );

    test('şarj olurken uyarı verilmez', () async {
      await push(3, charging: true);

      expect(tts.spoken, isEmpty);
      expect(log.entries, isEmpty);
    });

    test('bilinmeyen pil (null) uyarı üretmez ve eski değeri korur', () async {
      await push(50);
      statuses.controller.add(const DeviceStatus());
      await pumpEventQueue();

      expect(tts.spoken, isEmpty);
      expect(state().batteryPercent, 50);
    });

    test('stop sonrası durum güncellenmez', () async {
      await controller().stop();
      await push(2);

      expect(tts.spoken, isEmpty);
    });
  });

  group('mock senaryo "Pil azalıyor"', () {
    test(
      'düşük (%14) ve kritik (%4) birer kez söylenir; %17/%18/%9 sessiz',
      () async {
        var now = DateTime(2026, 1, 1, 12);
        final engine = ScenarioEngine(
          images: MemoryFrameImageSource({
            ScenarioImage.scene: Uint8List.fromList([1]),
            ScenarioImage.blank: Uint8List.fromList([2]),
          }),
          clock: () => now,
        );
        final tts = _InstantTts();
        final container = ProviderContainer(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
            deviceStatusPortProvider.overrideWithValue(
              MockDeviceStatus(engine),
            ),
            deviceConnectionProvider.overrideWithValue(FakeConnection()),
            ttsProvider.overrideWithValue(tts),
            eventLogRepositoryProvider.overrideWithValue(
              InMemoryEventLogRepository(),
            ),
          ],
        );
        addTearDown(() async {
          await engine.dispose();
          container.dispose();
        });

        container.read(deviceStatusControllerProvider.notifier).start();
        await engine.play(Scenarios.lowBattery, autoTick: false);

        final readings = <int?>[];

        container.listen(deviceStatusControllerProvider, (_, next) {
          readings.add(next.batteryPercent);
        });

        for (var i = 0; i < 11 * 20; i++) {
          engine.tick();
          now = now.add(engine.tickInterval);
          await pumpEventQueue();
        }

        expect(readings, containsAllInOrder([40, 14, 17, 18, 4, 9]));
        expect(tts.spoken, [
          'Gözlük pili yüzde 14, düşük.',
          'Gözlük pili yüzde 4, kritik. Hemen şarj edin.',
        ]);
        expect(container.read(deviceStatusControllerProvider).rssiDbm, -78);
      },
    );
  });

  group('describeDeviceStatus ve kart', () {
    test('bağlı, şarj oluyor, sinyal iyi', () {
      final summary = describeDeviceStatus(
        const DeviceStatusState(
          batteryPercent: 72,
          charging: true,
          rssiDbm: -50,
          link: DeviceConnectionState.connected,
        ),
      );

      expect(summary.text, 'Bağlı · Pil %72 (şarj oluyor) · Sinyal iyi');
      expect(summary.spoken, 'Bağlı. Pil yüzde 72 (şarj oluyor). Sinyal iyi');
    });

    test('bağlantı yok ve değerler bilinmiyor', () {
      expect(
        describeDeviceStatus(const DeviceStatusState()).text,
        'Bağlı değil · Pil bilinmiyor · Sinyal bilinmiyor',
      );
    });

    testWidgets(
      'kart gözlük/mock ortamında görünür, telefon modunda gizlidir',
      (tester) async {
        Future<void> pump(AppEnvironment environment) {
          return tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                appEnvironmentProvider.overrideWithValue(environment),
                deviceConnectionProvider.overrideWithValue(FakeConnection()),
              ],
              child: const MaterialApp(
                home: Scaffold(body: DeviceStatusCard()),
              ),
            ),
          );
        }

        await pump(AppEnvironment.phone);
        expect(find.textContaining('Pil'), findsNothing);

        await pump(AppEnvironment.device);
        expect(find.textContaining('Pil bilinmiyor'), findsOneWidget);
      },
    );
  });
}
