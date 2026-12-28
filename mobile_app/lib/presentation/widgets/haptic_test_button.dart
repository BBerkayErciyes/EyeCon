import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/app_environment.dart';
import '../../app/providers/device_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/haptic_command.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/spatial_haptic_decider.dart';
import 'eyecon_components.dart';
import 'phone_actions.dart';

const _config = HapticConfig();

/// Plays the real warning or danger vibration. [side] other than both needs the
/// glasses: a phone has one motor.
class HapticTestButton extends ConsumerWidget {
  final String label;
  final bool danger;
  final HapticSide side;

  const HapticTestButton({
    super.key,
    required this.label,
    this.danger = false,
    this.side = HapticSide.both,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(top: EyeConSpace.betweenTargets),
    child: EyeConButton(
      label: label,
      icon: Icons.vibration,
      onPressed: () => _play(context, ref),
    ),
  );

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    if (side != HapticSide.both &&
        (ref.read(appEnvironmentProvider) != AppEnvironment.device ||
            ref.read(deviceConnectionProvider).state !=
                DeviceConnectionState.connected)) {
      giveFeedback(
        context,
        ref,
        tr('Gözlük bağlı değil.', 'Glasses not connected.'),
      );
      return;
    }

    final played = await ref.read(tryHapticProvider)(
      HapticCommand(
        side: side,
        pattern: danger ? _config.dangerPattern : _config.warningPattern,
        intensity: danger ? _config.dangerIntensity : _config.warningIntensity,
        duration: danger ? _config.dangerDuration : _config.warningDuration,
      ),
    );

    if (!played && context.mounted) {
      giveFeedback(
        context,
        ref,
        tr('Titreşim çalınamadı.', 'Could not vibrate.'),
      );
    }
  }
}

/// "Uyarı" and "Tehlike", each with what it means while walking.
class HapticTestButtons extends StatelessWidget {
  const HapticTestButtons({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      HapticTestButton(
        label: tr(
          'Uyarı titreşimini dene: engel yaklaşıyor',
          'Try the warning vibration: obstacle getting close',
        ),
      ),
      HapticTestButton(
        label: tr(
          'Tehlike titreşimini dene: engel çok yakın',
          'Try the danger vibration: obstacle very close',
        ),
        danger: true,
      ),
    ],
  );
}
