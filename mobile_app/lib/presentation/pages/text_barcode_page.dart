import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/speech_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/services/activity_text.dart';
import '../../app/app_environment.dart';
import '../widgets/activity_cards.dart';
import '../widgets/analysis_card.dart';
import '../widgets/read_text_section.dart';
import '../../domain/localization/app_language.dart';

/// Pure: the status line under the title (null = nothing to say yet).
String? textBarcodeStatus(TextReadingState state) {
  if (state.isBusy) return tr('Okunuyor…', 'Reading…');

  if (state.phase == TextReadingPhase.done && state.text.isNotEmpty) {
    return state.kind == RecognitionKind.barcode
        ? tr('Barkod bulundu', 'Barcode found')
        : tr('Basılı metin bulundu', 'Printed text found');
  }

  return null;
}

/// Invisible: when the screen is left, a guided barcode scan still running
/// stops (no camera work, no speech after the user is gone). A finished reading
/// is not affected.
class ScanLeaveGuard extends ConsumerStatefulWidget {
  const ScanLeaveGuard({super.key});

  @override
  ConsumerState<ScanLeaveGuard> createState() => _ScanLeaveGuardState();
}

class _ScanLeaveGuardState extends ConsumerState<ScanLeaveGuard> {
  late final TextReadingController _controller;

  @override
  void initState() {
    super.initState();
    // Taken now: `ref` cannot be used once the widget is disposed.
    _controller = ref.read(textReadingControllerProvider.notifier);
  }

  @override
  void dispose() {
    _controller.cancelScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// UI-04 "Metin ve barkod": shown by the navigation coordinator while a text or
/// barcode reading runs and for a short hold afterwards. The text, product
/// result and "no barcode in view" line come from [ReadingResultCard] (the
/// existing barcode-first flow). The barcode number is shown here because the
/// user scanned it; it is never written to a log.
///
/// Reading progress is the share of characters spoken (no durations exist), so
/// no "0:04 / 0:09" time is invented; it is visual only (no live region).
class TextBarcodePage extends ConsumerWidget {
  const TextBarcodePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(textReadingControllerProvider);
    final last = ref.watch(
      recentActivityControllerProvider.select((s) => s.lastResult),
    );
    final speaking = ref.watch(isReadingTextProvider);
    final progress = ref.watch(readingProgressProvider);
    final status = textBarcodeStatus(reading);
    final theme = Theme.of(context).textTheme;
    final isDevice = ref.watch(appEnvironmentProvider) == AppEnvironment.device;
    // Replay: what the page shows, else the last recorded text/barcode result.
    final replayText = reading.text.isNotEmpty
        ? reading.text
        : last != null &&
              (last.kind == RecognitionKind.text ||
                  last.kind == RecognitionKind.barcode)
        ? last.summary
        : null;
    final source =
        last != null &&
            (last.kind == RecognitionKind.text ||
                last.kind == RecognitionKind.barcode)
        ? recognitionSourceLabel(last.trigger)
        : null;

    return Scaffold(
      appBar: AppBar(title: Text(tr('Metin ve barkod', 'Text and barcode'))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScanLeaveGuard(),
              // Phone/mock: start the reading here. On the device environment it
              // starts from the glasses.
              if (!isDevice) ...[
                const StartAssistantButton(),
                const ReadTextSection(showResult: false),
                const SizedBox(height: 12),
              ],
              if (source != null)
                Semantics(
                  container: true,
                  label: source,
                  child: ExcludeSemantics(child: Chip(label: Text(source))),
                ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    label: status,
                    child: ExcludeSemantics(
                      child: Text(status, style: theme.titleLarge),
                    ),
                  ),
                ),
              if (reading.text.isNotEmpty || reading.message != null)
                ReadingResultCard(state: reading)
              else if (!reading.isBusy)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    tr('Henüz okuma yok.', 'Nothing read yet.'),
                    style: theme.bodyLarge,
                  ),
                ),
              if (!isDevice &&
                  reading.text.isEmpty &&
                  reading.message == null &&
                  !reading.isBusy)
                Text(
                  tr(
                    "Asistanı başlatıp Metin oku'ya basın.",
                    'Start the assistant, then press Read text.',
                  ),
                  style: theme.bodyLarge,
                ),
              if (speaking && reading.text.isNotEmpty)
                ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      tr(
                        'Sesli okunuyor · %${(progress * 100).round()}',
                        'Reading aloud · ${(progress * 100).round()}%',
                      ),
                      style: theme.bodyLarge,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              ReplayButton(text: replayText),
              const SizedBox(height: 16),
              const AnalysisCard(),
            ],
          ),
        ),
      ),
    );
  }
}
