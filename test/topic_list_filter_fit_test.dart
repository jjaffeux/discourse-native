import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' as fixture;

Finder _filters() => find.byKey(const ValueKey('topic-list-filter'));

void main() {
  Future<void> pumpList(WidgetTester tester, double width, String query) async {
    final shell = await fixture.pumpMobileShellFixture(
      tester,
      size: Size(width, 844),
    );
    await tester.pumpAndSettle();
    if (query.isNotEmpty) {
      await shell.applyTopicListFilterQuery(query);
      await tester.pumpAndSettle();
    }
  }

  for (final query in ['status:open', '']) {
    testWidgets('advanced filters are available through Search for $query', (
      tester,
    ) async {
      await pumpList(tester, 360, query);
      expect(_filters(), findsNothing);
      final search = find.byKey(const ValueKey('mobile-search-button'));
      final badge = find.byKey(const ValueKey('mobile-search-filter-count'));
      expect(badge, query.isEmpty ? findsNothing : findsOneWidget);
      await tester.tap(search);
      await tester.pumpAndSettle();
      final filters = find.byKey(const ValueKey('global-search-scope-forum'));
      expect(filters.hitTestable(), findsOneWidget);
      final posts = find.byKey(const ValueKey('global-search-scope-forum'));
      final postFilterCount = find.byKey(
        const ValueKey('global-search-scope-filter-count'),
      );
      final postsToggle = find.ancestor(
        of: posts,
        matching: find.byType(DToggle),
      );
      expect(tester.widget<DToggle>(postsToggle).semanticLabel, 'Posts');
      expect(postFilterCount, query.isEmpty ? findsNothing : findsOneWidget);
      final searchInput = find.byKey(ForumSearch.inputKey);
      final editor = find.descendant(
        of: searchInput,
        matching: find.byType(EditableText),
      );
      final element = tester.element(editor);
      final focus = tester.widget<EditableText>(editor).focusNode;
      expect(focus.hasPrimaryFocus, isTrue);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(postsToggle.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-filter-input')), findsOneWidget);
      final filterSheet = find.byKey(
        const ValueKey('search-feed-filter-sheet'),
      );
      expect(
        tester.getRect(filterSheet).top,
        greaterThan(tester.getRect(searchInput).bottom),
      );
      expect(tester.getRect(filterSheet).bottom, lessThanOrEqualTo(544));
      expect(tester.element(editor), same(element));
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.enterText(editor, 'design');
      await tester.pumpAndSettle();
      expect(filterSheet, findsNothing);
      expect(tester.element(editor), same(element));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('crowded filters shorten before taking a third line', (
    tester,
  ) async {
    await pumpList(tester, 360, 'status:open');
    expect(_filters(), findsNothing);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('topic-list-filter-bar')))
          .height,
      lessThanOrEqualTo(80),
    );
    expect(tester.takeException(), isNull);
  });
}
