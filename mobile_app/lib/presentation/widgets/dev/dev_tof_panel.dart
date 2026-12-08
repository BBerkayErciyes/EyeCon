import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/dev_providers.dart';
import '../../../application/dev/tof_tracker.dart';
import '../../../domain/entities/dev_feed.dart';
import '../../../domain/entities/device_events.dart';
import '../../../domain/entities/distance_reading.dart';

const double _barMaxMeters = 3.0;

/// ToF A and ToF B: distance, status, age, stale marker, 2.0 / 2.5 m marks and the EXPECTED
/// duty (computed on the phone; never measured).
class DevTofPanel extends ConsumerWidget {
  const DevTofPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(devSnapshotProvider).valueOrNull;
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mesafe sensörleri (ToF)', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Eşleme DOĞRULANMADI: ToF A = sağ taraf / Motor A varsayımdır.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (snapshot == null)
              const Text('Veri bekleniyor')
            else ...[
              _TofRow(
                label: 'ToF A (sağ?)',
                view: snapshot.tofA,
                sensorOk: _sensorOk(snapshot.status, kTofASide),
              ),
              const Divider(height: 24),
              _TofRow(
                label: 'ToF B (sol?)',
                view: snapshot.tofB,
                sensorOk: _sensorOk(snapshot.status, kTofBSide),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

bool? _sensorOk(DeviceStatus? status, TofSide side) =>
    side == TofSide.left ? status?.tofLeftOk : status?.tofRightOk;

/// Why a fresh reading is invalid, as far as the glasses told us: the STATUS flag
/// says whether the sensor answers, never why it does not. `null` when there is
/// nothing to explain.
String? tofInvalidReason(ToFView view, {required bool? sensorOk}) {
  if (view.stale || view.status != RangeStatus.invalid) return null;

  return switch (sensorOk) {
    false => 'ToF geçersiz: gözlük sensörün yanıt vermediğini bildiriyor.',
    true =>
      'ToF geçersiz: sensör yanıt veriyor; okumanın nedeni gönderilmiyor.',
    null => 'ToF geçersiz: gözlük neden bildirmiyor.',
  };
}

class _TofRow extends StatelessWidget {
  final String label;
  final ToFView view;

  /// STATUS flag for this sensor; `null` = not reported.
  final bool? sensorOk;

  const _TofRow({
    required this.label,
    required this.view,
    required this.sensorOk,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meters = view.meters;
    final distanceText = view.valid && meters != null
        ? '${meters.toStringAsFixed(3)} m'
        : '-- m';
    final status = view.hasData ? _statusText(view.status!) : 'veri yok';
    final age = view.age == null ? '--' : '${view.age!.inMilliseconds} ms';
    final reason = tofInvalidReason(view, sensorOk: sensorOk);

    return Semantics(
      container: true,
      label:
          '$label. ${view.valid ? 'Mesafe ${meters!.toStringAsFixed(3)} metre' : 'Geçerli okuma yok'}. '
          'Durum: $status.${view.stale ? ' Veri bayat.' : ''}'
          '${reason == null ? '' : ' $reason'}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
                if (view.stale)
                  Chip(
                    label: Text(view.hasData ? 'BAYAT' : 'VERİ YOK'),
                    backgroundColor: theme.colorScheme.errorContainer,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            Text(
              distanceText,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: view.stale ? theme.disabledColor : null,
              ),
            ),
            Text('Durum: $status  ·  yaş: $age'),
            if (reason != null) Text(reason, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 6),
            _DistanceBar(meters: view.valid ? meters : null),
            const SizedBox(height: 6),
            Text(_expectedText(view), style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }

  static String _statusText(RangeStatus s) => switch (s) {
    RangeStatus.valid => 'geçerli',
    RangeStatus.outOfRange => 'menzil dışı',
    RangeStatus.invalid => 'geçersiz',
  };

  static String _expectedText(ToFView view) {
    final expected = view.expected;

    if (expected == null) {
      return 'Beklenen duty: yok (geçerli okuma gelmiyor; firmware motoru kapatır)';
    }

    final value = switch (expected.zone) {
      DutyZone.off => '%0 (2,5 m üstü: motor kapalı)',
      DutyZone.hold =>
        'tutma bölgesi (2,0–2,5 m: durum korunur, açıksa %$kDutyMinPercent)',
      DutyZone.ramp => '%${expected.percent}',
      DutyZone.max => '%${expected.percent} (0,2 m ve yakını)',
    };

    return 'Beklenen duty: $value\n'
        'beklenen, ölçülmedi: telefonda hesaplanır, motora giden gerçek değer değildir';
  }
}

class _DistanceBar extends StatelessWidget {
  final double? meters;

  const _DistanceBar({required this.meters});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        return SizedBox(
          height: 22,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              if (meters != null)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width:
                      width *
                      (meters!.clamp(0.0, _barMaxMeters) / _barMaxMeters),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              for (final mark in const [kDutyFarM, kDutyOffM])
                Positioned(
                  left: width * mark / _barMaxMeters,
                  top: 0,
                  bottom: 0,
                  child: Container(width: 2, color: scheme.error),
                ),
            ],
          ),
        );
      },
    );
  }
}
