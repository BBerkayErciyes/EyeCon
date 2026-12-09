import 'package:flutter/material.dart';

import '../../app/app_theme.dart';

/// Card heading: an icon badge and the section title, announced as a
/// heading. The icon is decorative; screen readers get the title only.
class SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;

  const SectionHeader({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Semantics(
      header: true,
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: EyeConIconSize.list,
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(child: Text(title, style: theme.textTheme.titleLarge)),
        ],
      ),
    );
  }
}
