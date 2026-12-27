import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_environment.dart';
import '../../../app/app_theme.dart';
import '../../../app/providers/background_providers.dart';
import '../../../app/providers/vision_providers.dart';
import '../../../application/settings/device_pairing_controller.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../application/status/device_status_controller.dart';
import '../../../domain/entities/model_profile.dart';
import '../../../domain/localization/app_language.dart';
import '../../../domain/ports/background_ports.dart';
import '../../../domain/ports/device_ports.dart';
import '../../widgets/confirm_delete_dialog.dart';
import '../../widgets/device_status_card.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/glasses_form.dart';
import '../../widgets/mode_selector.dart';
import '../../widgets/phone_actions.dart';
import '../../widgets/settings_parts.dart';

/// E5.3 Gözlük: status, pairing, power mode, recognition speed.
class GlassesPage extends ConsumerStatefulWidget {
  const GlassesPage({super.key});

  @override
  ConsumerState<GlassesPage> createState() => _GlassesPageState();
}

class _GlassesPageState extends ConsumerState<GlassesPage> {
  DevicePairingController get _pairing =>
      ref.read(devicePairingControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final pairing = ref.watch(devicePairingControllerProvider);

    return SettingsScaffold(
      title: tr('Gözlük', 'Glasses'),
      children: [
        _status(pairing),
        EyeConHeading(tr('Bağlantı', 'Connection')),
        GlassesForm(
          onSaved: () => giveFeedback(
            context,
            ref,
            tr('Gözlük kaydedildi.', 'Glasses saved.'),
          ),
        ),
        EyeConHeading(tr('Güç modu', 'Power mode')),
        const ModeSelector(),
        EyeConHeading(tr('Tanıma hızı', 'Recognition speed')),
        const _RecognitionSpeed(),
        const _BackgroundSection(),
        if (pairing.isPaired) ...[
          const SizedBox(height: EyeConSpace.l),
          EyeConButton(
            label: tr('Gözlüğü sil', 'Delete glasses'),
            icon: Icons.link_off,
            onPressed: _delete,
          ),
        ],
      ],
    );
  }

  Widget _status(DevicePairingState pairing) {
    final saved = pairing.isPaired
        ? tr(
            'Kayıtlı gözlük: ${pairing.ssid}',
            'Saved glasses: ${pairing.ssid}',
          )
        : tr(
            'Gözlük tanımlı değil. Gözlükle bağlanmak için bilgileri girin.',
            'No glasses set up. Enter the details to connect to your glasses.',
          );

    if (ref.watch(appEnvironmentProvider) == AppEnvironment.phone) {
      return EyeConStatusCard(title: saved);
    }

    final status = ref.watch(deviceStatusControllerProvider);

    // Before Start there is nothing to report but what is saved.
    if (status.link == null) return EyeConStatusCard(title: saved);

    final summary = describeDeviceStatus(status);
    final thermal = describeGlassesThermal(status, showValue: !kReleaseMode);

    return EyeConStatusCard(
      title: saved,
      tone: status.link == DeviceConnectionState.connected
          ? EyeConTone.ok
          : EyeConTone.warning,
      lines: [...summary.text.split(' · '), thermal.text],
      semanticsLabel: '$saved. ${summary.spoken}. ${thermal.spoken}',
    );
  }

  Future<void> _delete() async {
    final ok = await confirmDelete(
      context,
      title: tr('Gözlük silinsin mi?', 'Delete the glasses?'),
      message: tr(
        'Kayıtlı gözlük ağı ve parolası bu telefondan silinir. Yeniden '
            'bağlanmak için ağ adını ve parolayı tekrar girmeniz gerekir.',
        'The saved glasses network and password are removed from this phone. To reconnect you must enter both again.',
      ),
    );

    if (!ok) return;

    await _pairing.forget();

    if (!mounted) return;

    giveFeedback(context, ref, tr('Gözlük silindi.', 'Glasses deleted.'));
  }
}

enum _Speed {
  auto,
  fast,
  balanced,
  accurate,
  eyecon89,
  eyecon89Try6,
  eyecon89Try7,
}

