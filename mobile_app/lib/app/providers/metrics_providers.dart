import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `[METRICS]` satırlarının yazıldığı yer; testlerde yakalanabilir.
final metricsLogProvider = Provider<void Function(String)>(
  (ref) =>
      (line) => debugPrint(line),
);
