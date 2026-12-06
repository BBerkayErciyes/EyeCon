import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The two faces of the app. `user` is the existing experience; `developer` is the developer
/// screen. In memory only (the saved `developerMode` setting just decides whether the switch
/// is offered, see `developerOptionsVisibleProvider`).
enum UiMode { user, developer }

final StateProvider<UiMode> uiModeProvider = StateProvider<UiMode>(
  (ref) => UiMode.user,
);

/// Developer SOS dry-run switch, ON by default. Only honoured in debug and profile builds and
/// only while the Developer face is active (User mode and release builds keep the real SOS flow). While ON, an
/// SOS_EVENT never reaches the emergency call port and the glasses get SOS_ACK `failed`.
final StateProvider<bool> devSosDryRunProvider = StateProvider<bool>(
  (ref) => true,
);
