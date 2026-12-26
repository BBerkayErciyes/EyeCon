import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/ports/emergency_call_port.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/ports/repositories.dart';
import '../logging/event_logger.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';
import '../../domain/localization/app_language.dart';

/// SOS episode as shown on screen (read-only view of [SosController]).
enum SosPhase {
  /// No SOS since the controller started.
  idle,

  /// A new SOS_EVENT arrived; the contact is being looked up.
  received,

  /// The call is being placed.
  calling,

  /// The call was placed (or, in dry-run mode, nobody was called).
  placed,

  /// iOS: the user must confirm the call on screen.
  awaitingUser,

  /// No call: no confirmed contact, or the call could not be placed.
  failed,
}

/// [dryRun]: the developer dry-run switch answered the SOS without calling anybody.
enum SosFailure { noContact, callFailed, noCallPermission, dryRun }

/// Live counters for the developer screen. Real events only; nothing is estimated.
class SosStats {
  /// SOS_EVENT messages received, retransmissions included.
  final int eventsReceived;
  final DateTime? lastEventAt;

  /// SOS_ACK messages handed to the link (repeated ACKs included).
  final int acksSent;
  final DateTime? lastAckAt;
  final SosOutcome? lastAckOutcome;

  const SosStats({
    this.eventsReceived = 0,
    this.lastEventAt,
    this.acksSent = 0,
    this.lastAckAt,
    this.lastAckOutcome,
  });
}

/// What the SOS card shows. [episode] grows with every new SOS (not with
/// duplicates), so the UI can restart its own timers. No wall-clock time.
class SosStatus {
  final SosPhase phase;
  final int episode;
  final SosFailure? failure;

  /// Name of the contact being called; empty when the contact has no name.
  final String contactName;

  final bool dryRun;

  const SosStatus({
    this.phase = SosPhase.idle,
    this.episode = 0,
    this.failure,
    this.contactName = '',
    this.dryRun = false,
  });

  bool get isFinal =>
      phase == SosPhase.placed ||
      phase == SosPhase.awaitingUser ||
      phase == SosPhase.failed;
}

/// SOS_EVENT -> doğrulanmış kişiyi ara -> SOS_ACK.
///
/// Duplicate rule (decision D2, 2026-11-08; replaces the 30 s episode rule):
/// an SOS_EVENT is a DUPLICATE iff an SOS episode exists AND (its SOS_ACK has not
/// been sent yet on the CURRENT connection OR fewer than [duplicateAckWindow] (3 s)
/// have passed since it was sent). A duplicate places no second call and is
/// answered with the same SOS_ACK outcome again. Any other SOS_EVENT is a NEW SOS
/// and places a new call (SRS UC-02 4a: another 3 s hold calls again). A call that
/// is still being placed counts as "ACK not sent yet". The attempt number is NOT
/// used: a pending SOS restarts at attempt 1 after a reconnect.
///
/// A new connection resets "ACK sent on the current connection" (the pending
/// SOS_EVENT of the glasses must be answered again). Every ACK, including a
/// repeated one, restarts the 3 s window, so retransmissions caused by a lost ACK
/// (1 s apart) never turn into a second call.
///
/// PROPOSAL (spec silent): a duplicate that arrives while the call is still being
/// placed gets no ACK of its own; the ACK goes out when the call returns, and the
/// glasses keep retransmitting until then.
///
/// PENDING SOS: a hold takes 3 s, so an SOS_EVENT that arrives within
/// [pendingSosWindow] of a new connection was started before the phone was
/// back. It is announced as pending, and the call waits until that sentence was
/// spoken (at most [pendingSpeechWait]: the glasses stop repeating after 10 s).
///
/// [dryRun] (debug/profile only, `EYECON_SOS_DRY_RUN`): the call port is a
/// logging fake, the contact check is skipped, the phone says
/// "SOS deneme modu, arama yapılmadı" and ACKs `callPlaced`.
class SosController {
  final Stream<SosEvent> _events;
  final DeviceEventPort _device;
  final EmergencyCallPort _call;
  final SettingsRepository _settings;
  final AnnouncementQueue _announcements;
  final EventLogger? _logger;
  final ModePort? _mode;
  final DateTime Function() _clock;
  final Duration duplicateAckWindow;
  final DeviceConnectionPort? _connection;
  final AnnouncementKeyFactory _keys;
  final Duration pendingSosWindow;
  final Duration pendingSpeechWait;
  final bool dryRun;

  /// Developer dry-run switch, read at every new SOS. When it returns true the call port is
  /// never used and the glasses get SOS_ACK `failed` (spec outcome 2, "no call placed").
  /// Null (user build) = off: the user flow is unchanged.
  final bool Function()? devDryRun;

  static String get dryRunMessage =>
      tr('SOS deneme modu, arama yapılmadı', 'SOS test mode, no call is made');

  StreamSubscription<SosEvent>? _subscription;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  bool _inProgress = false;

