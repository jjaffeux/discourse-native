import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/topic_category_selector.dart';
import 'package:discourse_native/src/shell/topic_tag_selector.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const support = TopicCategory(id: 1, name: 'Support', color: '0088CC');
  const designCategory = TopicCategory(id: 2, name: 'Design', color: '663399');
  const design = TopicTag(id: 1, name: 'design');
  const mobile = TopicTag(id: 2, name: 'mobile');
  const accessibility = TopicTag(id: 3, name: 'accessibility');
  const staff = TopicTag(
    id: 4,
    name: 'staff',
    disabled: true,
    disabledReason: 'Only staff can use this tag.',
  );

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, Type selector) async {
    await tester.tap(
      find.descendant(
        of: find.byType(selector),
        matching: find.byType(DButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Finder tagOption(String name) =>
      find.byKey(ValueKey(('tag-selector-option', name)));

  testWidgets('local category options respect a query changed before repaint', (
    tester,
  ) async {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      for (final (id, expected) in [
        (2, <TopicCategory?>[]),
        (1, <TopicCategory?>[support]),
        (0, <TopicCategory?>[null]),
      ]) {
        final selections = <TopicCategory?>[];
        tester.view.physicalSize = platform == TargetPlatform.iOS
            ? const Size(390, 844)
            : const Size(1000, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light.copyWith(platform: platform),
            home: Scaffold(
              body: TopicCategorySelector(
                siteUrl: 'https://example.invalid',
                categories: const [support, designCategory],
                selected: support,
                includeAll: true,
                onSelected: selections.add,
              ),
            ),
          ),
        );
        await open(tester, TopicCategorySelector);
        await tester.pumpAndSettle();
        final oldOption = find.byKey(
          ValueKey(('category-selector-option', id)),
        );
        expect(oldOption, findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('category-selector-query')),
          'Support',
        );
        await tester.tap(oldOption);
        expect(selections, expected, reason: 'option $id on $platform');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // A normal selection from the newly rendered local filter still works.
        await open(tester, TopicCategorySelector);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('category-selector-query')),
          'Design',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey(('category-selector-option', 2))),
        );
        expect(selections, [...expected, designCategory]);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    }
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('mobile tag sheet keeps its bounds as tags load on $platform', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
      tester.view.padding = tester.view.viewPadding;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final initial = Completer<TopicTagSearch>();
      final empty = Completer<TopicTagSearch>();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark.copyWith(platform: platform),
          home: Scaffold(
            body: SafeArea(
              child: TopicTagSelector(
                selectedTags: const [],
                search: (query) =>
                    query.isEmpty ? initial.future : empty.future,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await open(tester, TopicTagSelector);
      final sheet = find.byType(DSheetContent);
      final skeleton = find.byType(DSkeletonRegion);
      final emptyMessage = find.text('No matching tags.');
      final loadingBounds = tester.getRect(sheet);
      expect(skeleton, findsOneWidget);
      expect(tagOption('design'), findsNothing);
      expect(find.text('No tags are available.'), findsNothing);

      initial.complete(const TopicTagSearch(tags: [design, mobile]));
      await tester.pumpAndSettle();
      expect(tagOption('design').hitTestable(), findsOneWidget);
      expect(tester.getRect(sheet), loadingBounds);
      expect(skeleton, findsNothing);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = const FakeViewPadding(top: 47);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final keyboardBounds = tester.getRect(sheet);
      final query = find.byType(EditableText);
      expect(tester.getRect(query).bottom, lessThan(544));
      await tester.enterText(query, 'missing');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet), keyboardBounds);
      expect(skeleton, findsOneWidget);
      expect(emptyMessage, findsNothing);

      empty.complete(const TopicTagSearch());
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet), keyboardBounds);
      expect(skeleton, findsNothing);
      expect(emptyMessage.hitTestable(), findsOneWidget);
    });

    testWidgets(
      'mobile tags retain focus and allow repeated toggles on $platform',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        addTearDown(tester.view.reset);
        var selected = <TopicTag>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark.copyWith(platform: platform),
            home: Scaffold(
              body: SafeArea(
                child: StatefulBuilder(
                  builder: (context, setState) => TopicTagSelector(
                    selectedTags: selected,
                    search: (_) async =>
                        const TopicTagSearch(tags: [design, mobile]),
                    onChanged: (value) => setState(() => selected = value),
                  ),
                ),
              ),
            ),
          ),
        );
        await open(tester, TopicTagSelector);
        await tester.pumpAndSettle();
        final input = find.byType(EditableText);
        final sheet = find.byType(DSheetContent);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(tester.getBottomLeft(sheet).dy, 844);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        // The phone tag sheet raises once the keyboard's metrics have held.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(sheet).dy, 844);
        expect(
          tester.getRect(find.byType(DComboboxList<TopicTag>)).bottom,
          lessThanOrEqualTo(544),
        );
        expect(tester.getRect(input).bottom, lessThanOrEqualTo(544));
        final footer = find.byType(DSheetFooter);
        for (var round = 0; round < 2; round++) {
          await tester.tap(tagOption('design'));
          await tester.pumpAndSettle();
          expect(selected, [design]);
          expect(sheet, findsOneWidget);
          // A picked tag leaves the results for a removable chip at the foot.
          expect(tagOption('design'), findsNothing);
          expect(
            find.descendant(of: footer, matching: find.text('design')),
            findsOneWidget,
          );
          expect(tester.getRect(footer).bottom, lessThanOrEqualTo(544));
          expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
          expect(tester.getBottomLeft(tagOption('mobile')).dy, lessThan(544));
          await tester.tap(find.bySemanticsLabel('Remove design'));
          await tester.pumpAndSettle();
          expect(selected, isEmpty);
          expect(sheet, findsOneWidget);
          expect(tagOption('design'), findsOneWidget);
          expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
        }
        await tester.tapAt(const Offset(195, 20));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mobile category selection dismisses the focused picker on $platform',
      (tester) async {
        TopicCategory? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light.copyWith(platform: platform),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => TopicCategorySelector(
                  siteUrl: 'https://example.invalid',
                  categories: const [support, designCategory],
                  selected: selected,
                  onSelected: (value) => setState(() => selected = value),
                ),
              ),
            ),
          ),
        );
        await open(tester, TopicCategorySelector);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.tap(
          find.byKey(const ValueKey(('category-selector-option', 2))),
        );
        await tester.pumpAndSettle();
        expect(selected, designCategory);
        expect(find.byType(DSheetContent), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a phone sheet draws the way into subcategories as the mockup '
      'does: a 34pt circle on the row\'s edge, every row one height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const parent = TopicCategory(id: 1, name: 'Staff', color: '888888');
    const leaf = TopicCategory(id: 2, name: 'Alerts', color: 'E45735');
    const child = TopicCategory(
      id: 3,
      name: 'Inner',
      color: '25AAE2',
      parentCategoryId: 1,
    );
    TopicCategory? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark.copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TopicCategorySelector(
              siteUrl: 'https://example.invalid',
              categories: const [parent, leaf, child],
              selected: selected,
              expandedSheetOnMobile: true,
              browseSubcategories: true,
              onSelected: (value) => setState(() => selected = value),
            ),
          ),
        ),
      ),
    );
    await open(tester, TopicCategorySelector);

    Finder option(int id) =>
        find.byKey(ValueKey(('category-selector-option', id)));
    Finder action(int id) =>
        find.byKey(ValueKey(('category-selector-browse', id)));
    final row = tester.getRect(option(parent.id));
    final button = tester.getRect(action(parent.id));
    expect(row.height, 41.5);
    expect(tester.getRect(option(leaf.id)).height, 41.5);
    expect(action(leaf.id), findsNothing);
    expect(button.size, const Size.square(34));
    expect(row.right - button.right, 9.5);
    expect(button.center.dy, row.center.dy);
    final glyph = find.descendant(
      of: action(parent.id),
      matching: find.byType(DIcon),
    );
    expect(tester.widget<DIcon>(glyph).size, 13);
    expect(tester.getCenter(glyph), button.center);
    final name = tester.renderObject<RenderParagraph>(
      find.descendant(of: option(parent.id), matching: find.byType(RichText)),
    );
    expect(name.text.style!.fontSize, 17);
    final mark = tester.getRect(
      find.byKey(ValueKey(('category-selector-icon', parent.id))),
    );
    expect(mark.size, const Size.square(12));
    expect(mark.left - row.left, 15.25);
    expect(tester.getRect(find.text('Staff')).left - row.left, 43.5);

    await tester.tap(action(parent.id));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(option(child.id), findsOneWidget);
    expect(option(leaf.id), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('category-selector-parent-back')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(option(child.id).hitTestable(), findsOneWidget);
    await tester.tap(find.text('No subcategory'));
    await tester.pumpAndSettle();
    expect(selected, parent);
    expect(find.byType(DSheetContent), findsNothing);
    await open(tester, TopicCategorySelector);
    await tester.tap(
      find.byKey(const ValueKey('category-selector-parent-back')),
    );
    await tester.pumpAndSettle();
    final check = tester.getRect(
      find.descendant(
        of: option(parent.id),
        matching: find.byWidgetPredicate(
          (widget) => widget is DIcon && widget.icon == DIcons.check,
        ),
      ),
    );
    final chosen = tester.getRect(action(parent.id));
    expect(check.right, lessThanOrEqualTo(chosen.left));
    expect(tester.getRect(option(parent.id)).right - chosen.right, 9.5);
    expect(tester.getRect(option(parent.id)).height, 41.5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tag menu hover is visible against its dark popup', (
    tester,
  ) async {
    await pump(
      tester,
      TopicTagSelector(
        selectedTags: const [],
        includeAll: true,
        search: (_) async => const TopicTagSearch(tags: [design, mobile]),
        onChanged: (_) {},
      ),
    );
    await open(tester, TopicTagSelector);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    for (final name in ['design', 'mobile']) {
      await mouse.moveTo(tester.getCenter(tagOption(name)));
      await tester.pumpAndSettle();
      final row = tagOption(name);
      final background = tester
          .widgetList<Container>(
            find.descendant(of: row, matching: find.byType(Container)),
          )
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .first
          .color!;
      final tokens = DTokens.of(tester.element(row));
      final contrast =
          (background.computeLuminance() + .05) /
          (tokens.surface.computeLuminance() + .05);
      expect(contrast, greaterThan(1.15));
    }
  });

  for (final category in [true, false]) {
    testWidgets(
      '${category ? 'category' : 'tag'} selector shows a basic cursor while disabled',
      (tester) async {
        var enabled = false;
        late StateSetter setEnabled;
        await pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              setEnabled = setState;
              return category
                  ? TopicCategorySelector(
                      siteUrl: 'https://example.invalid',
                      categories: const [support],
                      selected: support,
                      onSelected: enabled ? (_) {} : null,
                    )
                  : TopicTagSelector(
                      selectedTags: const [design],
                      search: (_) async => const TopicTagSearch(tags: [design]),
                      onChanged: enabled ? (_) {} : null,
                    );
            },
          ),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer();
        final button = find.byType(DButton);
        final bounds = tester.getRect(button);
        for (final position in [
          Offset(bounds.left + 12, bounds.center.dy),
          bounds.center,
          Offset(bounds.right - 12, bounds.center.dy),
        ]) {
          await mouse.moveTo(position);
          await tester.pump();
          expect(
            tester.binding.mouseTracker.debugDeviceActiveCursor(1),
            SystemMouseCursors.basic,
          );
        }
        await mouse.down(bounds.center);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(find.byType(DComboboxContent), findsNothing);

        setEnabled(() => enabled = true);
        await tester.pumpAndSettle();
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click,
        );
        await mouse.down(bounds.center);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(find.byType(DComboboxContent), findsOneWidget);
      },
    );
  }

  for (final remote in [false, true]) {
    testWidgets(
      'mouse category selection closes the ${remote ? 'remote' : 'local'} dropdown',
      (tester) async {
        var selected = support;
        final selections = <TopicCategory?>[];
        await pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => TopicCategorySelector(
              siteUrl: 'https://example.invalid',
              categories: const [support, designCategory],
              selected: selected,
              search: remote
                  ? (_) async => const [support, designCategory]
                  : null,
              onSelected: (value) {
                selections.add(value);
                setState(() => selected = value!);
              },
            ),
          ),
        );
        for (final category in [support, designCategory]) {
          await open(tester, TopicCategorySelector);
          await tester.pumpAndSettle();
          final option = find.byKey(
            ValueKey(('category-selector-option', category.id)),
          );
          final mouse = await tester.startGesture(
            tester.getCenter(option),
            kind: PointerDeviceKind.mouse,
          );
          // A real mouse press can blur the popup search before mouse-up selects.
          await tester.pump(const Duration(milliseconds: 40));
          await mouse.up();
          await mouse.removePointer();
          await tester.pumpAndSettle();
          expect(selected, category);
          expect(selections.last, category);
          expect(find.byType(DComboboxContent), findsNothing);
        }
      },
    );
  }

  testWidgets(
    'category search retires the old result as soon as the query changes',
    (tester) async {
      final first = Completer<List<TopicCategory>>();
      final next = Completer<List<TopicCategory>>();
      final selected = <TopicCategory?>[];
      await pump(
        tester,
        TopicCategorySelector(
          siteUrl: 'https://example.invalid',
          categories: const [support],
          selected: null,
          search: (query) => query.isEmpty ? first.future : next.future,
          onSelected: selected.add,
        ),
      );
      await open(tester, TopicCategorySelector);
      await tester.enterText(
        find.byKey(const ValueKey('category-selector-query')),
        'des',
      );
      await tester.pump(const Duration(milliseconds: 300));
      first.complete(const [support]);
      await tester.pump();
      expect(find.text('Support'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(selected, isEmpty);
      next.complete(const [designCategory]);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, [designCategory]);
      expect(find.byType(DComboboxContent), findsNothing);
    },
  );

  testWidgets('category lookup failure can be retried by reopening', (
    tester,
  ) async {
    var attempts = 0;
    await pump(
      tester,
      TopicCategorySelector(
        siteUrl: 'https://example.invalid',
        categories: const [],
        selected: null,
        search: (_) async {
          if (attempts++ == 0) throw StateError('Unavailable');
          return const [support];
        },
        onSelected: (_) {},
      ),
    );
    await open(tester, TopicCategorySelector);
    expect(find.text("Couldn't load categories."), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await open(tester, TopicCategorySelector);
    expect(find.text('Support'), findsOneWidget);
    expect(find.text("Couldn't load categories."), findsNothing);
  });

  testWidgets('custom category trigger keeps an empty removal menu compact', (
    tester,
  ) async {
    final selected = <TopicCategory?>[];
    await pump(
      tester,
      TopicCategorySelector(
        siteUrl: 'https://example.invalid',
        categories: const [],
        selected: support,
        clearSelectionLabel: 'Remove subcategory',
        search: (_) async => const [],
        onSelected: selected.add,
        triggerBuilder: (context, trigger) => DButton(
          key: const ValueKey('custom-category-trigger'),
          label: const Text('Edit category'),
          onPressed: trigger.toggle,
          focusNode: trigger.focusNode,
          expanded: trigger.open,
          hasPopup: true,
        ),
      ),
    );
    await open(tester, TopicCategorySelector);
    expect(find.text('Remove subcategory'), findsOneWidget);
    expect(find.text('No matching categories.'), findsOneWidget);
    expect(tester.getSize(find.byType(DComboboxContent)).height, lessThan(200));

    // An empty search must not implicitly highlight removal.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, [null]);
    expect(find.byType(DComboboxContent), findsNothing);
    expect(
      tester
          .widget<DButton>(
            find.byKey(const ValueKey('custom-category-trigger')),
          )
          .focusNode!
          .hasFocus,
      isTrue,
    );
  });

  testWidgets(
    'tag limits block additions while selected tags remain removable',
    (tester) async {
      var selected = const [design, mobile];
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => TopicTagSelector(
            selectedTags: selected,
            search: (_) async => const TopicTagSearch(
              tags: [design, mobile, accessibility, staff],
            ),
            capabilities: const TopicComposerCapabilities(
              canTagTopics: true,
              maxTagsPerTopic: 2,
            ),
            onChanged: (value) => setState(() => selected = value),
          ),
        ),
      );
      await open(tester, TopicTagSelector);
      await tester.tap(tagOption('accessibility'));
      await tester.pump();
      expect(selected, [design, mobile]);
      expect(find.text('Only staff can use this tag.'), findsOneWidget);
      await tester.tap(tagOption('design'));
      await tester.pumpAndSettle();
      expect(selected, [mobile]);
      await open(tester, TopicTagSelector);
      await tester.tap(tagOption('staff'));
      await tester.pump();
      expect(selected, [mobile]);
      await tester.tap(tagOption('accessibility'));
      await tester.pumpAndSettle();
      expect(selected, [mobile, accessibility]);
      expect(find.text('2 tags'), findsOneWidget);
    },
  );

  testWidgets(
    'tag creation waits for permission results and enforces naming rules',
    (tester) async {
      final restricted = Completer<TopicTagSearch>();
      var selected = <TopicTag>[];
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => TopicTagSelector(
            selectedTags: selected,
            search: (query) => query == 'restricted'
                ? restricted.future
                : Future.value(const TopicTagSearch()),
            capabilities: const TopicComposerCapabilities(
              canTagTopics: true,
              canCreateTag: true,
              maxTagLength: 12,
              tagsFilterRegexp: r'[^a-z0-9-]',
            ),
            onChanged: (value) => setState(() => selected = value),
          ),
        ),
      );
      await open(tester, TopicTagSelector);
      final input = find.byKey(const ValueKey('tag-selector-query'));
      final create = find.byKey(const ValueKey('tag-selector-create'));
      await tester.enterText(input, 'restricted');
      await tester.pump(const Duration(milliseconds: 300));
      expect(create, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(selected, isEmpty);
      restricted.complete(const TopicTagSearch(forbidden: true));
      await tester.pumpAndSettle();
      expect(find.text('Tags are not allowed here.'), findsOneWidget);
      expect(create, findsNothing);
      for (final name in ['invalid tag', 'too-long-to-create']) {
        await tester.enterText(input, name);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(create, findsNothing);
      }
      await tester.enterText(input, 'new-tag');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(create, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, const [TopicTag(name: 'new-tag')]);
      expect(find.byType(DComboboxContent), findsNothing);
    },
  );

  testWidgets('a replaced category scope ignores pending tag results', (
    tester,
  ) async {
    final pending = Completer<TopicTagSearch>();
    final changes = <List<TopicTag>>[];
    await pump(
      tester,
      TopicTagSelector(
        key: const ValueKey(1),
        selectedTags: const [],
        search: (_) => pending.future,
        onChanged: changes.add,
      ),
    );
    await open(tester, TopicTagSelector);
    await pump(
      tester,
      TopicTagSelector(
        key: const ValueKey(2),
        selectedTags: const [],
        search: (_) async => const TopicTagSearch(tags: [mobile]),
        onChanged: changes.add,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DComboboxContent), findsNothing);
    pending.complete(const TopicTagSearch(tags: [design]));
    await tester.pumpAndSettle();
    await open(tester, TopicTagSelector);
    expect(tagOption('design'), findsNothing);
    await tester.tap(tagOption('mobile'));
    await tester.pumpAndSettle();
    expect(changes, [
      [mobile],
    ]);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    for (final tags in [false, true]) {
      final selector = tags ? TopicTagSelector : TopicCategorySelector;
      testWidgets('a closing $selector keeps its results until it is gone '
          'on $platform', (tester) async {
        tester.view.physicalSize = platform == TargetPlatform.iOS
            ? const Size(390, 844)
            : const Size(1000, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark.copyWith(platform: platform),
            home: Scaffold(
              body: tags
                  ? TopicTagSelector(
                      selectedTags: const [],
                      search: (_) async =>
                          const TopicTagSearch(tags: [design, mobile]),
                      onChanged: (_) {},
                    )
                  : TopicCategorySelector(
                      siteUrl: 'https://example.invalid',
                      categories: const [],
                      selected: null,
                      search: (_) async => const [support, designCategory],
                      onSelected: (_) {},
                    ),
            ),
          ),
        );
        await open(tester, selector);
        final query = find.descendant(
          of: find.byKey(
            ValueKey(tags ? 'tag-selector-query' : 'category-selector-query'),
          ),
          matching: find.byType(EditableText),
        );
        await tester.enterText(query, 'des');
        await tester.pumpAndSettle();
        final option = tags
            ? tagOption('design')
            : find.byKey(const ValueKey(('category-selector-option', 1)));
        expect(option, findsOneWidget);
        if (platform == TargetPlatform.iOS) {
          expect(find.byTooltip('Close'), findsNothing);
          await tester.tapAt(const Offset(195, 20));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        var closingFrames = 0;
        for (
          ;
          find.byType(DComboboxContent).evaluate().isNotEmpty;
          closingFrames++
        ) {
          expect(
            option,
            findsOneWidget,
            reason: 'closing frame $closingFrames',
          );
          expect(find.text('No tags are available.'), findsNothing);
          expect(find.text('No matching categories.'), findsNothing);
          expect(closingFrames, lessThan(100));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(closingFrames, greaterThan(1));
        await open(tester, selector);
        expect(tester.widget<EditableText>(query).controller.text, isEmpty);
        expect(option, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
