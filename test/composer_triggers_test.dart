import 'package:discourse_native/src/shell/composer/triggers.dart';
import 'package:flutter/widgets.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';

TextEditingValue typed(String annotated) {
  final caret = annotated.indexOf('|');
  final text = annotated.replaceFirst('|', '');
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: caret),
  );
}

String triggerIn(String annotated) {
  final trigger = composerTriggerAt(typed(annotated));
  return trigger == null ? '-' : '${trigger.kind.sigil}${trigger.query}';
}

void main() {
  test('trigger kinds retain their ASCII punctuation grammar', () {
    for (final kind in ComposerTriggerKind.values) {
      for (final character in ['a', 'Z', '0', '_', '-']) {
        expect(kind.accepts(character), isTrue, reason: '$kind $character');
      }
      for (final character in ['/', ' ']) {
        expect(kind.accepts(character), isFalse, reason: '$kind $character');
      }
    }

    expect(ComposerTriggerKind.mention.accepts('.'), isTrue);
    expect(ComposerTriggerKind.mention.accepts(':'), isFalse);
    expect(ComposerTriggerKind.mention.accepts('+'), isFalse);
    expect(ComposerTriggerKind.hashtag.accepts('.'), isTrue);
    expect(ComposerTriggerKind.hashtag.accepts(':'), isTrue);
    expect(ComposerTriggerKind.hashtag.accepts('+'), isFalse);
    expect(ComposerTriggerKind.emoji.accepts('+'), isTrue);
    expect(ComposerTriggerKind.emoji.accepts('.'), isFalse);
    expect(ComposerTriggerKind.emoji.accepts(':'), isFalse);
  });

  test('all trigger kinds accept Unicode name characters', () {
    for (final character in ['é', '中', '𐐀', '\u0301', '٢']) {
      expect(ComposerTriggerKind.mention.accepts(character), isTrue);
      expect(ComposerTriggerKind.hashtag.accepts(character), isTrue);
      expect(ComposerTriggerKind.emoji.accepts(character), isTrue);
    }
    for (final kind in ComposerTriggerKind.values) {
      expect(kind.accepts('🧵'), isFalse);
    }
  });

  group('composerTriggerAt', () {
    test('Unicode emoji completion preserves UTF-16 source ranges', () {
      final value = typed('🧵 (:côte_d_| after');
      final found = composerTriggerAt(value);
      expect(found, isNotNull);
      final trigger = found!;
      expect(trigger.kind, ComposerTriggerKind.emoji);
      expect(trigger.query, 'côte_d_');
      expect(trigger.start, '🧵 ('.length);
      expect(trigger.end, '🧵 (:côte_d_'.length);
      final completed = applyComposerCompletion(
        value,
        trigger,
        'côte_d_ivoire',
      );
      expect(completed.text, '🧵 (:côte_d_ivoire: after');
      expect(completed.selection.baseOffset, '🧵 (:côte_d_ivoire: '.length);
      for (final text in ['word:tür|', ':türkiye:|', ':tür|kiye', ':tür/ki|']) {
        expect(triggerIn(text), '-', reason: text);
      }
    });

    test('opens once enough has been typed', () {
      expect(triggerIn('hey @s|'), '@s');
      expect(triggerIn('hey @sam|'), '@sam');
      expect(triggerIn('a :sm|'), ':sm');
    });

    test('opens on accented, non-Latin and combining name characters', () {
      for (final name in ['josé', '中文', 'jose\u0301', '𐐀name', '٢']) {
        expect(triggerIn('hello @$name|'), '@$name');
        expect(triggerIn('see #$name|'), '#$name');
        expect(triggerIn('a :$name|'), ':$name');
      }
      expect(triggerIn('see #父:子|'), '#父:子');
      expect(triggerIn('see #café::tag|'), '#café::tag');
    });

    test('Unicode words retain punctuation and caret boundaries', () {
      for (final value in [
        'é@josé|',
        '中#文|',
        'hello @jos|é',
        'hello @jo|se\u0301',
        'see #父|子',
        'see #café/extra|',
        'hello @🧵|',
      ]) {
        expect(triggerIn(value), '-', reason: value);
      }
      expect(triggerIn('(@josé|'), '@josé');
    });

    test('keeps UTF-16 offsets without splitting supplementary characters', () {
      final value = typed('🧵 hello @𐐀name|');
      final trigger = composerTriggerAt(value)!;
      expect(trigger.start, '🧵 hello '.length);
      expect(trigger.end, value.text.length);
      expect(trigger.query, '𐐀name');
      final completed = applyComposerCompletion(value, trigger, '𐐀reader');
      expect(completed.text, '🧵 hello @𐐀reader ');
      expect(completed.selection.baseOffset, completed.text.length);
      // A selection offset is in UTF-16 units and can be placed inside a pair.
      expect(triggerIn('@\uD801|\uDC00'), '-');
      expect(triggerIn('@a|𐐀'), '-');
    });

    test('mentions count scalars while other query bounds stay unchanged', () {
      final maximum = ComposerTriggerKind.mention.maximum;
      expect(triggerIn('@${'é' * maximum}|'), '@${'é' * maximum}');
      expect(triggerIn('@${'é' * (maximum + 1)}|'), '-');
      expect(triggerIn('@${'ب\u0650' * 16}|'), '@${'ب\u0650' * 16}');
      expect(triggerIn('@${'𐐀' * maximum}|'), '@${'𐐀' * maximum}');
      expect(triggerIn('@${'𐐀' * (maximum + 1)}|'), '-');
      expect(
        triggerIn('@${'a\u0301' * (maximum ~/ 2)}|'),
        '@${'a\u0301' * (maximum ~/ 2)}',
      );
      expect(triggerIn('@${'a\u0301' * (maximum ~/ 2 + 1)}|'), '-');
      final hashtagMaximum = ComposerTriggerKind.hashtag.maximum;
      expect(
        triggerIn('#${'中' * hashtagMaximum}|'),
        '#${'中' * hashtagMaximum}',
      );
      expect(triggerIn('#${'中' * (hashtagMaximum + 1)}|'), '-');
      expect(triggerIn('#${'𐐀' * (hashtagMaximum ~/ 2 + 1)}|'), '-');
      expect(triggerIn('#${'𐐀' * runMaximum}|'), '-');
      expect(triggerIn('@${'𐐀' * runMaximum}|'), '-');
    });

    test('emoji completion respects shortcode and caret boundaries', () {
      for (final (source, expected) in const [
        (':|', '-'),
        (':h|', ':h'),
        ('Note:|', '-'),
        ('Note: |', '-'),
        ('a :s|', ':s'),
        ('a :smile|: and', '-'),
        ('a :smile| and', ':smile'),
        ('a :sm|', ':sm'),
        ('a :smile:|', '-'),
        ('a :smile: |', '-'),
        ('a :smile::sm|', '-'),
        ('at 10:30|', '-'),
        ('https://a.b|', '-'),
      ]) {
        expect(triggerIn(source), expected, reason: source);
      }
    });

    test(
      'mention completion respects sigils, punctuation and caret boundaries',
      () {
        for (final (source, expected) in const [
          ('@|', '@'),
          ('hello @|', '@'),
          ('@j|', '@j'),
          ('joffrey@example|', '-'),
          ('write to me@discourse|', '-'),
          ('(@sa|', '@sa'),
          ('"@sa|', '@sa'),
          ('hey @s|am and', '-'),
          ('hey @sam| and', '@sam'),
          ('hey @sam |', '-'),
          ('hey @sam there|', '-'),
        ]) {
          expect(triggerIn(source), expected, reason: source);
        }
      },
    );

    test('a sigil written as code opens no completion', () {
      for (final annotated in [
        '```\n@sam|\n```',
        '```ruby\nputs :sym|\n```',
        '```c\n#include|\n```',
        '~~~\nstill typing @sa|',
        'run `@sam|` first',
        'run `:smile|` first',
      ]) {
        expect(triggerIn(annotated), '-', reason: annotated);
      }
    });

    test('autocomplete stays closed inside comments and BBCode code', () {
      for (final annotated in [
        '<!-- @sam| -->',
        '<!--\n#topic|\n-->',
        '[code]\n:smile|\n[/code]',
      ]) {
        expect(triggerIn(annotated), '-', reason: annotated);
      }
      expect(triggerIn('<!-- ` --> @sam|'), '@sam');
    });

    test('a sigil written beside code still opens', () {
      expect(triggerIn('`code` @sam|'), '@sam');
      expect(triggerIn('```\ncode\n```\n@sam|'), '@sam');
      expect(triggerIn('an open ` tick @sam|'), '@sam');
    });

    test('ignores a selection, which is not somebody typing', () {
      const value = TextEditingValue(
        text: 'hey @sam',
        selection: TextSelection(baseOffset: 4, extentOffset: 8),
      );
      expect(composerTriggerAt(value), isNull);
    });

    test('gives up on a run no username could be', () {
      final max = ComposerTriggerKind.mention.maximum;
      expect(triggerIn('@${'x' * (max + 1)}|'), '-');
      expect(triggerIn('@${'x' * max}|'), '@${'x' * max}');
    });

    test(
      'hashtag completion preserves qualified references and boundaries',
      () {
        for (final (source, expected) in const [
          ('see #|', '-'),
          ('see #r|', '#r'),
          ('see #random|', '#random'),
          ('see #parent:|', '#parent:'),
          ('see #parent:ch|', '#parent:ch'),
          ('see #name::tag|', '#name::tag'),
          ('see #a:b:c|', '#a:b:c'),
          ('see #parent|:child', '-'),
          ('see #name|::tag', '-'),
          ('see #parent:child|', '#parent:child'),
          ('a#b|', '-'),
          ('##foo|', '-'),
          ('see /c/x#y|', '-'),
          ('(#su|', '#su'),
        ]) {
          expect(triggerIn(source), expected, reason: source);
        }
      },
    );

    test('gives up on a run no hashtag could be', () {
      final max = ComposerTriggerKind.hashtag.maximum;
      expect(triggerIn('#${'x' * (max + 1)}|'), '-');
      expect(triggerIn('#${'x' * max}|'), '#${'x' * max}');
    });

    test('reports the range a completion would replace', () {
      final trigger = composerTriggerAt(typed('hey @sam|'))!;
      expect(trigger.start, 4);
      expect(trigger.end, 8);
      expect(trigger.kind, ComposerTriggerKind.mention);
    });
  });

  group('applyComposerCompletion', () {
    String accept(String annotated, String replacement) {
      final value = typed(annotated);
      final result = applyComposerCompletion(
        value,
        composerTriggerAt(value)!,
        replacement,
      );
      return result.text.replaceRange(
        result.selection.baseOffset,
        result.selection.baseOffset,
        '|',
      );
    }

    test('writes the whole thing, sigils and all', () {
      expect(accept('hey @sa|', 'sam'), 'hey @sam |');
      expect(accept('a :sm|', 'smile'), 'a :smile: |');
      expect(accept('see #ra|', 'random'), 'see #random |');
    });

    test('writes the ref a hashtag was offered under, not its slug', () {
      expect(accept('see #ra|', 'random::tag'), 'see #random::tag |');
      expect(accept('see #ch|', 'parent:child'), 'see #parent:child |');
    });

    test('what it writes for a hashtag no longer triggers either', () {
      final value = typed('see #ra|');
      final done = applyComposerCompletion(
        value,
        composerTriggerAt(value)!,
        'random::tag',
      );
      expect(composerTriggerAt(done), isNull);
    });

    test('leaves the caret past the space, ready to keep typing', () {
      expect(accept('@sa|', 'sam'), '@sam |');
    });

    test('does not add a second space to one already there', () {
      expect(accept('hey @sa| there', 'sam'), 'hey @sam |there');
    });

    test('what it writes no longer triggers', () {
      final value = typed('a :sm|');
      final done = applyComposerCompletion(
        value,
        composerTriggerAt(value)!,
        'smile',
      );
      expect(composerTriggerAt(done), isNull);
    });
  });
}
