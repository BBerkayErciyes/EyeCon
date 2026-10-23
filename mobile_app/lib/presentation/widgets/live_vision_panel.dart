import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/phone_providers.dart';
import '../../app/providers/search_providers.dart';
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
    final running = ref.watch(
      assistantControllerProvider.select((state) => state.isRunning),
    );
    final phase = ref.watch(
      assistantControllerProvider.select((state) => state.phase),
    );
    final report = ref.watch(
      assistantControllerProvider.select((state) => state.lastReport),
    );
    final target = ref.watch(searchTargetProvider);
    final distanceOf = ref.watch(detectionDistanceProvider);

    final boxes = running && report != null
        ? buildOverlayBoxes(
            detections: report.detections,
            distanceOf: distanceOf,
            targetClass: target?.className,
          )
        : const <OverlayBox>[];

    return Semantics(
      container: true,
      label: boxes.isEmpty
          ? 'Canlı kamera görüntüsü. Algılanan nesne yok.'
          : 'Canlı kamera görüntüsü. ${boxes.length} nesne algılandı.',
      child: ExcludeSemantics(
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
                      final mode = target == null
                          ? 'engel'
                          : 'eşya bul (${target.className})';

                      if (controller == null || !controller.value.isInitialized) {
                        // ignore: avoid_print
                        print('[UI_DEBUG] CameraPreview ÇİZİLMİYOR (controller=${controller == null ? 'null' : 'hazır değil'}), aktif mod: $mode');

                        return _Placeholder(
                          switch (phase) {
                            AssistantPhase.starting => 'Kamera açılıyor…',
                            AssistantPhase.running =>
                              'Kamera hazırlanıyor… Görüntü gelmezse asistanı durdurup yeniden başlatın.',
                            AssistantPhase.failed =>
                              'Kamera açılamadı. Asistanı yeniden başlatmayı deneyin.',
                            _ =>
                              'Kamera kapalı. Görüntü için Asistanı Başlatın.',
                          },
                        );
                      }

                      // ignore: avoid_print
                      print('[UI_DEBUG] CameraPreview çiziliyor, aktif mod: $mode, kutu=${boxes.length}, previewSize=${controller.value.previewSize}, çekim=${controller.value.isTakingPicture}');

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

                          return SizedBox(
                            width: width,
                            height: height,
                            child: Center(
                              child: RepaintBoundary(
                                child: CameraPreview(
                                  controller,
                                  child: DetectionOverlay(boxes: boxes),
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
