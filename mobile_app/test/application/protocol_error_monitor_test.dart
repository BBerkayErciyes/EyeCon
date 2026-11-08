import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/device/protocol_error_monitor.dart';
import 'package:mobile_app/application/logging/event_logger.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';

void main() {
  late StreamController<FormatException> errors;
  late InMemoryEventLogRepository log;
  late ProtocolErrorMonitor monitor;
  var now = DateTime(2026, 11, 8, 12);

  setUp(() {
    now = DateTime(2026, 11, 8, 12);
    errors = StreamController<FormatException>.broadcast();
    log = InMemoryEventLogRepository();
    monitor = ProtocolErrorMonitor(
      errors: errors.stream,
      logger: EventLogger(log, clock: () => now),
      clock: () => now,
    )..start();
  });

  tearDown(() async {
    await monitor.stop();
    await errors.close();
  });

  Future<void> error(String message) async {
    errors.add(FormatException(message));
    await pumpEventQueue();
  }

  test('first error is logged at once with counters', () async {
    await error('TOF too short');

    final entry = log.entries.single;
    expect(entry.type, EventType.error);
    expect(entry.severity, EventSeverity.warning);
    expect(entry.payload, {
      'source': 'protocol',
      'message': 'TOF too short',
      'total': 1,
      'suppressed': 0,
    });
  });

  test(
    'a burst is rate limited; the next entry carries the suppressed count',
    () async {
      await error('a');
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(seconds: 1));
        await error('b');
      }

      expect(log.entries, hasLength(1));
      expect(monitor.total, 6);
      expect(monitor.suppressed, 5);

      now = now.add(const Duration(seconds: 60));
      await error('c');

      expect(log.entries, hasLength(2));
      expect(log.entries.last.payload['total'], 7);
      expect(log.entries.last.payload['suppressed'], 5);
    },
  );

  test('stop() stops listening', () async {
    await monitor.stop();
    await error('after stop');

    expect(log.entries, isEmpty);
  });
}
