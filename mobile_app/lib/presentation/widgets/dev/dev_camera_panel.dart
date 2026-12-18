import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/dev_providers.dart';
import '../../../app/providers/device_ui_providers.dart';
import '../../../app/providers/vision_providers.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/dev/dev_monitor.dart';
import '../../../application/dev/dev_phone_vision_controller.dart';
import '../../../application/dev/detection_verdict.dart';
import '../../../application/device/last_frame_controller.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/entities/camera_frame.dart';
import '../../../domain/entities/detection.dart';
import '../../../domain/entities/model_profile.dart';
import '../detection_overlay.dart';
import 'dev_stream_rate_panel.dart';

String fmt1(double? v) => v == null ? 'veri yok' : v.toStringAsFixed(1);

String _profileLabel(ModelProfile p) => switch (p) {
  ModelProfile.fast => 'Hızlı',
  ModelProfile.balanced => 'Dengeli',
  ModelProfile.accurate => 'Doğru',
  ModelProfile.eyecon89 => 'EyeCon 89',
  ModelProfile.eyecon89Try6 => 'try6',
  ModelProfile.eyecon89Try7 => 'try7',
};

/// Live frame with YOLO boxes plus inference time and the phone-measured fps.
class DevCameraPanel extends ConsumerWidget {
  const DevCameraPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(devSnapshotProvider).valueOrNull;
    final source = ref.watch(devSourceProvider);
    final glassesOk = ref.watch(devGlassesAvailableProvider);
    final settings = ref.watch(userSettingsControllerProvider);
    final phone = source == DevSource.phone;
    // Phone source: the developer screen's own test; otherwise the assistant's last report.
    final inferenceMs = phone
        ? ref.watch(devPhoneVisionProvider.select((s) => s.inferenceMs))
        : ref.watch(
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
                  'Gözlük kaynağı yalnız gözlük derlemesinde var. Gözlüksüz test: Telefon.',
                ),
              ),
            const SizedBox(height: 8),
            if (phone)
              const _PhoneFrameView()
            else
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
              phone
                  ? 'Telefon: etkin model bu ekranda ayrı çalışır (en çok 4 kare/sn). Anons, titreşim, SOS ve ToF yok.'
                  : 'fps telefonda ölçülür (gelen FRAME ve rapor sayısı); çıkarım süresi asistanın son raporundandır.',
              style: theme.textTheme.bodySmall,
            ),
            const DevStreamRatePanel(),
            const Divider(height: 24),
            Text('Model profili', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            SegmentedButton<ModelProfile>(
              showSelectedIcon: false,
              segments: [
                for (final p in ref.watch(availableModelProfilesProvider))
                  ButtonSegment(value: p, label: Text(_profileLabel(p))),
              ],
              selected: {
                settings.modelProfile.resolvedFor(
                  isIOS: ref.watch(isIosPlatformProvider),
                ),
              },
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FrameWithBoxes(frame: frame, detections: detections),
        const SizedBox(height: 8),
        if (source == DevSource.mock)
          const Text('Mock kaynakta YOLO yok: kareler sahtedir.')
        else if (glassesFrame?.frame == null)
          const Text(
            'Gözlük kutuları asistan çalışırken gelir (Başlat). Gözlüksüz test: Telefon.',
          )
        else
          _DetectionList(detections: detections),
      ],
    );
  }
}

/// Boxes drawn over a frame. Boxes are normalised to the frame, and the frame is shown at its
/// own aspect ratio with [BoxFit.fill], so picture and overlay share one coordinate system.
class _FrameWithBoxes extends StatelessWidget {
  final CameraFrame frame;
  final List<Detection> detections;

  const _FrameWithBoxes({required this.frame, required this.detections});

  @override
  Widget build(BuildContext context) {
    // Pictures are read to nobody: the spoken announcements carry the detections.
    return ExcludeSemantics(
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
    );
  }
}

/// Class, confidence and what the app would do with it, under the frame.
class _DetectionList extends ConsumerWidget {
  final List<Detection> detections;

  const _DetectionList({required this.detections});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(activePolicyProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detections.isEmpty)
          const Text('Bu karede eşiği geçen tespit yok.')
        else
          for (final d in detections)
            Text(
              '${d.className}  %${(d.confidence * 100).round()}  '
              '${_verdict(verdictFor(d, policy))}',
            ),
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

/// Phone source: the developer screen's isolated YOLO test on the phone camera. The camera is
/// closed while the app is in the background and when this view goes away.
class _PhoneFrameView extends ConsumerStatefulWidget {
  const _PhoneFrameView();

  @override
  ConsumerState<_PhoneFrameView> createState() => _PhoneFrameViewState();
}

class _PhoneFrameViewState extends ConsumerState<_PhoneFrameView> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();

    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        // `inactive` (a permission dialog, the notification shade) keeps the camera.
        final foreground = switch (state) {
          AppLifecycleState.resumed => true,
          AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached => false,
          AppLifecycleState.inactive => null,
        };

        if (foreground != null) {
          ref.read(devPhoneVisionProvider.notifier).setForeground(foreground);
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vision = ref.watch(devPhoneVisionProvider);
    final frame = vision.frame;
    final status = switch (vision.status) {
      DevPhoneVisionStatus.starting => 'Telefon kamerası açılıyor…',
      DevPhoneVisionStatus.running => null,
      DevPhoneVisionStatus.assistantBusy =>
        'Asistan çalışıyor: telefon kamerası testi için önce asistanı durdurun.',
      DevPhoneVisionStatus.cameraBusy =>
        'Kamera başka bir işte kullanılıyor; boşalınca kaynağı yeniden seçin.',
      DevPhoneVisionStatus.cameraError => vision.message ?? 'Kamera açılamadı.',
      DevPhoneVisionStatus.paused => 'Uygulama arka planda: kamera kapalı.',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (frame == null)
          SizedBox(
            height: 120,
            child: Center(
              child: Text(
                status ?? 'Henüz kare alınmadı',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else ...[
          _FrameWithBoxes(frame: frame, detections: vision.detections),
          const SizedBox(height: 8),
          if (vision.message != null) Text(vision.message!),
          _DetectionList(detections: vision.detections),
        ],
      ],
    );
  }
}
