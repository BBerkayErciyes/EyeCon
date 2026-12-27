import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/dev_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/phone_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/dev/dev_phone_vision_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/bounding_box.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/detection.dart';
import 'package:mobile_app/domain/entities/model_profile.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/dev_camera_port.dart';
import 'package:mobile_app/presentation/widgets/dev/dev_camera_panel.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _Camera implements DevCameraPort {
  final StreamController<CameraFrame> controller =
      StreamController<CameraFrame>.broadcast();
  int starts = 0;
  int stops = 0;
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Stream<CameraFrame> get frames => controller.stream;

  @override
  Future<void> start() async {
    starts++;
    _running = true;
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    stops++;
    _running = false;
  }

  @override
  Future<void> acknowledge(int sequence) async {}
}

class _Assistant extends AssistantController {
  @override
  AssistantState build() => const AssistantState(phase: AssistantPhase.idle);
}

/// Lets the camera open/close chains (several async hops) finish.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  late _Camera camera;
  late FakeDetector detector;

  setUp(() {
    camera = _Camera();
    detector = FakeDetector()
      ..autoResult = [
        const Detection(
          className: 'chair',
          confidence: 0.9,
          box: BoundingBox(left: 0.1, top: 0.2, right: 0.5, bottom: 0.8),
        ),
      ];
  });

  tearDown(() => camera.controller.close());

  Future<InMemorySettingsRepository> pump(
    WidgetTester tester, {
    UserSettings settings = const UserSettings(developerMode: true),
  }) async {
    tester.view.physicalSize = const Size(400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repository = InMemorySettingsRepository();

    await repository.save(settings);

    await tester.pumpWidget(
      ProviderScope(
        overrides: withFakeTts([
          // The reported case: glasses build, release, developer mode on, no glasses.
          appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
          debugOrProfileBuildProvider.overrideWithValue(false),
          settingsRepositoryProvider.overrideWithValue(repository),
          metricsLogProvider.overrideWithValue((_) {}),
          assistantControllerProvider.overrideWith(_Assistant.new),
          devSourceProvider.overrideWith((ref) => DevSource.phone),
          devPhoneCameraProvider.overrideWith((ref) => camera),
          sharedPhoneCameraBusyProvider.overrideWithValue(() => false),
          devPhoneDetectorProvider.overrideWith((ref) => detector),
        ]),
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: DevCameraPanel())),
        ),
      ),
    );
    await settle(tester);

    return repository;
  }

  /// Ends the panel (its snapshot timer) inside the test.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  testWidgets(
    'Telefon: kamera açılır, kare kutularla çizilir, sınıf/güven/karar listelenir',
    (tester) async {
      await pump(tester);

      expect(camera.starts, 1);

      camera.controller.add(
        CameraFrame(
          sequence: 1,
          receivedAt: DateTime(2026),
          jpegBytes: Uint8List.fromList([1, 2, 3]),
          width: 480,
          height: 640,
        ),
      );
      await settle(tester);

      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.textContaining('chair  %90'), findsOneWidget);
      expect(find.textContaining('adıyla söylenir'), findsOneWidget);
      expect(find.text('Çıkarım: 1 ms'), findsOneWidget);
      expect(find.textContaining('YOLO kutusu yok'), findsNothing);
      expect(find.textContaining('device derlemesinde'), findsNothing);
      expect(detector.seenBytes, isEmpty, reason: 'autoResult path');

      await unmount(tester);

      expect(camera.stops, 1, reason: 'leaving the screen closes the camera');
    },
  );

  testWidgets('profil seçmek kayıtlı model varyantını temizler', (
    tester,
  ) async {
    final repository = await pump(
      tester,
      settings: const UserSettings(
        developerMode: true,
        modelVariant: 'yolo26s_int8.tflite',
      ),
    );
    final button = tester.widget<SegmentedButton<ModelProfile>>(
      find.byType(SegmentedButton<ModelProfile>),
    );

    button.onSelectionChanged!({ModelProfile.accurate});
    await settle(tester);

    final saved = await repository.load();

    expect(saved.modelProfile, ModelProfile.accurate);
    expect(saved.modelProfileAuto, isFalse);
    expect(saved.modelVariant, isNull);

    await unmount(tester);
  });

  testWidgets('kaynak Mock\'a geçince telefon kamerası kapanır', (
    tester,
  ) async {
    await pump(tester);

    expect(camera.isRunning, isTrue);

    await tester.tap(find.text('Mock'));
    await settle(tester);

    expect(camera.stops, 1);
    expect(camera.isRunning, isFalse);
    expect(
      find.text('Mock kaynakta YOLO yok: kareler sahtedir.'),
      findsNothing,
      reason: 'shown only once a mock frame exists',
    );

    await unmount(tester);
  });

  testWidgets('uygulama arka plana geçince kamera kapanır, dönünce açılır', (
    tester,
  ) async {
    await pump(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await settle(tester);

    expect(camera.stops, 1);
    // No frames are drawn while hidden; the state says paused.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DevCameraPanel)),
    );

    expect(
      container.read(devPhoneVisionProvider).status,
      DevPhoneVisionStatus.paused,
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);

    expect(camera.starts, 2);

    await unmount(tester);
  });
}
