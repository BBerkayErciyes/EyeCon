import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/domain/entities/app_appearance.dart';
import 'package:mobile_app/presentation/widgets/eyecon_components.dart';

/// Shared components of the redesign (UI step 5): Flutter's four guideline
/// checks in both themes, screen-reader semantics, and no overflow at 3x text.
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    required ThemeData theme,
    double textScale = 1.0,
    Size size = const Size(360, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(EyeConSpace.screen),
              child: child,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget gallery({VoidCallback? onTap}) {
    var appearance = AppAppearance.dark;

    return StatefulBuilder(
      builder: (context, setState) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const EyeConHeading('Ana ekran', screenTitle: true),
          const EyeConStatusCard(
            title: 'Gözlük bağlı',
            lines: ['Pil %72 · Tasarruf modu', 'Engel uyarısı açık'],
            tone: EyeConTone.ok,
            semanticsLabel:
                'Gözlük bağlı. Pil yüzde 72. Tasarruf modu. Engel uyarısı açık.',
          ),
          EyeConBanner(
            message: 'Acil kişi kayıtlı değil. SOS arama yapamaz.',
            actionLabel: 'Ekle',
            onAction: onTap ?? () {},
          ),
          const SizedBox(height: EyeConSpace.betweenTargets),
          EyeConButton(
            label: 'Durdur',
            icon: Icons.stop,
            onPressed: onTap ?? () {},
            kind: EyeConButtonKind.primary,
            size: EyeConButtonSize.critical,
            hint: 'Gözlüğün engel titreşimi çalışmaya devam eder',
          ),
          const SizedBox(height: EyeConSpace.betweenTargets),
          EyeConButton(
            label: 'Nesne tanı',
            icon: Icons.center_focus_strong,
            onPressed: onTap ?? () {},
          ),
          const EyeConHeading('Ayarlar'),
          EyeConNavRow(
            icon: Icons.volume_up,
            title: 'Ses ve titreşim',
            value: 'Hız 1 kat, titreşim açık',
            onTap: onTap ?? () {},
          ),
          AppearancePicker(
            selected: appearance,
            onChanged: (value) => setState(() => appearance = value),
          ),
        ],
      ),
    );
  }

  for (final MapEntry(key: name, value: theme) in {
    'dark': AppThemes.dark,
    'light': AppThemes.light,
  }.entries) {
    testWidgets('$name: Android, iOS, etiket ve kontrast yönergeleri', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await pump(tester, gallery(), theme: theme);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });

    for (final scale in [2.0, 3.0]) {
      testWidgets('$name: ${scale}x yazıda taşma yok (320 dp)', (tester) async {
        await pump(
          tester,
          gallery(),
          theme: theme,
          textScale: scale,
          size: const Size(320, 4000),
        );

        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('başlıklar header, durum kartı tek durak', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, gallery(), theme: AppThemes.dark);

    expect(
      tester.getSemantics(find.text('Ana ekran')),
      matchesSemantics(label: 'Ana ekran', isHeader: true),
    );
    expect(
      find.bySemanticsLabel(
        'Gözlük bağlı. Pil yüzde 72. Tasarruf modu. Engel uyarısı açık.',
      ),
      findsOneWidget,
    );
    // The visible lines are not separate stops.
    expect(find.bySemanticsLabel('Engel uyarısı açık'), findsNothing);
    handle.dispose();
  });

  testWidgets('buton etiketi görünen metin, ipucu ayrı', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, gallery(), theme: AppThemes.dark);

    expect(
      tester.getSemantics(find.bySemanticsLabel('Durdur')),
      matchesSemantics(
        label: 'Durdur',
        hint: 'Gözlüğün engel titreşimi çalışmaya devam eder',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('ayar satırı: başlık ve değer tek düğme', (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;

    await pump(tester, gallery(onTap: () => taps++), theme: AppThemes.dark);

    final row = find.bySemanticsLabel(
      'Ses ve titreşim. Hız 1 kat, titreşim açık',
    );
    expect(row, findsOneWidget);
    expect(
      tester.getSemantics(row),
      matchesSemantics(
        label: 'Ses ve titreşim. Hız 1 kat, titreşim açık',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );

    await tester.tap(row);
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('görünüm seçici: seçili olan işaretli, dokununca değişir', (
    tester,
  ) async {
    await pump(tester, gallery(), theme: AppThemes.dark);

    RadioGroup<AppAppearance> group() =>
        tester.widget(find.byType(RadioGroup<AppAppearance>));

    expect(group().groupValue, AppAppearance.dark);
    await tester.tap(find.text('Açık'));
    await tester.pumpAndSettle();
    expect(group().groupValue, AppAppearance.light);
  });

  testWidgets('uyarı bandı "Uyarı." ile başlar, butonu çalışır', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var taps = 0;

    await pump(tester, gallery(onTap: () => taps++), theme: AppThemes.light);

    expect(
      find.bySemanticsLabel(RegExp(r'^Uyarı\. Acil kişi kayıtlı değil')),
      findsOneWidget,
    );
    await tester.tap(find.text('Ekle'));
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('hareket azaltma açıkken sayfa geçişi animasyonsuz', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemes.dark,
        navigatorKey: navigator,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: Text('Bir')),
      ),
    );

    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('İki')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    // The new page is fully visible on the first frames: no fade or zoom
    // wrapper sits between the route and its page.
    final page = find.text('İki');
    expect(page, findsOneWidget);
    expect(
      find.ancestor(of: page, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(tester.getTopLeft(page).dx, 0);
  });
}
