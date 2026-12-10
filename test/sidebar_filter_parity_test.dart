import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/shared_appearance.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/sidebar_tag.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_filter.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/mobile_navigation.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/keyboard_test_harness.dart';
import 'support/shell_test_harness.dart';

const site = 'https://meta.discourse.org';
const user = DiscourseUser(id: 7, username: 'reader', displaySidebarTags: true);
const parent = TopicCategory(
  id: 1,
  name: 'Product',
  slug: 'product',
  color: '563A93',
);
const child = TopicCategory(
  id: 2,
  name: 'Design',
  slug: 'design',
  color: '3188CC',
  parentCategoryId: 1,
);
const sibling = TopicCategory(
  id: 3,
  name: 'Development',
  slug: 'development',
  color: 'CE6736',
  parentCategoryId: 1,
);
const other = TopicCategory(
  id: 4,
  name: 'Support',
  slug: 'support',
  color: '3BBF7B',
);
const tags = [
  SidebarTag(id: 10, name: 'Alpha', slug: 'alpha', count: 8),
  SidebarTag(id: 11, name: 'Beta', slug: 'beta', count: 20),
];
const config = SiteConfig(taggingEnabled: true);

const filterMenuOptions = [
  TopicFilterOption(name: 'category:', type: 'category'),
  TopicFilterOption(name: 'tag:', type: 'tag'),
  TopicFilterOption(name: 'tag-group:', type: 'tag_group'),
  TopicFilterOption(name: 'topic:', type: 'text'),
  TopicFilterOption(name: 'users:', type: 'username'),
  TopicFilterOption(name: 'created-by:', type: 'username_group_list'),
  TopicFilterOption(name: 'group:', type: 'group'),
  TopicFilterOption(name: 'assigned:', type: 'username_group_list'),
  TopicFilterOption(name: 'status:'),
  TopicFilterOption(name: 'status:open'),
  TopicFilterOption(name: 'status:closed'),
  TopicFilterOption(name: 'status:solved'),
  TopicFilterOption(name: 'in:'),
  TopicFilterOption(name: 'in:pinned'),
  TopicFilterOption(name: 'in:watching'),
  TopicFilterOption(name: 'in:bookmarked'),
  TopicFilterOption(name: 'in:untagged'),
  TopicFilterOption(name: 'locale:', type: 'text'),
  TopicFilterOption(name: 'created-after:', type: 'date'),
  TopicFilterOption(name: 'created-before:', type: 'date'),
  TopicFilterOption(name: 'posts-min:', type: 'number'),
  TopicFilterOption(name: 'posts-max:', type: 'number'),
  TopicFilterOption(name: 'views-min:', type: 'number'),
  TopicFilterOption(name: 'views-max:', type: 'number'),
  TopicFilterOption(name: 'votes-min:', type: 'number'),
  TopicFilterOption(name: 'votes-max:', type: 'number'),
  TopicFilterOption(name: 'order:'),
  TopicFilterOption(name: 'order:activity'),
  TopicFilterOption(name: 'order:votes'),
];

Future<({ShellController shell, FakeDiscourseApi api})> fixture(
  WidgetTester tester, {
  Size size = desktop,
  List<TopicCategory> categories = const [parent, child, sibling, other],
  List<SidebarTag> knownTags = tags,
  Map<String, List<TopicCategory>> categorySearches = const {},
  Completer<void>? filterOptionsGate,
  Completer<void>? tagSearchGate,
  List<TopicFilterLookupValue> suggestedTags = const [],
  List<TopicFilterOption> filterOptions = const [
    TopicFilterOption(name: 'status:open', priority: 1),
  ],
}) async {
  final api = FakeDiscourseApi(
    user: user,
    categoryList: categories,
    categorySiteTopTags: knownTags,
    categorySearches: categorySearches,
    siteConfigs: const {site: config},
    feeds: const {
      '/latest.json': [],
      '/filter.json': [],
      '/c/product/1.json': [],
      '/c/product/design/2.json': [],
      '/tags/c/product/1/Alpha.json': [],
      '/tags/c/product/design/2/Alpha.json': [],
    },
    filterOptionsByPath: {'/filter.json': filterOptions},
    feedGates: {'/filter.json': ?filterOptionsGate},
    filterTagSearchGate: tagSearchGate,
    filterTagSearches: {'': suggestedTags},
    categoryFilterTagSearches: const {
      (1, ''): [
        TopicFilterLookupValue(name: 'Alpha', description: '8'),
        TopicFilterLookupValue(name: 'Beta', description: '20'),
      ],
      (2, ''): [TopicFilterLookupValue(name: 'Alpha', description: '4')],
    },
  );
  await pumpShell(
    tester,
    size,
    instances: [
      instance(
        'meta.discourse.org',
        title: 'Discourse Meta',
      ).copyWith(user: user, config: config),
    ],
    authenticator: FakeAuthenticator()..keys[site] = 'key',
    api: api,
  );
  final shell = ShellScope.read(tester.element(primaryMainContent));
  await shell.forumSettings.setShared(
    const SharedAppearance(
      font: ForumFont.openSans,
      interfaceFont: ForumFont.openSans,
    ),
  );
  await tester.pumpAndSettle();
  return (shell: shell, api: api);
}

