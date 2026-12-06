import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The two faces of the app. `user` is the existing experience; `developer` is the developer
/// screen. In memory only (the saved `developerMode` setting just decides whether the switch
/// is offered, see `developerOptionsVisibleProvider`).
enum UiMode { user, developer }

final StateProvider<UiMode> uiModeProvider = StateProvider<UiMode>(
  (ref) => UiMode.user,
);
