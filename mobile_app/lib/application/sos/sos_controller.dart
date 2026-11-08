import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/emergency_call_port.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/ports/repositories.dart';
import '../logging/event_logger.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';

/// SOS_EVENT -> doğrulanmış kişiyi ara -> SOS_ACK.
///
/// Firmware onay gelene kadar olayı yeniden gönderir; bu yüzden aynı SOS için
/// ikinci arama başlatılmaz: `dedupeWindow` içindeki tekrarlar yalnızca son
/// sonucu yeniden onaylar (SOS_ACK idempotenttir).
class SosController {
  final Stream<SosEvent> _events;
  final DeviceEventPort _device;
  final EmergencyCallPort _call;
  final SettingsRepository _settings;
  final AnnouncementQueue _announcements;
  final EventLogger? _logger;
  final ModePort? _mode;
  final DateTime Function() _clock;
  final Duration dedupeWindow;
  final AnnouncementKeyFactory _keys;

  StreamSubscription<SosEvent>? _subscription;
  bool _inProgress = false;
  DateTime? _lastHandledAt;
  SosOutcome? _lastOutcome;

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
    this.dedupeWindow = const Duration(seconds: 30),
  })  : _events = events,
        _device = device,
        _call = call,
        _settings = settings,
        _announcements = announcements,
        _logger = logger,
        _mode = mode,
        _keys = keys ?? AnnouncementKeyFactory.shared,
        _clock = clock ?? DateTime.now;

  void start() {
    _subscription ??= _events.listen((event) => unawaited(_onEvent(event)));
  }

  Future<void> stop() async {
    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  Future<void> _onEvent(SosEvent event) async {
    if (_inProgress) return;

    final now = _clock();
    final last = _lastHandledAt;
    final outcome = _lastOutcome;

    if (last != null &&
        outcome != null &&
        now.difference(last) < dedupeWindow) {
      await _acknowledge(outcome);
      return;
    }

    _inProgress = true;

    try {
      final result = await _run(event);

      _lastHandledAt = now;
      _lastOutcome = result;

      await _acknowledge(result);
    } finally {
      _inProgress = false;
    }
  }

  Future<SosOutcome> _run(SosEvent event) async {
    UserSettings settings;

    try {
      settings = await _settings.load();
    } catch (_) {
      settings = const UserSettings();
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
