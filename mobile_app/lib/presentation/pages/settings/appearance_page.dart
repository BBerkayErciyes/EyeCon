import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/localization/app_language.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/settings_parts.dart';

/// E5.2 Görünüm ve dil.
class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(userSettingsControllerProvider);
    final controller = ref.read(userSettingsControllerProvider.notifier);

    return SettingsScaffold(
      title: tr('Görünüm ve dil', 'Appearance and language'),
      children: [
        EyeConHeading(tr('Görünüm', 'Appearance')),
        AppearancePicker(
          selected: settings.appearance,
          onChanged: controller.setAppearance,
        ),
        // In both languages, so it can be found from either one.
        const EyeConHeading('Dil / Language'),
        EyeConChoiceGroup<AppLanguage>(
          selected: settings.language,
          onChanged: controller.setLanguage,
          choices: [
            for (final language in AppLanguage.values)
              EyeConChoice(value: language, label: language.nativeName),
          ],
        ),
      ],
    );
  }
}
