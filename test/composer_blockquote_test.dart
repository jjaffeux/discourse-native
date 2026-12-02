import 'package:discourse_native/src/shell/composer/components/blockquote.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _value(String source) {
  final caret = source.indexOf('|');
  return TextEditingValue(
    text: source.replaceFirst('|', ''),
    selection: TextSelection.collapsed(offset: caret),
  );
}

void main() {
  test('regression nov8: comments retain literal quote-looking source', () {
    const source = '<!--\n> literal\n-->\n> actual';
    final prefixes = composerBlockquotePrefixes(source);
    expect(prefixes.map((range) => range.start), [
      source.lastIndexOf('> actual'),
    ]);
    final value = _value('<!--\n|> literal\n-->');
    expect(composerBlockquoteArrowOffset(value, forward: true), isNull);
  });

  late ComposerBlockquoteInputFormatter formatter;
  var shift = false;
  setUp(() {
    shift = false;
    formatter = ComposerBlockquoteInputFormatter(isShiftPressed: () => shift);
  });

  TextEditingValue enter(TextEditingValue value) => formatter.formatEditUpdate(
    value,
    TextEditingValue(
      text: value.text.replaceRange(
        value.selection.start,
        value.selection.end,
        '\n',
      ),
      selection: TextSelection.collapsed(offset: value.selection.start + 1),
    ),
  );

  TextEditingValue backspace(TextEditingValue value) =>
      formatter.formatEditUpdate(
        value,
        TextEditingValue(
          text: value.text.replaceRange(
            value.selection.start - 1,
            value.selection.start,
            '',
          ),
          selection: TextSelection.collapsed(offset: value.selection.start - 1),
        ),
      );

  group('quote arrow navigation', () {
    test('moves left across each quote boundary', () {
      for (final (before, after) in [
        ('> words\n> |', '> words|\n> '),
        ('> words\n> |next', '> words|\n> next'),
        ('> words\n> > |', '> words|\n> > '),
        ('> words\n> \n> |', '> words\n> |\n> '),
        ('Before\n> |words', 'Before|\n> words'),
        ('> |words', '> |words'),
        ('>| words', '> |words'),
        ('> words\n|> next', '> words|\n> next'),
        ('> words\n>| next', '> words|\n> next'),
        ('>words\n>|next', '>words|\n>next'),
        ('>|words', '>|words'),
      ]) {
        expect(
          composerBlockquoteArrowOffset(_value(before), forward: false),
          _value(after).selection.extentOffset,
          reason: before,
        );
      }
    });

    test('moves right across each quote boundary', () {
      for (final (before, after) in [
        ('> words|\n> ', '> words\n> |'),
        ('> words|\n> next', '> words\n> |next'),
        ('> words|\n> > nested', '> words\n> > |nested'),
        ('> words\n> |\n> ', '> words\n> \n> |'),
        ('Before|\n> words', 'Before\n> |words'),
        ('|> words', '> |words'),
        ('>| words', '> |words'),
        ('>words|\n>next', '>words\n>|next'),
        ('|>words', '>|words'),
      ]) {
        expect(
          composerBlockquoteArrowOffset(_value(before), forward: true),
          _value(after).selection.extentOffset,
          reason: before,
        );
      }
    });

    test('keeps native movement in text and literal code', () {
      for (final source in [
        '> wo|rds',
        'plain|',
        'x > |',
        '\\> |',
        '    > |',
        '```\n> |\n```',
        '~~~\n> |',
      ]) {
        for (final forward in [false, true]) {
          expect(
            composerBlockquoteArrowOffset(_value(source), forward: forward),
            isNull,
          );
        }
      }
      for (final source in ['> |words', '> words\n> |']) {
        expect(
          composerBlockquoteArrowOffset(_value(source), forward: true),
          isNull,
        );
      }
    });

    test('leaves selections and composition to native editing', () {
      for (final value in [
        _value('> words\n> |').copyWith(
          selection: const TextSelection(baseOffset: 7, extentOffset: 10),
        ),
        _value(
          '> words\n> |',
        ).copyWith(composing: const TextRange(start: 9, end: 10)),
        _value(
          '> words\n> |',
        ).copyWith(selection: const TextSelection.collapsed(offset: -1)),
      ]) {
        for (final forward in [false, true]) {
          expect(
            composerBlockquoteArrowOffset(value, forward: forward),
            isNull,
          );
        }
      }
    });
  });

  group('quote line-start selection', () {
    test('adjusts line starts across quoted and ordinary text', () {
      for (final (before, proposed, expected) in [
        ('> words\n> next|', '> words\n|> next', '> words\n> |next'),
        ('> words\n> |', '> words\n|> ', '> words\n> |'),
        ('> words|', '|> words', '> |words'),
        ('  > > words|', '|  > > words', '  > > |words'),
        ('>words|', '|>words', '>|words'),
        ('>words\n>next|', '>words\n|>next', '>words\n>|next'),
        ('> one two three|', '> one |two three', '> one |two three'),
        ('Before\nPlain|', 'Before\n|Plain', 'Before\n|Plain'),
        (
          '```\n> literal|\n```',
          '```\n|> literal\n```',
          '```\n|> literal\n```',
        ),
      ]) {
        expect(
          composerBlockquoteLineStartSelection(
            _value(before),
            _value(proposed),
          ),
          _value(expected).selection,
          reason: before,
        );
      }
    });

    test('adjusts changed endpoints without moving existing anchors', () {
      for (final (oldBase, oldExtent, newBase, newExtent, base, extent) in [
        (14, 14, 14, 8, 14, 10),
        (11, 14, 8, 14, 10, 14),
        (14, 11, 14, 8, 14, 10),
        (0, 14, 0, 14, 0, 14),
        (0, 14, 0, 8, 0, 10),
      ]) {
        final before = _value('> words\n> next|').copyWith(
          selection: TextSelection(
            baseOffset: oldBase,
            extentOffset: oldExtent,
          ),
        );
        final after = before.copyWith(
          selection: TextSelection(
            baseOffset: newBase,
            extentOffset: newExtent,
            isDirectional: true,
          ),
        );
        expect(
          composerBlockquoteLineStartSelection(before, after),
          TextSelection(
            baseOffset: base,
            extentOffset: extent,
            isDirectional: true,
          ),
        );
      }
    });

    test('leaves composition and source edits unchanged', () {
      final after = _value('> words\n|> next');
      for (final before in [
        _value(
          '> words\n> next|',
        ).copyWith(composing: const TextRange(start: 10, end: 14)),
        _value('> old text|'),
      ]) {
        expect(
          composerBlockquoteLineStartSelection(before, after),
          after.selection,
        );
      }
    });
  });

  group('quote Backspace', () {
    test('handles Backspace across quote and literal boundaries', () {
      for (final (before, after) in [
        ('> words\n> |', '> words|'),
        ('> words\n> |continued', '> words|continued'),
        ('> words\n> |\nAfter', '> words|\nAfter'),
        ('> words\n> \n> |', '> words\n> |'),
        ('> > nested\n> > |', '> > nested|'),
        ('>> nested\n>> |', '>> nested|'),
        ('>words\n>|continued', '>words|continued'),
        ('>words\n> |', '>words|'),
        ('  >>|words', '|words'),
        ('>|words', '|words'),
        ('  > words\n  > |', '  > words|'),
        ('> words\n>\t|', '> words|'),
        ('> |', '|'),
        ('> |words', '|words'),
        ('Before\n> |words', 'Before\n|words'),
        ('> words\n\n> |', '> words\n\n|'),
        ('> words\n|', '> words|'),
        ('> words\n>  |', '> words\n> |'),
        ('> words|', '> word|'),
        ('x > |', 'x >|'),
        ('\\> |', '\\>|'),
        ('    > |', '    >|'),
        ('```\n> |\n```', '```\n>|\n```'),
        ('~~~\n> |', '~~~\n>|'),
      ]) {
        expect(backspace(_value(before)), _value(after), reason: before);
      }
    });

    test('removes repeated soft breaks one at a time and resumes typing', () {
      shift = true;
      var value = enter(enter(_value('> words|')));
      value = backspace(value);
      expect(value, _value('> words\n> |'));
      value = backspace(value);
      expect(value, _value('> words|'));
      value = formatter.formatEditUpdate(value, _value('> words!|'));
      expect(value, _value('> words!|'));

      shift = false;
      final first = enter(value);
      expect(first, _value('> words!\n> |'));
      expect(enter(first), _value('> words!\n|'));
    });

    test('does not rewrite a selection deletion or active composition', () {
      for (final oldValue in [
        _value('> words\n> |').copyWith(
          selection: const TextSelection(baseOffset: 9, extentOffset: 10),
        ),
        _value(
          '> words\n> |',
        ).copyWith(composing: const TextRange(start: 9, end: 10)),
      ]) {
        final proposed = _value('> words\n>|');
        expect(formatter.formatEditUpdate(oldValue, proposed), proposed);
      }
    });
  });

  group('quote continuation', () {
    test('continues a quote only at its active boundary', () {
      for (final (before, after) in [
        ('> words|', '> words\n> |'),
        ('>words|', '>words\n> |'),
        ('>one|two', '>one\n> |two'),
        ('>>nested|', '>>nested\n>> |'),
        ('  > >nested|', '  > >nested\n  > > |'),
        ('Before\n> words|', 'Before\n> words\n> |'),
        ('> one |two', '> one \n> |two'),
        ('> > nested|', '> > nested\n> > |'),
        ('> words\n> |', '> words\n> \n> |'),
        ('> |\nAfter', '> \n> |\nAfter'),
        ('>  | ', '>  \n> | '),
        ('plain|', 'plain\n|'),
        ('x > words|', 'x > words\n|'),
        ('\\> escaped|', '\\> escaped\n|'),
        ('    > code|', '    > code\n|'),
        ('```\n> code|\n```', '```\n> code\n|\n```'),
        ('~~~\n> code|', '~~~\n> code\n|'),
      ]) {
        expect(enter(_value(before)), _value(after), reason: before);
      }
    });

    test('exits only after two consecutive plain Enters', () {
      final first = enter(_value('> words|'));
      expect(first, _value('> words\n> |'));
      expect(enter(first), _value('> words\n|'));
    });

    test('continues and exits a quote without a space after its marker', () {
      final first = enter(_value('>words|'));
      expect(first, _value('>words\n> |'));
      expect(enter(first), _value('>words\n|'));
    });

    test('Shift+Enter always continues, including on empty quote lines', () {
      shift = true;
      var value = _value('> words|');
      for (var count = 1; count <= 4; count++) {
        value = enter(value);
        expect(value, _value('> words${'\n> ' * count}|'));
      }

      shift = false;
      final first = enter(value);
      expect(first, _value('> words${'\n> ' * 5}|'));
      expect(enter(first), _value('> words${'\n> ' * 4}\n|'));
    });

    test('Shift+Enter interrupts a pending double Enter', () {
      var value = enter(_value('> words|'));
      shift = true;
      value = enter(value);
      expect(value, _value('> words\n> \n> |'));
      shift = false;
      value = enter(value);
      expect(value, _value('> words\n> \n> \n> |'));
      expect(enter(value), _value('> words\n> \n> \n|'));
    });

    test('moving the caret away and back interrupts consecutive Enters', () {
      final first = enter(_value('> words|'));
      formatter.observeValue(
        first.copyWith(selection: const TextSelection.collapsed(offset: 2)),
      );
      formatter.observeValue(first);
      expect(enter(first), _value('> words\n> \n> |'));
    });

    test('typing and deleting interrupts consecutive Enters', () {
      final first = enter(_value('> words|'));
      final typed = formatter.formatEditUpdate(first, _value('> words\n> x|'));
      final deleted = formatter.formatEditUpdate(typed, first);
      expect(enter(deleted), _value('> words\n> \n> |'));
    });

    test('replacing selected quote text with a line break stays inside', () {
      shift = true;
      expect(
        enter(
          const TextEditingValue(
            text: '> words',
            selection: TextSelection(baseOffset: 2, extentOffset: 7),
          ),
        ),
        _value('> \n> |'),
      );
    });

    test('leaves paste, deletion and IME unchanged', () {
      for (final (oldValue, proposed) in [
        (_value('> words|'), _value('> words\npasted\n|')),
        (_value('> word|'), _value('> wor|')),
        (
          _value('> words|'),
          const TextEditingValue(
            text: '> words\n',
            selection: TextSelection.collapsed(offset: 8),
            composing: TextRange(start: 2, end: 8),
          ),
        ),
      ]) {
        expect(formatter.formatEditUpdate(oldValue, proposed), proposed);
      }
    });
  });
}
