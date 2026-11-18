import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/ports/background_ports.dart';
import '../../domain/ports/emergency_call_port.dart';
import '../../domain/ports/repositories.dart';
import '../speech/announcement_keys.dart';
import '../speech/announcement_queue.dart';

/// Ekran kapalıyken çalışmak için gereken çalışma anı izinlerini, kullanıcı
/// Başlat'a bastığı anda (eylemin bağlamı açıkken) ve izin penceresinden ÖNCE
/// sesli açıklayarak ister:
///
/// - Bildirim izni (Android 13+): ön plan servisinin bildirimi için.
/// - Telefon izni: yalnızca doğrulanmış acil durum kişisi varsa; SOS aramasının
///   ekran kapalıyken görünür bir ekran olmadan yapılabilmesi için.
///
/// Ön plan servisi izinleri (`FOREGROUND_SERVICE*`) yükleme anı izinleridir,
/// kullanıcıya sorulmaz. Her izin uygulama çalıştığı sürece en fazla bir kez
/// istenir; reddedilirse bir kez bilgi verilir, tekrar tekrar rahatsız edilmez.
class BackgroundPermissionCoordinator {
  final NotificationPermissionPort _notifications;
  final EmergencyCallPort _call;
  final SettingsRepository _settings;
  final AnnouncementQueue _announcements;
  final PermissionSettingsPort? _permissionSettings;
  final Duration speakTimeout;
  final AnnouncementKeyFactory _keys;

  bool _askedNotifications = false;
  bool _askedCall = false;

  BackgroundPermissionCoordinator({
    required NotificationPermissionPort notifications,
    required EmergencyCallPort call,
    required SettingsRepository settings,
    required AnnouncementQueue announcements,
    PermissionSettingsPort? permissionSettings,
    this.speakTimeout = const Duration(seconds: 12),
    AnnouncementKeyFactory? keys,
  }) : _notifications = notifications,
       _permissionSettings = permissionSettings,
       _call = call,
       _settings = settings,
       _announcements = announcements,
       _keys = keys ?? AnnouncementKeyFactory.shared;

  /// `speak` false ise (TTS yok) açıklama okunmaz, izinler yine istenir.
  Future<void> ensure({required bool speak}) async {
    await _ensureNotifications(speak);
    await _ensureCall(speak);
  }

  /// Asks for the phone permission again (system dialog only, no speech): used
  /// when the Settings screen opens. Does nothing without a verified contact,
  /// with the permission already granted, or when the system will not show the
  /// dialog any more (permanently denied: only the app settings can help).
  Future<bool> reaskCallPermission() async {
    if (!await _hasVerifiedContact()) return false;
    if (await _call.hasPermission()) return true;

    final denied =
        await _permissionSettings?.isPermanentlyDenied(
          AppPermission.callPhone,
        ) ??
        false;

    if (denied) return false;

    return _call.prepare();
  }

  Future<void> _ensureNotifications(bool speak) async {
    if (_askedNotifications) return;
    if (await _notifications.status() != NotificationPermission.denied) return;

    _askedNotifications = true;

    if (speak) {
      await _say(
        'Ekran kapalıyken de çalışabilmek için bildirim izni gerekiyor. '
        'Şimdi açılacak pencerede İzin ver düğmesine dokunun.',
      );
    }

    if (!await _notifications.request() && speak) {
      await _say(
        'Bildirim izni verilmedi. Uygulama arka planda yine çalışır ama '
        'bildirim görünmez. İzni telefon ayarlarından açabilirsiniz.',
        wait: false,
      );
    }
  }

  Future<void> _ensureCall(bool speak) async {
    if (_askedCall) return;
    if (!await _hasVerifiedContact()) return;
    if (await _call.hasPermission()) return;

    _askedCall = true;

    if (speak) {
      await _say(
        'Ekran kapalıyken acil durum aramasının yapılabilmesi için telefon '
        'izni gerekiyor. Şimdi açılacak pencerede İzin ver düğmesine dokunun.',
      );
    }

    if (!await _call.prepare() && speak) {
      await _say(
        'Telefon izni verilmedi. Ekran kapalıyken acil durum araması '
        'yapılamayabilir. İzni telefon ayarlarından açın.',
        wait: false,
      );
    }
  }

  Future<bool> _hasVerifiedContact() async {
    try {
      return (await _settings.load()).hasVerifiedContact;
    } catch (_) {
      return false;
    }
  }

  /// Açıklamayı kritik öncelikle okutur; sistem izin penceresi konuşmanın
  /// üstüne binmesin diye (en çok `speakTimeout`) bitmesini bekler.
  Future<void> _say(String text, {bool wait = true}) async {
    _announcements.enqueue(
      Announcement(
        key: _keys.next('permission'),
        text: text,
        priority: AnnouncementPriority.critical,
      ),
    );

    if (!wait) return;

    await _announcements.whenIdle.timeout(speakTimeout, onTimeout: () {});
  }
}
