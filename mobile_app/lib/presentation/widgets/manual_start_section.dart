import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mode_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../domain/entities/persistence.dart';
import 'big_button.dart';
import 'read_text_section.dart';
import 'search_selector.dart';

/// "Elle başlat" (phone/mock only): the actions the glasses start in the device
/// environment. Object recognition, text/barcode reading and item search.
class ManualStartSection extends ConsumerWidget {
  const ManualStartSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      assistantControllerProvider.select((s) => s.isRunning),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Visual heading only: the first button's label starts with it, so the
        // screen reader does not get one more stop.
        ExcludeSemantics(
          child: Text(
            'Elle başlat',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(height: 12),
        BigButton(
          label: 'Nesne tanı',
          icon: Icons.center_focus_strong,
          semanticsLabel:
              'Elle başlat. Nesne tanı. Kameradaki nesneleri bulur ve sesli söyler.',
          onPressed: running
              ? () => ref
                    .read(recognitionControllerProvider)
                    .recognise(trigger: RecognitionTrigger.ui)
              : null,
        ),
        const SizedBox(height: 16),
        const ReadTextSection(),
        const SizedBox(height: 16),
        const SearchSelector(),
      ],
    );
  }
}
