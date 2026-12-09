import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_theme.dart';
import '../../../app/providers/speech_providers.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/localization/app_language.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/haptic_test_button.dart';
import '../../widgets/settings_parts.dart';

/// E5.1 Ses ve titreşim.
class SoundPage extends ConsumerStatefulWidget {
  const SoundPage({super.key});

  static String get hapticHint => tr(
    'Uyarı titreşimlerinin gücünü ayarlar. Bazı telefonlarda güç değişmez.',
    'Sets how strong warning vibrations are. Some phones cannot change it.',
  );

  @override
  ConsumerState<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends ConsumerState<SoundPage> {
  /// Values shown while a slider is dragged; stored when it is let go.
  double? _rate;
  double? _volume;
  double? _haptic;

  UserSettingsController get _controller =>
      ref.read(userSettingsControllerProvider.notifier);

  String _percent(double v) =>
      tr('yüzde ${(v * 100).round()}', '${(v * 100).round()} percent');

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(userSettingsControllerProvider);
    final voices = ref.watch(ttsVoicesProvider).valueOrNull ?? const [];

    return SettingsScaffold(
      title: tr('Ses ve titreşim', 'Sound and vibration'),
      children: [
        EyeConHeading(tr('Konuşma', 'Speech')),
        SettingsSwitch(
          title: tr('Sesli duyurular', 'Spoken announcements'),
          description: tr(
            'Kapalıyken sonuçlar ve uzaktaki engeller söylenmez. Tehlike '
                'uyarıları, SOS ve bağlantı kopması her zaman açıktır.',
            'When off, results and distant obstacles are not spoken. Danger '
                'warnings, SOS and a lost connection are always on.',
          ),
          value: settings.speechEnabled,
          onChanged: _controller.setSpeechEnabled,
        ),
        SettingsSlider(
          label: tr('Konuşma hızı', 'Speech speed'),
          value: _rate ?? settings.ttsRate,
          min: UserSettingsController.minRate,
          max: UserSettingsController.maxRate,
          divisions: 14,
          display: speechRateText,
          spoken: speechRateText,
          onChanged: (v) => setState(() => _rate = v),
          onChangeEnd: (v) async {
            await _controller.setSpeechRate(v);
            if (mounted) setState(() => _rate = null);
          },
        ),
        SettingsSlider(
          label: tr('Ses düzeyi', 'Volume'),
          value: _volume ?? settings.ttsVolume,
          // Not zero: SOS has to stay audible.
          min: 0.1,
          max: 1,
          divisions: 9,
          display: (v) => percentText((v * 100).round()),
          spoken: _percent,
          onChanged: (v) => setState(() => _volume = v),
          onChangeEnd: (v) async {
            await _controller.setVolume(v);
            if (mounted) setState(() => _volume = null);
          },
        ),
        if (voices.length > 1)
          EyeConNavRow(
            icon: Icons.record_voice_over,
            title: tr('Konuşma sesi', 'Voice'),
            value: voiceLabel(voices, settings.ttsVoice),
            onTap: () => openPage(context, const VoicePage()),
          ),
        const SizedBox(height: EyeConSpace.xs),
        EyeConButton(
          label: tr('Örnek dinle', 'Play a sample'),
          icon: Icons.volume_up,
          onPressed: _controller.previewSpeech,
        ),
        EyeConHeading(tr('Titreşim', 'Vibration')),
        SettingsSwitch(
          title: tr('Titreşim', 'Vibration'),
          description: tr(
            'Tehlike titreşimi her zaman açıktır; bu anahtar yalnızca diğer '
                'titreşimleri kapatır. Gözlüğün kendi engel titreşimi de '
                'her zaman açıktır.',
            'Danger vibration is always on; this switch only turns off the '
                "other vibration. The glasses' own obstacle vibration is "
                'always on too.',
          ),
          value: settings.vibrationEnabled,
          onChanged: _controller.setVibrationEnabled,
        ),
        SettingsSlider(
          label: tr('Titreşim şiddeti', 'Vibration strength'),
          value: _haptic ?? settings.hapticIntensity.toDouble(),
          min: UserSettingsController.minHaptic.toDouble(),
          max: UserSettingsController.maxHaptic.toDouble(),
          divisions: 9,
          display: (v) => percentText(v.round()),
          spoken: (v) => _percent(v / 100),
          hint: SoundPage.hapticHint,
          onChanged: (v) => setState(() => _haptic = v),
          onChangeEnd: (v) async {
            // Read before the await: the page may be gone afterwards.
            final controller = _controller;
            final saved = await controller.setHapticIntensity(v.round());

            if (saved) await controller.previewHaptic();
            if (mounted) setState(() => _haptic = null);
          },
        ),
        const HapticTestButtons(),
      ],
    );
  }
}

/// The engine's own names ("tr-tr-x-ama-local") say nothing, so the voices are
/// numbered.
String voiceLabel(List<String> voices, String? voice) {
  final index = voice == null ? -1 : voices.indexOf(voice);

  return index < 0
      ? tr('Telefonun sesi', "The phone's voice")
      : tr('Ses ${index + 1}', 'Voice ${index + 1}');
}

class VoicePage extends ConsumerWidget {
  const VoicePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voices = ref.watch(ttsVoicesProvider).valueOrNull ?? const <String>[];
    final stored = ref.watch(
      userSettingsControllerProvider.select((s) => s.ttsVoice),
    );
    final controller = ref.read(userSettingsControllerProvider.notifier);
    // '' is the phone's own voice; a radio group has no null option.
    final selected = voices.contains(stored) ? stored! : '';

    return SettingsScaffold(
      title: tr('Konuşma sesi', 'Voice'),
      children: [
        Text(
          tr(
            'Seçtiğiniz ses bir örnek okur.',
            'The voice you pick reads a sample.',
          ),
        ),
        EyeConChoiceGroup<String>(
          selected: selected,
          onChanged: (voice) async {
            await controller.setVoice(voice.isEmpty ? null : voice);
            controller.previewSpeech();
          },
          choices: [
            for (final voice in ['', ...voices])
              EyeConChoice(value: voice, label: voiceLabel(voices, voice)),
          ],
        ),
      ],
    );
  }
}
