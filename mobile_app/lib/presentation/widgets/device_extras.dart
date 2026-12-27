import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/device_ui_providers.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/operating_mode.dart';
import 'mode_selector.dart' show modeLabel;
import '../../domain/localization/app_language.dart';

/// "Mod: Tam → Tasarruf (düşük pil)". Pure; the data is the glasses' MODE_STATE.
/// Mode names are the Turkish ones of the mode selector and the spoken
/// announcements (Ev / Tasarruf / Tam), so TalkBack and the screen agree.
String describeModeState(ModeState mode) {
  final user = modeLabel(mode.userMode);
  final effective = modeLabel(mode.effective);
  final reason = switch (mode.overrideKind) {
    ModeOverride.none => null,
    ModeOverride.lowBattery => tr('düşük pil', 'low battery'),
    ModeOverride.critical => tr('kritik pil', 'critical battery'),
    ModeOverride.offlineReflex => tr('bağlantı yok', 'no connection'),
  };
  final modes = mode.userMode == mode.effective ? user : '$user → $effective';

  return '${tr('Mod', 'Mode')}: $modes${reason == null ? '' : ' ($reason)'}';
}

/// User mode, effective mode and the override reason, straight from MODE_STATE.
/// Device mode only.
class DeviceModeIndicator extends ConsumerWidget {
  const DeviceModeIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
      return const SizedBox.shrink();
    }

    final mode = ref.watch(deviceModeStateProvider).valueOrNull;
    final text = mode == null
        ? tr('Mod: bilinmiyor', 'Mode: unknown')
        : describeModeState(mode);
    final scheme = Theme.of(context).colorScheme;
    final overridden = mode != null && mode.overrideKind != ModeOverride.none;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        liveRegion: true,
        label: text,
        child: ExcludeSemantics(
          child: Card(
            color: overridden ? scheme.errorContainer : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.tune, size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      text,
                      style: Theme.of(context).textTheme.titleMedium,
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

/// "Yeniden dene" for the connection error card. While retrying: disabled,
/// "Bağlanıyor…".
class ConnectionRetryButton extends ConsumerStatefulWidget {
  /// How long the button stays in "Bağlanıyor…" after a tap.
  final Duration busyFor;

  const ConnectionRetryButton({
    super.key,
    this.busyFor = const Duration(seconds: 5),
  });

  @override
  ConsumerState<ConnectionRetryButton> createState() =>
      _ConnectionRetryButtonState();
}

class _ConnectionRetryButtonState extends ConsumerState<ConnectionRetryButton> {
  Timer? _timer;
  bool _busy = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _retry() {
    ref.read(deviceRetryProvider)?.call();
    setState(() => _busy = true);
    _timer?.cancel();
    _timer = Timer(widget.busyFor, () {
      if (mounted) setState(() => _busy = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = _busy
        ? tr('Bağlanıyor…', 'Connecting…')
        : tr('Yeniden dene', 'Retry');

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        enabled: !_busy,
        label: _busy
            ? tr('Gözlüğe bağlanılıyor', 'Connecting to the glasses')
            : tr(
                'Yeniden dene. Gözlüğe yeniden bağlanmayı hemen dener.',
                'Retry. Tries to reconnect to the glasses now.',
              ),
        excludeSemantics: true,
        onTap: _busy ? null : _retry,
        child: FilledButton.icon(
          onPressed: _busy ? null : _retry,
          icon: const Icon(Icons.refresh),
          label: Text(label),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(72)),
        ),
      ),
    );
  }
}

/// Debug builds only: the latest frame from the glasses in a small preview.
/// Rebuilds at most twice per second. Nothing is built or subscribed when
/// [framePreviewEnabledProvider] is false (release).
class DeviceFramePreview extends ConsumerWidget {
  const DeviceFramePreview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(framePreviewEnabledProvider)) {
      return const SizedBox.shrink();
    }

    return const _FramePreviewBody();
  }
}

class _FramePreviewBody extends ConsumerStatefulWidget {
  const _FramePreviewBody();

  @override
  ConsumerState<_FramePreviewBody> createState() => _FramePreviewBodyState();
}

class _FramePreviewBodyState extends ConsumerState<_FramePreviewBody> {
  static const Duration _minGap = Duration(milliseconds: 500);

  StreamSubscription<CameraFrame>? _subscription;
  Timer? _timer;
  CameraFrame? _latest;
  CameraFrame? _shown;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    _subscription = ref.read(deviceFrameStreamProvider).listen(_onFrame);
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  /// Timer-only throttle (no wall clock): the first frame is shown at once and starts a
  /// cooldown; frames during the cooldown only replace [_latest]; when it ends the newest
  /// one is shown (and a new cooldown starts).
  void _onFrame(CameraFrame frame) {
    _latest = frame;

    if (_timer != null) {
      _pending = true;
      return;
    }

    _show();
  }

  void _show() {
    if (!mounted) return;

    _pending = false;
    setState(() => _shown = _latest);
    _timer = Timer(_minGap, () {
      _timer = null;
      if (_pending) _show();
    });
  }

  @override
  Widget build(BuildContext context) {
    final frame = _shown;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // Debug-only aid: not a screen-reader stop.
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: SizedBox(
              height: 120,
              child: Center(
                child: frame == null
                    ? Text(tr('Kare yok', 'No frame'))
                    : Image.memory(
                        frame.jpegBytes,
                        gaplessPlayback: true,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Text(
                          tr('Kare çözülemedi', 'Could not decode the frame'),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
