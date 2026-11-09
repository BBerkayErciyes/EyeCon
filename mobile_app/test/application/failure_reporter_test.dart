import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/resilience/failure_reporter.dart';
import 'package:mobile_app/application/resilience/global_error_handler.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/failure.dart';

void main() {
  late DateTime now;
  late List<Announcement> said;
  late List<String> recorded;
  late FailureReporter reporter;

  setUp(() {
    now = DateTime(2026, 11, 9, 12);
    said = [];
    recorded = [];
    reporter = FailureReporter(
      clock: () => now,
      announce: said.add,
      record: (c, k) => recorded.add('${c.name}:${k.name}'),
    );
  });

  test('recoverable failures are counted but never announced', () {
    for (var i = 0; i < 10; i++) {
      reporter.report(FailureComponent.detector, FailureKind.recoverable);
    }

    expect(said, isEmpty);
    expect(reporter.counts[FailureComponent.detector], 10);
    expect(reporter.unavailable, isEmpty);
  });

  test('unavailable component: one announcement, no flood', () {
    for (var i = 0; i < 20; i++) {
      reporter.report(
        FailureComponent.detector,
        FailureKind.componentUnavailable,
      );
      now = now.add(const Duration(seconds: 5));
    }

    expect(said, hasLength(1));
    expect(
      said.single.text,
      FailureReporter.unavailableText[FailureComponent.detector],
    );
    expect(reporter.unavailable, {FailureComponent.detector});
    expect(recorded, ['detector:componentUnavailable']);
  });

  test('recovery announces once and only if it was unavailable', () {
    reporter.recovered(FailureComponent.ocr);
    expect(said, isEmpty);

    reporter.report(FailureComponent.ocr, FailureKind.componentUnavailable);
    reporter.recovered(FailureComponent.ocr);
    reporter.recovered(FailureComponent.ocr);

    expect(said.map((a) => a.text), [
      FailureReporter.unavailableText[FailureComponent.ocr],
      FailureReporter.recoveredText[FailureComponent.ocr],
    ]);
    expect(reporter.unavailable, isEmpty);
  });

  test('flapping within the window is not re-announced', () {
    reporter.report(FailureComponent.tts, FailureKind.componentUnavailable);
    reporter.recovered(FailureComponent.tts);
    now = now.add(const Duration(seconds: 10));
    reporter.report(FailureComponent.tts, FailureKind.componentUnavailable);

    // The first outage and its recovery are spoken; the second is not.
    expect(said, hasLength(2));
    expect(reporter.unavailable, {FailureComponent.tts});
  });

  test('other components are unaffected', () {
    reporter.report(
      FailureComponent.detector,
      FailureKind.componentUnavailable,
    );
    reporter.report(FailureComponent.ocr, FailureKind.componentUnavailable);

    expect(said, hasLength(2));
    expect(reporter.unavailable, {
      FailureComponent.detector,
      FailureComponent.ocr,
    });
  });

  test('texts carry no technical detail', () {
    final all = [
      ...FailureReporter.unavailableText.values,
      ...FailureReporter.recoveredText.values,
    ];
    final technical = RegExp(r'Exception|Error|\.dart|/|\d{6,}');

    for (final text in all) {
      expect(technical.hasMatch(text), isFalse, reason: text);
    }
  });

  group('GlobalErrorHandler', () {
    test('handles errors, announces generic text once per window', () {
      final handler = GlobalErrorHandler(reporter, clock: () => now);
      final secret = StateError('barcode 8690000000000 password hunter22');

      for (var i = 0; i < 3; i++) {
        expect(handler.handle(secret, StackTrace.current), isTrue);
      }

      expect(handler.handled, 3);
      expect(said, hasLength(1));
      expect(said.single.text, 'Beklenmeyen bir sorun oluştu.');
      expect(recorded.join(), isNot(contains('hunter22')));
      expect(reporter.unavailable, isEmpty, reason: 'no stuck status');

      now = now.add(const Duration(seconds: 31));
      handler.handle(secret, null);

      expect(said, hasLength(2));
    });

    test('crash loop is capped by the burst limit', () {
      var reports = 0;
      final loud = FailureReporter(
        clock: () => now,
        window: Duration.zero,
        announce: (_) => reports++,
      );
      final handler = GlobalErrorHandler(loud, clock: () => now, burstLimit: 5);

      for (var i = 0; i < 100; i++) {
        handler.handle(Exception('x'), null);
      }

      expect(handler.handled, 100);
      expect(reports, 5);
    });
  });
}
