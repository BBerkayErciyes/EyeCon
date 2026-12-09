import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/domain/ports/product_info_port.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/presentation/pages/allergen_profile_page.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/settings/product_page.dart';
import 'package:mobile_app/presentation/widgets/confirm_delete_dialog.dart';
import 'package:mobile_app/presentation/widgets/settings_parts.dart';
import 'package:mobile_app/presentation/widgets/sos_status_card.dart';

import '../fakes/fakes.dart';
import '../support/shell_nav.dart';

/// Accessibility guidelines beyond accessibility_test.dart: tap targets, labels and
/// text contrast on the newer screens in three themes; focus returning to the
/// opener after a dialog; reduced motion; landscape.
class _Port implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async => const ProductFound(
    barcode: '8690000000011',
    name: 'Çikolata',
    allergenTags: ['en:milk'],
  );
}

const _sosFailed = SosStatus(
  phase: SosPhase.failed,
  episode: 1,
  failure: SosFailure.noContact,
);

List<Override> _overrides(
  AppEnvironment environment, {
  FakeTts? tts,
  FakeFrameSource? frames,
  FakeBarcodeReader? barcodes,
  InMemorySettingsRepository? settings,
}) => [
  appEnvironmentProvider.overrideWithValue(environment),
  ttsProvider.overrideWithValue(tts ?? FakeTts()),
  hapticProvider.overrideWithValue(FakeHaptic()),
  frameSourceProvider.overrideWithValue(frames ?? FakeFrameSource()),
  distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
  objectDetectorProvider.overrideWithValue(FakeDetector()),
  deviceConnectionProvider.overrideWithValue(FakeConnection()),
  signalSourceProvider.overrideWithValue(FakeSignalSource()),
  textReaderProvider.overrideWithValue(FakeTextReader()),
  barcodeReaderProvider.overrideWithValue(barcodes ?? FakeBarcodeReader()),
  metricsLogProvider.overrideWithValue((_) {}),
  settingsRepositoryProvider.overrideWithValue(
    settings ?? InMemorySettingsRepository(),
  ),
  emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
  deviceRepositoryProvider.overrideWithValue(InMemoryDeviceRepository()),
  secretStoreProvider.overrideWithValue(InMemorySecretStore()),
  productLookupConfiguredProvider.overrideWithValue(true),
];

