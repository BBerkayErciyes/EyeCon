import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/speech_providers.dart';
import '../../application/speech/announcement_keys.dart';
import '../../application/speech/announcement_queue.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/help_text.dart';
import 'eyecon_components.dart';

/// Plays and stops the short spoken introduction (Yardım, end of the setup).
/// One button for both, so the screen reader's focus stays on it.
class IntroButton extends ConsumerStatefulWidget {
  final EyeConButtonKind kind;

  const IntroButton({super.key, this.kind = EyeConButtonKind.primary});

  @override
  ConsumerState<IntroButton> createState() => _IntroButtonState();
}

class _IntroButtonState extends ConsumerState<IntroButton> {
  static const _keyPrefix = 'help';

  late final AnnouncementQueue _queue = ref.read(announcementQueueProvider);
  bool _playing = false;

  @override
  void dispose() {
    if (_playing) _stop();
    super.dispose();
  }

  /// Also cuts the setup's own explanation.
  void _stop() => _queue.stopWhere(
    (a) => a.key.startsWith(_keyPrefix) || a.key.startsWith('onboarding'),
  );

  void _toggle() {
    _stop();

    if (_playing) {
      setState(() => _playing = false);
      return;
    }

    _queue.enqueue(
      Announcement(
        key: AnnouncementKeyFactory.shared.next(_keyPrefix),
        text: audioIntroText,
        // Any critical announcement (SOS, danger) cuts it.
        priority: AnnouncementPriority.high,
        exclusive: true,
        always: true,
      ),
    );
    setState(() => _playing = true);
    _queue.whenIdle.then((_) {
      if (mounted) setState(() => _playing = false);
    });
  }

  @override
  Widget build(BuildContext context) => EyeConButton(
    label: _playing
        ? tr('Tanıtımı durdur', 'Stop the introduction')
        : tr('Sesli tanıtımı dinle', 'Listen to the introduction'),
    icon: _playing ? Icons.stop : Icons.play_arrow,
    kind: widget.kind,
    onPressed: _toggle,
  );
}
