import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/speech/announcement_keys.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/services/activity_text.dart';
import '../../domain/services/obstacle_announcement_formatter.dart';
import '../../application/assistant/assistant_controller.dart';
import '../widgets/activity_cards.dart';
import '../widgets/big_button.dart';
import '../widgets/search_selector.dart';
import '../widgets/device_extras.dart';
import '../widgets/live_vision_panel.dart';

/// One row of the result list: name and confidence. Direction is not in the
/// recognition record (only the glasses' ToF sides are), so it is not shown.
typedef ObjectRow = ({String name, int percent});

/// Pure: detection rows of a recognition record (empty when none/invalid).
List<ObjectRow> objectRows(RecognitionRecord? record) {
  if (record == null || record.kind != RecognitionKind.object) return const [];

  final raw = record.payload['detections'];

  if (raw is! List) return const [];

  const formatter = ObstacleAnnouncementFormatter();
  final rows = <ObjectRow>[];

  for (final item in raw) {
    if (item is! Map) continue;

    final name = item['class'];
    final confidence = item['confidence'];

    if (name is! String || confidence is! num) continue;

    rows.add((
      name: formatter.labelForClass(name),
      percent: (confidence * 100).round(),
    ));
  }

  return rows;
}

/// UI-03 "Nesne tanıma": shown by the navigation coordinator while a recognition
/// runs and for a short hold afterwards. Data only from the existing providers
/// (last recognition record, recognition/speech activity, camera preview).
class ObjectRecognitionPage extends ConsumerWidget {
  const ObjectRecognitionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(
      recentActivityControllerProvider.select((s) => s.lastResult),
    );
    final object = record?.kind == RecognitionKind.object ? record : null;
    final analysing = ref.watch(recognitionBusyProvider).valueOrNull ?? false;
    final speaking = ref.watch(isSpeakingProvider);
    final running = ref.watch(
      assistantControllerProvider.select((s) => s.isRunning),
    );
    final isDevice = ref.watch(appEnvironmentProvider) == AppEnvironment.device;
    final source = object == null
        ? null
        : recognitionSourceLabel(object.trigger);
    final rows = objectRows(object);
    final theme = Theme.of(context).textTheme;
    const formatter = ObstacleAnnouncementFormatter();
    final distances = <String>[
      if (object?.tofLeftMm != null)
        'solda ${formatter.distanceText(object!.tofLeftMm!)}',
      if (object?.tofRightMm != null)
        'sağda ${formatter.distanceText(object!.tofRightMm!)}',
    ];
    final progress = analysing
        ? 'Analiz ediliyor…'
        : speaking
        ? 'Sonuç okunuyor…'
        : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Nesne tanıma')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Phone/mock: start the recognition and search here. On the device
              // environment it starts from the glasses.
              if (!isDevice) ...[
                const StartAssistantButton(),
                BigButton(
                  label: 'Nesne tanı',
                  icon: Icons.center_focus_strong,
                  semanticsLabel: !running
                      ? 'Nesne tanı. Önce asistanı başlatın.'
                      : analysing
                      ? 'Nesne tanı. Analiz sürüyor, lütfen bekleyin.'
                      : 'Nesne tanı. Kameradaki nesneleri bulur ve sesli söyler.',
                  onPressed: running && !analysing
                      ? () => ref
                            .read(recognitionControllerProvider)
                            .recognise(trigger: RecognitionTrigger.ui)
                      : null,
                ),
                const SizedBox(height: 12),
              ],
              if (source != null)
                Semantics(
                  container: true,
                  label: source,
                  child: ExcludeSemantics(child: Chip(label: Text(source))),
                ),
              const SizedBox(height: 12),
              if (isDevice)
                const DeviceFramePreview()
              else
                const SizedBox(height: 240, child: LiveVisionPanel()),
              if (progress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    label: progress,
                    child: ExcludeSemantics(
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: Icon(Icons.graphic_eq),
                          ),
                          const SizedBox(width: 8),
                          Text(progress, style: theme.titleMedium),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Semantics(
                container: true,
                label: rows.isEmpty
                    ? 'Sonuçlar. Henüz sonuç yok.'
                    : 'Sonuçlar. ${[for (final r in rows) '${r.name}, yüzde ${r.percent}', ...distances].join('. ')}',
                child: ExcludeSemantics(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sonuçlar',
                            style: theme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (rows.isEmpty)
                            Text('Henüz sonuç yok.', style: theme.bodyLarge)
                          else
                            for (final r in rows)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '${r.name} · %${r.percent}',
                                  style: theme.bodyLarge,
                                ),
                              ),
                          if (distances.isNotEmpty)
                            Text(
                              'Mesafe: ${distances.join(' · ')}',
                              style: theme.bodyLarge,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              BigButton(
                label: 'SON SONUCU TEKRARLA',
                icon: Icons.replay,
                semanticsLabel: 'Son sonucu tekrarla.',
                onPressed: object == null
                    ? null
                    : () => ref
                          .read(announcementQueueProvider)
                          .enqueue(
                            Announcement(
                              key: AnnouncementKeyFactory.shared.next('replay'),
                              text: object.summary,
                              priority: AnnouncementPriority.high,
                            ),
                          ),
              ),
              if (!isDevice) ...[
                const SizedBox(height: 16),
                const SearchSelector(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
