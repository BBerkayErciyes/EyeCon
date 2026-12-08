import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_environment.dart';
import 'app_screens.dart';
import 'navigation_coordinator.dart';

/// Turns the coordinator's intent into Navigator routes. It owns at most one
/// coordinator route (SOS, objects or text); manual routes such as Settings
/// stay under it. In phone/mock it only selects a shell tab for object/text. Screen widgets do not navigate by themselves.
class NavigationHost extends ConsumerStatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  const NavigationHost({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  @override
  ConsumerState<NavigationHost> createState() => _NavigationHostState();
}

class _NavigationHostState extends ConsumerState<NavigationHost> {
  Route<void>? _route;
  AppScreen _shown = AppScreen.home;

  @override
  void initState() {
    super.initState();

    ref.listenManual<AppScreen>(navigationCoordinatorProvider, (_, next) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _apply(next));
      // A post-frame callback alone does not request a frame.
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _apply(AppScreen screen) {
    final navigator = widget.navigatorKey.currentState;

    if (!mounted || navigator == null || screen == _shown) return;

    final old = _route;

    _route = null;
    _shown = screen;

    if (old != null && old.isActive) navigator.removeRoute(old);
    if (screen == AppScreen.home) return;

    // Phone/mock: object and text events select their tab (no second page on
    // top of it, and no automatic return when the work ends). SOS is always a
    // full-screen route above every tab.
    if (screen != AppScreen.sos &&
        ref.read(appEnvironmentProvider) != AppEnvironment.device) {
      ref.read(shellTabProvider.notifier).state = screen == AppScreen.text
          ? ShellTab.text
          : ShellTab.objects;

      return;
    }

    final route = MaterialPageRoute<void>(
      settings: RouteSettings(name: screen.name),
      builder: (_) => PopScope(
        // SOS: back (key or gesture) closes the screen through the coordinator, which hides it
        // for this episode only. It never cancels the SOS.
        canPop: screen != AppScreen.sos,
        onPopInvokedWithResult: (didPop, _) {
          if (screen == AppScreen.sos) {
            if (!didPop) {
              ref.read(navigationCoordinatorProvider.notifier).dismissSos();
            }

            return;
          }

          if (didPop) {
            _route = null;
            _shown = AppScreen.home;
            ref.read(navigationCoordinatorProvider.notifier).dismiss();
          }
        },
        child: screenFor(
          screen,
          onCloseSos: () =>
              ref.read(navigationCoordinatorProvider.notifier).dismissSos(),
        ),
      ),
    );

    _route = route;
    navigator.push(route);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
