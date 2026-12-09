import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../app/providers/voice_providers.dart';
import '../../application/activity/recent_activity_controller.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_state.dart';
import '../../application/sos/sos_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/voice_input_port.dart';
import '../../domain/services/voice_command.dart';
import 'eyecon_components.dart';
import 'phone_actions.dart';

/// "Sesli komut": opens the phone's speech window and does what was said.
/// Builds nothing where there is no voice input.
class VoiceCommandButton extends ConsumerStatefulWidget {
  /// Answer to "durum".
  final String statusText;

  const VoiceCommandButton({super.key, required this.statusText});

  @override
  ConsumerState<VoiceCommandButton> createState() => _VoiceCommandButtonState();
}

class _VoiceCommandButtonState extends ConsumerState<VoiceCommandButton> {
  /// The window closes before the screen reader is back in the app; anything
  /// announced earlier is lost.
  static const _screenReaderReturn = Duration(milliseconds: 800);

  bool _listening = false;

  /// Why the last try did nothing; stays until the next one.
  String? _problem;

  Future<void> _listen(VoiceInputPort voice) async {
    if (_listening) return;

    setState(() {
      _listening = true;
      _problem = null;
    });

    // A long reading would be heard by the microphone. Warnings go on.
    ref
        .read(announcementQueueProvider)
        .stopWhere((a) => a.exclusive || a.key.startsWith('replay'));

    final heard = await voice.listen(
      languageTag: L10n.current.tag,
      prompt: tr('Komutu söyleyin', 'Say a command'),
    );

    if (!mounted) return;

    if (MediaQuery.accessibleNavigationOf(context)) {
      await Future<void>.delayed(_screenReaderReturn);
      if (!mounted) return;
    }

    setState(() => _listening = false);

    // An emergency call that started meanwhile goes first.
    final sos = ref.read(sosStatusProvider).valueOrNull?.phase;

    if (sos == SosPhase.received || sos == SosPhase.calling) return;

    if (heard == null) {
      _fail(
        tr(
          'Sesli komut şu an kullanılamıyor. İnternet bağlantınızı kontrol '
              'edin.',
          'Voice commands are not available now. Check your internet '
              'connection.',
        ),
      );
    } else if (heard.isNotEmpty) {
      final command = parseVoiceCommand(heard);

      if (command == null) {
        _fail(
          tr(
            'Anlaşılmadı. Örneğin: nesne tanı, metin oku, durum.',
            'Not understood. For example: recognize objects, read text, '
                'status.',
          ),
        );
      } else {
        await _run(command);
      }
    }
  }

  void _fail(String message) {
    setState(() => _problem = message);
    _say(message);
  }

  void _say(String message) => giveFeedback(context, ref, message);

  Future<void> _run(VoiceCommand command) async {
    switch (command) {
      case VoiceCommand.recognizeObjects:
        runWhenReady(
          context,
          ref,
          () => ref
              .read(recognitionControllerProvider)
              .recognise(trigger: RecognitionTrigger.ui),
        );
      case VoiceCommand.readText:
        runWhenReady(
          context,
          ref,
          () => ref.read(textReadingControllerProvider.notifier).readText(),
        );
      case VoiceCommand.repeat:
        final summary = ref
            .read(recentActivityControllerProvider)
            .lastResult
            ?.summary;

        if (summary == null) {
          _say(tr('Henüz sonuç yok.', 'No result yet.'));
        } else {
          repeatResult(ref, summary);
        }
      case VoiceCommand.status:
        _say(widget.statusText);
      case VoiceCommand.start:
        await _start();
      case VoiceCommand.stop:
        await _stop();
      case VoiceCommand.sos:
        _say(
          tr(
            'SOS için gözlüğün düğmesini 3 saniye basılı tutun.',
            'For SOS, hold the glasses button for 3 seconds.',
          ),
        );
    }
  }

  Future<void> _start() async {
    switch (ref.read(assistantControllerProvider).phase) {
      case AssistantPhase.idle ||
          AssistantPhase.stopped ||
          AssistantPhase.failed:
        await ref.read(assistantControllerProvider.notifier).start();
      case AssistantPhase.starting || AssistantPhase.running:
        _say(tr('EyeCon zaten çalışıyor.', 'EyeCon is already running.'));
      case AssistantPhase.stopping:
        _say(tr('Durduruluyor.', 'Stopping.'));
    }
  }

  Future<void> _stop() async {
    switch (ref.read(assistantControllerProvider).phase) {
      case AssistantPhase.running:
        await ref.read(assistantControllerProvider.notifier).stop();

        // Home tells a screen reader itself.
        if (mounted && !MediaQuery.accessibleNavigationOf(context)) {
          _say(tr('Durduruldu.', 'Stopped.'));
        }
      case AssistantPhase.starting:
        _say(
          tr(
            'EyeCon başlatılıyor. Birazdan yeniden deneyin.',
            'EyeCon is starting. Try again in a moment.',
          ),
        );
      case AssistantPhase.idle ||
          AssistantPhase.stopping ||
          AssistantPhase.stopped ||
          AssistantPhase.failed:
        _say(tr('EyeCon çalışmıyor.', 'EyeCon is not running.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final voice = ref.watch(voiceInputProvider);
    final problem = _problem;

    if (voice == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: EyeConSpace.betweenTargets),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EyeConButton(
            label: tr('Sesli komut', 'Voice command'),
            icon: Icons.mic,
            hint: tr(
              'Telefonun dinleme penceresini açar',
              'Opens the listening window of the phone',
            ),
            onPressed: () => _listen(voice),
          ),
          if (problem != null) EyeConBanner(message: problem),
        ],
      ),
    );
  }
}
