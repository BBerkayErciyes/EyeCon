import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/data/device/device_signal_source.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/data/mocks/mock_device_ports.dart';
import 'package:mobile_app/data/phone/phone_camera_adapter.dart';
import 'package:mobile_app/data/phone/phone_haptic_adapter.dart';
import 'package:mobile_app/data/phone/vision_distance_estimator.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerFor(AppEnvironment? environment) {
    return ProviderContainer(
      overrides: [
        if (environment != null)
          appEnvironmentProvider.overrideWithValue(environment),
      ],
    );
  }

  test('ortam verilmezse varsayılan phone\'dur', () {
    final container = containerFor(null);
    addTearDown(container.dispose);

    expect(container.read(appEnvironmentProvider), AppEnvironment.phone);
  });

  test(
    'phone: kamera, titreşim ve mesafe tahmincisi telefon adaptörleridir',
    () {
      final container = containerFor(AppEnvironment.phone);
      addTearDown(container.dispose);

      final frameSource = container.read(frameSourceProvider);
      final signalSource = container.read(signalSourceProvider);
      final distanceSensor = container.read(distanceSensorProvider);
      final detector = container.read(objectDetectorProvider);

      expect(frameSource, isA<PhoneCameraAdapter>());
      expect(container.read(hapticProvider), isA<PhoneHapticAdapter>());
      expect(distanceSensor, isA<VisionBasedDistanceEstimator>());

      // Aynı örnekler paylaşılır: kare kaynağı = sinyal kaynağı,
      // mesafe sensörü = pipeline'ın kullandığı dedektör.
      expect(identical(frameSource, signalSource), isTrue);
      expect(identical(distanceSensor, detector), isTrue);
    },
  );

  test('phone: gözlük olmadığından bağlantı her zaman bağlıdır', () {
    final container = containerFor(AppEnvironment.phone);
    addTearDown(container.dispose);

    expect(
      container.read(deviceConnectionProvider).state,
      DeviceConnectionState.connected,
    );
  });

  test(
    'mock: senaryo motoru adaptörleri kullanılır, telefon adaptörleri değil',
    () {
      final container = containerFor(AppEnvironment.mock);
      addTearDown(container.dispose);

      expect(container.read(frameSourceProvider), isA<MockFrameSource>());
      expect(container.read(distanceSensorProvider), isA<MockDistanceSensor>());
      expect(container.read(hapticProvider), isA<MockHapticDriver>());
      expect(
        container.read(objectDetectorProvider),
        isNot(isA<VisionBasedDistanceEstimator>()),
      );
    },
  );

  test(
    'device: "Yeniden dene" sinyal kaynağının retry\'ıdır (önce ağa katılır)',
    () {
      final container = containerFor(AppEnvironment.device);
      addTearDown(container.dispose);

      final source = container.read(signalSourceProvider);

      expect(source, isA<DeviceSignalSource>());
      expect(
        container.read(deviceRetryProvider),
        (source as DeviceSignalSource).retry,
      );
    },
  );

  test('phone ve mock: "Yeniden dene" yoktur', () {
    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      final container = containerFor(environment);
      addTearDown(container.dispose);

      expect(container.read(deviceRetryProvider), isNull);
    }
  });
}
