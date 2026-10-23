import 'package:vibration/vibration.dart';

import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';

/// `vibration` paketini saran en ince katman; testlerde sahtesi kullanılır.
abstract class PhoneVibrator {
  Future<bool> hasVibrator();

  Future<bool> hasAmplitudeControl();

  /// Android biçimi: `pattern` = [bekleme, açık, kapalı, açık, ...] (ms);
  /// `intensities` boş değilse `pattern` ile aynı uzunluktadır.
  Future<void> vibrate({
    required List<int> pattern,
    required List<int> intensities,
  });
}

class VibrationPackageVibrator implements PhoneVibrator {
  @override
  Future<bool> hasVibrator() async => await Vibration.hasVibrator() == true;

  @override
  Future<bool> hasAmplitudeControl() async =>
      await Vibration.hasAmplitudeControl() == true;

  @override
  Future<void> vibrate({
    required List<int> pattern,
    required List<int> intensities,
  }) {
    return Vibration.vibrate(pattern: pattern, intensities: intensities);
  }
}

class PhoneHapticPatterns {
  /// Tehlike: üç kısa darbe ve uzun bir bitiş.
  final List<int> danger;

  /// Uyarı: çift darbe.
  final List<int> warning;

  /// Aranan eşya bulundu: tek uzun titreşim (diğerlerinden kolay ayırt edilir).
  final List<int> found;

  const PhoneHapticPatterns({
    this.danger = const [0, 90, 60, 90, 60, 90, 60, 250],
    this.warning = const [0, 150, 120, 150],
    this.found = const [0, 500],
  });
}

// Sıra önemlidir: daha yüksek indeks, süren daha düşük bir titreşimi keser
// ama tersi olmaz.
enum _Level { warning, found, danger }

/// ESP32 motor komutlarını telefonun kendi titreşimine çevirir. Telefonda
/// sol/sağ ayrımı yoktur; yalnızca üç desen vardır:
/// `rapid`/`continuous` → tehlike, `pulse` → aranan eşya bulundu,
/// diğerleri (`doublePulse`) → uyarı.
///
/// Süren daha güçlü bir titreşim, daha zayıf bir komutla kesilmez.
class PhoneHapticAdapter implements HapticPort {
  final PhoneVibrator _vibrator;
  final PhoneHapticPatterns _patterns;
  final DateTime Function() _clock;

  Future<bool>? _hasVibrator;
  Future<bool>? _hasAmplitude;

  DateTime _busyUntil = DateTime.fromMillisecondsSinceEpoch(0);
  _Level _busyLevel = _Level.warning;

  PhoneHapticAdapter({
    PhoneVibrator? vibrator,
    PhoneHapticPatterns patterns = const PhoneHapticPatterns(),
    DateTime Function()? clock,
  })  : _vibrator = vibrator ?? VibrationPackageVibrator(),
        _patterns = patterns,
        _clock = clock ?? DateTime.now;

  @override
  Future<void> send(HapticCommand command) async {
    if (!await (_hasVibrator ??= _vibrator.hasVibrator())) {
      throw StateError('Bu cihazda titreşim motoru yok.');
    }

    final level = _levelOf(command.pattern);
    final now = _clock();

    if (now.isBefore(_busyUntil) && level.index < _busyLevel.index) return;

    final pattern = _patternFor(level);
    final intensities = await (_hasAmplitude ??= _vibrator.hasAmplitudeControl())
        ? _intensitiesFor(pattern, command.intensity)
        : const <int>[];

    await _vibrator.vibrate(pattern: pattern, intensities: intensities);

    final total = pattern.fold<int>(0, (sum, ms) => sum + ms);

    _busyUntil = now.add(Duration(milliseconds: total));
    _busyLevel = level;
  }

  _Level _levelOf(HapticPattern pattern) {
    switch (pattern) {
      case HapticPattern.rapid:
      case HapticPattern.continuous:
        return _Level.danger;
      case HapticPattern.pulse:
        return _Level.found;
      case HapticPattern.doublePulse:
        return _Level.warning;
    }
  }

  List<int> _patternFor(_Level level) {
    switch (level) {
      case _Level.danger:
        return _patterns.danger;
      case _Level.found:
        return _patterns.found;
      case _Level.warning:
        return _patterns.warning;
    }
  }

  /// Açık aralıklar (tek indeksler) komutun şiddetiyle, bekleme ve kapalı
  /// aralıklar 0 ile titrer.
  List<int> _intensitiesFor(List<int> pattern, int intensity) {
    final amplitude = intensity.clamp(1, 255);

    return [
      for (var i = 0; i < pattern.length; i++) i.isOdd ? amplitude : 0,
    ];
  }
}
