import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/ports/repositories.dart';
import '../logging/event_logger.dart';
import '../speech/announcement_queue.dart';
import '../../domain/localization/app_language.dart';

/// `ModePort` durum değişimlerini kullanıcıya sesli bildirir, olay günlüğüne
/// yazar ve son kullanıcı modunu kalıcılaştırır.
class ModeObserver {
  final ModePort _mode;
  final AnnouncementQueue _announcements;
  final EventLogger? _logger;
  final SettingsRepository? _settings;

  final bool _announceHomeOnConnect;
  ModeState? _previous;
  StreamSubscription<ModeState>? _subscription;

  ModeObserver({
    required ModePort mode,
    required AnnouncementQueue announcements,
    EventLogger? logger,
    SettingsRepository? settings,
    bool announceHomeOnConnect = false,
  }) : _announceHomeOnConnect = announceHomeOnConnect,
       _mode = mode,
       _announcements = announcements,
       _logger = logger,
       _settings = settings;

  /// Kayıtlı son kullanıcı modunu cihaza uygular (firmware yeniden başladıysa
  /// protokoldeki `cause=boot` durumuna karşılık gelir) ve dinlemeye başlar.
  Future<void> start() async {
    if (_subscription != null) return;

    _previous = _mode.state;
    _subscription = _mode.states.listen(_onState);

    final settings = _settings;

    if (settings == null) return;

    try {
      final saved = (await settings.load()).lastUserMode;

      if (saved != null && saved != _mode.state.userMode) {
        await _mode.setMode(saved);
      }
    } catch (_) {
      // Kayıtlı mod okunamazsa mevcut mod korunur.
    }
  }

