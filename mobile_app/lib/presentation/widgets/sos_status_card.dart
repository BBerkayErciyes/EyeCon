import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mode_providers.dart';
import '../../application/sos/sos_controller.dart';

/// Card text for an SOS status (pure; tested). [elapsed] is the app-side
/// counter since the call was placed (null = no counter).
({String status, String? contact, String? counter}) describeSosStatus(
  SosStatus status, {
  Duration? elapsed,
}) {
  final text = switch (status.phase) {
    SosPhase.idle => '',
    SosPhase.received => 'SOS alındı',
    SosPhase.calling => status.dryRun ? 'Deneme modu: aranmıyor' : 'Aranıyor',
    SosPhase.placed =>
      status.dryRun ? 'Deneme modu: arama yapılmadı' : 'Arandı',
    SosPhase.awaitingUser => 'Onay bekleniyor (iOS)',
    SosPhase.failed => switch (status.failure) {
      SosFailure.noContact => 'Başarısız: onaylanmış acil kişi yok',
      SosFailure.noCallPermission => 'Başarısız: arama izni yok',
      SosFailure.dryRun => 'Deneme modu: arama yapılmadı',
      _ => 'Başarısız: arama yapılamadı',
    },
  };

  // The contact was confirmed when it was saved ("onaylandı"; there is no
  // real verification). Dry-run skips the contact check, so no claim there.
  final showContact =
      !status.dryRun &&
      status.failure != SosFailure.noContact &&
      (status.phase == SosPhase.calling ||
          status.phase == SosPhase.placed ||
          status.phase == SosPhase.awaitingUser ||
          status.phase == SosPhase.failed);
  final name = status.contactName.trim().isEmpty
      ? 'acil durum kişisi'
      : status.contactName.trim();

  String? counter;

  if (elapsed != null) {
    final minutes = elapsed.inMinutes;
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');

    counter = 'Yaklaşık $minutes:$seconds';
  }

  return (
    status: text,
    contact: showContact ? 'Acil kişi: $name (onaylandı)' : null,
    counter: counter,
  );
}

/// Home screen SOS card: visible only while an SOS is active and for
/// [lingerFor] after it ended (the event stays in "Son etkinlikler").
///
/// Accessibility: one semantics group read in reading order (the card is the
/// first item on the screen). Not a live region and no forced focus: the
/// spoken SOS announcements already tell the user what happens. The state is
/// in the text, never only in the colour.
///
/// The counter is app-side and approximate: it starts when the call was
/// placed and counts seconds with a periodic timer (no call-state access).
class SosStatusCard extends ConsumerStatefulWidget {
  /// How long the card stays after the SOS ended.
  static const Duration defaultLinger = Duration(seconds: 60);

  /// The approximate counter stops here.
  static const int maxCounterSeconds = 60;

  final Duration lingerFor;

  const SosStatusCard({super.key, this.lingerFor = defaultLinger});

  @override
  ConsumerState<SosStatusCard> createState() => _SosStatusCardState();
}

class _SosStatusCardState extends ConsumerState<SosStatusCard> {
  SosStatus? _shown;
  int _episode = -1;
  int _seconds = 0;
  bool _counting = false;
  bool _visible = false;
  Timer? _ticker;
  Timer? _linger;

  @override
  void initState() {
    super.initState();

    ref.listenManual<AsyncValue<SosStatus>>(
      sosStatusProvider,
      (_, next) => _onStatus(next.valueOrNull),
    );
    _onStatus(ref.read(sosStatusProvider).valueOrNull, rebuild: false);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _linger?.cancel();
    super.dispose();
  }

  void _onStatus(SosStatus? status, {bool rebuild = true}) {
    if (status == null || status.phase == SosPhase.idle) return;

    if (status.episode != _episode) {
      _episode = status.episode;
      _seconds = 0;
      _counting = false;
      _ticker?.cancel();
      _ticker = null;
    }

    _linger?.cancel();
    _linger = null;

    if (status.phase == SosPhase.placed && !status.dryRun) {
      _counting = true;
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= SosStatusCard.maxCounterSeconds) {
          _ticker?.cancel();
          _ticker = null;
        }
      });
    }

    if (status.isFinal) {
      _linger = Timer(widget.lingerFor, () {
        _ticker?.cancel();
        _ticker = null;
        if (mounted) setState(() => _visible = false);
      });
    }

    _shown = status;
    _visible = true;

    // In initState the first build follows anyway.
    if (rebuild && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final status = _shown;

    if (!_visible || status == null) return const SizedBox.shrink();

    final text = describeSosStatus(
      status,
      elapsed: _counting ? Duration(seconds: _seconds) : null,
    );
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    final lines = [text.status, ?text.contact, ?text.counter];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        container: true,
        label: 'SOS. ${lines.join('. ')}',
        child: ExcludeSemantics(
          child: Card(
            color: scheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SOS',
                    style: theme.displaySmall?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        line,
                        style: theme.titleLarge?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
