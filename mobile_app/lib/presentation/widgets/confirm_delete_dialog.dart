import 'package:flutter/material.dart';
import '../../domain/localization/app_language.dart';

/// Confirmation for an action that cannot be undone. Returns true only when
/// the user taps [confirmLabel]; "Vazgeç" is focused by default, so an
/// accidental double tap cancels instead of deleting.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      const minSize = Size(48, 48);

      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            autofocus: true,
            style: TextButton.styleFrom(minimumSize: minSize),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Vazgeç', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: minSize,
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel ?? tr('Sil', 'Delete')),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}
