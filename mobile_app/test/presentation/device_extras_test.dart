import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/data/device/websocket_client_link.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/presentation/widgets/device_extras.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

CameraFrame _frame(int seq) => CameraFrame(
  sequence: seq,
  receivedAt: DateTime(2026),
  jpegBytes: Uint8List.fromList([seq, 1, 2, 3]),
  width: 320,
  height: 240,
);

Uint8List _bytesShown(WidgetTester tester) {
  final image = tester.widget<Image>(find.byType(Image));

  return (image.image as MemoryImage).bytes;
}

void main() {
  group('mode indicator (MODE_STATE)', () {
    late FakeModePort mode;

    Future<void> pump(
      WidgetTester tester, {
      AppEnvironment env = AppEnvironment.device,
    }) async {
      mode = FakeModePort();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appEnvironmentProvider.overrideWithValue(env),
            modePortProvider.overrideWithValue(mode),
          ],
          child: const MaterialApp(home: Scaffold(body: DeviceModeIndicator())),
        ),
      );
    }

    Future<void> emit(WidgetTester tester, ModeState state) async {
      mode.emit(state);
      await tester.pump();
    }

    testWidgets('before the first MODE_STATE: unknown, no guess', (
      tester,
    ) async {
      await pump(tester);

      expect(find.text('Mod: bilinmiyor'), findsOneWidget);
    });

    testWidgets('no override: just the mode', (tester) async {
      await pump(tester);
      await emit(
        tester,
        const ModeState(
          userMode: OperatingMode.saver,
          effective: OperatingMode.saver,
          power: PowerState.active,
        ),
      );

      expect(find.text('Mod: Tasarruf'), findsOneWidget);
    });

    testWidgets('override=1: user Full -> effective Saver (düşük pil)', (
      tester,
    ) async {
      await pump(tester);
      await emit(
        tester,
        const ModeState(
          userMode: OperatingMode.full,
          effective: OperatingMode.saver,
          overrideKind: ModeOverride.lowBattery,
          power: PowerState.active,
        ),
      );

      expect(find.text('Mod: Tam → Tasarruf (düşük pil)'), findsOneWidget);
    });

    testWidgets('override=2: user mode kept, effective Home (kritik pil)', (
      tester,
    ) async {
      await pump(tester);
      await emit(
        tester,
        const ModeState(
          userMode: OperatingMode.full,
          effective: OperatingMode.home,
          overrideKind: ModeOverride.critical,
          power: PowerState.criticalStandby,
        ),
      );

      expect(find.text('Mod: Tam → Ev (kritik pil)'), findsOneWidget);
    });

    testWidgets('the screen reader reads the same sentence', (tester) async {
      final handle = tester.ensureSemantics();

      await pump(tester);
      await emit(
        tester,
        const ModeState(
          userMode: OperatingMode.full,
          effective: OperatingMode.saver,
          overrideKind: ModeOverride.lowBattery,
          power: PowerState.active,
        ),
      );

      expect(
        find.bySemanticsLabel('Mod: Tam → Tasarruf (düşük pil)'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('phone and mock mode: nothing shown', (tester) async {
      await pump(tester, env: AppEnvironment.mock);
      expect(find.textContaining('Mod:'), findsNothing);

      await pump(tester, env: AppEnvironment.phone);
      expect(find.textContaining('Mod:'), findsNothing);
    });
  });

  group('retry button', () {
    Future<List<int>> pump(WidgetTester tester) async {
      final calls = <int>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceRetryProvider.overrideWithValue(() => calls.add(1)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ConnectionRetryButton()),
          ),
        ),
      );

      return calls;
    }

    testWidgets('tap calls retry once; then disabled "Bağlanıyor…"', (
      tester,
    ) async {
      final calls = await pump(tester);

      expect(find.text('Yeniden dene'), findsOneWidget);
      await tester.tap(find.text('Yeniden dene'));
      await tester.pump();

      expect(calls, hasLength(1));
      expect(find.text('Bağlanıyor…'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );

      await tester.tap(find.text('Bağlanıyor…'), warnIfMissed: false);
      expect(calls, hasLength(1), reason: 'disabled while connecting');

      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Yeniden dene'), findsOneWidget);
    });

    testWidgets('touch target is at least 48 dp and has a semantics label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester);

      expect(
        tester.getSize(find.byType(FilledButton)).height,
        greaterThanOrEqualTo(48),
      );
      expect(find.bySemanticsLabel(RegExp('^Yeniden dene')), findsOneWidget);
      handle.dispose();
    });
  });

  group('frame preview (debug builds only)', () {
    late StreamController<CameraFrame> frames;

    Future<void> pump(WidgetTester tester, {required bool enabled}) async {
      frames = StreamController<CameraFrame>.broadcast();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            framePreviewEnabledProvider.overrideWithValue(enabled),
            deviceFrameStreamProvider.overrideWithValue(frames.stream),
          ],
          child: const MaterialApp(home: Scaffold(body: DeviceFramePreview())),
        ),
      );
    }

    testWidgets('no frame yet: "Kare yok"', (tester) async {
      await pump(tester, enabled: true);

      expect(find.text('Kare yok'), findsOneWidget);
    });

    testWidgets('release: no preview widget, no subscription', (tester) async {
      await pump(tester, enabled: false);
      frames.add(_frame(1));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Kare yok'), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(frames.hasListener, isFalse);
    });

    testWidgets('the provider is off outside device mode', (tester) async {
      late WidgetRef captured;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (_, ref, _) {
                captured = ref;
                return const SizedBox();
              },
            ),
          ),
        ),
      );

      expect(captured.read(framePreviewEnabledProvider), isFalse);
    });

    testWidgets('at most 2 refreshes per second; the newest frame wins', (
      tester,
    ) async {
      await pump(tester, enabled: true);

      frames.add(_frame(1));
      await tester.pump();
      expect(_bytesShown(tester).first, 1, reason: 'first frame at once');

      for (var i = 2; i <= 10; i++) {
        frames.add(_frame(i));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(_bytesShown(tester).first, 1, reason: 'throttled');

      await tester.pump(const Duration(milliseconds: 600));
      expect(_bytesShown(tester).first, 10, reason: 'newest after the gap');
    });
  });

  group('WebSocketClientLink.retry', () {
    test('while disconnected it connects at once, skipping the back-off', () {
      fakeAsync((async) {
        final connector = FakeWsConnector()..failures = 1;
        final link = WebSocketClientLink(connector: connector.call);

        link.start();
        async.flushMicrotasks();
        expect(connector.uris, hasLength(1)); // failed, back-off timer pending

        link.retry();
        async.flushMicrotasks();

        expect(
          connector.uris,
          hasLength(2),
          reason: 'no waiting for the back-off',
        );
        expect(connector.channels, hasLength(1));

        unawaited(link.dispose());
        async.flushMicrotasks();
      });
    });

    test('connected or handshaking: retry does nothing', () {
      fakeAsync((async) {
        final connector = FakeWsConnector();
        final link = WebSocketClientLink(connector: connector.call);

        link.start();
        async.flushMicrotasks();
        link.retry(); // channel open, handshake pending
        connector.last.receive(helloBytes());
        async.flushMicrotasks();
        link.retry(); // connected
        async.flushMicrotasks();

        expect(connector.uris, hasLength(1));
        expect(link.connectionState, DeviceConnectionState.connected);

        unawaited(link.dispose());
        async.flushMicrotasks();
      });
    });
  });
}
