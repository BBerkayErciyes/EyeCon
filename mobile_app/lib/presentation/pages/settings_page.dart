import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/app_version.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/product_providers.dart';
import '../../app/providers/ui_mode_provider.dart';
import '../../application/settings/device_pairing_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/localization/app_language.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/mode_selector.dart' show modeLabel;
import '../widgets/settings_parts.dart';
import 'diagnostics_page.dart';
import 'settings/appearance_page.dart';
import 'settings/contact_page.dart';
import 'settings/glasses_page.dart';
import 'settings/help_page.dart';
import 'settings/product_page.dart';
import 'settings/sound_page.dart';

/// UI-05 Ayarlar (E5): six rows that each open a page.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  /// Consecutive taps on the version line; reset 2 s after the last tap.
  int _versionTaps = 0;
  Timer? _versionTimer;

  @override
  void dispose() {
    _versionTimer?.cancel();
    super.dispose();
  }

  Future<void> _onVersionTap() async {
    _versionTimer?.cancel();
    _versionTimer = Timer(const Duration(seconds: 2), () => _versionTaps = 0);
    _versionTaps++;

    if (_versionTaps < 7) return;

    _versionTaps = 0;
    _versionTimer?.cancel();

    final settings = ref.read(userSettingsControllerProvider);

    if (!settings.developerMode) {
      await ref
          .read(userSettingsControllerProvider.notifier)
          .setDeveloperMode(true);
    }
  }

  static String _onOff(bool on) => on ? tr('açık', 'on') : tr('kapalı', 'off');

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(userSettingsControllerProvider);
    final pairing = ref.watch(devicePairingControllerProvider);
    final lookup =
        ref.watch(productLookupConfiguredProvider) &&
        settings.productLookupEnabled;
    final contact = settings.hasVerifiedContact;

    return SettingsScaffold(
      title: tr('Ayarlar', 'Settings'),
      children: [
        if (!contact)
          EyeConBanner(
            message: tr(
              'Acil kişi kayıtlı değil. SOS arama yapamaz.',
              'No emergency contact saved. SOS cannot call.',
            ),
            actionLabel: tr('Ekle', 'Add'),
            onAction: () => openPage(context, const ContactPage()),
          ),
        EyeConNavRow(
          icon: Icons.visibility,
          title: tr('Gözlük', 'Glasses'),
          value: [
            pairing.ssid ?? tr('Kayıtlı değil', 'Not saved'),
            tr(
              '${modeLabel(settings.lastUserMode ?? OperatingMode.saver)} modu',
              '${modeLabel(settings.lastUserMode ?? OperatingMode.saver)} mode',
            ),
          ].join(', '),
          onTap: () => openPage(context, const GlassesPage()),
        ),
        EyeConNavRow(
          icon: Icons.phone,
          title: tr('Acil kişi', 'Emergency contact'),
          value: !contact
              ? tr('Kayıtlı değil', 'Not saved')
              : settings.emergencyName.isEmpty
              ? settings.emergencyNumber
              : settings.emergencyName,
          onTap: () => openPage(context, const ContactPage()),
        ),
        EyeConNavRow(
          icon: Icons.volume_up,
          title: tr('Ses ve titreşim', 'Sound and vibration'),
          value: [
            settings.speechEnabled
                ? tr(
                    'Hız ${speechRateText(settings.ttsRate)}',
                    'Speed ${speechRateText(settings.ttsRate)}',
                  )
                : tr('Ses kapalı', 'Speech off'),
            '${tr('titreşim', 'vibration')} ${_onOff(settings.vibrationEnabled)}',
          ].join(', '),
          onTap: () => openPage(context, const SoundPage()),
        ),
        EyeConNavRow(
          icon: Icons.contrast,
          title: tr('Dil ve görünüm', 'Language and appearance'),
          value: [
            settings.appearance == AppAppearance.dark
                ? tr('Koyu', 'Dark')
                : tr('Açık', 'Light'),
            settings.language.nativeName,
          ].join(', '),
          onTap: () => openPage(context, const AppearancePage()),
        ),
        EyeConNavRow(
          icon: Icons.shopping_basket,
          title: tr(
            'Ürün bilgisi ve alerjenler',
            'Product information and allergens',
          ),
          value: tr('Sorgu ${_onOff(lookup)}', 'Lookup ${_onOff(lookup)}'),
          onTap: () => openPage(context, const ProductPage()),
        ),
        EyeConNavRow(
          icon: Icons.help_outline,
          title: tr('Yardım', 'Help'),
          onTap: () => openPage(context, const HelpPage()),
        ),
        _versionAndDeveloperRows(context),
      ],
    );
  }

  /// Version line (7 taps open developer mode) and, only when developer options
  /// are available, the entry to the diagnostics screen. While hidden the version
  /// line is not a screen-reader stop.
  Widget _versionAndDeveloperRows(BuildContext context) {
    final visible = ref.watch(developerOptionsVisibleProvider);
    final version = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onVersionTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: EyeConTargets.min,
          minWidth: double.infinity,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            tr('Sürüm $appVersion', 'Version $appVersion'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        visible ? version : ExcludeSemantics(child: version),
        if (visible)
          EyeConNavRow(
            icon: Icons.monitor_heart,
            title: tr('Geliştirici görünümü', 'Developer view'),
            onTap: () {
              Navigator.of(context).popUntil((route) => route.isFirst);
              ref.read(uiModeProvider.notifier).state = UiMode.developer;
            },
          ),
        if (visible)
          EyeConNavRow(
            icon: Icons.developer_mode,
            title: tr('Geliştirici seçenekleri', 'Developer options'),
            onTap: () => openPage(context, const DiagnosticsPage()),
          ),
      ],
    );
  }
}
