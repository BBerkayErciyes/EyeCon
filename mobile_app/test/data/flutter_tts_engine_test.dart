import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/data/speech/flutter_tts_engine.dart';

const _channel = MethodChannel('flutter_tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late dynamic languageAvailable;
  late dynamic engines;
  late bool enginesThrow;
  late FlutterTtsEngine engine;

  Future<void> nativeEvent(String method) async {
    await messenger.handlePlatformMessage(
      'flutter_tts',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, null)),
      (_) {},
    );
  }

  setUp(() {
    calls = [];
    languageAvailable = true;
    engines = ['com.google.android.tts'];
    enginesThrow = false;

    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);

      switch (call.method) {
        case 'isLanguageAvailable':
          return languageAvailable;
        case 'getEngines':
          if (enginesThrow) throw PlatformException(code: 'error');
          return engines;
        default:
          return 1;
      }
    });

    engine = FlutterTtsEngine();
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  List<String> methodNames() => calls.map((c) => c.method).toList();

  test(
    'tr-TR ve 1.3× hızla yapılandırılır, konuşma bitişte tamamlanır',
    () async {
      var finished = false;
      final speaking = engine.speak('merhaba').then((_) => finished = true);

      await pumpEventQueue();

      final language = calls.firstWhere((c) => c.method == 'setLanguage');
      final rate = calls.firstWhere((c) => c.method == 'setSpeechRate');

      expect(language.arguments, 'tr-TR');
      expect(rate.arguments, 0.65);
      expect(
        methodNames().indexOf('setLanguage'),
        lessThan(methodNames().indexOf('speak')),
      );
      expect(finished, isFalse);

      await nativeEvent('speak.onComplete');
      await speaking;

      expect(finished, isTrue);
    },
  );

  test('stop() devam eden konuşmayı hemen tamamlar', () async {
    final speaking = engine.speak('uzun bir cümle');
    await pumpEventQueue();

    await engine.stop();
    await speaking;

    expect(methodNames(), contains('stop'));
  });

  test('iptal ve hata olayları da konuşmayı tamamlar', () async {
    final first = engine.speak('bir');
    await pumpEventQueue();
    await nativeEvent('speak.onCancel');
    await first;

    final second = engine.speak('iki');
    await pumpEventQueue();
    await nativeEvent('speak.onError');
    await second;
  });

  test(
    'configure: ilk konuşmadan önce çağrılırsa başlangıçta uygulanır',
    () async {
      await engine.configure(rate: 0.9, volume: 0.4);

      final speaking = engine.speak('merhaba');
      await pumpEventQueue();
      await nativeEvent('speak.onComplete');
      await speaking;

      expect(
        calls.firstWhere((c) => c.method == 'setSpeechRate').arguments,
        0.9,
      );
      expect(calls.firstWhere((c) => c.method == 'setVolume').arguments, 0.4);
    },
  );

  test(
    'configure: başlatıldıktan sonra hız ve ses motora hemen iletilir',
    () async {
      final speaking = engine.speak('merhaba');
      await pumpEventQueue();
      await nativeEvent('speak.onComplete');
      await speaking;
      calls.clear();

      await engine.configure(rate: 0.5, volume: 0.7);

      expect(calls.map((c) => '${c.method}:${c.arguments}'), [
        'setSpeechRate:0.5',
        'setVolume:0.7',
      ]);
    },
  );

  test('yapılandırma yalnızca bir kez yapılır', () async {
    for (final text in ['bir', 'iki']) {
      final speaking = engine.speak(text);
      await pumpEventQueue();
      await nativeEvent('speak.onComplete');
      await speaking;
    }

    expect(methodNames().where((m) => m == 'setLanguage'), hasLength(1));
    expect(methodNames().where((m) => m == 'speak'), hasLength(2));
  });

  test(
    'Türkçe ses yüklü değilse hata verir ve sonra yeniden denenebilir',
    () async {
      languageAvailable = false;

      await expectLater(engine.speak('merhaba'), throwsStateError);

      languageAvailable = true;

      final speaking = engine.speak('merhaba');
      await pumpEventQueue();
      await nativeEvent('speak.onComplete');
      await speaking;

      expect(methodNames(), contains('speak'));
    },
  );

  group('checkStatus', () {
    test('motor ve Türkçe ses varsa ready', () async {
      expect(await engine.checkStatus(), TtsStatus.ready);
    });

    test('motor yoksa engineMissing', () async {
      engines = <String>[];

      expect(await engine.checkStatus(), TtsStatus.engineMissing);
    });

    test('Türkçe ses yoksa languageMissing', () async {
      languageAvailable = false;

      expect(await engine.checkStatus(), TtsStatus.languageMissing);
    });

    test('sorgu hata verirse unavailable (istisna fırlatmaz)', () async {
      enginesThrow = true;

      expect(await engine.checkStatus(), TtsStatus.unavailable);
    });
  });
}
