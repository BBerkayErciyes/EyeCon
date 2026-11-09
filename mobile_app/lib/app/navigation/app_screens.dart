import 'package:flutter/material.dart';

import '../../presentation/pages/object_recognition_page.dart';
import '../../presentation/pages/sos_page.dart';
import 'navigation_coordinator.dart';

/// Screen registry: the only place that maps an intent to a widget.
Widget screenFor(AppScreen screen) {
  switch (screen) {
    case AppScreen.sos:
      return const SosPage();
    case AppScreen.objects:
      return const ObjectRecognitionPage();
    case AppScreen.text:
      return const _PendingScreen('Metin ve barkod');
    case AppScreen.home:
      return const SizedBox.shrink();
  }
}

/// Placeholder until the real screen is registered (replaced in later steps).
class _PendingScreen extends StatelessWidget {
  final String title;

  const _PendingScreen(this.title);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: const SizedBox(),
  );
}
