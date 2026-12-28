import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../application/device/last_frame_controller.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/localization/app_language.dart';
import 'detection_overlay.dart';

/// Home screen (device environment, debug/profile builds): the latest frame from the glasses
/// with the detections above the overlay threshold, plus when it arrived, its size, the request
/// id and the CAPTURE_REQUEST -> FRAME latency. A developer aid, not a screen-reader stop.
/// Nothing is built or subscribed while [framePreviewEnabledProvider] is false.
class LastFrameCard extends ConsumerWidget {
  const LastFrameCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(framePreviewEnabledProvider)) {
      return const SizedBox.shrink();
    }

    return const _LastFrameBody();
  }
}

class _LastFrameBody extends ConsumerStatefulWidget {
  const _LastFrameBody();

  @override
  ConsumerState<_LastFrameBody> createState() => _LastFrameBodyState();
}

class _LastFrameBodyState extends ConsumerState<_LastFrameBody> {
  Timer? _ageTimer;

  @override
  void initState() {
    super.initState();
    // Only the "N sn önce" label needs a clock tick.
    _ageTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ageTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lastFrameControllerProvider);
    final frame = state.frame;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Son kare', 'Last frame'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                if (frame == null)
                  Text(tr('Henüz kare alınmadı', 'No frame received yet'))
                else ...[
                  Center(
                    child: SizedBox(
                      height: 160,
                      child: AspectRatio(
                        aspectRatio: frame.width > 0 && frame.height > 0
                            ? frame.width / frame.height
                            : 4 / 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(
                              frame.jpegBytes,
                              gaplessPlayback: true,
                              fit: BoxFit.fill,
                              errorBuilder: (_, _, _) => Center(
                                child: Text(
                                  tr(
                                    'Kare çözülemedi',
                                    'Could not decode the frame',
                                  ),
                                ),
                              ),
                            ),
                            CustomPaint(
                              painter: DetectionOverlayPainter(
                                buildOverlayBoxes(
                                  detections: state.detections,
                                  distanceOf: (_) => null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(_info(frame, ref.watch(diagnosticsClockProvider)())),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _info(CameraFrame frame, DateTime now) {
    final age = now.difference(frame.receivedAt).inSeconds;
    final size = (frame.jpegBytes.length / 1024).toStringAsFixed(1);
    final request = frame.requestId == null
        ? tr('akış karesi', 'stream frame')
        : '${tr('istek', 'request')} #${frame.requestId}'
              '${frame.requestLatency == null ? '' : ', ${tr('gecikme', 'latency')} ${frame.requestLatency!.inMilliseconds} ms'}';

    final seconds = age < 0 ? 0 : age;

    return '${_clock(frame.receivedAt)} '
        '(${tr('$seconds sn önce', '$seconds s ago')})\n'
        '$size KB, ${frame.width}x${frame.height}\n'
        '$request';
  }

  static String _clock(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');

    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }
}
