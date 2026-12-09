/// Listens to one spoken sentence.
abstract class VoiceInputPort {
  /// What was heard, best guess first. Empty when the user closed the window;
  /// null when listening is not possible (no speech service, no internet).
  /// Never throws.
  Future<List<String>?> listen({
    required String languageTag,
    required String prompt,
  });
}
