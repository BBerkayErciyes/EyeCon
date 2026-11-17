import 'dart:async';

import '../../domain/entities/announcement.dart';

/// How long the glasses get to reach `connected` after Start (device
/// environment) before the user is told once that the connection failed.
const Duration kGlassesConnectGiveUpAfter = Duration(seconds: 20);

/// Spoken once (critical) and shown in the status area.
const String kGlassesUnreachableText =
    'Gözlüğe bağlanılamadı. Gözlüğün açık ve yakında olduğunu kontrol edin.';

typedef ConnectionSay =
    void Function(
      String key,
      String text,
      AnnouncementPriority priority, {
      bool interruptible,
    });

/// Decides WHEN connection sentences are spoken; the sentences that already
/// existed stay in `AssistantController`.
///
/// "Never connected" watch: after Start the link must reach `connected` within
/// [kGlassesConnectGiveUpAfter]. If it is still waiting then, [say] speaks
/// [kGlassesUnreachableText] ONCE; nothing repeats until [watch] is armed again
/// (a new Start or "Yeniden dene") or [onConnected] resets it. A state that
/// already told the user something ([markTold]: network failed, incompatible)
/// suppresses the sentence.
class ConnectionAnnouncer {
  final ConnectionSay _say;
  final void Function() _onUnreachable;
  final Duration giveUpAfter;

  Timer? _giveUpTimer;
  bool Function()? _stillWaiting;
  bool _told = false;

  ConnectionAnnouncer({
    required ConnectionSay say,
    required void Function() onUnreachable,
    this.giveUpAfter = kGlassesConnectGiveUpAfter,
  }) : _say = say,
       _onUnreachable = onUnreachable;

  /// Arms the watch. [stillWaiting] is asked when the time is up: true while
  /// the run is active and the link is not connected.
  void watch(bool Function() stillWaiting) {
    _stillWaiting = stillWaiting;
    _told = false;
    _arm();
  }

  /// Arms the watch again with the same predicate (a "Yeniden dene" left a
  /// failed state). Does nothing when [watch] was never called.
  void rewatch() {
    if (_stillWaiting == null) return;

    _told = false;
    _arm();
  }

  /// Something else already told the user the link is down.
  void markTold() {
    _told = true;
    _giveUpTimer?.cancel();
    _giveUpTimer = null;
  }

  void onConnected() {
    _giveUpTimer?.cancel();
    _giveUpTimer = null;
    _told = false;
  }

  /// Stops everything without any callback (safe while disposing).
  void reset() {
    _giveUpTimer?.cancel();
    _giveUpTimer = null;
    _stillWaiting = null;
    _told = false;
  }

  void _arm() {
    _giveUpTimer?.cancel();
    _giveUpTimer = Timer(giveUpAfter, _giveUp);
  }

  void _giveUp() {
    _giveUpTimer = null;

    final waiting = _stillWaiting;

    if (_told || waiting == null || !waiting()) return;

    _told = true;
    _onUnreachable();
    _say(
      'system:unreachable',
      kGlassesUnreachableText,
      AnnouncementPriority.critical,
    );
  }
}
