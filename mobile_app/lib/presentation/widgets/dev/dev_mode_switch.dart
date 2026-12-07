import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/diagnostics_providers.dart';
import '../../../app/providers/ui_mode_provider.dart';

/// App-bar button that flips between the user face and the developer face. One icon (not a
/// segmented control) so it fits the bar at the largest text scale. Not built unless the
/// developer options are on offer (debug and profile builds, or saved developer mode).
class DevModeSwitch extends ConsumerWidget {
  const DevModeSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(developerOptionsVisibleProvider)) {
      return const SizedBox.shrink();
    }

    final developer = ref.watch(uiModeProvider) == UiMode.developer;

    return IconButton(
      icon: Icon(developer ? Icons.person : Icons.developer_mode),
      tooltip: developer
          ? 'Kullanıcı görünümüne geç'
          : 'Geliştirici görünümüne geç',
      onPressed: () => ref.read(uiModeProvider.notifier).state = developer
          ? UiMode.user
          : UiMode.developer,
    );
  }
}
