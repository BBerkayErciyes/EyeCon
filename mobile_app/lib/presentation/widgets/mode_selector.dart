import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mode_providers.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/localization/app_language.dart';
import 'eyecon_components.dart';
import 'phone_actions.dart';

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

/// Güç modu seçici. Seçim mevcut `ModePort` üzerinden gider (gözlükte
/// MODE_SET); arayüz iyimser güncelleme yapmaz, gösterilen mod portun bildirdiği
/// moddur. Reddedilirse nedeni ekranda kalır ve söylenir.
class ModeSelector extends ConsumerStatefulWidget {
  const ModeSelector({super.key});

  @override
  ConsumerState<ModeSelector> createState() => _ModeSelectorState();
}

class _ModeSelectorState extends ConsumerState<ModeSelector> {
  OperatingMode? _refused;

  static String _refusal(OperatingMode mode) => tr(
    '${modeLabel(mode)} modu şu an seçilemiyor. Gözlük bağlı olmalı; pil '
        'düşükse Tam mod kullanılamaz.',
    '${modeLabel(mode)} mode cannot be selected now. The glasses must be '
        'connected; Full mode is not available on low battery.',
  );

  @override
  Widget build(BuildContext context) {
    final port = ref.watch(modePortProvider);
    final refused = _refused;

    return StreamBuilder<ModeState>(
      stream: port.states,
      initialData: port.state,
      builder: (context, snapshot) {
        final state = snapshot.data ?? port.state;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            EyeConChoiceGroup<OperatingMode>(
              selected: state.userMode,
              onChanged: (mode) => _select(mode),
              choices: [
                for (final mode in OperatingMode.values)
                  EyeConChoice(
                    value: mode,
                    label: modeLabel(mode),
                    description: modeDescription(mode),
                  ),
              ],
            ),
            if (refused != null) EyeConBanner(message: _refusal(refused)),
            if (state.effective != state.userMode)
              EyeConBanner(
                message: tr(
                  'Şu an geçerli: ${modeLabel(state.effective)} (otomatik '
                      'sınırlandı).',
                  'In effect now: ${modeLabel(state.effective)} (limited '
                      'automatically).',
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _select(OperatingMode mode) async {
    final accepted = await ref
        .read(userSettingsControllerProvider.notifier)
        .selectMode(mode);

    if (!mounted) return;

    setState(() => _refused = accepted ? null : mode);
    if (!accepted) giveFeedback(context, ref, _refusal(mode));
  }
}