Finder row(String label) => find.descendant(
  of: find.byType(InstanceSidebar),
  matching: find.widgetWithText(DSidebarMenuButton, label),
);
Finder get field => find.byKey(const ValueKey('topic-filter-input'));
TextField textField(WidgetTester tester) => tester.widget<TextField>(
  find.descendant(of: field, matching: find.byType(TextField)),
);

const _screenCorner = 55.0;

double footRadius(WidgetTester tester, Finder sheet) {
  final surface = tester.widget<Material>(
    find.descendant(of: sheet, matching: find.byType(Material)).first,
  );
  return (surface.borderRadius as BorderRadius).bottomLeft.x;
}

Finder get _searchFiltersSheet =>
    find.byKey(const ValueKey('search-feed-filter-sheet'));
Finder get _searchEditor => find.byKey(const ValueKey('forum-search-input'));

void _expectSearchFilterViewport(WidgetTester tester) {
  final rect = tester.getRect(_searchFiltersSheet);
  expect(rect.left, 0);
  expect(rect.right, 390);
  expect(rect.top, greaterThan(tester.getRect(_searchEditor).bottom));
  expect(
    rect.bottom,
    lessThanOrEqualTo(
      tester.view.physicalSize.height / tester.view.devicePixelRatio -
          tester.view.viewInsets.bottom / tester.view.devicePixelRatio +
          1,
    ),
  );
}

