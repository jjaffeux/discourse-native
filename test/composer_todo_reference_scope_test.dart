import 'package:discourse_cooking/discourse_cooking.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/shell/composer/components/list_source.dart';
import 'package:discourse_native/src/shell/composer/components/todo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

import 'composer_list_items_test.dart' show pumpEditor, bodies;

void main() {
  final cooking = OfflineCookingService();
  tearDownAll(cooking.dispose);

  final configuration = CookingConfiguration(
    modules: [
      CookingModule(
        id: 'checklist',
        owner: 'cooking',
        version: '1',
        enabledSetting: 'checklist_enabled',
      ),
    ],
  );
  final snapshot = CookingSnapshot(
    siteId: 'test-site',
    accountId: 'test-account',
    pluginContext: {
      'cooking': {
        'settings': {'checklist_enabled': true},
      },
    },
  );

  Future<void> expectChecked(String source, int checked) async {
    final result = await cooking.cook(
      CookingRequest(
        raw: source,
        configuration: configuration,
        snapshot: snapshot,
      ),
    );
    expect(result.failure, isNull);
    final cooked = html.parseFragment(result.html);
    expect(
      cooked.querySelectorAll('.chcklst-box.checked'),
      hasLength(checked),
      reason: result.html,
    );
    final todos = composerTodos(source);
    expect(todos.where((todo) => todo.checked), hasLength(checked));
    expect(todos, hasLength(cooked.querySelectorAll('.chcklst-box').length));
  }

  for (final marker in ['x', 'X']) {
    final reference = '[$marker]: https://example.com';
    final done = '- [$marker] Done';
    final codeCases = {
      'root backtick fence': '```\n$reference\n```\n\n$done',
      'root tilde fence': '~~~md\n$reference\n~~~\n\n$done',
      'indented root fence': '   ```\n$reference\n   ```\n\n$done',
      'long fence with shorter interior run':
          '````\n```\n$reference\n````\n\n$done',
      'mismatched interior run': '~~~\n```\n$reference\n~~~\n\n$done',
      'nested fence': '- [ ] Parent\n  ```\n  $reference\n  ```\n$done',
      'deeply nested fence':
          '- [ ] Parent\n  - [ ] Child\n    ~~~\n    $reference\n    ~~~\n$done',
      'ordered list fence': '1. Parent\n   ```\n   $reference\n   ```\n\n$done',
      'fence on the list opening line': '- ```\n  $reference\n  ```\n\n$done',
      'unclosed nested fence ends with the item':
          '- Parent\n  ```\n  $reference\n\n$done',
      'root indented code': '    $reference\n\n$done',
      'root tab-indented code': '\t$reference\n\n$done',
      'nested indented code': '- Parent\n\n      $reference\n\n$done',
      'nested indented code with literal fences':
          '- Parent\n\n      ```\n      $reference\n      ```\n\n$done',
    };
    test('reference-like code leaves [$marker] checked', () async {
      for (final entry in codeCases.entries) {
        expect(composerTaskReferences(entry.value), isEmpty, reason: entry.key);
        await expectChecked(entry.value, 1);
      }
    });

    final linkCases = {
      'definition before the list': '$reference\n\n$done',
      'definition after another label': '[other]: /path\n$reference\n\n$done',
      'definition after the list': '$done\n\n$reference',
      'definition also applies to nested tasks':
          '- [ ] Parent\n  $done\n\n$reference',
      'definition inside a list applies to siblings':
          '- Parent\n\n  $reference\n\n$done',
      'deep definition applies document-wide':
          '- Parent\n  - Child\n\n    $reference\n\n$done',
      'definition on the list opening line': '- $reference\n\n$done',
      'definition after a fence': '```\n$reference\n```\n$reference\n\n$done',
      'definition with a title':
          '$done\n\n[$marker]: <https://example.com> "Link"',
      'case-insensitive label':
          '$done\n\n[${marker == 'x' ? 'X' : 'x'}]: /path',
    };
    test('real reference definitions keep [$marker] a link', () async {
      for (final entry in linkCases.entries) {
        expect(composerTaskReferences(entry.value), {'[x]'}, reason: entry.key);
        await expectChecked(entry.value, 0);
      }
    });
  }

  test(
    'CRLF fences preserve checked markers in standalone and list tasks',
    () async {
      const source =
          '```\r\n[x]: https://example.com\r\n```\r\n\r\n'
          '[x] Standalone\r\n\r\n- [X] Done';
      expect(composerTaskReferences(source), isEmpty);
      await expectChecked(source, 2);
    },
  );

  test(
    'reference-like code preserves every checklist marker variant',
    () async {
      const source =
          '```\n[ ]: https://example.com\n[]: https://example.com\n```\n\n'
          '- [ ] Open\n- [] Empty\n- [x] Done\n- [X] Permanent';
      expect(composerTaskReferences(source), isEmpty);
      await expectChecked(source, 2);
    },
  );

  test('definitions inside an HTML comment leave tasks checked', () async {
    const source = '<!--\n\n[x]: /hidden\n\n-->\n\n- [x] Done';
    await expectChecked(source, 1);
  });

  test('a line with backticks in fence info does not hide a task', () async {
    const source = '```bad`info\n\n- [x] Done';
    await expectChecked(source, 1);
  });

  test('task text does not introduce a document-wide definition', () {
    const source = '- [ ] [x]: https://example.com\n  - [x] Child\n- [X] Done';
    expect(composerTaskReferences(source), isEmpty);
    expect(composerTodos(source).where((todo) => todo.checked), hasLength(2));
  });

  testWidgets('editor retains, toggles and undoes checked tasks around code', (
    tester,
  ) async {
    const sources = [
      '```\n[x]: https://example.com\n```\n\n- [x] Done',
      '- [ ] Parent\n  ```\n  [x]: https://example.com\n  ```\n- [X] Done',
      '- [ ] Parent\n\n      [x]: https://example.com\n\n- [x] Done',
    ];
    final root = await pumpEditor(tester, sources.first);
    addTearDown(() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
    for (final (index, source) in sources.indexed) {
      if (index > 0) {
        root.text.value = TextEditingValue(
          text: source,
          selection: TextSelection.collapsed(offset: source.length),
        );
        root.history.reset();
        await tester.pumpAndSettle();
      }
      final done = bodies(tester).last;
      expect(done.item.checked, isTrue);
      expect(done.text.text, 'Done');
      expect(
        tester
            .widgetList<DCheckbox>(find.byType(DCheckbox))
            .where((box) => box.value == true),
        hasLength(1),
      );
      done.toggle();
      await tester.pumpAndSettle();
      expect(
        root.text.text,
        source.replaceFirst(RegExp(r'\[[xX]\] Done'), '[ ] Done'),
      );
      root.history.undo();
      await tester.pumpAndSettle();
      expect(root.text.text, source, reason: source);
      expect(bodies(tester).last.item.checked, isTrue);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('editor propagates a real nested definition document-wide', (
    tester,
  ) async {
    const source =
        '- Parent\n\n  [x]: https://example.com\n\n- [X] Link\n- [ ] Open';
    final root = await pumpEditor(tester, source);
    addTearDown(() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
    expect(find.byType(DCheckbox), findsOneWidget);
    expect(bodies(tester).where((body) => body.item.checked), isEmpty);
    expect(bodies(tester)[1].text.text, '[X] Link');
    expect(root.text.text, source);
    expect(tester.takeException(), isNull);
  });
}
