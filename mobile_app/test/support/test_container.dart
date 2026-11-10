import 'package:flutter_test/flutter_test.dart' show addTearDown;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';

import '../fakes/fakes.dart';

/// Set by the flutter_test_config guard when the real `flutter_tts` platform
/// channel is touched. Reset before every test.
bool realTtsOptIn = false;

/// A test that truly needs the real [FlutterTtsEngine] (it does not today)
/// calls this first; otherwise touching the real engine fails the test.
void allowRealTts() => realTtsOptIn = true;

/// A [FakeTts] bound to `ttsProvider`. For `ProviderScope` tests put it first
/// so the test's own overrides (even its own `ttsProvider`) still win:
/// `ProviderScope(overrides: [...fakeTtsOverrides(), ...])`.
List<Override> fakeTtsOverrides() => [ttsProvider.overrideWithValue(FakeTts())];

/// [overrides] with [fakeTtsOverrides] first.
List<Override> withFakeTts(List<Override> overrides) => [
  ...fakeTtsOverrides(),
  ...overrides,
];

/// Builds a [ProviderContainer] that is disposed by `addTearDown`, with the
/// TTS (and so `announcementQueueProvider`) bound to a [FakeTts] unless the
/// test asks for the real engine with [realTts] (which calls [allowRealTts]).
ProviderContainer makeContainer({
  List<Override> overrides = const [],
  ProviderContainer? parent,
  bool realTts = false,
}) {
  if (realTts) allowRealTts();

  final container = ProviderContainer(
    parent: parent,
    overrides: realTts ? overrides : withFakeTts(overrides),
  );

  addTearDown(container.dispose);

  return container;
}
