import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/speech/speech_activity.dart';
import 'package:mobile_app/data/speech/flutter_tts_engine.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';

import '../fakes/fakes.dart';

const _channel = MethodChannel('flutter_tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpeechActivity', () {
    test('event mapping: started, progress, finished', () {
      var a = const SpeechActivity();

      a = a.apply(const TtsEvent(TtsEventKind.started));
      expect((a.speaking, a.progress), (true, 0.0));

      a = a.apply(const TtsEvent(TtsEventKind.progress, 0.4));
      expect((a.speaking, a.progress), (true, 0.4));

      a = a.apply(const TtsEvent(TtsEventKind.progress, 7));
      expect(a.progress, 1.0, reason: 'clamped');

      a = a.apply(const TtsEvent(TtsEventKind.finished, 1));
      expect((a.speaking, a.progress), (false, 0.0));
    });

    test('providers follow the TTS events; fake default is silent', () async {
      final tts = FakeTts();
      final container = ProviderContainer(
        overrides: [ttsProvider.overrideWithValue(tts)],
      );
      addTearDown(container.dispose);

      expect(container.read(isSpeakingProvider), isFalse);
      expect(container.read(readingProgressProvider), 0.0);

      container.listen(speechActivityProvider, (_, _) {});
      tts.eventsController.add(const TtsEvent(TtsEventKind.started));
      tts.eventsController.add(const TtsEvent(TtsEventKind.progress, 0.5));
      await pumpEventQueue();

      expect(container.read(isSpeakingProvider), isTrue);
      expect(container.read(speechActivityProvider).progress, 0.5);
      expect(
        container.read(readingProgressProvider),
        0.0,
        reason: 'ocr okuması değil',
      );

      tts.eventsController.add(const TtsEvent(TtsEventKind.finished, 1));
      await pumpEventQueue();

      expect(container.read(isSpeakingProvider), isFalse);
    });
  });

  group('FlutterTtsEngine events', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<void> native(String method, [Object? args]) =>
        messenger.handlePlatformMessage(
          'flutter_tts',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          ),
          (_) {},
        );

    setUp(
      () => messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'getEngines') return ['e'];
        if (call.method == 'isLanguageAvailable') return true;

        return 1;
      }),
    );
    tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    test('start, progress ratio and finish/cancel are emitted', () async {
      final engine = FlutterTtsEngine();
      final seen = <TtsEvent>[];

      engine.events.listen(seen.add);

      final speaking = engine.speak('0123456789');
      await pumpEventQueue();

      await native('speak.onStart');
      await native('speak.onProgress', {
        'text': '0123456789',
        'start': '0',
        'end': '5',
        'word': '01234',
      });
      await native('speak.onComplete');
      await speaking;
      await pumpEventQueue();

      expect(seen.map((e) => e.kind), [
        TtsEventKind.started,
        TtsEventKind.progress,
        TtsEventKind.finished,
      ]);
      expect(seen[1].ratio, 0.5);
      expect(seen[2].ratio, 1.0);

      final second = engine.speak('x');
      await pumpEventQueue();
      await native('speak.onCancel');
      await second;
      await pumpEventQueue();

      expect(seen.last.kind, TtsEventKind.finished);
    });
  });
  group('TextReadingSpeechFlag', () {
    test(
      'only an ocr: announcement start sets it; next start or finish clears',
      () async {
        final started = StreamController<String>.broadcast();
        final events = StreamController<TtsEvent>.broadcast();
        final flag = TextReadingSpeechFlag(started.stream, events.stream);
        var last = false;

        flag.addListener((v) => last = v);
        addTearDown(() {
          flag.dispose();
          started.close();
          events.close();
        });

        started.add('left:chair');
        await pumpEventQueue();
        expect(last, isFalse);

        started.add('ocr:3');
        await pumpEventQueue();
        expect(last, isTrue);

        started.add('left:chair');
        await pumpEventQueue();
        expect(last, isFalse);

        started.add('ocr:4');
        events.add(const TtsEvent(TtsEventKind.finished, 1));
        await pumpEventQueue();
        expect(last, isFalse);
      },
    );
  });
}
