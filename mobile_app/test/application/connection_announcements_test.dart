import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/assistant/connection_announcer.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

/// Speaks instantly so announcements never wait for a fake utterance.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

class _Harness {
  final tts = _InstantTts();
  final connection = FakeConnection();
  final source = FakeSignalSource();
  late final ProviderContainer container;

  _Harness(
    AppEnvironment environment,
    DeviceConnectionState initial, {
    DateTime Function()? clock,
    bool manualWifiJoin = false,
    ModePort? modes,
  }) {
    connection.state = initial;
    container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(environment),
        manualGlassesWifiJoinProvider.overrideWithValue(manualWifiJoin),
        ttsProvider.overrideWithValue(tts),
        objectDetectorProvider.overrideWithValue(FakeDetector()),
        deviceConnectionProvider.overrideWithValue(connection),
        signalSourceProvider.overrideWithValue(source),
        metricsLogProvider.overrideWithValue((_) {}),
        if (modes != null) modePortProvider.overrideWithValue(modes),
        if (clock != null) ...[
          diagnosticsClockProvider.overrideWithValue(clock),
          // The queue's 4 s per-key cooldown must follow the fake time too.
          announcementQueueProvider.overrideWithValue(
            AnnouncementQueue(tts: tts, clock: clock, log: (_) {}),
          ),
        ],
      ],
    );
  }

  AssistantController get assistant =>
      container.read(assistantControllerProvider.notifier);

  AssistantState get state => container.read(assistantControllerProvider);

  int count(String text) => tts.spoken.where((t) => t == text).length;
}

