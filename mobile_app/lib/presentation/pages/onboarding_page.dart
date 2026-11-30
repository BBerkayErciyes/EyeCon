import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/onboarding/onboarding_controller.dart';
import '../widgets/big_button.dart';
import '../widgets/connection_test_button.dart';
import '../widgets/beacon_emblem.dart';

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
      appBar: AppBar(title: Text('Kurulum · $index/$total')),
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
                label: 'Ayarları aç',
                icon: Icons.settings,
                semanticsLabel:
                    'Ayarları aç. Telefon izinlerini uygulama ayarlarından verin.',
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
        decoration: const InputDecoration(
          labelText: 'Gözlük ağ adı (SSID)',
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
          labelText: 'Gözlük Wi-Fi parolası',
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
            label: 'Başla',
            icon: Icons.play_arrow,
            semanticsLabel: 'Kurulumu başlat.',
            onPressed: busy ? null : _controller.next,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: 'Kurulumu atla',
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: 'Kurulumu atla ve ana ekrana geç.',
            onPressed: busy ? null : _finish,
          ),
        ];
      case OnboardingStep.permissions:
        return [
          BigButton(
            label: 'Devam',
            icon: Icons.check,
            semanticsLabel: 'Devam. Kamera ve bildirim izinlerini ister.',
            onPressed: busy ? null : _controller.grantPermissions,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: 'Atla',
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: 'Bu adımı atla.',
            onPressed: busy ? null : _controller.skip,
          ),
        ];
      case OnboardingStep.battery:
        return [
          BigButton(
            label: 'Devam',
            icon: Icons.battery_charging_full,
            semanticsLabel:
                'Devam. Pil kısıtlamasını kaldırma penceresini açar.',
            onPressed: busy ? null : _controller.requestBatteryExemption,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: 'Atla',
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel: 'Bu adımı atla.',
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
            label: 'Gözlüğü kaydet',
            icon: Icons.save,
            semanticsLabel: 'Gözlük ağ adını ve parolasını kaydet.',
            onPressed: busy ? null : _pair,
          ),
          const SizedBox(height: 12),
          BigButton(
            label: 'Atla',
            secondary: true,
            icon: Icons.skip_next,
            semanticsLabel:
                'Gözlük eşleştirmeyi atla; sonra Ayarlar bölümünden yapılır.',
            onPressed: busy ? null : _controller.skip,
          ),
        ];
      case OnboardingStep.finish:
        return [
          BigButton(
            label: 'Bitir',
            icon: Icons.done_all,
            semanticsLabel: 'Kurulumu bitir ve ana ekrana geç.',
            onPressed: busy ? null : _finish,
          ),
        ];
    }
  }
}
