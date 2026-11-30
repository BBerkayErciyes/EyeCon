import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/speech_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/pipeline/obstacle_report.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
import 'section_header.dart';
import '../../domain/localization/app_language.dart';

const ObstacleAnnouncementFormatter _formatter =
    ObstacleAnnouncementFormatter();

/// One row per announced obstacle; [percent] is shown on screen only.
List<({String text, int? percent})> _analysisRows(ObstacleReport? report) {
  if (report == null) return const [];

  return [
    for (final obstacle in report.obstacles)
      if ((_formatter.format(obstacle)?.text ?? '').isNotEmpty)
        (
          text: _formatter.format(obstacle)!.text,
          percent: obstacle.confidence == null
              ? null
              : (obstacle.confidence! * 100).round(),
        ),
  ];
}

String _analysisText(ObstacleReport? report) {
  if (report == null) return tr('Henüz analiz yok.', 'No analysis yet.');
  if (report.obstacles.isEmpty) return tr('Engel yok.', 'No obstacles.');

  return report.obstacles
      .map((obstacle) => _formatter.format(obstacle)?.text ?? '')
      .where((text) => text.isNotEmpty)
      .join('\n');
}

/// "Son analiz": the continuous obstacle analysis of the running assistant.
class AnalysisCard extends ConsumerWidget {
  const AnalysisCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(
      assistantControllerProvider.select((s) => s.lastReport),
    );
    final text = _analysisText(report);
    final rows = _analysisRows(report);
    final speaking = ref.watch(isSpeakingProvider);

    return Semantics(
      container: true,
      header: true,
      label: tr('Son analiz. $text', 'Latest analysis. $text'),
      child: ExcludeSemantics(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  icon: Icons.radar,
                  title: tr('Son analiz', 'Latest analysis'),
                ),
                // Visual only (the whole card is excluded from semantics): the
                // screen reader already hears the spoken text itself.
                if (speaking)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.volume_up, size: 20),
                        const SizedBox(width: 6),
                        Text(
                          tr('Konuşuyor…', 'Speaking…'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                if (rows.isEmpty)
                  Text(text, style: Theme.of(context).textTheme.bodyLarge)
                else
                  // Confidence is visual only: the card's single semantics label
                  // above never contains it (the spoken text is unchanged).
                  for (final row in rows)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            row.text,
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                        if (row.percent != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              tr(
                                'Güven %${row.percent}',
                                'Confidence ${row.percent}%',
                              ),
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                      ],
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
