import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_environment.dart';
import '../../../application/device/stream_rate_controller.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../application/status/device_status_controller.dart';
import '../../../domain/entities/thermal_level.dart';

/// "Akış hızı: 5 / 10 / 15 fps" (developer mode, device environment only) with the rate the
/// phone asked for next to the rate the glasses report in STREAM_STATE, plus the thermal level
/// and die temperature from STATUS. The phone never computes a level itself.
class DevStreamRatePanel extends ConsumerWidget {
  const DevStreamRatePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = ref.watch(appEnvironmentProvider) == AppEnvironment.device;
    final developer = ref.watch(
      userSettingsControllerProvider.select((s) => s.developerMode),
    );

    if (!device || !developer) return const SizedBox.shrink();

    final requested = ref.watch(requestedStreamFpsProvider);
    final status = ref.watch(deviceStatusControllerProvider);
    final used = status.stream?.fpsMax;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text('Akış hızı', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Semantics(
          container: true,
          label: 'Akış hızı. Seçili: $requested fps.',
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (final fps in kStreamFpsChoices)
                ButtonSegment(value: fps, label: Text('$fps fps')),
            ],
            selected: {requested},
            onSelectionChanged: (next) =>
                ref.read(requestedStreamFpsProvider.notifier).state =
                    next.first,
          ),
        ),
        const SizedBox(height: 4),
        Text(describeStreamRate(requested: requested, used: used)),
        Text(
          describeDevThermal(
            level: status.thermalLevel,
            chipTempC: status.chipTempC,
          ),
        ),
        Text(
          'Bağlanınca ve seçim değişince bir kez gönderilir; kritik SOS '
          'penceresinde gönderilmez. Seçim uygulama kapanınca 15 fps\'e döner.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// "İstenen: 15 fps / Gözlüğün kullandığı: 5 fps". Pure; tested.
String describeStreamRate({required int requested, int? used}) =>
    'İstenen: $requested fps / Gözlüğün kullandığı: '
    '${used == null ? 'bilinmiyor' : '$used fps'}';

/// Level and die temperature exactly as STATUS reported them. Pure; tested.
String describeDevThermal({ThermalLevel? level, int? chipTempC}) {
  if (level == null) return 'Isı seviyesi: bilinmiyor (STATUS uzantısı yok)';

  final name = switch (level) {
    ThermalLevel.normal => 'NORMAL',
    ThermalLevel.warming => 'WARMING (en çok 5 fps)',
    ThermalLevel.hot => 'HOT (koruma modu, kamera kapalı)',
    ThermalLevel.critical => 'CRITICAL (koruma modu, kamera kapalı)',
  };

  return 'Isı seviyesi: $name, çip ${chipTempC == null ? '?' : '$chipTempC °C'}';
}
