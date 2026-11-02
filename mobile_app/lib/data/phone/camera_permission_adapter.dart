import 'package:camera/camera.dart';

import '../../domain/ports/background_ports.dart';

/// Kamera iznini, kamerayı kısaca açıp kapatarak (eklenti izin penceresini
/// kendisi gösterir) ister. Kamera bulunamazsa ya da izin reddedilirse false.
class CameraPermissionAdapter implements CameraPermissionPort {
  @override
  Future<bool> request() async {
    CameraController? controller;

    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) return false;

      controller = CameraController(
        cameras.first,
        ResolutionPreset.low,
        enableAudio: false,
      );
      await controller.initialize();

      return true;
    } on CameraException {
      return false;
    } catch (_) {
      return false;
    } finally {
      try {
        await controller?.dispose();
      } catch (_) {
        // Kapatma hatası izin sonucunu etkilemez.
      }
    }
  }
}
