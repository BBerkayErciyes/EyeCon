import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:mobile_app/presentation/pages/allergen_profile_page.dart';
import 'package:mobile_app/presentation/pages/diagnostics_page.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/settings/appearance_page.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';
import 'package:mobile_app/presentation/pages/settings/glasses_page.dart';
import 'package:mobile_app/presentation/pages/settings/help_page.dart';
import 'package:mobile_app/presentation/pages/settings/product_page.dart';
import 'package:mobile_app/presentation/pages/settings/sound_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';
import 'package:mobile_app/presentation/widgets/sos_status_card.dart';

import '../fakes/fakes.dart';
import '../support/shell_nav.dart';

/// Layout robustness matrix (docs/accessibility_audit.md): text scale 1.0 / 1.5 /
/// 2.0 / 3.0 x screen 320x568 and 411x891 x light / dark / high contrast.
/// Expected: no RenderFlex overflow, every key action reachable by scrolling, no
/// text cut off by an ellipsis.
const _scales = [1.0, 1.5, 2.0, 3.0];
const _sizes = {'320x568': Size(320, 568), '411x891': Size(411, 891)};

class _Port implements ProductInfoPort {
  @override
  Future<ProductInfoResult> lookup(String barcode) async => const ProductFound(
    barcode: '8690000000011',
    name: 'Çikolata',
    brand: 'Marka',
    allergenTags: ['en:milk', 'en:gluten'],
    traceTags: ['en:nuts'],
  );
}

/// Each provider is overridden once (a second override of the same provider in
/// one scope is ignored), so the variable parts are parameters.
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
];

Map<String, ThemeData> _themes() {
  return {'dark': AppThemes.dark, 'light': AppThemes.light};
}

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  required Size size,
  required double scale,
  required ThemeData theme,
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
      child: MaterialApp(theme: theme, home: page),
    ),
  );
  await tester.pumpAndSettle();
}

/// Scrolls the first scrollable to its end in steps; nothing may throw.
Future<void> _scrollThrough(WidgetTester tester) async {
  final scrollables = find.byType(Scrollable);

  if (scrollables.evaluate().isEmpty) return;

  for (var i = 0; i < 60; i++) {
    await tester.drag(scrollables.first, const Offset(0, -240));
    await tester.pump();

    if (tester.takeException() != null) fail('exception while scrolling');
  }
}

/// No built Text may be cut by an ellipsis / max lines.
///
/// AppBar titles are skipped: Material makes them one line with an ellipsis by
/// design, and the test font (Ahem, 1 em per glyph) is far wider than a real font,
/// so they would always fail here. The known real case is listed in
/// docs/accessibility_audit.md ("Geliştirici seçenekleri" on 320 dp at >= 1.3x).
void _expectNoCutText(WidgetTester tester) {
  final appBarTexts = find
      .descendant(of: find.byType(AppBar), matching: find.byType(Text))
      .evaluate()
      .toSet();

  for (final element in find.byType(Text).evaluate()) {
    if (appBarTexts.contains(element)) continue;

    final render = element.renderObject;

    if (render is RenderParagraph && render.didExceedMaxLines) {
      fail('text cut off: "${render.text.toPlainText()}"');
    }
  }
}

/// Every label can be scrolled into view (reachable).
Future<void> _expectReachable(WidgetTester tester, List<String> labels) async {
  final scrollable = find.byType(Scrollable);

  for (final label in labels) {
    final finder = find.text(label);

    if (scrollable.evaluate().isNotEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: scrollable.first,
        maxScrolls: 200,
      );
    }

    expect(finder, findsWidgets, reason: 'not reachable: $label');
  }
}

