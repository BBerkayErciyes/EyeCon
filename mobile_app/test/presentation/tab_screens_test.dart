import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/navigation/navigation_coordinator.dart';
import 'package:mobile_app/app/navigation/navigation_host.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/object_recognition_page.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';
import 'package:mobile_app/presentation/widgets/live_vision_panel.dart';

import '../fakes/fakes.dart';
import '../support/semantics_stops.dart';

/// Prompt 55: Home is UI-01 only; the actions moved to their own screens
/// (phone/mock tabs). Every moved function still works, and the real
/// controllers drive the coordinator the same way a glasses action does.
void main() {
  late FakeFrameSource frames;
  late FakeTextReader reader;
  late FakeDetector detector;
  late FakeTts tts;

  setUp(() {
    frames = FakeFrameSource();
    reader = FakeTextReader();
    detector = FakeDetector()..autoResult = [];
    tts = FakeTts();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    AppEnvironment env, {
    Widget? home,
    RecognitionRecord? last,
    bool host = true,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final recognitions = InMemoryRecognitionRepository();

    if (last != null) await recognitions.add(last);

    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    final key = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(env),
          navigationTimingProvider.overrideWithValue(
            const NavigationTiming(holdAfter: Duration(seconds: 1)),
          ),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(detector),
          deviceConnectionProvider.overrideWithValue(FakeConnection()),
          signalSourceProvider.overrideWithValue(FakeSignalSource()),
          textReaderProvider.overrideWithValue(reader),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          metricsLogProvider.overrideWithValue((_) {}),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
        child: MaterialApp(
          navigatorKey: key,
          builder: host
              ? (context, child) =>
                    NavigationHost(navigatorKey: key, child: child!)
              : null,
          home: home ?? const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );

    container.read(navigationCoordinatorProvider);

    return container;
  }

  Finder bar(String label) =>
      find.descendant(of: find.byType(ShellBar), matching: find.text(label));

  Future<void> goTo(WidgetTester tester, String label) async {
    await tester.tap(bar(label));
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    await goTo(tester, 'Ana ekran');
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
  }

  FilledButton filled(WidgetTester tester, String label) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, label));

  RecognitionRecord record(RecognitionKind kind, String summary) =>
      RecognitionRecord(
        at: DateTime.now(),
        kind: kind,
        trigger: RecognitionTrigger.ui,
        summary: summary,
      );

  // ---- Home is UI-01 only ----
  const gone = [
    'Elle başlat',
    'Ekranlar',
    'Nesne tanı',
    'Metin Oku',
    'Eşya Bul',
    'Son analiz',
    'Tekrar oku',
    'Geliştirici',
  ];

  for (final env in [
    AppEnvironment.device,
    AppEnvironment.phone,
    AppEnvironment.mock,
  ]) {
    testWidgets('$env: Home holds only UI-01 items', (tester) async {
      await pump(
        tester,
        env,
        home: const HomePage(),
        host: false,
        last: record(RecognitionKind.text, 'Merhaba'),
      );

      for (final text in [
        'EyeCon',
        'Başlat',
        'Durdur',
        'Beklemede',
        'Son etkinlikler',
      ]) {
        expect(find.text(text), findsWidgets, reason: text);
      }

      expect(find.textContaining('Son sonuç'), findsOneWidget);

      for (final text in gone) {
        expect(find.textContaining(text), findsNothing, reason: text);
      }

      expect(find.byType(LiveVisionPanel), findsNothing);
      expect(find.byType(DropdownButton), findsNothing);
      expect(
        find.text('Tüm işlemler gözlükten başlar'),
        env == AppEnvironment.device ? findsOneWidget : findsNothing,
      );
    });
  }

  // ---- moved functions ----
  testWidgets('objects tab: start button, search, live view, repeat', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Nesne tanıma');

    expect(find.text('Nesne tanı'), findsOneWidget);
    expect(find.text('Eşya Bul'), findsOneWidget);
    expect(find.byType(LiveVisionPanel), findsOneWidget);
    expect(find.text('Henüz sonuç yok.'), findsOneWidget, reason: 'no sample');
    expect(find.text('SON SONUCU TEKRARLA'), findsOneWidget);

    // Disabled with a visible reason until the assistant runs.
    expect(filled(tester, 'Nesne tanı').onPressed, isNull);
    expect(find.text('Asistanı başlat'), findsOneWidget);
  });

  testWidgets('text tab: last analysis card and Tekrar oku', (tester) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Metin ve barkod');

    await tester.scrollUntilVisible(
      find.text('Son analiz'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Son analiz'), findsOneWidget);
    expect(find.text('Henüz analiz yok.'), findsOneWidget);
    expect(find.text('Tekrar oku'), findsOneWidget);
  });

  testWidgets('objects tab: Nesne tanı runs a real recognition', (
    tester,
  ) async {
    detector.autoResult = null; // the call is observed, it never completes
    await pump(tester, AppEnvironment.phone);
    await start(tester);
    await goTo(tester, 'Nesne tanıma');

    expect(filled(tester, 'Nesne tanı').onPressed, isNotNull);
    expect(find.text('Asistanı başlat'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Nesne tanı'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(detector.seenBytes, isNotEmpty, reason: 'the detector ran');
  });

  testWidgets('objects tab: Eşya Bul selection turns search mode on', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Nesne tanıma');

    final selector = find.text('Arama kapalı');

    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('şişe').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Arama modu açık: şişe'), findsOneWidget);
  });

  testWidgets('text tab: Metin Oku reads and shows the card', (tester) async {
    reader.result = 'Merhaba   dünya';
    await pump(tester, AppEnvironment.phone);
    await start(tester);
    await goTo(tester, 'Metin ve barkod');

    expect(find.text('Henüz okuma yok.'), findsOneWidget, reason: 'no sample');
    expect(filled(tester, 'Metin Oku').onPressed, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Metin Oku'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(reader.calls, 1);
    expect(find.text('Okunan metin'), findsOneWidget);
    expect(find.text('Merhaba dünya'), findsOneWidget);
  });

  testWidgets('text tab: Tekrar oku speaks the last text result again', (
    tester,
  ) async {
    await pump(
      tester,
      AppEnvironment.phone,
      last: record(RecognitionKind.text, 'Önceki okuma'),
    );
    await goTo(tester, 'Metin ve barkod');

    await tester.ensureVisible(find.text('Tekrar oku'));
    await tester.tap(find.text('Tekrar oku'));
    await tester.pump(const Duration(seconds: 1));

    expect(tts.spoken, contains('Önceki okuma'));
  });

  testWidgets('text tab: Tekrar oku is disabled with no result', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Metin ve barkod');

    expect(filled(tester, 'Tekrar oku').onPressed, isNull);
  });

  testWidgets('text tab: disabled Metin Oku with a visible reason', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Metin ve barkod');

    expect(filled(tester, 'Metin Oku').onPressed, isNull);
    expect(find.text('Asistanı başlat'), findsOneWidget);
  });

  // ---- real controllers drive the coordinator (what a glasses action does) ----
  testWidgets('glasses-style text reading while on Home selects the text tab '
      'and stays there afterwards', (tester) async {
    reader.result = 'Merhaba dünya';
    final container = await pump(tester, AppEnvironment.phone);

    await start(tester);

    // The glasses' double press calls the same controller with this trigger.
    container
        .read(textReadingControllerProvider.notifier)
        .readText(trigger: RecognitionTrigger.buttonDouble);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(container.read(shellTabProvider), ShellTab.text);
    expect(find.byType(TextBarcodePage), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(container.read(navigationCoordinatorProvider), AppScreen.home);
    expect(container.read(shellTabProvider), ShellTab.text);
  });

  testWidgets('glasses-style recognition while on Home selects the objects '
      'tab', (tester) async {
    final container = await pump(tester, AppEnvironment.phone);

    await start(tester);

    container
        .read(recognitionControllerProvider)
        .recognise(trigger: RecognitionTrigger.buttonSingle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 50));

    expect(container.read(shellTabProvider), ShellTab.objects);
    expect(find.byType(ObjectRecognitionPage), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(container.read(shellTabProvider), ShellTab.objects);
  });

  testWidgets('tab state survives tab changes', (tester) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Nesne tanıma');

    final selector = find.text('Arama kapalı');

    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('şişe').last);
    await tester.pumpAndSettle();

    await goTo(tester, 'Ayarlar');
    await goTo(tester, 'Nesne tanıma');

    expect(find.textContaining('Arama modu açık: şişe'), findsOneWidget);
  });

  // ---- device: no start buttons on the screens ----
  testWidgets('device: object and text screens have no start buttons', (
    tester,
  ) async {
    await pump(
      tester,
      AppEnvironment.device,
      home: const ObjectRecognitionPage(),
    );

    expect(find.text('Nesne tanı'), findsNothing);
    expect(find.text('Eşya Bul'), findsNothing);
    expect(find.text('Asistanı başlat'), findsNothing);

    await pump(tester, AppEnvironment.device, home: const TextBarcodePage());

    expect(find.text('Metin Oku'), findsNothing);
  });

  // ---- screen-reader stops ----
  for (final tab in ['Ana ekran', 'Nesne tanıma', 'Metin ve barkod', 'SOS']) {
    testWidgets('phone: "$tab" tab has at most 14 stops (bar included)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(
        tester,
        AppEnvironment.phone,
        last: record(RecognitionKind.text, 'Merhaba'),
      );
      await goTo(tester, tab);

      final stops = screenReaderStops(tester);

      expect(stops.length, lessThanOrEqualTo(14), reason: '$stops');

      handle.dispose();
    });
  }

  // Settings (UI-05) is a long scrolling list of its own (about ten stops are
  // built at once, more as it scrolls), so the 14-stop limit is not applied to
  // it. What must hold: the bar's five items are all there, in order.
  testWidgets('phone: Ayarlar tab keeps all five bar stops, in order', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Ayarlar');

    final stops = screenReaderStops(tester);
    final tail = stops.sublist(stops.length - 5);

    expect(tail, [
      'Ana ekran',
      'Nesne tanıma',
      'Metin ve barkod',
      'SOS',
      'Ayarlar',
    ]);

    handle.dispose();
  });

  for (final page in [
    ('objects', const ObjectRecognitionPage()),
    ('text', const TextBarcodePage()),
  ]) {
    testWidgets('device: ${page.$1} screen has at most 10 stops', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, AppEnvironment.device, home: page.$2, host: false);

      final stops = screenReaderStops(tester);

      expect(stops.length, lessThanOrEqualTo(10), reason: '$stops');

      handle.dispose();
    });
  }

  // ---- Prompt 58: one primary "Asistanı başlat" on the action screens ----
  for (final tab in ['Nesne tanıma', 'Metin ve barkod']) {
    testWidgets('$tab: top start button runs the same start as Home and hides '
        'once running', (tester) async {
      final container = await pump(tester, AppEnvironment.phone);

      await goTo(tester, tab);

      expect(find.text('Asistanı başlat'), findsOneWidget);
      // On top of the page: above every action button.
      final startY = tester.getTopLeft(find.text('Asistanı başlat')).dy;
      final actionY = tester
          .getTopLeft(
            find.text(tab == 'Nesne tanıma' ? 'Nesne tanı' : 'Metin Oku'),
          )
          .dy;

      expect(startY, lessThan(actionY));
      expect(find.text("Önce Ana ekrandan Başlat'a basın."), findsNothing);

      await tester.tap(find.text('Asistanı başlat'));
      await tester.pumpAndSettle();

      expect(
        container.read(assistantControllerProvider).isRunning,
        isTrue,
        reason: 'same controller start as Home',
      );
      expect(find.text('Asistanı başlat'), findsNothing);
    });
  }

  testWidgets('action buttons stay full size when disabled, the reason is in '
      'the semantics label', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Nesne tanıma');

    final size = tester.getSize(
      find.widgetWithText(FilledButton, 'Nesne tanı'),
    );

    expect(size.height, greaterThanOrEqualTo(96));
    expect(
      find.bySemanticsLabel('Nesne tanı. Önce asistanı başlatın.'),
      findsOneWidget,
    );

    await goTo(tester, 'Metin ve barkod');

    expect(
      tester.getSize(find.widgetWithText(FilledButton, 'Metin Oku')).height,
      greaterThanOrEqualTo(96),
    );
    expect(
      find.bySemanticsLabel('Metin oku. Önce asistanı başlatın.'),
      findsOneWidget,
    );

    handle.dispose();
  });

  testWidgets('text tab: empty state guidance; Tekrar oku off without a '
      'reading, on with one', (tester) async {
    await pump(tester, AppEnvironment.phone);
    await goTo(tester, 'Metin ve barkod');

    expect(find.text("Asistanı başlatıp Metin oku'ya basın."), findsOneWidget);
    expect(filled(tester, 'Tekrar oku').onPressed, isNull);

    await tester.pumpWidget(const SizedBox());
    await pump(
      tester,
      AppEnvironment.phone,
      last: record(RecognitionKind.text, 'Merhaba dünya'),
    );
    await goTo(tester, 'Metin ve barkod');

    expect(filled(tester, 'Tekrar oku').onPressed, isNotNull);
  });

  testWidgets('device: no start button and no phone guidance on the screens', (
    tester,
  ) async {
    await pump(tester, AppEnvironment.device, home: const TextBarcodePage());

    expect(find.text('Asistanı başlat'), findsNothing);
    expect(find.text("Asistanı başlatıp Metin oku'ya basın."), findsNothing);
  });
}
