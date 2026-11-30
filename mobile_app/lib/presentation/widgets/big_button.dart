import 'package:flutter/material.dart';

/// Büyük, ekran okuyucu etiketli birincil eylem düğmesi.
class BigButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final String semanticsLabel;
  final VoidCallback? onPressed;
  final bool destructive;

  /// Smaller icon, text and height for side-by-side buttons (status card).
  final bool compact;

  /// Quieter outlined look for the second choice (replay, skip).
  final bool secondary;

  const BigButton({
    super.key,
    required this.label,
    required this.icon,
    required this.semanticsLabel,
    required this.onPressed,
    this.destructive = false,
    this.compact = false,
    this.secondary = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticsLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: compact ? 28 : 36),
        label: Text(label),
        style: FilledButton.styleFrom(
          minimumSize: Size.fromHeight(compact ? 72 : 96),
          textStyle:
              (compact
                      ? Theme.of(context).textTheme.titleLarge
                      : Theme.of(context).textTheme.headlineSmall)
                  ?.copyWith(fontWeight: FontWeight.bold),
          backgroundColor: destructive
              ? scheme.error
              : secondary
              ? scheme.surfaceContainerLow
              : null,
          foregroundColor: destructive
              ? scheme.onError
              : secondary
              ? scheme.onSurface
              : null,
          side: secondary && onPressed != null
              ? BorderSide(color: scheme.outline, width: 1.5)
              : null,
        ),
      ),
    );
  }
}
