import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

void main() {
  final t0 = DateTime(2026, 11, 8, 12);

  group('DiagnosticsLog', () {
    test('halka tamponu en çok 300 girişi tutar, en eskiyi atar', () {
      final log = DiagnosticsLog(clock: () => t0);

      for (var i = 0; i < 350; i++) {
        log.add('x', 'olay $i');
      }

      expect(log.entries, hasLength(300));
      expect(log.entries.first.text, 'olay 50');
      expect(log.entries.last.text, 'olay 349');
    });

    test('zaman damgası enjekte edilen saatten gelir', () {
      var now = t0;
      final log = DiagnosticsLog(clock: () => now);

      log.add('a', 'bir');
      now = now.add(const Duration(seconds: 5));
      log.add('a', 'iki');

      expect(log.entries.map((e) => e.at), [
        t0,
        t0.add(const Duration(seconds: 5)),
      ]);
      expect(log.export(), contains('12:00:05'));
    });

    test('redaksiyon: telefon numarası ve parola günlükte yok', () {
      final log = DiagnosticsLog(clock: () => t0);

      log.add('SOS', 'aranıyor +90 555 111 22 33 ve 05551112233');
      log.add('x', 'Parola: gizli1234 psk=abcdefgh');
      log.add('x', 'password = hunter22');

      final text = log.export();

      expect(text, isNot(contains('555')));
      expect(text, isNot(contains('05551112233')));
      expect(text, isNot(contains('gizli1234')));
      expect(text, isNot(contains('abcdefgh')));
      expect(text, isNot(contains('hunter22')));
      expect(text, contains('[numara]'));
    });

    test('kısa sayılar (mm, sürüm) redakte edilmez', () {
      expect(redactDiagnostics('ToF 1500 mm v2 min 2'), 'ToF 1500 mm v2 min 2');
    });
  });

  group('DiagnosticsSnapshot', () {
    test('dışa aktarım SSID\'yi maskeler, parola alanı yoktur', () {
      const snapshot = DiagnosticsSnapshot(
        connection: 'connected',
        hostPort: '192.168.4.1:8765',
        ssid: 'EyeCon-01A4',
        framesReceived: 12,
        captureTimeouts: 1,
      );
      final text = snapshot.export();

      expect(text, isNot(contains('EyeCon-01A4')));
      expect(text, contains('192.168.4.1:8765'));
      expect(text, contains('Kare: 12'));
      expect(text, contains('zaman aşımı 1'));
      expect(text, contains('veri yok'));
    });
  });

  group('DiagnosticsCollector', () {
    test('olaylar günlüğe, kare ve ToF yalnız sayaçlara gider', () {
      fakeAsync((async) {
        final connector = FakeWsConnector();
        final link = WebSocketClientLink(
          connector: connector.call,
          clock: () => t0.add(async.elapsed),
        );
        final log = DiagnosticsLog(clock: () => t0.add(async.elapsed));
        final sos = StreamController<SosStatus>.broadcast();
        final collector = DiagnosticsCollector(
          log: log,
          link: link,
          sosStatuses: sos.stream,
        );

        link.start();
        async.flushMicrotasks();
        connector.last.receive(
          helloBytes(version: 2, minCompatible: 2, fw: 'fw1'),
        );
        async.flushMicrotasks();
        connector.last.receive(
          modeStateBytes(user: 1, override: 0, effective: 1, cause: 1),
        );
        for (var i = 1; i <= 5; i++) {
          connector.last.receive(tofBytes(side: 0, mm: 1000 + i));
          connector.last.receive(frameBytes(sequence: i));
        }
        connector.last.receive(statusBytes());
        async.flushMicrotasks();
        sos.add(const SosStatus(phase: SosPhase.calling, episode: 1));
        async.flushMicrotasks();

        expect(collector.counters.framesReceived, 5);
        expect(collector.counters.tofReceived, 5);
        expect(collector.counters.lastTofLeftMm, 1005);
        expect(collector.counters.statusReceived, 1);

        final text = log.export();

        expect(text, contains('connected (HELLO v2, min 2, fw1)'));
        expect(text, contains('neden=phone'));
        expect(text, contains('bölüm 1: calling'));
        // Kare/ToF satırı yok: yalnız bağlantı, MODE_STATE, SOS.
        expect(log.entries.length, lessThan(8));

        link.sendFrameDone(3);
        expect(link.frameDoneSent, 1);

        collector.dispose();
        link.dispose();
        sos.close();
      });
    });
  });

  group('captureObserver', () {
    test('zaman aşımı sayılır ve hata aynen yeniden fırlatılır', () async {
      final seen = <(int, bool)>[];
      final collector = DiagnosticsCollector(
        log: DiagnosticsLog(clock: () => t0),
      );

      captureObserver = (elapsed, timedOut) =>
          seen.add((elapsed.inMilliseconds, timedOut));

      await expectLater(
        captureFrame(
          FakeFrameSource(),
          CaptureResolution.vga,
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<TimeoutException>()),
      );

      expect(seen.single.$2, isTrue);

      await collector.dispose();
      expect(captureObserver, isNull);
    });
  });
}
