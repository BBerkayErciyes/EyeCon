import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/onboarding/onboarding_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../widgets/big_button.dart';
import '../widgets/connection_test_button.dart';
import '../widgets/beacon_emblem.dart';
import '../../domain/localization/app_language.dart';

/// İlk açılış kurulumu. Her adımın açıklaması hem sesli okunur hem ekranda
/// görünür; her adımda büyük "Devam" ve "Atla" düğmeleri vardır.
class OnboardingPage extends ConsumerStatefulWidget {
  /// Kurulum bitince (kalıcı işaretlendikten sonra) çağrılır.
  final VoidCallback onFinished;

  const OnboardingPage({super.key, required this.onFinished});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final _ssid = TextEditingController();
  final _passphrase = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();

    // İlk açıklama sayfa çizildikten sonra okunur.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(onboardingControllerProvider.notifier).begin();
    });
  }

  @override
  void dispose() {
    _ssid.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  OnboardingController get _controller =>
      ref.read(onboardingControllerProvider.notifier);

  Future<void> _finish() async {
    await _controller.finish();

    if (mounted) widget.onFinished();
  }

  /// Switches the language and reads the current explanation again in it.
  Future<void> _switchLanguage(AppLanguage language) async {
    await ref
        .read(userSettingsControllerProvider.notifier)
        .setLanguage(language);

    if (mounted) _controller.begin();
  }

  /// Labelled in the OTHER language, so its speakers can find it.
  Widget _languageButton(bool busy) {
    final other = L10n.isEnglish ? AppLanguage.tr : AppLanguage.en;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Semantics(
          button: true,
          enabled: !busy,
          label: other == AppLanguage.en
              ? 'English. Switch the app language to English.'
              : 'Türkçe. Uygulama dilini Türkçe yap.',
          excludeSemantics: true,
          onTap: busy ? null : () => _switchLanguage(other),
          child: OutlinedButton.icon(
            onPressed: busy ? null : () => _switchLanguage(other),
            icon: const Icon(Icons.language),
            label: Text(other.nativeName),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          ),
        ),
      ),
    );
  }

  Future<void> _pair() async {
    final error = await _controller.pairGlasses(
      ssid: _ssid.text,
      passphrase: _passphrase.text,
    );

    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(onboardingControllerProvider);
    final index = state.step.index + 1;
    final total = OnboardingStep.values.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Kurulum · $index/$total', 'Setup · $index/$total')),
        actions: [
          if (state.step == OnboardingStep.welcome) _languageButton(state.busy),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Visual only: the app bar title already says the step number.
            ExcludeSemantics(
              child: Row(
                children: [
                  for (var i = 0; i < total; i++)
                    Expanded(
                      child: Container(
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i < index
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: BeaconEmblem(
                icon: _stepIcon(state.step),
                color: Theme.of(context).colorScheme.primary,
                onColor: Theme.of(context).colorScheme.onPrimary,
              ),
            ),
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              container: true,
              label: onboardingExplanations[state.step],
              child: ExcludeSemantics(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      onboardingExplanations[state.step]!,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
              ),
            ),
            if (state.message != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    state.message!,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
            if (state.offerSettings) ...[
              const SizedBox(height: 12),
              BigButton(
                label: tr('Ayarları aç', 'Open settings'),
                icon: Icons.settings,
                semanticsLabel: tr(
                  'Ayarları aç. Telefon izinlerini uygulama ayarlarından verin.',
                  'Open settings. Grant phone permissions in the app settings.',
                ),
                onPressed: _controller.openAppSettings,
              ),
            ],
            if (state.step == OnboardingStep.glasses) ..._glassesFields(),
            const SizedBox(height: 24),
            ..._actions(state),
          ],
        ),
      ),
    );
  }

  static IconData _stepIcon(OnboardingStep step) => switch (step) {
    OnboardingStep.welcome => Icons.visibility,
    OnboardingStep.permissions => Icons.verified_user,
    OnboardingStep.battery => Icons.battery_charging_full,
    OnboardingStep.glasses => Icons.wifi,
    OnboardingStep.finish => Icons.done_all,
  };

  List<Widget> _glassesFields() {
    return [
      const SizedBox(height: 16),
      TextField(
        controller: _ssid,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: tr('Gözlük ağ adı (SSID)', 'Glasses network name (SSID)'),
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _passphrase,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: tr('Gözlük Wi-Fi parolası', 'Glasses Wi-Fi password'),
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
      ),
    ];
  }

  List<Widget> _actions(OnboardingState state) {
    final busy = state.busy;

    switch (state.step) {
      case OnboardingStep.welcome:
        return [
          BigButton(
            label: tr('Başla', 'Begin'),
            icon: Icons.play_arrow,
            semanticsLabel: tr('Kurulumu başlat.', 'Start setup.'),
            onPressed: busy ? null : _controller.next,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: tr('Kurulumu atla', 'Skip setup'),
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: tr(
              'Kurulumu atla ve ana ekrana geç.',
              'Skip setup and go to the home screen.',
            ),
            onPressed: busy ? null : _finish,
          ),
        ];
      case OnboardingStep.permissions:
        return [
          BigButton(
            label: tr('Devam', 'Continue'),
            icon: Icons.check,
            semanticsLabel: tr(
              'Devam. Kamera ve bildirim izinlerini ister.',
              'Continue. Asks for camera and notification permission.',
            ),
            onPressed: busy ? null : _controller.grantPermissions,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: tr('Atla', 'Skip'),
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: tr('Bu adımı atla.', 'Skip this step.'),
            onPressed: busy ? null : _controller.skip,
          ),
        ];
      case OnboardingStep.battery:
        return [
          BigButton(
            label: tr('Devam', 'Continue'),
            icon: Icons.battery_charging_full,
            semanticsLabel: tr(
              'Devam. Pil kısıtlamasını kaldırma penceresini açar.',
              'Continue. Opens the window to remove the battery restriction.',
            ),
            onPressed: busy ? null : _controller.requestBatteryExemption,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: tr('Atla', 'Skip'),
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: tr('Bu adımı atla.', 'Skip this step.'),
            onPressed: busy ? null : _controller.skip,
          ),
        ];
      case OnboardingStep.glasses:
        return [
          ConnectionTestButton(
            ssid: () => _ssid.text,
            passphrase: () => _passphrase.text,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: tr('Gözlüğü kaydet', 'Save glasses'),
            icon: Icons.save,
            semanticsLabel: tr(
              'Gözlük ağ adını ve parolasını kaydet.',
              'Save the network name and password of the glasses.',
            ),
            onPressed: busy ? null : _pair,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: tr('Atla', 'Skip'),
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: tr(
              'Gözlük eşleştirmeyi atla; sonra Ayarlar bölümünden yapılır.',
              'Skip pairing the glasses; you can do it later in Settings.',
            ),
            onPressed: busy ? null : _controller.skip,
          ),
        ];
      case OnboardingStep.finish:
        return [
          BigButton(
            label: tr('Bitir', 'Finish'),
            icon: Icons.done_all,
            semanticsLabel: tr(
              'Kurulumu bitir ve ana ekrana geç.',
              'Finish setup and go to the home screen.',
            ),
            onPressed: busy ? null : _finish,
          ),
        ];
    }
  }
}
