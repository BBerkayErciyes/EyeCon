import 'package:flutter/services.dart';

import '../../domain/localization/app_language.dart';
import '../../domain/ports/background_ports.dart';

/// Android ön plan servisi ve bildirim izni (`MainActivity`, kanal
/// `eyecon/background`). Kanal yoksa (eklenti/platform yok) hata atmaz:
/// başlatma `false`, izin `denied` döner.
class AndroidBackgroundAdapter
    implements
        BackgroundServicePort,
        NotificationPermissionPort,
        BatteryOptimizationPort {
  static const MethodChannel defaultChannel = MethodChannel(
    'eyecon/background',
  );

  final MethodChannel _channel;

  /// Whether the run uses real glasses; only changes the notification text.
  final bool Function() _glasses;

  AndroidBackgroundAdapter({MethodChannel? channel, bool Function()? glasses})
    : _channel = channel ?? defaultChannel,
      _glasses = glasses ?? (() => false);

  @override
  Future<bool> start() async {
    try {
      return await _channel.invokeMethod<bool>('start', {
            'glasses': _glasses(),
            // Notification text only; a language switch shows at the next start.
            'english': L10n.isEnglish,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Kapatma sırasında hata temizliği durdurmamalı.
    } on MissingPluginException {
      // Platform yok.
    }
  }

  @override
  Future<NotificationPermission> status() async {
    try {
      switch (await _channel.invokeMethod<String>('notificationStatus')) {
        case 'granted':
          return NotificationPermission.granted;
        case 'notRequired':
          return NotificationPermission.notRequired;
        default:
          return NotificationPermission.denied;
      }
    } on PlatformException {
      return NotificationPermission.denied;
    } on MissingPluginException {
      return NotificationPermission.denied;
    }
  }

  @override
  Future<bool> request() async {
    try {
      return await _channel.invokeMethod<bool>('requestNotification') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<BatteryOptimization> optimizationStatus() async => _batteryStatus();

  Future<BatteryOptimization> _batteryStatus() async {
    try {
      switch (await _channel.invokeMethod<String>(
        'batteryOptimizationStatus',
      )) {
        case 'exempt':
          return BatteryOptimization.exempt;
        case 'notRequired':
          return BatteryOptimization.notRequired;
        default:
          return BatteryOptimization.restricted;
      }
    } on PlatformException {
      return BatteryOptimization.restricted;
    } on MissingPluginException {
      return BatteryOptimization.restricted;
    }
  }

  @override
  Future<bool> requestExemption() async {
    try {
      return await _channel.invokeMethod<bool>('requestBatteryExemption') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Android dışı platformlar ve testler: servis yok, izin gerekmez.
class NoBackgroundSupport
    implements
        BackgroundServicePort,
        NotificationPermissionPort,
        BatteryOptimizationPort {
  const NoBackgroundSupport();

  @override
  Future<bool> start() async => false;

  @override
  Future<void> stop() async {}

  @override
  Future<NotificationPermission> status() async =>
      NotificationPermission.notRequired;

  @override
  Future<bool> request() async => true;

  @override
  Future<BatteryOptimization> optimizationStatus() async =>
      BatteryOptimization.notRequired;

  @override
  Future<bool> requestExemption() async => true;
}
