import 'package:flutter/material.dart';

import '../../presentation/pages/object_recognition_page.dart';
import '../../presentation/pages/sos_page.dart';
import '../../presentation/pages/text_barcode_page.dart';
import 'navigation_coordinator.dart';

/// Screen registry: the only place that maps an intent to a widget.
Widget screenFor(AppScreen screen, {VoidCallback? onCloseSos}) {
  switch (screen) {
    case AppScreen.sos:
      return SosPage(onClose: onCloseSos);
    case AppScreen.objects:
      return const ObjectRecognitionPage();
    case AppScreen.text:
      return const TextBarcodePage();
    case AppScreen.home:
      return const SizedBox.shrink();
  }
}
