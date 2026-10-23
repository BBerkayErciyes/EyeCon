import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/search_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/search/search_mode_controller.dart';
import '../../domain/entities/search_target.dart';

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
            Text(
              'Eşya Bul',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Eşya bul. Seçili: ${selected?.label ?? 'arama kapalı'}.',
              child: DropdownButton<SearchTarget?>(
                value: selected,
                isExpanded: true,
                itemHeight: 56,
                items: [
                  const DropdownMenuItem<SearchTarget?>(
                    value: null,
                    child: Text('Arama kapalı'),
                  ),
                  for (final target in commonSearchTargets)
                    DropdownMenuItem<SearchTarget?>(
                      value: target,
                      child: Text(target.label),
                    ),
                ],
                onChanged: (target) {
                  // ignore: avoid_print
                  print('[UI_DEBUG] Eşya Bul seçimi: ${target?.className ?? 'kapalı'} (kamera akışına dokunulmuyor)');
                  ref.read(searchModeControllerProvider).select(target);
                },
              ),
            ),
            if (selected != null && !running)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Asistan çalışmıyor: arama için önce Başlat\'a basın.',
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
                    'Arama modu açık: ${selected.label}. '
                    'Diğer engel uyarıları kapalı.',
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
