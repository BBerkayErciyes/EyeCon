import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/dev_providers.dart';
import '../../app/providers/device_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/mode_ports.dart';

/// The stream rates the developer screen offers; the app requests [kDefaultStreamFps].
const List<int> kStreamFpsChoices = [5, 10, 15];
const int kDefaultStreamFps = 15;

/// JPEG quality used only when no STREAM_STATE has reported the glasses' own value: the
/// bench firmware default (`kQualityDefault` in glasses_v2_bridge/src/main.cpp). Not a new
/// quality setting: the phone otherwise echoes what STREAM_STATE reports.
const int kGlassesDefaultJpegQuality = 12;

/// After HELLO_ACK the glasses send STREAM_STATE; if none comes in this time the request
/// goes out with [kGlassesDefaultJpegQuality].
const Duration kStreamStateWait = Duration(milliseconds: 1500);

/// Requested stream rate (developer screen). In memory: persisting it would need a settings
/// schema bump; after a restart the app requests [kDefaultStreamFps] again.
final StateProvider<int> requestedStreamFpsProvider = StateProvider<int>(
  (ref) => kDefaultStreamFps,
);

/// Sends STREAM_CONTROL (paused=0, fpsMax=requested, jpegQuality=the glasses' own) once per
/// (re)connection and when the user changes the rate (decision D10b). Never in the Critical
/// SOS window (the glasses ignore it there; it is sent once the window closes), never in a
/// loop: a lower rate in STREAM_STATE (thermal cap, drop streak) is shown, not fought.
/// Runs on its own subscriptions; it is not on the SOS path and never waits on it.
class StreamRateController {
  final StreamControlPort _control;
  final StreamStatePort _states;
  final DeviceConnectionPort _connection;
  final ModePort? _modes;
  final int Function() _requestedFps;

  StreamSubscription<DeviceConnectionState>? _connectionSub;
  StreamSubscription<DeviceStreamState>? _stateSub;
  StreamSubscription<ModeState>? _modeSub;
  Timer? _wait;

  bool _connected = false;
  bool _critical = false;
  bool _sentThisConnection = false;
  int? _quality;

  /// Successful sends (tests, diagnostics).
  int sent = 0;

  StreamRateController({
    required StreamControlPort control,
    required StreamStatePort states,
    required DeviceConnectionPort connection,
    required int Function() requestedFps,
    ModePort? modes,
  }) : _control = control,
       _states = states,
       _connection = connection,
       _modes = modes,
       _requestedFps = requestedFps;

  bool get running => _connectionSub != null;

  void start() {
    if (running) return;

    _critical = _modes?.state.overrideKind == ModeOverride.critical;
    _modeSub = _modes?.states.listen(_onMode);
    _stateSub = _states.streamStates.listen(_onStreamState);
    _connectionSub = _connection.states.listen(_onConnection);

    if (_connection.state == DeviceConnectionState.connected) {
      _onConnection(DeviceConnectionState.connected);
    }
  }

  Future<void> stop() async {
    _wait?.cancel();
    _wait = null;

    final subs = [_connectionSub, _stateSub, _modeSub];

    _connectionSub = null;
    _stateSub = null;
    _modeSub = null;
    _connected = false;

    for (final sub in subs) {
      unawaited(sub?.cancel());
    }
  }

  /// The user picked another rate: sent at once when possible, otherwise on the next
  /// connection (or when the Critical window closes).
  void requestedChanged() {
    if (!running) return;

    if (_connected && !_critical) {
      _send();
    } else {
      _sentThisConnection = false;
    }
  }

  void _onConnection(DeviceConnectionState state) {
    final connected = state == DeviceConnectionState.connected;

    if (connected == _connected) return;

    _connected = connected;
    _sentThisConnection = false;
    _wait?.cancel();
    _wait = null;

    if (!connected) {
      _quality = null;
      return;
    }

    // Wait for the STREAM_STATE that follows HELLO_ACK (it carries the quality in use).
    _wait = Timer(kStreamStateWait, () {
      _wait = null;
      if (!_sentThisConnection) _send();
    });
  }

  void _onStreamState(DeviceStreamState state) {
    final quality = state.jpegQuality;

    if (quality != null) _quality = quality;

    // Only the first STREAM_STATE of a connection triggers a request; later ones (also a
    // lower, thermally capped fps) are just shown.
    if (_connected && !_sentThisConnection) _send();
  }

  void _onMode(ModeState mode) {
    final critical = mode.overrideKind == ModeOverride.critical;
    final left = _critical && !critical;

    _critical = critical;

    if (left && _connected && !_sentThisConnection) _send();
  }

  void _send() {
    if (!_connected || _critical) return;

    _wait?.cancel();
    _wait = null;

    final ok = _control.setStream(
      paused: false,
      fpsMax: _requestedFps().clamp(1, 15),
      jpegQuality: (_quality ?? kGlassesDefaultJpegQuality).clamp(0, 63),
    );

    if (ok) {
      _sentThisConnection = true;
      sent++;
    }
  }

  Future<void> dispose() => stop();
}

/// Device environment only (`null` elsewhere). Started and stopped with the assistant's
/// device services.
final Provider<StreamRateController?> streamRateControllerProvider =
    Provider<StreamRateController?>((ref) {
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
        return null;
      }

      final controller = StreamRateController(
        control: ref.watch(streamControlPortProvider),
        states: ref.watch(streamStatePortProvider),
        connection: ref.watch(deviceConnectionProvider),
        modes: ref.watch(modePortProvider),
        requestedFps: () => ref.read(requestedStreamFpsProvider),
      );

      ref.listen<int>(
        requestedStreamFpsProvider,
        (_, _) => controller.requestedChanged(),
      );
      ref.onDispose(() => unawaited(controller.dispose()));

      return controller;
    });