Future<void> _expandSearchFilters(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: _searchFiltersSheet,
      matching: find.byKey(const ValueKey('sheet-drag-handle')),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openFilters(WidgetTester tester) async {
  final filterButton = find
      .byKey(const ValueKey('global-search-scope-forum'))
      .hitTestable();
  if (filterButton.evaluate().isNotEmpty) {
    await tester.tap(filterButton);
    await tester.pumpAndSettle();
    return;
  }
  final search = find
      .byKey(const ValueKey('mobile-search-button'))
      .hitTestable();
  if (search.evaluate().isNotEmpty) {
    await tester.tap(search);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search-scope-forum')));
  } else {
    await tester.tap(
      find.descendant(
        of: primaryMainContent,
        matching: find.byKey(const ValueKey('topic-list-filter')),
      ),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    const keyboard = MethodChannel('org.discourse.native/keyboard');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          keyboard,
          (_) async => throw MissingPluginException(),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(keyboard, null),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('org.discourse.native/notification_opens'),
          (_) async => null,
        );
  });
  setUpAll(() async {
    final fonts =
        jsonDecode(await rootBundle.loadString('FontManifest.json'))
            as List<dynamic>;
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
    'sidebar browses children, leaf siblings, and toggles one selected scope',
    (tester) async {
      final (shell: shell, api: _) = await fixture(tester);
      await tester.tap(row('Product'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, 1);
      expect(row('Support'), findsOneWidget);
      expect(row('Design'), findsOneWidget);
      expect(row('Development'), findsOneWidget);
      expect(
        tester.widget<DSidebarMenuButton>(row('Product')).isActive,
        isTrue,
      );
      expect(
        tester.widget<DSidebarMenuButton>(row('Topics')).isActive,
        isFalse,
      );
      await tester.tap(row('Design'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, 2);
      expect(row('Development'), findsOneWidget);
      await tester.tap(row('Alpha'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, 2);
      expect(shell.topicListContent?.tagName, 'Alpha');
      expect(tester.widget<DSidebarMenuButton>(row('Alpha')).isActive, isTrue);
      expect(
        tester.widget<DSidebarMenuButton>(row('Design')).isActive,
        isFalse,
      );
      await tester.tap(row('Alpha'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.tagName, isNull);
      await tester.tap(row('Design'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, isNull);
      expect(row('Support'), findsOneWidget);
      expect(tester.widget<DSidebarMenuButton>(row('Topics')).isActive, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'section headings retain typography and alignment across scopes at $scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final (shell: shell, api: _) = await fixture(
          tester,
          size: const Size(1440, 1400),
        );

        ({TextStyle style, Size size, double left}) heading(String label) {
          final text = find.descendant(
            of: find.byType(InstanceSidebar),
            matching: find.text(label),
          );
          final paragraph = tester.renderObject<RenderParagraph>(text);
          return (
            style: paragraph.text.style!,
            size: Size(
              paragraph.getMaxIntrinsicWidth(double.infinity),
              paragraph.size.height,
            ),
            left: tester.getTopLeft(text).dx,
          );
        }

        final categories = heading('Categories');
        final tagHeading = heading('Tags');
        await capture(tester, 'sidebar-headings-root-$scale');
        await tester.tap(row('Product'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(row('Alpha'));
        await tester.pumpAndSettle();
        await tester.tap(row('Alpha'));
        await tester.pumpAndSettle();
        await capture(tester, 'sidebar-headings-selected-$scale');
        expect(heading('Categories'), categories);
        expect(heading('Tags'), tagHeading);

        await tester.ensureVisible(row('Alpha'));
        await tester.pumpAndSettle();
        await tester.tap(row('Alpha'));
        await tester.pumpAndSettle();
        expect(shell.topicListContent?.tagName, isNull);
        expect(heading('Tags'), tagHeading);
        await tester.ensureVisible(row('Product'));
        await tester.pumpAndSettle();
        await tester.tap(row('Product'));
        await tester.pumpAndSettle();
        expect(shell.topicListContent?.categoryId, isNull);
        expect(heading('Categories'), categories);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'an uncached selected tag stays visible and tags are ordered by actual usage',
    (tester) async {
      final (shell: shell, api: _) = await fixture(tester);
      final suggestions = await shell.searchFilterTags(siteUrl: site, term: '');
      expect(suggestions.map((item) => item.name), ['Beta', 'Alpha']);
      shell.selectTopicListTag('Uncached');
      await tester.pumpAndSettle();
      expect(row('Uncached'), findsOneWidget);
      expect(
        tester.widget<DSidebarMenuButton>(row('Uncached')).isActive,
        isTrue,
      );
      expect(
        tester.widget<DSidebarMenuButton>(row('Topics')).isActive,
        isFalse,
      );
      await tester.tap(row('Uncached'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.tagName, isNull);
      expect(tester.widget<DSidebarMenuButton>(row('Topics')).isActive, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a list tag picker round-trips names that differ from URL slugs',
    (tester) async {
      const tag = SidebarTag(id: 12, name: 'User experience', slug: 'ux');
      final (shell: shell, api: _) = await fixture(tester, knownTags: [tag]);
      for (var selection = 0; selection < 2; selection++) {
        await tester.tap(
          find.descendant(
            of: primaryMainContent,
            matching: find.byKey(const ValueKey('topic-list-tag-filter')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic-filter-suggestion-0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('topic-filter-done-tags')));
        await tester.pumpAndSettle();
        expect(
          shell.topicListContent?.tagNames,
          selection == 0 ? [tag.name] : <String>[],
        );
        expect(
          tester.widget<DSidebarMenuButton>(row(tag.name)).isActive,
          selection == 0,
        );
      }
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a searched category outside the cached tree becomes a reusable scope',
    (tester) async {
      const remoteParent = TopicCategory(
        id: 10,
        name: 'Knowledge',
        slug: 'knowledge',
        color: '222222',
      );
      const remote = TopicCategory(
        id: 20,
        name: 'Remote leaf',
        slug: 'remote',
        color: '777777',
        parentCategoryId: 10,
      );
      final (shell: shell, api: _) = await fixture(
        tester,
        categorySearches: {
          'remote': [remoteParent, remote],
        },
      );
      await openFilters(tester);
      await tester.enterText(field, 'category:remote');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remote leaf  in Knowledge'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, 20);
      expect(
        shell.filterCategoriesFor(site).map((item) => item.id),
        containsAll([10, 20]),
      );
      expect(
        tester.widget<DSidebarMenuButton>(row('Remote leaf')).isActive,
        isTrue,
      );
      await openFilters(tester);
      expect(find.text('Category: Remote leaf'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'category navigation from Start and Messages opens the focused tab list',
    (tester) async {
      final (shell: shell, api: _) = await fixture(tester);
      shell.selectTopicListCategory(child);
      await tester.pumpAndSettle();
      final originalTab = shell.activeTabId!;
      final originalRoute = shell.currentContent;
      shell.openContentInNewTab(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();
      final startTab = shell.activeTabId;
      await tester.tap(row('Support'));
      await tester.pumpAndSettle();
      expect(shell.activeTabId, startTab);
      expect(shell.topicListContent?.categoryId, 4);
      expect(
        shell.currentWorkspace?.tabById(originalTab)?.currentContent,
        originalRoute,
      );
      await tester.tap(row('Messages'));
      await tester.pumpAndSettle();
      await tester.tap(row('Product'));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isTopicListFilter, isTrue);
      expect(shell.currentContent?.isMessages, isFalse);
      expect(shell.topicListContent?.categoryId, 1);
      expect(
        shell.currentWorkspace?.tabById(originalTab)?.currentContent,
        originalRoute,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'scope tokens count, stage replacement, drill by keyboard and clear the live list',
    (tester) async {
      final (shell: shell, api: _) = await fixture(tester);
      shell.selectTopicListCategory(parent);
      shell.selectTopicListTag('Alpha');
      await tester.pumpAndSettle();
      expect(find.text('Filters · 2'), findsOneWidget);
      await openFilters(tester);
      expect(find.text('Category: Product'), findsOneWidget);
      expect(find.text('Tags: Alpha'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('topic-filter-token-edit-0')));
      await tester.pumpAndSettle();
      expect(textField(tester).controller!.text, 'category:');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic-filter-category-into-1')),
        findsNothing,
      );
      expect(find.text('Design'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Category: Design'), findsOneWidget);
      expect(
        shell.topicListContent?.categoryId,
        1,
        reason: 'selection is staged until Apply',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, 2);
      expect(shell.topicListContent?.tagName, 'Alpha');
      await openFilters(tester);
      await clearMenu(tester);
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.categoryId, isNull);
      expect(shell.topicListContent?.tagName, isNull);
      expect(
        find.descendant(of: primaryMainContent, matching: find.text('Filters')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('closing a staged replacement reopens the applied scopes', (
    tester,
  ) async {
    final (shell: shell, api: _) = await fixture(tester);
    shell.selectTopicListCategory(parent);
    await tester.pumpAndSettle();
    await openFilters(tester);
    await tester.tap(find.byKey(const ValueKey('topic-filter-token-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'category:design');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design  in Product'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(shell.topicListContent?.categoryId, 1);
    await openFilters(tester);
    expect(find.text('Category: Product'), findsOneWidget);
    expect(find.text('Category: Design'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('mobile scopes leave Messages and select the Topics surface', (
    tester,
  ) async {
    final (shell: shell, api: _) = await fixture(tester, size: phone);
    expect(shell.mobileNavigationEnabled, isTrue);
    shell.selectMobileDestination(
      MobileTab.messages,
      const SidebarDestination(
        id: 'messages',
        label: 'Messages',
        icon: DIcons.inbox,
      ),
    );
    await tester.pumpAndSettle();
    shell.changeSidebarScope(categoryId: parent.id);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(shell.topicListContent?.categoryId, 1);
    expect(shell.currentContent?.isMessages, isFalse);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('filter sheets open without margins on $platform', (
      tester,
    ) async {
      for (final (scope, tagCount) in [
        ('category', 30),
        ('tag', 30),
        ('tag', 0),
        ('all', 30),
      ]) {
        final tagSearchGate = scope == 'tag' ? Completer<void>() : null;
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        final (shell: shell, api: _) = await fixture(
          tester,
          size: phone,
          categories: [
            for (var i = 1; i <= 30; i++)
              TopicCategory(
                id: i,
                name: 'Category $i',
                slug: 'category-$i',
                color: '3188CC',
              ),
          ],
          knownTags: [
            for (var i = 1; i <= tagCount; i++)
              SidebarTag(id: i, name: 'Tag $i', slug: 'tag-$i', count: i),
          ],
          filterOptions: filterMenuOptions,
          tagSearchGate: tagSearchGate,
          suggestedTags: [
            if (tagCount > 0)
              const TopicFilterLookupValue(name: 'Popular', description: '99'),
          ],
        );
        await shell.forumSettings.setShared(const SharedAppearance());
        await tester.pumpAndSettle();
        final trigger = find.descendant(
          of: primaryMainContent,
          matching: find.byKey(
            ValueKey(
              scope == 'all' ? 'topic-list-filter' : 'topic-list-$scope-filter',
            ),
          ),
        );
        if (scope == 'all') {
          await openFilters(tester);
        } else {
          await tester.tap(trigger);
        }
        final sheet = scope == 'all'
            ? _searchFiltersSheet
            : find.byType(DSheetContent);
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (sheet.evaluate().isNotEmpty) {
            expect(
              tester.getRect(sheet).left,
              0,
              reason: '$scope, $tagCount tags, frame $frame',
            );
            expect(tester.getRect(sheet).width, phone.width);
          }
        }
        await capture(tester, '$scope-$tagCount-$platform-flat-loading');
        Rect? loadingSheet;
        Rect? loadingField;
        if (tagSearchGate != null) {
          expect(find.bySemanticsLabel('Finding tags…'), findsOneWidget);
          expect(find.text('No results found'), findsNothing);
          expect(find.text('Tag 30', findRichText: true), findsNothing);
          loadingSheet = tester.getRect(sheet);
          loadingField = tester.getRect(field);
          // Reopening has cached vocabulary but still awaits its tag rows.
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(sheet, findsNothing);
          await tester.tap(trigger);
          for (var frame = 0; frame < 30; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(tester.getRect(sheet).left, 0);
          expect(tester.getRect(sheet).bottom, phone.height);
        }
        tagSearchGate?.complete();
        await tester.pumpAndSettle();
        if (tagSearchGate != null) {
          expect(tester.getRect(sheet), loadingSheet);
          expect(tester.getRect(field), loadingField);
          expect(find.bySemanticsLabel('Finding tags…'), findsNothing);
          if (tagCount > 0) {
            expect(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('topic-filter-suggestion-0')),
                    matching: find.text('Popular', findRichText: true),
                  )
                  .hitTestable(),
              findsOneWidget,
            );
          } else {
            expect(find.text('No results found'), findsOneWidget);
          }
        }
        await capture(tester, '$scope-$tagCount-$platform-flat-opening');
        if (scope == 'all') {
          _expectSearchFilterViewport(tester);
          expect(
            tester.getSize(sheet).height,
            inInclusiveRange(phone.height * .4, phone.height * .6),
          );
        } else if (scope == 'tag' && tagCount == 0) {
          expect(tester.getRect(sheet).left, 0);
          expect(tester.getRect(sheet).right, phone.width);
          expect(tester.getRect(sheet).bottom, phone.height);
        } else {
          expect(tester.getRect(sheet).left, 0);
          expect(tester.getRect(sheet).bottom, phone.height);
          expect(tester.getRect(sheet).height, closeTo(phone.height * .55, 1));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    }, variant: TargetPlatformVariant.only(platform));

    if (platform == TargetPlatform.iOS) {
      testWidgets('Filters use the keyboard inset of the sheet beneath them', (
        tester,
      ) async {
        final (shell: shell, api: _) = await fixture(
          tester,
          size: phone,
          filterOptions: filterMenuOptions,
        );
        await shell.forumSettings.setShared(const SharedAppearance());
        await tester.pumpAndSettle();
        await openFilters(tester);
        final editor = find.descendant(
          of: _searchEditor,
          matching: find.byType(EditableText),
        );
        final originalEditor = tester.element(editor);
        final originalTop = tester.getTopLeft(_searchEditor).dy;
        expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
        await sendKeyboardFrame(tester);
        for (final keyboard in [45.0, 100.0, 180.0, 300.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.getTopLeft(_searchEditor).dy, closeTo(originalTop, 1));
        }
        await tester.pumpAndSettle();
        _expectSearchFilterViewport(tester);
        expect(tester.element(editor), same(originalEditor));
        expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('async Filters keep their resting height on $platform (flat)', (
      tester,
    ) async {
      final gate = Completer<void>();
      final (shell: shell, api: _) = await fixture(
        tester,
        size: phone,
        filterOptions: filterMenuOptions,
        filterOptionsGate: gate,
      );
      await shell.forumSettings.setShared(const SharedAppearance());
      await tester.pumpAndSettle();
      await openFilters(tester);
      final sheet = _searchFiltersSheet;
      for (var frame = 0; frame < 24; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (sheet.evaluate().isNotEmpty) {
          expect(tester.getRect(sheet).left, 0);
        }
      }
      await tester.pumpAndSettle();
      _expectSearchFilterViewport(tester);
      final resting = tester.getRect(sheet);
      expect(tester.getRect(sheet).left, 0);
      gate.complete();
      for (var frame = 0; frame < 24; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(sheet, findsOneWidget);
        expect(tester.getRect(sheet), resting);
        expect(tester.getRect(sheet).left, 0);
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet), resting);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
      'focusing a filter keeps the search header in place on $platform',
      (tester) async {
        final (shell: shell, api: _) = await fixture(
          tester,
          size: phone,
          filterOptions: filterMenuOptions,
        );
        await shell.forumSettings.setShared(const SharedAppearance());
        await tester.pumpAndSettle();
        await openFilters(tester);
        final searchTop = tester.getTopLeft(_searchEditor).dy;
        await tester.tap(field);
        await tester.pump();
        for (final keyboard in [100.0, 200.0, 300.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getTopLeft(_searchEditor).dy, closeTo(searchTop, 1));
        }
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        _expectSearchFilterViewport(tester);
        expect(textField(tester).focusNode!.hasFocus, isTrue);
        final list = find.descendant(
          of: _searchFiltersSheet,
          matching: find.byType(DCommandList<String>),
        );
        expect(
          tester.getRect(list).bottom,
          lessThanOrEqualTo(phone.height - 300),
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      'Search filters scroll at full height and accept backdrop swipes on $platform (flat)',
      (tester) async {
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        final (shell: shell, api: _) = await fixture(
          tester,
          size: const Size(390, 700),
          filterOptions: filterMenuOptions,
        );
        await shell.forumSettings.setShared(const SharedAppearance());
        await tester.pumpAndSettle();
        await openFilters(tester);
        final sheet = _searchFiltersSheet;
        await _expandSearchFilters(tester);
        final results = find.descendant(
          of: find.byType(DCommandList<String>),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(results).position;
        _expectSearchFilterViewport(tester);
        _expectSearchFilterViewport(tester);
        expect(position.maxScrollExtent, greaterThan(100));
        await tester.fling(results, const Offset(0, -60), 800);
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(0));
        _expectSearchFilterViewport(tester);
        await tester.tapAt(Offset(8, tester.getRect(sheet).top - 4));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        await openFilters(tester);
        final opened = tester.getRect(sheet);
        final above = Offset(opened.center.dx, opened.top - 4);
        final short = await tester.startGesture(above);
        await short.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 150));
        await short.moveBy(const Offset(0, 32));
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.getRect(sheet).top, greaterThan(opened.top));
        await short.up();
        await tester.pumpAndSettle();
        expect(tester.getRect(sheet), opened);
        await tester.dragFrom(above, const Offset(0, 220));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      'expanded filters preserve focus and their query on $platform (flat)',
      (tester) async {
        debugDisableShadows = false;
        addTearDown(() => debugDisableShadows = true);
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        final (shell: shell, api: _) = await fixture(
          tester,
          size: phone,
          filterOptions: filterMenuOptions,
        );
        await shell.forumSettings.setShared(
          const SharedAppearance(
            font: ForumFont.openSans,
            interfaceFont: ForumFont.openSans,
          ),
        );
        await shell.forumSettings.setThemeMode(site, AppThemeMode.dark);
        await tester.pumpAndSettle();
        await openFilters(tester);
        final sheet = _searchFiltersSheet;
        await _expandSearchFilters(tester);
        expect(tester.getRect(sheet).width, phone.width);
        _expectSearchFilterViewport(tester);
        expect(textField(tester).focusNode!.hasFocus, isFalse);
        final results = find.descendant(
          of: find.byType(DCommandList<String>),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(results.first).position;
        final expandedTop = tester.getRect(sheet).top;
        _expectSearchFilterViewport(tester);
        await capture(tester, 'filter-$platform-flat-expanded');
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        _expectSearchFilterViewport(tester);
        expect(tester.getRect(sheet).top, closeTo(expandedTop, 1));
        expect(position.extentAfter, closeTo(0, 1));
        await capture(tester, 'filter-$platform-flat-inset');
        final reverse = await tester.startGesture(
          tester.getCenter(results.first),
        );
        await reverse.moveBy(const Offset(0, 40));
        await reverse.moveBy(const Offset(0, 6));
        await tester.pump();
        await tester.pump();
        final distance = position.extentAfter;
        expect(distance, inExclusiveRange(0, 40));
        await reverse.moveBy(const Offset(0, 6));
        await tester.pump();
        expect(position.extentAfter, greaterThan(distance));
        await reverse.up();
        await tester.pumpAndSettle();
        _expectSearchFilterViewport(tester);
        await tester.enterText(field, 'posted');
        tester.view.viewInsets = FakeViewPadding(
          bottom: 300 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(tester.getRect(sheet).left, 0);
        expect(tester.getRect(sheet).right, phone.width);
        expect(footRadius(tester, sheet), _screenCorner);
        expect(
          tester.getRect(results.first).bottom,
          lessThanOrEqualTo(phone.height - 300),
        );
        expect(textField(tester).controller!.text, 'posted');
        await capture(tester, 'filter-$platform-flat-keyboard');
        expect(tester.takeException(), isNull);
        debugDisableShadows = true;
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final size in [desktop, phone]) {
    testWidgets(
      'compact filters stay usable at $size and 200 percent text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final (shell: shell, api: _) = await fixture(tester, size: size);
        shell.selectTopicListCategory(parent);
        shell.selectTopicListTag('Alpha');
        await tester.pumpAndSettle();
        await shell.forumSettings.setThemeMode(
          site,
          size == phone ? AppThemeMode.dark : AppThemeMode.light,
        );
        await tester.pumpAndSettle();
        await openFilters(tester);
        if (size == phone) {
          await tester.drag(
            find.descendant(
              of: _searchFiltersSheet,
              matching: find.byKey(const ValueKey('sheet-drag-handle')),
            ),
            const Offset(0, -350),
          );
          await tester.pumpAndSettle();
        }
        await capture(
          tester,
          size == phone ? 'filters-phone-large' : 'filters-desktop-large',
        );
        await clearMenu(tester);
        await tester.pumpAndSettle();
        expect(shell.topicListContent?.categoryId, isNull);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        size == phone ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }

  testWidgets(
    'a phone category sheet lines its rows up as the mockup draws them',
    (tester) async {
      await fixture(
        tester,
        size: phone,
        categories: const [
          TopicCategory(
            id: 1,
            name: 'baking',
            slug: 'baking',
            color: 'F0A500',
            topicCount: 13,
          ),
          TopicCategory(
            id: 2,
            name: 'bread',
            slug: 'bread',
            color: 'F0A500',
            parentCategoryId: 1,
          ),
          TopicCategory(
            id: 3,
            name: 'design',
            slug: 'design',
            color: '9B59B6',
            styleType: 'icon',
            icon: 'star',
            topicCount: 3,
          ),
          TopicCategory(
            id: 4,
            name: 'management',
            slug: 'management',
            color: '6B8E23',
            readRestricted: true,
            topicCount: 332,
          ),
        ],
      );
      await tester.tap(
        find.descendant(
          of: primaryMainContent,
          matching: find.byKey(const ValueKey('topic-list-category-filter')),
        ),
      );
      await tester.pumpAndSettle();
      final sheet = find.byType(DSheetContent);
      Finder inSheet(Finder finder) =>
          find.descendant(of: sheet, matching: finder);

      // The search is a capsule over the rows, with no rule between them.
      expect(
        tester
            .widget<DInputGroup>(
              find.ancestor(of: field, matching: find.byType(DInputGroup)),
            )
            .variant,
        DInputGroupVariant.quiet,
      );
      expect(inSheet(find.byType(DSeparator)), findsNothing);

      // Names start together whatever their mark, a lock included.
      final names = [
        for (final name in ['baking', 'design', 'management'])
          tester.getRect(inSheet(find.textContaining(name))).left,
      ];
      expect(names.toSet(), hasLength(1), reason: '$names');

      // Counts end together, with or without a way into the category.
      final counts = [
        for (final count in ['13', '3', '332'])
          tester.getRect(inSheet(find.text(count))).right,
      ];
      expect(counts.toSet(), hasLength(1), reason: '$counts');
      expect(
        tester.widget<Text>(inSheet(find.text('13'))).style!.fontSize,
        closeTo(15, .1),
      );
      expect(
        tester.getSize(
          find.byKey(const ValueKey('topic-filter-category-into-1')),
        ),
        const Size.square(34),
      );

      // A phone has no keys for a highlight to show the place of.
      final firstRow = tester.widget<Container>(
        find
            .ancestor(
              of: inSheet(find.textContaining('baking')),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (firstRow.decoration as BoxDecoration?)?.color,
        Colors.transparent,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final size in [desktop, phone]) {
    testWidgets(
      'picking a category keeps the list on screen while the filter closes '
      'at $size',
      (tester) async {
        final (shell: shell, api: _) = await fixture(tester, size: size);
        await tester.tap(
          find.descendant(
            of: primaryMainContent,
            matching: find.byKey(const ValueKey('topic-list-category-filter')),
          ),
        );
        await tester.pumpAndSettle();
        final popup = find.byWidgetPredicate(
          (widget) =>
              widget is DSheetContent ||
              widget is DPopoverContent &&
                  widget.semanticLabel == 'Filter topics',
        );
        Finder inPopup(String text) => find.descendant(
          of: popup,
          matching: find.textContaining(text, findRichText: true),
        );
        expect(inPopup('Product'), findsOneWidget);
        await tester.tap(inPopup('Support'));
        var closingFrames = 0;
        for (; popup.evaluate().isNotEmpty; closingFrames++) {
          final reason = 'closing frame $closingFrames';
          expect(inPopup('Product'), findsOneWidget, reason: reason);
          expect(inPopup('Category: Support'), findsNothing, reason: reason);
          expect(inPopup('Apply'), findsNothing, reason: reason);
          expect(closingFrames, lessThan(100));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(popup, findsNothing);
        await tester.pumpAndSettle();
        expect(shell.topicListContent?.categoryId, other.id);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        size == phone ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }
}

Future<void> capture(WidgetTester tester, String name) async {
  final directory = Platform.environment['SIDEBAR_FILTER_REVIEW_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final view = tester.binding.renderViews.first;
    final builder = ui.SceneBuilder();
    view.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(
      view.size.width.round(),
      view.size.height.round(),
    );
    scene.dispose();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File(
      '$directory/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> clearMenu(WidgetTester tester) async {
  final remove = find.byKey(const ValueKey('topic-filter-token-remove-0'));
  while (remove.evaluate().isNotEmpty) {
    await tester.tap(remove);
    await tester.pumpAndSettle();
  }
  final back = find.byKey(const ValueKey('search-back-to-results'));
  if (back.evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('topic-filter-apply')));
  } else {
    await tester.tap(back);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
  }
  await tester.pumpAndSettle();
}
