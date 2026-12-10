import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/application/capture/capture_frame.dart';
import 'package:mobile_app/application/capture/last_capture_controller.dart';
import 'package:mobile_app/application/settings/user_settings_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/widgets/dev/last_capture_card.dart';

import '../support/test_container.dart';

final _at = DateTime(2026, 12, 11, 12);

class _Settings extends UserSettingsController {
  final bool developerMode;

  _Settings(this.developerMode);

  @override
  UserSettings build() => UserSettings(developerMode: developerMode);
}

/// Holder with one text capture, independent of the hook.
class _Captures extends LastCaptureController {
  @override
  Map<CaptureMode, LastCapture> build() => {
    CaptureMode.text: LastCapture(
      mode: CaptureMode.text,
      jpegBytes: Uint8List(2048),
      capturedAt: _at,
      width: 800,
      height: 600,
      fromGlasses: true,
    ),
  };
}

Future<void> _pump(WidgetTester tester, {required bool developer}) async {
  final container = makeContainer(
    overrides: [
      userSettingsControllerProvider.overrideWith(() => _Settings(developer)),
      lastCaptureProvider.overrideWith(_Captures.new),
      diagnosticsClockProvider.overrideWithValue(
        () => _at.add(const Duration(seconds: 3)),
      ),
    ],
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                LastCaptureCard(),
                LastCaptureThumbnail(mode: CaptureMode.text),
                LastCaptureThumbnail(mode: CaptureMode.object),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('developer mode off: nothing is shown', (tester) async {
    await _pump(tester, developer: false);

    expect(find.text('Son çekim'), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.bySemanticsLabel(kLastCaptureSemantics), findsNothing);
  });

  testWidgets('developer mode on: card and thumbnail with the details', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await _pump(tester, developer: true);

    expect(find.text('Son çekim'), findsOneWidget);
    // Card + text thumbnail; no object capture, so no object thumbnail.
    expect(find.byType(Image), findsNWidgets(2));
    expect(
      find.text('Metin · gözlük · 800×600 · 2.0 KB (2048 bayt) · 3 sn önce'),
      findsNWidgets(2),
    );
    // One label per preview, the picture and details are excluded (no double reading).
    expect(find.bySemanticsLabel(kLastCaptureSemantics), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp('800')), findsNothing);

    handle.dispose();
  });

  test('age text', () {
    expect(captureAge(const Duration(seconds: 3)), '3 sn önce');
    expect(captureAge(const Duration(seconds: -1)), '0 sn önce');
    expect(captureAge(const Duration(seconds: 125)), '2 dk önce');
    expect(captureAge(const Duration(hours: 2)), '2 sa önce');
  });
}
