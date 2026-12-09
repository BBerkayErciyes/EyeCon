import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/scan_guidance.dart';
import 'package:mobile_app/presentation/widgets/read_text_section.dart';

import '../support/test_container.dart';

/// The messages of the barcode/ingredients flow are on screen (the TTS speaks
/// them too). Each is ONE Turkish semantics stop and NOT a live region: the
/// TTS is the single audio channel, TalkBack must not read them a second time.
void main() {
  Future<void> show(WidgetTester tester, TextReadingState state) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: fakeTtsOverrides(),
        child: MaterialApp(
          home: Scaffold(body: ReadingResultCard(state: state)),
        ),
      ),
    );
  }

  Iterable<SemanticsNode> labelled(String label) => find.semantics
      .byPredicate((n) => n.getSemanticsData().label == label)
      .evaluate();

  bool isLive(SemanticsNode n) =>
      n.getSemanticsData().flagsCollection.isLiveRegion;

  testWidgets('barcode shown + ingredients prompt + allergen result', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    const note =
        'Dikkat: metinde süt geçiyor. Okuma hatası olabilir; etiketi kontrol edin.';

    await show(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        text: 'Barkod: 8690000000001',
        kind: RecognitionKind.barcode,
        message: TextReadingController.ingredientsPromptUnavailable,
        allergenNote: note,
      ),
    );

    for (final line in [
      TextReadingController.ingredientsPromptUnavailable,
      note,
    ]) {
      expect(find.text(line), findsOneWidget, reason: 'visible: $line');

      final nodes = labelled(line);

      expect(nodes, hasLength(1), reason: 'one stop: $line');
      expect(nodes.any(isLive), isFalse, reason: 'no live region: $line');
    }

    handle.dispose();
  });

  testWidgets('"Barkod bulunamadı..." is shown, without a live region', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await show(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        message: kScanNotFoundSpeech,
      ),
    );

    expect(find.text(kScanNotFoundSpeech), findsOneWidget);
    expect(
      find.semantics
          .byPredicate(
            (n) =>
                isLive(n) && n.getSemanticsData().label.contains('bulunamadı'),
          )
          .evaluate(),
      isEmpty,
    );

    handle.dispose();
  });

  testWidgets('nothing extra is drawn when there is no message or note', (
    tester,
  ) async {
    await show(
      tester,
      const TextReadingState(
        phase: TextReadingPhase.done,
        text: 'Barkod: 1',
        kind: RecognitionKind.barcode,
      ),
    );

    expect(find.byType(NoticeLine), findsNothing);
  });
}
