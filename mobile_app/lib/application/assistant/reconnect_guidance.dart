import 'dart:async';

import '../../domain/entities/announcement.dart';
import 'connection_announcer.dart' show ConnectionSay;
import '../../domain/localization/app_language.dart';

/// Spoken after [kGuidanceAfterFailures] failed Wi-Fi join attempts in a row.
String get kReconnectGuidanceText => tr(
  'Gözlüğe bağlanılamıyor. Gözlüğü açın.',
  'Cannot connect to the glasses. Turn the glasses on.',
);

/// Failed join attempts (in a row) before the first sentence.
const int kGuidanceAfterFailures = 2;

/// Gap between repeats, and how many repeats follow the first sentence. After
/// the last one the user is told nothing more (the home screen keeps showing the
/// state); a battery and noise limit for a user who switched the glasses off on
/// purpose.
const Duration kGuidanceRepeatEvery = Duration(seconds: 60);
const int kGuidanceMaxRepeats = 5;

/// Voice guidance while the glasses cannot be reached (device environment).
///
/// Fed with the number of consecutive failed join attempts by
/// `DeviceSignalSource.joinFailureStreak` (0 = recovered or stopped). It only
/// decides WHEN to speak; it never says the link is fine, and the existing
/// "Gözlük bağlandı." sentence stays the end of the outage.
///
/// The repeats are spoken through the announcement queue only. Nothing is
/// added to a live region, so a screen reader does not read the same sentence a
/// second time.
class ReconnectGuidance {
  final ConnectionSay _say;
  final void Function()? _onFirstSentence;
  final Duration repeatEvery;
  final int maxRepeats;

  Timer? _timer;
  int _round = 0;
  bool _active = false;

  ReconnectGuidance({
    required ConnectionSay say,
    void Function()? onFirstSentence,
    this.repeatEvery = kGuidanceRepeatEvery,
    this.maxRepeats = kGuidanceMaxRepeats,
  }) : _say = say,
       _onFirstSentence = onFirstSentence;

  /// The silence rule has been reached for this outage.
  bool get gaveUp => _active && _round > maxRepeats;

  /// [streak]: consecutive failed attempts; 0 means the outage is over.
  void onJoinFailureStreak(int streak) {
    if (streak <= 0) {
      reset();

      return;
    }

    if (_active || streak < kGuidanceAfterFailures) return;

    _active = true;
    _round = 0;
    _speak();
    _onFirstSentence?.call();
    _timer = Timer.periodic(repeatEvery, (_) => _speak());
  }

  void _speak() {
    if (_round > maxRepeats) {
      _timer?.cancel();
      _timer = null;

      return;
    }

    // One key per round: the queue's repeat suppression must not swallow a
    // deliberate repeat.
    _say(
      'system:reconnect_guidance:$_round',
      kReconnectGuidanceText,
      AnnouncementPriority.critical,
    );
    _round++;

    if (_round > maxRepeats) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Outage over, run stopped or disposed.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _active = false;
    _round = 0;
  }
}
