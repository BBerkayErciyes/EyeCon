import 'dart:async';

import '../entities/operating_mode.dart';

enum _BatteryLevel { normal, low, critical }

/// Mod durum makinesi (docs/architecture_plan.md §2): kullanıcı modu, pil
/// geçersiz kılmaları ve güç durumu (Grace / Active / OfflineReflex /
/// CriticalStandby / SosWindow).
///
/// Saf Dart: zamanı `clock` ve `tick()` ile alır. Gerçek cihazda yetkili olan
/// firmware'dir; bu sınıf `phone`/`mock` ortamında firmware'i taklit eder ve
/// protokolü uygulayan karşı tarafın davranış sözleşmesidir.
class ModeController {
  /// Pil eşikleri: giriş <, çıkış >= (histerezis).
  static const int lowEnter = 15;
  static const int lowExit = 18;
  static const int criticalEnter = 5;
  static const int criticalExit = 8;

  final DateTime Function() _clock;

  /// İstemcisiz Grace süresi; SosWindow'da da istemcisiz kapanma süresi.
  final Duration graceTimeout;

  /// SOS onayından sonra SosWindow'un açık kalacağı süre.
  final Duration sosLinger;

  final StreamController<ModeState> _changes =
      StreamController<ModeState>.broadcast();

  OperatingMode _user = OperatingMode.home;
  _BatteryLevel _battery = _BatteryLevel.normal;
  PowerState _power = PowerState.grace;
  bool _client = false;
  ModeCause _cause = ModeCause.boot;

  /// Grace / SosWindow sayacının başlangıcı.
  late DateTime _since;
  DateTime? _sosAckedAt;

  late ModeState _state;

