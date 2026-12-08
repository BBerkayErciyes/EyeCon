import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/design_tokens.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../domain/services/activity_text.dart';
import 'eyecon_components.dart';
import 'result_page_parts.dart';
import '../../domain/localization/app_language.dart';

/// "Son sonuç" on Home: heading plus the last object / text / barcode result
/// as one stop ("Nesne, gözlükten, 2 dakika önce. Önde masa."). Hidden with no
/// result.
class LastResultCard extends ConsumerStatefulWidget {
  const LastResultCard({super.key});

  @override
  ConsumerState<LastResultCard> createState() => _LastResultCardState();
}

class _LastResultCardState extends ConsumerState<LastResultCard> {
  // Keeps "2 dakika önce" true while the page stays open.
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (ref.read(recentActivityControllerProvider).lastResult != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(
      recentActivityControllerProvider.select((state) => state.lastResult),
    );

    if (record == null) return const SizedBox.shrink();

    final text = Theme.of(context).textTheme;
    final origin = [
      recognitionKindLabel(record.kind),
      ?recognitionSource(record.trigger),
      relativeTimeText(DateTime.now(), record.at),
    ].join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EyeConHeading(tr('Son sonuç', 'Last result')),
        Semantics(
          container: true,
          label: '$origin. ${record.summary}',
          excludeSemantics: true,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(EyeConSpace.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(origin, style: text.bodySmall),
                  const SizedBox(height: EyeConSpace.xs),
                  Text(
                    record.summary,
                    style: text.bodyLarge,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Son etkinlikler": heading plus the newest 5 event-log rows as one stop.
class RecentActivityCard extends ConsumerWidget {
  const RecentActivityCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(
      recentActivityControllerProvider.select((state) => state.events),
    );
    final detailed = ref.watch(debugOrProfileBuildProvider);
    final lines = [
      for (final e in events)
        '${clockText(e.at)}  ${describeEvent(e, detailed: detailed)}',
    ];
    final text = Theme.of(context).textTheme;
    final empty = tr('Henüz etkinlik yok.', 'No activity yet.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EyeConHeading(tr('Son etkinlikler', 'Recent activity')),
        Semantics(
          container: true,
          label: lines.isEmpty ? empty : lines.join('. '),
          excludeSemantics: true,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(EyeConSpace.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (lines.isEmpty)
                    Text(empty, style: text.bodyLarge)
                  else
                    for (final (index, line) in lines.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: EyeConSpace.xs),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _TimelineDot(latest: index == 0),
                            Expanded(child: Text(line, style: text.bodyLarge)),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Marker before an activity line; the newest one is filled. Decorative.
class _TimelineDot extends StatelessWidget {
  final bool latest;

  const _TimelineDot({required this.latest});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;

    return Container(
      width: 10,
      height: 10,
      margin: const EdgeInsets.only(top: 7, right: 12),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: latest ? color : null,
        border: Border.all(color: color, width: 2),
      ),
    );
  }
}
