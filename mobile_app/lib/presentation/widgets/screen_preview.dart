import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/mode_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/sos/sos_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../pages/object_recognition_page.dart';
import '../pages/sos_page.dart';
import '../pages/text_barcode_page.dart';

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
  summary: 'Görüntüde: sandalye.',
  payload: {
    'detections': [
      {'class': 'chair', 'confidence': 0.92},
    ],
  },
  tofLeftMm: 1500,
);

RecognitionRecord _sampleRead(RecognitionKind kind) => RecognitionRecord(
  at: _sampleTime,
  kind: kind,
  trigger: RecognitionTrigger.buttonDouble,
  summary: 'örnek',
);

/// Sample-data provider overrides shared by the developer "Ekran önizleme"
/// section and the phone Home "Ekranlar" section (one implementation).
List<Override> sosPreviewOverrides() => [
  sosStatusProvider.overrideWith(
    (ref) => Stream<SosStatus>.value(
      const SosStatus(
        phase: SosPhase.calling,
        episode: 1,
        contactName: 'Örnek Kişi',
      ),
    ),
  ),
];

List<Override> objectsPreviewOverrides() => [
  recentActivityControllerProvider.overrideWith(
    () => _PreviewActivity(ActivityState(lastResult: _sampleObjects)),
  ),
  recognitionBusyProvider.overrideWith((ref) => const Stream<bool>.empty()),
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
const TextReadingState sampleTextReading = TextReadingState(
  phase: TextReadingPhase.done,
  text: 'Sütlü çikolata. İçindekiler: şeker, süt tozu, kakao.',
  kind: RecognitionKind.text,
);

/// Pushes [page] in a nested provider scope with [overrides], under a
/// "ÖNİZLEME" band ([label]) and a close button. It never touches the
/// navigation coordinator, so no coordinator state changes.
void openScreenPreview(
  BuildContext context,
  Widget page,
  List<Override> overrides, {
  String label = 'ÖNİZLEME · örnek veri',
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ProviderScope(
        overrides: overrides,
        child: _PreviewFrame(label: label, child: page),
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
          'Nesne tanıma (UI-03)',
          () => _open(
            context,
            const ObjectRecognitionPage(),
            objectsPreviewOverrides(),
          ),
        ),
        button(
          'Metin ve barkod (UI-04): örnek metin',
          () => _open(
            context,
            const TextBarcodePage(),
            _text(sampleTextReading, RecognitionKind.text),
          ),
        ),
        button(
          'Metin ve barkod (UI-04): barkod bulundu',
          () => _open(
            context,
            const TextBarcodePage(),
            _text(
              const TextReadingState(
                phase: TextReadingPhase.done,
                text: '0000000000000',
                kind: RecognitionKind.barcode,
              ),
              RecognitionKind.barcode,
            ),
          ),
        ),
        button(
          'Metin ve barkod (UI-04): barkod yok',
          () => _open(
            context,
            const TextBarcodePage(),
            _text(
              const TextReadingState(
                phase: TextReadingPhase.failed,
                message: 'Metin bulunamadı.',
              ),
              RecognitionKind.text,
            ),
          ),
        ),
      ],
    );
  }
}

/// "ÖNİZLEME" label and a close button over the real screen. Unlike the real
/// SOS flow, the preview closes with the back key.
class _PreviewFrame extends StatelessWidget {
  final Widget child;
  final String label;

  const _PreviewFrame({required this.child, required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Stack(
      children: [
        child,
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Material(
              color: scheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 56),
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Kapat'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