  /// Outcome of the current episode's call; null until the call returned.
  SosOutcome? _episodeOutcome;

  /// When the episode's SOS_ACK was last sent on the current connection; null =
  /// not sent yet on this connection.
  DateTime? _ackSentAt;

  /// No connection port (tests, phone mode): always treated as connected.
  bool _connected = true;

  /// When the link last came up while this controller was listening.
  DateTime? _connectedAt;

  /// Read-only view for the SOS card. Emitted only where [_run] already
  /// decides something; duplicates, ACKs and the call rule are unaffected.
  final StreamController<SosStatus> _statuses =
      StreamController<SosStatus>.broadcast();
  SosStatus _status = const SosStatus();
  SosStats _stats = const SosStats();
  final StreamController<SosStats> _statsController =
      StreamController<SosStats>.broadcast();

  SosStats get stats => _stats;

  Stream<SosStats> get statsStream => _statsController.stream;

  SosStatus get status => _status;

  Stream<SosStatus> get statuses => _statuses.stream;

  SosController({
    required Stream<SosEvent> events,
    required DeviceEventPort device,
    required EmergencyCallPort call,
    required SettingsRepository settings,
    required AnnouncementQueue announcements,
    EventLogger? logger,
    ModePort? mode,
    DateTime Function()? clock,
    AnnouncementKeyFactory? keys,
    this.duplicateAckWindow = const Duration(seconds: 3),
    this.pendingSosWindow = const Duration(seconds: 3),
    this.pendingSpeechWait = const Duration(seconds: 5),
    DeviceConnectionPort? connection,
    this.dryRun = false,
    this.devDryRun,
  }) : _events = events,
       _device = device,
       _call = call,
       _settings = settings,
       _announcements = announcements,
       _logger = logger,
       _mode = mode,
       _connection = connection,
       _keys = keys ?? AnnouncementKeyFactory.shared,
       _clock = clock ?? DateTime.now;

  void start() {
    _subscription ??= _events.listen((event) => unawaited(_onEvent(event)));

    final connection = _connection;

    if (connection != null && _connectionSubscription == null) {
      _connected = connection.state == DeviceConnectionState.connected;
      _connectionSubscription = connection.states.listen(_onConnection);
    }
  }

  Future<void> stop() async {
    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(_subscription?.cancel());
    unawaited(_connectionSubscription?.cancel());
    _subscription = null;
    _connectionSubscription = null;
  }

  void _onConnection(DeviceConnectionState state) {
    final connected = state == DeviceConnectionState.connected;

    if (connected && !_connected) _connectedAt = _clock();
    _connected = connected;

    // A drop or a new connection: the episode's ACK has not been sent on the
    // current connection yet.
    _ackSentAt = null;
  }

  Future<void> _onEvent(SosEvent event) async {
    final now = _clock();

    _setStats(
      SosStats(
        eventsReceived: _stats.eventsReceived + 1,
        lastEventAt: now,
        acksSent: _stats.acksSent,
        lastAckAt: _stats.lastAckAt,
        lastAckOutcome: _stats.lastAckOutcome,
      ),
    );

    if (_isDuplicate(now)) {
      // Call still being placed: no second call, the ACK follows its result.
      if (_inProgress) return;

      await _acknowledge(_episodeOutcome!);
      return;
    }

    _episodeOutcome = null;
    _ackSentAt = null;
    _inProgress = true;

    try {
      final result = await _run(event);

      _episodeOutcome = result;

      await _acknowledge(result);
    } finally {
      _inProgress = false;
    }
  }

  /// Decision D2: see the class comment. The attempt number is never looked at.
  bool _isDuplicate(DateTime now) {
    if (_inProgress) return true;
    if (_episodeOutcome == null) return false;

    final sentAt = _ackSentAt;

    return sentAt == null || now.difference(sentAt) < duplicateAckWindow;
  }

