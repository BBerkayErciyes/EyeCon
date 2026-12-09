import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/navigation/navigation_coordinator.dart';
import '../../app/providers/ui_mode_provider.dart';
import '../widgets/screen_preview.dart';
import 'developer_page.dart';
import 'home_page.dart';
import 'object_recognition_page.dart';
import 'settings_page.dart';
import 'sos_page.dart';
import 'text_barcode_page.dart';
import '../../domain/localization/app_language.dart';

/// The app's top-level frame.
///
/// * device: Home alone, no bar (SRS wireframes); Settings is the app bar icon
///   and UI-02..UI-04 open by themselves from glasses actions.
/// * phone/mock: five tabs behind a bottom bar, each an own screen. All tabs
///   stay alive (their state survives tab changes).
class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final developer = ref.watch(uiModeProvider) == UiMode.developer;
    final isDevice = ref.watch(appEnvironmentProvider) == AppEnvironment.device;

    // The developer face replaces the user face while selected; the user face is rebuilt
    // from scratch when switching back (its controllers live in providers, not here).
    if (developer) return const DeveloperPage();

    if (isDevice) {
      return const HomePage();
    }

    final tab = ref.watch(shellTabProvider);

    return Scaffold(
      body: IndexedStack(
        index: tab.index,
        children: const [
          HomePage(),
          ObjectRecognitionPage(),
          TextBarcodePage(),
          SosTab(),
          SettingsPage(),
        ],
      ),
      bottomNavigationBar: ShellBar(
        selected: tab,
        onSelected: (next) => ref.read(shellTabProvider.notifier).state = next,
      ),
    );
  }
}

/// SOS tab (phone/mock): always a PREVIEW of UI-02. It reads no real SOS state
/// and starts nothing (no call, no acknowledgement, no wake lock, no log); the
/// real UI-02 opens full screen above the tabs when a real SOS runs.
class SosTab extends StatelessWidget {
  static String get label =>
      tr('ÖNİZLEME · gerçek arama yapılmaz', 'PREVIEW · no real call is made');

  const SosTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: sosPreviewOverrides(),
      child: PreviewFrame(label: label, showClose: false, child: SosPage()),
    );
  }
}

/// Bottom bar: five labelled, selectable items. Labels wrap instead of being
/// cut (the bar's text scale is capped so five items always fit a phone width),
/// every item is at least 64 dp tall and the selected one is announced.
class ShellBar extends StatelessWidget {
  final ShellTab selected;
  final ValueChanged<ShellTab> onSelected;

  const ShellBar({super.key, required this.selected, required this.onSelected});

  static List<({ShellTab tab, String label, IconData icon})> get items => [
    (
      tab: ShellTab.home,
      label: tr('Ana ekran', 'Home'),
      icon: Icons.home_outlined,
    ),
    (
      tab: ShellTab.objects,
      label: tr('Nesne tanıma', 'Objects'),
      icon: Icons.center_focus_strong_outlined,
    ),
    (
      tab: ShellTab.text,
      label: tr('Metin ve barkod', 'Text and barcode'),
      icon: Icons.qr_code_scanner,
    ),
    (tab: ShellTab.sos, label: 'SOS', icon: Icons.sos),
    (
      tab: ShellTab.settings,
      label: tr('Ayarlar', 'Settings'),
      icon: Icons.settings_outlined,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainer,
      shape: Border(top: BorderSide(color: scheme.outlineVariant)),
      child: SafeArea(
        top: false,
        // The bar is the one place that does not grow with the system text
        // size (as on iOS tab bars): its labels already start at 18 sp bold,
        // larger than the old 12 sp at 1.3x, and at 3x five labels would
        // cover half of a small screen. Screen readers read the full label.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.0,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in items)
                    Expanded(
                      child: _BarItem(
                        label: item.label,
                        icon: item.icon,
                        selected: item.tab == selected,
                        onTap: () => onSelected(item.tab),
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

class _BarItem extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _BarItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelColor = selected ? scheme.onSurface : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 56,
                  height: 32,
                  decoration: BoxDecoration(
                    color: selected ? scheme.primary : null,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    icon,
                    color: selected ? scheme.onPrimary : labelColor,
                    size: 24,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  softWrap: true,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: labelColor,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
