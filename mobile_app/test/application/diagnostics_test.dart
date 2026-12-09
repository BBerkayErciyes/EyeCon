import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/diagnostics/diagnostics.dart';
import 'package:mobile_app/application/diagnostics/rolling_stats.dart';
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
  group('istatistik ve sıfırlama', () {
    test(
      'yakalama gözlemi istatistiğe, çıkarım kaydı çıkarım istatistiğine gider',
      () async {
        final collector = DiagnosticsCollector(
          log: DiagnosticsLog(clock: () => t0),
        );

        captureObserver!(const Duration(milliseconds: 1800), false);
        captureObserver!(const Duration(milliseconds: 2600), false);
        captureObserver!(const Duration(milliseconds: 4000), true);
        collector.recordInference(80);
        collector.recordInference(120);

        expect(collector.captureStats.total, 3);
        expect(collector.captureStats.overSrsTarget, 2);
        expect(collector.captureStats.overAppTimeout, 1);
        expect(collector.inferenceStats.count, 2);
        expect(collector.inferenceStats.max, 120);

        await collector.dispose();
      },
    );

    test(
      'sıfırla: sayaç ve istatistik temizlenir, günlük korunur ve satır yazılır',
      () async {
        final log = DiagnosticsLog(clock: () => t0);
        final collector = DiagnosticsCollector(log: log);

        log.add('x', 'eski olay');
        captureObserver!(const Duration(milliseconds: 1000), false);
        captureObserver!(const Duration(milliseconds: 4000), true);
        collector.recordInference(50);
        collector.counters.framesReceived = 7;

        collector.resetStats();

        expect(collector.counters.framesReceived, 0);
        expect(collector.counters.captureOk, 0);
        expect(collector.counters.captureTimeouts, 0);
        expect(collector.counters.lastCaptureMs, isNull);
        expect(collector.captureStats.total, 0);
        expect(collector.inferenceStats.isEmpty, isTrue);
        expect(log.export(), contains('eski olay'));
        expect(log.export(), contains('sayaçlar sıfırlandı'));

        await collector.dispose();
      },
    );

    test('dışa aktarımda istatistik özeti var, kişisel veri yok', () {
      final snapshot = DiagnosticsSnapshot(
        framesReceived: 10,
        frameDoneSent: 8,
        captureStats: const CaptureStats().record(
          const Duration(milliseconds: 2500),
          timedOut: false,
        ),
        inferenceStats: const RollingStats.empty().add(90),
      );
      final text = snapshot.export();

      expect(text, contains('Yakalama istatistiği: 1 yakalama'));
      expect(text, contains('>2 sn 1'));
      expect(text, contains('FRAME_DONE/kare: 0.80'));
      expect(text, contains('Çıkarım süresi (ms): n=1 min=90'));
      expect(const DiagnosticsSnapshot().export(), contains('veri yok'));
    });
  });
  group('burst başına kare', () {
    test(
      'FRAME bayrakları kareye taşınır, burst yalnız Saver karelerini sayar',
      () {
        fakeAsync((async) {
          final connector = FakeWsConnector();
          final link = WebSocketClientLink(
            connector: connector.call,
            clock: () => t0.add(async.elapsed),
          );
          final collector = DiagnosticsCollector(
            log: DiagnosticsLog(clock: () => t0),
            link: link,
          );
          final seen = <(int, bool)>[];

          link.frames.listen((f) => seen.add((f.flags, f.saverBurst)));
          link.start();
          async.flushMicrotasks();
          connector.last.receive(helloBytes());
          async.flushMicrotasks();

          // Burst 1: 3 kare. Araya bir istek karesi (reason 2) girer, sayılmaz.
          connector.last.receive(
            frameBytes(sequence: 1, reason: 0, flags: 0x03),
          );
          connector.last.receive(frameBytes(sequence: 2, reason: 0));
          connector.last.receive(
            frameBytes(sequence: 3, reason: 2, requestId: 9),
          );
          connector.last.receive(frameBytes(sequence: 4, reason: 0));
          // Burst 2: 2 kare. Akış kareleri (reason 1) sayılmaz.
          connector.last.receive(
            frameBytes(sequence: 5, reason: 0, flags: 0x05),
          );
          connector.last.receive(frameBytes(sequence: 6, reason: 1));
          connector.last.receive(frameBytes(sequence: 7, reason: 0));
          async.flushMicrotasks();

          expect(seen.first, (0x03, true));
          expect(seen[2], (0, false));
          expect(
            collector.burstStats.count,
            1,
            reason: 'açık burst henüz kapanmadı',
          );
          expect(collector.burstStats.max, 3);
          expect(collector.openBurstFrames, 2);

          final stats = collector.burstStatsWithOpen;

          expect(stats.count, 2);
          expect([stats.min, stats.max], [2, 3]);

          collector.resetStats();
          expect(collector.burstStatsWithOpen.isEmpty, isTrue);

          collector.dispose();
          link.dispose();
        });
      },
    );
  });
}
