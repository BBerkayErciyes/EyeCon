import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/data/device/device_protocol_v2.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/thermal_level.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:mobile_app/domain/services/thermal_announcement_policy.dart';
import 'package:mobile_app/presentation/widgets/device_status_card.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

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

/// STATUS body: type + the 8-byte v2 layout (battery 80 %, flags 0x08, rssi -50,
/// 3900 mV, 7 frames dropped) plus [extra] bytes.
Uint8List _status([List<int> extra = const []]) => Uint8List.fromList([
  0x04, 80, 0x08, 0xCE, 0x3C, 0x0F, 0x07, 0x00, //
  ...extra,
]);

void main() {
  group('STATUS decoding', () {
    test('plain 8-byte STATUS: old fields, no temperature', () {
      final m = DeviceProtocolV2.decode(_status()) as V2Status;

      expect(m.batteryPercent, 80);
      expect(m.cameraReady, isTrue);
      expect(m.rssi, -50);
      expect(m.batteryMv, 3900);
      expect(m.framesDropped, 7);
      expect(m.chipTempC, isNull);
      expect(m.thermalLevel, isNull);
    });

    test('extended STATUS: temperature and level', () {
      final m = DeviceProtocolV2.decode(_status([64, 1])) as V2Status;

      expect(m.chipTempC, 64);
      expect(m.thermalLevel, ThermalLevel.warming);
      expect(m.framesDropped, 7, reason: 'old fields unchanged');
    });

    test('negative temperature is signed', () {
      final m = DeviceProtocolV2.decode(_status([0xF6, 0])) as V2Status;

      expect(m.chipTempC, -10);
      expect(m.thermalLevel, ThermalLevel.normal);
    });

    test('0x80 means unknown temperature', () {
      final m = DeviceProtocolV2.decode(_status([0x80, 3])) as V2Status;

      expect(m.chipTempC, isNull);
      expect(m.thermalLevel, ThermalLevel.critical);
    });

    test('9-byte STATUS carries the temperature only', () {
      final m = DeviceProtocolV2.decode(_status([70])) as V2Status;

      expect(m.chipTempC, 70);
      expect(m.thermalLevel, isNull);
    });

    test('unknown level value and extra trailing bytes do not throw', () {
      final m = DeviceProtocolV2.decode(_status([66, 9, 1, 2, 3])) as V2Status;

      expect(m.chipTempC, 66);
      expect(m.thermalLevel, isNull);
    });
  });

  group('ThermalAnnouncementPolicy', () {
    late ThermalAnnouncementPolicy policy;

    setUp(() => policy = ThermalAnnouncementPolicy());

    test(
      'speaks once on each rise to hot/critical and never repeats a level',
      () {
        expect(policy.update(ThermalLevel.normal), isNull);
        expect(policy.update(ThermalLevel.warming), isNull);
        expect(policy.update(ThermalLevel.warming), isNull);
        expect(
          policy.update(ThermalLevel.hot),
          'Gözlük çok ısındı, sürekli görüntü akışı durduruldu.',
        );
        expect(policy.update(ThermalLevel.hot), isNull);
        expect(
          policy.update(ThermalLevel.critical),
          'Gözlük çok ısındı, kamera kapatıldı.',
        );
        expect(policy.update(ThermalLevel.critical), isNull);
      },
    );

    test('falling levels are silent; a new rise speaks again', () {
      policy
        ..update(ThermalLevel.critical)
        ..update(ThermalLevel.hot);

      expect(policy.update(ThermalLevel.hot), isNull);
      expect(policy.update(ThermalLevel.warming), isNull);
      expect(policy.update(ThermalLevel.normal), isNull);
      expect(policy.update(ThermalLevel.hot), isNotNull);
    });

    // Decision 2026-12-08: the firmware keeps fps and quality at warming
    // (kWarmingThrottles = false), so "akış yavaşlatıldı" would be false.
    test('warming is silent on every path, even as the first STATUS', () {
      expect(policy.update(ThermalLevel.warming), isNull);
      expect(policy.update(ThermalLevel.normal), isNull);
      expect(policy.update(ThermalLevel.warming), isNull);
      expect(ThermalAnnouncementPolicy().update(ThermalLevel.warming), isNull);
    });

    test('a rise from warming to hot is still spoken', () {
      policy.update(ThermalLevel.warming);

      expect(policy.update(ThermalLevel.hot), isNotNull);
    });

    test('a first STATUS that is already hot is spoken', () {
      expect(policy.update(ThermalLevel.hot), isNotNull);
    });

    test('no extension (null level) changes nothing', () {
      policy.update(ThermalLevel.warming);

      expect(policy.update(null), isNull);
      expect(policy.update(ThermalLevel.warming), isNull);
    });

    test('no wording promises safety', () {
      final words = [
        for (final level in ThermalLevel.values)
          ThermalAnnouncementPolicy().update(level) ?? '',
      ].join(' ').toLowerCase();

      expect(words, isNot(contains('güvenli')));
      expect(words, isNot(contains('yavaşlatıldı')));
    });
  });

  group('describeGlassesThermal', () {
    const warm = DeviceStatusState(
      chipTempC: 64,
      thermalLevel: ThermalLevel.warming,
    );

    test('profile/debug shows the number and the level', () {
      expect(
        describeGlassesThermal(warm, showValue: true).text,
        'Gözlük sıcaklığı: 64 °C, Isınıyor',
      );
    });

    test('release shows the level only', () {
      final text = describeGlassesThermal(warm, showValue: false).text;

      expect(text, 'Gözlük sıcaklığı: Isınıyor');
      expect(text, isNot(contains('64')));
    });

    test('all four level words', () {
      String word(ThermalLevel l) => describeGlassesThermal(
        DeviceStatusState(chipTempC: 50, thermalLevel: l),
        showValue: false,
      ).text;

      expect(word(ThermalLevel.normal), endsWith('Normal'));
      expect(word(ThermalLevel.warming), endsWith('Isınıyor'));
      expect(word(ThermalLevel.hot), endsWith('Sıcak'));
      expect(word(ThermalLevel.critical), endsWith('Kritik'));
    });

    test('old STATUS without the extension reads "bilinmiyor"', () {
      for (final showValue in [true, false]) {
        expect(
          describeGlassesThermal(
            const DeviceStatusState(),
            showValue: showValue,
          ).text,
          'Gözlük sıcaklığı: bilinmiyor',
        );
      }
    });

    test('spoken label has no degree sign', () {
      expect(
        describeGlassesThermal(warm, showValue: true).spoken,
        'Gözlük sıcaklığı: 64 derece, Isınıyor',
      );
    });
  });

  group('DeviceStatusController thermal', () {
    late _Statuses statuses;
    late _InstantTts tts;
    late ProviderContainer container;

    DeviceStatusState state() => container.read(deviceStatusControllerProvider);

    Future<void> push({int? temp, ThermalLevel? level}) async {
      statuses.controller.add(
        DeviceStatus(batteryPercent: 80, chipTempC: temp, thermalLevel: level),
      );
      await pumpEventQueue();
    }

    setUp(() {
      statuses = _Statuses();
      tts = _InstantTts();
      container = makeContainer(
        overrides: [
          deviceStatusPortProvider.overrideWithValue(statuses),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          ttsProvider.overrideWithValue(tts),
        ],
      );
      container.read(deviceStatusControllerProvider.notifier).start();
    });

    test('state follows STATUS and falls back to unknown without it', () async {
      expect(state().thermalLevel, isNull);

      await push(temp: 64, level: ThermalLevel.warming);

      expect(state().chipTempC, 64);
      expect(state().thermalLevel, ThermalLevel.warming);

      await push();

      expect(
        state().chipTempC,
        isNull,
        reason: 'old STATUS: unknown, not stale',
      );
      expect(state().thermalLevel, isNull);
    });

    test('each rise is spoken once; repeats and falls are silent', () async {
      bool thermalSpoken(String s) =>
          s.contains('Gözlük') && s.contains('ısın');
      int count() => tts.spoken.where(thermalSpoken).length;

      await push(temp: 55, level: ThermalLevel.normal);
      expect(count(), 0);

      await push(temp: 62, level: ThermalLevel.warming);
      await push(temp: 63, level: ThermalLevel.warming);
      expect(count(), 0, reason: 'warming is silent (stream not slowed)');

      await push(temp: 67, level: ThermalLevel.hot);
      await push(temp: 68, level: ThermalLevel.hot);
      expect(count(), 1);

      await push(temp: 72, level: ThermalLevel.critical);
      await push(temp: 73, level: ThermalLevel.critical);
      expect(count(), 2);

      await push(temp: 60, level: ThermalLevel.hot);
      expect(count(), 2, reason: 'falling is silent');
    });
  });
}
