import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/speech/announcement_keys.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/services/activity_text.dart';
import 'big_button.dart';
import 'section_header.dart';
import '../../domain/localization/app_language.dart';

/// "Son sonuç": son nesne / metin / barkod sonucu, büyük bir "Tekrar oku"
/// düğmesiyle. Sonuç yokken kart gizlidir.
class LastResultCard extends ConsumerWidget {
  /// The replay button lives on the recognition screens now; Home (UI-01)
  /// shows the card alone.
  final bool showReplay;

  const LastResultCard({super.key, this.showReplay = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(
      recentActivityControllerProvider.select((state) => state.lastResult),
    );

    if (record == null) return const SizedBox.shrink();

    final title =
        '${tr('Son sonuç', 'Last result')} · ${recognitionKindLabel(record.kind)} · ${clockText(record.at)}';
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
                      SectionHeader(icon: Icons.auto_awesome, title: title),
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
          if (showReplay) ...[
            const SizedBox(height: 8),
            ReplayButton(text: record.summary),
          ],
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
    final detailed = ref.watch(debugOrProfileBuildProvider);
    final lines = [
      for (final e in events)
        '${clockText(e.at)}  ${describeEvent(e, detailed: detailed)}',
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Semantics(
        container: true,
        header: true,
        label: lines.isEmpty
            ? tr(
                'Son etkinlikler. Henüz etkinlik yok.',
                'Recent activity. Nothing yet.',
              )
            : tr(
                'Son etkinlikler. ${lines.join('. ')}',
                'Recent activity. ${lines.join('. ')}',
              ),
        child: ExcludeSemantics(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionHeader(
                    icon: Icons.history,
                    title: tr('Son etkinlikler', 'Recent activity'),
                  ),
                  const SizedBox(height: 8),
                  if (lines.isEmpty)
                    Text(
                      tr('Henüz etkinlik yok.', 'No activity yet.'),
                      style: Theme.of(context).textTheme.bodyLarge,
                    )
                  else
                    for (final (index, line) in lines.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _TimelineDot(latest: index == 0),
                            Expanded(
                              child: Text(
                                line,
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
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

/// "Tekrar oku": speaks [text] again (high priority). Disabled with no text.
class ReplayButton extends ConsumerWidget {
  final String? text;

  const ReplayButton({super.key, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spoken = text;

    return BigButton(
      label: tr('Tekrar oku', 'Read again'),
      secondary: true,
      icon: Icons.replay,
      semanticsLabel: spoken == null
          ? tr('Tekrar oku. Henüz okuma yok.', 'Read again. Nothing read yet.')
          : tr(
              'Son sonucu tekrar sesli oku.',
              'Read the last result aloud again.',
            ),
      onPressed: spoken == null
          ? null
          : () => ref
                .read(announcementQueueProvider)
                .enqueue(
                  Announcement(
                    key: AnnouncementKeyFactory.shared.next('replay'),
                    text: spoken,
                    priority: AnnouncementPriority.high,
                  ),
                ),
    );
  }
}

/// Primary "Asistanı başlat" button for the Nesne tanıma and Metin ve barkod
/// screens (phone/mock): the SAME call as Home's Başlat (`assistantController
/// .start`, same states). Shown only while the assistant is not running.
class StartAssistantButton extends ConsumerWidget {
  const StartAssistantButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = ref.watch(assistantControllerProvider.select((s) => s.phase));
    final running = ref.watch(
      assistantControllerProvider.select((s) => s.isRunning),
    );

    if (running) return const SizedBox.shrink();

    final canStart =
        phase == AssistantPhase.idle ||
        phase == AssistantPhase.stopped ||
        phase == AssistantPhase.failed;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BigButton(
        label: canStart
            ? tr('Asistanı başlat', 'Start assistant')
            : tr('Başlatılıyor…', 'Starting…'),
        icon: Icons.play_arrow,
        semanticsLabel: canStart
            ? tr(
                'Asistanı başlat. Sesli ve titreşimli engel uyarılarını açar.',
                'Start the assistant. Turns on spoken and vibration obstacle warnings.',
              )
            : tr(
                'Asistan başlatılıyor, lütfen bekleyin.',
                'The assistant is starting, please wait.',
              ),
        onPressed: canStart
            ? ref.read(assistantControllerProvider.notifier).start
            : null,
      ),
    );
  }
}
