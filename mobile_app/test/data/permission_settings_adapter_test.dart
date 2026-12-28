import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/data/phone/permission_settings_adapter.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';

void main() {
  group('IosPermissionSettings', () {
    test('opens the app page in Settings', () async {
      Uri? opened;
      final settings = IosPermissionSettings(
        launcher: (uri) async {
          opened = uri;
          return true;
        },
      );

      expect(await settings.openAppSettings(), isTrue);
      expect(opened.toString(), 'app-settings:');
    });

    test('a page that does not open is false, never an error', () async {
      expect(
        await IosPermissionSettings(
          launcher: (_) async => false,
        ).openAppSettings(),
        isFalse,
      );
      expect(
        await IosPermissionSettings(
          launcher: (_) async => throw StateError('x'),
        ).openAppSettings(),
        isFalse,
      );
    });

    test('permanently denied only right after a refused request', () async {
      final settings = IosPermissionSettings(launcher: (_) async => true);

      expect(await settings.isPermanentlyDenied(AppPermission.camera), isFalse);
      expect(
        await settings.isPermanentlyDenied(
          AppPermission.camera,
          assumeAsked: true,
        ),
        isTrue,
      );
    });
  });
}
