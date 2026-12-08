import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/mode_providers.dart';
import '../../application/sos/sos_controller.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/services/activity_text.dart';
import '../widgets/eyecon_components.dart';
import '../widgets/sos_status_card.dart';
import '../widgets/settings_parts.dart';
import 'settings/contact_page.dart';

/// UI-02 SOS (E4): full screen shown by the navigation coordinator while an SOS
/// runs. There is no cancel button (open firmware question #31). "Kapat" only
/// HIDES this screen; it does not cancel the SOS. It is there from the start when
/// [onClose] is given, otherwise (preview) once the outcome is known.
///
/// Data comes only from [sosStatusProvider]. The app has no call-state access,
/// so the duration is an approximate app-side counter. Nothing is a live
/// region: the app's own speech says what happens.
class SosPage extends ConsumerStatefulWidget {
  final VoidCallback? onClose;

  const SosPage({super.key, this.onClose});

  @override
  ConsumerState<SosPage> createState() => _SosPageState();
}

class _SosPageState extends ConsumerState<SosPage> {
  int _episode = -1;
  int _seconds = 0;
  DateTime _startedAt = DateTime.now();
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _track(SosStatus status) {
    if (status.episode != _episode) {
      _episode = status.episode;
      _seconds = 0;
      _startedAt = DateTime.now();
      _ticker?.cancel();
      _ticker = null;
    }

    if (status.phase == SosPhase.placed && !status.dryRun && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= SosStatusCard.maxCounterSeconds) _ticker?.cancel();
      });
    }
  }

  static String _headline(SosStatus status) {
    final name = status.contactName.trim().isEmpty
        ? tr('acil kişi', 'emergency contact')
        : status.contactName.trim();

    return switch (status.phase) {
      SosPhase.idle => '',
      SosPhase.received => tr('SOS alındı', 'SOS received'),
      _ when status.dryRun => tr(
        'Deneme modu, arama yapılmaz',
        'Test mode, no call is made',
      ),
      SosPhase.calling => tr('Aranıyor: $name', 'Calling: $name'),
      SosPhase.placed => tr('Arama başlatıldı: $name', 'Call started: $name'),
      SosPhase.awaitingUser => tr(
        'Aramayı ekranda onaylayın',
        'Confirm the call on screen',
      ),
      SosPhase.failed => tr('Arama yapılamadı', 'The call was not made'),
    };
  }

  static String? _reason(SosStatus status) => switch (status.failure) {
    null => null,
    SosFailure.noContact => tr(
      'Kayıtlı acil kişi yok.',
      'No emergency contact is saved.',
    ),
    SosFailure.noCallPermission => tr(
      'Arama izni yok. Telefon iznini ayarlardan verin.',
      'No permission to call. Grant the phone permission in settings.',
    ),
    SosFailure.callFailed => tr(
      'Arama başlatılamadı.',
      'The call could not be started.',
    ),
    SosFailure.dryRun => null, // the headline says it
  };

  void _close() =>
      (widget.onClose ??
      ref.read(navigationCoordinatorProvider.notifier).dismissSos)();

  void _addContact() {
    // Above the SOS route, which the coordinator then removes from under it.
    openPage(context, const ContactPage());
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(sosStatusProvider).valueOrNull ?? const SosStatus();

    _track(status);

    final palette = EyeConPalette.of(context);
    final text = Theme.of(context).textTheme;
    final active = status.phase != SosPhase.idle;
    final counting = status.phase == SosPhase.placed && !status.dryRun;
    final headline = _headline(status);
    final details = <String>[
      ?_reason(status),
      ?describeSosStatus(status).contact,
      if (active)
        tr(
          'Gözlükten başlatıldı, ${clockText(_startedAt)}',
          'Started from the glasses, ${clockText(_startedAt)}',
        ),
      if (counting)
        tr(
          'Süre yaklaşık $_seconds saniye',
          'Duration about $_seconds seconds',
        ),
      if (counting || (status.phase == SosPhase.calling && !status.dryRun))
        tr(
          'Aramayı telefonun arama ekranından kapatabilirsiniz.',
          'You can end the call on the phone\'s call screen.',
        ),
    ];

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(EyeConSpace.screen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(EyeConSpace.m),
                decoration: BoxDecoration(
                  color: palette.sos,
                  borderRadius: BorderRadius.circular(EyeConShapes.card),
                  border: Border.all(
                    color: palette.sosBorder,
                    width: EyeConStroke.sos,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      label: headline.isEmpty ? 'SOS' : 'SOS. $headline',
                      excludeSemantics: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            status.phase == SosPhase.failed
                                ? Icons.phone_disabled
                                : Icons.phone_in_talk,
                            color: palette.onSos,
                            size: 56,
                          ),
                          Text(
                            'SOS',
                            style: text.displayLarge?.copyWith(
                              color: palette.onSos,
                            ),
                          ),
                          if (headline.isNotEmpty)
                            Text(
                              headline,
                              style: text.headlineMedium?.copyWith(
                                color: palette.onSos,
                              ),
                            ),
                        ],
                      ),
                    ),
                    for (final line in details)
                      Padding(
                        padding: const EdgeInsets.only(top: EyeConSpace.s),
                        child: Semantics(
                          container: true,
                          child: Text(
                            line,
                            style: text.bodyLarge?.copyWith(
                              color: palette.onSos,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (status.failure == SosFailure.noContact) ...[
                const SizedBox(height: EyeConSpace.m),
                EyeConButton(
                  label: tr('Acil kişi ekle', 'Add emergency contact'),
                  icon: Icons.person_add,
                  kind: EyeConButtonKind.primary,
                  onPressed: _addContact,
                ),
              ],
              if (active && (widget.onClose != null || status.isFinal)) ...[
                const SizedBox(height: EyeConSpace.m),
                EyeConButton(
                  label: tr('Kapat', 'Close'),
                  icon: Icons.close,
                  hint: tr(
                    'Yalnızca bu ekranı kapatır, SOS iptal olmaz',
                    'Closes this screen only, SOS is not cancelled',
                  ),
                  onPressed: _close,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
