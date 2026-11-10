import 'dart:async';

import 'package:mobile_app/application/text/text_reading_controller.dart';

/// Tests run with the single-frame barcode scan (the pre-retry behaviour) so
/// reading tests stay fast and deterministic. The retry policy has its own
/// tests, which set the policy explicitly.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TextReadingController.barcodePolicy = BarcodeScanPolicy.single;

  await testMain();
}
