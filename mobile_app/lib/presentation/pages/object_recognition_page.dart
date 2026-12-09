import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/app_theme.dart';
import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/mode_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/activity_text.dart';
import '../../domain/services/detection_policy.dart';
import '../../domain/services/recognition_summary.dart';
import '../widgets/device_extras.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/live_vision_panel.dart';
import '../widgets/phone_actions.dart';
import '../widgets/result_page_parts.dart';

/// Pure: the objects of a recognition record (empty when none/invalid).
List<RecognisedObject> objectRows(RecognitionRecord? record) {
  if (record == null || record.kind != RecognitionKind.object) return const [];

  final objects = record.payload['objects'];

  if (objects is List) {
    return [for (final item in objects) ?RecognisedObject.fromPayload(item)];
  }

  // Records saved before 'objects' existed hold the raw detections, including
  // the weak ones that were never spoken.
  final raw = record.payload['detections'];

  if (raw is! List) return const [];

  return [for (final item in raw) ?RecognisedObject.fromPayload(item)]
      .where((o) => o.confidence >= DetectionPolicy.defaults.mediumConfidence)
      .toList();
}

/// UI-03 "Nesne tanıma" (E2). Top to bottom, also the screen-reader order:
/// back, title, status, one stop per object, actions, camera picture (hidden
/// from the screen reader). Nothing is a live region: the app's own speech
/// says the result. It stays until the user leaves it.
class ObjectRecognitionPage extends ConsumerWidget {
  const ObjectRecognitionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(
      recentActivityControllerProvider.select((s) => s.lastResult),
    );
    final record = last?.kind == RecognitionKind.object ? last : null;
    final analysing = ref.watch(recognitionBusyProvider).valueOrNull ?? false;
    final failure = ref.watch(recognitionFailureProvider);
    final isDevice = ref.watch(appEnvironmentProvider) == AppEnvironment.device;
    // False in a phone/mock tab: there the bottom bar leads home.
    final pushed = isPushedScreen(context);
    // An older result is not shown as the answer to a newer attempt.
    final result = analysing || failure != null ? null : record;
    final rows = objectRows(result);

    final recognise = ref.watch(phoneActionButtonsProvider)
        ? EyeConButton(
            key: const ValueKey('recognise'),
            label: record == null
                ? tr('Nesne tanı', 'Recognize objects')
                : tr('Yeniden tanı', 'Recognize again'),
            icon: Icons.center_focus_strong,
            kind: rows.isEmpty
                ? EyeConButtonKind.primary
                : EyeConButtonKind.secondary,
            hint: tr(
              'Gözlükteki tek basışla aynı işi yapar',
              'Does the same as a single press on the glasses',
            ),
            onPressed: analysing
                ? () => giveFeedback(
                    context,
                    ref,
                    tr('Tanıma sürüyor.', 'Recognition is running.'),
                  )
                : () => runWhenReady(
                    context,
                    ref,
                    () => ref
                        .read(recognitionControllerProvider)
                        .recognise(trigger: RecognitionTrigger.ui),
                  ),
          )
        : null;
    final repeat = record == null
        ? null
        : EyeConButton(
            key: const ValueKey('repeat'),
            label: tr('Tekrar oku', 'Read again'),
            icon: Icons.replay,
            kind: rows.isEmpty
                ? EyeConButtonKind.secondary
                : EyeConButtonKind.primary,
            size: EyeConButtonSize.critical,
            hint: tr('Sesli okur', 'Reads it aloud'),
            onPressed: () => repeatResult(ref, record.summary),
          );
    final actions = <Widget>[
      // With nothing to repeat, trying again comes first.
      if (rows.isEmpty) ...[?recognise, ?repeat] else ...[?repeat, ?recognise],
      if (pushed) const GoHomeButton(),
    ];

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(EyeConSpace.screen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pushed) const ScreenBackButton(),
              ScreenTitle(tr('Nesne tanıma', 'Object recognition')),
              _status(
                record: result,
                rows: rows,
                analysing: analysing,
                failure: failure,
              ),
              for (final row in rows) _ObjectRow(row),
              ActionColumn(actions),
              ExcludeSemantics(
                child: isDevice
                    ? const DeviceFramePreview()
                    : const SizedBox(height: 240, child: LiveVisionPanel()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status({
    required RecognitionRecord? record,
    required List<RecognisedObject> rows,
    required bool analysing,
    required String? failure,
  }) {
    if (analysing) {
      return EyeConStatusCard(title: tr('Tanınıyor…', 'Recognizing…'));
    }

    if (failure != null) {
      return EyeConStatusCard(title: failure, tone: EyeConTone.warning);
    }

    if (record == null) {
      return EyeConStatusCard(title: tr('Henüz sonuç yok', 'No result yet'));
    }

    return EyeConStatusCard(
      title: [
        rows.isEmpty
            ? tr('Tanınan nesne yok', 'No objects recognized')
            : tr(
                '${rows.length} nesne',
                rows.length == 1 ? '1 object' : '${rows.length} objects',
              ),
        ?recognitionSource(record.trigger),
        clockText(record.at),
      ].join(', '),
    );
  }
}

/// One object. The confidence is for the eye only.
class _ObjectRow extends StatelessWidget {
  final RecognisedObject object;

  const _ObjectRow(this.object);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return Semantics(
      container: true,
      label: object.rowText,
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(EyeConSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(object.rowText, style: text.titleLarge),
              Text(
                tr(
                  'Güven ${percentText((object.confidence * 100).round())}',
                  'Confidence ${percentText((object.confidence * 100).round())}',
                ),
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
