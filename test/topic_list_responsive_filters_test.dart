import 'dart:convert';
import 'dart:io';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_filter.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_list_actions.dart';
import 'package:discourse_native/src/shell/topic_list_filter_bar.dart';
import 'package:discourse_native/src/shell/topic_list_navigation.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/view_capture.dart';

const _site = 'https://meta.discourse.org';
const _config = SiteConfig(taggingEnabled: true, maxCategoryNesting: 4);
const _categories = [
  TopicCategory(id: 1, name: 'Product', slug: 'product', color: '563A93'),
  TopicCategory(
    id: 2,
    name: 'Design',
    slug: 'design',
    color: '3188CC',
    parentCategoryId: 1,
  ),
  TopicCategory(
    id: 3,
    name: 'Mobile',
    slug: 'mobile',
    color: 'DC8330',
    parentCategoryId: 2,
  ),
  TopicCategory(
    id: 4,
    name: 'iOS',
    slug: 'ios',
    color: '3BBF7B',
    parentCategoryId: 3,
  ),
];
const _titles = [
  'A clearer way to browse discussions',
  'Designing category navigation for mobile',
  'Share what you are building this week',
  'Small details that make a forum feel at home',
  'Keeping labels readable at larger text sizes',
  'What should we improve next?',
];

Future<void> _capture(WidgetTester tester, String name) => captureTestView(
  tester,
  name,
  directory: Platform.environment['RESPONSIVE_FILTER_REVIEW_DIR'],
);

