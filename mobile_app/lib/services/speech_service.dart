
import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class SpeechService {
  final stt.SpeechToText _speech = stt.SpeechToText();

  bool _initialized = false;
  bool _sessionActive = false;
  bool _resultDelivered = false;
  bool _recognitionStarted = false;

  String _lastWords = '';

  void Function(String)? _onResult;
  void Function(String)? _onListeningEnd;

  bool get isListening => _speech.isListening;

  Future<bool> initialize() async {
    if (_initialized) return true;

    _initialized = await _speech.initialize(
      debugLogging: true,
      onStatus: (status) {
        debugPrint('EYECON STT STATUS: $status');

        if (!_sessionActive) return;

        if (status == 'listening') {
          _recognitionStarted = true;
        } else if (status == 'done' ||
            status == 'notListening') {
          if (_recognitionStarted || _lastWords.isNotEmpty) {
            _finishSession('Dinleme tamamlandı.');
          } else {
            _finishSession(
              'Konuşma tanıma başlamadan kapandı.',
            );
          }
        }
      },
      onError: (error) {
        debugPrint(
          'EYECON STT ERROR: ${error.errorMsg}',
        );

        _finishSession(
          'Konuşma tanıma hatası: ${error.errorMsg}',
        );
      },
    );

    return _initialized;
  }

  void _finishSession(String reason) {
    if (!_sessionActive) return;

    _sessionActive = false;

    final words = _lastWords.trim();

    if (!_resultDelivered && words.isNotEmpty) {
      _resultDelivered = true;
      _onResult?.call(words);
    }

    _onListeningEnd?.call(
      words.isEmpty
          ? reason
          : 'Komut algılandı.',
    );
  }

  Future<void> startListening({
    required void Function(String) onResult,
    void Function(String)? onListeningEnd,
  }) async {
    final available = await initialize();

    if (!available) {
      throw StateError(
        'Speech recognition unavailable.',
      );
    }

    if (_sessionActive || _speech.isListening) return;

    _sessionActive = true;
    _recognitionStarted = false;
    _resultDelivered = false;
    _lastWords = '';

    _onResult = onResult;
    _onListeningEnd = onListeningEnd;

    try {
      await _speech.listen(
        onResult: (result) {
          if (!_sessionActive) return;

          _recognitionStarted = true;

          final words = result.recognizedWords.trim();

          debugPrint(
            'EYECON STT WORDS: $words '
            'FINAL: ${result.finalResult}',
          );

          if (words.isNotEmpty) {
            _lastWords = words;
          }

          if (words.isNotEmpty && result.finalResult) {
            _finishSession('Dinleme tamamlandı.');
          }
        },
        listenOptions: stt.SpeechListenOptions(
          localeId: 'tr_TR',
          partialResults: true,
          listenMode: stt.ListenMode.confirmation,
          listenFor: const Duration(seconds: 15),
          pauseFor: const Duration(seconds: 4),
          cancelOnError: false,
        ),
      );
    } catch (_) {
      _sessionActive = false;
      rethrow;
    }
  }

  Future<void> stopListening() async {
    _sessionActive = false;
    await _speech.cancel();
  }

  Future<void> dispose() async {
    _sessionActive = false;
    await _speech.cancel();
  }
}
