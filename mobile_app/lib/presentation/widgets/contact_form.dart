import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/localization/app_language.dart';
import 'confirm_delete_dialog.dart';
import 'eyecon_components.dart';
import 'phone_actions.dart';
import 'settings_parts.dart';

/// Saves the person SOS calls, after a confirmation (setup and Settings).
class ContactForm extends ConsumerStatefulWidget {
  final VoidCallback onSaved;

  const ContactForm({super.key, required this.onSaved});

  @override
  ConsumerState<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends ConsumerState<ContactForm> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _number = TextEditingController();

  String? _numberError;

  @override
  void initState() {
    super.initState();

    final settings = ref.read(userSettingsControllerProvider);

    _name.text = settings.emergencyName;
    _number.text = settings.emergencyNumber;
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  UserSettingsController get _controller =>
      ref.read(userSettingsControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    // A contact that was loaded late or deleted shows in the fields.
    ref.listen(userSettingsControllerProvider, (previous, next) {
      if (previous?.emergencyName != next.emergencyName &&
          _name.text != next.emergencyName) {
        _name.text = next.emergencyName;
      }

      if (previous?.emergencyNumber != next.emergencyNumber &&
          _number.text != next.emergencyNumber) {
        _number.text = next.emergencyNumber;
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsField(
          label: tr('Kişi adı', 'Contact name'),
          field: TextField(
            controller: _name,
            textInputAction: TextInputAction.next,
          ),
        ),
        const SizedBox(height: EyeConSpace.betweenTargets),
        SettingsField(
          label: tr('Telefon numarası', 'Phone number'),
          field: TextField(
            controller: _number,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              helperText: tr(
                'Örnek: +90 555 111 22 33',
                'Example: +90 555 111 22 33',
              ),
              helperMaxLines: 10,
              errorText: _numberError,
              errorMaxLines: 5,
            ),
            onChanged: (_) {
              if (_numberError != null) setState(() => _numberError = null);
            },
          ),
        ),
        const SizedBox(height: EyeConSpace.betweenTargets),
        EyeConButton(
          label: tr('Kaydet ve onayla', 'Save and confirm'),
          icon: Icons.verified_user,
          kind: EyeConButtonKind.primary,
          onPressed: _save,
        ),
      ],
    );
  }

  Future<void> _save() async {
    final number = _number.text.trim();
    final name = _name.text.trim();

    final confirmed = await confirmAction(
      context,
      title: tr('Kişi kaydedilsin mi?', 'Save this contact?'),
      message: tr(
        '${name.isEmpty ? 'Bu numara' : name} ($number) acil durum kişisi '
            'olarak kaydedilecek. SOS gönderildiğinde aranacak.',
        '${name.isEmpty ? 'This number' : name} ($number) will be saved as the emergency contact and called when SOS is sent.',
      ),
      confirmLabel: tr('Evet, kaydet', 'Yes, save'),
    );

    if (!confirmed) return;

    final result = await _controller.saveEmergencyContact(
      name: name,
      number: number,
    );

    if (!mounted) return;

    setState(() {
      _numberError = switch (result) {
        ContactSaveResult.invalidNumber => tr(
          'Geçerli bir telefon numarası girin.',
          'Enter a valid phone number.',
        ),
        ContactSaveResult.failed => UserSettingsController.saveFailedMessage,
        ContactSaveResult.saved => null,
      };
    });

    if (result == ContactSaveResult.saved) {
      widget.onSaved();
    } else if (result == ContactSaveResult.invalidNumber &&
        !MediaQuery.accessibleNavigationOf(context)) {
      // A screen reader reads the field error by itself.
      giveFeedback(context, ref, _numberError!);
    }
  }
}
