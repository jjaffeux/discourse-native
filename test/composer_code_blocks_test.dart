import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/shell/composer/components/code.dart';
import 'package:discourse_native/src/shell/composer/components/code_editor.dart';
import 'package:discourse_native/src/shell/composer/components/code_source.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/projected_component_input.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highlight/languages/all.dart' show allLanguages;

import 'support/fakes.dart';

const _target = ReplyComposerTarget(
  privateMessageTopic: false,
  siteUrl: 'https://example.test',
  topicId: 1,
  slug: 'topic',
  topicTitle: 'Topic',
);

Finder get _codeInput => find.descendant(
  of: find.byType(DCodeEditor),
  matching: find.byType(EditableText),
);

Future<void> _backspace(
  WidgetTester tester, {
  required bool softwareKeyboard,
}) async {
  if (softwareKeyboard) {
    final value = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
    final selection = value.selection;
    final start = selection.isCollapsed ? selection.start - 1 : selection.start;
    expect(start, isNonNegative);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(start, selection.end, ''),
        selection: TextSelection.collapsed(offset: start),
      ),
    );
  } else {
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
  }
  await tester.pump();
}

Future<ComposerController> _pump(
  WidgetTester tester,
  String source, {
  double width = 700,
  double scale = 1,
  bool panel = false,
  ThemeData? theme,
}) async {
  final composer = ComposerController(_target);
  addTearDown(composer.dispose);
  composer.text.value = TextEditingValue(
    text: source,
    selection: TextSelection.collapsed(offset: source.length),
  );
  Widget content = ComposerEditor(
    composer: composer,
    hintText: 'Reply',
    textStyle: const TextStyle(fontSize: 16, height: 1.5),
    hintStyle: null,
  );
  if (panel) {
    final shell = ShellController(
      instanceStore: FakeInstanceStore(),
      api: FakeDiscourseApi(),
      authenticator: FakeAuthenticator(),
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
    );
    addTearDown(shell.dispose);
    await shell.load();
    content = ShellScope(
      controller: shell,
      child: ComposerPanel(composer: composer, height: 550),
    );
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.dark,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Center(
            child: SizedBox(width: width, height: 550, child: content),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return composer;
}

void main() {
  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'mobile code fills the composer width at scale $scale',
      (tester) async {
        await _pump(
          tester,
          'Before\n\n```text\n1\n```\n\nAfter',
          width: 390,
          scale: scale,
        );
        final editor = find.byType(ComposerEditor);
        final code = find.byType(ComposerCodeBlockEditor);
        final prose = find.byWidgetPredicate(
          (widget) =>
              widget is EditableText &&
              widget.controller is! DCodeEditingController,
        );
        final caretMargin =
            (tester.widget<EditableText>(prose).cursorWidth + 1) * scale;
        expect(tester.getTopLeft(code).dx, tester.getTopLeft(editor).dx);
        expect(
          tester.getBottomRight(editor).dx - tester.getBottomRight(code).dx,
          closeTo(caretMargin, .01),
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'mobile code language stays close to the source at $scale',
      (tester) async {
        await _pump(tester, '```text\ntest\n```', width: 390, scale: scale);
        final language = tester.getRect(find.text('Plain text'));
        final firstLine = tester.getRect(find.text('1'));
        expect(
          firstLine.top - language.bottom,
          inInclusiveRange(0, 20 * scale),
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      'mobile code range selection uses only the card border in ${theme.brightness.name}',
      (tester) async {
        const source = 'Before\n\n```text\n1\n```\n\nAfter';
        final composer = await _pump(tester, source, width: 390, theme: theme);
        composer.text.selection = const TextSelection.collapsed(offset: 0);
        composer.requestFocus();
        await tester.pump();
        final prose = find.byWidgetPredicate(
          (widget) =>
              widget is EditableText && widget.controller == composer.text,
        );
        final render = tester.state<EditableTextState>(prose).renderEditable;
        final normalSelectionColor = render.selectionColor;
        final block = parseComposerCodeBlocks(source).single;
        tester.testTextInput.updateEditingValue(
          composer.value.copyWith(
            selection: TextSelection(
              baseOffset: block.start,
              extentOffset: block.end,
            ),
          ),
        );
        await tester.pump();
        expect(render.selectionColor?.a, 0);
        final outline = find.byWidgetPredicate(
          (widget) =>
              widget is DItem &&
              widget.selected &&
              widget.selectionStyle == DItemSelectionStyle.outline,
        );
        final card = find.descendant(
          of: find.byType(ComposerCodeBlockEditor),
          matching: find.byType(DCard),
        );
        expect(tester.getRect(outline), tester.getRect(card));

        await tester.showKeyboard(_codeInput);
        final code = tester.state<EditableTextState>(_codeInput);
        code.widget.controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 1,
        );
        await tester.pump();
        expect(code.renderEditable.selectionColor?.a, greaterThan(0));

        composer.text.clearKeyboardPillSelection();
        composer.text.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 6,
        );
        composer.requestFocus();
        await tester.pump();
        expect(render.selectionColor, normalSelectionColor);
        expect(composer.raw, source);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  for (final before in [true, false]) {
    testWidgets(
      'Shift-arrow selects code from the ${before ? 'leading' : 'trailing'} boundary for deletion',
      (tester) async {
        const source = 'Before\n\n```dart\nprint(1);\n```\n\nAfter';
        final composer = await _pump(tester, source);
        final block = parseComposerCodeBlocks(source).single;
        composer.text.moveCaretBesideComponent(
          ComposerSyntaxInput(composer.text.syntaxBlocks.single),
          before: before,
        );
        composer.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(
          before ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          composer.text.selection,
          TextSelection(
            baseOffset: before ? block.start : block.end,
            extentOffset: before ? block.end : block.start,
          ),
        );
        expect(
          tester
              .widgetList<DItem>(find.byType(DItem))
              .where((item) => item.selected),
          hasLength(1),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(find.byType(DCodeEditor), findsNothing);
        expect(composer.raw, 'Before\n\n\n\nAfter');
        composer.history.undo();
        await tester.pump();
        expect(composer.raw, source);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'a native caret inside hidden code selects the block for deletion',
    (tester) async {
      const source = 'Before\n\n```dart\nprint(1);\n```\n\nAfter';
      final composer = await _pump(tester, source);
      final block = parseComposerCodeBlocks(source).single;
      composer.requestFocus();
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        composer.value.copyWith(
          selection: TextSelection.collapsed(offset: block.end - 1),
        ),
      );
      await tester.pump();
      expect(
        composer.text.selection,
        TextSelection(baseOffset: block.start, extentOffset: block.end),
      );
      expect(composer.text.keyboardSelectedProjection, isNotNull);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: source.replaceRange(block.start, block.end, ''),
          selection: TextSelection.collapsed(offset: block.start),
        ),
      );
      await tester.pump();
      expect(find.byType(DCodeEditor), findsNothing);
      expect(composer.raw, 'Before\n\n\n\nAfter');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets(
      'backspace removes the code block after a $kind selection',
      (tester) async {
        for (final suffix in [
          '',
          if (kind == PointerDeviceKind.mouse) '\n' else '\n\n',
          '\n\nAfter',
        ]) {
          const block = '```dart\nprint(1);\n```';
          final composer = await _pump(tester, '$block$suffix', width: 390);
          await tester.tap(_codeInput, kind: kind);
          await tester.pumpAndSettle();
          final rect = tester.getRect(find.byType(ComposerCodeBlockEditor));
          await tester.tapAt(
            Offset(rect.left + 2, rect.bottom + 16),
            kind: kind,
          );
          await tester.pumpAndSettle();
          expect(composer.focus.hasPrimaryFocus, isTrue);
          expect(
            composer.text.selection.extentOffset,
            greaterThanOrEqualTo(block.length),
          );
          for (
            var i = 0;
            i < 4 && find.byType(DCodeEditor).evaluate().isNotEmpty;
            i++
          ) {
            await _backspace(
              tester,
              softwareKeyboard: kind == PointerDeviceKind.touch,
            );
          }
          expect(find.byType(DCodeEditor), findsNothing);
          expect(
            composer.raw,
            suffix.trimRight(),
            reason: 'suffix length ${suffix.length}',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
      variant: TargetPlatformVariant.only(
        kind == PointerDeviceKind.mouse
            ? TargetPlatform.macOS
            : TargetPlatform.iOS,
      ),
    );
  }

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets(
      'clicking the code header selects the whole block for deletion ($kind)',
      (tester) async {
        const source = 'Before\n\n```dart\nprint(1);\n```\n\nAfter';
        final composer = await _pump(tester, source);
        composer.text.selection = const TextSelection.collapsed(offset: 0);
        await tester.tap(_codeInput, kind: kind);
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.byType(ComposerCodeBlockEditor));
        await tester.tapAt(Offset(rect.right - 16, rect.top + 16), kind: kind);
        await tester.pumpAndSettle();
        expect(composer.text.keyboardSelectedProjection, isNotNull);
        expect(composer.focus.hasPrimaryFocus, isTrue);
        final block = parseComposerCodeBlocks(source).single;
        expect(
          composer.text.selection,
          TextSelection(baseOffset: block.start, extentOffset: block.end),
        );
        await _backspace(
          tester,
          softwareKeyboard: kind == PointerDeviceKind.touch,
        );
        expect(find.byType(DCodeEditor), findsNothing);
        expect(composer.raw, 'Before\n\n\n\nAfter');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        kind == PointerDeviceKind.mouse
            ? TargetPlatform.macOS
            : TargetPlatform.iOS,
      ),
    );
  }

  test('closed fences preserve surrounding text, whitespace and CRLF', () {
    const source =
        'Before\r\n\r\n  ~~~~  ruby  \r\n  puts 1\r\n\r\n  ~~~~~ \r\nAfter';
    final block = parseComposerCodeBlocks(source).single;
    expect(block.start, 10);
    expect(block.body, '  puts 1\r\n');
    expect(block.language, 'ruby');
    expect(source.substring(block.start, block.end), block.source);
    expect(
      block.withLanguage('dart'),
      block.source.replaceFirst('ruby', 'dart'),
    );
    expect(
      block.withBody('  puts 2\n'),
      block.source.replaceFirst('puts 1', 'puts 2'),
    );
  });

  test('changing a fenced code language preserves its info attributes', () {
    const source =
        '  ```  ruby  linenos=true, caption=example  \r\n'
        'puts 1\r\n  ```';
    final block = parseComposerCodeBlocks(source).single;
    expect(block.withLanguage('dart'), source.replaceFirst('ruby', 'dart'));
    expect(block.language, 'ruby');
  });

  test('incomplete fences stay raw and inner shorter fences stay code', () {
    expect(parseComposerCodeBlocks('```dart\ntext'), isEmpty);
    expect(parseComposerCodeBlocks('```dart\ntext\n~~~'), isEmpty);
    expect(parseComposerCodeBlocks('    ```\ntext\n    ```'), isEmpty);
    expect(parseComposerCodeBlocks('> ```\n> text\n> ```'), isEmpty);
    final block = parseComposerCodeBlocks(
      '````md\n```dart\ntext\n```\n````',
    ).single;
    expect(block.body, '```dart\ntext\n```');
    expect(parseComposerCodeBlocks('```\n```').single.body, '');
  });

  test('pasted fences and empty bodies serialize without escaping code', () {
    for (final body in ['', '  indented\n\n', '```\ncode\n````', '~~~']) {
      final source = composerCodeMarkdown(body);
      expect(parseComposerCodeBlocks(source).single.body, body);
      final edited = parseComposerCodeBlocks(
        '```text\n```',
      ).single.withBody(body);
      expect(parseComposerCodeBlocks(edited).single.body, body);
    }
    final tilde = parseComposerCodeBlocks(
      '~~~ruby\na\n~~~',
    ).single.withBody('~~~\na\n~~~~');
    expect(tilde, startsWith('~~~~~ruby'));
    expect(parseComposerCodeBlocks(tilde).single.body, '~~~\na\n~~~~');
  });

  test('hidden code is atomic for partial deletion and replacement', () {
    const source = 'Before\n\n```text\nhello\n```\n\nAfter';
    final block = parseComposerCodeBlocks(source).single;
    final old = TextEditingValue(
      text: source,
      selection: TextSelection.collapsed(offset: block.end),
    );
    const formatter = ComposerCodeInputFormatter();
    final partial = old.copyWith(
      text: source.replaceFirst('```text', '``text'),
    );
    expect(formatter.formatEditUpdate(old, partial), old);
    final selected = old.copyWith(
      selection: TextSelection(
        baseOffset: block.start,
        extentOffset: block.end,
      ),
    );
    final deleted = TextEditingValue(
      text: source.replaceRange(block.start, block.end, ''),
      selection: TextSelection.collapsed(offset: block.start),
    );
    expect(formatter.formatEditUpdate(selected, deleted), deleted);
    final history = TextEditingValue(
      text: source.replaceFirst('hello', 'new'),
      selection: TextSelection.collapsed(offset: block.end - 2),
    );
    expect(formatter.formatEditUpdate(old, history), history);
  });

  for (final body in ['', '  first\r\nsecond']) {
    testWidgets(
      'Backspace at the start unwraps ${body.isEmpty ? 'empty' : 'multiline'} code',
      (tester) async {
        const before = '@\r\n\r\n';
        const after = '\r\n\r\nAfter';
        final source = '$before```text\r\n$body\r\n```$after';
        final composer = await _pump(tester, source, width: 390);
        final input = tester.getRect(_codeInput);
        await tester.tapAt(Offset(input.left + 1, input.top + 10));
        await tester.pumpAndSettle();
        final editor = tester.widget<DCodeEditor>(find.byType(DCodeEditor));
        expect(editor.focusNode!.hasPrimaryFocus, isTrue);
        expect(editor.controller.selection.start, 0);
        await _backspace(
          tester,
          softwareKeyboard: DControlStyle.isTouch(tester.element(_codeInput)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DCodeEditor), findsNothing);
        expect(composer.text.text, '$before$body$after');
        expect(composer.focus.hasPrimaryFocus, isTrue);
        expect(
          composer.text.selection,
          const TextSelection.collapsed(offset: before.length),
        );

        composer.history.undo();
        await tester.pumpAndSettle();
        expect(composer.text.text, source);
        expect(find.byType(DCodeEditor), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets('double Enter exits code into prose', (tester) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    await tester.tap(_codeInput);
    await tester.enterText(_codeInput, 'hello');
    await tester.pump();
    final input = tester.widget<EditableText>(_codeInput);
    for (final body in ['hello\n', 'hello\n\n']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: body,
          selection: TextSelection.collapsed(offset: body.length),
        ),
      );
      await tester.pump();
    }
    expect(input.focusNode.hasFocus, isFalse);
    expect(composer.focus.hasFocus, isTrue);
    expect(composer.value.text, '```text\nhello\n```\n');
    expect(composer.text.selection.extentOffset, composer.value.text.length);
    tester.testTextInput.updateEditingValue(
      composer.value.copyWith(
        text: '${composer.value.text}After',
        selection: TextSelection.collapsed(
          offset: composer.value.text.length + 5,
        ),
      ),
    );
    await tester.pump();
    expect(composer.raw, '```text\nhello\n```\nAfter');
    expect(tester.takeException(), isNull);
  });

  for (final body in ['hello', '  hello', 'if (true) {']) {
    testWidgets('hardware double Enter exits code after $body', (tester) async {
      final composer = await _pump(tester, composerCodeMarkdown(body));
      await tester.tap(_codeInput);
      await tester.enterText(_codeInput, body);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(composer.focus.hasFocus, isTrue);
      expect(parseComposerCodeBlocks(composer.raw).single.body, body);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Shift+Enter preserves code lines and restarts double Enter', (
    tester,
  ) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    await tester.tap(_codeInput);
    await tester.enterText(_codeInput, 'hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello\n\n',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    expect(parseComposerCodeBlocks(composer.raw).single.body, 'hello\n\n');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(composer.focus.hasFocus, isTrue);
    expect(parseComposerCodeBlocks(composer.raw).single.body, 'hello\n\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets('moving the code caret interrupts consecutive Enter', (
    tester,
  ) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    await tester.tap(_codeInput);
    await tester.enterText(_codeInput, 'hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    expect(parseComposerCodeBlocks(composer.raw).single.body, 'hello\n\n');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(composer.focus.hasFocus, isTrue);
    expect(parseComposerCodeBlocks(composer.raw).single.body, 'hello\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets('pasted trailing blank lines and middle Enters stay in code', (
    tester,
  ) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    await tester.tap(_codeInput);
    await tester.enterText(_codeInput, 'hello\n\n');
    await tester.pump();
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    await tester.enterText(_codeInput, 'hello\nworld');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello\nworld',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    expect(
      parseComposerCodeBlocks(composer.raw).single.body,
      'hello\n\n\nworld',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('composing a newline does not arm code exit', (tester) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    await tester.tap(_codeInput);
    await tester.enterText(_codeInput, 'hello');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello\n',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 5, end: 6),
      ),
    );
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello\n\n',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    expect(tester.widget<EditableText>(_codeInput).focusNode.hasFocus, isTrue);
    expect(parseComposerCodeBlocks(composer.raw).single.body, 'hello\n\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'editing code updates the draft and preserves focus and selection',
    (tester) async {
      final composer = await _pump(
        tester,
        'Before\n\n```dart\nprint(1);\n```\n\nAfter',
      );
      expect(find.byType(DCodeEditor), findsOneWidget);
      final input = tester.widget<EditableText>(_codeInput);
      expect(input.controller.text, 'print(1);');
      await tester.tap(_codeInput);
      await tester.enterText(_codeInput, '  print(2);\nprint(3);');
      await tester.pumpAndSettle();
      expect(
        composer.raw,
        'Before\n\n```dart\n  print(2);\nprint(3);\n```\n\nAfter',
      );
      expect(
        tester.widget<EditableText>(_codeInput).controller,
        same(input.controller),
      );
      expect(input.focusNode.hasFocus, isTrue);
      expect(
        input.controller.selection.extentOffset,
        input.controller.text.length,
      );
      expect(find.byTooltip('Done'), findsNothing);
      final proseInput = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText && widget.controller == composer.text,
      );
      await tester.tapAt(tester.getTopLeft(proseInput) + const Offset(12, 12));
      await tester.pumpAndSettle();
      expect(composer.focus.hasFocus, isTrue);
      expect(
        composer.text.selection.extentOffset,
        lessThan(parseComposerCodeBlocks(composer.raw).single.start),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('language picker updates fences and restores external history', (
    tester,
  ) async {
    final composer = await _pump(tester, '```text\nhello\n```');
    final original = composer.value;
    await tester.tap(find.byKey(const ValueKey('composer-code-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dart').last);
    await tester.pumpAndSettle();
    expect(composer.raw, '```dart\nhello\n```');
    expect(
      tester.widget<DCodeEditor>(find.byType(DCodeEditor)).controller.language,
      same(allLanguages['dart']),
    );
    composer.text.value = original;
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DSelect<String>>(
            find.byKey(const ValueKey('composer-code-language')),
          )
          .value,
      'text',
    );
    expect(tester.widget<EditableText>(_codeInput).controller.text, 'hello');
    expect(
      tester.widget<DCodeEditor>(find.byType(DCodeEditor)).controller.language,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'toolbar focuses code and Backspace clears the selection before the block',
    (tester) async {
      final composer = await _pump(tester, '', width: 390, panel: true);
      final button = find.byKey(const ValueKey('composer-code-block'));
      final mobile = DControlStyle.isTouch(tester.element(button));
      expect(
        find.byTooltip('Inline code'),
        mobile ? findsOneWidget : findsNothing,
      );
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(composer.text.text, '```text\n\n```\n\n');
      expect(find.byType(DCodeEditor), findsOneWidget);
      expect(
        tester.widget<EditableText>(_codeInput).focusNode.hasFocus,
        isTrue,
      );
      await tester.enterText(_codeInput, 'test');
      await tester.pumpAndSettle();
      expect(composer.text.text, '```text\ntest\n```\n\n');
      final editor = tester.widget<DCodeEditor>(find.byType(DCodeEditor));
      editor.controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      await tester.pump();
      await _backspace(tester, softwareKeyboard: mobile);
      await tester.pumpAndSettle();
      expect(composer.text.text, '```text\n\n```\n\n');
      expect(editor.focusNode!.hasPrimaryFocus, isTrue);
      await _backspace(tester, softwareKeyboard: mobile);
      await tester.pumpAndSettle();
      expect(composer.raw, isEmpty);
      expect(composer.focus.hasPrimaryFocus, isTrue);
      composer.history.undo();
      await tester.pumpAndSettle();
      expect(composer.text.text, '```text\n\n```\n\n');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'code inside details updates the enclosing draft during composition',
    (tester) async {
      final composer = await _pump(
        tester,
        '[details="Example"]\n```text\nold\n```\n[/details]',
      );
      await tester.showKeyboard(_codeInput);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'composing',
          selection: TextSelection.collapsed(offset: 9),
          composing: TextRange(start: 0, end: 9),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(_codeInput).controller.value.composing,
        const TextRange(start: 0, end: 9),
      );
      expect(
        composer.draft.reply,
        '[details="Example"]\n```text\ncomposing\n```\n[/details]',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selection becomes code and long lines fit a narrow scaled editor',
    (tester) async {
      final composer = await _pump(
        tester,
        'before\n\nselected\n\nafter',
        width: 320,
        scale: 1.5,
        theme: AppTheme.light,
      );
      composer.text.selection = const TextSelection(
        baseOffset: 8,
        extentOffset: 16,
      );
      insertComposerCodeBlock(composer);
      await tester.pumpAndSettle();
      expect(parseComposerCodeBlocks(composer.raw).single.body, 'selected');
      await tester.enterText(_codeInput, List.filled(200, 'x').join());
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerCodeBlockEditor)).width,
        lessThanOrEqualTo(320),
      );
      final proseInput = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText && widget.controller == composer.text,
      );
      final codeBlock = find.byType(ComposerCodeBlockEditor);
      expect(
        tester.getTopLeft(codeBlock).dx,
        closeTo(tester.getTopLeft(proseInput).dx, .01),
      );
      // The shared projection reserves the scaled caret gap once.
      expect(
        tester.getBottomRight(proseInput).dx -
            tester.getBottomRight(codeBlock).dx,
        closeTo(
          (tester.widget<EditableText>(proseInput).cursorWidth + 1) * 1.5,
          .01,
        ),
      );
      expect(composer.raw, startsWith('before\n\n```text\n'));
      expect(composer.raw, endsWith('```\n\nafter'));
      expect(tester.takeException(), isNull);
    },
  );
}
