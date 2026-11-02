import '../../application/bench/benchmark_controller.dart';
import '../../application/bench/model_benchmark.dart';
import '../../domain/entities/model_profile.dart';
import '../../domain/services/image_orientation.dart';
import 'jpeg_normalizer.dart';
import 'phone_camera_adapter.dart';

/// Benchmark için gerçek kamera: seçili çözünürlükte yakalar, uygulamadaki gibi
/// dik hale getirir ve yakalama süresini ölçer.
class CameraBenchSource implements BenchCamera {
  final CapturePreset preset;
  final PhoneCameraDriver _driver;

  FrameNormalizer? _normalizer;

  CameraBenchSource(this.preset, {PhoneCameraDriver? driver})
      : _driver = driver ?? CameraPackageDriver(preset: resolutionFor(preset));

  @override
  Future<void> open() async {
    await _driver.open();

    _normalizer = jpegNormalizer(
      sensorRotation: sensorRotationToUpright(
        sensorOrientation: _driver.sensorOrientation,
        deviceDegrees: 0,
      ),
    );
  }

  @override
  Future<BenchFrame> next() async {
    final watch = Stopwatch()..start();
    final raw = await _driver.capture();

    watch.stop();

    final upright = await _normalizer!(raw);

    return BenchFrame(
      upright.bytes,
      capture: watch.elapsed,
      width: upright.width,
      height: upright.height,
    );
  }

  @override
  Future<void> close() => _driver.close();
}
