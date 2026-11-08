import 'dart:async';
import 'dart:typed_data';

import '../../domain/entities/detection_result.dart';
import '../../domain/ports/object_detector_port.dart';

/// Shares one detector between the background frame stream and user-initiated
/// captures (button press), so a stream running at 10 fps cannot starve a capture.
///
/// PROPOSAL (the protocol spec is silent on a button press in Full mode):
/// - At most one inference runs at a time.
/// - A user capture that finds a streamed analysis running waits for it to finish
///   (about one analysis duration), then runs next. While it waits, streamed frames
///   are rejected (`null`), i.e. dropped, not queued.
/// - A second user capture while one is waiting or running is rejected (`null`, "busy").
class DetectorArbiter {
  final ObjectDetectorPort _inner;

  bool _streamRunning = false;
  bool _userWaiting = false;
  bool _userRunning = false;
  Future<void> _streamDone = Future<void>.value();

  /// Streamed frames rejected because the detector was taken.
  int streamRejected = 0;

  /// User captures rejected because another user capture was active.
  int userRejected = 0;

  DetectorArbiter(this._inner);

  /// Low priority view for the frame pipeline.
  late final ObjectDetectorPort stream = _View(this, user: false);

  /// High priority view for button-initiated recognition.
  late final ObjectDetectorPort user = _View(this, user: true);

  Future<DetectionResult?> _detectStream(Uint8List jpeg) async {
    if (_streamRunning || _userWaiting || _userRunning) {
      streamRejected++;
      return null;
    }

    _streamRunning = true;
    final done = Completer<void>();
    _streamDone = done.future;

    try {
      return await _inner.detect(jpeg);
    } finally {
      _streamRunning = false;
      done.complete();
    }
  }

  Future<DetectionResult?> _detectUser(Uint8List jpeg) async {
    if (_userWaiting || _userRunning) {
      userRejected++;
      return null;
    }

    if (_streamRunning) {
      _userWaiting = true;

      try {
        await _streamDone;
      } finally {
        _userWaiting = false;
      }
    }

    _userRunning = true;

    try {
      return await _inner.detect(jpeg);
    } finally {
      _userRunning = false;
    }
  }
}

class _View implements ObjectDetectorPort {
  final DetectorArbiter _arbiter;
  final bool user;

  _View(this._arbiter, {required this.user});

  @override
  String get name => _arbiter._inner.name;

  @override
  bool get isBusy => _arbiter._inner.isBusy;

  @override
  Future<void> initialize() => _arbiter._inner.initialize();

  @override
  Future<DetectionResult?> detect(Uint8List jpegBytes) => user
      ? _arbiter._detectUser(jpegBytes)
      : _arbiter._detectStream(jpegBytes);

  /// The owner of the underlying detector closes it.
  @override
  Future<void> dispose() async {}
}
