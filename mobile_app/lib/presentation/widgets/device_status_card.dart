import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/device_ui_providers.dart';
import '../../application/status/device_status_controller.dart';
import '../../domain/entities/thermal_level.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/battery_warning_policy.dart';

/// Gözlük durumu: bağlantı, pil yüzdesi (şarj) ve Wi-Fi sinyal kalitesi.
/// Telefon modunda (gözlük yok) görünmez. Tek bir okunabilir etiketle
/// ekran okuyucuya verilir.
class DeviceStatusCard extends ConsumerWidget {
  const DeviceStatusCard({super.key});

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

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // Canlı bölge DEĞİL: pil yüzdesi ve sinyal her STATUS'ta (5 sn) değişebilir
      // ve TalkBack'i sürekli konuşturur. Bağlantı değişimini ana durum kartı
      // (canlı bölge) ve uygulamanın sesli anonsları bildirir.
      child: Semantics(
        container: true,
        header: true,
        label:
            'Gözlük durumu. ${summary.spoken}'
            '. ${thermal.spoken}'
            '${ssid == null ? '' : '. Gözlük ağı: $ssid'}',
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
                          summary.text,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          thermal.text,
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
    ThermalLevel.normal => 'Normal',
    ThermalLevel.warming => 'Isınıyor',
    ThermalLevel.hot => 'Sıcak',
    ThermalLevel.critical => 'Kritik',
    null => 'bilinmiyor',
  };
  final temp = status.chipTempC;
  final value = showValue && level != null && temp != null ? '$temp °C, ' : '';
  final text = 'Gözlük sıcaklığı: $value$word';

  return (text: text, spoken: text.replaceAll(' °C', ' derece'));
}

/// Ekranda ve ekran okuyucuda gösterilen özet (saf; test edilir). Düşük pil
/// yalnızca renkle değil metinle de belirtilir ("(düşük)").
({String text, String spoken, IconData icon}) describeDeviceStatus(
  DeviceStatusState status,
) {
  final link = switch (status.link) {
    DeviceConnectionState.connected => 'Bağlı',
    DeviceConnectionState.incompatible => 'Uyumsuz yazılım',
    _ => 'Bağlı değil',
  };
  final note = status.charging
      ? ' (şarj oluyor)'
      : isDeviceBatteryLow(status)
      ? ' (düşük)'
      : '';
  final battery = status.batteryPercent == null
      ? 'Pil bilinmiyor'
      : 'Pil %${status.batteryPercent}$note';
  final signal = switch (status.signal) {
    SignalQuality.good => 'Sinyal iyi',
    SignalQuality.fair => 'Sinyal orta',
    SignalQuality.weak => 'Sinyal zayıf',
    SignalQuality.unknown => 'Sinyal bilinmiyor',
  };
  final text = '$link · $battery · $signal';

  return (
    text: text,
    spoken: text.replaceAll('%', 'yüzde ').replaceAll(' · ', '. '),
    icon: status.link == DeviceConnectionState.connected
        ? Icons.wifi
        : Icons.wifi_off,
  );
}
