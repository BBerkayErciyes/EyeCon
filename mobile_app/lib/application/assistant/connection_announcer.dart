import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/localization/app_language.dart';

/// How long the glasses get to reach `connected` after Start (device
/// environment) before the user is told once that the connection failed.
const Duration kGlassesConnectGiveUpAfter = Duration(seconds: 20);

/// Spoken once (critical) and shown in the status area.
String get kGlassesUnreachableText => tr(
  'Gözlüğe bağlanılamadı. Gözlüğün açık ve yakında olduğunu kontrol edin, '
      'sonra gözlükte bir düğmeye basın.',
  'Could not connect to the glasses. Check that they are on and nearby, then '
      'press a button on the glasses.',
);

/// Shown where the app cannot join the glasses' Wi-Fi itself (iOS).
String get kGlassesManualJoinHintText => tr(
  'Gözlükte bir düğmeye basın, sonra Ayarlar, Wi-Fi bölümünden gözlük ağına '
      'bağlanın. Bağlıysanız EyeCon için Yerel Ağ iznini kontrol edin.',
  'Press a button on the glasses, then join the glasses network in Settings, '
      'under Wi-Fi. If you are already joined, check the Local Network '
      'permission for EyeCon.',
);

/// The "cannot be reached" sentence; with [manualWifiJoin] it tells the user
/// what to do on the phone.
String glassesUnreachableText({required bool manualWifiJoin}) => manualWifiJoin
    ? '${tr('Gözlüğe bağlanılamadı.', 'Could not connect to the glasses.')} '
          '$kGlassesManualJoinHintText'
    : kGlassesUnreachableText;

/// Drops counted inside [kFlapWindow]; MORE than [kFlapMaxDrops] make the link
/// "unstable".
const Duration kFlapWindow = Duration(minutes: 2);
const int kFlapMaxDrops = 3;

/// While unstable, the link must stay connected this long without a break
/// before normal drop/connect sentences come back.
const Duration kFlapStableFor = Duration(seconds: 30);

String get kGlassesUnstableText =>
    tr('Gözlük bağlantısı kararsız.', 'The glasses connection is unstable.');
String get kGlassesConnectedText =>
    tr('Gözlük bağlandı.', 'Glasses connected.');

/// The first connection after Start. "On the screen": the glasses have buttons
/// too. Not repeated on a reconnect, where it would only delay other speech.
String get kGlassesFirstConnectedText => tr(
  'Gözlük bağlandı. Durdurmak için ekrandaki Durdur düğmesine basın.',
  'Glasses connected. To stop, press the Stop button on the screen.',
);

String get kGlassesReconnectedText =>
    tr('Gözlük yeniden bağlandı.', 'Glasses reconnected.');
String get kGlassesLostText => tr(
  'Gözlük bağlantısı koptu. Engel titreşimi gözlükte çalışmaya devam ediyor.',
  'Glasses disconnected. The obstacle vibration of the glasses keeps working.',
);

/// Same drop, but the glasses were last in Home: they give no obstacle warning.
String get kGlassesLostHomeText => tr(
  'Gözlük bağlantısı koptu. Gözlük Ev modundaydı, engel uyarısı kapalı.',
  'Glasses disconnected. They were in Home mode; the obstacle warning is off.',
);

/// What to do with a drop of an established connection.
enum DropVerdict {
  /// Speak the usual "Gözlük bağlantısı koptu.".
  normal,

  /// This drop tips the link into unstable: [ConnectionAnnouncer] has already
  /// spoken [kGlassesUnstableText]; say nothing else.
  becameUnstable,

  /// Already unstable: say nothing.
  suppressed,
}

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
/// [unreachableText] ONCE; nothing repeats until [watch] is armed again
/// (a new Start or "Yeniden dene") or [onConnected] resets it. A state that
/// already told the user something ([markTold]: network failed, incompatible)
/// suppresses the sentence.
class ConnectionAnnouncer {
  final ConnectionSay _say;
  final void Function() _onUnreachable;

  /// Read when the sentence is spoken (language, platform); null = the default.
  final String Function()? _unreachableText;
  final Duration giveUpAfter;
  final DateTime Function() _clock;

  Timer? _giveUpTimer;
  Timer? _stableTimer;
  final List<DateTime> _drops = [];
  bool _unstable = false;
  bool Function()? _stillWaiting;
  bool _told = false;

  ConnectionAnnouncer({
    required ConnectionSay say,
    required void Function() onUnreachable,
    DateTime Function()? clock,
    String Function()? unreachableText,
    this.giveUpAfter = kGlassesConnectGiveUpAfter,
  }) : _say = say,
       _onUnreachable = onUnreachable,
       _unreachableText = unreachableText,
       _clock = clock ?? DateTime.now;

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

  /// The link reached `connected`. Returns true when the usual "Gözlük
  /// bağlandı." should be spoken; false while the link is unstable (the
  /// announcer speaks it itself once the link stayed up for [kFlapStableFor]).
  bool onConnected() {
    _giveUpTimer?.cancel();
    _giveUpTimer = null;
    _told = false;

    if (!_unstable) return true;

    _stableTimer?.cancel();
    _stableTimer = Timer(kFlapStableFor, _becameStable);

    return false;
  }

  /// A connected link dropped. Counts drops in [kFlapWindow].
  DropVerdict onDropped() {
    _stableTimer?.cancel();
    _stableTimer = null;

    if (_unstable) return DropVerdict.suppressed;

    final now = _clock();

    _drops
      ..removeWhere((at) => now.difference(at) >= kFlapWindow)
      ..add(now);

    if (_drops.length <= kFlapMaxDrops) return DropVerdict.normal;

    _unstable = true;
    _say(
      'system:unstable',
      kGlassesUnstableText,
      AnnouncementPriority.critical,
    );

    return DropVerdict.becameUnstable;
  }

  void _becameStable() {
    _stableTimer = null;
    _unstable = false;
    _drops.clear();
    _say(
      'system:connected',
      kGlassesConnectedText,
      AnnouncementPriority.high,
      interruptible: true,
    );
  }

  /// Stops everything without any callback (safe while disposing).
  void reset() {
    _giveUpTimer?.cancel();
    _giveUpTimer = null;
    _stableTimer?.cancel();
    _stableTimer = null;
    _drops.clear();
    _unstable = false;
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
      _unreachableText?.call() ?? kGlassesUnreachableText,
      AnnouncementPriority.critical,
    );
  }
}
