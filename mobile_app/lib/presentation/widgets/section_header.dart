import 'package:flutter/material.dart';

import '../../app/app_theme.dart';

/// Card heading: an amber icon badge and the section title. The icon is
/// decorative; screen readers get the title only.
class SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;

  const SectionHeader({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Row(
      children: [
        ExcludeSemantics(
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 20, color: scheme.onSecondaryContainer),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            title,
            style: EyeConFonts.asHeading(
              theme.textTheme.titleMedium?.copyWith(fontSize: 18),
            ),
          ),
        ),
      ],
    );
  }
}
