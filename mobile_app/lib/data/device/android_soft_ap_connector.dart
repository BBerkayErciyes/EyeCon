import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/ports/soft_ap_connector.dart';

/// Android implementation (S1 spike): `android/.../SoftApConnector.kt` through the
/// `eyecon/softap` method channel and the `eyecon/softap_events` event channel.
///
/// The SSID and passphrase only travel through the channel; they are never logged and never
/// appear in an exception, a state or a result.
class AndroidSoftApConnector implements SoftApConnector {
  static const MethodChannel defaultChannel = MethodChannel('eyecon/softap');
  static const EventChannel defaultEvents = EventChannel(
    'eyecon/softap_events',
  );

  /// An attempt that fails sooner than this after `connect` is read as "the user rejected the
  /// system dialog". A heuristic: Android does not say (doğrulanmadı on a device).
  static const Duration userDeniedWithin = Duration(milliseconds: 2500);

  final MethodChannel _channel;
  final EventChannel _events;

  final StreamController<SoftApState> _states =
      StreamController<SoftApState>.broadcast();

  SoftApState _state = SoftApState.idle;
  StreamSubscription<dynamic>? _eventSubscription;
  int _attempt = 0;

  AndroidSoftApConnector({MethodChannel? channel, EventChannel? events})
    : _channel = channel ?? defaultChannel,
      _events = events ?? defaultEvents;

  @override
  SoftApState get state => _state;

  @override
  Stream<SoftApState> get states => _states.stream;

  @override
  Future<SoftApResult> connect({
    required String ssid,
    required String passphrase,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final attempt = ++_attempt;

    _listenForEvents();
    _set(const SoftApState(SoftApStatus.connecting));

    final started = DateTime.now();

    try {
      await _channel.invokeMethod<String>('connect', {
        'ssid': ssid,
        'passphrase': passphrase,
        'timeoutMs': timeout.inMilliseconds,
      });

      // Replaced or disconnected while waiting: this answer is stale.
      if (attempt != _attempt) {
        return const SoftApResult.failed(SoftApFailure.unknown);
      }

      _set(const SoftApState(SoftApStatus.connected));

      return const SoftApResult.success();
    } on PlatformException catch (error) {
      if (attempt != _attempt) {
        return const SoftApResult.failed(SoftApFailure.unknown);
      }

      final failure = _classify(
        error.code,
        DateTime.now().difference(started),
        timeout,
      );

      _set(SoftApState(SoftApStatus.failed, failure));

      return SoftApResult.failed(failure);
    } on MissingPluginException {
      _set(
        const SoftApState(SoftApStatus.failed, SoftApFailure.unsupportedApi),
      );

      return const SoftApResult.failed(SoftApFailure.unsupportedApi);
    }
  }

  @override
  Future<void> disconnect() async {
    _attempt++;

    try {
      await _channel.invokeMethod<void>('disconnect');
    } on PlatformException {
      // Nothing useful to do when releasing fails.
    } on MissingPluginException {
      // No platform side.
    }

    unawaited(_eventSubscription?.cancel());
    _eventSubscription = null;

    _set(SoftApState.idle);
  }

  static SoftApFailure _classify(
    String code,
    Duration elapsed,
    Duration timeout,
  ) {
    switch (code) {
      case 'unsupported_api':
        return SoftApFailure.unsupportedApi;
      case 'permission':
        return SoftApFailure.permissionDenied;
      case 'invalid':
        return SoftApFailure.invalidArguments;
      case 'unavailable':
        if (elapsed >= timeout - const Duration(seconds: 1)) {
          return SoftApFailure.timeout;
        }

        if (elapsed < userDeniedWithin) return SoftApFailure.userDenied;

        return SoftApFailure.unavailable;
      default:
        return SoftApFailure.unknown;
    }
  }

  void _listenForEvents() {
    _eventSubscription ??= _events.receiveBroadcastStream().listen((
      Object? event,
    ) {
      switch (event) {
        case 'connected':
          if (_state.status == SoftApStatus.lost) {
            _set(const SoftApState(SoftApStatus.connected));
          }
        case 'lost':
          if (_state.status == SoftApStatus.connected) {
            _set(const SoftApState(SoftApStatus.lost));
          }
      }
    }, onError: (Object _) {});
  }

  void _set(SoftApState next) {
    if (_state == next) return;

    _state = next;

    if (!_states.isClosed) _states.add(next);
  }
}