void main() {
  group('A) gözlüğe hiç bağlanılamıyor', () {
    void run(
      AppEnvironment environment,
      DeviceConnectionState initial,
      void Function(_Harness h, FakeAsync async) body,
    ) {
      fakeAsync((async) {
        final h = _Harness(environment, initial);

        unawaited(h.assistant.start());
        async.flushMicrotasks();

        body(h, async);
      });
    }

    test('20 sn içinde bağlanmazsa TEK SEFER söylenir ve durumda görünür', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        async.elapse(kGlassesConnectGiveUpAfter - const Duration(seconds: 1));

        expect(h.count(kGlassesUnreachableText), 0);
        expect(h.state.glassesUnreachable, isFalse);

        async.elapse(const Duration(seconds: 1));

        expect(h.count(kGlassesUnreachableText), 1);
        expect(h.state.glassesUnreachable, isTrue);

        // Same attempt: never repeated.
        async.elapse(const Duration(minutes: 5));

        expect(h.count(kGlassesUnreachableText), 1);
      });
    });

    for (final (language, expected) in [
      (
        AppLanguage.tr,
        'Gözlüğe bağlanılamadı. Gözlükte bir düğmeye basın, sonra Ayarlar, '
            'Wi-Fi bölümünden gözlük ağına bağlanın. Bağlıysanız EyeCon için '
            'Yerel Ağ iznini kontrol edin.',
      ),
      (
        AppLanguage.en,
        'Could not connect to the glasses. Press a button on the glasses, '
            'then join the glasses network in Settings, under Wi-Fi. If you are '
            'already joined, check the Local Network permission for EyeCon.',
      ),
    ]) {
      test('elle katılım (iOS): yönlendirme tek sefer, ${language.name}', () {
        L10n.current = language;
        addTearDown(() => L10n.current = AppLanguage.tr);

        fakeAsync((async) {
          final h = _Harness(
            AppEnvironment.device,
            DeviceConnectionState.listening,
            manualWifiJoin: true,
          );

          unawaited(h.assistant.start());
          async.flushMicrotasks();
          // The stored settings (Turkish) must not undo the language under test.
          L10n.current = language;
          async.elapse(const Duration(minutes: 2));

          expect(h.count(expected), 1);
          expect(h.count(kGlassesUnreachableText), 0);
        });
      });
    }

    test('manualGlassesWifiJoinProvider: yalnız iOS + gözlük ortamı', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      bool read(TargetPlatform platform, AppEnvironment environment) {
        debugDefaultTargetPlatformOverride = platform;

        return makeContainer(
          overrides: [appEnvironmentProvider.overrideWithValue(environment)],
        ).read(manualGlassesWifiJoinProvider);
      }

      expect(read(TargetPlatform.iOS, AppEnvironment.device), isTrue);
      expect(read(TargetPlatform.android, AppEnvironment.device), isFalse);
      expect(read(TargetPlatform.iOS, AppEnvironment.phone), isFalse);
      expect(read(TargetPlatform.iOS, AppEnvironment.mock), isFalse);
    });

    test('bağlanınca durum sıfırlanır; sonraki kopma eski mantıkla', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        async.elapse(kGlassesConnectGiveUpAfter);
        h.connection.emit(DeviceConnectionState.connected);
        async.flushMicrotasks();

        expect(h.state.glassesUnreachable, isFalse);
        expect(
          h.tts.spoken,
          contains(
            'Gözlük bağlandı. Durdurmak için ekrandaki Durdur düğmesine basın.',
          ),
        );

        h.connection.emit(DeviceConnectionState.listening);
        async.flushMicrotasks();

        expect(
          h.tts.spoken,
          contains(
            'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
          ),
        );

        // The watch is not armed again by a drop.
        async.elapse(const Duration(minutes: 1));

        expect(h.count(kGlassesUnreachableText), 1);
      });
    });

    test(
      'drop while the glasses are in Home: no "vibration keeps working"',
      () {
        fakeAsync((async) {
          final modes = FakeModePort()
            ..state = const ModeState(
              power: PowerState.active,
              cause: ModeCause.phone,
            );
          final h = _Harness(
            AppEnvironment.device,
            DeviceConnectionState.connected,
            modes: modes,
          );

          unawaited(h.assistant.start());
          async.flushMicrotasks();
          h.connection.emit(DeviceConnectionState.listening);
          async.flushMicrotasks();

          expect(h.count(kGlassesLostHomeText), 1);
          expect(h.count(kGlassesLostText), 0);
        });
      },
    );

    test('Start anında zaten bağlıysa hiç söylenmez', () {
      run(AppEnvironment.device, DeviceConnectionState.connected, (h, async) {
        async.elapse(const Duration(minutes: 1));

        expect(h.count(kGlassesUnreachableText), 0);
      });
    });

    test('ağ hatası zaten söylendiyse bu cümle eklenmez', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        h.connection.emit(DeviceConnectionState.networkFailed);
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 1));

        expect(h.count(kGlassesUnreachableText), 0);
        expect(h.state.glassesUnreachable, isFalse);
      });
    });

    test('Yeniden dene ağ hatasından çıkarsa 20 sn izleme yeniden başlar', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        h.connection.emit(DeviceConnectionState.networkFailed);
        async.flushMicrotasks();
        h.connection.emit(DeviceConnectionState.listening);
        async.flushMicrotasks();
        async.elapse(kGlassesConnectGiveUpAfter);

        expect(h.count(kGlassesUnreachableText), 1);
      });
    });

    test('yeni Start söylenmişlik durumunu sıfırlar', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        async.elapse(kGlassesConnectGiveUpAfter);

        expect(h.count(kGlassesUnreachableText), 1);

        unawaited(h.assistant.stop());
        async.flushMicrotasks();

        expect(h.state.glassesUnreachable, isFalse);

        unawaited(h.assistant.start());
        async.flushMicrotasks();
        async.elapse(kGlassesConnectGiveUpAfter);

        expect(h.count(kGlassesUnreachableText), 2);
      });
    });

    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      test('${environment.name} ortamında davranış değişmez: söylenmez', () {
        run(environment, DeviceConnectionState.listening, (h, async) {
          async.elapse(const Duration(minutes: 2));

          expect(h.count(kGlassesUnreachableText), 0);
          expect(h.state.glassesUnreachable, isFalse);
        });
      });
    }
  });

  group('B) "EyeCon hazır." gözlük bağlantısına göre', () {
    const notConnected = 'EyeCon başlatıldı. Gözlüğe bağlanılıyor.';

    Future<_Harness> started(
      AppEnvironment environment,
      DeviceConnectionState initial,
    ) async {
      final h = _Harness(environment, initial);

      await h.assistant.start();
      await pumpEventQueue();

      return h;
    }

    test('device + bağlı değil: bağlanılmadı cümlesi', () async {
      final h = await started(
        AppEnvironment.device,
        DeviceConnectionState.listening,
      );

      expect(h.tts.spoken.first, notConnected);
      expect(h.tts.spoken, isNot(contains('EyeCon hazır.')));
    });

    test('device + ağa katılınamadı: bağlanılmadı cümlesi', () async {
      final h = await started(
        AppEnvironment.device,
        DeviceConnectionState.networkFailed,
      );

      expect(h.tts.spoken.first, notConnected);
    });

    test('device + bağlı: düz "EyeCon hazır."', () async {
      final h = await started(
        AppEnvironment.device,
        DeviceConnectionState.connected,
      );

      expect(h.tts.spoken.first, 'EyeCon hazır.');
    });

    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      test(
        '${environment.name}: bağlantı durumu ne olursa olsun AYNEN',
        () async {
          final h = await started(environment, DeviceConnectionState.listening);

          expect(h.tts.spoken.first, 'EyeCon hazır.');
        },
      );
    }
  });

  group('C) bağlan/kop sınırlayıcı', () {
    const dropped =
        'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.';
    const connected = 'Gözlük bağlandı.';

    void run(void Function(_Harness h, FakeAsync async) body) {
      fakeAsync((async) {
        final base = DateTime(2026, 11, 17, 12);
        final h = _Harness(
          AppEnvironment.mock,
          DeviceConnectionState.connected,
          clock: () => base.add(async.elapsed),
        );

        unawaited(h.assistant.start());
        async.flushMicrotasks();

        body(h, async);
      });
    }

    void drop(_Harness h, FakeAsync async) {
      h.connection.emit(DeviceConnectionState.listening);
      async.flushMicrotasks();
    }

    void reconnect(_Harness h, FakeAsync async) {
      h.connection.emit(DeviceConnectionState.connected);
      async.flushMicrotasks();
    }

    test('tekil kopma/bağlanma AYNEN: koptu ve bağlandı birer kez', () {
      run((h, async) {
        drop(h, async);
        reconnect(h, async);

        expect(h.count(dropped), 1);
        expect(h.count(kGlassesReconnectedText), 1);
        expect(h.count(kGlassesUnstableText), 0);
      });
    });

    test('Durdur ipucu yalnız ilk bağlantıda; yeni Başlat yine söyler', () {
      fakeAsync((async) {
        final base = DateTime(2026, 11, 17, 12);
        final h = _Harness(
          AppEnvironment.device,
          DeviceConnectionState.listening,
          clock: () => base.add(async.elapsed),
        );

        unawaited(h.assistant.start());
        async.flushMicrotasks();
        reconnect(h, async);
        expect(h.count(kGlassesFirstConnectedText), 1);

        async.elapse(const Duration(seconds: 10));
        drop(h, async);
        reconnect(h, async);
        expect(h.count(kGlassesReconnectedText), 1);
        expect(h.count(kGlassesFirstConnectedText), 1);

        unawaited(h.assistant.stop());
        async.elapse(const Duration(seconds: 10));
        h.connection.emit(DeviceConnectionState.listening);
        async.flushMicrotasks();
        unawaited(h.assistant.start());
        async.elapse(const Duration(seconds: 1));
        reconnect(h, async);
        expect(h.count(kGlassesFirstConnectedText), 2);
      });
    });

    test('2 dakikada 3 kopma hâlâ normal duyurulur', () {
      run((h, async) {
        for (var i = 0; i < kFlapMaxDrops; i++) {
          drop(h, async);
          reconnect(h, async);
          async.elapse(const Duration(seconds: 10));
        }

        expect(h.count(dropped), 3);
        expect(h.count(kGlassesReconnectedText), 3);
        expect(h.count(kGlassesUnstableText), 0);
      });
    });

    test('4. kopma: tek "kararsız"; sonrası koptu/bağlandı bastırılır', () {
      run((h, async) {
        for (var i = 0; i < kFlapMaxDrops; i++) {
          drop(h, async);
          reconnect(h, async);
          async.elapse(const Duration(seconds: 10));
        }

        drop(h, async);

        expect(h.count(kGlassesUnstableText), 1);
        expect(h.count(dropped), 3);

        reconnect(h, async);
        async.elapse(const Duration(seconds: 5));
        drop(h, async);
        reconnect(h, async);
        async.elapse(const Duration(seconds: 5));
        drop(h, async);

        expect(h.count(kGlassesUnstableText), 1);
        expect(h.count(dropped), 3);
        expect(h.count(kGlassesReconnectedText), 3);
      });
    });

    test(
      '30 sn kesintisiz bağlı kalınca tek "Gözlük bağlandı." ve normale dönüş',
      () {
        run((h, async) {
          for (var i = 0; i < kFlapMaxDrops + 1; i++) {
            drop(h, async);
            reconnect(h, async);
            async.elapse(const Duration(seconds: 5));
          }

          final before = h.count(connected);

          async.elapse(kFlapStableFor);

          expect(h.count(connected), before + 1);

          async.elapse(const Duration(minutes: 5));

          expect(h.count(connected), before + 1);

          // Back to normal sentences, with an empty history.
          drop(h, async);

          expect(h.count(dropped), kFlapMaxDrops + 1);
          expect(h.count(kGlassesUnstableText), 1);
        });
      },
    );

    test('30 sn dolmadan yeniden kopma kararlılık sayacını sıfırlar', () {
      run((h, async) {
        for (var i = 0; i < kFlapMaxDrops + 1; i++) {
          drop(h, async);
          reconnect(h, async);
          async.elapse(const Duration(seconds: 5));
        }

        final before = h.count(connected);

        // 5 s already passed after the last reconnect: 25 s in total.
        async.elapse(const Duration(seconds: 20));
        drop(h, async);
        reconnect(h, async);
        async.elapse(kFlapStableFor - const Duration(seconds: 1));

        expect(h.count(connected), before);

        async.elapse(const Duration(seconds: 1));

        expect(h.count(connected), before + 1);
      });
    });

    test('2 dakikaya yayılmış kopmalar sınırı aşmaz', () {
      run((h, async) {
        for (var i = 0; i < 6; i++) {
          drop(h, async);
          reconnect(h, async);
          async.elapse(const Duration(seconds: 50));
        }

        expect(h.count(dropped), 6);
        expect(h.count(kGlassesUnstableText), 0);
      });
    });
  });
}
