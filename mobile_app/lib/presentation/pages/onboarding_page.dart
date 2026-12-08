import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/app_theme.dart';
import '../../app/navigation/navigation_coordinator.dart';
import '../../application/onboarding/onboarding_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/localization/app_language.dart';
import '../widgets/confirm_delete_dialog.dart';
import '../widgets/contact_form.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/glasses_form.dart';
import '../widgets/intro_button.dart';

/// E0 Kurulum: seven steps on the first launch, all with the same layout
/// (step, title, explanation, content, buttons).
class OnboardingPage extends ConsumerStatefulWidget {
  /// Kurulum bitince (kalıcı işaretlendikten sonra) çağrılır.
  final VoidCallback onFinished;

  const OnboardingPage({super.key, required this.onFinished});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final GlobalKey _title = GlobalKey();

  @override
  void initState() {
    super.initState();

    // İlk açıklama sayfa çizildikten sonra okunur.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.begin();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.screenReader = MediaQuery.accessibleNavigationOf(context);
  }

  OnboardingController get _controller =>
      ref.read(onboardingControllerProvider.notifier);

  UserSettingsController get _settings =>
      ref.read(userSettingsControllerProvider.notifier);

  /// A new step: close the keyboard and move the screen reader to the title,
  /// so it does not stay on the button of the step before.
  void _onStepChanged() {
    FocusManager.instance.primaryFocus?.unfocus();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _title.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
    });
  }

  Future<void> _finish() async {
    await _controller.finish();

    if (!mounted) return;

    // After "Kurulumu yeniden başlat" the Settings tab is still selected.
    ref.read(shellTabProvider.notifier).state = ShellTab.home;
    widget.onFinished();
  }

  /// Switches the language and reads the step again in it.
  Future<void> _setLanguage(AppLanguage language) async {
    await _settings.setLanguage(language);

    if (mounted) _controller.begin();
  }

  Future<void> _skip(OnboardingStep step) async {
    if (step == OnboardingStep.contact &&
        !ref.read(userSettingsControllerProvider).hasVerifiedContact) {
      final ok = await confirmAction(
        context,
        title: tr('Acil kişi olmadan devam?', 'Continue without a contact?'),
        message: tr(
          'Acil kişi kaydetmezseniz SOS kimseyi arayamaz.',
          'Without an emergency contact, SOS cannot call anyone.',
        ),
        confirmLabel: tr('Yine de atla', 'Skip anyway'),
      );

      if (!ok || !mounted) return;
    }

    _controller.skip();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(onboardingControllerProvider);
    final step = state.step;
    final message = state.message;

    // Rebuilds after a language change.
    ref.watch(userSettingsControllerProvider.select((s) => s.language));
    ref.listen(onboardingControllerProvider.select((s) => s.step), (_, _) {
      _onStepChanged();
    });

    return PopScope(
      canPop: step.isFirst,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _controller.back();
      },
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            // Every step starts at the top.
            key: ValueKey(step),
            padding: const EdgeInsets.all(EyeConSpace.screen),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // One stop: what happened, which step, what it is about.
                Semantics(
                  key: _title,
                  container: true,
                  header: true,
                  namesRoute: true,
                  label: [
                    ?message,
                    step.counter,
                    step.title,
                  ].map((t) => t.endsWith('.') ? t : '$t.').join(' '),
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (message != null)
                        EyeConBanner(
                          message: message,
                          tone: state.problem
                              ? EyeConTone.warning
                              : EyeConTone.ok,
                        ),
                      Text(
                        step.counter,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      EyeConHeading(step.title, screenTitle: true),
                    ],
                  ),
                ),
                Text(step.explanation),
                if (state.offerSettings) ...[
                  const SizedBox(height: EyeConSpace.s),
                  EyeConButton(
                    label: tr('Ayarları aç', 'Open settings'),
                    icon: Icons.settings,
                    onPressed: _controller.openAppSettings,
                  ),
                ],
                const SizedBox(height: EyeConSpace.s),
                ..._content(step),
                ..._buttons(state),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(OnboardingStep step) => switch (step) {
    OnboardingStep.language => [
      const EyeConHeading('Dil / Language'),
      EyeConChoiceGroup<AppLanguage>(
        selected: ref.watch(
          userSettingsControllerProvider.select((s) => s.language),
        ),
        onChanged: _setLanguage,
        choices: [
          for (final language in AppLanguage.values)
            EyeConChoice(value: language, label: language.nativeName),
        ],
      ),
    ],
    OnboardingStep.appearance => [
      AppearancePicker(
        selected: ref.watch(
          userSettingsControllerProvider.select((s) => s.appearance),
        ),
        onChanged: _settings.setAppearance,
      ),
    ],
    OnboardingStep.permissions => [
      if (ref.watch(appEnvironmentProvider) != AppEnvironment.device)
        _reason(
          tr('Kamera', 'Camera'),
          tr('Çevrenizi görmek için.', 'To see your surroundings.'),
        ),
      _reason(
        tr('Bildirim', 'Notifications'),
        tr(
          'Ekran kapalıyken çalıştığını göstermek için.',
          'To show that it is running while the screen is off.',
        ),
      ),
      _reason(
        tr('Telefon', 'Phone'),
        tr(
          "SOS'ta acil kişinizi aramak için.",
          'To call your emergency contact on SOS.',
        ),
      ),
    ],
    OnboardingStep.battery => const [],
    OnboardingStep.glasses => [
      GlassesForm(
        onSaved: () =>
            _controller.saved(tr('Gözlük kaydedildi.', 'Glasses saved.')),
      ),
    ],
    OnboardingStep.contact => [
      ContactForm(
        onSaved: () =>
            _controller.saved(tr('Kişi kaydedildi.', 'Contact saved.')),
      ),
    ],
    OnboardingStep.finish => const [
      IntroButton(kind: EyeConButtonKind.secondary),
    ],
  };

  /// A permission and why it is needed: one stop.
  Widget _reason(String name, String why) => Padding(
    padding: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
    child: MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: Theme.of(context).textTheme.titleMedium),
          Text(why),
        ],
      ),
    ),
  );

  List<Widget> _buttons(OnboardingState state) {
    final step = state.step;
    final busy = state.busy;
    final (VoidCallback? action, String? hint) = switch (step) {
      OnboardingStep.language ||
      OnboardingStep.appearance => (_controller.next, null),
      OnboardingStep.permissions => (
        _controller.grantPermissions,
        tr('İzin pencerelerini açar', 'Opens the permission windows'),
      ),
      OnboardingStep.battery => (
        _controller.requestBatteryExemption,
        tr('Pil izni penceresini açar', 'Opens the battery permission window'),
      ),
      // Their forms have the main button ("Gözlüğü kaydet").
      OnboardingStep.glasses || OnboardingStep.contact => (null, null),
      OnboardingStep.finish => (
        _finish,
        tr('Ana ekrana geçer', 'Goes to the home screen'),
      ),
    };
    final last = step == OnboardingStep.finish;
    final skippable = step.index >= OnboardingStep.permissions.index && !last;

    return [
      if (action != null) ...[
        const SizedBox(height: EyeConSpace.betweenTargets),
        EyeConButton(
          label: last ? tr('Başla', 'Begin') : tr('Devam', 'Continue'),
          icon: last ? Icons.check : Icons.arrow_forward,
          kind: EyeConButtonKind.primary,
          hint: hint,
          onPressed: busy ? null : action,
        ),
      ],
      if (skippable) ...[
        const SizedBox(height: EyeConSpace.betweenTargets),
        EyeConButton(
          label: tr('Atla', 'Skip'),
          icon: Icons.skip_next,
          onPressed: busy ? null : () => _skip(step),
        ),
      ],
      if (!step.isFirst) ...[
        const SizedBox(height: EyeConSpace.betweenTargets),
        EyeConButton(
          label: tr('Geri', 'Back'),
          icon: Icons.arrow_back,
          onPressed: busy ? null : _controller.back,
        ),
      ],
    ];
  }
}