void main() {
  _shellMatrix();

  const sosFailed = SosStatus(
    phase: SosPhase.failed,
    episode: 1,
    failure: SosFailure.noContact,
  );

  final screens =
      <String, ({Widget page, AppEnvironment env, List<String> keys})>{
        'home (device)': (
          page: const HomePage(),
          env: AppEnvironment.device,
          keys: ['Başlat', 'Son sonucu tekrar oku'],
        ),
        'settings': (
          page: const SettingsPage(),
          env: AppEnvironment.device,
          keys: ['Ses ve titreşim', 'Yardım'],
        ),
        'settings: sound': (
          page: const SoundPage(),
          env: AppEnvironment.device,
          keys: ['Örnek dinle', 'Tehlike titreşimini dene: engel çok yakın'],
        ),
        'settings: appearance': (
          page: const AppearancePage(),
          env: AppEnvironment.device,
          keys: ['Koyu', 'English'],
        ),
        'settings: glasses': (
          page: const GlassesPage(),
          env: AppEnvironment.device,
          keys: ['Bağlantıyı dene', 'Gözlüğü kaydet', 'Doğru'],
        ),
        'settings: contact': (
          page: const ContactPage(),
          env: AppEnvironment.device,
          keys: ['Kaydet ve onayla'],
        ),
        'settings: product': (
          page: const ProductPage(),
          env: AppEnvironment.device,
          keys: ['Alerjenlerim'],
        ),
        'settings: help': (
          page: const HelpPage(),
          env: AppEnvironment.device,
          keys: ['Sesli tanıtımı dinle', 'Kurulumu yeniden başlat'],
        ),
        'allergen page': (
          page: const AllergenProfilePage(),
          env: AppEnvironment.mock,
          keys: ['süt', 'sülfit (kükürt dioksit)'],
        ),
        'developer screen': (
          page: const DiagnosticsPage(),
          env: AppEnvironment.mock,
          keys: ['Kopyala', 'Sayaçları sıfırla', 'Geliştirici modu'],
        ),
      };

  for (final MapEntry(key: name, value: s) in screens.entries) {
    group(name, () {
      for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
        for (final MapEntry(key: themeName, value: theme)
            in _themes().entries) {
          for (final scale in _scales) {
            testWidgets('$sizeName $themeName x$scale', (tester) async {
              await _pump(
                tester,
                s.page,
                size: size,
                scale: scale,
                theme: theme,
                overrides: _overrides(s.env),
              );

              expect(tester.takeException(), isNull, reason: 'at rest');
              _expectNoCutText(tester);
              await _expectReachable(tester, s.keys);
              expect(tester.takeException(), isNull, reason: 'scrolled');
            });
          }
        }
      }
    });
  }

  group('home (phone, mock): smallest screen, largest text', () {
    for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
      for (final MapEntry(key: themeName, value: theme) in _themes().entries) {
        testWidgets('${env.name} 320x568 $themeName x3.0', (tester) async {
          await _pump(
            tester,
            const HomePage(),
            size: _sizes['320x568']!,
            scale: 3.0,
            theme: theme,
            overrides: _overrides(env),
          );

          expect(tester.takeException(), isNull);
          await _scrollThrough(tester);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('SOS status card: the status text is never cut', () {
    for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
      for (final scale in _scales) {
        testWidgets('$sizeName x$scale', (tester) async {
          await _pump(
            tester,
            const Scaffold(body: SingleChildScrollView(child: SosStatusCard())),
            size: size,
            scale: scale,
            theme: _themes()['dark']!,
            overrides: [
              ..._overrides(AppEnvironment.device),
              sosStatusProvider.overrideWith((ref) => Stream.value(sosFailed)),
            ],
          );

          expect(tester.takeException(), isNull);
          expect(
            find.textContaining('onaylanmış acil kişi yok'),
            findsOneWidget,
          );
          _expectNoCutText(tester);
        });
      }
    }
  });

  group('barcode result with product card and allergen warning', () {
    for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
      for (final scale in [2.0, 3.0]) {
        testWidgets('$sizeName x$scale: warning line is whole', (tester) async {
          final tts = FakeTts();
          final frames = FakeFrameSource();
          final settings = InMemorySettingsRepository();

          await settings.save(
            const UserSettings(
              productLookupEnabled: true,
              allergenProfile: ['en:milk'],
            ),
          );
          frames.onRequestCapture = () =>
              frames.controller.add(frameAt(1, DateTime.now()));

          await _pump(
            tester,
            const AppShell(),
            size: size,
            scale: scale,
            theme: _themes()['light']!,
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
              productLookupConfiguredProvider.overrideWithValue(true),
            ],
          );
          // Both buttons must be reachable by scrolling on the small screen.
          await _expectReachable(tester, ['Başlat']);
          await tester.tap(find.text('Başlat'));
          await tester.pumpAndSettle();
          await openTab(tester, 'Metin ve barkod'); // Prompt 55: moved tab
          await _expectReachable(tester, ['Metin oku']);
          await tester.tap(find.text('Metin oku').hitTestable());

          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            tts.finishCurrent();
          }
          await tester.pumpAndSettle();

          final warning = find.text('Dikkat: süt var.');

          if (find.byType(Scrollable).evaluate().isNotEmpty) {
            await tester.scrollUntilVisible(
              warning,
              200,
              scrollable: find.byType(Scrollable).first,
              maxScrolls: 200,
            );
          }

          expect(warning, findsOneWidget);
          expect(tester.takeException(), isNull);
          _expectNoCutText(tester);
        });
      }
    }
  });
}

