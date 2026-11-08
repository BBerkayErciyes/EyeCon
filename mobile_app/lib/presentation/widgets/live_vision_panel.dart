import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/phone_providers.dart';
import '../../app/providers/search_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import 'detection_overlay.dart';

/// Canlı Vision Debugger: telefon kamerasının görüntüsü ve üzerine çizilen YOLO
/// tespitleri (nesne adı, güven ve kaba mesafe). Önizleme yalnızca telefon
/// modunda vardır; diğer ortamlarda açıklayıcı bir yer tutucu gösterilir.
///
/// Kutular normalize koordinatlarla, önizlemeyle aynı boyuttaki katmana çizilir.
/// Yön doğrulaması için telefonun yatay (doğal sensör yönü) tutulması gerekir.
class LiveVisionPanel extends ConsumerWidget {
  const LiveVisionPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(cameraPreviewProvider);
    final phase = ref.watch(
      assistantControllerProvider.select((state) => state.phase),
    );

    // Ekran okuyucu ekrandakini okur: önizleme varken "Canlı kamera görüntüsü.",
    // yokken yer tutucu metni (ör. "yalnızca telefon modunda"). Kutular okunmaz;
    // tespitleri uygulamanın sesli anonsları bildirir.
    return Semantics(
      container: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: Colors.black,
          child: preview == null
              ? const _Placeholder(
                  'Canlı görüntü yalnızca telefon modunda kullanılabilir.',
                )
              : ValueListenableBuilder<CameraController?>(
                  valueListenable: preview,
                  builder: (context, controller, _) {
                    if (controller == null || !controller.value.isInitialized) {
                      return _Placeholder(switch (phase) {
                        AssistantPhase.starting => 'Kamera açılıyor…',
                        AssistantPhase.running =>
                          'Kamera hazırlanıyor… Görüntü gelmezse asistanı durdurup yeniden başlatın.',
                        AssistantPhase.failed =>
                          'Kamera açılamadı. Asistanı yeniden başlatmayı deneyin.',
                        _ => 'Kamera kapalı. Görüntü için asistanı başlatın.',
                      });
                    }

                    // Üst sınırlar sonsuzsa (kaydırılan bir ebeveyn) CameraPreview'in
                    // AspectRatio'su boyut bulamaz; sınırlı bir kutuya sabitlenir.
                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.hasBoundedWidth
                            ? constraints.maxWidth
                            : MediaQuery.sizeOf(context).width;
                        final height = constraints.hasBoundedHeight
                            ? constraints.maxHeight
                            : width * 9 / 16;

                        return Semantics(
                          label: 'Canlı kamera görüntüsü.',
                          excludeSemantics: true,
                          child: SizedBox(
                            width: width,
                            height: height,
                            child: Center(
                              child: RepaintBoundary(
                                child: CameraPreview(
                                  controller,
                                  child: const OverlayLayer(),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  final String text;

  const _Placeholder(this.text);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 16),
        ),
      ),
    );
  }
}

/// Kutu katmanı: her karede değişen rapor yalnızca bu widget'ı yeniden çizer;
/// kamera önizlemesi ve sayfa yeniden kurulmaz.
class OverlayLayer extends ConsumerWidget {
  const OverlayLayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      assistantControllerProvider.select((state) => state.isRunning),
    );
    final report = ref.watch(
      assistantControllerProvider.select((state) => state.lastReport),
    );
    final target = ref.watch(searchTargetProvider);
    final distanceOf = ref.watch(detectionDistanceProvider);
    final overlayMin = ref.watch(
      activePolicyProvider.select((policy) => policy.overlayMinConfidence),
    );
    final showAll = ref.watch(showAllDetectionsProvider);

    final boxes = running && report != null
        ? buildOverlayBoxes(
            detections: report.detections,
            distanceOf: distanceOf,
            targetClass: target?.className,
            minConfidence: overlayMin,
            showAll: showAll,
          )
        : const <OverlayBox>[];

    return RepaintBoundary(child: DetectionOverlay(boxes: boxes));
  }
}
