import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/providers/product_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/capture/capture_frame.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/product_info.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/activity_text.dart';
import '../../domain/services/product_speech.dart';
import '../widgets/dev/last_capture_card.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/phone_actions.dart';
import '../widgets/result_page_parts.dart';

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

/// The result shown on the page: the current reading, else the last recorded
/// text or barcode, else null.
TextReadingState? shownReading(
  TextReadingState reading,
  RecognitionRecord? last,
) {
  if (reading.text.isNotEmpty) return reading;

  if (last == null || last.kind == RecognitionKind.object) return null;

  final text = last.payload['text'];

  return TextReadingState(
    phase: TextReadingPhase.done,
    text: text is String ? text : last.summary,
    kind: last.kind,
    speech: last.summary,
    trigger: last.trigger,
    at: last.at,
  );
}

/// UI-04 "Metin ve barkod" (E3). Top to bottom, also the screen-reader order:
/// back, title, "Okumayı durdur" (only while reading), status, result,
/// actions. Nothing is a live region: the app's own speech reads the result.
/// It stays until the user leaves it. The barcode number is shown because the
/// user scanned it; it is never written to a log.
class TextBarcodePage extends ConsumerWidget {
  const TextBarcodePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(textReadingControllerProvider);
    final last = ref.watch(
      recentActivityControllerProvider.select((s) => s.lastResult),
    );
    final speaking = ref.watch(isReadingTextProvider);
    final pushed = isPushedScreen(context);
    final busy = reading.isBusy;
    // An older result is not shown as the answer to a newer attempt.
    final result = busy || reading.message != null
        ? null
        : shownReading(reading, last);
    final speech = result?.speech ?? result?.text;
    final controller = ref.read(textReadingControllerProvider.notifier);

    final read = ref.watch(phoneActionButtonsProvider)
        ? EyeConButton(
            key: const ValueKey('read'),
            label: result == null && reading.message == null
                ? tr('Metin oku', 'Read text')
                : tr('Yeniden oku', 'Read again from camera'),
            icon: Icons.text_fields,
            kind: result == null
                ? EyeConButtonKind.primary
                : EyeConButtonKind.secondary,
            hint: tr(
              'Gözlükteki çift basışla aynı işi yapar',
              'Does the same as a double press on the glasses',
            ),
            onPressed: busy
                ? () => giveFeedback(
                    context,
                    ref,
                    tr('Okuma sürüyor.', 'Reading is in progress.'),
                  )
                : () => runWhenReady(context, ref, controller.readText),
          )
        : null;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(EyeConSpace.screen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScanLeaveGuard(),
              if (pushed) const ScreenBackButton(),
              ScreenTitle(tr('Metin ve barkod', 'Text and barcode')),
              if (busy || speaking || reading.lookupPending)
                Padding(
                  padding: const EdgeInsets.only(bottom: EyeConSpace.s),
                  child: EyeConButton(
                    label: tr('Okumayı durdur', 'Stop reading'),
                    icon: Icons.stop,
                    onPressed: () {
                      controller.stopReading();

                      if (MediaQuery.accessibleNavigationOf(context)) {
                        announceToScreenReader(
                          context,
                          tr('Okuma durduruldu.', 'Reading stopped.'),
                        );
                      }
                    },
                  ),
                ),
              _status(reading, result),
              if (result != null) ..._result(context, ref, result),
              ActionColumn([
                if (speech != null)
                  EyeConButton(
                    key: const ValueKey('repeat'),
                    label: tr('Tekrar oku', 'Read again'),
                    icon: Icons.replay,
                    kind: EyeConButtonKind.primary,
                    size: EyeConButtonSize.critical,
                    hint: tr('Sesli okur', 'Reads it aloud'),
                    onPressed: () => controller.repeat(speech),
                  ),
                ?read,
                if (pushed) const GoHomeButton(),
              ]),
              // Developer mode only (nothing otherwise): the frames OCR / barcode got.
              const LastCaptureThumbnail(mode: CaptureMode.text),
              const LastCaptureThumbnail(mode: CaptureMode.barcode),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status(TextReadingState reading, TextReadingState? result) {
    if (reading.isBusy) {
      return EyeConStatusCard(title: tr('Okunuyor…', 'Reading…'));
    }

    final message = reading.message;

    if (message != null) {
      return EyeConStatusCard(title: message, tone: EyeConTone.warning);
    }

    if (result == null) {
      return EyeConStatusCard(title: tr('Henüz sonuç yok', 'No result yet'));
    }

    final at = result.at;

    return EyeConStatusCard(
      title: [
        result.kind == RecognitionKind.barcode
            ? tr('Okunan barkod', 'Barcode read')
            : tr('Okunan metin', 'Text read'),
        ?recognitionSource(result.trigger),
        if (at != null) clockText(at),
      ].join(', '),
    );
  }

  List<Widget> _result(
    BuildContext context,
    WidgetRef ref,
    TextReadingState result,
  ) {
    final product = result.product;
    final note = result.kind == RecognitionKind.barcode
        ? _lookupNote(ref, result)
        : null;

    return [
      // The product first: the number itself says little.
      if (product is ProductFound)
        _ResultCard(
          title: tr('Ürün bilgisi', 'Product information'),
          lines: productCardLines(
            product,
            allergenProfile: ref.watch(
              userSettingsControllerProvider.select((s) => s.allergenProfile),
            ),
          ),
        )
      else if (product != null)
        EyeConBanner(
          message:
              '${productSpeech(product)} ${tr('Etiketi kontrol edin.', 'Check the label.')}',
        )
      else if (note != null)
        EyeConBanner(message: note, tone: EyeConTone.neutral),
      _ResultCard(lines: [result.text]),
      for (final n in result.notes) EyeConBanner(message: n),
    ];
  }

  /// Why a product barcode has no product information (yet).
  String? _lookupNote(WidgetRef ref, TextReadingState result) {
    if (result.lookupPending) {
      return tr('Ürün bilgisi aranıyor…', 'Looking up the product…');
    }

    // QR codes and links are not products.
    if (!RegExp(r'^\D*\d{6,14}$').hasMatch(result.text) ||
        result.text.startsWith('QR')) {
      return null;
    }

    if (!ref.watch(productLookupConfiguredProvider)) {
      return tr(
        'Ürün bilgisi sorgusu bu sürümde kullanılamıyor. Etiketi kontrol edin.',
        'Product lookup is not available in this version. Check the label.',
      );
    }

    return ref.watch(
          userSettingsControllerProvider.select((s) => s.productLookupEnabled),
        )
        ? null
        : tr(
            "Ürün bilgisi sorgusu kapalı. Ayarlar'dan açabilirsiniz. "
                'Etiketi kontrol edin.',
            'Product lookup is off. You can turn it on in Settings. Check the '
                'label.',
          );
  }
}

/// A block of result text, one screen-reader stop.
class _ResultCard extends StatelessWidget {
  final String? title;
  final List<String> lines;

  const _ResultCard({required this.lines, this.title});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return Semantics(
      container: true,
      label: [?title, ...lines].join('. '),
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(EyeConSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) Text(title!, style: text.titleLarge),
              for (final line in lines) Text(line, style: text.bodyLarge),
            ],
          ),
        ),
      ),
    );
  }
}
