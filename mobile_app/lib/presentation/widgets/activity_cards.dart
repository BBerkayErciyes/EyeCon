import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/speech_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/speech/announcement_keys.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/services/activity_text.dart';
import 'big_button.dart';

/// "Son sonuç": son nesne / metin / barkod sonucu, büyük bir "Tekrar oku"
/// düğmesiyle. Sonuç yokken kart gizlidir.
class LastResultCard extends ConsumerWidget {
  const LastResultCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(
      recentActivityControllerProvider.select((state) => state.lastResult),
    );

    if (record == null) return const SizedBox.shrink();

    final title =
        'Son sonuç · ${recognitionKindLabel(record.kind)} · ${clockText(record.at)}';
    final source = recognitionSourceLabel(record.trigger);

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            header: true,
            label:
                '$title. ${source == null ? '' : '$source. '}${record.summary}',
            child: ExcludeSemantics(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        relativeTimeText(DateTime.now(), record.at),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (source != null)
                        Text(
                          source,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      const SizedBox(height: 8),
                      Text(
                        record.summary,
                        style: Theme.of(context).textTheme.bodyLarge,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          BigButton(
            label: 'Tekrar oku',
            icon: Icons.replay,
            semanticsLabel: 'Son sonucu tekrar sesli oku.',
            onPressed: () => ref
                .read(announcementQueueProvider)
                .enqueue(
                  Announcement(
                    key: AnnouncementKeyFactory.shared.next('replay'),
                    text: record.summary,
                    priority: AnnouncementPriority.high,
                  ),
                ),
          ),
        ],
      ),
    );
  }
}

/// "Son etkinlikler": olay günlüğünden en yeni 5 satır.
class RecentActivityCard extends ConsumerWidget {
  const RecentActivityCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(
      recentActivityControllerProvider.select((state) => state.events),
    );
    final lines = [
      for (final e in events) '${clockText(e.at)}  ${describeEvent(e)}',
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Semantics(
        container: true,
        header: true,
        label: lines.isEmpty
            ? 'Son etkinlikler. Henüz etkinlik yok.'
            : 'Son etkinlikler. ${lines.join('. ')}',
        child: ExcludeSemantics(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Son etkinlikler',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (lines.isEmpty)
                    Text(
                      'Henüz etkinlik yok.',
                      style: Theme.of(context).textTheme.bodyLarge,
                    )
                  else
                    for (final line in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          line,
                          style: Theme.of(context).textTheme.bodyLarge,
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
