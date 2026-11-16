import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/bench/benchmark_controller.dart';
import '../../application/bench/model_bench_controller.dart';
import '../../application/bench/model_bench_runner.dart';
import '../../application/bench/model_bench_table.dart';

/// Developer panel section "Model ölçümü": one captured frame (memory only)
/// measured on every packaged variant, forward then reverse.
class ModelBenchSection extends ConsumerWidget {
  const ModelBenchSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(modelBenchControllerProvider);
    final controller = ref.read(modelBenchControllerProvider.notifier);
    final otherBenchRunning = ref.watch(
      benchmarkControllerProvider.select((s) => s.running),
    );
    final phase = ref.watch(assistantControllerProvider.select((s) => s.phase));
    final assistantActive =
        phase == AssistantPhase.running ||
        phase == AssistantPhase.starting ||
        phase == AssistantPhase.stopping;
    final blocked = assistantActive || otherBenchRunning;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Model ölçümü', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Tek kare yakalanır (bellekte, diske yazılmaz) ve paketteki her '
          'varyanttan 3 ısınma + 15 ölçümle geçirilir: önce ileri, sonra ters '
          'sırada. Eşikler üretim profilindeki gibidir.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: state.busy || blocked ? null : controller.captureFrame,
              child: const Text('Kare yakala'),
            ),
            FilledButton(
              onPressed: state.busy || blocked || state.frame == null
                  ? null
                  : controller.measure,
              child: const Text('Ölç'),
            ),
            if (state.running)
              OutlinedButton(
                onPressed: state.cancelling ? null : controller.cancel,
                child: Text(state.cancelling ? 'İptal ediliyor' : 'İptal'),
              ),
            OutlinedButton(
              onPressed: state.rows.isEmpty
                  ? null
                  : () => _copy(context, state),
              child: const Text('Panoya kopyala'),
            ),
          ],
        ),
        if (blocked && !state.busy)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Model ölçümü için asistanı durdurun.'),
          ),
        if (state.frameSummary != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(state.frameSummary!),
          ),
        if (state.capturing) const LinearProgressIndicator(),
        if (state.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: state.total == 0 ? null : state.done / state.total,
                ),
                const SizedBox(height: 4),
                Text('${state.done}/${state.total} · ${state.progressLabel}'),
              ],
            ),
          ),
        if (state.message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              state.message!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        for (final row in state.rows) _RowView(row: row),
      ],
    );
  }

  Future<void> _copy(BuildContext context, ModelBenchState state) async {
    final messenger = ScaffoldMessenger.maybeOf(context);

    await Clipboard.setData(
      ClipboardData(
        text: formatModelBenchMarkdown(state.rows, frame: state.frameSummary),
      ),
    );
    messenger?.showSnackBar(
      const SnackBar(content: Text('Ölçüm tablosu panoya kopyalandı.')),
    );
  }
}

class _RowView extends StatelessWidget {
  final ModelBenchRow row;

  const _RowView({required this.row});

  @override
  Widget build(BuildContext context) {
    String ms(Duration? d) =>
        d == null ? '-' : (d.inMicroseconds / 1000).toStringAsFixed(0);

    final headline = row.failed
        ? '${row.variant} · ${row.round} · ${row.error}'
        : '${row.variant} · ${row.round} · medyan ${ms(row.median)} ms · '
              'p95 ${ms(row.p95)} ms · ${row.detectionCount} tespit · '
              'ort. güven ${row.meanTopConfidence.toStringAsFixed(2)}';

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(headline),
          if (!row.failed)
            Text(
              'Sınıflar: ${row.classSummary()}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
