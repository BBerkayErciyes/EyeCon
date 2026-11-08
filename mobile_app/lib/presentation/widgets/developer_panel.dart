import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mock_providers.dart';
import '../../data/mocks/scenario.dart';
import '../../data/mocks/scenarios.dart';
import '../../domain/entities/haptic_command.dart';

/// Yalnızca mock ortamda (gözlük yokken) görünen senaryo seçici ve titreşim günlüğü.
class DeveloperPanel extends ConsumerWidget {
  /// Çalışma sürerken senaryo değiştirilemez.
  final bool locked;

  const DeveloperPanel({super.key, required this.locked});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedScenarioProvider);
    final haptic = ref.watch(mockHapticDriverProvider);

    return Card(
      child: ExpansionTile(
        initiallyExpanded: true,
        title: const Text('Geliştirici: senaryo'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButton<Scenario>(
            value: selected,
            isExpanded: true,
            items: [
              for (final scenario in Scenarios.all)
                DropdownMenuItem(value: scenario, child: Text(scenario.name)),
            ],
            onChanged: locked
                ? null
                : (scenario) {
                    if (scenario != null) {
                      ref.read(selectedScenarioProvider.notifier).state =
                          scenario;
                    }
                  },
          ),
          const SizedBox(height: 8),
          Text(selected.description),
          const SizedBox(height: 12),
          StreamBuilder<HapticCommand>(
            stream: haptic.sent,
            builder: (context, snapshot) {
              final command = snapshot.data;

              return Text(
                command == null
                    ? 'Son titreşim: —'
                    : 'Son titreşim: ${command.side.name} · '
                          '${command.pattern.name} · ${command.intensity}',
              );
            },
          ),
        ],
      ),
    );
  }
}
