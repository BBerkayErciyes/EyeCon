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
  late ScanGuidance g;

  setUp(() => g = ScanGuidance());

  test('nothing to say early with good frames', () {
    expect(g.next(recent: [_ok, _ok], elapsed: _s(2)), isNull);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(5)), isNull);
  });

  test('general hints: turn at 6 s, back side at 10 s, each once', () {
    expect(g.next(recent: [_ok, _ok], elapsed: _s(6)), ScanHint.turn);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(8)), isNull);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(10)), ScanHint.backSide);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(14)), isNull);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(15)), isNull);
  });

  test('texts match the specification', () {
    expect(kScanHintTexts[ScanHint.turn], 'Ürünü yavaşça çevirin.');
    expect(
      kScanHintTexts[ScanHint.backSide],
      'Barkod genelde alt veya arka yüzdedir.',
    );
    expect(kScanHintTexts[ScanHint.blurry], 'Biraz uzaklaştırın.');
    expect(
      kScanHintTexts[ScanHint.glare],
      'Işık yansıyor, ürünü hafifçe eğin.',
    );
    expect(kScanHintTexts[ScanHint.dark], 'Ortam karanlık.');
    expect(kScanHintTexts[ScanHint.closer], 'Yazıyı biraz yaklaştırın.');
    expect(
      kScanNotFoundSpeech,
      'Barkod bulunamadı. Ürünü ters çevirin veya sağa sola döndürün.',
    );
    expect(
      kIngredientsNotFoundSpeech,
      'Yazı bulunamadı. Ürünü çevirin veya sağa sola döndürün.',
    );
  });

  test('texts are TTS friendly: no digits or abbreviations', () {
    for (final text in [
      ...kScanHintTexts.values,
      kScanNotFoundSpeech,
      kIngredientsNotFoundSpeech,
    ]) {
      expect(RegExp(r'[0-9]').hasMatch(text), isFalse, reason: text);
      expect(RegExp(r'\b[A-Z]{2,}\b').hasMatch(text), isFalse, reason: text);
      expect(text, endsWith('.'));
    }
  });

  test('every hint has a text and a distinct log code', () {
    expect(kScanHintTexts.keys.toSet(), ScanHint.values.toSet());
    expect(
      {for (final h in ScanHint.values) scanHintCode(h)}.length,
      ScanHint.values.length,
    );
  });

  test('quality hint needs the last two frames to agree', () {
    expect(g.next(recent: [_dark], elapsed: _s(1)), isNull);
    expect(g.next(recent: [_ok, _dark], elapsed: _s(1)), isNull);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
  });

  test('each quality class gives its hint', () {
    expect(
      ScanGuidance().next(recent: [_blurry, _blurry], elapsed: _s(1)),
      ScanHint.blurry,
    );
    expect(
      ScanGuidance().next(recent: [_glare, _glare], elapsed: _s(1)),
      ScanHint.glare,
    );
    expect(
      ScanGuidance().next(recent: [_dark, _dark], elapsed: _s(1)),
      ScanHint.dark,
    );
  });

  test('priority: dark over blurry over glare', () {
    // A dark frame is also low in contrast: both flags are set, dark wins.
    const darkAndFlat = FrameQuality(
      blurScore: 1,
      meanBrightness: 10,
      glareRatio: 0,
    );

    expect(darkAndFlat.isDark && darkAndFlat.isBlurry, isTrue);
    expect(
      ScanGuidance().next(recent: [darkAndFlat, darkAndFlat], elapsed: _s(1)),
      ScanHint.dark,
    );
    // Blur and glare flags are exclusive; the latest two frames decide.
    expect(
      ScanGuidance().next(recent: [_glare, _blurry, _blurry], elapsed: _s(1)),
      ScanHint.blurry,
    );
    expect(
      ScanGuidance().next(recent: [_blurry, _glare, _glare], elapsed: _s(1)),
      ScanHint.glare,
    );
  });

  test('the same hint is not repeated within six seconds', () {
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(3)), isNull);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(6)), isNull);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(7)), ScanHint.dark);
  });

  test('only one hint at a time: nothing within four seconds of any hint', () {
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
    expect(g.next(recent: [_blurry, _blurry], elapsed: _s(3)), isNull);
    expect(g.next(recent: [_blurry, _blurry], elapsed: _s(5)), ScanHint.blurry);
  });

  test('a showing quality problem blocks the general hints', () {
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
    // Dark again at 7 s is a repeat (6 s passed), not the general hint.
    expect(g.next(recent: [_dark, _dark], elapsed: _s(7)), ScanHint.dark);
    expect(g.next(recent: [_dark, _dark], elapsed: _s(10)), isNull);
  });

  test('a general hint comes once the problem is gone', () {
    expect(g.next(recent: [_dark, _dark], elapsed: _s(1)), ScanHint.dark);
    expect(g.next(recent: [_ok, _ok], elapsed: _s(7)), ScanHint.turn);
  });

  test('late start: turn first, then back side, even if both are due', () {
    expect(g.next(recent: [], elapsed: _s(11)), ScanHint.turn);
    expect(g.next(recent: [], elapsed: _s(12)), isNull);
    expect(g.next(recent: [], elapsed: _s(15)), ScanHint.backSide);
  });

  test('no frames, no quality hint', () {
    expect(g.next(recent: [], elapsed: _s(1)), isNull);
  });

  group('text mode (ingredients reading)', () {
    test('never gives the barcode back-side hint', () {
      final g = ScanGuidance(forText: true);

      expect(g.next(recent: [_ok, _ok], elapsed: _s(6)), ScanHint.turn);
      expect(g.next(recent: [_ok, _ok], elapsed: _s(11)), isNull);
      expect(g.next(recent: [_ok, _ok], elapsed: _s(30)), isNull);
    });

    test('"closer" only when asked, after quality problems', () {
      final g = ScanGuidance(forText: true);

      expect(g.next(recent: [_ok, _ok], elapsed: _s(1)), isNull);
      expect(
        g.next(recent: [_ok, _ok], elapsed: _s(1), needCloser: true),
        ScanHint.closer,
      );
      expect(
        ScanGuidance(
          forText: true,
        ).next(recent: [_dark, _dark], elapsed: _s(1), needCloser: true),
        ScanHint.dark,
      );
    });

    test('barcode mode ignores needCloser', () {
      expect(
        ScanGuidance().next(
          recent: [_ok, _ok],
          elapsed: _s(1),
          needCloser: true,
        ),
        isNull,
      );
    });

    test(
      'spam: over 60 s of bad frames, any hint >= 4 s apart, the same one >= 6 s apart',
      () {
        final g = ScanGuidance(forText: true);
        final said = <(int, ScanHint)>[];

        for (var t = 0; t <= 60; t++) {
          final hint = g.next(
            recent: [_dark, _dark],
            elapsed: _s(t),
            needCloser: true,
          );

          if (hint != null) said.add((t, hint));
        }

        expect(said, isNotEmpty);

        for (var i = 1; i < said.length; i++) {
          expect(said[i].$1 - said[i - 1].$1, greaterThanOrEqualTo(4));
        }

        for (final hint in ScanHint.values) {
          final times = [
            for (final s in said)
              if (s.$2 == hint) s.$1,
          ];

          for (var i = 1; i < times.length; i++) {
            expect(times[i] - times[i - 1], greaterThanOrEqualTo(6));
          }
        }
      },
    );
  });
}
