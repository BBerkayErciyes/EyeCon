import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../application/status/device_status_controller.dart';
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
    final scheme = Theme.of(context).colorScheme;
    final low = (status.batteryPercent ?? 100) < 15 && !status.charging;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        liveRegion: true,
        label: 'Gözlük durumu. ${summary.spoken}',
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
                    child: Text(
                      summary.text,
                      style: Theme.of(context).textTheme.titleMedium,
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

/// Ekranda ve ekran okuyucuda gösterilen özet (saf; test edilir).
({String text, String spoken, IconData icon}) describeDeviceStatus(
  DeviceStatusState status,
) {
  final link = switch (status.link) {
    DeviceConnectionState.connected => 'Bağlı',
    DeviceConnectionState.incompatible => 'Uyumsuz yazılım',
    _ => 'Bağlı değil',
  };
  final battery = status.batteryPercent == null
      ? 'Pil bilinmiyor'
      : 'Pil %${status.batteryPercent}${status.charging ? ' (şarj oluyor)' : ''}';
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
        ? Icons.bluetooth_connected
        : Icons.bluetooth_disabled,
  );
}
