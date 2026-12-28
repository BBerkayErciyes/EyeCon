import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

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

/// iOS: the app's own page in the Settings app.
class IosPermissionSettings implements PermissionSettingsPort {
  final Future<bool> Function(Uri uri) _launch;

  IosPermissionSettings({Future<bool> Function(Uri uri)? launcher})
    : _launch = launcher ?? ((uri) => launchUrl(uri));

  /// iOS shows a permission dialog only once, so a refusal of a request that was
  /// just made is permanent. Without a request the state is unknown.
  @override
  Future<bool> isPermanentlyDenied(
    AppPermission permission, {
    bool assumeAsked = false,
  }) async => assumeAsked;

  @override
  Future<bool> openAppSettings() async {
    try {
      return await _launch(Uri.parse('app-settings:'));
    } catch (_) {
      return false;
    }
  }
}

/// Android ve iOS dışı platformlar ve testler.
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
