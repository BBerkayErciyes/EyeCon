import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ocr/mlkit_barcode_reader.dart';
import '../../data/ocr/mlkit_text_reader.dart';
import '../../domain/ports/barcode_reader_port.dart';
import '../../domain/ports/text_reader_port.dart';

final textReaderProvider = Provider<TextReaderPort>((ref) {
  final reader = MlKitTextReader();

  ref.onDispose(reader.dispose);

  return reader;
});

final barcodeReaderProvider = Provider<BarcodeReaderPort>((ref) {
  final reader = MlKitBarcodeReader(log: debugPrint);

  ref.onDispose(reader.dispose);

  return reader;
});