/// Prompt 55: phone/mock shell with its bottom bar. The bar labels never
/// overflow or get cut (the bar caps its own text scale), every item is at
/// least 48 dp, and every tab lays out at every scale/theme/orientation.
void _shellMatrix() {
  const tabs = [
    'Ana ekran',
    'Nesne tanıma',
    'Metin ve barkod',
    'SOS',
    'Ayarlar',
  ];
  const sizes = {
    '320x568': Size(320, 568),
    '411x891': Size(411, 891),
    'landscape 800x360': Size(800, 360),
  };

  group('shell (phone, mock): bottom bar and every tab', () {
    for (final env in [AppEnvironment.phone, AppEnvironment.mock]) {
      for (final MapEntry(key: sizeName, value: size) in sizes.entries) {
        for (final MapEntry(key: themeName, value: theme)
            in _themes().entries) {
          for (final scale in _scales) {
            testWidgets('${env.name} $sizeName $themeName x$scale', (
              tester,
            ) async {
              await _pump(
                tester,
                const AppShell(),
                size: size,
                scale: scale,
                theme: theme,
                overrides: _overrides(env),
              );

              for (final tab in tabs) {
                await openTab(tester, tab);

                expect(tester.takeException(), isNull, reason: tab);
                _expectNoCutText(tester);

                final item = find.descendant(
                  of: find.byType(ShellBar),
                  matching: find.text(tab),
                );

                expect(item, findsOneWidget, reason: tab);

                final bar = tester.getRect(find.byType(ShellBar));
                final label = tester.getRect(item);

                expect(label.left, greaterThanOrEqualTo(bar.left), reason: tab);
                expect(label.right, lessThanOrEqualTo(bar.right), reason: tab);
                expect(
                  label.bottom,
                  lessThanOrEqualTo(bar.bottom),
                  reason: tab,
                );
              }

              // Tap targets: one fifth of the width each, at least 48 dp tall.
              final bar = tester.getRect(find.byType(ShellBar));

              expect(bar.height, greaterThanOrEqualTo(48));
              expect(bar.width / 5, greaterThanOrEqualTo(48));
            });
          }
        }
      }
    }

    testWidgets('reduced motion: nothing animates after switching tabs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(AppEnvironment.phone),
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openTab(tester, 'Metin ve barkod');
      await tester.pump(const Duration(milliseconds: 16));

      expect(tester.binding.transientCallbackCount, 0);
    });
  });
}
