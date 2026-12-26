import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The SOS hold is 3 s (glasses firmware `kHoldMs`, SRS said 5 s). No user-facing
/// text may still say 5 s: the user would let go too late or doubt the button.
void main() {
  test('no user-facing text says the SOS hold is 5 seconds', () {
    final patterns = [
      RegExp(r'(5|beş)\s+saniye\s+basılı', caseSensitive: false),
      RegExp(r'hold[^\n]*\b(5|five)\s+seconds', caseSensitive: false),
      RegExp(r'\b(5|five)\s+seconds[^\n]*(SOS|calls)', caseSensitive: false),
    ];
    final offenders = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;

      final lines = entity.readAsLinesSync();

      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();

        if (line.startsWith('//')) continue;
        if (patterns.any((p) => p.hasMatch(line))) {
          offenders.add('${entity.path}:${i + 1}');
        }
      }
    }

    expect(offenders, isEmpty, reason: 'say 3 seconds: $offenders');
  });
}
