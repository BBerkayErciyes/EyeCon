import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/frame_quality.dart';
import 'package:mobile_app/domain/services/scan_guidance.dart';

const _ok = FrameQuality(blurScore: 3000, meanBrightness: 150, glareRatio: 0);
const _dark = FrameQuality(blurScore: 10, meanBrightness: 20, glareRatio: 0);
const _blurry = FrameQuality(blurScore: 40, meanBrightness: 150, glareRatio: 0);
const _glare = FrameQuality(
  blurScore: 900,
  meanBrightness: 230,
  glareRatio: 0.6,
);

Duration _s(int seconds) => Duration(seconds: seconds);

void main() {
  test('darkness is the only hint: no aiming or positioning advice', () {
    expect(ScanHint.values, [ScanHint.dark]);
    expect(kScanHintTexts, {ScanHint.dark: 'Ortam karanlık.'});
    expect(kScanNotFoundSpeech, 'Barkod bulunamadı.');

    for (final q in [_ok, _blurry, _glare]) {
      final g = ScanGuidance();

      for (var t = 0; t <= 15; t++) {
        expect(g.next(recent: [q, q], elapsed: _s(t)), isNull);
      }
    }
  });

  test('the last two frames must be dark', () {
    final g = ScanGuidance();

    expect(g.next(recent: [], elapsed: _s(1)), isNull);
    expect(g.next(recent: [_dark], elapsed: _s(1)), isNull);
    expect(g.next(recent: [_ok, _dark], elapsed: _s(1)), isNull);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
  });

  test('not repeated within six seconds', () {
    final g = ScanGuidance();

    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(6)), isNull);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(7)), ScanHint.dark);
  });
}
