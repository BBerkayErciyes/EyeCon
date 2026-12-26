import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/bench_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/bench/benchmark_controller.dart';
import '../../application/bench/model_bench_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/entities/model_variant.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/services/detection_policy.dart';
import 'model_bench_section.dart';

/// Geliştirici araçları: model profili (fast/balanced), kamera çözünürlüğü ve
/// `[BENCH]` ölçümleri. Asistan çalışırken (model/kamera meşgul) kapalıdır.
class DeveloperTools extends ConsumerWidget {
  const DeveloperTools({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(userSettingsControllerProvider);
    final profile = ref.watch(modelProfileProvider);
    final policy = ref.watch(detectionPolicyProvider);
    final bench = ref.watch(benchmarkControllerProvider);
    final showAll = ref.watch(showAllDetectionsProvider);
    final reversed = ref.watch(benchReversedProvider);
    final variants = ref.watch(availableModelVariantsProvider);
    final activeModel = ref.watch(activeModelNameProvider);
    final scale = ref.watch(activeConfidenceScaleProvider);
    final scaleEnabled = ref.watch(confidenceScaleEnabledProvider);
    final phase = ref.watch(
      assistantControllerProvider.select((state) => state.phase),
    );
    final modelBenchBusy = ref.watch(
      modelBenchControllerProvider.select((state) => state.busy),
    );
    final busy =
        bench.running ||
        modelBenchBusy ||
        phase == AssistantPhase.running ||
        phase == AssistantPhase.starting ||
        phase == AssistantPhase.stopping;
    final settingsController = ref.read(
      userSettingsControllerProvider.notifier,
    );
    final benchController = ref.read(benchmarkControllerProvider.notifier);

    return Card(
      child: ExpansionTile(
        title: const Text('Geliştirici: model ve ölçüm'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Model profili', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Otomatik (güç moduna göre)'),
            subtitle: Text(
              'Saver ve düşük pil: ${policy.modelProfiles[policy.profileForMode(OperatingMode.saver)]?.label}; '
              'Home/Full: ${policy.modelProfiles[policy.profileForMode(OperatingMode.full)]?.label}. '
              'Asistan başlarken sabitlenir. "Doğru" ve eyecon89 profilleri yalnızca elle seçilir.',
            ),
            value: settings.modelProfileAuto,
            onChanged: busy ? null : settingsController.setModelProfileAuto,
          ),
          SegmentedButton<ModelProfile>(
            segments: [
              for (final p in ref.watch(availableModelProfilesProvider))
                ButtonSegment(
                  value: p,
                  label: Text(policy.modelProfiles[p]?.label ?? p.id),
                ),
            ],
            selected: {profile},
            onSelectionChanged: busy || settings.modelProfileAuto
                ? null
                : (value) => settingsController.setModelProfile(value.single),
          ),
          const SizedBox(height: 4),
          Text(
            'Etkin profil: ${profile.id} '
            '(${settings.modelProfileAuto ? 'otomatik' : 'elle'}) · '
            'Profil dosyası: ${policy.modelPathFor(profile)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Text(
            'Model dosyası (varyant)',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          _VariantSelector(
            selected: settings.modelVariant,
            profileModelName: DetectionPolicy.modelNameOf(
              policy.modelPathFor(profile),
            ),
            variants: variants,
            enabled: !busy,
            onChanged: settingsController.setModelVariant,
          ),
          const SizedBox(height: 4),
          Text(
            'Etkin model: $activeModel · güven ölçeği x${scale.toStringAsFixed(2)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Güven ölçeğini uygula'),
            subtitle: Text(
              'Deneysel: skor\' = min(1, skor x ölçek). Varsayılan ve JSON\'da her varyant '
              '1.00 (INT8 sıkıştırması nesneye göre 1.0x-1.7x değiştiği için tek çarpan '
              'geçerli değil; docs §6.4). Bu model için JSON değeri: '
              'x${policy.confidenceScaleFor(activeModel, enabled: true).toStringAsFixed(2)}. '
              'Kapalıyken 1.00; kaydedilmez.',
            ),
            value: scaleEnabled,
            onChanged: busy
                ? null
                : (value) =>
                      ref.read(confidenceScaleEnabledProvider.notifier).state =
                          value,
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
          Text(
            'Kamera çözünürlüğü',
            style: Theme.of(context).textTheme.titleSmall,
          ),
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
              FilledButton.tonal(
                onPressed: busy ? null : benchController.runAllModels,
                child: const Text('Benchmark: tüm modeller (model)'),
              ),
              FilledButton.tonal(
                onPressed: busy ? null : benchController.runAllModelsCamera,
                child: const Text('Benchmark: tüm modeller (kamera)'),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ters sıra'),
            subtitle: const Text(
              '"Tüm modeller" ölçümünü son dosyadan başlatır; ısınma/termal '
              'kısıtlama etkisini ileri sıradakiyle karşılaştırın. Sıra ve '
              'dizi başlangıcından geçen süre [BENCH] satırlarında yazar.',
            ),
            value: reversed,
            onChanged: busy
                ? null
                : (value) =>
                      ref.read(benchReversedProvider.notifier).state = value,
          ),
          const SizedBox(height: 8),
          Text(
            'Model karşılaştırma',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            'Aynı tek kareyi profil varsayılanları ve variants/ içindeki her dosyadan '
            'sırayla geçirir; sınıf x model tablosu [COMPARE] olarak yazılır. '
            'Etiket gerekmez; ham tespitler (politika ve güven ölçeği uygulanmaz).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : () => benchController.compareAll(),
                child: const Text('Aynı kareyi tüm modellerle karşılaştır'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => benchController.compareAll(useCamera: false),
                child: const Text('Karşılaştır: sabit kare'),
              ),
            ],
          ),
          if (bench.compareFrame != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Image.memory(
                bench.compareFrame!,
                height: 140,
                alignment: Alignment.centerLeft,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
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
          const SizedBox(height: 16),
          const ModelBenchSection(),
        ],
      ),
    );
  }
}

/// `variants/` altında GERÇEKTEN bulunan dosyaların listesi (ad + boyut). İlk
/// seçenek profilin varsayılan modelidir; seçili dosya artık pakette yoksa uyarılır.
class _VariantSelector extends StatelessWidget {
  final String? selected;
  final String profileModelName;
  final AsyncValue<List<ModelVariant>> variants;
  final bool enabled;
  final Future<void> Function(String? fileName) onChanged;

  const _VariantSelector({
    required this.selected,
    required this.profileModelName,
    required this.variants,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return variants.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      ),
      error: (error, _) => Text('Model dosyaları okunamadı: $error'),
      data: (files) {
        final missing =
            selected != null && !files.any((f) => f.fileName == selected);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButton<String?>(
              isExpanded: true,
              value: selected,
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Profil varsayılanı ($profileModelName)'),
                ),
                if (missing)
                  DropdownMenuItem<String?>(
                    value: selected,
                    child: Text('$selected (pakette YOK)'),
                  ),
                for (final file in files)
                  DropdownMenuItem<String?>(
                    value: file.fileName,
                    child: Text(file.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: enabled ? (value) => onChanged(value) : null,
            ),
            if (files.isEmpty)
              Text(
                'assets/models/variants/ içinde .tflite yok (COLAB.md).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            for (final file in files)
              if (file.summary != null)
                Text(
                  '${file.stem}: ${file.inputSize ?? '?'} px · ${file.summary}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            if (missing)
              Text(
                'Seçili dosya pakette yok: model yüklenemez. Profil varsayılanına dönün.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        );
      },
    );
  }
}
