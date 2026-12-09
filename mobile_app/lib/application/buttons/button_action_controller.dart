import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/mode_ports.dart';
import '../logging/event_logger.dart';
import '../speech/announcement_queue.dart';

/// BUTTON_EVENT -> eylem:
/// - tek basış: tanı (`onRecognise`)
/// - çift basış: barkod/içindekiler okuma (`onReadText`); okuma sürerken ikinci
///   çift basış onu SESSİZCE iptal eder (`onCancelRead`)
/// - üçlü basış: mod döngüsü (Home -> Saver -> Full -> Home); sesli bildirimi
///   `ModeObserver` yapar
///
/// SOS (5 sn basılı tutma) ayrı olaydır: bkz. `SosController`.
class ButtonActionController {
  final Stream<ButtonEvent> _buttons;
  final ModePort _mode;
  final Future<void> Function() _onRecognise;
  final Future<void> Function() _onReadText;
  final bool Function()? _isReadingActive;
  final void Function()? _onCancelRead;
  final AnnouncementQueue _announcements;
  final EventLogger? _logger;

  StreamSubscription<ButtonEvent>? _subscription;
  final Set<ButtonGesture> _running = {};

  ButtonActionController({
    required Stream<ButtonEvent> buttons,
    required ModePort mode,
    required Future<void> Function() onRecognise,
    required Future<void> Function() onReadText,
    bool Function()? isReadingActive,
    void Function()? onCancelRead,
    required AnnouncementQueue announcements,
    EventLogger? logger,
  }) : _buttons = buttons,
       _mode = mode,
       _onRecognise = onRecognise,
       _onReadText = onReadText,
       _isReadingActive = isReadingActive,
       _onCancelRead = onCancelRead,
       _announcements = announcements,
       _logger = logger;

  void start() {
    _subscription ??= _buttons.listen((event) => unawaited(_handle(event)));
  }

  Future<void> stop() async {
    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  Future<void> _handle(ButtonEvent event) async {
    _logger?.log(
      EventType.button,
      payload: {'gesture': event.gesture.name, 'side': event.side.name},
    );

    // Uyandıran basış bir hareket değildir.
    if (await _mode.wakeFromButton()) return;

    final power = _mode.state.power;

    // Tanı ve metin okuma için gözlük bağlı olmalı (kamera istemciye gider).
    if (event.gesture != ButtonGesture.triple && power != PowerState.active) {
      _say('button:offline', 'Gözlük bağlı değil.');
      return;
    }

    switch (event.gesture) {
      case ButtonGesture.single:
        await _once(event.gesture, _onRecognise);
      case ButtonGesture.double:
        // A reading is running: this press cancels it (silently), it does not
        // start another one.
        if (_isReadingActive?.call() ?? false) {
          _onCancelRead?.call();
          return;
        }

        await _once(event.gesture, _onReadText);
      case ButtonGesture.triple:
        final next = await _mode.cycle();

        if (next == null) _say('button:locked', 'Mod şu anda değiştirilemez.');
    }
  }

  /// Aynı hareketin eylemi sürerken gelen tekrarlar yok sayılır.
  Future<void> _once(
    ButtonGesture gesture,
    Future<void> Function() action,
  ) async {
    if (!_running.add(gesture)) return;

    try {
      await action();
    } catch (_) {
      _say('button:error', 'İşlem başarısız oldu.');
    } finally {
      _running.remove(gesture);
    }
  }

  void _say(String key, String text) {
    _announcements.enqueue(
      Announcement(key: key, text: text, priority: AnnouncementPriority.high),
    );
  }
}
