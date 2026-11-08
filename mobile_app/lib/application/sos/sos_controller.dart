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

/// SOS_EVENT -> doğrulanmış kişiyi ara -> SOS_ACK.
///
/// Duplicate rule (decision D2, 2026-11-08; replaces the 30 s episode rule):
/// an SOS_EVENT is a DUPLICATE iff an SOS episode exists AND (its SOS_ACK has not
/// been sent yet on the CURRENT connection OR fewer than [duplicateAckWindow] (3 s)
/// have passed since it was sent). A duplicate places no second call and is
/// answered with the same SOS_ACK outcome again. Any other SOS_EVENT is a NEW SOS
/// and places a new call (SRS UC-02 4a: another 5 s hold calls again). A call that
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
  final bool dryRun;

  static const String dryRunMessage = 'SOS deneme modu, arama yapılmadı';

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
    DeviceConnectionPort? connection,
    this.dryRun = false,
  })  : _events = events,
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
    _connected = state == DeviceConnectionState.connected;

    // A drop or a new connection: the episode's ACK has not been sent on the
    // current connection yet.
    _ackSentAt = null;
  }

  Future<void> _onEvent(SosEvent event) async {
    final now = _clock();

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
    UserSettings settings;

    try {
      settings = await _settings.load();
    } catch (_) {
      settings = const UserSettings();
    }

    if (dryRun) {
      // The port is the logging fake; nobody is called.
      await _call.call(settings.emergencyNumber);
      _say(dryRunMessage);
      _log(SosOutcome.callPlaced, event, reason: 'dry_run');

      return SosOutcome.callPlaced;
    }

    if (!settings.hasVerifiedContact) {
      _say(
        'SOS alındı ama doğrulanmış acil durum kişisi yok. '
        'Ayarlardan kişi ekleyin.',
      );
      _log(SosOutcome.failed, event, reason: 'no_verified_contact');

      return SosOutcome.failed;
    }

    _say('Acil durum araması başlatılıyor.');

    final outcome = await _call.call(settings.emergencyNumber);

    switch (outcome) {
      case SosOutcome.callPlaced:
        _say('Arama başlatıldı.');
      case SosOutcome.awaitingUser:
        _say('Aramayı başlatmak için ekranda onaylayın.');
      case SosOutcome.failed:
        _say('Arama başlatılamadı.');
    }

    _log(outcome, event);

    return outcome;
  }

  Future<void> _acknowledge(SosOutcome outcome) async {
    try {
      await _device.ackSos(outcome);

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
      ),
    );
  }
}
