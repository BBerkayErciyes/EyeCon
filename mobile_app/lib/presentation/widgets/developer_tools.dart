import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/vision_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/bench/benchmark_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/model_profile.dart';

/// Geliştirici araçları: model profili (fast/balanced), kamera çözünürlüğü ve
/// `[BENCH]` ölçümleri. Asistan çalışırken (model/kamera meşgul) kapalıdır.
class DeveloperTools extends ConsumerWidget {
  const DeveloperTools({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(userSettingsControllerProvider);
    final policy = ref.watch(detectionPolicyProvider);
    final bench = ref.watch(benchmarkControllerProvider);
    final showAll = ref.watch(showAllDetectionsProvider);
    final phase = ref.watch(
      assistantControllerProvider.select((state) => state.phase),
    );
    final busy = bench.running ||
        phase == AssistantPhase.running ||
        phase == AssistantPhase.starting ||
        phase == AssistantPhase.stopping;
    final settingsController = ref.read(userSettingsControllerProvider.notifier);
    final benchController = ref.read(benchmarkControllerProvider.notifier);

    return Card(
      child: ExpansionTile(
        title: const Text('Geliştirici: model ve ölçüm'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Model profili', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ModelProfile>(
            segments: [
              for (final profile in ModelProfile.values)
                ButtonSegment(
                  value: profile,
                  label: Text(policy.modelProfiles[profile]?.label ?? profile.name),
                ),
            ],
            selected: {settings.modelProfile},
            onSelectionChanged: busy
                ? null
                : (value) => settingsController.setModelProfile(value.single),
          ),
          const SizedBox(height: 4),
          Text(
            policy.modelPathFor(settings.modelProfile),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tüm tespitleri göster'),
            subtitle: Text(
              'Ham adayların hepsini (güven >= '
              '${policy.modelConfidence.toStringAsFixed(2)}) çizer; '
              'eşiğin altındakiler soluk ve yüzdesizdir. Yalnızca gösterim; '
              'kaydedilmez.',
            ),
            value: showAll,
            onChanged: (value) =>
                ref.read(showAllDetectionsProvider.notifier).state = value,
          ),
          const SizedBox(height: 8),
          Text('Kamera çözünürlüğü', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<CapturePreset>(
            segments: const [
              ButtonSegment(value: CapturePreset.medium, label: Text('Orta')),
              ButtonSegment(value: CapturePreset.high, label: Text('Yüksek')),
            ],
            selected: {settings.capturePreset},
            onSelectionChanged: busy
                ? null
                : (value) => settingsController.setCapturePreset(value.single),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: busy ? null : benchController.runModel,
                child: const Text('Benchmark: model (30 kare)'),
              ),
              FilledButton.tonal(
                onPressed: busy ? null : benchController.runCamera,
                child: const Text('Benchmark: kamera (30 kare)'),
              ),
            ],
          ),
          if (busy && !bench.running)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Ölçüm için asistanı durdurun.'),
            ),
          if (bench.running) const LinearProgressIndicator(),
          if (bench.lines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(
                bench.lines.join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
