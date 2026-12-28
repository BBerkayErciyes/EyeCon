import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../application/status/device_status_controller.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/battery_warning_policy.dart';
import '../../domain/localization/app_language.dart';

/// Gözlük durumu: bağlantı, pil yüzdesi (şarj) ve Wi-Fi sinyal kalitesi.
/// Telefon modunda (gözlük yok) görünmez. Tek bir okunabilir etiketle
/// ekran okuyucuya verilir.
class DeviceStatusCard extends ConsumerWidget {
  /// Developer screen: also show whether the camera stream is running, and
  /// "—" for signal and temperature while there is no connection.
  final bool developerView;

  const DeviceStatusCard({super.key, this.developerView = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(appEnvironmentProvider) == AppEnvironment.phone) {
      return const SizedBox.shrink();
    }

    final status = ref.watch(deviceStatusControllerProvider);
    final summary = describeDeviceStatus(status);
    final ssid = ref.watch(pairedSsidProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final low = isDeviceBatteryLow(status);
    final thermal = describeGlassesThermal(status, showValue: !kReleaseMode);
    final dash =
        developerView && status.link != DeviceConnectionState.connected;
    final stream = developerView
        ? describeGlassesStream(
            status,
            mode: ref.watch(modePortProvider).state.effective,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // Canlı bölge DEĞİL: pil yüzdesi ve sinyal her STATUS'ta (5 sn) değişebilir
      // ve TalkBack'i sürekli konuşturur. Bağlantı değişimini ana durum kartı
      // (canlı bölge) ve uygulamanın sesli anonsları bildirir.
      child: Semantics(
        container: true,
        header: true,
        label:
            '${tr('Gözlük durumu', 'Glasses status')}. ${summary.spoken}'
            '. ${thermal.spoken}'
            '${stream == null ? '' : '. $stream'}'
            '${ssid == null ? '' : '. ${tr('Gözlük ağı', 'Glasses network')}: $ssid'}',
        child: ExcludeSemantics(
          child: Card(
            color: low ? scheme.errorContainer : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(summary.icon, size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          // Screen readers keep the spoken word "bilinmiyor".
                          dash
                              ? summary.text.replaceFirst(
                                  tr('Sinyal bilinmiyor', 'Signal unknown'),
                                  tr('Sinyal —', 'Signal —'),
                                )
                              : summary.text,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          dash
                              ? thermal.text.replaceFirst(
                                  tr('bilinmiyor', 'unknown'),
                                  '—',
                                )
                              : thermal.text,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (stream != null)
                          Text(
                            stream,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        if (ssid != null)
                          Text(
                            'Wi-Fi: $ssid',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Kartın kırmızı gösterildiği düşük pil durumu (%15 altı, şarj olmuyor).
bool isDeviceBatteryLow(DeviceStatusState status) =>
    (status.batteryPercent ?? 100) < 15 && !status.charging;

/// "Gözlük sıcaklığı" row: the level word always, the number only when [showValue]
/// (profile and debug builds; release shows the level alone). Pure; tested. It
/// never says the glasses are safe: only what the firmware reported.
({String text, String spoken}) describeGlassesThermal(
  DeviceStatusState status, {
  required bool showValue,
}) {
  final level = status.thermalLevel;
  final word = switch (level) {
    ThermalLevel.normal => tr('Normal', 'Normal'),
    ThermalLevel.warming => tr('Isınıyor', 'Warming'),
    ThermalLevel.hot => tr('Sıcak', 'Hot'),
    ThermalLevel.critical => tr('Kritik', 'Critical'),
    null => tr('bilinmiyor', 'unknown'),
  };
  final temp = status.chipTempC;
  final value = showValue && level != null && temp != null ? '$temp °C, ' : '';
  final text = '${tr('Gözlük sıcaklığı', 'Glasses temperature')}: $value$word';

  return (
    text: text,
    spoken: text.replaceAll(' °C', tr(' derece', ' degrees')),
  );
}

/// Visible thermal banner text, or `null` while nothing is limited (normal or unknown,
/// e.g. old firmware without the STATUS extension). [protection] marks HOT/CRITICAL:
/// the camera is off but the glasses are still connected. Pure; tested.
({String text, bool protection})? describeThermalNotice(ThermalLevel? level) =>
    switch (level) {
      ThermalLevel.warming => (
        text: tr(
          'Gözlük ısındı: görüntü hızı düşürüldü (en çok 5 fps).',
          'Glasses warm: video rate lowered (at most 5 fps).',
        ),
        protection: false,
      ),
      ThermalLevel.hot || ThermalLevel.critical => (
        text: tr(
          'Koruma modu: gözlük aşırı ısındı, kamera kapalı. Gözlük bağlı; '
              'soğuyunca otomatik devam eder.',
          'Protection mode: glasses too hot, camera off. Still connected; '
              'resumes by itself when cool.',
        ),
        protection: true,
      ),
      _ => null,
    };

/// Camera stream line (developer screen). STREAM_STATE carries only on/off, so
/// the reason is derived from the thermal level and the mode; when neither
/// explains a stopped stream it says that no reason was reported. Pure; tested.
String describeGlassesStream(
  DeviceStatusState status, {
  required OperatingMode mode,
}) {
  final stream = status.stream;

  if (status.link != DeviceConnectionState.connected || stream == null) {
    return tr('Akış: bilinmiyor', 'Stream: unknown');
  }

  if (stream.active) {
    return status.thermalLevel == ThermalLevel.warming
        ? tr(
            'Akış: çalışıyor (ısınma: en çok 5 fps)',
            'Stream: running (warming: at most 5 fps)',
          )
        : tr('Akış: çalışıyor', 'Stream: running');
  }

  return switch (status.thermalLevel) {
    ThermalLevel.critical || ThermalLevel.hot => tr(
      'Akış: kapalı (koruma modu, kamera kapalı)',
      'Stream: off (protection mode, camera off)',
    ),
    _ when mode != OperatingMode.full => tr(
      'Akış: kapalı (Tam mod değil)',
      'Stream: off (not in Full mode)',
    ),
    _ => tr(
      'Akış: durdu (neden bildirilmedi)',
      'Stream: stopped (no reason reported)',
    ),
  };
}

/// Ekranda ve ekran okuyucuda gösterilen özet (saf; test edilir). Düşük pil
/// yalnızca renkle değil metinle de belirtilir ("(düşük)").
({String text, String spoken, IconData icon}) describeDeviceStatus(
  DeviceStatusState status,
) {
  final link = switch (status.link) {
    DeviceConnectionState.connected => tr('Bağlı', 'Connected'),
    DeviceConnectionState.incompatible => tr(
      'Uyumsuz yazılım',
      'Incompatible software',
    ),
    _ => tr('Bağlı değil', 'Not connected'),
  };
  final note = status.charging
      ? tr(' (şarj oluyor)', ' (charging)')
      : isDeviceBatteryLow(status)
      ? tr(' (düşük)', ' (low)')
      : '';
  final battery = status.batteryPercent == null
      ? tr('Pil bilinmiyor', 'Battery unknown')
      : tr(
          'Pil %${status.batteryPercent}$note',
          'Battery ${status.batteryPercent}%$note',
        );
  final signal = switch (status.signal) {
    SignalQuality.good => tr('Sinyal iyi', 'Signal good'),
    SignalQuality.fair => tr('Sinyal orta', 'Signal fair'),
    SignalQuality.weak => tr('Sinyal zayıf', 'Signal weak'),
    SignalQuality.unknown => tr('Sinyal bilinmiyor', 'Signal unknown'),
  };
  final text = '$link · $battery · $signal';

  return (
    text: text,
    spoken: text
        .replaceAll('%', L10n.isEnglish ? ' percent' : 'yüzde ')
        .replaceAll(' · ', '. '),
    icon: status.link == DeviceConnectionState.connected
        ? Icons.wifi
        : Icons.wifi_off,
  );
}
