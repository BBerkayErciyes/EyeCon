import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/sos/sos_controller.dart';
import '../../application/text/text_reading_controller.dart';
import '../app_environment.dart';
import '../providers/mode_providers.dart';

/// Which full screen the app should show. Screen widgets never decide this;
/// only [NavigationCoordinator] does (SRS UI-01..UI-04).
enum AppScreen { home, sos, objects, text }

/// Tabs of the phone/mock shell (bottom bar order). The device environment has
/// no bar; there the screens open as pushed routes instead.
enum ShellTab { home, objects, text, sos, settings }

/// Selected shell tab (phone/mock). The navigation host sets it when a
/// recognition or reading starts; the bar sets it on tap.
final StateProvider<ShellTab> shellTabProvider = StateProvider<ShellTab>(
  (ref) => ShellTab.home,
);

/// How long a screen stays after its trigger ended.
class NavigationTiming {
  /// SOS screen after the SOS reached a final phase. The app cannot see the
  /// call end (no call-state access), so this reuses the SOS card's linger.
  final Duration sosLinger;

  /// Phone/mock: the object / text intent after the work finished (the tab
  /// itself stays). In the device environment there is no limit: the result
  /// stays on screen until the user leaves it.
  final Duration holdAfter;

  const NavigationTiming({
    this.sosLinger = const Duration(seconds: 60),
    this.holdAfter = const Duration(seconds: 6),
  });
}

final Provider<NavigationTiming> navigationTimingProvider =
    Provider<NavigationTiming>((ref) => const NavigationTiming());

/// True while an object recognition is running (read-only).
final StreamProvider<bool> recognitionBusyProvider = StreamProvider<bool>(
  (ref) => ref.watch(recognitionControllerProvider).busyChanges,
);

/// Why the last recognition gave no result; null when it did, or when none ran.
final Provider<String?> recognitionFailureProvider = Provider<String?>((ref) {
  final busy = ref.watch(recognitionBusyProvider).valueOrNull;

  return busy == false
      ? ref.read(recognitionControllerProvider).lastFailure
      : null;
});

/// Turns the existing session state (SOS, text/barcode reading, recognition)
/// into one "which screen must be visible" intent. Priority: SOS > text >
/// objects > home. It only listens; it changes no controller.
class NavigationCoordinator extends Notifier<AppScreen> {
  bool _sos = false;
  // The SOS episode the screen shows now, and the one the user closed (hidden, never cancelled).
  int _sosEpisode = 0;
  int _dismissedSosEpisode = -1;
  bool _text = false;
  bool _objects = false;
  Timer? _sosTimer;
  Timer? _textTimer;
  Timer? _objectsTimer;

  @override
  AppScreen build() {
    final timing = ref.read(navigationTimingProvider);
    final stays = ref.read(appEnvironmentProvider) == AppEnvironment.device;

    ref.listen<AsyncValue<SosStatus>>(sosStatusProvider, (_, next) {
      final status = next.valueOrNull;

      if (status == null || status.phase == SosPhase.idle) return;

      _sosEpisode = status.episode;

      // The user closed this episode's screen: later phases of the SAME SOS stay hidden. A new
      // SOS (new episode) shows it again. The SOS itself is untouched either way.
      if (status.episode == _dismissedSosEpisode) return;

      _sosTimer?.cancel();
      _sos = true;

      if (status.isFinal) {
        _sosTimer = Timer(timing.sosLinger, () {
          _sos = false;
          _recompute();
        });
      }

      _recompute();
    });

    ref.listen<AsyncValue<bool>>(recognitionBusyProvider, (_, next) {
      _objectsTimer?.cancel();

      if (next.valueOrNull == true) {
        _objects = true;

        // A finished reading must not hide the new recognition.
        if (!ref.read(textReadingControllerProvider).isBusy) {
          _textTimer?.cancel();
          _text = false;
        }
      } else if (_objects && !stays) {
        _objectsTimer = Timer(timing.holdAfter, () {
          _objects = false;
          _recompute();
        });
      }

      _recompute();
    });

    ref.listen<bool>(textReadingControllerProvider.select((s) => s.isBusy), (
      _,
      busy,
    ) {
      _textTimer?.cancel();

      if (busy) {
        _text = true;
      } else if (_text && !stays) {
        _textTimer = Timer(timing.holdAfter, () {
          _text = false;
          _recompute();
        });
      }

      _recompute();
    });

    ref.onDispose(() {
      _sosTimer?.cancel();
      _textTimer?.cancel();
      _objectsTimer?.cancel();
    });

    return AppScreen.home;
  }

  /// The user closed the SOS screen (button or back). UI only: it hides the screen for the
  /// current episode and touches no controller, no SOS_EVENT/SOS_ACK and no retry. The 60 s
  /// auto-close timer is left as it was.
  void dismissSos() {
    _dismissedSosEpisode = _sosEpisode;
    _sos = false;
    _recompute();
  }

  /// The user closed a text/object screen by hand (SOS has its own [dismissSos]).
  void dismiss() {
    _objectsTimer?.cancel();
    _textTimer?.cancel();
    _objects = false;
    _text = false;
    _recompute();
  }

  void _recompute() {
    final next = _sos
        ? AppScreen.sos
        : _text
        ? AppScreen.text
        : _objects
        ? AppScreen.objects
        : AppScreen.home;

    if (next != state) state = next;
  }
}

final NotifierProvider<NavigationCoordinator, AppScreen>
navigationCoordinatorProvider =
    NotifierProvider<NavigationCoordinator, AppScreen>(
      NavigationCoordinator.new,
    );
