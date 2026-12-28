import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/application/dev/dataset_recorder.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/presentation/widgets/dev/dataset_record_panel.dart';

import '../support/test_container.dart';

class _Recorder extends DatasetRecorder {
  int starts = 0;
  int stops = 0;

  @override
  DatasetRecorderState build() => const DatasetRecorderState();

  @override
  Future<void> start() async {
    starts++;
    state = const DatasetRecorderState(
      recording: true,
      saved: 42,
      folder: '/files/eyecon_dataset/20261226_193005',
    );
  }

  @override
  Future<void> stop() async {
    stops++;
    state = const DatasetRecorderState(saved: 42, stop: DatasetStop.user);
  }
}

class _Status extends DeviceStatusController {
  @override
  DeviceStatusState build() => const DeviceStatusState(chipTempC: 61);
}

void main() {
  Future<ProviderContainer> pump(
    WidgetTester tester, {
    AppEnvironment env = AppEnvironment.device,
    bool developer = true,
  }) async {
    final container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(env),
        developerOptionsVisibleProvider.overrideWithValue(developer),
        datasetRecorderProvider.overrideWith(_Recorder.new),
        deviceStatusControllerProvider.overrideWith(_Status.new),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DatasetRecordPanel()),
          ),
        ),
      ),
    );

    return container;
  }

  testWidgets('only for developers with the glasses build', (tester) async {
    await pump(tester, developer: false);
    expect(find.byType(SwitchListTile), findsNothing);

    await pump(tester, env: AppEnvironment.phone);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('switch is off; count, temperature and Stop work', (
    tester,
  ) async {
    final container = await pump(tester);
    final recorder =
        container.read(datasetRecorderProvider.notifier) as _Recorder;
    final stopButton = find.widgetWithText(FilledButton, 'Veri kaydını durdur');

    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(tester.widget<FilledButton>(stopButton).onPressed, isNull);
    expect(find.textContaining('61 °C'), findsOneWidget);
    expect(recorder.starts, 0);

    await tester.tap(find.byType(Switch));
    await tester.pump();

    expect(recorder.starts, 1);
    expect(find.text('Kaydedilen kare: 42'), findsOneWidget);

    await tester.tap(stopButton);
    await tester.pump();

    expect(recorder.stops, 1);
    expect(find.text('Kayıt durduruldu.'), findsOneWidget);
  });

  test('every end has its own sentence', () {
    expect(
      DatasetStop.values.map(describeDatasetStop).toSet(),
      hasLength(DatasetStop.values.length),
    );
  });
}
