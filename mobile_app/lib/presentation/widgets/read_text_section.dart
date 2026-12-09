import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/services/product_speech.dart';
import '../../domain/entities/persistence.dart';
import 'big_button.dart';

/// Büyük "Metin Oku" düğmesi ve okunan metnin gösterildiği kart.
/// Kamera yalnızca asistan çalışırken açık olduğundan düğme o zaman etkindir.
class ReadTextSection extends ConsumerWidget {
  /// False on the UI-04 screen, which shows the result card itself.
  final bool showResult;

  const ReadTextSection({super.key, this.showResult = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      assistantControllerProvider.select((state) => state.isRunning),
    );
    // Created with the section so no 'ocr:' announcement start is missed.
    ref.watch(textReadingSpeechProvider);

    final reading = ref.watch(textReadingControllerProvider);
    final enabled = running && !reading.isBusy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BigButton(
          label: reading.isBusy ? 'Okunuyor…' : 'Metin Oku',
          icon: Icons.text_fields,
          semanticsLabel: reading.isBusy
              ? 'Metin okunuyor, lütfen bekleyin.'
              : !running
              ? 'Metin oku. Önce asistanı başlatın.'
              : 'Metin oku. Ürünün barkodunu kameraya tutun. Ürün bilgisi bulunamazsa içindekiler yazısı okunur.',
          onPressed: enabled
              ? ref.read(textReadingControllerProvider.notifier).readText
              : null,
        ),
        if (showResult && (reading.text.isNotEmpty || reading.message != null))
          ReadingResultCard(state: reading),
      ],
    );
  }
}

/// The controller's "nothing found" message (also spoken by the TTS). Text is
/// tried first and the barcode on the same frame, so this means both failed.
const String _notFoundMessage = 'Metin bulunamadı.';

/// Result card shared by the home reading section and the UI-04 screen.
class ReadingResultCard extends ConsumerWidget {
  final TextReadingState state;

  const ReadingResultCard({super.key, required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speaking = ref.watch(isReadingTextProvider);
    final progress = ref.watch(readingProgressProvider);
    final failed = state.phase == TextReadingPhase.failed;
    final body = state.text.isNotEmpty ? state.text : state.message ?? '';
    final title = state.text.isEmpty
        ? 'Metin okuma'
        : state.kind == RecognitionKind.barcode
        ? 'Okunan barkod'
        : 'Okunan metin';

    return Card(
      margin: const EdgeInsets.only(top: 12),
      color: failed ? Theme.of(context).colorScheme.errorContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The screen reader hears only this short title as the end
            // announcement. The text itself is read aloud by the app's TTS;
            // reading it again here would talk over it. It stays focusable.
            Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(body, style: Theme.of(context).textTheme.bodyLarge),
            // Flow messages (what the glasses also say): a barcode is shown and
            // the app asks for the ingredients, and so on. One screen-reader
            // stop each, NOT a live region: the TTS is the only voice.
            if (state.text.isNotEmpty && state.message != null)
              NoticeLine(text: state.message!),
            if (state.allergenNote != null)
              NoticeLine(text: state.allergenNote!, strong: true),
            if (state.product != null)
              _ProductBlock(
                lines: productCardLines(
                  state.product!,
                  allergenProfile: ref.watch(
                    userSettingsControllerProvider.select(
                      (s) => s.allergenProfile,
                    ),
                  ),
                ),
              ),
            // Visual only: ratio of characters spoken (no durations). The
            // screen reader keeps just the existing start/end announcements.
            if (speaking && state.text.isNotEmpty)
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(value: progress, minHeight: 6),
                ),
              ),
            if (state.text.isEmpty && state.message == _notFoundMessage)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Barkod görünmüyor.',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Product info under the barcode: ONE screen-reader stop whose label is all the
/// lines; the visible lines are excluded so nothing is read twice.
class _ProductBlock extends StatelessWidget {
  final List<String> lines;

  const _ProductBlock({required this.lines});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        label: 'Ürün bilgisi. ${lines.join('. ')}',
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < lines.length; i++)
                Text(
                  lines[i],
                  style: i == lines.length - 1
                      ? theme.bodyMedium
                      : theme.bodyLarge,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One message line of the reading flow. A single screen-reader stop whose label
/// is the text (Turkish); the visible text is excluded so nothing is read twice,
/// and it is not a live region (the TTS already speaks it).
class NoticeLine extends StatelessWidget {
  final String text;

  /// The allergen result: bold, so it stands out on its own line.
  final bool strong;

  const NoticeLine({super.key, required this.text, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        label: text,
        child: ExcludeSemantics(
          child: Text(
            text,
            style: strong
                ? style?.copyWith(fontWeight: FontWeight.bold)
                : style,
          ),
        ),
      ),
    );
  }
}
