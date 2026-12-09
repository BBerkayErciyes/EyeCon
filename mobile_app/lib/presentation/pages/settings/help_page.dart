import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_environment.dart';
import '../../../application/onboarding/onboarding_controller.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/entities/haptic_command.dart';
import '../../../domain/localization/app_language.dart';
import '../../../domain/services/help_text.dart';
import '../../widgets/confirm_delete_dialog.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/haptic_test_button.dart';
import '../../widgets/intro_button.dart';
import '../../widgets/settings_parts.dart';

/// E5.6 Yardım.
class HelpPage extends ConsumerStatefulWidget {
  const HelpPage({super.key});

  @override
  ConsumerState<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends ConsumerState<HelpPage> {
  Future<void> _restartSetup() async {
    final ok = await confirmAction(
      context,
      title: tr('Kurulum yeniden başlasın mı?', 'Start setup again?'),
      message: tr(
        'Kurulum adımları baştan açılır. Kayıtlı ayarlarınız silinmez.',
        'The setup steps open from the start. Your saved settings are kept.',
      ),
      confirmLabel: tr('Başlat', 'Start'),
    );

    if (!ok || !mounted) return;

    final navigator = Navigator.of(context);

    await ref
        .read(userSettingsControllerProvider.notifier)
        .setOnboardingDone(false);

    if (!mounted) return;

    ref.invalidate(onboardingControllerProvider);
    ref.invalidate(onboardingDoneProvider);
    navigator.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final isDevice = ref.watch(appEnvironmentProvider) == AppEnvironment.device;

    return SettingsScaffold(
      title: tr('Yardım', 'Help'),
      children: [
        const IntroButton(),
        EyeConHeading(tr('Gözlük düğmesi', 'Glasses button')),
        for (final line in glassesButtonHelp)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Semantics(
              container: true,
              child: Text(line, style: Theme.of(context).textTheme.bodyLarge),
            ),
          ),
        EyeConHeading(tr('Titreşim desenleri', 'Vibration patterns')),
        Text(
          tr(
            'Gözlük bağlıysa gözlükte, değilse telefonda çalar.',
            'Plays on the glasses when connected, otherwise on the phone.',
          ),
        ),
        const HapticTestButtons(),
        if (isDevice) ...[
          HapticTestButton(
            label: tr('Sol titreşimi dene', 'Try the left side'),
            side: HapticSide.left,
          ),
          HapticTestButton(
            label: tr('Sağ titreşimi dene', 'Try the right side'),
            side: HapticSide.right,
          ),
        ],
        EyeConHeading(tr('Gizlilik', 'Privacy')),
        Semantics(
          container: true,
          child: Text(
            voicePrivacyNote,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        EyeConHeading(tr('Kurulum', 'Setup')),
        EyeConButton(
          label: tr('Kurulumu yeniden başlat', 'Start setup again'),
          icon: Icons.replay,
          onPressed: _restartSetup,
        ),
      ],
    );
  }
}
