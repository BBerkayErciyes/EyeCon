import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/app_theme.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/product_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/entities/product_info.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';

import '../fakes/fakes.dart';

class _Reading extends TextReadingController {
  final TextReadingState initial;
  int stops = 0;

  _Reading(this.initial);

  @override
  TextReadingState build() => initial;

  @override
  void stopReading() {
    stops++;
    super.stopReading();
  }
}

class _Activity extends RecentActivityController {
  final ActivityState initial;

  _Activity(this.initial);

  @override
  ActivityState build() => initial;
}

final _at = DateTime(2026, 11, 9, 14, 6);

final _text = TextReadingState(
  phase: TextReadingPhase.done,
  text: 'Sütlü çikolata',
  kind: RecognitionKind.text,
  notes: const ['Okunan son kullanma tarihi 5 Mart 2027.'],
  speech: 'Sütlü çikolata Okunan son kullanma tarihi 5 Mart 2027.',
  trigger: RecognitionTrigger.buttonDouble,
  at: _at,
);

TextReadingState _barcode({
  ProductInfoResult? product,
  bool pending = false,
  String text = 'Barkod: 8690000000011',
}) => TextReadingState(
  phase: TextReadingPhase.done,
  text: text,
  kind: RecognitionKind.barcode,
  product: product,
  lookupPending: pending,
  speech: 'Ürün: Çikolata.',
  trigger: RecognitionTrigger.ui,
  at: _at,
);

const _product = ProductFound(
  barcode: '8690000000011',
  name: 'Çikolata',
  brand: 'Marka',
  allergenTags: ['en:milk'],
);

