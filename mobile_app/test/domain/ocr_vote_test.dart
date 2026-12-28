import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/ocr_reading.dart';
import 'package:mobile_app/domain/services/ocr_vote.dart';

OcrReading _vote(List<String> texts) =>
    voteReadings([for (final t in texts) OcrReading(t)]);

void main() {
  test('a wrong letter in one frame is outvoted', () {
    final r = _vote([
      'içindekller: buğday unu, şeker',
      'içindekiler: buğday unu, şeker',
      'içindekiler: buğday umu, şeker',
    ]);

    expect(r.text, 'içindekiler: buğday unu, şeker');
    expect(r.disputed, isFalse);
    expect(r.hasUnclear, isFalse);
  });

  test('a missing letter in one frame is outvoted, in any frame', () {
    const good = 'merhaba dünya';
    const bad = 'merhba dünya';

    expect(_vote([bad, good, good]).text, good);
    expect(_vote([good, bad, good]).text, good);
    expect(_vote([good, good, bad]).text, good);
    // The same mistake in most frames cannot be seen by voting.
    expect(_vote([bad, bad, good]).text, bad);
  });

  test('a missing or extra word does not shift the others', () {
    final r = _vote([
      'süt tozu kakao yaği fındık',
      'süt kakao yağı fındık',
      'x7 süt tozu kakao yağı fındık',
    ]);

    expect(r.text, contains('süt tozu kakao yağı fındık'));
  });

  test('no majority: the base word stays and the user is told', () {
    final r = _vote([
      'tuz oranı bamak',
      'tuz oranı barnak',
      'tuz oranı bannak',
    ]);

    expect(r.disputed, isTrue);
    expect(r.hasUnclear, isTrue);
  });

  test('one disputed number is always reported', () {
    const rest = 'günde bir kez yemekten sonra bol su ile alınız lütfen doktor';

    expect(_vote(['50 $rest', '60 $rest', '80 $rest']).disputed, isTrue);
  });

  test('a decimal sign counts, other punctuation and case do not', () {
    expect(sameWords(const OcrReading('2,5'), const OcrReading('25')), isFalse);
    expect(
      sameWords(const OcrReading('Süt, tozu.'), const OcrReading('süt tozu')),
      isTrue,
    );
  });

  test('signs standing alone are kept', () {
    expect(_vote(['yağ 2 % süt', 'yağ 2 % süt']).text, 'yağ 2 % süt');
  });

  test('safety text keeps the lines of every frame', () {
    final r = voteReadings(const [
      OcrReading('şeker', allText: 'şeker fındık'),
      OcrReading('şeker'),
      OcrReading('şeker'),
    ]);

    expect(r.text, 'şeker');
    expect(r.safetyText, contains('fındık'));
  });

  test('empty input, one reading, empty readings', () {
    const one = OcrReading('tek');

    expect(voteReadings(const []).text, '');
    expect(identical(voteReadings(const [one]), one), isTrue);
    expect(_vote(['', '']).text, '');
    expect(_vote(['', 'süt tozu']).text, 'süt tozu');
  });

  test('long texts stay fast', () {
    final long = List.generate(600, (i) => 'kelime$i').join(' ');
    final watch = Stopwatch()..start();

    expect(_vote([long, long, long]).text, long);
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });
}
