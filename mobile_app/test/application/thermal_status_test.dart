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
import 'package:mobile_app/domain/localization/app_language.dart';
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
    var now = DateTime(2026, 12, 11, 12);

    setUp(() {
      policy = ThermalAnnouncementPolicy();
      now = DateTime(2026, 12, 11, 12);
    });

    ThermalNotice? at(ThermalLevel? level, {int afterSeconds = 0}) {
      now = now.add(Duration(seconds: afterSeconds));

      return policy.noticeFor(level, now: now);
    }

    test(
      'one notice per entry: warming, then protection, nothing repeated',
      () {
        expect(at(ThermalLevel.normal), isNull);
        expect(
          at(ThermalLevel.warming, afterSeconds: 5),
          ThermalNotice.warming,
        );
        expect(at(ThermalLevel.warming, afterSeconds: 5), isNull);
        expect(at(ThermalLevel.hot, afterSeconds: 5), ThermalNotice.protection);
        expect(at(ThermalLevel.hot, afterSeconds: 5), isNull);
        expect(
          at(ThermalLevel.critical, afterSeconds: 5),
          isNull,
          reason: 'hot and critical are both protection mode',
        );
        expect(at(ThermalLevel.critical, afterSeconds: 5), isNull);
        expect(at(ThermalLevel.hot, afterSeconds: 40), isNull);
      },
    );

    test('leaving protection says the camera is back; then cooled', () {
      at(ThermalLevel.critical);

      expect(at(ThermalLevel.hot, afterSeconds: 31), isNull);
      expect(
        at(ThermalLevel.warming, afterSeconds: 31),
        ThermalNotice.cameraBack,
      );
      expect(at(ThermalLevel.normal, afterSeconds: 31), ThermalNotice.cooled);
    });

    test('a first STATUS already in protection is spoken; normal is not', () {
      expect(at(ThermalLevel.hot), ThermalNotice.protection);
      expect(
        ThermalAnnouncementPolicy().noticeFor(ThermalLevel.normal, now: now),
        isNull,
      );
    });

    test('cooldown: a flickering warming level is spoken once per 60 s', () {
      expect(at(ThermalLevel.warming), ThermalNotice.warming);
      expect(at(ThermalLevel.normal, afterSeconds: 31), ThermalNotice.cooled);
      expect(at(ThermalLevel.warming, afterSeconds: 10), isNull);
      expect(at(ThermalLevel.normal, afterSeconds: 31), isNull);
      expect(
        at(ThermalLevel.warming, afterSeconds: 31),
        ThermalNotice.warming,
        reason: 'more than 60 s after the first warming notice',
      );
    });

    test('protection mode is never held back by the cooldown', () {
      expect(at(ThermalLevel.hot), ThermalNotice.protection);
      expect(
        at(ThermalLevel.warming, afterSeconds: 31),
        ThermalNotice.cameraBack,
      );
      expect(at(ThermalLevel.hot, afterSeconds: 1), ThermalNotice.protection);
    });

    test('no extension (null level) changes nothing', () {
      at(ThermalLevel.warming);

      expect(at(null, afterSeconds: 100), isNull);
      expect(
        at(ThermalLevel.warming, afterSeconds: 100),
        isNull,
        reason: 'null did not reset the level',
      );
      expect(ThermalAnnouncementPolicy().noticeFor(null, now: now), isNull);
    });

    test('Turkish sentences, short, never promising safety', () {
      expect(
        ThermalAnnouncementPolicy.textFor(ThermalNotice.warming),
        'Gözlük ısındı, görüntü hızı düşürüldü.',
      );
      expect(
        ThermalAnnouncementPolicy.textFor(ThermalNotice.protection),
        'Gözlük aşırı ısındı. Koruma modu: kamera kapatıldı. '
        'Soğuyunca otomatik devam eder.',
      );
      expect(
        ThermalAnnouncementPolicy.textFor(ThermalNotice.cameraBack),
        'Gözlük soğudu, kamera tekrar açıldı.',
      );

      final words = [
        for (final n in ThermalNotice.values)
          ThermalAnnouncementPolicy.textFor(n),
      ].join(' ').toLowerCase();

      expect(words, isNot(contains('güvenli')));
    });

    test('English variants follow the app language', () {
      L10n.current = AppLanguage.en;
      addTearDown(() => L10n.current = AppLanguage.tr);

      expect(
        ThermalAnnouncementPolicy.textFor(ThermalNotice.protection),
        startsWith('The glasses are too hot.'),
      );
    });
  });

  group('describeThermalNotice (banner)', () {
    test('no banner while normal or unknown (old firmware)', () {
      expect(describeThermalNotice(null), isNull);
      expect(describeThermalNotice(ThermalLevel.normal), isNull);
    });

    test('warming: visible, not protection', () {
      final notice = describeThermalNotice(ThermalLevel.warming)!;

      expect(notice.protection, isFalse);
      expect(notice.text, contains('5 fps'));
    });

    test(
      'hot and critical: protection, and it says the glasses are connected',
      () {
        for (final level in [ThermalLevel.hot, ThermalLevel.critical]) {
          final notice = describeThermalNotice(level)!;

          expect(notice.protection, isTrue);
          expect(notice.text, startsWith('Koruma modu'));
          expect(notice.text, contains('Gözlük bağlı'));
          expect(notice.text.toLowerCase(), isNot(contains('koptu')));
        }
      },
    );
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

    test(
      'one sentence per entry, recovery spoken, STATUS repeats silent',
      () async {
        bool thermalSpoken(String s) =>
            s.contains('Gözlük') &&
            (s.contains('ısındı') || s.contains('soğudu'));
        List<String> spoken() => tts.spoken.where(thermalSpoken).toList();

        await push(temp: 55, level: ThermalLevel.normal);
        expect(spoken(), isEmpty);

        await push(temp: 71, level: ThermalLevel.warming);
        await push(temp: 72, level: ThermalLevel.warming);
        await push(temp: 72, level: ThermalLevel.warming);
        expect(spoken(), ['Gözlük ısındı, görüntü hızı düşürüldü.']);

        await push(temp: 76, level: ThermalLevel.hot);
        await push(temp: 81, level: ThermalLevel.critical);
        await push(temp: 81, level: ThermalLevel.critical);
        expect(spoken(), hasLength(2));
        expect(spoken().last, startsWith('Gözlük aşırı ısındı. Koruma modu'));

        await push(temp: 70, level: ThermalLevel.hot);
        await push(temp: 70, level: ThermalLevel.warming);
        expect(spoken().last, 'Gözlük soğudu, kamera tekrar açıldı.');
        expect(spoken(), hasLength(3));
      },
    );

    test('old firmware without the extension: nothing is spoken', () async {
      for (var i = 0; i < 5; i++) {
        await push();
      }

      expect(tts.spoken.where((s) => s.contains('Gözlük')), isEmpty);
      expect(state().thermalLevel, isNull);
    });
  });
}
