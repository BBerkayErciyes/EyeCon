import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/data/speech/flutter_tts_engine.dart';

const _channel = MethodChannel('flutter_tts');

/// The plugin's own `setIosAudioCategory` does nothing unless the test host is
/// iOS, so the request is recorded here instead of on the channel.
class _CategoryRecordingTts extends FlutterTts {
  final List<MethodCall> calls;
  final bool fails;

  _CategoryRecordingTts(this.calls, {this.fails = false});

  @override
  Future<dynamic> setIosAudioCategory(
    IosTextToSpeechAudioCategory category,
    List<IosTextToSpeechAudioCategoryOptions> options, [
    IosTextToSpeechAudioMode mode = IosTextToSpeechAudioMode.defaultMode,
  ]) async {
    calls.add(MethodCall('setIosAudioCategory', [category, ...options]));

    // The plugin catches PlatformException itself; anything else gets through.
    if (fails) throw MissingPluginException();

    return 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late dynamic languageAvailable;
  late dynamic engines;
  late bool enginesThrow;
  late bool enginesMissing;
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
    enginesMissing = false;

    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);

      switch (call.method) {
        case 'isLanguageAvailable':
          return languageAvailable;
        case 'getEngines':
          if (enginesThrow) throw PlatformException(code: 'error');
          if (enginesMissing) throw MissingPluginException();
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

    test('Android: a missing engine list is still unavailable', () async {
      enginesMissing = true;

      expect(await engine.checkStatus(), TtsStatus.unavailable);
    });
  });

  group('iOS', () {
    FlutterTtsEngine make({bool isIOS = true}) =>
        FlutterTtsEngine(tts: _CategoryRecordingTts(calls), isIOS: isIOS);

    Future<void> speakOnce(FlutterTtsEngine engine, String text) async {
      final speaking = engine.speak(text);
      await pumpEventQueue();
      await nativeEvent('speak.onComplete');
      await speaking;
    }

    test('getEngines is not implemented: ready, language checked', () async {
      enginesMissing = true;

      expect(await make().checkStatus(), TtsStatus.ready);
      expect(methodNames(), ['isLanguageAvailable']);
    });

    test('a missing language voice is still reported', () async {
      enginesMissing = true;
      languageAvailable = false;

      expect(await make().checkStatus(), TtsStatus.languageMissing);
    });

    test('speech uses the playback category (heard with the silent switch), '
        'set once before the first utterance', () async {
      final ios = make();

      await speakOnce(ios, 'bir');
      await speakOnce(ios, 'iki');

      final category = calls.singleWhere(
        (c) => c.method == 'setIosAudioCategory',
      );

      expect(category.arguments, [
        IosTextToSpeechAudioCategory.playback,
        IosTextToSpeechAudioCategoryOptions.duckOthers,
      ]);
      expect(
        methodNames().indexOf('setIosAudioCategory'),
        lessThan(methodNames().indexOf('speak')),
      );
    });

    test('speech continues when the audio category cannot be set', () async {
      final ios = FlutterTtsEngine(
        tts: _CategoryRecordingTts(calls, fails: true),
        isIOS: true,
      );

      await speakOnce(ios, 'bir');

      expect(methodNames(), containsAllInOrder(['setLanguage', 'speak']));
    });

    test('Android never touches the audio category', () async {
      await speakOnce(make(isIOS: false), 'bir');

      expect(methodNames(), isNot(contains('setIosAudioCategory')));
    });
  });
}
