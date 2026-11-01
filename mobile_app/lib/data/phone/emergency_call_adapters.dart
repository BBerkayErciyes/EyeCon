import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/entities/device_events.dart';
import '../../domain/ports/emergency_call_port.dart';

/// Android: `MainActivity` kanalı `ACTION_CALL` ile onaysız arar. `CALL_PHONE`
/// izni yoksa çeviriciyi numarayla açar (`awaitingUser`), böylece SOS yine de
/// kullanıcıya bir adım uzaklıkta kalır.
class AndroidCallAdapter implements EmergencyCallPort {
  static const MethodChannel defaultChannel =
      MethodChannel('eyecon/emergency_call');

  final MethodChannel _channel;

  AndroidCallAdapter({MethodChannel? channel})
      : _channel = channel ?? defaultChannel;

  @override
  Future<bool> hasPermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> prepare() async {
    try {
      return await _channel.invokeMethod<bool>('prepare') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<SosOutcome> call(String number) async {
    try {
      final result = await _channel.invokeMethod<String>(
        'call',
        {'number': number},
      );

      switch (result) {
        case 'placed':
          return SosOutcome.callPlaced;
        case 'dialer':
          return SosOutcome.awaitingUser;
        default:
          return SosOutcome.failed;
      }
    } on PlatformException {
      return SosOutcome.failed;
    } on MissingPluginException {
      return SosOutcome.failed;
    }
  }
}

/// iOS: uygulama onaysız arama yapamaz; `tel:` sistem onay ekranını açar ve
/// kullanıcı "Ara"ya basana kadar arama başlamaz.
class IosCallAdapter implements EmergencyCallPort {
  final Future<bool> Function(Uri uri) _launch;

  IosCallAdapter({Future<bool> Function(Uri uri)? launcher})
      : _launch = launcher ?? ((uri) => launchUrl(uri));

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<SosOutcome> call(String number) async {
    try {
      final opened = await _launch(Uri(scheme: 'tel', path: number));

      return opened ? SosOutcome.awaitingUser : SosOutcome.failed;
    } catch (_) {
      return SosOutcome.failed;
    }
  }
}

/// Telefon platformu olmayan ortamlar (masaüstü, web).
class UnsupportedCallAdapter implements EmergencyCallPort {
  const UnsupportedCallAdapter();

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<bool> prepare() async => false;

  @override
  Future<SosOutcome> call(String number) async => SosOutcome.failed;
}
