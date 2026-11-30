import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/mode_providers.dart';
import '../../application/sos/sos_controller.dart';
import '../widgets/sos_status_card.dart';

/// UI-02 "SOS etkin": full screen shown by the navigation coordinator while an
/// SOS runs. There is no cancel button (open firmware question #31).
///
/// Data comes only from [sosStatusProvider]. The app has no call-state or
/// speaker access, so the wireframe's "call in progress" and "speaker on"
/// lines are not shown; the counter is the same approximate app-side counter
/// as the home SOS card. No animation: the state is calm, static text.
class SosPage extends ConsumerStatefulWidget {
  const SosPage({super.key});

  @override
  ConsumerState<SosPage> createState() => _SosPageState();
}

class _SosPageState extends ConsumerState<SosPage> {
  int _episode = -1;
  int _seconds = 0;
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
      _ticker?.cancel();
      _ticker = null;
    }

    if (status.phase == SosPhase.placed && !status.dryRun && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= SosStatusCard.maxCounterSeconds) {
          _ticker?.cancel();
        }
      });
    }
  }

  static String _headline(SosStatus status) => switch (status.phase) {
    SosPhase.received || SosPhase.calling => 'aranıyor…',
    SosPhase.placed => status.dryRun ? 'deneme' : 'arandı',
    SosPhase.awaitingUser => 'onay bekliyor',
    SosPhase.failed => 'başarısız',
    SosPhase.idle => '',
  };

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(sosStatusProvider).valueOrNull ?? const SosStatus();

    _track(status);

    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    final counting = status.phase == SosPhase.placed && !status.dryRun;
    final text = describeSosStatus(
      status,
      elapsed: counting ? Duration(seconds: _seconds) : null,
    );
    final headline = _headline(status);
    final lines = <String>[
      'Gözlükten başlatıldı',
      text.status,
      ?text.contact,
      if (counting) 'Görüşme telefonun arama ekranında sürer',
      ?text.counter,
    ];
    const footer =
        'Bu ekran bir dakika sonra kapanır; görüşme sürerse telefonun arama '
        'ekranından devam eder.';

    return Scaffold(
      backgroundColor: scheme.errorContainer,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('SOS etkin'),
        backgroundColor: scheme.errorContainer,
        foregroundColor: scheme.onErrorContainer,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Semantics(
            container: true,
            label: 'SOS etkin. $headline. ${lines.join('. ')}. $footer',
            child: ExcludeSemantics(
              child: Column(
                children: [
                  // A faint outer ring around the disc (decorative).
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: scheme.error.withValues(alpha: 0.35),
                        width: 4,
                      ),
                    ),
                    child: Container(
                      width: 200,
                      height: 200,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.error,
                      ),
                      // Large text scales shrink inside the circle instead of
                      // overflowing it.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'SOS',
                                style: theme.displayMedium?.copyWith(
                                  color: scheme.onError,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (headline.isNotEmpty)
                                Text(
                                  headline,
                                  style: theme.titleMedium?.copyWith(
                                    color: scheme.onError,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        line,
                        textAlign: TextAlign.center,
                        style: theme.titleLarge?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    footer,
                    textAlign: TextAlign.center,
                    style: theme.bodyLarge?.copyWith(
                      color: scheme.onErrorContainer,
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
