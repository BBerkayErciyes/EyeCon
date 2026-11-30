import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/phone_providers.dart';
import '../../app/providers/search_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../app/app_theme.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import 'detection_overlay.dart';
import '../../domain/localization/app_language.dart';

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
        borderRadius: BorderRadius.circular(24),
        child: ColoredBox(
          color: Colors.black,
          child: preview == null
              ? _Placeholder(
                  tr(
                    'Canlı görüntü yalnızca telefon modunda kullanılabilir.',
                    'Live view is available in phone mode only.',
                  ),
                )
              : ValueListenableBuilder<CameraController?>(
                  valueListenable: preview,
                  builder: (context, controller, _) {
                    if (controller == null || !controller.value.isInitialized) {
                      return _Placeholder(switch (phase) {
                        AssistantPhase.starting => tr(
                          'Kamera açılıyor…',
                          'Opening the camera…',
                        ),
                        AssistantPhase.running => tr(
                          'Kamera hazırlanıyor… Görüntü gelmezse asistanı durdurup yeniden başlatın.',
                          'Getting the camera ready… If no image appears, stop and restart the assistant.',
                        ),
                        AssistantPhase.failed => tr(
                          'Kamera açılamadı. Asistanı yeniden başlatmayı deneyin.',
                          'The camera could not open. Try restarting the assistant.',
                        ),
                        _ => tr(
                          'Kamera kapalı. Görüntü için asistanı başlatın.',
                          'Camera off. Start the assistant to see the image.',
                        ),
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
                          label: tr(
                            'Canlı kamera görüntüsü.',
                            'Live camera view.',
                          ),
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
    // The icon is decoration: it is left out when the panel is small or the
    // text is large, so the message always has the room.
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 21;

    return CustomPaint(
      painter: const _ViewfinderPainter(),
      child: LayoutBuilder(
        builder: (context, constraints) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!largeText && constraints.maxHeight >= 200) ...[
                  const Icon(
                    Icons.videocam_off_outlined,
                    size: 44,
                    color: _viewfinderColor,
                  ),
                  const SizedBox(height: 12),
                ],
                Flexible(
                  child: Text(
                    text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sunshine yellow on the always-black camera panel.
const Color _viewfinderColor = EyeConColors.sunshine;

/// Four corner brackets, like a camera viewfinder.
class _ViewfinderPainter extends CustomPainter {
  const _ViewfinderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 14.0;
    const arm = 28.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = _viewfinderColor;

    for (final right in [false, true]) {
      for (final bottom in [false, true]) {
        final x = right ? size.width - inset : inset;
        final y = bottom ? size.height - inset : inset;

        canvas.drawPath(
          Path()
            ..moveTo(x + (right ? -arm : arm), y)
            ..lineTo(x, y)
            ..lineTo(x, y + (bottom ? -arm : arm)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ViewfinderPainter oldDelegate) => false;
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
