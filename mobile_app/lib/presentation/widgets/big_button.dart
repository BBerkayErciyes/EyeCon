import 'package:flutter/material.dart';

/// Büyük, ekran okuyucu etiketli birincil eylem düğmesi.
class BigButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final String semanticsLabel;
  final VoidCallback? onPressed;
  final bool destructive;

  const BigButton({
    super.key,
    required this.label,
    required this.icon,
    required this.semanticsLabel,
    required this.onPressed,
    this.destructive = false,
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
        icon: Icon(icon, size: 36),
        label: Text(label),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(96),
          textStyle: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
          backgroundColor: destructive ? scheme.error : null,
          foregroundColor: destructive ? scheme.onError : null,
        ),
      ),
    );
  }
}
