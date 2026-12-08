import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/ui_mode_provider.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

/// Provider-level test of the developer SOS dry-run gate: real WebSocket link over a fake
/// socket, real `SosController`, fake `EmergencyCallPort`. Nothing here can place a call.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

class _Rig {
  final connector = FakeWsConnector();
  final network = FakeDeviceNetwork();
  final call = FakeEmergencyCall();
  late final ProviderContainer container;

  _Rig({
    required bool verifiedContact,
    required bool dryRunSwitch,
    UiMode mode = UiMode.developer,
    bool debugOrProfile = true,
  }) {
    final settings = InMemorySettingsRepository(
      verifiedContact
          ? UserSettings(
              emergencyName: 'Ayşe',
              emergencyNumber: '+905551112233',
              emergencyVerifiedAt: DateTime(2026, 1, 1),
            )
          : const UserSettings(),
    );

    container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        wsConnectorProvider.overrideWithValue(connector.call),
        deviceNetworkPortProvider.overrideWithValue(network),
        ttsProvider.overrideWithValue(_InstantTts()),
        objectDetectorProvider.overrideWithValue(FakeDetector()),
        emergencyCallPortProvider.overrideWithValue(call),
        settingsRepositoryProvider.overrideWithValue(settings),
        eventLogRepositoryProvider.overrideWithValue(
          InMemoryEventLogRepository(),
        ),
        metricsLogProvider.overrideWithValue((_) {}),
        debugOrProfileBuildProvider.overrideWithValue(debugOrProfile),
        uiModeProvider.overrideWith((ref) => mode),
        devSosDryRunProvider.overrideWith((ref) => dryRunSwitch),
      ],
    );
  }

  FakeWsChannel get glasses => connector.last;

  Future<void> start() async {
    await container
        .read(pairedDeviceStoreProvider)
        .save(ssid: 'EyeCon-1234', passphrase: 'gizli-parola');
    await container.read(assistantControllerProvider.notifier).start();
    await pumpEventQueue();
    glasses.receive(helloBytes(fw: '2.0.0'));
    await pumpEventQueue();
  }

  Future<void> sos(int attempt) async {
    glasses.receive(sosBytes(attempt));
    await pumpEventQueue();
  }

  /// SOS_ACK messages the app sent, as [0x86, outcome].
  List<List<int>> get acks =>
      glasses.sentOfType(0x86).map((Uint8List b) => b.toList()).toList();

  Future<void> dispose() async {
    await container.read(assistantControllerProvider.notifier).stop();
    container.dispose();
  }
}

void main() {
  late _Rig rig;

  Future<void> build({
    required bool verifiedContact,
    required bool dryRunSwitch,
    UiMode mode = UiMode.developer,
    bool debugOrProfile = true,
  }) async {
    rig = _Rig(
      verifiedContact: verifiedContact,
      dryRunSwitch: dryRunSwitch,
      mode: mode,
      debugOrProfile: debugOrProfile,
    );
    await rig.start();
  }

  tearDown(() => rig.dispose());

  final failed = SosOutcome.failed.index; // spec outcome 2: no call placed
  final placed = SosOutcome.callPlaced.index;

  test(
    '(1) dry-run ON + verified contact: the port is NEVER called, ACK = failed (2)',
    () async {
      await build(verifiedContact: true, dryRunSwitch: true);

      await rig.sos(1);

      expect(rig.call.calls, isEmpty);
      expect(rig.call.prepareCount, 0);
      expect(rig.acks, [
        [0x86, failed],
      ]);
    },
  );

  test(
    '(2) dry-run OFF + verified contact: the port is called exactly once',
    () async {
      await build(verifiedContact: true, dryRunSwitch: false);

      await rig.sos(1);

      expect(rig.call.calls, ['+905551112233']);
      expect(rig.acks, [
        [0x86, placed],
      ]);
    },
  );

  test('(3) dry-run OFF + no verified contact: no call, failure ACK', () async {
    await build(verifiedContact: false, dryRunSwitch: false);

    await rig.sos(1);

    expect(rig.call.calls, isEmpty);
    expect(rig.acks, [
      [0x86, failed],
    ]);
  });

  test(
    '(4) repeated SOS_EVENT while the call is in progress: no second call',
    () async {
      await build(verifiedContact: true, dryRunSwitch: false);
      rig.call.gate = Completer<void>(); // the first call stays "in progress"

      await rig.sos(1);
      await rig.sos(2);
      await rig.sos(3);

      expect(rig.call.calls, hasLength(1));
      expect(rig.acks, isEmpty, reason: 'no ACK before the call returned');

      rig.call.gate!.complete();
      await pumpEventQueue();

      expect(rig.call.calls, hasLength(1));
      expect(rig.acks, [
        [0x86, placed],
      ]);

      // A retransmission after the ACK (lost ACK): answered again, still one call.
      await rig.sos(4);

      expect(rig.call.calls, hasLength(1));
      expect(rig.acks, hasLength(2));
    },
  );

  test('retransmission with dry-run ON: still no call, ACK repeated', () async {
    await build(verifiedContact: true, dryRunSwitch: true);

    await rig.sos(1);
    await rig.sos(2);

    expect(rig.call.calls, isEmpty);
    expect(rig.acks, hasLength(2));
  });

  test(
    'the gate is the developer face only: User mode keeps the real SOS flow',
    () async {
      await build(verifiedContact: true, dryRunSwitch: true, mode: UiMode.user);

      await rig.sos(1);

      expect(rig.call.calls, ['+905551112233']);
      expect(rig.acks, [
        [0x86, placed],
      ]);
    },
  );

  test('the gate is off in a release build even with the switch on', () async {
    await build(
      verifiedContact: true,
      dryRunSwitch: true,
      debugOrProfile: false,
    );

    await rig.sos(1);

    expect(rig.call.calls, ['+905551112233']);
  });
}
