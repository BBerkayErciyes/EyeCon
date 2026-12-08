import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/voice_providers.dart';
import 'package:mobile_app/data/phone/android_voice_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('eyecon/voice');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<List<String>?> listen() =>
      AndroidVoiceInput().listen(languageTag: 'tr-TR', prompt: 'Söyleyin');

  test('voice commands are off this semester (SRS 2.6.6)', () {
    expect(voiceCommandsEnabled, isFalse);
  });

  test('passes the language and the prompt, returns the guesses', () async {
    MethodCall? seen;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return ['nesne tanı', 'nesne tanım'];
    });

    expect(await listen(), ['nesne tanı', 'nesne tanım']);
    expect(seen!.method, 'listen');
    expect(seen!.arguments, {'language': 'tr-TR', 'prompt': 'Söyleyin'});
  });

  test('closed, not available and failing', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => <String>[]);
    expect(await listen(), isEmpty);

    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await listen(), isNull);

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'x'),
    );
    expect(await listen(), isNull);

    messenger.setMockMethodCallHandler(channel, null);
    expect(await listen(), isNull);
  });
}
