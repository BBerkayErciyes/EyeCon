import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/device_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/battery_warning_policy.dart';
import '../speech/announcement_keys.dart';

class DeviceStatusState {
  final int? batteryPercent;
  final bool charging;
  final int? rssiDbm;

  /// Gözlük bağlantısı; telefon modunda (gözlük yok) null.
  final DeviceConnectionState? link;

  const DeviceStatusState({
    this.batteryPercent,
    this.charging = false,
    this.rssiDbm,
    this.link,
  });

  SignalQuality get signal => signalQualityOf(rssiDbm);

  DeviceStatusState copyWith({
    int? batteryPercent,
    bool? charging,
    int? rssiDbm,
    DeviceConnectionState? link,
    bool clearLink = false,
  }) {
    return DeviceStatusState(
      batteryPercent: batteryPercent ?? this.batteryPercent,
      charging: charging ?? this.charging,
      rssiDbm: rssiDbm ?? this.rssiDbm,
      link: clearLink ? null : (link ?? this.link),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceStatusState &&
      other.batteryPercent == batteryPercent &&
      other.charging == charging &&
      other.rssiDbm == rssiDbm &&
      other.link == link;

  @override
  int get hashCode => Object.hash(batteryPercent, charging, rssiDbm, link);
}

/// Gözlükten gelen STATUS (pil, RSSI, şarj) ve bağlantı durumunu izler;
/// ana ekranda gösterilmek üzere durumu tutar ve düşük (< %15) / kritik (< %5)
/// pil için sesli uyarı verir. Uyarılar histerezislidir (bkz.
/// `BatteryWarningPolicy`); pil olayları olay günlüğüne yazılır.
class DeviceStatusController extends Notifier<DeviceStatusState> {
  final BatteryWarningPolicy _policy = BatteryWarningPolicy();

  StreamSubscription<DeviceStatus>? _statusSubscription;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;

  @override
  DeviceStatusState build() {
    ref.onDispose(() {
      unawaited(_statusSubscription?.cancel());
      unawaited(_connectionSubscription?.cancel());
    });

    return const DeviceStatusState();
  }

  void start() {
    if (_statusSubscription != null) return;

    _policy.reset();
    state = DeviceStatusState(link: ref.read(deviceConnectionProvider).state);
    _statusSubscription = ref
        .read(deviceStatusPortProvider)
        .statuses
        .listen(_onStatus);
    _connectionSubscription = ref
        .read(deviceConnectionProvider)
        .states
        .listen(_onConnection);
  }

  Future<void> stop() async {
    final status = _statusSubscription;
    final connection = _connectionSubscription;

    _statusSubscription = null;
    _connectionSubscription = null;

    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(status?.cancel());
    unawaited(connection?.cancel());
  }

  void _onConnection(DeviceConnectionState link) {
    state = state.copyWith(link: link);
  }

  void _onStatus(DeviceStatus status) {
    state = state.copyWith(
      batteryPercent: status.batteryPercent,
      charging: status.charging,
      rssiDbm: status.rssiDbm,
    );

    final percent = status.batteryPercent;

    if (percent == null) return;

    switch (_policy.update(percent, charging: status.charging)) {
      case BatteryWarning.none:
        return;
      case BatteryWarning.low:
        _warn(percent, critical: false);
      case BatteryWarning.critical:
        _warn(percent, critical: true);
    }
  }

  void _warn(int percent, {required bool critical}) {
    ref
        .read(eventLoggerProvider)
        .log(
          EventType.battery,
          severity: critical ? EventSeverity.critical : EventSeverity.warning,
          payload: {'percent': percent, 'level': critical ? 'critical' : 'low'},
        );

    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('battery'),
            text: critical
                ? 'Gözlük pili yüzde $percent, kritik. Hemen şarj edin.'
                : 'Gözlük pili yüzde $percent, düşük.',
            priority: critical
                ? AnnouncementPriority.critical
                : AnnouncementPriority.high,
          ),
        );
  }
}

final deviceStatusControllerProvider =
    NotifierProvider<DeviceStatusController, DeviceStatusState>(
      DeviceStatusController.new,
    );
