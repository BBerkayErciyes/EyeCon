import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/search_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/search/search_mode_controller.dart';
import '../../domain/entities/search_target.dart';
import 'section_header.dart';
import '../../domain/localization/app_language.dart';

/// "Eşya Bul": açılır listeden bir nesne seçilince arama moduna geçilir. Bu
/// modda diğer tüm engel uyarıları kapanır; yalnızca aranan nesne bildirilir.
class SearchSelector extends ConsumerWidget {
  const SearchSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(searchTargetProvider);
    final scheme = Theme.of(context).colorScheme;
    final running = ref.watch(
      assistantControllerProvider.select((state) => state.isRunning),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The dropdown's own label already says "Eşya bul": visual only.
            ExcludeSemantics(
              child: SectionHeader(
                icon: Icons.search,
                title: tr('Eşya Bul', 'Find item'),
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: tr(
                'Eşya bul. Seçili: ${selected?.label ?? 'arama kapalı'}.',
                'Find item. Selected: ${selected?.label ?? 'search off'}.',
              ),
              child: DropdownButton<SearchTarget?>(
                value: selected,
                isExpanded: true,
                itemHeight: 56,
                items: [
                  DropdownMenuItem<SearchTarget?>(
                    value: null,
                    child: Text(tr('Arama kapalı', 'Search off')),
                  ),
                  for (final target in commonSearchTargets)
                    DropdownMenuItem<SearchTarget?>(
                      value: target,
                      child: Text(target.label),
                    ),
                ],
                onChanged: (target) =>
                    ref.read(searchModeControllerProvider).select(target),
              ),
            ),
            if (selected != null && !running)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr(
                    'Asistan çalışmıyor: arama için önce Başlat\'a basın.',
                    'The assistant is not running: press Start first to search.',
                  ),
                  style: TextStyle(color: scheme.error),
                ),
              ),
            if (selected != null)
              Semantics(
                liveRegion: true,
                child: Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    tr(
                      'Arama modu açık: ${selected.label}. '
                          'Diğer engel uyarıları kapalı.',
                      'Search mode on: ${selected.label}. Other obstacle warnings are off.',
                    ),
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
