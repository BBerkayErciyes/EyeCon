import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/mode_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/sos/sos_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/product_info.dart';
import '../pages/object_recognition_page.dart';
import '../pages/sos_page.dart';
import '../pages/text_barcode_page.dart';
import '../../domain/localization/app_language.dart';

class _PreviewText extends TextReadingController {
  final TextReadingState initial;

  _PreviewText(this.initial);

  @override
  TextReadingState build() => initial;
}

class _PreviewActivity extends RecentActivityController {
  final ActivityState initial;

  _PreviewActivity(this.initial);

  @override
  ActivityState build() => initial;
}

/// Fixed sample data. Visual only: the previews override just the providers the
/// screens READ, inside a nested scope. They never read [SosController], the
/// emergency call port, the event log or the navigation coordinator, so nothing
/// is called, acknowledged, logged or navigated for real.
final DateTime _sampleTime = DateTime(2026, 11, 9, 14, 5);

final RecognitionRecord _sampleObjects = RecognitionRecord(
  at: _sampleTime,
  kind: RecognitionKind.object,
  trigger: RecognitionTrigger.buttonSingle,
  summary: tr('Solda sandalye, 1,5 metre.', 'Chair on the left, 1.5 meters.'),
  payload: {
    'objects': [
      {
        'class': 'chair',
        'confidence': 0.92,
        'direction': 'left',
        'distanceMm': 1500,
      },
    ],
  },
  tofLeftMm: 1500,
);

RecognitionRecord _sampleRead(RecognitionKind kind) => RecognitionRecord(
  at: _sampleTime,
  kind: kind,
  trigger: RecognitionTrigger.buttonDouble,
  summary: tr('örnek', 'sample'),
);

/// Sample-data provider overrides shared by the developer "Ekran önizleme"
/// section and the phone Home "Ekranlar" section (one implementation).
List<Override> sosPreviewOverrides() => [
  sosStatusProvider.overrideWith(
    (ref) => Stream<SosStatus>.value(
      SosStatus(
        phase: SosPhase.calling,
        episode: 1,
        contactName: tr('Örnek Kişi', 'Sample Person'),
      ),
    ),
  ),
];

List<Override> objectsPreviewOverrides() => [
  recentActivityControllerProvider.overrideWith(
    () => _PreviewActivity(ActivityState(lastResult: _sampleObjects)),
  ),
  recognitionBusyProvider.overrideWith((ref) => const Stream<bool>.empty()),
  recognitionFailureProvider.overrideWithValue(null),
];

List<Override> textPreviewOverrides(
  TextReadingState state,
  RecognitionKind kind,
) => [
  textReadingControllerProvider.overrideWith(() => _PreviewText(state)),
  recentActivityControllerProvider.overrideWith(
    () => _PreviewActivity(ActivityState(lastResult: _sampleRead(kind))),
  ),
];

/// Sample text reading used when there is no real reading to show.
TextReadingState get sampleTextReading => TextReadingState(
  phase: TextReadingPhase.done,
  text: tr(
    'Sütlü çikolata. İçindekiler: şeker, süt tozu, kakao.',
    'Milk chocolate. Ingredients: sugar, milk powder, cocoa.',
  ),
  kind: RecognitionKind.text,
  trigger: RecognitionTrigger.buttonDouble,
  at: DateTime.now(),
);

/// Pushes [page] in a nested provider scope with [overrides], under a
/// "ÖNİZLEME" band ([label]) and a close button. It never touches the
/// navigation coordinator, so no coordinator state changes.
void openScreenPreview(
  BuildContext context,
  Widget page,
  List<Override> overrides, {
  String? label,
}) {
  final band = label ?? tr('ÖNİZLEME · örnek veri', 'PREVIEW · sample data');

  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ProviderScope(
        overrides: overrides,
        child: PreviewFrame(label: band, child: page),
      ),
    ),
  );
}

/// Developer "Ekran önizleme" section (UI-02..UI-04 with sample data).
class ScreenPreviewSection extends StatelessWidget {
  const ScreenPreviewSection({super.key});

  void _open(BuildContext context, Widget page, List<Override> overrides) =>
      openScreenPreview(context, page, overrides);

  List<Override> _text(TextReadingState state, RecognitionKind kind) =>
      textPreviewOverrides(state, kind);

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(56),
    );

    Widget button(String label, VoidCallback onPressed) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton(
        style: style,
        onPressed: onPressed,
        child: Text(label),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        button(
          'SOS (UI-02)',
          () => _open(context, const SosPage(), sosPreviewOverrides()),
        ),
        button(
          tr('Nesne tanıma (UI-03)', 'Object recognition (UI-03)'),
          () => _open(
            context,
            const ObjectRecognitionPage(),
            objectsPreviewOverrides(),
          ),
        ),
        button(
          tr(
            'Metin ve barkod (UI-04): örnek metin',
            'Text and barcode (UI-04): sample text',
          ),
          () => _open(
            context,
            const TextBarcodePage(),
            _text(sampleTextReading, RecognitionKind.text),
          ),
        ),
        button(
          tr(
            'Metin ve barkod (UI-04): barkod bulundu',
            'Text and barcode (UI-04): barcode found',
          ),
          () => _open(
            context,
            const TextBarcodePage(),
            _text(
              TextReadingState(
                phase: TextReadingPhase.done,
                text: tr('Barkod: 0000000000000', 'Barcode: 0000000000000'),
                kind: RecognitionKind.barcode,
                product: ProductFound(
                  barcode: '0000000000000',
                  name: tr('Örnek çikolata', 'Sample chocolate'),
                  allergenTags: const ['en:milk'],
                ),
                trigger: RecognitionTrigger.buttonDouble,
                at: DateTime.now(),
              ),
              RecognitionKind.barcode,
            ),
          ),
        ),
        button(
          tr(
            'Metin ve barkod (UI-04): barkod yok',
            'Text and barcode (UI-04): no barcode',
          ),
          () => _open(
            context,
            const TextBarcodePage(),
            _text(
              TextReadingState(
                phase: TextReadingPhase.failed,
                message: tr('Metin bulunamadı.', 'No text found.'),
              ),
              RecognitionKind.text,
            ),
          ),
        ),
      ],
    );
  }
}

/// "ÖNİZLEME" band under the real screen, with an optional close button.
/// Unlike the real SOS flow, a pushed preview closes with the back key.
class PreviewFrame extends StatelessWidget {
  final Widget child;
  final String label;

  /// False when the preview is a tab (nothing to close).
  final bool showClose;

  const PreviewFrame({
    super.key,
    required this.child,
    required this.label,
    this.showClose = true,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Expanded(child: child),
        Material(
          color: scheme.secondaryContainer,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    // The band is a label, not content: its text scale is capped
                    // so it never squeezes the screen above it on a small phone.
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.5,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                  ),
                  if (showClose)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 56),
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: Text(tr('Kapat', 'Close')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
