import 'package:discourse_native/src/models/json.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('regression: table excerpts separate header and body cells', () {
    expect(
      jsonHtmlText(
        '<table><thead><tr><th>Name</th><th>Value</th></tr></thead>'
        '<tbody><tr><td>alpha</td><td>beta</td></tr></tbody></table>',
      ),
      'Name Value alpha beta',
    );
  });

  test('plain excerpts decode inline markup and keep line boundaries', () {
    expect(
      jsonHtmlText('<p>Hello<br><b>world</b> &amp; you</p><p>Again</p>'),
      'Hello world & you Again',
    );
    expect(jsonHtmlText('<b>hel</b><i>lo</i>'), 'hello');
  });

  group('JSON integers', () {
    test('converts counts and defaults invalid values consistently', () {
      for (final (source, expected) in const <(Object?, int?)>[
        (7, 7),
        (7.9, 7),
        ('7', 7),
        ('not a number', null),
        (null, null),
        (true, null),
        (<String, dynamic>{}, null),
        (double.nan, null),
        (double.infinity, null),
        (double.negativeInfinity, null),
      ]) {
        expect(jsonInt(source), expected ?? 0, reason: '$source');
        expect(jsonIntOrNull(source), expected, reason: '$source');
      }
    });

    test('bounds numeric text before both integer conversions', () {
      for (final (source, expected) in const [
        ('-9223372036854775808', -9223372036854775808),
        ('9223372036854775807', 9223372036854775807),
      ]) {
        expect(jsonInt(source), expected, reason: source);
        expect(jsonIntOrNull(source), expected, reason: source);
      }

      for (final size in [maximumJsonIntegerCodeUnits + 1, 200000]) {
        final source = List.filled(size, '9').join();
        expect(jsonInt(source), 0, reason: '$size code units');
        expect(jsonIntOrNull(source), isNull, reason: '$size code units');
      }
    });
  });

  group('JSON shapes', () {
    test('reads strings without coercing other values', () {
      expect(jsonString('  text  '), '  text  ');
      expect(jsonString(7), '');
      expect(jsonString(null, fallback: 'fallback'), 'fallback');
    });

    test('defaults wrong collection shapes and skips malformed entries', () {
      expect(jsonObject(null), isEmpty);
      expect(jsonObject(const {'id': 1}), {'id': 1});
      expect(jsonArray('not a list'), isEmpty);
      expect(
        jsonObjects(const [
          {'id': 1},
          'not an object',
          {'id': 2},
        ]).map((entry) => entry['id']),
        [1, 2],
      );
    });
  });

  group('jsonObjectFields', () {
    test('copies string-keyed maps whatever their static key type', () {
      expect(jsonObjectFields(const {'id': 1}), {'id': 1});
      expect(jsonObjectFields(<Object?, Object?>{'id': 1}), {'id': 1});
      expect(jsonObjectFields(const <String, Object?>{}), isEmpty);
    });

    test('answers null for a non-object or a non-string key', () {
      expect(jsonObjectFields(null), isNull);
      expect(jsonObjectFields('{}'), isNull);
      expect(jsonObjectFields(const [1]), isNull);
      expect(jsonObjectFields(<Object?, Object?>{1: 'one'}), isNull);
      expect(jsonObjectFields(<Object?, Object?>{'a': 1, 2: 'two'}), isNull);
    });
  });

  group('jsonText', () {
    test('trims what is there', () {
      expect(jsonText('  sam  '), 'sam');
    });

    test('answers null for what is not worth keeping', () {
      expect(jsonText(null), isNull);
      expect(jsonText(''), isNull);
      expect(jsonText('   '), isNull);
      expect(jsonText(7), isNull);
    });
  });

  group('jsonHtmlText', () {
    // PostItemExcerpt's `keep_emoji_images: true` markup, as core writes it.
    const heart =
        '<img src="/images/emoji/twitter/heart.png?v=12" title=":heart:" '
        'class="emoji" alt=":heart:" loading="lazy" width="20" height="20">';

    test('keeps emoji shortcodes and omits other images from excerpts', () {
      for (final (source, expected) in [
        ('<p>Great work $heart team</p>', 'Great work :heart: team'),
        ('<p>$heart$heart</p>', ':heart::heart:'),
        (
          '<p><img src="/images/emoji/twitter/+1.png?v=12" title=":+1:" '
              'class="emoji only-emoji" alt=":+1:"></p>',
          ':+1:',
        ),
        (
          '<p>Go <img src="/uploads/parrot.gif" title=":parrot:" '
              'class="emoji emoji-custom"></p>',
          'Go :parrot:',
        ),
        ('<p><img src="e.png" class="emoji"></p>', null),
        ('<p>See <img src="/uploads/chart.png" alt="chart"></p>', 'See'),
      ]) {
        expect(jsonHtmlText(source), expected, reason: source);
      }
    });

    test('answers null for what has no text', () {
      expect(jsonHtmlText(null), isNull);
      expect(jsonHtmlText(7), isNull);
      expect(jsonHtmlText('<p> </p>'), isNull);
    });
  });

  group('jsonDate', () {
    test('parses what Discourse sends', () {
      expect(
        jsonDate('2026-08-07T09:30:00.000Z'),
        DateTime.parse('2026-08-07T09:30:00.000Z'),
      );
    });

    test('answers null for what is not a date', () {
      expect(jsonDate(null), isNull);
      expect(jsonDate('someday'), isNull);
      expect(jsonDate(7), isNull);
    });

    test('bounds timestamp text before parsing', () {
      const legal = '2026-08-07T09:30:00.123456+02:00';
      expect(jsonDate(legal), DateTime.parse(legal));
      expect(
        jsonDate(List.filled(maximumJsonDateCodeUnits + 1, '2').join()),
        isNull,
      );
      expect(jsonDate(List.filled(200000, '2').join()), isNull);
    });
  });

  group('jsonTitle', () {
    test('plain text wins over normal and oversized fancy fallbacks', () {
      expect(jsonTitle('A topic', 'A&nbsp;topic'), 'A topic');
      final oversized = List.filled(
        maximumFancyTitleSourceCodeUnits * 10,
        '<',
      ).join();

      expect(jsonTitle('A topic', oversized), 'A topic');
    });

    test('unescapes the fancy one when it is all there is', () {
      expect(
        jsonTitle(null, '&ldquo;quoted&rdquo; &amp; more'),
        '\u201cquoted\u201d & more',
      );
    });

    test('falls past a blank plain one', () {
      expect(jsonTitle('', '&amp;'), '&');
    });

    test('prefers the fancy one when core flags it as a translation', () {
      expect(
        jsonTitle('Original &', 'Traduit &amp; clair', localized: true),
        'Traduit & clair',
      );
      expect(
        jsonLocalizedTitle('Traduit &amp; clair', true),
        'Traduit & clair',
      );
      expect(jsonTitle('Original', 'Original', localized: false), 'Original');
      expect(jsonLocalizedTitle('Original', false), isNull);
      expect(jsonLocalizedTitle('Original', 'true'), isNull);
    });

    test('a flagged translation with no text leaves the plain one', () {
      expect(jsonTitle('Original', '<b> </b>', localized: true), 'Original');
      expect(jsonLocalizedTitle(null, true), isNull);
      expect(jsonLocalizedTitle('', true), isNull);
    });

    test('accepts the largest legal escaped title intact', () {
      final escaped = List.filled(255, '&quot;').join();
      expect(escaped, hasLength(maximumFancyTitleSourceCodeUnits));

      expect(jsonTitle(null, escaped), List.filled(255, '"').join());
    });

    test('bounds nonconforming fancy markup before parsing', () {
      final retained = List.filled(
        maximumFancyTitleSourceCodeUnits,
        'a',
      ).join();

      expect(jsonTitle(null, '$retained<strong>discarded</strong>'), retained);
    });

    test('does not split a surrogate pair at the fancy-title cutoff', () {
      final retained = List.filled(
        maximumFancyTitleSourceCodeUnits - 1,
        'a',
      ).join();

      expect(jsonTitle(null, '$retained😀discarded'), retained);
    });

    test('answers empty when the site sent neither', () {
      expect(jsonTitle(null, null), '');
      expect(jsonTitle('', ''), '');
    });
  });

  group('categoryColorValueOrNull', () {
    test('reads every shape a category color is saved or sent in', () {
      expect(categoryColorValueOrNull('0088CC'), 0xFF0088CC);
      expect(categoryColorValueOrNull('#0088CC'), 0xFF0088CC);
      expect(categoryColorValueOrNull('abc'), 0xFFAABBCC);
      expect(categoryColorValueOrNull(' #abc '), 0xFFAABBCC);
    });

    test('answers null where categoryColorValue answers default gray', () {
      for (final unrecognized in ['', 'nope', 'abcd', '0088CCFF', 'ggg']) {
        expect(categoryColorValueOrNull(unrecognized), isNull);
        expect(categoryColorValue(unrecognized), 0xFF888888);
      }
    });
  });
}
