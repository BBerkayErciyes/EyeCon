import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/device/last_frame_controller.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/widgets/last_frame_card.dart';

import '../support/test_container.dart';

class _Assistant extends AssistantController {
  @override
  AssistantState build() => const AssistantState(phase: AssistantPhase.running);
}

class _Settings extends UserSettingsController {
  final bool developerMode;

  _Settings({this.developerMode = false});

  @override
  UserSettings build() => UserSettings(developerMode: developerMode);
}

CameraFrame _frame({int? requestId, Duration? latency, DateTime? at}) =>
    CameraFrame(
      sequence: 1,
      receivedAt: at ?? DateTime(2026, 1, 1, 12, 0, 0),
      jpegBytes: Uint8List(2048),
      width: 640,
      height: 480,
      requestId: requestId,
      requestLatency: latency,
    );

void main() {
  final frames = StreamController<CameraFrame>.broadcast();
  var now = DateTime(2026, 1, 1, 12, 0, 0);

  tearDownAll(frames.close);

  Future<void> pump(
    WidgetTester tester, {
    AppEnvironment env = AppEnvironment.device,
    bool debugOrProfile = true,
    bool developerMode = false,
  }) async {
    now = DateTime(2026, 1, 1, 12, 0, 0);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeTtsOverrides(),
          appEnvironmentProvider.overrideWithValue(env),
          debugOrProfileBuildProvider.overrideWithValue(debugOrProfile),
          userSettingsControllerProvider.overrideWith(
            () => _Settings(developerMode: developerMode),
          ),
          deviceFrameStreamProvider.overrideWithValue(frames.stream),
          lastFrameReportsProvider.overrideWithValue(
            const Stream<ObstacleReport>.empty(),
          ),
          assistantControllerProvider.overrideWith(_Assistant.new),
          diagnosticsClockProvider.overrideWithValue(() => now),
        ],
        child: const MaterialApp(home: Scaffold(body: LastFrameCard())),
      ),
    );
  }

  testWidgets('device: no frame yet says so', (tester) async {
    await pump(tester);

    expect(find.text('Son kare'), findsOneWidget);
    expect(find.text('Henüz kare alınmadı'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('device: frame, size, request id, latency and age', (
    tester,
  ) async {
    await pump(tester);

    frames.add(
      _frame(requestId: 12, latency: const Duration(milliseconds: 143)),
    );
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);

    final text = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .join('|');

    expect(text, contains('12:00:00'));
    expect(text, contains('2.0 KB, 640x480'));
    expect(text, contains('istek #12, gecikme 143 ms'));
    expect(text, contains('0 sn önce'));

    now = now.add(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));

    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join('|'),
      contains('7 sn önce'),
    );
  });

  testWidgets('streamed frame is labelled as such', (tester) async {
    await pump(tester);

    frames.add(_frame());
    await tester.pump();

    expect(find.textContaining('akış karesi'), findsOneWidget);
  });

  testWidgets('phone and mock: no card at all', (tester) async {
    for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
      await pump(tester, env: env);

      expect(find.text('Son kare'), findsNothing);
      expect(find.text('Henüz kare alınmadı'), findsNothing);
    }
  });

  testWidgets('release-like build: no card', (tester) async {
    await pump(tester, debugOrProfile: false);

    expect(find.text('Son kare'), findsNothing);
  });

  testWidgets(
    'release-like build with developer mode: still no card on the user face',
    (tester) async {
      await pump(tester, debugOrProfile: false, developerMode: true);

      expect(find.text('Son kare'), findsNothing);
    },
  );

  testWidgets('the card is not a screen-reader stop', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester);
    frames.add(_frame());
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(LastFrameCard),
        matching: find.byWidgetPredicate(
          (w) => w is ExcludeSemantics && w.excluding,
        ),
      ),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp('Son kare')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('KB')), findsNothing);

    handle.dispose();
  });
}
