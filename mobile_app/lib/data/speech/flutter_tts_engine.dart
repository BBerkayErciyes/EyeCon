import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_tts/flutter_tts.dart';

import '../../domain/localization/app_language.dart';
import '../../domain/ports/tts_port.dart';

class TtsConfig {
  /// A fixed speech language; null follows the app language ([L10n]).
  final String? language;

  /// Android'de 0.5 normal hızdır (eklenti değeri 2 ile çarpar); 0.65 ≈ 1.3×.
  final double speechRate;
  final double volume;
  final double pitch;

  const TtsConfig({
    this.language,
    this.speechRate = 0.65,
    this.volume = 1.0,
    this.pitch = 1.0,
  });
}

/// `flutter_tts` ile `TtsPort`. `speak`, konuşma bitince, iptal edilince veya
/// hata olunca tamamlanır (port sözleşmesi).
class FlutterTtsEngine implements TtsPort {
  final FlutterTts _tts;
  final TtsConfig _config;
  final bool _isIOS;

  /// Kullanıcı ayarı; başlangıçta `TtsConfig` değerleri.
  late double _rate = _config.speechRate;
  late double _volume = _config.volume;
  String? _voice;

  Future<void>? _configuring;

  /// The language last given to the engine.
  String? _appliedLanguage;

  String get _language => _config.language ?? L10n.current.tag;
  Completer<void>? _utterance;
  final StreamController<TtsEvent> _events = StreamController.broadcast();

  @override
  Stream<TtsEvent> get events => _events.stream;

  void _emit(TtsEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Native end of an utterance (complete, cancel or error).
  void _nativeFinished() {
    _emit(const TtsEvent(TtsEventKind.finished, 1));
    _finishUtterance();
  }

  FlutterTtsEngine({
    FlutterTts? tts,
    TtsConfig config = const TtsConfig(),
    bool? isIOS,
  }) : _tts = tts ?? FlutterTts(),
       _config = config,
       _isIOS = isIOS ?? Platform.isIOS;

  /// Başarısız olursa bir sonraki çağrıda yeniden denenir.
  Future<void> initialize() {
    return _configuring ??= _configure().catchError((Object error) {
      _configuring = null;
      throw error;
    });
  }

  @override
  Future<TtsStatus> checkStatus() async {
    try {
      // The plugin has no engine list on iOS (the call throws there), and the
      // system speech engine is always present.
      if (!_isIOS) {
        final engines = await _tts.getEngines;

        if (engines is List && engines.isEmpty) return TtsStatus.engineMissing;
      }

      final available = await _tts.isLanguageAvailable(_language);

      return _isTrue(available) ? TtsStatus.ready : TtsStatus.languageMissing;
    } catch (_) {
      return TtsStatus.unavailable;
    }
  }

  bool _isTrue(dynamic value) => value == true || value == 1;

  Future<void> _configure() async {
    _tts
      ..setStartHandler(() => _emit(const TtsEvent(TtsEventKind.started)))
      ..setProgressHandler((String text, int start, int end, String word) {
        if (text.isEmpty) return;

        _emit(
          TtsEvent(TtsEventKind.progress, (end / text.length).clamp(0.0, 1.0)),
        );
      })
      ..setCompletionHandler(_nativeFinished)
      ..setCancelHandler(_nativeFinished)
      ..setErrorHandler((Object? _) => _nativeFinished());

    if (_isIOS) await _useIosPlaybackSession();

    await _applyLanguage();
    await _tts.setSpeechRate(_rate);
    await _tts.setVolume(_volume);
    await _tts.setPitch(_config.pitch);
  }

  /// The default audio session is silenced by the ring/silent switch,
  /// "playback" is not. Ducking other audio matches the "may duck" audio focus
  /// Android uses.
  Future<void> _useIosPlaybackSession() async {
    try {
      await _tts.setIosAudioCategory(IosTextToSpeechAudioCategory.playback, [
        IosTextToSpeechAudioCategoryOptions.duckOthers,
      ]);
    } catch (_) {
      // Speech goes on in the default session; only the switch mutes it.
    }
  }

  Future<void> _applyLanguage() async {
    final language = _language;
    final available = await _tts.isLanguageAvailable(language);

    if (!_isTrue(available)) {
      throw StateError('$language metin okuma sesi cihazda yüklü değil.');
    }

    await _tts.setLanguage(language);
    _appliedLanguage = language;
    await _applyVoice();
  }

  /// A voice that is gone or belongs to the other language leaves the default
  /// voice of the language.
  Future<void> _applyVoice() async {
    final voice = _voice;

    if (voice == null) return;

    try {
      for (final v in await _languageVoices()) {
        if (v['name'] == voice) {
          await _tts.setVoice({'name': voice, 'locale': v['locale']!});
        }
      }
    } catch (_) {
      // The default voice keeps speaking.
    }
  }

  Future<List<Map<String, String>>> _languageVoices() async {
    final all = await _tts.getVoices;

    if (all is! List) return const [];

    final code = _language.split('-').first.toLowerCase();

    return [
      for (final raw in all.whereType<Map<Object?, Object?>>())
        if ('${raw['locale']}'.toLowerCase().split(RegExp('[-_]')).first ==
                code &&
            raw['name'] != null &&
            '${raw['network_required']}' != '1' &&
            !'${raw['features']}'.contains('notInstalled'))
          {'name': '${raw['name']}', 'locale': '${raw['locale']}'},
    ]..sort((a, b) => a['name']!.compareTo(b['name']!));
  }

  @override
  Future<List<String>> voices() async {
    try {
      return [for (final v in await _languageVoices()) v['name']!];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> speak(String text) async {
    await initialize();

    // The user may have switched the language since the last utterance.
    if (_appliedLanguage != _language) await _applyLanguage();

    // Önceki konuşma bitmediyse onu serbest bırak.
    _finishUtterance();

    final utterance = Completer<void>();
    _utterance = utterance;

    final result = await _tts.speak(text, focus: true);

    // Android başarıda 1 döner; aksi halde bitiş olayı gelmeyebilir.
    if (result != 1) _finishUtterance();

    return utterance.future;
  }

  /// İlk konuşmadan önce çağrılırsa değerler başlangıç yapılandırmasında
  /// uygulanır; sonra çağrılırsa motora hemen iletilir.
  @override
  Future<void> configure({
    required double rate,
    required double volume,
    String? voice,
  }) async {
    final voiceChanged = voice != _voice;

    _rate = rate;
    _volume = volume;
    _voice = voice;

    final configuring = _configuring;

    if (configuring == null) return;

    try {
      await configuring;
      await _tts.setSpeechRate(rate);
      await _tts.setVolume(volume);

      // Setting the language again also brings its default voice back.
      if (voiceChanged) await _applyLanguage();
    } catch (_) {
      // Başlatma başarısızsa değerler bir sonraki denemede kullanılır.
    }
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
    _finishUtterance();
  }

  void _finishUtterance() {
    final utterance = _utterance;
    _utterance = null;

    if (utterance != null && !utterance.isCompleted) utterance.complete();
  }
}
