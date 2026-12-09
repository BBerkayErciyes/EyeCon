import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/services/allergen_keywords.dart';
import 'package:mobile_app/domain/services/allergen_labels.dart';
import 'package:mobile_app/domain/services/allergen_text_scan.dart';

/// Synthetic label texts (test/fixtures/ocr): no real product, no user data.
String _fx(String name) =>
    File('test/fixtures/ocr/$name.txt').readAsStringSync();

const _milk = 'en:milk';
const _nuts = 'en:nuts';
const _peanuts = 'en:peanuts';
const _gluten = 'en:gluten';
const _soy = 'en:soybeans';
const _sulphites = 'en:sulphur-dioxide-and-sulphites';
const _lupin = 'en:lupin';

typedef _Case = ({
  String file,
  List<String> profile,
  List<String> contains,
  List<String> traces,
  bool complete,
});

_Case _c(
  String file,
  List<String> profile,
  List<String> contains,
  List<String> traces, {
  bool complete = true,
}) => (
  file: file,
  profile: profile,
  contains: contains,
  traces: traces,
  complete: complete,
);

void main() {
  final table = <_Case>[
    _c('tr_milk_hazelnut', [_milk, _nuts], [_milk, _nuts], []), // İ / ı
    _c('tr_accentless', [_milk, _nuts, _gluten], [_gluten, _milk, _nuts], []),
    _c('tr_traces', [_milk, _nuts], [], [_nuts]),
    _c('tr_iz_miktarda', [_milk, _peanuts, _nuts], [], [_milk, _peanuts]),
    _c('tr_contains_and_traces', [_milk, _nuts], [_milk], [_nuts]),
    _c('en_may_contain', [_milk, _nuts, _gluten], [_milk], [_gluten, _nuts]),
    _c('mixed_tr_en', [_gluten, _soy, _milk], [_gluten, _soy], []),
    _c('short_incomplete', [_milk], [], [], complete: false),
    _c('heading_only', [_milk], [], [], complete: false),
    _c('ambiguous_peanut', [_peanuts], [_peanuts], []),
    _c('ambiguous_peanut', [_nuts], [_nuts], []),
    _c('e220', [_sulphites], [_sulphites], []),
    _c('no_allergen_complete', [_milk, _nuts, _gluten], [], []),
  ];

  for (final c in table) {
    test('${c.file} with ${c.profile}', () {
      final a = analyzeAllergenText(_fx(c.file), c.profile);

      expect(a.contains, c.contains);
      expect(a.traces, c.traces);
      expect(a.readCompletely, c.complete);
    });
  }

  test('an allergen both in the text and in a trace sentence is CONTAINS', () {
    final a = analyzeAllergenText(_fx('tr_contains_and_traces'), const [
      _milk,
      _nuts,
    ]);

    expect(a.contains, [_milk]);
    expect(a.traces, [_nuts]);
  });

  test('empty profile lists every allergen found', () {
    final a = analyzeAllergenText(_fx('tr_milk_hazelnut'), const []);

    expect(a.contains, containsAll([_milk, _nuts]));
  });

  group('new keywords (one test each)', () {
    for (final entry in {
      'Sert kabuklu yemişler içerir': _nuts,
      'kabuklu yemiş karışımı': _nuts,
      'Termiye unu, tuz': _lupin,
      'LUPEN tohumu': _lupin,
    }.entries) {
      test(entry.key, () {
        expect(scanAllergenWords(entry.key, [entry.value]), [entry.value]);
      });
    }

    test('deniz kabuklu still means crustaceans, not tree nuts', () {
      expect(scanAllergenWords('deniz kabuklular', const [_nuts]), isEmpty);
    });
  });

  group('speech', () {
    String say(String file, List<String> profile) =>
        allergenResultSpeech(analyzeAllergenText(_fx(file), profile), profile);

    test('match', () {
      expect(
        say('tr_milk_hazelnut', const [_milk]),
        'Dikkat: metinde süt geçiyor. '
        'Okuma hatası olabilir; etiketi kontrol edin.',
      );
    });

    test(
      'spoken match sentences use the SHORT labels, the screen the long',
      () {
        final a = analyzeAllergenText(_fx('tr_milk_hazelnut'), const [
          _milk,
          _nuts,
        ]);
        final spoken = allergenResultSpeech(a, const [_milk, _nuts]);
        final screen = allergenResultScreenText(a, const [_milk, _nuts]);

        expect(
          spoken,
          'Dikkat: metinde süt, kabuklu yemiş geçiyor. '
          'Okuma hatası olabilir; etiketi kontrol edin.',
        );
        expect(spoken, isNot(contains('(')));
        expect(screen, contains('sert kabuklu yemişler (fındık'));
      },
    );

    test('traces only', () {
      expect(say('tr_traces', const [_nuts]), contains('izi içerebilir.'));
      expect(say('tr_traces', const [_nuts]), startsWith('Dikkat: '));
    });

    test('no match, heading read', () {
      expect(
        say('no_allergen_complete', const [_milk]),
        kAllergenNoMatchCompleteSpeech,
      );
    });

    test('no match, heading missing or text short: no comparison result', () {
      expect(say('short_incomplete', const [_milk]), kAllergenIncompleteSpeech);
      expect(say('heading_only', const [_milk]), kAllergenIncompleteSpeech);
    });

    test('empty profile: only the found allergens + check the label', () {
      final s = say('tr_milk_hazelnut', const []);

      expect(s, contains('süt'));
      expect(s, contains('etiketi kontrol edin'));
    });

    test('banned words never appear in any output', () {
      final banned = RegExp('guvenli|icermiyor|alerjen yok');
      final outputs = <String>[
        kAllergenNoMatchCompleteSpeech,
        kAllergenIncompleteSpeech,
        kAllergenNoProfileSpeech,
      ];
      final files = Directory('test/fixtures/ocr')
          .listSync()
          .whereType<File>()
          .map(
            (f) => f.path.split(RegExp(r'[\\/]')).last.replaceAll('.txt', ''),
          );

      for (final f in files) {
        for (final profile in [
          const <String>[],
          ...kAllergenRoots.keys.map((k) => [k]),
          kAllergenRoots.keys.toList(),
        ]) {
          outputs.add(say(f, profile));
        }
      }

      for (final o in outputs) {
        expect(banned.hasMatch(foldTurkish(o)), isFalse, reason: o);
      }
    });
  });

  test(
    'every allergen has a short spoken label, no longer than the long one',
    () {
      expect(kAllergenSpokenLabelsTr.keys, kAllergenLabelsTr.keys);

      for (final tag in kAllergenLabelsTr.keys) {
        final short = allergenSpokenLabelTr(tag);

        expect(short, isNotEmpty);
        expect(short, isNot(contains('(')), reason: tag);
        expect(short.length, lessThanOrEqualTo(allergenLabelTr(tag).length));
      }
    },
  );
}
