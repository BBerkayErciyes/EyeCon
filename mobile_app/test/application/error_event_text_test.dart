import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/activity_text.dart';

EventLogEntry _error(Map<String, Object?> payload) => EventLogEntry(
  at: DateTime(2026),
  type: EventType.error,
  severity: EventSeverity.warning,
  payload: payload,
);

void main() {
  group('error events: source and kind', () {
    test('release-like (not detailed): bare "Hata", payload never read', () {
      expect(
        describeEvent(
          _error({'source': 'protocol', 'message': 'Kısa mesaj: 3'}),
        ),
        'Hata',
      );
      expect(
        describeEvent(_error({'component': 'detector', 'kind': 'failed'})),
        'Hata',
      );
    });

    test('profile-like: protocol source with the short decoder message', () {
      expect(
        describeEvent(
          _error({'source': 'protocol', 'message': 'Geçersiz taraf değeri: 7'}),
          detailed: true,
        ),
        'Hata\n  protokol: Geçersiz taraf değeri: 7',
      );
    });

    test('profile-like: component and kind', () {
      expect(
        describeEvent(
          _error({'component': 'detector', 'kind': 'unavailable'}),
          detailed: true,
        ),
        'Hata\n  detector: unavailable',
      );
    });

    test('no source at all stays a bare "Hata"', () {
      expect(describeEvent(_error({}), detailed: true), 'Hata');
    });

    test('payload content cannot leak: symbols stripped, 48 chars at most', () {
      final text = describeEvent(
        _error({
          'source': 'protocol',
          'message':
              'ws://192.168.4.1:8765/ws ssid=<EyeCon-AB12> pass=\$ecret!',
        }),
        detailed: true,
      );

      expect(text, isNot(contains('/')));
      expect(text, isNot(contains('<')));
      expect(text, isNot(contains('=')));
      expect(text, isNot(contains('!')));

      final long = describeEvent(
        _error({'source': 'protocol', 'message': 'a' * 200}),
        detailed: true,
      );

      expect(
        long.split('\n').last.length,
        lessThanOrEqualTo('  protokol: '.length + 48),
      );
    });

    test('unrelated payload keys are never shown', () {
      final text = describeEvent(
        _error({
          'component': 'tts',
          'kind': 'failed',
          'total': 5,
          'ssid': 'EyeCon-1234',
        }),
        detailed: true,
      );

      expect(text, 'Hata\n  tts: failed');
      expect(text, isNot(contains('1234')));
    });
  });
}
