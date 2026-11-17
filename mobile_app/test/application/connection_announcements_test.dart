import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/assistant/connection_announcer.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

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

  _Harness(AppEnvironment environment, DeviceConnectionState initial) {
    connection.state = initial;
    container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(environment),
        ttsProvider.overrideWithValue(tts),
        objectDetectorProvider.overrideWithValue(FakeDetector()),
        deviceConnectionProvider.overrideWithValue(connection),
        signalSourceProvider.overrideWithValue(source),
        metricsLogProvider.overrideWithValue((_) {}),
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

    test('bağlanınca durum sıfırlanır; sonraki kopma eski mantıkla', () {
      run(AppEnvironment.device, DeviceConnectionState.listening, (h, async) {
        async.elapse(kGlassesConnectGiveUpAfter);
        h.connection.emit(DeviceConnectionState.connected);
        async.flushMicrotasks();

        expect(h.state.glassesUnreachable, isFalse);
        expect(h.tts.spoken, contains('Gözlük bağlandı.'));

        h.connection.emit(DeviceConnectionState.listening);
        async.flushMicrotasks();

        expect(h.tts.spoken, contains('Gözlük bağlantısı koptu.'));

        // The watch is not armed again by a drop.
        async.elapse(const Duration(minutes: 1));

        expect(h.count(kGlassesUnreachableText), 1);
      });
    });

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

  group('B) "Asistan hazır." gözlük bağlantısına göre', () {
    const notConnected = 'Asistan hazır; gözlüğe henüz bağlanılmadı.';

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
      expect(h.tts.spoken, isNot(contains('Asistan hazır.')));
    });

    test('device + ağa katılınamadı: bağlanılmadı cümlesi', () async {
      final h = await started(
        AppEnvironment.device,
        DeviceConnectionState.networkFailed,
      );

      expect(h.tts.spoken.first, notConnected);
    });

    test('device + bağlı: düz "Asistan hazır."', () async {
      final h = await started(
        AppEnvironment.device,
        DeviceConnectionState.connected,
      );

      expect(h.tts.spoken.first, 'Asistan hazır.');
    });

    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      test(
        '${environment.name}: bağlantı durumu ne olursa olsun AYNEN',
        () async {
          final h = await started(environment, DeviceConnectionState.listening);

          expect(h.tts.spoken.first, 'Asistan hazır.');
        },
      );
    }
  });
}
