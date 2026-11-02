import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../application/text/text_reading_controller.dart';
import 'big_button.dart';

/// Büyük "Metin Oku" düğmesi ve okunan metnin gösterildiği kart.
/// Kamera yalnızca asistan çalışırken açık olduğundan düğme o zaman etkindir.
class ReadTextSection extends ConsumerWidget {
  const ReadTextSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      assistantControllerProvider.select((state) => state.isRunning),
    );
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
              : 'Metin oku. Kamerayı bir yazıya tutun, yazıyı sesli okur. Yazı yoksa barkod veya QR kodu okur.',
          onPressed: enabled
              ? ref.read(textReadingControllerProvider.notifier).readText
              : null,
        ),
        if (reading.text.isNotEmpty || reading.message != null)
          _ResultCard(state: reading),
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  final TextReadingState state;

  const _ResultCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final failed = state.phase == TextReadingPhase.failed;
    final body = state.text.isNotEmpty ? state.text : state.message ?? '';

    return Card(
      margin: const EdgeInsets.only(top: 12),
      color: failed ? Theme.of(context).colorScheme.errorContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                state.text.isNotEmpty ? 'Okunan metin' : 'Metin okuma',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              SelectableText(
                body,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
