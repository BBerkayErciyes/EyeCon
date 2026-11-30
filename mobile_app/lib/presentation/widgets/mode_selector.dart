import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mode_providers.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/ports/mode_ports.dart';
import '../../domain/localization/app_language.dart';

String modeLabel(OperatingMode mode) => switch (mode) {
  OperatingMode.home => tr('Ev', 'Home'),
  OperatingMode.saver => tr('Tasarruf', 'Saver'),
  OperatingMode.full => tr('Tam', 'Full'),
};

String modeDescription(OperatingMode mode) => switch (mode) {
  OperatingMode.home => tr(
    'Kamera kapalı; yalnızca mesafe sensörü uyarır.',
    'Camera off; only the distance sensor warns.',
  ),
  OperatingMode.saver => tr(
    'Yakın engelde görüntü alınır.',
    'An image is taken when an obstacle is close.',
  ),
  OperatingMode.full => tr(
    'Kamera sürekli açık; en çok pil harcar.',
    'Camera always on; uses the most battery.',
  ),
};

/// Ayarlar'daki çalışma modu seçici. Seçim mevcut `ModePort` üzerinden gider
/// (gözlükte MODE_SET); arayüz iyimser güncelleme yapmaz, gösterilen mod
/// portun bildirdiği (gözlükte MODE_STATE ile gelen) moddur. Reddedilirse
/// kullanıcıya söylenir (kritik pil, gözlük bağlı değil...).
class ModeSelector extends ConsumerWidget {
  const ModeSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final port = ref.watch(modePortProvider);

    return StreamBuilder<ModeState>(
      stream: port.states,
      initialData: port.state,
      builder: (context, snapshot) {
        final state = snapshot.data ?? port.state;
        final limited = state.effective != state.userMode;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Bölümler ekran okuyucuda ayrı, seçilebilir düğmelerdir: ad, seçili
            // durumu (SegmentedButton bunu yalnızca görsel gösterir) ve ipucu
            // olarak açıklama. Otomatik sınırlama aşağıdaki metinde okunur.
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<OperatingMode>(
                segments: [
                  for (final mode in OperatingMode.values)
                    ButtonSegment(
                      value: mode,
                      label: Semantics(
                        selected: mode == state.userMode,
                        hint: modeDescription(mode),
                        child: Text(modeLabel(mode)),
                      ),
                      tooltip: modeDescription(mode),
                    ),
                ],
                selected: {state.userMode},
                showSelectedIcon: false,
                onSelectionChanged: (selection) =>
                    _select(context, port, selection.single),
              ),
            ),
            const SizedBox(height: 8),
            // Her düğmenin ipucu zaten açıklamayı okur; ikinci durak olmasın.
            ExcludeSemantics(
              child: Text(
                modeDescription(state.userMode),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (limited)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  tr(
                    'Şu an geçerli: ${modeLabel(state.effective)} (otomatik sınırlandı).',
                    'In effect now: ${modeLabel(state.effective)} (limited automatically).',
                  ),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _select(
    BuildContext context,
    ModePort port,
    OperatingMode mode,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final accepted = await port.setMode(mode);

    if (accepted) return;

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '${modeLabel(mode)} modu şu an seçilemiyor. Gözlük bağlı olmalı; '
                  'pil düşükse Tam mod kullanılamaz.',
              '${modeLabel(mode)} mode cannot be selected now. The glasses must be connected; Full mode is not available on low battery.',
            ),
          ),
        ),
      );
  }
}
