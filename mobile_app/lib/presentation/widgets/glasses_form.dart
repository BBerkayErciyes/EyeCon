import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../application/settings/device_pairing_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/wifi_credentials.dart';
import 'connection_test_button.dart';
import 'eyecon_components.dart';
import 'phone_actions.dart';
import 'settings_parts.dart';

/// Pairs the glasses: network name, password, save (setup and Settings).
class GlassesForm extends ConsumerStatefulWidget {
  final VoidCallback onSaved;

  const GlassesForm({super.key, required this.onSaved});

  @override
  ConsumerState<GlassesForm> createState() => _GlassesFormState();
}

class _GlassesFormState extends ConsumerState<GlassesForm> {
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _passphrase = TextEditingController();

  bool _showPassphrase = false;
  String? _ssidError;
  String? _passphraseError;

  @override
  void initState() {
    super.initState();
    _ssid.text = ref.read(devicePairingControllerProvider).ssid ?? '';
  }

  @override
  void dispose() {
    _ssid.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  DevicePairingController get _pairing =>
      ref.read(devicePairingControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    // Loaded late: fill in. Deleted: empty.
    ref.listen(devicePairingControllerProvider, (previous, next) {
      if (previous?.ssid != next.ssid) {
        _ssid.text = next.ssid ?? '';
        if (next.ssid == null) _passphrase.clear();
      }
    });

    final pairing = ref.watch(devicePairingControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'Ağ adı ve parola gözlüğün etiketinde yazar. Parola yalnızca '
                'telefonun güvenli deposunda saklanır.',
            'The network name and the password are on the label of the glasses. '
                "The password is kept only in the phone's secure storage.",
          ),
        ),
        const SizedBox(height: EyeConSpace.s),
        SettingsField(
          label: tr('Gözlük ağ adı (SSID)', 'Glasses network name (SSID)'),
          field: TextField(
            controller: _ssid,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(
              helperText: tr('Örnek: EyeCon-A1B2', 'Example: EyeCon-A1B2'),
              helperMaxLines: 10,
              errorText: _ssidError,
              errorMaxLines: 5,
            ),
            onChanged: (_) {
              if (_ssidError != null) setState(() => _ssidError = null);
            },
          ),
        ),
        const SizedBox(height: EyeConSpace.betweenTargets),
        SettingsField(
          label: tr('Gözlük Wi-Fi parolası', 'Glasses Wi-Fi password'),
          field: TextField(
            controller: _passphrase,
            obscureText: !_showPassphrase,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              helperText: pairing.hasPassphrase
                  ? tr(
                      'Kayıtlı parola gizli tutuluyor.',
                      'The saved password is hidden.',
                    )
                  : null,
              helperMaxLines: 5,
              errorText: _passphraseError,
              errorMaxLines: 5,
            ),
            onChanged: (_) {
              if (_passphraseError != null) {
                setState(() => _passphraseError = null);
              }
            },
          ),
        ),
        const SizedBox(height: EyeConSpace.xs),
        SettingsSwitch(
          title: tr('Parolayı göster', 'Show the password'),
          value: _showPassphrase,
          onChanged: (on) => setState(() => _showPassphrase = on),
        ),
        const SizedBox(height: EyeConSpace.xs),
        ConnectionTestButton(
          ssid: () => _ssid.text,
          passphrase: () => _passphrase.text,
        ),
        const SizedBox(height: EyeConSpace.betweenTargets),
        EyeConButton(
          label: tr('Gözlüğü kaydet', 'Save glasses'),
          icon: Icons.wifi,
          kind: EyeConButtonKind.primary,
          onPressed: _save,
        ),
      ],
    );
  }

  Future<void> _save() async {
    final ({WifiCredentialError? ssid, WifiCredentialError? passphrase}) errors;

    try {
      errors = await _pairing.save(
        ssid: _ssid.text,
        passphrase: _passphrase.text,
      );
    } catch (_) {
      if (!mounted) return;

      setState(
        () => _passphraseError = UserSettingsController.saveFailedMessage,
      );
      _sayError(_passphraseError!);
      return;
    }

    if (!mounted) return;

    setState(() {
      _ssidError = switch (errors.ssid) {
        WifiCredentialError.emptySsid => tr(
          'Gözlüğün ağ adını girin.',
          'Enter the network name of the glasses.',
        ),
        WifiCredentialError.ssidTooLong => tr(
          'Ağ adı en fazla 32 bayt olabilir.',
          'The network name can be at most 32 bytes.',
        ),
        _ => null,
      };
      _passphraseError = switch (errors.passphrase) {
        WifiCredentialError.passphraseLength => tr(
          'Parola 8 ile 63 karakter arasında olmalı.',
          'The password must be 8 to 63 characters.',
        ),
        WifiCredentialError.passphraseCharacters => tr(
          'Parola yalnızca ASCII karakterler içerebilir.',
          'The password can contain ASCII characters only.',
        ),
        _ => null,
      };
    });

    if (errors.ssid != null || errors.passphrase != null) {
      _sayError((_ssidError ?? _passphraseError)!);
      return;
    }

    // The value stays in the secure storage only.
    _passphrase.clear();
    widget.onSaved();
  }

  /// A screen reader reads the field error by itself.
  void _sayError(String message) {
    if (!MediaQuery.accessibleNavigationOf(context)) {
      giveFeedback(context, ref, message);
    }
  }
}
