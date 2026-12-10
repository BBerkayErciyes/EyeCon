import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/diagnostics_providers.dart';
import '../../../application/capture/capture_frame.dart';
import '../../../application/capture/last_capture_controller.dart';
import '../../../application/settings/user_settings_controller.dart';

const String kLastCaptureSemantics = 'Son çekim önizlemesi, geliştirici modu';

/// "Metin", "Barkod", "Nesne".
String captureModeName(CaptureMode mode) => switch (mode) {
  CaptureMode.text => 'Metin',
  CaptureMode.barcode => 'Barkod',
  CaptureMode.object => 'Nesne',
};

/// "3 sn önce", "2 dk önce". Pure; tested.
String captureAge(Duration age) {
  final s = age.inSeconds < 0 ? 0 : age.inSeconds;

  if (s < 60) return '$s sn önce';
  if (s < 3600) return '${s ~/ 60} dk önce';

  return '${s ~/ 3600} sa önce';
}

/// "Metin · gözlük · 640×480 · 23.4 KB (23 961 bayt) · 3 sn önce". Pure; tested.
String describeLastCapture(LastCapture c, DateTime now) {
  final kb = (c.byteSize / 1024).toStringAsFixed(1);

  return '${captureModeName(c.mode)} · ${c.fromGlasses ? 'gözlük' : 'telefon'} · '
      '${c.width}×${c.height} · $kb KB (${c.byteSize} bayt) · '
      '${captureAge(now.difference(c.capturedAt))}';
}

/// Developer screen: the last frame each analysis actually received. Developer mode only.
class LastCaptureCard extends ConsumerWidget {
  const LastCaptureCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(
      userSettingsControllerProvider.select((s) => s.developerMode),
    )) {
      return const SizedBox.shrink();
    }

    final captures = ref.watch(lastCaptureProvider);
    final theme = Theme.of(context);

    return Semantics(
      container: true,
      label: kLastCaptureSemantics,
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Son çekim', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                if (captures.isEmpty)
                  const Text(
                    'Henüz çekim yok (metin, barkod ya da nesne tanıma).',
                  ),
                for (final mode in CaptureMode.values)
                  if (captures[mode] case final capture?)
                    _CaptureTile(capture: capture, maxImageHeight: 240),
                Text(
                  'Yalnız bellekte, her mod için son kare; diske ve günlüğe yazılmaz.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small preview of the last [mode] capture on an analysis screen. Developer mode only;
/// nothing at all otherwise.
class LastCaptureThumbnail extends ConsumerWidget {
  final CaptureMode mode;

  const LastCaptureThumbnail({super.key, required this.mode});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(
      userSettingsControllerProvider.select((s) => s.developerMode),
    )) {
      return const SizedBox.shrink();
    }

    final capture = ref.watch(lastCaptureProvider.select((m) => m[mode]));

    if (capture == null) return const SizedBox.shrink();

    return Semantics(
      container: true,
      label: kLastCaptureSemantics,
      child: ExcludeSemantics(
        child: _CaptureTile(capture: capture, maxImageHeight: 120),
      ),
    );
  }
}

class _CaptureTile extends ConsumerStatefulWidget {
  final LastCapture capture;
  final double maxImageHeight;

  const _CaptureTile({required this.capture, required this.maxImageHeight});

  @override
  ConsumerState<_CaptureTile> createState() => _CaptureTileState();
}

class _CaptureTileState extends ConsumerState<_CaptureTile> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Only the "x sn önce" text changes; once a second while visible.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.capture;
    final now = ref.watch(diagnosticsClockProvider)();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxImageHeight),
            child: Image.memory(
              c.jpegBytes,
              gaplessPlayback: true,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Text('Görüntü çözülemedi'),
            ),
          ),
          const SizedBox(height: 2),
          Text(describeLastCapture(c, now)),
        ],
      ),
    );
  }
}
