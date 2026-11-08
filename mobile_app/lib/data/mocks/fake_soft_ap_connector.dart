import 'dart:async';

import '../../domain/ports/soft_ap_connector.dart';

/// In-memory [SoftApConnector] for tests and `EYECON_ENV=mock`. Joins instantly unless told
/// otherwise. Never logs or stores the SSID/passphrase beyond the comparison below.
class FakeSoftApConnector implements SoftApConnector {
  final StreamController<SoftApState> _states =
      StreamController<SoftApState>.broadcast();

  SoftApState _state = SoftApState.idle;

  /// When set, `connect` fails with this instead of joining.
  SoftApFailure? failWith;

  /// When set, a `connect` with another passphrase fails with [SoftApFailure.unavailable]
  /// (that is all Android reports for a wrong passphrase).
  String? acceptedPassphrase;

  /// When set, `connect` waits for this before deciding (a pending system dialog).
  Completer<void>? gate;

  int connectCalls = 0;
  int disconnectCalls = 0;

  Completer<SoftApResult>? _pending;
  int _attempt = 0;

  @override
  SoftApState get state => _state;

  @override
  Stream<SoftApState> get states => _states.stream;

  @override
  Future<SoftApResult> connect({
    required String ssid,
    required String passphrase,
    Duration timeout = const Duration(seconds: 30),
  }) {
    connectCalls++;

    // A new attempt replaces a pending one.
    _cancelPending();

    final attempt = ++_attempt;
    final pending = Completer<SoftApResult>();

    _pending = pending;
    _set(const SoftApState(SoftApStatus.connecting));
    unawaited(_decide(attempt, pending, passphrase));

    return pending.future;
  }

  void _cancelPending() {
    final pending = _pending;

    if (pending != null && !pending.isCompleted) {
      pending.complete(const SoftApResult.failed(SoftApFailure.unknown));
    }
  }

  Future<void> _decide(
    int attempt,
    Completer<SoftApResult> pending,
    String passphrase,
  ) async {
    final wait = gate;

    if (wait != null) await wait.future;

    if (attempt == _attempt && !pending.isCompleted) {
      final failure =
          failWith ??
          (acceptedPassphrase != null && acceptedPassphrase != passphrase
              ? SoftApFailure.unavailable
              : null);

      if (failure != null) {
        _set(SoftApState(SoftApStatus.failed, failure));
        pending.complete(SoftApResult.failed(failure));
      } else {
        _set(const SoftApState(SoftApStatus.connected));
        pending.complete(const SoftApResult.success());
      }
    }
  }

  /// The joined network went away (glasses out of range / off).
  void simulateLoss() {
    if (_state.status == SoftApStatus.connected) {
      _set(const SoftApState(SoftApStatus.lost));
    }
  }

  /// The network came back after a loss (Android re-joins on its own).
  void simulateReturn() {
    if (_state.status == SoftApStatus.lost) {
      _set(const SoftApState(SoftApStatus.connected));
    }
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    _attempt++;
    _cancelPending();
    _pending = null;
    _set(SoftApState.idle);
  }

  void _set(SoftApState next) {
    if (_state == next) return;

    _state = next;

    if (!_states.isClosed) _states.add(next);
  }
}
