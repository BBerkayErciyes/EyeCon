import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/ports/tts_port.dart';

/// Read-only view of the running utterance: whether the TTS is speaking and the
/// character-based progress (0..1). Observation only; nothing reads it to make a
/// decision.
class SpeechActivity {
  final bool speaking;
  final double progress;

  const SpeechActivity({this.speaking = false, this.progress = 0});

  /// Pure mapping of one TTS event onto the state.
  SpeechActivity apply(TtsEvent event) => switch (event.kind) {
    TtsEventKind.started => const SpeechActivity(speaking: true),
    TtsEventKind.progress => SpeechActivity(
      speaking: true,
      progress: event.ratio.clamp(0.0, 1.0),
    ),
    TtsEventKind.finished => const SpeechActivity(),
  };

  @override
  bool operator ==(Object other) =>
      other is SpeechActivity &&
      other.speaking == speaking &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(speaking, progress);
}

class SpeechActivityNotifier extends StateNotifier<SpeechActivity> {
  SpeechActivityNotifier(Stream<TtsEvent> events)
    : super(const SpeechActivity()) {
    _sub = events.listen((e) => state = state.apply(e));
  }

  late final StreamSubscription<TtsEvent> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
