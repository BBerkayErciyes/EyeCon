import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/activity/recent_activity_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../pages/object_recognition_page.dart';
import '../pages/sos_page.dart';
import '../pages/text_barcode_page.dart';
import 'screen_preview.dart';

/// "Ekranlar" (phone/mock only): opens the three full screens by hand so they
/// are visible without glasses. Nothing here goes through the navigation
/// coordinator and nothing real is started.
///
/// * Nesne tanıma / Metin ve barkod: the last real result when there is one,
///   otherwise sample data under an "ÖNİZLEME · örnek veri" band.
/// * SOS: always a preview (no call, no acknowledgement, no wake lock, no log).
class ScreensSection extends ConsumerWidget {
  const ScreensSection({super.key});

  static const String sosLabel = 'ÖNİZLEME · gerçek arama yapılmaz';

  void _objects(BuildContext context, WidgetRef ref) {
    final last = ref.read(recentActivityControllerProvider).lastResult;

    if (last?.kind == RecognitionKind.object) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const ObjectRecognitionPage()),
      );

      return;
    }

    openScreenPreview(
      context,
      const ObjectRecognitionPage(),
      objectsPreviewOverrides(),
    );
  }

  void _text(BuildContext context, WidgetRef ref) {
    final reading = ref.read(textReadingControllerProvider);
    final last = ref.read(recentActivityControllerProvider).lastResult;
    final lastIsText =
        last != null &&
        (last.kind == RecognitionKind.text ||
            last.kind == RecognitionKind.barcode);

    // A real reading in the controller, or a real last result, is shown as is.
    if (reading.text.isNotEmpty || reading.message != null) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const TextBarcodePage()));

      return;
    }

    if (lastIsText) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ProviderScope(
            overrides: textPreviewOverrides(
              TextReadingState(
                phase: TextReadingPhase.done,
                text: last.summary,
                kind: last.kind,
              ),
              last.kind,
            ),
            child: const TextBarcodePage(),
          ),
        ),
      );

      return;
    }

    openScreenPreview(
      context,
      const TextBarcodePage(),
      textPreviewOverrides(sampleTextReading, RecognitionKind.text),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget button(String label, IconData icon, VoidCallback tap) {
      return SizedBox(
        height: 64,
        child: FilledButton.tonalIcon(
          onPressed: tap,
          icon: Icon(icon),
          label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
        ),
      );
    }

    // Sighted inspection aid: the section is kept out of the screen-reader tree
    // so Home stays within its stop limit (<= 11). The same actions are reachable
    // by screen reader through "Elle başlat", which opens these screens itself.
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Ekranlar',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          button(
            'Nesne tanıma',
            Icons.center_focus_strong,
            () => _objects(context, ref),
          ),
          const SizedBox(height: 8),
          button(
            'Metin ve barkod',
            Icons.qr_code_scanner,
            () => _text(context, ref),
          ),
          const SizedBox(height: 8),
          button(
            'SOS',
            Icons.sos,
            () => openScreenPreview(
              context,
              const SosPage(),
              sosPreviewOverrides(),
              label: sosLabel,
            ),
          ),
        ],
      ),
    );
  }
}
