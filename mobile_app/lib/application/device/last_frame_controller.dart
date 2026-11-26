import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/pipeline_providers.dart';
import '../../app/providers/vision_providers.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/detection.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_state.dart';
import '../pipeline/obstacle_report.dart';

/// Reports of the obstacle pipeline, for matching detections to frames (overridable in tests).
final Provider<Stream<ObstacleReport>> lastFrameReportsProvider =
    Provider<Stream<ObstacleReport>>(
      (ref) => ref.watch(obstaclePipelineProvider).reports,
    );

/// Shortest gap between two published states: at most five refreshes per second.
const Duration kLastFrameMinGap = Duration(milliseconds: 200);

class LastFrameState {
  /// The frame on screen. Memory only: never written to disk or to a log.
  final CameraFrame? frame;

  /// Detections of [frame] at or above the overlay threshold; empty when the frame was not
  /// analysed (on-demand frames) or its report has not arrived.
  final List<Detection> detections;

  const LastFrameState({this.frame, this.detections = const []});
}

/// Keeps the latest glasses frame (plus the pipeline's detections for it) for the "Son kare"
/// card. Does nothing unless [framePreviewEnabledProvider] is on. The frame is dropped as soon
/// as the assistant is not running; a lost connection keeps it (the card shows its age).
class LastFrameController extends Notifier<LastFrameState> {
  static const int _ring = 8;

  final List<CameraFrame> _frames = [];
  final Map<int, List<Detection>> _detectionsBySequence = {};
  Timer? _cooldown;
  bool _pending = false;

  @override
  LastFrameState build() {
    _frames.clear();
    _detectionsBySequence.clear();
    _pending = false;

    ref.onDispose(() {
      _cooldown?.cancel();
      _cooldown = null;
      _frames.clear();
      _detectionsBySequence.clear();
    });

    if (!ref.watch(framePreviewEnabledProvider)) return const LastFrameState();

    final frameSub = ref.watch(deviceFrameStreamProvider).listen(_onFrame);
    final reportSub = ref.watch(lastFrameReportsProvider).listen(_onReport);

    ref.onDispose(() {
      unawaited(frameSub.cancel());
      unawaited(reportSub.cancel());
    });

    ref.listen<AssistantPhase>(
      assistantControllerProvider.select((s) => s.phase),
      (_, phase) {
        if (phase != AssistantPhase.running &&
            phase != AssistantPhase.starting) {
          _clear();
        }
      },
    );

    return const LastFrameState();
  }

  bool get _acceptFrames =>
      ref.read(assistantControllerProvider).phase == AssistantPhase.running;

  void _onFrame(CameraFrame frame) {
    if (!_acceptFrames) return;

    _frames.add(frame);

    while (_frames.length > _ring) {
      final dropped = _frames.removeAt(0);

      _detectionsBySequence.remove(dropped.sequence);
    }

    _publish();
  }

  void _onReport(ObstacleReport report) {
    final sequence = report.frameSequence;

    if (sequence == null || report.kind != ReportKind.vision) return;
    if (!_frames.any((f) => f.sequence == sequence)) return;

    final threshold = ref.read(activePolicyProvider).overlayMinConfidence;

    _detectionsBySequence[sequence] = [
      for (final d in report.detections)
        if (d.confidence >= threshold) d,
    ];
    _publish();
  }

  /// One gate for every state change: the first goes out at once, the rest are merged into one
  /// publish when the cooldown ends.
  void _publish() {
    if (_cooldown != null) {
      _pending = true;
      return;
    }

    _emit();
    _cooldown = Timer(kLastFrameMinGap, () {
      _cooldown = null;
      if (_pending) {
        _pending = false;
        _publish();
      }
    });
  }

  /// An on-demand frame (it has a request id; the pipeline never analyses it) is shown at once.
  /// A streamed frame yields to the newest analysed one when that is less than a second older,
  /// so the boxes always belong to the picture under them.
  void _emit() {
    if (_frames.isEmpty) return;

    final newest = _frames.last;
    CameraFrame? analysed;

    for (final f in _frames.reversed) {
      if (_detectionsBySequence.containsKey(f.sequence)) {
        analysed = f;
        break;
      }
    }

    final CameraFrame shown;

    if (newest.requestId != null || analysed == null) {
      shown = newest;
    } else if (newest.receivedAt.difference(analysed.receivedAt) <
        const Duration(seconds: 1)) {
      shown = analysed;
    } else {
      shown = newest;
    }

    state = LastFrameState(
      frame: shown,
      detections: _detectionsBySequence[shown.sequence] ?? const [],
    );
  }

  void _clear() {
    _cooldown?.cancel();
    _cooldown = null;
    _pending = false;
    _frames.clear();
    _detectionsBySequence.clear();
    state = const LastFrameState();
  }
}

final lastFrameControllerProvider =
    NotifierProvider<LastFrameController, LastFrameState>(
      LastFrameController.new,
    );
