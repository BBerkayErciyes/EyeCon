import 'dart:async';

import '../../domain/ports/device_network_port.dart';

/// In-memory [DeviceNetworkPort] for `EYECON_ENV=mock` and tests: no radio, no
/// platform channel. Joins instantly unless told otherwise. It never keeps or
/// logs the SSID or the passphrase.
class MockDeviceNetwork implements DeviceNetworkPort {
  final StreamController<NetworkState> _states =
      StreamController<NetworkState>.broadcast();

  NetworkState _state = NetworkState.idle;

  /// When set, `join` fails with this instead of joining.
  NetworkJoinException? failWith;

  /// When set, `join` waits for this before deciding (a pending system dialog).
  Completer<void>? gate;

  int joinCalls = 0;
  int leaveCalls = 0;

  @override
  NetworkState get state => _state;

  @override
  Stream<NetworkState> get states => _states.stream;

  @override
  Future<void> join({required String ssid, required String passphrase}) async {
    joinCalls++;
    _set(NetworkState.joining);

    await gate?.future;

    final error = failWith;

    if (error != null) {
      _set(NetworkState.failed);
      throw error;
    }

    _set(NetworkState.joined);
  }

  @override
  Future<void> leave() async {
    leaveCalls++;
    _set(NetworkState.idle);
  }

  /// The joined network went away (glasses out of range / off). Only has an
  /// effect while joined.
  void simulateConnectionLost() {
    if (_state == NetworkState.joined) _set(NetworkState.lost);
  }

  /// The network came back after a loss (the system re-joins on its own). Only
  /// has an effect after a loss.
  void simulateReconnect() {
    if (_state == NetworkState.lost) _set(NetworkState.joined);
  }

  void _set(NetworkState next) {
    if (_state == next) return;

    _state = next;

    if (!_states.isClosed) _states.add(next);
  }
}