  ModeController({
    DateTime Function()? clock,
    this.graceTimeout = const Duration(minutes: 2),
    this.sosLinger = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now {
    _since = _clock();
    _state = _compute();
  }

  ModeState get state => _state;

  Stream<ModeState> get changes => _changes.stream;

  bool get _modeLocked =>
      _power == PowerState.offlineReflex ||
      _power == PowerState.criticalStandby ||
      _power == PowerState.sosWindow ||
      _battery == _BatteryLevel.critical;

  /// T1-T3. Kabul edilirse true. Reddedilen: kilitli güç durumları, kritik pil,
  /// düşük pilde Full.
  bool setUserMode(OperatingMode mode, {ModeCause cause = ModeCause.phone}) {
    if (_modeLocked) return false;
    if (mode == OperatingMode.full && _battery != _BatteryLevel.normal) {
      return false;
    }

    if (mode != _user) {
      _user = mode;
      _cause = cause;
      _publish();
    }

    return true;
  }

  /// Üçlü basış: Home -> Saver -> Full -> Home; izin verilmeyenler atlanır.
  /// Yeni kullanıcı modunu döner; reddedilirse null.
  OperatingMode? cycle() {
    if (_modeLocked) return null;

    var candidate = _user;

    for (var i = 0; i < OperatingMode.values.length; i++) {
      candidate = OperatingMode
          .values[(candidate.index + 1) % OperatingMode.values.length];

      if (setUserMode(candidate, cause: ModeCause.button)) return candidate;
    }

    return null;
  }

  /// STATUS: pil yüzdesi. 255 (bilinmiyor) ve aralık dışı değerler yok sayılır.
  void onBattery(int percent) {
    if (percent < 0 || percent > 100) return;

    final previous = _battery;

    _battery = _levelFor(percent, previous);

    if (_battery == _BatteryLevel.critical) {
      if (_power != PowerState.criticalStandby &&
          _power != PowerState.sosWindow) {
        // T5: erişim noktası hemen kapanır, istemci düşer.
        _power = PowerState.criticalStandby;
        _client = false;
        _cause = ModeCause.override;
      }
    } else if (previous == _BatteryLevel.critical) {
      // T11: pil toparlandı; kullanıcı modu bellekte durur.
      _power = PowerState.grace;
      _client = false;
      _since = _clock();
      _cause = ModeCause.override;
    } else if (previous != _battery) {
      _cause = ModeCause.override;
    }

    _publish();
  }

  _BatteryLevel _levelFor(int percent, _BatteryLevel previous) {
    if (percent < criticalEnter) return _BatteryLevel.critical;

    if (previous == _BatteryLevel.critical && percent < criticalExit) {
      return _BatteryLevel.critical;
    }

    if (percent < lowEnter) return _BatteryLevel.low;

    final wasLow = previous != _BatteryLevel.normal;

    if (wasLow && percent < lowExit) return _BatteryLevel.low;

    return _BatteryLevel.normal;
  }

  void onClientConnected() {
    switch (_power) {
      case PowerState.grace:
        _power = PowerState.active;
        _client = true;
        _cause = ModeCause.sync;
      case PowerState.sosWindow:
        _client = true;
      case PowerState.active:
      case PowerState.offlineReflex:
      case PowerState.criticalStandby:
        // Erişim noktası kapalıyken istemci olayı anlamsızdır.
        return;
    }

    _publish();
  }

  void onClientLost() {
    if (!_client) return;

    _client = false;
    _since = _clock();

    if (_power == PowerState.active) {
      _power = PowerState.grace;
      _cause = ModeCause.sync;
    }

    _publish();
  }

  /// Düğmeye basıldı. Uyandırma sayıldıysa true (basış hareket olarak
  /// raporlanmaz).
  bool onButtonPress() {
    switch (_power) {
      case PowerState.offlineReflex:
        // T8: erişim noktası açılır, önceki kullanıcı modu geri gelir.
        _power = PowerState.grace;
        _client = false;
        _since = _clock();
        _cause = ModeCause.button;
      case PowerState.criticalStandby:
        // T9
        _power = PowerState.sosWindow;
        _client = false;
        _since = _clock();
        _sosAckedAt = null;
        _cause = ModeCause.button;
      case PowerState.grace:
      case PowerState.active:
      case PowerState.sosWindow:
        return false;
    }

    _publish();

    return true;
  }

  void onSosAcked() {
    if (_power == PowerState.sosWindow) _sosAckedAt = _clock();
  }

  /// Zamanlayıcıları işletir (T7, T10); düzenli çağrılmalıdır.
  void tick() {
    final now = _clock();

    switch (_power) {
      case PowerState.grace:
        if (!_client && now.difference(_since) >= graceTimeout) {
          // T7
          _power = PowerState.offlineReflex;
          _cause = ModeCause.override;
        }
      case PowerState.sosWindow:
        final ackedAt = _sosAckedAt;
        final acked = ackedAt != null && now.difference(ackedAt) >= sosLinger;
        final idle = !_client && now.difference(_since) >= graceTimeout;

        if (acked || idle) {
          // T10
          _power = PowerState.criticalStandby;
          _client = false;
          _sosAckedAt = null;
          _cause = ModeCause.override;
        }
      case PowerState.active:
      case PowerState.offlineReflex:
      case PowerState.criticalStandby:
        break;
    }

    _publish();
  }

  ModeState _compute() {
    final ModeOverride overrideKind;

    if (_battery == _BatteryLevel.critical) {
      overrideKind = ModeOverride.critical;
    } else if (_power == PowerState.offlineReflex) {
      overrideKind = ModeOverride.offlineReflex;
    } else if (_battery == _BatteryLevel.low) {
      overrideKind = ModeOverride.lowBattery;
    } else {
      overrideKind = ModeOverride.none;
    }

    var effective = OperatingMode.home;

    if (_power == PowerState.active) {
      effective = _battery == _BatteryLevel.low &&
              _user == OperatingMode.full
          ? OperatingMode.saver
          : _user;
    }

    return ModeState(
      userMode: _user,
      overrideKind: overrideKind,
      power: _power,
      effective: effective,
      cause: _cause,
    );
  }

  void _publish() {
    final next = _compute();

    if (next == _state) return;

    _state = next;

    if (!_changes.isClosed) _changes.add(next);
  }

  Future<void> dispose() => _changes.close();
}