/// E3 Metin ve barkod.
void main() {
  late FakeTts tts;
  late _Reading reading;

  setUp(() => tts = FakeTts());

  Future<void> pump(
    WidgetTester tester,
    TextReadingState state, {
    RecognitionRecord? last,
    bool pushed = true,
    bool configured = true,
    ThemeData? theme,
    Size size = const Size(411, 891),
    double scale = 1,
  }) async {
    final key = GlobalKey<NavigatorState>();

    reading = _Reading(state);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          ttsProvider.overrideWithValue(tts),
          metricsLogProvider.overrideWithValue((_) {}),
          productLookupConfiguredProvider.overrideWithValue(configured),
          textReadingControllerProvider.overrideWith(() => reading),
          recentActivityControllerProvider.overrideWith(
            () => _Activity(ActivityState(lastResult: last)),
          ),
        ],
        child: MaterialApp(
          navigatorKey: key,
          theme: theme ?? AppThemes.dark,
          home: pushed
              ? const Scaffold(body: Text('ana'))
              : const TextBarcodePage(),
        ),
      ),
    );

    if (pushed) {
      unawaited(
        key.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const TextBarcodePage()),
        ),
      );
    }
    await tester.pumpAndSettle();
  }

  List<String> order(WidgetTester tester) => [
    for (final node in tester.semantics.simulatedAccessibilityTraversal())
      if (node.getSemanticsData().label case final label when label.isNotEmpty)
        label,
  ];

  testWidgets('reading order: text', (tester) async {
    final handle = tester.ensureSemantics();

    await pump(tester, _text);

    expect(order(tester), [
      'Geri, Ana ekran',
      'Metin ve barkod',
      'Okunan metin, gözlükten, 14:06',
      'Sütlü çikolata',
      'Uyarı. Okunan son kullanma tarihi 5 Mart 2027.',
      'Tekrar oku',
      'Yeniden oku',
      'Ana ekrana dön',
    ]);
    expect(
      find.semantics.byPredicate(
        (n) => n.getSemanticsData().flagsCollection.isLiveRegion,
      ),
      findsNothing,
    );

    handle.dispose();
  });

  testWidgets('reading order: product, one stop, label warning inside', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(tester, _barcode(product: _product));

    expect(order(tester), [
      'Geri, Ana ekran',
      'Metin ve barkod',
      'Okunan barkod, telefondan, 14:06',
      'Ürün bilgisi. Çikolata. Marka: Marka. Alerjen: süt. '
          'Veri topluluk kaynaklıdır; etiketi kontrol edin.',
      'Barkod: 8690000000011',
      'Tekrar oku',
      'Yeniden oku',
      'Ana ekrana dön',
    ]);

    handle.dispose();
  });

  for (final (product, message) in const [
    (
      ProductNetworkUnavailable(),
      'İnternet yok, ürün bilgisi alınamadı. Etiketi kontrol edin.',
    ),
    (ProductNotFound(), 'Ürün veritabanında yok. Etiketi kontrol edin.'),
  ]) {
    testWidgets('no product: $message', (tester) async {
      await pump(tester, _barcode(product: product));

      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('lookup running, off, not configured', (tester) async {
    await pump(tester, _barcode(pending: true));
    expect(find.text('Ürün bilgisi aranıyor…'), findsOneWidget);
    expect(find.text('Okumayı durdur'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, _barcode());
    expect(find.textContaining('Ürün bilgisi sorgusu kapalı'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, _barcode(), configured: false);
    expect(find.textContaining('bu sürümde kullanılamıyor'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, _barcode(text: 'QR kod: 12345678'));
    expect(find.textContaining('Ürün bilgisi'), findsNothing);
  });

  testWidgets('no data: read is the first action', (tester) async {
    await pump(tester, const TextReadingState());

    expect(find.text('Henüz sonuç yok'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Metin oku'), findsOneWidget);
    expect(find.text('Tekrar oku'), findsNothing);
  });

  testWidgets('after a restart the last recorded reading is shown', (
    tester,
  ) async {
    await pump(
      tester,
      const TextReadingState(),
      last: RecognitionRecord(
        at: _at,
        kind: RecognitionKind.text,
        trigger: RecognitionTrigger.ui,
        summary: 'özet',
        payload: const {'text': 'tam metin'},
      ),
    );

    expect(find.text('Okunan metin, telefondan, 14:06'), findsOneWidget);
    expect(find.text('tam metin'), findsOneWidget);

    await tester.tap(find.text('Tekrar oku'));
    await tester.pump();

    expect(tts.spoken, ['Tekrar: özet']);
  });

  testWidgets('a failed attempt hides the old result', (tester) async {
    await pump(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.failed,
        message: 'Görüntü alınamadı. Tekrar deneyin.',
      ),
      last: RecognitionRecord(
        at: _at,
        kind: RecognitionKind.text,
        trigger: RecognitionTrigger.ui,
        summary: 'özet',
      ),
    );

    expect(find.text('Görüntü alınamadı. Tekrar deneyin.'), findsOneWidget);
    expect(find.text('özet'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Yeniden oku'), findsOneWidget);
  });

  testWidgets('busy: can be stopped; reading again says it is running', (
    tester,
  ) async {
    await pump(
      tester,
      const TextReadingState(phase: TextReadingPhase.recognizing),
    );

    expect(find.text('Okunuyor…'), findsOneWidget);

    await tester.tap(find.text('Metin oku'));
    await tester.pump();
    expect(tts.spoken, ['Okuma sürüyor.']);

    await tester.tap(find.text('Okumayı durdur'));
    await tester.pump();
    expect(reading.stops, 1);
  });

  testWidgets('"Okumayı durdur" only while reading aloud, and it cuts it', (
    tester,
  ) async {
    await pump(tester, _text);
    expect(find.text('Okumayı durdur'), findsNothing);

    await tester.tap(find.text('Tekrar oku'));
    await tester.pump();
    tts.eventsController.add(const TtsEvent(TtsEventKind.started));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Okumayı durdur'));
    await tester.pump();
    expect(tts.stopCount, 1);

    tts.eventsController.add(const TtsEvent(TtsEventKind.finished, 1));
    await tester.pump();
    await tester.pump();
    expect(find.text('Okumayı durdur'), findsNothing);
    expect(find.text('Sütlü çikolata'), findsOneWidget, reason: 'stays');
  });

  for (final label in ['Geri', 'Ana ekrana dön']) {
    testWidgets('"$label" goes home', (tester) async {
      await pump(tester, _text);
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      expect(find.byType(TextBarcodePage), findsNothing);
    });
  }

  testWidgets('phone tab: no back buttons', (tester) async {
    await pump(tester, _text, pushed: false);

    expect(find.text('Geri'), findsNothing);
    expect(find.text('Ana ekrana dön'), findsNothing);
  });

  for (final (name, theme) in [
    ('dark', AppThemes.dark),
    ('light', AppThemes.light),
  ]) {
    for (final (what, state) in [
      ('text', _text),
      ('product', _barcode(product: _product)),
      ('no internet', _barcode(product: const ProductNetworkUnavailable())),
      ('busy', const TextReadingState(phase: TextReadingPhase.capturing)),
    ]) {
      testWidgets('$name, $what: accessibility guidelines', (tester) async {
        final handle = tester.ensureSemantics();

        await pump(tester, state, theme: theme);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        handle.dispose();
      });
    }

    for (final scale in [2.0, 3.0]) {
      testWidgets('$name x$scale on 320x568: nothing overflows', (
        tester,
      ) async {
        await pump(
          tester,
          _barcode(product: _product, pending: true),
          theme: theme,
          size: const Size(320, 568),
          scale: scale,
        );

        expect(tester.takeException(), isNull);
      });
    }
  }
}
