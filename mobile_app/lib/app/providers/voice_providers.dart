import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/phone/android_voice_input.dart';
import '../../domain/ports/voice_input_port.dart';

/// Off this semester: the SRS leaves voice commands for the second one (1.2,
/// 2.6.6), and the phone's speech service usually needs the internet. To try
/// them: `--dart-define=EYECON_VOICE=true`.
const bool voiceCommandsEnabled = bool.fromEnvironment('EYECON_VOICE');

/// Null hides "Sesli komut".
final voiceInputProvider = Provider<VoiceInputPort?>(
  (ref) =>
      voiceCommandsEnabled && Platform.isAndroid ? AndroidVoiceInput() : null,
);
