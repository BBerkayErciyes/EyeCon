import 'package:flutter/services.dart';

import '../../domain/ports/voice_input_port.dart';

/// Android: `MainActivity` opens the phone's own speech window
/// (`ACTION_RECOGNIZE_SPEECH`), so the app needs no microphone permission.
class AndroidVoiceInput implements VoiceInputPort {
  final MethodChannel _channel;

  AndroidVoiceInput({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('eyecon/voice');

  @override
  Future<List<String>?> listen({
    required String languageTag,
    required String prompt,
  }) async {
    try {
      return await _channel.invokeListMethod<String>('listen', {
        'language': languageTag,
        'prompt': prompt,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