  Future<void> stop() async {
    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void _onState(ModeState next) {
    final previous = _previous ?? next;

    _previous = next;

    _log(previous, next);
    _persist(previous, next);
    _announce(previous, next);
    _restoreAfterBoot(next);
  }

  /// Gözlük yeniden başlamışsa (`cause=boot`) kayıtlı kullanıcı modu geri
  /// verilir; aksi halde gözlüğün modu olduğu gibi benimsenir (protokol §3).
  void _restoreAfterBoot(ModeState state) {
    final settings = _settings;

    if (settings == null ||
        state.cause != ModeCause.boot ||
        state.power != PowerState.active) {
      return;
    }

    unawaited(() async {
      try {
        final saved = (await settings.load()).lastUserMode;

        if (saved != null && saved != _mode.state.userMode) {
          await _mode.setMode(saved);
        }
      } catch (_) {
        // Geri yükleme başarısızsa gözlüğün modu kalır.
      }
    }());
  }

  void _log(ModeState previous, ModeState next) {
    if (previous.overrideKind != next.overrideKind) {
      _logger?.log(
        EventType.override,
        severity: next.overrideKind == ModeOverride.critical
            ? EventSeverity.critical
            : EventSeverity.warning,
        payload: {
          'from': previous.overrideKind.name,
          'to': next.overrideKind.name,
          'power': next.power.name,
        },
      );
    }

    if (previous.userMode != next.userMode ||
        previous.effective != next.effective) {
      _logger?.log(
        EventType.modeChange,
        payload: {
          'user': next.userMode.name,
          'effective': next.effective.name,
          'cause': next.cause.name,
        },
      );
    }
  }

  void _persist(ModeState previous, ModeState next) {
    final settings = _settings;

    // `cause=boot` durumu kullanıcının seçimi değil, gözlüğün varsayılanıdır;
    // yazılırsa geri yüklenecek kayıtlı mod ezilirdi.
    if (settings == null ||
        previous.userMode == next.userMode ||
        next.cause == ModeCause.boot) {
      return;
    }

    unawaited(() async {
      try {
        final current = await settings.load();

        await settings.save(current.copyWith(lastUserMode: next.userMode));
      } catch (_) {
        // Kalıcılaştırma başarısızlığı mod değişimini engellemez.
      }
    }());
  }

  OperatingMode _shown(ModeState state) =>
      state.power == PowerState.active ? state.effective : state.userMode;

  void _announce(ModeState previous, ModeState next) {
    if (previous.overrideKind != next.overrideKind) {
      _announceOverride(previous, next);
      return;
    }

    if (previous.power != next.power && next.power == PowerState.sosWindow) {
      _say(
        'power:sos',
        tr(
          'Acil durum penceresi açık. SOS için düğmeyi basılı tutun.',
          'The emergency window is open. Press and hold the button for SOS.',
        ),
        AnnouncementPriority.critical,
      );
      return;
    }

    final shown = _shown(next);
    // Real glasses already in Home when the link comes up: nothing changed, but the user
    // must still hear that there is no obstacle warning.
    final connectedInHome =
        _announceHomeOnConnect &&
        previous.power == PowerState.grace &&
        next.power == PowerState.active &&
        next.obstacleWarningOff;

    if (_shown(previous) != shown || connectedInHome) {
      _say('mode:${shown.name}', _modeText(shown), AnnouncementPriority.high);
    }
  }

  void _announceOverride(ModeState previous, ModeState next) {
    switch (next.overrideKind) {
      case ModeOverride.lowBattery:
        if (previous.overrideKind == ModeOverride.critical) {
          // Kritikten çıkış %8'de olur; pil hâlâ düşük bölgededir.
          _say(
            'override:recovered',
            tr(
              'Pil kritik seviyeden çıktı ama hâlâ düşük. '
                  'Gözlük yeniden bağlanıyor.',
              'The battery is no longer critical but still low. The glasses are reconnecting.',
            ),
            AnnouncementPriority.high,
          );
          return;
        }

        _say(
          'override:low',
          next.userMode == OperatingMode.full
              ? tr(
                  'Pil düşük. Tam mod yerine tasarruf modu kullanılıyor.',
                  'Battery low. Using saver mode instead of full mode.',
                )
              : tr('Pil düşük.', 'Battery low.'),
          AnnouncementPriority.high,
        );
      case ModeOverride.critical:
        _say(
          'override:critical',
          next.obstacleWarningOff
              ? tr(
                  'Pil kritik. Bağlantı kapatıldı. Ev modunda engel uyarısı '
                      'kapalı. Acil durum için düğmeyi basılı tutun.',
                  'Battery critical. The connection is closed. In Home mode the obstacle warning is off. For an emergency, press and hold the button.',
                )
              : tr(
                  'Pil kritik. Bağlantı kapatıldı, yalnızca engel uyarısı açık. '
                      'Acil durum için düğmeyi basılı tutun.',
                  'Battery critical. The connection is closed; only obstacle warnings are on. For an emergency, press and hold the button.',
                ),
          AnnouncementPriority.critical,
        );
      case ModeOverride.offlineReflex:
        _say(
          'override:offline',
          next.obstacleWarningOff
              ? tr(
                  'Telefon bağlantısı yok. Ev modunda engel uyarısı kapalı.',
                  'No phone connection. In Home mode the obstacle warning is off.',
                )
              : tr(
                  'Telefon bağlantısı yok. Yalnızca engel uyarısı açık.',
                  'No phone connection. Only obstacle warnings are on.',
                ),
          AnnouncementPriority.high,
        );
      case ModeOverride.none:
        switch (previous.overrideKind) {
          case ModeOverride.critical:
            _say(
              'override:recovered',
              tr(
                'Pil yeterli. Gözlük yeniden bağlanıyor.',
                'Battery is sufficient. The glasses are reconnecting.',
              ),
              AnnouncementPriority.high,
            );
          case ModeOverride.offlineReflex:
            _say(
              'override:awake',
              tr('Gözlük uyandı.', 'The glasses woke up.'),
              AnnouncementPriority.high,
            );
          case ModeOverride.lowBattery:
            _say(
              'override:recovered',
              tr('Pil yeterli.', 'Battery is sufficient.'),
              AnnouncementPriority.normal,
            );
          case ModeOverride.none:
            break;
        }
    }
  }

  String _modeText(OperatingMode mode) {
    switch (mode) {
      case OperatingMode.home:
        return tr(
          'Ev modu. Kamera kapalı, engel uyarısı kapalı.',
          'Home mode. Camera off, obstacle warning off.',
        );
      case OperatingMode.saver:
        return tr(
          'Tasarruf modu. Yakın engelde görüntü alınır.',
          'Saver mode. An image is taken when an obstacle is close.',
        );
      case OperatingMode.full:
        return tr(
          'Tam mod. Kamera sürekli açık.',
          'Full mode. Camera always on.',
        );
    }
  }

  void _say(String key, String text, AnnouncementPriority priority) {
    _announcements.enqueue(
      Announcement(key: key, text: text, priority: priority),
    );
  }
}
