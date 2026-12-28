import 'dart:math' as math;

import 'ocr_reading.dart';
import 'ocr_text_choice.dart';

/// From this share of disputed words on, the user is told that the reading was
/// not clear. Start value, not measured.
const double kDisputedShare = 0.1;

/// Words further apart than this in two readings are not compared.
const int _kBand = 60;

final RegExp _edgeSigns = RegExp(
  r'(?<!\d)[^\p{L}\d]+|[^\p{L}\d]+(?!\d)',
  unicode: true,
);
final RegExp _digit = RegExp(r'\d');

/// What two words are compared by: case and punctuation do not count, but signs
/// between digits do ("2,5" is not "25").
String _key(String word) => word.replaceAll(_edgeSigns, '').toLowerCase();

/// A sign standing alone ("2 %") stays with the word before it.
List<String> _words(String text) {
  final words = <String>[];

  for (final w in text.split(RegExp(r'\s+'))) {
    if (_key(w).isNotEmpty) {
      words.add(w);
    } else if (w.isNotEmpty && words.isNotEmpty) {
      words.last = '${words.last} $w';
    }
  }

  return words;
}

/// Both readings have the same words, so another frame would add nothing.
bool sameWords(OcrReading a, OcrReading b) {
  final x = _words(a.text).map(_key).toList();
  final y = _words(b.text).map(_key).toList();

  if (x.length != y.length) return false;

  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }

  return true;
}

/// Combines readings of several frames of the SAME text. The reading that
/// agrees most with the others is the base; each of its words is replaced when
/// more readings agree on another form. Nothing is guessed from a dictionary:
/// every spoken word was read in some frame.
///
/// [OcrReading.safetyText] holds the lines of ALL readings, so an allergen word
/// seen in one frame only is not voted away.
OcrReading voteReadings(List<OcrReading> readings) {
  if (readings.isEmpty) return const OcrReading('');
  if (readings.length == 1) return readings.single;

  final safety = readings.map((r) => r.safetyText).join('\n');
  final words = [for (final r in readings) _words(r.text)];
  final keys = [
    for (final list in words) [for (final w in list) _key(w)],
  ];
  // aligned[a][b][i]: the word index in b that stands for word i of a, or null.
  final aligned = [
    for (var a = 0; a < readings.length; a++)
      [
        for (var b = 0; b < readings.length; b++)
          a == b ? const <int?>[] : _align(keys[a], keys[b]),
      ],
  ];

  var base = 0;
  var bestAgreed = -1;

  for (var a = 0; a < readings.length; a++) {
    var agreed = 0;

    for (var b = 0; b < readings.length; b++) {
      if (a == b) continue;

      for (var i = 0; i < keys[a].length; i++) {
        final j = aligned[a][b][i];

        if (j != null && keys[a][i] == keys[b][j]) agreed++;
      }
    }

    final longer =
        readableCharacters(readings[a].text) >
        readableCharacters(readings[base].text);

    if (agreed > bestAgreed || (agreed == bestAgreed && longer)) {
      base = a;
      bestAgreed = agreed;
    }
  }

  final result = <String>[];
  var disputed = 0;
  var disputedNumber = false;

  for (var i = 0; i < words[base].length; i++) {
    final own = keys[base][i];
    final votes = <String, int>{own: 1};
    final form = <String, String>{own: words[base][i]};

    for (var b = 0; b < readings.length; b++) {
      final j = b == base ? null : aligned[base][b][i];

      if (j == null) continue;

      final key = keys[b][j];

      votes[key] = (votes[key] ?? 0) + 1;
      form.putIfAbsent(key, () => words[b][j]);
    }

    var winner = own;

    for (final key in votes.keys) {
      if (votes[key]! > votes[winner]!) winner = key;
    }

    result.add(form[winner]!);

    if (votes.length > 1 && votes[winner] == 1) {
      disputed++;
      disputedNumber |= votes.keys.any(_digit.hasMatch);
    }
  }

  return OcrReading(
    result.join(' '),
    allText: readings[base].allText,
    safetyText: safety,
    disputed: disputedNumber || disputed > result.length * kDisputedShare,
  );
}

/// Cheapest word alignment of [a] to [b]. Only similar words are paired.
List<int?> _align(List<String> a, List<String> b) {
  final n = a.length, m = b.length;
  final band = _kBand + (n - m).abs();
  final cost = List.generate(
    n + 1,
    (_) => List<double>.filled(m + 1, double.infinity),
  );

  for (var i = 0; i <= n; i++) {
    for (var j = math.max(0, i - band); j <= math.min(m, i + band); j++) {
      if (i == 0 || j == 0) {
        cost[i][j] = (i + j).toDouble();
        continue;
      }

      cost[i][j] = math.min(
        cost[i - 1][j - 1] + _difference(a[i - 1], b[j - 1]),
        math.min(cost[i - 1][j], cost[i][j - 1]) + 1,
      );
    }
  }

  final pairs = List<int?>.filled(n, null);
  var i = n, j = m;

  while (i > 0 && j > 0) {
    final d = _difference(a[i - 1], b[j - 1]);

    if (d <= 1 && cost[i][j] == cost[i - 1][j - 1] + d) {
      pairs[--i] = --j;
    } else if (cost[i][j] == cost[i - 1][j] + 1) {
      i--;
    } else if (cost[i][j] == cost[i][j - 1] + 1) {
      j--;
    } else {
      i--;
      j--;
    }
  }

  return pairs;
}

/// 0 for equal words up to 1 for half different ones; 2 (never better than
/// leaving both words out) beyond that.
double _difference(String a, String b) {
  if (a == b) return 0;

  final longest = math.max(a.length, b.length);

  if ((a.length - b.length).abs() * 2 > longest) return 2;

  var previous = List<int>.generate(b.length + 1, (j) => j);

  for (var i = 1; i <= a.length; i++) {
    final row = List<int>.filled(b.length + 1, i);

    for (var j = 1; j <= b.length; j++) {
      final same = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1);

      row[j] = math.min(
        previous[j - 1] + (same ? 0 : 1),
        math.min(previous[j], row[j - 1]) + 1,
      );
    }

    previous = row;
  }

  return previous.last * 2 > longest ? 2 : previous.last * 2 / longest;
}
