import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/dev_providers.dart';
import '../../../app/providers/device_ui_providers.dart';
import '../../../app/providers/vision_providers.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/dev/dev_monitor.dart';
import '../../../application/dev/detection_verdict.dart';
import '../../../application/device/last_frame_controller.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/entities/detection.dart';
import '../../../domain/entities/model_profile.dart';
import '../detection_overlay.dart';

String fmt1(double? v) => v == null ? 'veri yok' : v.toStringAsFixed(1);

/// Live frame with YOLO boxes plus inference time and the phone-measured fps.
class DevCameraPanel extends ConsumerWidget {
  const DevCameraPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(devSnapshotProvider).valueOrNull;
    final source = ref.watch(devSourceProvider);
    final glassesOk = ref.watch(devGlassesAvailableProvider);
    final settings = ref.watch(userSettingsControllerProvider);
    final inferenceMs = ref.watch(
      assistantControllerProvider.select(
        (s) => s.lastReport?.timings?.inference.inMilliseconds,
      ),
    );
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Canlı kamera + YOLO',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (snapshot?.isMock ?? false) const _MockChip(),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              container: true,
              label: 'Kare kaynağı. Seçili: ${_sourceName(source)}.',
              child: SegmentedButton<DevSource>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: DevSource.glasses,
                    label: const Text('Gözlük'),
                    enabled: glassesOk,
                  ),
                  const ButtonSegment(
                    value: DevSource.phone,
                    label: Text('Telefon'),
                  ),
                  const ButtonSegment(
                    value: DevSource.mock,
                    label: Text('Mock'),
                  ),
                ],
                selected: {source},
                onSelectionChanged: (next) =>
                    ref.read(devSourceProvider.notifier).state = next.first,
              ),
            ),
            if (!glassesOk)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Gözlük kaynağı yalnız device derlemesinde açılır.',
                ),
              ),
            const SizedBox(height: 8),
            _FrameView(snapshot: snapshot, source: source),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  'Çıkarım: ${inferenceMs == null ? 'veri yok' : '$inferenceMs ms'}',
                ),
                Text('Tespit fps: ${fmt1(snapshot?.detectFps)}'),
                Text('Kare fps: ${fmt1(snapshot?.frameFps)}'),
                Text('Alınan kare: ${snapshot?.framesReceived ?? 0}'),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'fps telefonda ölçülür (gelen FRAME ve rapor sayısı); çıkarım süresi asistanın son raporundandır.',
              style: theme.textTheme.bodySmall,
            ),
            const Divider(height: 24),
            Text('Model profili', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            SegmentedButton<ModelProfile>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ModelProfile.fast, label: Text('Hızlı')),
                ButtonSegment(
                  value: ModelProfile.balanced,
                  label: Text('Dengeli'),
                ),
                ButtonSegment(
                  value: ModelProfile.accurate,
                  label: Text('Doğru'),
                ),
                ButtonSegment(
                  value: ModelProfile.eyecon89,
                  label: Text('EyeCon 89'),
                ),
              ],
              selected: {settings.modelProfile},
              onSelectionChanged: (next) async {
                final controller = ref.read(
                  userSettingsControllerProvider.notifier,
                );

                await controller.setModelProfileAuto(false);
                await controller.setModelProfile(next.first);
              },
            ),
            if (settings.modelProfileAuto)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Otomatik seçim açık: bu düğme onu kapatır ve profili elle sabitler.',
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _sourceName(DevSource s) => switch (s) {
    DevSource.glasses => 'Gözlük',
    DevSource.phone => 'Telefon kamerası',
    DevSource.mock => 'Mock',
  };
}

class _MockChip extends StatelessWidget {
  const _MockChip();

  @override
  Widget build(BuildContext context) => Chip(
    label: const Text('MOCK: sahte veri'),
    backgroundColor: Theme.of(context).colorScheme.tertiaryContainer,
    visualDensity: VisualDensity.compact,
  );
}

class _FrameView extends ConsumerWidget {
  final DevSnapshot? snapshot;
  final DevSource source;

  const _FrameView({required this.snapshot, required this.source});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final glassesFrame =
        source == DevSource.glasses && ref.watch(framePreviewEnabledProvider)
        ? ref.watch(lastFrameControllerProvider)
        : null;
    final frame = glassesFrame?.frame ?? snapshot?.lastFrame;
    final detections = glassesFrame?.detections ?? const <Detection>[];

    if (frame == null) {
      return const SizedBox(
        height: 120,
        child: Center(child: Text('Henüz kare alınmadı')),
      );
    }

    final policy = ref.watch(activePolicyProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Pictures are read to nobody: the spoken announcements carry the detections.
        ExcludeSemantics(
          child: Center(
            child: SizedBox(
              height: 200,
              child: AspectRatio(
                aspectRatio: frame.width > 0 && frame.height > 0
                    ? frame.width / frame.height
                    : 4 / 3,
                child: RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        frame.jpegBytes,
                        gaplessPlayback: true,
                        fit: BoxFit.fill,
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('Kare çözülemedi')),
                      ),
                      CustomPaint(
                        painter: DetectionOverlayPainter(
                          buildOverlayBoxes(
                            detections: detections,
                            distanceOf: (_) => null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (glassesFrame == null)
          const Text(
            'Bu kaynakta YOLO kutusu yok: tespitler yalnız asistanın gözlük hattında üretilir.',
          )
        else if (detections.isEmpty)
          const Text('Bu karede eşiği geçen tespit yok.')
        else
          for (final d in detections)
            Text(
              '${d.className}  %${(d.confidence * 100).round()}  '
              '${_verdict(verdictFor(d, policy))}',
            ),
        if (glassesFrame != null)
          Text(
            'Eşikler: kutu ≥ ${policy.overlayMinConfidence.toStringAsFixed(2)}, '
            'ad ≥ ${policy.highConfidence.toStringAsFixed(2)} (sınıfa göre değişir). '
            'Hesaplanan: zamansal doğrulama ve füzyon ayrıca uygulanır.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }

  static String _verdict(DetectionVerdict v) => switch (v) {
    DetectionVerdict.hidden => '· kutu gösterilmez',
    DetectionVerdict.anonymous => '· genel engel (ad söylenmez)',
    DetectionVerdict.hedged => '· "muhtemelen" ile söylenir',
    DetectionVerdict.named => '· adıyla söylenir (eşiği geçer)',
  };
}