class _RecognitionSpeed extends ConsumerWidget {
  const _RecognitionSpeed();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (auto, saved) = ref.watch(
      userSettingsControllerProvider.select(
        (s) => (s.modelProfileAuto, s.modelProfile),
      ),
    );
    final profile = saved.resolvedFor(isIOS: ref.watch(isIosPlatformProvider));
    final controller = ref.read(userSettingsControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'Değişiklik bir sonraki Başlat ile geçerli olur.',
            'A change takes effect at the next Start.',
          ),
        ),
        EyeConChoiceGroup<_Speed>(
          selected: auto
              ? _Speed.auto
              : switch (profile) {
                  ModelProfile.fast => _Speed.fast,
                  ModelProfile.balanced => _Speed.balanced,
                  ModelProfile.accurate => _Speed.accurate,
                  ModelProfile.eyecon89 => _Speed.eyecon89,
                  ModelProfile.eyecon89Try6 => _Speed.eyecon89Try6,
                  ModelProfile.eyecon89Try7 => _Speed.eyecon89Try7,
                },
          onChanged: (speed) => switch (speed) {
            _Speed.auto => controller.setModelProfileAuto(true),
            _Speed.fast => controller.setModelProfile(ModelProfile.fast),
            _Speed.balanced => controller.setModelProfile(
              ModelProfile.balanced,
            ),
            _Speed.accurate => controller.setModelProfile(
              ModelProfile.accurate,
            ),
            _Speed.eyecon89 => controller.setModelProfile(
              ModelProfile.eyecon89,
            ),
            _Speed.eyecon89Try6 => controller.setModelProfile(
              ModelProfile.eyecon89Try6,
            ),
            _Speed.eyecon89Try7 => controller.setModelProfile(
              ModelProfile.eyecon89Try7,
            ),
          },
          choices: [
            EyeConChoice(
              value: _Speed.auto,
              label: tr('Otomatik', 'Automatic'),
              description: tr(
                'Güç moduna göre seçilir.',
                'Follows the power mode.',
              ),
            ),
            EyeConChoice(value: _Speed.fast, label: tr('Hızlı', 'Fast')),
            EyeConChoice(
              value: _Speed.balanced,
              label: tr('Dengeli', 'Balanced'),
            ),
            EyeConChoice(
              value: _Speed.accurate,
              label: tr('Doğru', 'Accurate'),
              description: tr('En yavaşı.', 'The slowest.'),
            ),
            // Trial model: picked in the developer panel only; shown here only
            // while it is the pinned profile, so the current choice is visible.
            if (!auto &&
                profile.isManualOnly &&
                profile != ModelProfile.accurate)
              EyeConChoice(
                value: _Speed.values.byName(profile.name),
                label: switch (profile) {
                  ModelProfile.eyecon89Try6 => tr(
                    'eyecon89 try6 (12 Ara)',
                    'eyecon89 try6 (12 Dec)',
                  ),
                  ModelProfile.eyecon89Try7 => tr(
                    'eyecon89 try7 (13 Ara)',
                    'eyecon89 try7 (13 Dec)',
                  ),
                  _ => tr(
                    'EyeCon 89 sınıf (deneme)',
                    'EyeCon 89 classes (trial)',
                  ),
                },
                description: tr(
                  'Geliştirici panelinden seçildi.',
                  'Picked in the developer panel.',
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// "Arka planda çalışma": pil kısıtlaması durumu ve sistem pil ayarına giden
/// düğme. Muafiyet kendiliğinden istenmez; yalnızca kullanıcı düğmeye basınca
/// sistem penceresi açılır.
class _BackgroundSection extends ConsumerStatefulWidget {
  const _BackgroundSection();

  @override
  ConsumerState<_BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends ConsumerState<_BackgroundSection> {
  BatteryOptimization? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final status = await ref
        .read(batteryOptimizationProvider)
        .optimizationStatus();

    if (mounted) setState(() => _status = status);
  }

  Future<void> _open() async {
    await ref.read(batteryOptimizationProvider).requestExemption();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final text = switch (status) {
      BatteryOptimization.exempt => tr(
        'Pil kısıtlaması kapalı. Ekran kapalıyken de çalışır.',
        'Battery restriction is off. The app also works with the screen off.',
      ),
      BatteryOptimization.notRequired => tr(
        'Bu telefonda ek pil ayarı gerekmez.',
        'This phone needs no extra battery setting.',
      ),
      BatteryOptimization.restricted => tr(
        'Pil kısıtlaması açık. Ekran kapalıyken uygulama durabilir; '
            'kısıtlamayı kaldırmanız önerilir.',
        'Battery restriction is on. The app may stop with the screen off; removing the restriction is recommended.',
      ),
      null => tr('Pil durumu okunuyor.', 'Reading battery status.'),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        EyeConHeading(tr('Arka planda çalışma', 'Running in the background')),
        Text(text),
        if (status == BatteryOptimization.restricted)
          Padding(
            padding: const EdgeInsets.only(top: EyeConSpace.s),
            child: EyeConButton(
              label: tr('Pil ayarını aç', 'Open battery setting'),
              icon: Icons.battery_saver,
              onPressed: _open,
            ),
          ),
      ],
    );
  }
}
