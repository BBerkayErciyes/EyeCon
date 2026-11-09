import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

/// UI-01 order: title -> status (with Başlat/Durdur) -> Son etkinlikler ->
/// Son sonuç -> Elle başlat (phone/mock only).
void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    AppEnvironment env, {
    bool withResult = false,
  }) async {
    // A typical phone: 1080x2340 at 440 dpi (device pixel ratio 2.75).
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final recognitions = InMemoryRecognitionRepository();

    if (withResult) {
      await recognitions.add(
        RecognitionRecord(
          at: DateTime.now(),
          kind: RecognitionKind.object,
          trigger: RecognitionTrigger.ui,
          summary: 'Görüntüde: sandalye.',
        ),
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          ttsProvider.overrideWithValue(FakeTts()),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(FakeFrameSource()),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(FakeTextReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  double viewHeight(WidgetTester tester) =>
      tester.view.physicalSize.height / tester.view.devicePixelRatio;

  testWidgets('first screen (no scrolling): status card and recent activity', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone);

    final height = viewHeight(tester);

    for (final text in [
      'Beklemede',
      'Başlat',
      'Durdur',
      'Son etkinlikler',
      'Henüz etkinlik yok.',
    ]) {
      final rect = tester.getRect(find.text(text));

      expect(rect.top, greaterThanOrEqualTo(0), reason: text);
      expect(rect.bottom, lessThanOrEqualTo(height), reason: text);
    }
  });

  testWidgets('order: status < activity < last result < manual start', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone, withResult: true);

    double top(String text) => tester.getTopLeft(find.textContaining(text)).dy;

    final status = top('Beklemede');
    final activity = top('Son etkinlikler');
    final result = top('Son sonuç');
    final manual = top('Elle başlat');

    expect(status, lessThan(activity));
    expect(activity, lessThan(result));
    expect(result, lessThan(manual));
  });

  testWidgets('Başlat and Durdur sit inside the status card', (tester) async {
    await pumpHome(tester, AppEnvironment.phone);

    final card = find
        .ancestor(of: find.text('Beklemede'), matching: find.byType(Card))
        .first;

    expect(
      find.descendant(of: card, matching: find.text('Başlat')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('Durdur')),
      findsOneWidget,
    );
  });

  testWidgets('phone: manual start section with its three actions', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone);

    expect(find.text('Elle başlat'), findsOneWidget);
    expect(find.text('Nesne tanı'), findsOneWidget);
    expect(find.text('Metin Oku'), findsOneWidget);
    expect(find.text('Eşya Bul'), findsOneWidget);
    expect(find.text('Tüm işlemler gözlükten başlar'), findsNothing);
  });

  testWidgets('device: no manual section, glasses note, session buttons stay', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.device);

    expect(find.text('Elle başlat'), findsNothing);
    expect(find.text('Nesne tanı'), findsNothing);
    expect(find.text('Tüm işlemler gözlükten başlar'), findsOneWidget);
    expect(find.text('Başlat'), findsOneWidget);
    expect(find.text('Durdur'), findsOneWidget);
  });

  testWidgets('developer tools no longer sit on the home screen', (
    tester,
  ) async {
    await pumpHome(tester, AppEnvironment.phone);

    expect(find.text('Geliştirici: model ve ölçüm'), findsNothing);
  });
}
