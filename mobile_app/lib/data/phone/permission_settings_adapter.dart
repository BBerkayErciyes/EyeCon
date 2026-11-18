import 'package:flutter/services.dart';

import '../../domain/ports/background_ports.dart';

/// Android: `MainActivity` (kanal `eyecon/background`) "bir daha sorma" durumunu
/// ve uygulama ayarları sayfasını verir. Kanal yoksa hata atmaz.
class AndroidPermissionSettings implements PermissionSettingsPort {
  final MethodChannel _channel;

  AndroidPermissionSettings({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('eyecon/background');

  @override
  Future<bool> isPermanentlyDenied(
    AppPermission permission, {
    bool assumeAsked = false,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('permissionPermanentlyDenied', {
            'permission': permission.name,
            'assumeAsked': assumeAsked,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Android dışı platformlar ve testler.
class NoPermissionSettings implements PermissionSettingsPort {
  const NoPermissionSettings();

  @override
  Future<bool> isPermanentlyDenied(
    AppPermission permission, {
    bool assumeAsked = false,
  }) async => false;

  @override
  Future<bool> openAppSettings() async => false;
}