Map<String, ThemeData> _themes() {
  return {'dark': AppThemes.dark, 'light': AppThemes.light};
}

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(411, 891),
  double scale = 1.0,
  ThemeData? theme,
  bool disableAnimations = false,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final screens = <String, ({Widget page, AppEnvironment env, bool sos})>{
    'allergen page': (
      page: const AllergenProfilePage(),
      env: AppEnvironment.mock,
      sos: false,
    ),
    'developer screen': (
      page: const DiagnosticsPage(),
      env: AppEnvironment.mock,
      sos: false,
    ),
    'settings (product page)': (
      page: const ProductPage(),
      env: AppEnvironment.mock,
      sos: false,
    ),
    'home with SOS card': (
      page: const HomePage(),
      env: AppEnvironment.device,
      sos: true,
    ),
  };

  group('tap target 48 dp, labels, text contrast', () {
    for (final MapEntry(key: name, value: s) in screens.entries) {
      for (final MapEntry(key: themeName, value: theme) in _themes().entries) {
        testWidgets('$name / $themeName', (tester) async {
          final handle = tester.ensureSemantics();

          await _pump(
            tester,
            s.page,
            theme: theme,
            overrides: [
              ..._overrides(s.env),
              if (s.sos)
                sosStatusProvider.overrideWith(
                  (ref) => Stream.value(_sosFailed),
                ),
            ],
          );

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));

          handle.dispose();
        });
      }
    }
  });

  group('focus returns to the opener after a dialog', () {
    testWidgets('consent dialog: closed with "Vazgeç"', (tester) async {
      await _pump(
        tester,
        const ProductPage(),
        overrides: _overrides(AppEnvironment.mock),
      );

      final opener = find.widgetWithText(
        SwitchListTile,
        'Ürün bilgisi sorgusu',
      );

      await tester.scrollUntilVisible(
        opener,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final node = Focus.of(tester.element(find.text('Ürün bilgisi sorgusu')));

      node.requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, node);

      await tester.tap(opener);
      await tester.pumpAndSettle();
      expect(find.text('Vazgeç'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus,
        isNot(node),
        reason: 'focus moved into the dialog',
      );

      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect(find.text('Vazgeç'), findsNothing);
      expect(FocusManager.instance.primaryFocus, node);
    });

    testWidgets('delete confirmation: closed with "Vazgeç"', (tester) async {
      var result = true;

      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: OutlinedButton(
                onPressed: () async => result = await confirmDelete(
                  context,
                  title: 'Silinsin mi?',
                  message: 'Geri alınamaz.',
                ),
                child: const Text('Sil...'),
              ),
            ),
          ),
        ),
      );

      final node = Focus.of(tester.element(find.text('Sil...')));

      node.requestFocus();
      await tester.pump();

      await tester.tap(find.text('Sil...'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Vazgeç'))
            .autofocus,
        isTrue,
        reason: 'the safe choice has the initial focus',
      );

      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect(result, isFalse);
      expect(FocusManager.instance.primaryFocus, node);
    });

    testWidgets('delete confirmation: closed with the destructive button', (
      tester,
    ) async {
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: OutlinedButton(
                onPressed: () => confirmDelete(
                  context,
                  title: 'Silinsin mi?',
                  message: 'Geri alınamaz.',
                ),
                child: const Text('Sil...'),
              ),
            ),
          ),
        ),
      );

      final node = Focus.of(tester.element(find.text('Sil...')));

      node.requestFocus();
      await tester.pump();
      await tester.tap(find.text('Sil...'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, node);
    });

    testWidgets('save-contact dialog: closed with "Vazgeç"', (tester) async {
      await _pump(
        tester,
        const ContactPage(),
        overrides: _overrides(AppEnvironment.mock),
      );

      final field = find.widgetWithText(SettingsField, 'Telefon numarası');

      await tester.scrollUntilVisible(
        field,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(field, '+90 555 111 22 33');
      final button = find.text('Kaydet ve onayla');

      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final node = Focus.of(tester.element(button));

      node.requestFocus();
      await tester.pump();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);

      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, node);
    });
  });

  group('reduced motion (MediaQuery.disableAnimations)', () {
    testWidgets('reading progress bar: value shown at once, nothing animates', (
      tester,
    ) async {
      final tts = FakeTts();
      final frames = FakeFrameSource();
      final settings = InMemorySettingsRepository();

      await settings.save(const UserSettings(productLookupEnabled: true));
      frames.onRequestCapture = () =>
          frames.controller.add(frameAt(1, DateTime.now()));

      await _pump(
        tester,
        const AppShell(),
        size: const Size(411, 3000),
        disableAnimations: true,
        overrides: [
          ..._overrides(
            AppEnvironment.mock,
            tts: tts,
            frames: frames,
            settings: settings,
            barcodes: FakeBarcodeReader()
              ..result = const [
                BarcodeResult(value: '8690000000011', format: 'ean13'),
              ],
          ),
          productInfoPortProvider.overrideWithValue(_Port()),
        ],
      );
      await tester.tap(find.text('Başlat'));
      await tester.pumpAndSettle();
      await openTab(tester, 'Metin ve barkod'); // Prompt 55: moved tab
      await tester.tap(find.text('Metin oku').hitTestable());
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        tts.finishCurrent();
      }
      await tester.pumpAndSettle();

      // A speaking event with progress: the bar shows the ratio right away.
      tts.eventsController
        ..add(const TtsEvent(TtsEventKind.started))
        ..add(const TtsEvent(TtsEventKind.progress, 0.5));
      await tester.pump();
      await tester.pump();

      expect(
        MediaQuery.of(
          tester.element(find.byType(HomePage, skipOffstage: false)),
        ).disableAnimations,
        isTrue,
      );
      expect(find.text('Çikolata'), findsOneWidget, reason: 'info not lost');

      // Nothing keeps animating: one more frame schedules no transient callback.
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: 'no running animation',
      );
    });

    // Not asserted here: Flutter's own page transitions, switch / checkbox and ink
    // ripples do not follow MediaQuery.disableAnimations (framework behaviour, see
    // docs/accessibility_audit.md). The app itself has no animation of its own besides
    // the indeterminate bars in the developer tools and the start-up spinner.
  });

  group('landscape', () {
    const landscape = Size(891, 411);

    for (final scale in [1.0, 2.0]) {
      for (final MapEntry(key: name, value: s) in screens.entries) {
        testWidgets('$name 891x411 x$scale', (tester) async {
          await _pump(
            tester,
            s.page,
            size: landscape,
            scale: scale,
            theme: _themes()['light'],
            overrides: [
              ..._overrides(s.env),
              if (s.sos)
                sosStatusProvider.overrideWith(
                  (ref) => Stream.value(_sosFailed),
                ),
            ],
          );

          expect(tester.takeException(), isNull, reason: 'overflow');

          final scrollable = find.byType(Scrollable);

          if (scrollable.evaluate().isNotEmpty) {
            for (var i = 0; i < 40; i++) {
              await tester.drag(scrollable.last, const Offset(0, -200));
              await tester.pump();
            }
          }

          expect(tester.takeException(), isNull, reason: 'scrolled');
        });
      }
    }

    testWidgets('SOS card alone, 891x411 x2.0, dark', (tester) async {
      await _pump(
        tester,
        const Scaffold(body: SingleChildScrollView(child: SosStatusCard())),
        size: landscape,
        scale: 2.0,
        theme: _themes()['dark'],
        overrides: [
          ..._overrides(AppEnvironment.device),
          sosStatusProvider.overrideWith((ref) => Stream.value(_sosFailed)),
        ],
      );

      expect(tester.takeException(), isNull);
      expect(find.textContaining('onaylanmış acil kişi yok'), findsOneWidget);
    });
  });
}