Future<ShellController> _pump(
  WidgetTester tester, {
  double width = 390,
  double scale = 1,
  String query = 'status:open',
  List<TopicCategory> categories = _categories,
}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  const user = DiscourseUser(id: 7, username: 'reader');
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: user, config: _config),
    ]),
    api: FakeDiscourseApi(
      user: user,
      categoryList: categories,
      categoryFilterTagSearches: const {
        (1, ''): [TopicFilterLookupValue(name: 'Alpha', description: '8')],
      },
      siteConfigs: const {_site: _config},
      feeds: const {'/latest.json': [], '/filter.json': []},
      filterOptionsByPath: const {
        '/filter.json': [
          TopicFilterOption(name: 'category:', type: 'category'),
          TopicFilterOption(name: 'tag:', type: 'tag'),
          TopicFilterOption(name: 'status:open'),
        ],
      },
    ),
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: true,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
  );
  addTearDown(shell.dispose);
  await shell.load();
  await shell.loadCategories(_site);
  if (query.isNotEmpty) await shell.applyTopicListFilterQuery(query);
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.forBrightness(
          Brightness.light,
          fontFamily: 'Open Sans',
        ).copyWith(platform: TargetPlatform.iOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(top: 24, bottom: 34),
          ),
          child: DTouchTargets(child: child!),
        ),
        home: Scaffold(
          body: SafeArea(
            child: ListenableBuilder(
              listenable: shell,
              builder: (context, _) {
                final route = shell.topicListContent!;
                final query = shell.topicListFilterEditorQuery(route);
                return DPageSurface.headed(
                  title: const Text('Latest topics'),
                  controls: TopicListFilterBar(
                    inline: true,
                    wrap: true,
                    leading: TopicFeedMenu(
                      mode: shell.currentTopicListMode ?? TopicListMode.latest,
                      onSelected: shell.selectTopicListMode,
                    ),
                    trailing: TopicListFilterMenu(siteUrl: _site, query: query),
                    siteUrl: _site,
                    categories: categories,
                    maxCategoryNesting: 4,
                    knownTags: const [],
                    selectedCategoryId: route.categoryId,
                    selectedTagName: route.tagName,
                    taggingEnabled: true,
                    filterQuery: query,
                    searchTags: (_) async => const [],
                    onCategorySelected: shell.selectTopicListCategory,
                    onTagSelected: shell.selectTopicListTag,
                  ),
                  bodyBuilder: (context, header) => ListView(
                    key: const ValueKey('responsive-filter-topics'),
                    children: [
                      header.spacer,
                      for (var i = 0; i < 24; i++)
                        DItem(
                          children: [
                            DItemContent(
                              children: [
                                DItemTitle(
                                  child: Text(_titles[i % _titles.length]),
                                ),
                                const DItemDescription(
                                  child: Text(
                                    'Product · Design   •   12 replies',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shell;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('org.discourse.native/notification_opens'),
          (_) async => null,
        );
  });

  setUpAll(() async {
    final fonts =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in fonts.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(entry['family'] as String);
      for (final face
          in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(face['asset'] as String));
      }
      await loader.load();
    }
  });

  testWidgets(
    'phone filter actions and active count survive header retraction',
    (tester) async {
      await _pump(tester);
      await _capture(tester, 'phone-expanded');
      final filters = find.byKey(const ValueKey('topic-list-filter'));
      final view = find.byKey(const ValueKey('topic-list-feed-menu'));
      expect(
        find.descendant(of: view, matching: find.text('Latest')),
        findsOneWidget,
      );
      final viewSize = tester.getSize(view);
      final initialTop = tester.getTopLeft(filters).dy;
      expect(tester.getSize(filters).height, 48);
      await tester.drag(
        find.byKey(const ValueKey('responsive-filter-topics')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: view, matching: find.text('Latest')),
        findsOneWidget,
      );
      expect(tester.getSize(view), viewSize);
      expect(tester.getTopLeft(filters).dy, lessThan(initialTop));
      expect(tester.getRect(filters).bottom, lessThan(200));
      expect(
        find.descendant(of: filters, matching: find.textContaining('1')),
        findsOneWidget,
      );
      final category = find.byKey(const ValueKey('topic-list-category-filter'));
      final tag = find.byKey(const ValueKey('topic-list-tag-filter'));
      expect(tester.getSize(category).height, 48);
      expect(tester.getRect(category).right, tester.getRect(tag).left);
      expect(tester.getSize(tag), const Size.square(48));
      await _capture(tester, 'phone-scrolled');
      await tester.tap(filters);
      await tester.pumpAndSettle();
      expect(find.byType(DSheetContent), findsOneWidget);
      await _capture(tester, 'phone-filter-menu');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('category keeps its mark when the label cannot fit', (
    tester,
  ) async {
    await _pump(tester, width: 320);
    final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
    final label = find.descendant(of: bar, matching: find.text('Category'));
    expect(label, findsNothing);
    await _capture(tester, 'category-tight');
    tester.view.physicalSize = const Size(480, 844);
    await tester.pumpAndSettle();
    expect(label, findsOneWidget);
    await _capture(tester, 'category-room');
    expect(tester.takeException(), isNull);
  });

  testWidgets('width pressure retains feed names and ordinary phone spacing', (
    tester,
  ) async {
    await _pump(tester, width: 430, query: 'category:3 status:open');
    final view = find.byKey(const ValueKey('topic-list-feed-menu'));
    expect(
      find.descendant(of: view, matching: find.text('Latest')),
      findsOneWidget,
    );
    final tag = tester.getRect(
      find.byKey(const ValueKey('topic-list-tag-filter')),
    );
    final filters = tester.getRect(
      find.byKey(const ValueKey('topic-list-filter')),
    );
    expect(filters.left - tag.right, 8);
    final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
    expect(
      find.descendant(of: bar, matching: find.text('Product')),
      findsNothing,
    );
    expect(
      find.descendant(of: bar, matching: find.text('Mobile')),
      findsOneWidget,
    );
    final separators = tester.widgetList<DButtonGroupText>(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-filter-bar')),
        matching: find.byType(DButtonGroupText),
      ),
    );
    expect(separators, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final path in [false, true]) {
    testWidgets('scroll keeps filter geometry (path: $path)', (tester) async {
      await _pump(
        tester,
        query: path ? '=category:3 status:open' : 'status:open',
      );
      final view = find.byKey(const ValueKey('topic-list-feed-menu'));
      final tag = find.byKey(const ValueKey('topic-list-tag-filter'));
      final filters = find.byKey(const ValueKey('topic-list-filter'));
      double gap() => tester.getRect(filters).left - tester.getRect(tag).right;
      double inset(Finder control, Finder content) =>
          tester.getRect(content).left - tester.getRect(control).left;
      final name = find.descendant(of: view, matching: find.text('Latest'));
      final glyph = find.descendant(of: filters, matching: find.byType(DIcon));
      expect(gap(), 8);
      expect(inset(view, name), 16);
      final viewSize = tester.getSize(view);
      final tagSize = tester.getSize(tag);
      final filtersSize = tester.getSize(filters);
      final categoryPath = find.byKey(
        const ValueKey('topic-list-category-filter'),
      );
      final categorySize = tester.getSize(categoryPath);

      await tester.drag(
        find.byKey(const ValueKey('responsive-filter-topics')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      await _capture(tester, 'phone-retracted-path-$path');
      expect(gap(), 8);
      expect(tester.getSize(tag), tagSize);
      expect(tester.getSize(filters), filtersSize);
      expect(tester.getSize(categoryPath), categorySize);
      // Filters keeps its count beside its glyph, so its insets show.
      expect(
        find.descendant(
          of: filters,
          matching: find.textContaining(path ? '2' : '1'),
        ),
        findsOneWidget,
      );
      expect(inset(filters, glyph), 16);
      // The view keeps its name and its insets either way.
      expect(name, findsOneWidget);
      expect(inset(view, name), 16);
      expect(tester.getSize(view), viewSize);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the phone pill names the category when there is room', (
    tester,
  ) async {
    final shell = await _pump(tester);
    final category = find.byKey(const ValueKey('topic-list-category-filter'));
    final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
    final size = tester.getSize(category);
    expect(size.width, greaterThan(size.height));
    final tag = tester.getRect(
      find.byKey(const ValueKey('topic-list-tag-filter')),
    );
    final rule = tester.getRect(
      find.descendant(
        of: find.ancestor(of: category, matching: find.byType(DButtonGroup)),
        matching: find.byType(DSeparator),
      ),
    );
    expect(rule.width, 1);
    expect(rule.height, closeTo(size.height * .4, .001));
    expect(rule.center.dy, closeTo(tag.center.dy, .001));
    expect(rule.left, tester.getRect(category).right);
    expect(
      find.descendant(of: bar, matching: find.text('Category')),
      findsOneWidget,
    );
    expect(tester.widget<DButton>(category).semanticLabel, 'Category');
    await shell.applyTopicListFilterQuery('category:1 status:open');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: bar, matching: find.text('Product')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('swiping preserves filter buttons between layout changes', (
    tester,
  ) async {
    await _pump(tester);
    final tag = find.byKey(const ValueKey('topic-list-tag-filter'));
    final list = find.byKey(const ValueKey('responsive-filter-topics'));
    for (final delta in [12.0, -12.0]) {
      final element = tester.element(tag);
      final gesture = await tester.startGesture(tester.getCenter(list));
      for (var frame = 0; frame < 6; frame++) {
        await gesture.moveBy(Offset(0, delta));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.element(tag), same(element), reason: 'frame $frame');
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('scroll keeps the selected path and count', (tester) async {
    final shell = await _pump(tester, query: '=category:3 status:open');
    await tester.drag(
      find.byKey(const ValueKey('responsive-filter-topics')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
    expect(
      find.descendant(of: bar, matching: find.text('Mobile')),
      findsOneWidget,
    );
    expect(
      shell.topicListFilterEditorQuery(shell.topicListContent!),
      contains('=category:3'),
    );
    final filters = find.byKey(const ValueKey('topic-list-filter'));
    expect(
      find.descendant(of: filters, matching: find.textContaining('2')),
      findsOneWidget,
    );
    await _capture(tester, 'phone-scrolled-deep');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.drag(
      find.byKey(const ValueKey('responsive-filter-topics')),
      const Offset(0, 150),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: bar, matching: find.text('Mobile')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'deep category paths retain reachable controls at 320 points and text $scale',
      (tester) async {
        await _pump(
          tester,
          width: 320,
          scale: scale,
          query: '=category:3 status:open',
        );
        await _capture(tester, 'phone-narrow-deep-$scale');
        final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
        expect(
          tester.getSize(bar).height,
          lessThanOrEqualTo(scale == 1 ? 104 : 125),
        );
        expect(
          find.descendant(of: bar, matching: find.text('Product')),
          findsNothing,
        );
        expect(
          find.descendant(of: bar, matching: find.text('Design')),
          findsNothing,
        );
        expect(
          find.descendant(of: bar, matching: find.text('Mobile')),
          findsOneWidget,
        );
        final trigger = find.byKey(
          const ValueKey('topic-list-category-filter'),
        );
        expect(tester.getRect(trigger).center.dx, inInclusiveRange(0, 320));
        expect(trigger.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic-list-subcategory-filter-3')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('switching a phone filter keeps the sheet and both selections', (
    tester,
  ) async {
    final shell = await _pump(tester, query: 'category:1 status:open');
    await tester.tap(find.byKey(const ValueKey('topic-list-category-filter')));
    await tester.pumpAndSettle();
    final sheet = find.byType(DSheetContent);
    final element = tester.element(sheet);
    final choices = find.byType(DCommandList<String>);
    Finder choice(String name) =>
        find.descendant(of: choices, matching: find.text(name));
    expect(choice('Design'), findsOneWidget);
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();
    expect(tester.element(sheet), same(element));
    await tester.tap(choice('Alpha'));
    await tester.pumpAndSettle();
    expect(shell.topicListContent!.tagNames, ['Alpha']);
    expect(find.text('Any of these'), findsOneWidget);
    await tester.tap(find.text('Categories'));
    await tester.pumpAndSettle();
    expect(tester.element(sheet), same(element));
    await tester.tap(choice('Design'));
    await tester.pumpAndSettle();
    expect(tester.element(sheet), same(element));
    expect(choice('Mobile'), findsOneWidget);
    expect(shell.topicListContent!.categoryId, 2);
    expect(shell.topicListContent!.tagNames, ['Alpha']);
    expect(shell.topicListContent!.topicFilterQuery, 'status:open');
  });

  testWidgets(
    'the selected parent appears before its children and clears in place',
    (tester) async {
      final shell = await _pump(
        tester,
        query: 'category:1 tag:Alpha status:open',
      );
      await tester.tap(
        find.byKey(const ValueKey('topic-list-category-filter')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DSheetFooter), findsNothing);
      final picker = tester.element(find.byType(DSheetContent));
      await tester.tap(find.text('With its subcategories'));
      await tester.pumpAndSettle();
      expect(find.byType(DSheetContent), findsNWidgets(2));
      await _capture(tester, 'phone-category-mode-menu');
      await tester.tap(find.text('Product only'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(DSheetContent)), same(picker));
      expect(
        shell.topicListFilterEditorQuery(shell.topicListContent!),
        contains('=category:1'),
      );
      expect(find.text('Product only'), findsOneWidget);
      final list = find.byType(DCommandList<String>);
      final selected = find.descendant(
        of: list,
        matching: find.text('Product'),
      );
      final child = find.descendant(of: list, matching: find.text('Design'));
      expect(selected.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(selected).dy,
        lessThan(tester.getTopLeft(child).dy),
      );
      expect(
        (tester.widget<DCommandList<String>>(list).children.first
                as DCommandItem<String>)
            .checked,
        isTrue,
      );
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(shell.topicListContent!.categoryId, isNull);
      expect(shell.topicListContent!.tagNames, ['Alpha']);
      expect(shell.topicListContent!.topicFilterQuery, 'status:open');
      expect(tester.element(find.byType(DSheetContent)), same(picker));
    },
  );

  testWidgets('phone category picker mounts rows as they scroll into view', (
    tester,
  ) async {
    final shell = await _pump(
      tester,
      query: '',
      categories: [
        for (var id = 1; id <= 32; id++)
          TopicCategory(
            id: id,
            name: 'Fixture category $id',
            slug: 'fixture-$id',
            position: id,
            color: '3188CC',
          ),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('topic-list-category-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Fixture category 1').hitTestable(), findsOneWidget);
    final finalRow = find.text('Fixture category 32');
    expect(finalRow, findsNothing);

    final scrollable = find.descendant(
      of: find.byType(DCommandList<String>),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(finalRow, 160, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(finalRow.hitTestable(), findsOneWidget);
    await tester.tap(finalRow);
    await tester.pumpAndSettle();
    expect(shell.topicListContent?.categoryId, 32);
    final list = find.byType(DCommandList<String>);
    expect(list, findsOneWidget);
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categories'));
    await tester.pumpAndSettle();
    final selected = find.descendant(of: list, matching: finalRow);
    expect(selected.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(selected).dy,
      lessThan(tester.getTopLeft(find.text('Fixture category 1')).dy),
    );
    await tester.tap(selected);
    await tester.pumpAndSettle();
    expect(shell.topicListContent?.categoryId, isNull);
    expect(list, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the selected category opens its children and keeps the editor while going up',
    (tester) async {
      final shell = await _pump(
        tester,
        width: 430,
        query: 'category:3 status:open',
      );
      final bar = find.byKey(const ValueKey('topic-list-filter-bar'));
      expect(
        find.descendant(of: bar, matching: find.text('Product')),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.text('Mobile')),
        findsOneWidget,
      );
      await _capture(tester, 'phone-tight-deep');
      await tester.tap(
        find.byKey(const ValueKey('topic-list-category-filter')),
      );
      await tester.pumpAndSettle();
      expect(find.text('iOS').hitTestable(), findsOneWidget);
      final editor = find.byKey(const ValueKey('topic-filter-input'));
      final state = tester.element(editor);
      await _capture(tester, 'phone-category-menu');
      await tester.tap(editor);
      await tester.pumpAndSettle();
      for (final expected in [2, 1, null]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();
        expect(shell.topicListContent?.categoryId, expected);
        expect(tester.element(editor), same(state));
      }
      expect(tester.takeException(), isNull);
    },
  );
}
