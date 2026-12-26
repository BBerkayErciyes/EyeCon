import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_theme.dart';
import '../../../app/providers/background_providers.dart';
import '../../../app/providers/mode_providers.dart';
import '../../../app/providers/persistence_providers.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/localization/app_language.dart';
import '../../../domain/ports/background_ports.dart';
import '../../widgets/confirm_delete_dialog.dart';
import '../../widgets/contact_form.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/phone_actions.dart';
import '../../widgets/settings_parts.dart';

/// E5.4 Acil kişi: the person SOS calls.
class ContactPage extends ConsumerStatefulWidget {
  const ContactPage({super.key});

  @override
  ConsumerState<ContactPage> createState() => _ContactPageState();
}

class _ContactPageState extends ConsumerState<ContactPage> {
  UserSettingsController get _controller =>
      ref.read(userSettingsControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(userSettingsControllerProvider);
    final name = settings.emergencyName.isEmpty
        ? tr('Acil durum kişisi', 'Emergency contact')
        : settings.emergencyName;

    return SettingsScaffold(
      title: tr('Acil kişi', 'Emergency contact'),
      children: [
        settings.hasVerifiedContact
            ? EyeConStatusCard(
                title: tr(
                  'Onaylandı: $name, ${settings.emergencyNumber}',
                  'Confirmed: $name, ${settings.emergencyNumber}',
                ),
                tone: EyeConTone.ok,
              )
            : EyeConStatusCard(
                title: tr(
                  'Acil durum kişisi tanımlı değil. SOS arama yapamaz.',
                  'No emergency contact set. SOS cannot call.',
                ),
                tone: EyeConTone.warning,
              ),
        const _CallPermissionNotice(),
        const SizedBox(height: EyeConSpace.xs),
        Text(
          tr(
            'Gözlüğün düğmesini 3 saniye basılı tutunca bu kişi aranır.',
            'Holding the glasses button for 3 seconds calls this person.',
          ),
        ),
        const SizedBox(height: EyeConSpace.s),
        ContactForm(
          onSaved: () => giveFeedback(
            context,
            ref,
            tr('Kişi kaydedildi.', 'Contact saved.'),
          ),
        ),
        if (settings.emergencyNumber.isNotEmpty) ...[
          const SizedBox(height: EyeConSpace.betweenTargets),
          EyeConButton(
            label: tr('Kişiyi sil', 'Delete contact'),
            icon: Icons.delete_outline,
            onPressed: _delete,
          ),
        ],
      ],
    );
  }

  Future<void> _delete() async {
    final ok = await confirmDelete(
      context,
      title: tr(
        'Acil durum kişisi silinsin mi?',
        'Delete the emergency contact?',
      ),
      message: tr(
        'Kişi silinirse SOS arama yapamaz. Yeni bir kişi kaydedene kadar '
            'acil durum araması çalışmaz.',
        'If you delete the contact, SOS cannot call. Emergency calling stays off until you save a new contact.',
      ),
    );

    if (!ok) return;

    await _controller.clearEmergencyContact();

    // A failed write is spoken by the controller.
    if (mounted &&
        ref.read(userSettingsControllerProvider).emergencyNumber.isEmpty) {
      giveFeedback(context, ref, tr('Kişi silindi.', 'Contact deleted.'));
    }
  }
}

/// Persistent warning under the contact status: a verified contact exists but
/// CALL_PHONE is missing, so SOS cannot place the call. Re-asks the permission
/// once when the screen first becomes visible (unless the system will not
/// show the dialog any more), and offers the app settings when it will not.
class _CallPermissionNotice extends ConsumerStatefulWidget {
  const _CallPermissionNotice();

  @override
  ConsumerState<_CallPermissionNotice> createState() =>
      _CallPermissionNoticeState();
}

class _CallPermissionNoticeState extends ConsumerState<_CallPermissionNotice>
    with WidgetsBindingObserver {
  static String get warning => tr(
    'Acil durum araması için telefon izni gerekli.',
    'Phone permission is needed for emergency calls.',
  );

  bool? _hasPermission;
  bool _permanent = false;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Tabs are built eagerly (offstage): ask only once the screen is shown.
    if (!_asked && TickerMode.valuesOf(context).enabled) {
      _asked = true;
      unawaited(_reask());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  /// System dialog only (no speech): skipped without a verified contact, with
  /// the permission granted, or when the system will not ask any more.
  Future<void> _reask() async {
    try {
      final call = ref.read(emergencyCallPortProvider);
      // The repository, not the notifier: the notifier may still be loading.
      final verified = (await ref.read(settingsRepositoryProvider).load())
          .hasVerifiedContact;

      if (verified &&
          !await call.hasPermission() &&
          !await ref
              .read(permissionSettingsProvider)
              .isPermanentlyDenied(AppPermission.callPhone)) {
        await call.prepare();
      }
    } catch (_) {
      // The notice below still tells the user.
    }

    await _refresh();
  }

  Future<void> _refresh() async {
    var has = true;
    var permanent = false;

    try {
      has = await ref.read(emergencyCallPortProvider).hasPermission();

      if (!has) {
        permanent = await ref
            .read(permissionSettingsProvider)
            .isPermanentlyDenied(AppPermission.callPhone);
      }
    } catch (_) {
      // Unknown: show nothing rather than a wrong warning.
    }

    if (mounted) {
      setState(() {
        _hasPermission = has;
        _permanent = permanent;
      });
    }
  }

  Future<void> _fix() async {
    if (_permanent) {
      await ref.read(permissionSettingsProvider).openAppSettings();
    } else {
      await ref.read(emergencyCallPortProvider).prepare();
    }

    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final verified = ref.watch(
      userSettingsControllerProvider.select((s) => s.hasVerifiedContact),
    );

    ref.listen(
      userSettingsControllerProvider.select((s) => s.hasVerifiedContact),
      (previous, next) {
        if (previous != next) unawaited(_refresh());
      },
    );

    if (!verified || _hasPermission != false) return const SizedBox.shrink();

    final action = _permanent
        ? tr('Ayarları aç', 'Open settings')
        : tr('İzin ver', 'Allow');

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            label: warning,
            child: ExcludeSemantics(
              child: Text(
                warning,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _fix,
            child: Semantics(
              label: _permanent
                  ? tr(
                      'Ayarları aç. Telefon iznini uygulama ayarlarından verin.',
                      'Open settings. Grant the phone permission in the app settings.',
                    )
                  : tr('Telefon iznini ver', 'Grant phone permission'),
              excludeSemantics: true,
              child: Text(action),
            ),
          ),
        ],
      ),
    );
  }
}
