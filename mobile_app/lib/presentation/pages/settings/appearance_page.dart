import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/localization/app_language.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/settings_parts.dart';

/// E5.2 Dil ve görünüm.
class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(userSettingsControllerProvider);
    final controller = ref.read(userSettingsControllerProvider.notifier);

    return SettingsScaffold(
      title: tr('Dil ve görünüm', 'Language and appearance'),
      children: [
        EyeConHeading(tr('Görünüm', 'Appearance')),
        AppearancePicker(
          selected: settings.appearance,
          onChanged: controller.setAppearance,
        ),
        // The choices below name themselves ("Türkçe", "English"), so either one
        // can be found from the other language.
        EyeConHeading(tr('Dil', 'Language')),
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