  Future<SosOutcome> _run(SosEvent event) async {
    final episode = _status.episode + 1;
    final connectedAt = _connectedAt;
    // Read now, before anything is awaited.
    final pending =
        connectedAt != null &&
        _clock().difference(connectedAt) < pendingSosWindow;

    _publish(SosStatus(phase: SosPhase.received, episode: episode));

    UserSettings settings;

    try {
      settings = await _settings.load();
    } catch (_) {
      settings = const UserSettings();
    }

    if (devDryRun?.call() ?? false) {
      // Developer dry-run: no contact check, no call port. Honest outcome: no call was placed.
      _say(dryRunMessage);
      _log(SosOutcome.failed, event, reason: 'dev_dry_run');
      _publish(
        SosStatus(
          phase: SosPhase.failed,
          episode: episode,
          failure: SosFailure.dryRun,
          dryRun: true,
        ),
      );

      return SosOutcome.failed;
    }

    if (dryRun) {
      _publish(
        SosStatus(
          phase: SosPhase.calling,
          episode: episode,
          contactName: settings.emergencyName,
          dryRun: true,
        ),
      );

      // The port is the logging fake; nobody is called.
      await _call.call(settings.emergencyNumber);
      _say(dryRunMessage);
      _log(SosOutcome.callPlaced, event, reason: 'dry_run');
      _publish(
        SosStatus(
          phase: SosPhase.placed,
          episode: episode,
          contactName: settings.emergencyName,
          dryRun: true,
        ),
      );

      return SosOutcome.callPlaced;
    }

    if (!settings.hasVerifiedContact) {
      _say(
        tr(
          'SOS. Arama yapılamadı: kayıtlı acil kişi yok.',
          'SOS. The call was not made: no emergency contact is saved.',
        ),
      );
      _log(SosOutcome.failed, event, reason: 'no_verified_contact');
      _publish(
        SosStatus(
          phase: SosPhase.failed,
          episode: episode,
          failure: SosFailure.noContact,
        ),
      );

      return SosOutcome.failed;
    }

    final name = settings.emergencyName.trim();
    final head = pending ? tr('Bekleyen SOS.', 'Pending SOS.') : 'SOS.';

    _say(
      name.isEmpty
          ? tr(
              '$head Acil kişi aranıyor.',
              '$head Calling the emergency contact.',
            )
          : tr(
              '$head Acil kişi aranıyor: $name.',
              '$head Calling the emergency contact: $name.',
            ),
    );
    _publish(
      SosStatus(
        phase: SosPhase.calling,
        episode: episode,
        contactName: settings.emergencyName,
      ),
    );

    if (pending) {
      // The call takes over the audio: let the user hear why the phone dials.
      await _announcements.whenIdle.timeout(
        pendingSpeechWait,
        onTimeout: () {},
      );
    }

    var outcome = await _call.call(settings.emergencyNumber);
    var noPermission = false;

    // Android without CALL_PHONE: the adapter only opened the dialer (best
    // effort) and the call did NOT start. That is a failure, not "awaiting
    // user" (which stays reserved for the real iOS confirmation path).
    if (outcome == SosOutcome.awaitingUser && !await _hasCallPermission()) {
      outcome = SosOutcome.failed;
      noPermission = true;
    }

    switch (outcome) {
      case SosOutcome.callPlaced:
        _say(tr('Arama başlatıldı.', 'Call started.'));
      case SosOutcome.awaitingUser:
        _say(
          tr(
            'Aramayı başlatmak için ekranda onaylayın.',
            'Confirm on screen to start the call.',
          ),
        );
      case SosOutcome.failed:
        _say(
          noPermission
              ? tr(
                  'SOS. Arama yapılamadı: arama izni yok.',
                  'SOS. The call was not made: no permission to call.',
                )
              : tr(
                  'SOS. Arama başlatılamadı.',
                  'SOS. The call could not be started.',
                ),
        );
    }

    _log(outcome, event, reason: noPermission ? 'no_call_permission' : null);
    _publish(
      SosStatus(
        phase: switch (outcome) {
          SosOutcome.callPlaced => SosPhase.placed,
          SosOutcome.awaitingUser => SosPhase.awaitingUser,
          SosOutcome.failed => SosPhase.failed,
        },
        episode: episode,
        failure: outcome == SosOutcome.failed
            ? (noPermission
                  ? SosFailure.noCallPermission
                  : SosFailure.callFailed)
            : null,
        contactName: settings.emergencyName,
      ),
    );

    return outcome;
  }

  Future<bool> _hasCallPermission() async {
    try {
      return await _call.hasPermission();
    } catch (_) {
      return false;
    }
  }

  void _setStats(SosStats next) {
    _stats = next;

    if (!_statsController.isClosed) _statsController.add(next);
  }

  void _publish(SosStatus next) {
    _status = next;

    if (!_statuses.isClosed) _statuses.add(next);
  }

  Future<void> _acknowledge(SosOutcome outcome) async {
    try {
      await _device.ackSos(outcome);
      _setStats(
        SosStats(
          eventsReceived: _stats.eventsReceived,
          lastEventAt: _stats.lastEventAt,
          acksSent: _stats.acksSent + 1,
          lastAckAt: _clock(),
          lastAckOutcome: outcome,
        ),
      );

      // Only an ACK that really left on a live connection starts the 3 s window.
      if (_connected) _ackSentAt = _clock();

      await _mode?.sosAcknowledged();
    } catch (_) {
      // Bağlantı yoksa onay iletilemez; firmware yeniden gönderir.
    }
  }

  void _log(SosOutcome outcome, SosEvent event, {String? reason}) {
    _logger?.log(
      EventType.sos,
      severity: outcome == SosOutcome.failed
          ? EventSeverity.critical
          : EventSeverity.warning,
      payload: {
        'outcome': outcome.name,
        'attempt': event.attempt,
        'reason': ?reason,
      },
    );
  }

  void _say(String text) {
    _announcements.enqueue(
      Announcement(
        key: _keys.next('sos'),
        text: text,
        priority: AnnouncementPriority.critical,
        always: true,
      ),
    );
  }
}
