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
}) => confirmAction(
  context,
  title: title,
  message: message,
  confirmLabel: confirmLabel ?? tr('Sil', 'Delete'),
  destructive: true,
);

/// A yes/no question; "Vazgeç" has the initial focus. The buttons go one under
/// the other when they do not fit side by side.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        // Names the dialog route, so a screen reader reads the title.
        semanticLabel: title,
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Vazgeç', 'Cancel')),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}
