import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/speech_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/speech/announcement_keys.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/device_ports.dart';
import 'eyecon_components.dart';

/// "Nesne tanı" / "Metin oku" and their "again" buttons on the result pages: a testing aid that repeats the glasses'
/// single and double press (deviation 1 from the SDD). Set to false to remove
/// them.
final Provider<bool> phoneActionButtonsProvider = Provider<bool>((ref) => true);

/// Runs [action] when the app (and, on device, the glasses) can do it; the
/// button stays enabled otherwise and says what is missing.
void runWhenReady(BuildContext context, WidgetRef ref, VoidCallback action) {
  final state = ref.read(assistantControllerProvider);

  if (!state.isRunning) {
    giveFeedback(
      context,
      ref,
      tr("Önce Başlat'a basın.", 'Press Start first.'),
    );
  } else if (ref.read(appEnvironmentProvider) == AppEnvironment.device &&
      state.connection != DeviceConnectionState.connected) {
    giveFeedback(
      context,
      ref,
      tr('Gözlük bağlı değil.', 'Glasses not connected.'),
    );
  } else {
    action();
  }
}

/// Feedback on one channel only: the screen reader when one is on, otherwise
/// the app's own speech.
void giveFeedback(BuildContext context, WidgetRef ref, String message) {
  if (MediaQuery.accessibleNavigationOf(context)) {
    announceToScreenReader(context, message);
    return;
  }

  ref
      .read(announcementQueueProvider)
      .enqueue(
        Announcement(
          key: AnnouncementKeyFactory.shared.next('feedback'),
          text: message,
          priority: AnnouncementPriority.high,
          always: true,
        ),
      );
}

/// Speaks the last result again ("Tekrar: Önde masa.").
void repeatResult(WidgetRef ref, String summary) => ref
    .read(announcementQueueProvider)
    .enqueue(
      Announcement(
        key: AnnouncementKeyFactory.shared.next('replay'),
        text: tr('Tekrar: $summary', 'Repeat: $summary'),
        priority: AnnouncementPriority.high,
        always: true,
      ),
    );
