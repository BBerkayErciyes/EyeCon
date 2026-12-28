import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/diagnostics/barcode_fixture_runner.dart';
import '../../data/ocr/enhancing_readers.dart';
import '../../data/ocr/external_fixture_source.dart';
import '../../data/ocr/mlkit_barcode_reader.dart';
import '../../data/ocr/mlkit_text_reader.dart';
import '../../data/vision/isolate_frame_quality.dart';
import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/frame_quality_port.dart';
import '../../domain/ports/text_reader_port.dart';

final textReaderProvider = Provider<TextReaderPort>((ref) {
  final reader = EnhancingTextReader(MlKitTextReader(), log: debugPrint);

  ref.onDispose(reader.dispose);

  return reader;
});

final barcodeReaderProvider = Provider<BarcodeReaderPort>((ref) {
  final reader = EnhancingBarcodeReader(
    MlKitBarcodeReader(log: debugPrint),
    log: debugPrint,
  );

  ref.onDispose(reader.dispose);

  return reader;
});

/// Frame quality for the guided barcode scan (background isolate).
final frameQualityProvider = Provider<FrameQualityPort>(
  (ref) => const IsolateFrameQuality(),
);

/// Fixture folder for the developer "Barkod fixture ölçümü" (overridable).
final barcodeFixtureSourceProvider = Provider<BarcodeFixtureSource>(
  (ref) => ExternalBarcodeFixtureSource(),
);

/// "Today" for the expiry-date announcement; tests inject a fixed clock.
final expiryClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);
