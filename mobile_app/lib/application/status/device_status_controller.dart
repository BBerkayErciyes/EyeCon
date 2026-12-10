import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/device_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/device_events.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/battery_warning_policy.dart';
import '../../domain/services/thermal_announcement_policy.dart';
import '../speech/announcement_keys.dart';
import '../../domain/localization/app_language.dart';

class DeviceStatusState {
  final int? batteryPercent;
  final bool charging;
  final int? rssiDbm;

  /// Gözlük bağlantısı; telefon modunda (gözlük yok) null.
  final DeviceConnectionState? link;

  /// Glasses die temperature (whole degrees C) and thermal level from the STATUS
  /// temperature extension; `null` = unknown (old STATUS, no STATUS yet).
  final int? chipTempC;
  final ThermalLevel? thermalLevel;

  /// Last STREAM_STATE of this connection; `null` = none received.
  final DeviceStreamState? stream;

  const DeviceStatusState({
    this.batteryPercent,
    this.charging = false,
    this.rssiDbm,
    this.link,
    this.chipTempC,
    this.thermalLevel,
    this.stream,
  });

  SignalQuality get signal => signalQualityOf(rssiDbm);

  DeviceStatusState copyWith({
    int? batteryPercent,
    bool? charging,
    int? rssiDbm,
    bool clearRssi = false,
    DeviceConnectionState? link,
    bool clearLink = false,
    int? chipTempC,
    ThermalLevel? thermalLevel,
    bool setThermal = false,
    DeviceStreamState? stream,
    bool clearStream = false,
  }) {
    return DeviceStatusState(
      batteryPercent: batteryPercent ?? this.batteryPercent,
      charging: charging ?? this.charging,
      rssiDbm: clearRssi ? null : (rssiDbm ?? this.rssiDbm),
      link: clearLink ? null : (link ?? this.link),
      // A STATUS replaces the thermal fields as a pair: one without the extension
      // makes them unknown instead of keeping a stale reading.
      chipTempC: setThermal ? chipTempC : this.chipTempC,
      thermalLevel: setThermal ? thermalLevel : this.thermalLevel,
      stream: clearStream ? null : (stream ?? this.stream),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceStatusState &&
      other.batteryPercent == batteryPercent &&
      other.charging == charging &&
      other.rssiDbm == rssiDbm &&
      other.link == link &&
      other.chipTempC == chipTempC &&
      other.thermalLevel == thermalLevel &&
      other.stream == stream;

  @override
  int get hashCode => Object.hash(
    batteryPercent,
    charging,
    rssiDbm,
    link,
    chipTempC,
    thermalLevel,
    stream,
  );
}

/// Gözlükten gelen STATUS (pil, RSSI, şarj) ve bağlantı durumunu izler;
/// ana ekranda gösterilmek üzere durumu tutar ve düşük (< %15) / kritik (< %5)
/// pil için sesli uyarı verir. Uyarılar histerezislidir (bkz.
/// `BatteryWarningPolicy`); pil olayları olay günlüğüne yazılır.
class DeviceStatusController extends Notifier<DeviceStatusState> {
  /// Fallback when the source has no battery flags (in-app mock, phone): the app's own
  /// 15 % / 5 % thresholds on the percent.
  final BatteryWarningPolicy _policy = BatteryWarningPolicy();

  /// Decision D9: in device mode the warnings follow the glasses' flags (STATUS
  /// lowBattery / critical, MODE_STATE override).
  final BatteryFlagWarningPolicy _flagPolicy = BatteryFlagWarningPolicy();
  BatteryFlag _statusFlag = BatteryFlag.normal;
  BatteryFlag _overrideFlag = BatteryFlag.normal;
  bool _flagsSeen = false;

  /// Speaks once per ENTRY into warming / protection mode, and when the glasses cool down.
  final ThermalAnnouncementPolicy _thermalPolicy = ThermalAnnouncementPolicy();

  StreamSubscription<DeviceStatus>? _statusSubscription;
  StreamSubscription<DeviceConnectionState>? _connectionSubscription;
  StreamSubscription<ModeState>? _modeSubscription;
  StreamSubscription<DeviceStreamState>? _streamSubscription;

  @override
  DeviceStatusState build() {
    ref.onDispose(() {
      unawaited(_statusSubscription?.cancel());
      unawaited(_connectionSubscription?.cancel());
      unawaited(_modeSubscription?.cancel());
      unawaited(_streamSubscription?.cancel());
    });

    return const DeviceStatusState();
  }

  void start() {
    if (_statusSubscription != null) return;

    _policy.reset();
    _flagPolicy.reset();
    _statusFlag = BatteryFlag.normal;
    _overrideFlag = BatteryFlag.normal;
    _flagsSeen = false;
    _thermalPolicy.reset();
    state = DeviceStatusState(link: ref.read(deviceConnectionProvider).state);

    if (ref.read(appEnvironmentProvider) == AppEnvironment.device) {
      _modeSubscription = ref
          .read(modePortProvider)
          .states
          .listen(_onModeState);
    }

    _statusSubscription = ref
        .read(deviceStatusPortProvider)
        .statuses
        .listen(_onStatus);
    _connectionSubscription = ref
        .read(deviceConnectionProvider)
        .states
        .listen(_onConnection);
    _streamSubscription = ref
        .read(streamStatePortProvider)
        .streamStates
        .listen((stream) => state = state.copyWith(stream: stream));
  }

  Future<void> stop() async {
    final status = _statusSubscription;
    final connection = _connectionSubscription;
    final mode = _modeSubscription;
    final stream = _streamSubscription;

    _streamSubscription = null;
    _statusSubscription = null;
    _connectionSubscription = null;
    _modeSubscription = null;

    // İptalin tamamlanmasını beklemek gerekmez (kapatma yolunu yavaşlatır).
    unawaited(status?.cancel());
    unawaited(connection?.cancel());
    unawaited(mode?.cancel());
    unawaited(stream?.cancel());

    // Nothing is observed any more (phone mode has no glasses: link stays null).
    if (state.link != null) _onConnection(DeviceConnectionState.listening);
  }

  /// Signal, temperature and stream state belong to a live connection: without
  /// one they become unknown instead of showing the last values.
  void _onConnection(DeviceConnectionState link) {
    final lost = link != DeviceConnectionState.connected;

    state = state.copyWith(
      link: link,
      clearRssi: lost,
      setThermal: lost,
      clearStream: lost,
    );
  }

  void _onStatus(DeviceStatus status) {
    state = state.copyWith(
      batteryPercent: status.batteryPercent,
      charging: status.charging,
      rssiDbm: status.rssiDbm,
      chipTempC: status.chipTempC,
      thermalLevel: status.thermalLevel,
      setThermal: true,
    );

    _announceThermal(status.thermalLevel);

    final flag = status.batteryFlag;

    if (flag != null) {
      _statusFlag = flag;
      _flagsSeen = true;
      _warnFromFlags();
      return;
    }

    // Flags drive the warnings once the glasses have sent any; the percent path is the
    // fallback for sources without flags.
    if (_flagsSeen) return;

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

  /// One sentence per thermal state entry. `high`, below SOS (`critical`), and
  /// interruptible: an SOS sentence cuts it and is never queued behind it.
  void _announceThermal(ThermalLevel? level) {
    final text = _thermalPolicy.update(
      level,
      now: ref.read(diagnosticsClockProvider)(),
    );

    if (text == null) return;

    ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: AnnouncementKeyFactory.shared.next('thermal'),
            text: text,
            priority: AnnouncementPriority.high,
            interruptible: true,
          ),
        );
  }

  /// MODE_STATE override: critical -> critical, lowBattery -> low (device mode only).
  void _onModeState(ModeState mode) {
    _overrideFlag = switch (mode.overrideKind) {
      ModeOverride.critical => BatteryFlag.critical,
      ModeOverride.lowBattery => BatteryFlag.low,
      _ => BatteryFlag.normal,
    };
    _flagsSeen = true;
    _warnFromFlags();
  }

  void _warnFromFlags() {
    final level = _statusFlag.index >= _overrideFlag.index
        ? _statusFlag
        : _overrideFlag;

    switch (_flagPolicy.update(level, charging: state.charging)) {
      case BatteryWarning.none:
        return;
      case BatteryWarning.low:
        _warn(state.batteryPercent, critical: false);
      case BatteryWarning.critical:
        _warn(state.batteryPercent, critical: true);
    }
  }

  void _warn(int? percent, {required bool critical}) {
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
            text: percent == null
                ? (critical
                      ? tr(
                          'Gözlük pili kritik. Hemen şarj edin.',
                          'Glasses battery critical. Charge now.',
                        )
                      : tr('Gözlük pili düşük.', 'Glasses battery low.'))
                : critical
                ? tr(
                    'Gözlük pili yüzde $percent, kritik. Hemen şarj edin.',
                    'Glasses battery $percent percent, critical. Charge now.',
                  )
                : tr(
                    'Gözlük pili yüzde $percent, düşük.',
                    'Glasses battery $percent percent, low.',
                  ),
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
