import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/category_directory.dart';
import 'package:discourse_native/src/models/category_sidebar.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_tracking_state.dart';
import 'package:discourse_native/src/shell/app_text_scale.dart';
import 'package:discourse_native/src/shell/categories_page.dart';
import 'package:discourse_native/src/shell/content_reading_lane.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_category_path_selector.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart';
import 'support/skeleton_expectations.dart';

const Size _viewport = Size(1200, 900);

Future<ShellController> _loadCategories(
  FakeDiscourseApi api, {
  bool connected = false,
  bool waitForCategories = true,
  bool mobileNavigation = false,
}) async {
  final site = instance('meta.discourse.org', title: 'Discourse Meta').copyWith(
    user: connected ? const DiscourseUser(id: 7, username: 'joffreyj') : null,
  );
  final authenticator = FakeAuthenticator();
  if (connected) authenticator.keys[site.url] = 'test-key';
  final controller = ShellController(
    instanceStore: FakeInstanceStore([site]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
    mobileNavigationEnabled: mobileNavigation,
  );
  addTearDown(controller.dispose);

  await controller.load();
  if (waitForCategories) {
    await controller.loadCategories(site.url);
    for (
      var attempt = 0;
      attempt < 20 && !controller.categoryFeedFor(site.url).loaded;
      attempt++
    ) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.categoryFeedFor(site.url).loaded, isTrue);
  } else {
    unawaited(controller.loadCategories(site.url));
  }

  final categories =
      controller.categorySidebarSectionFor(site.url) ??
      buildCategorySidebarSection(categories: const [], connected: connected);
  controller.selectDestination(
    categories.destinations.singleWhere(
      (destination) => destination.id == 'all-categories',
    ),
  );
  return controller;
}

Future<void> _pumpPage(
  WidgetTester tester,
  ShellController controller, {
  double width = 1100,
  Size size = _viewport,
  ShellLayout layout = ShellLayout.expanded,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ContentSettingsScope(
      controller: controller.appSettings,
      child: ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => AppTextScaleRegion(
            controller: controller.appSettings,
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: size.height,
                child: MainContent(layout: layout),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

class _PendingCategoriesApi extends FakeDiscourseApi {
  _PendingCategoriesApi() : super(feeds: const {'/latest.json': []});

  Completer<CategoryLoadResult> categoriesGate =
      Completer<CategoryLoadResult>();

  @override
  Future<CategoryLoadResult> loadCategories({
    required String siteUrl,
    String? apiKey,
    String? clientId,
    int page = 1,
  }) => page == 1
      ? categoriesGate.future
      : super.loadCategories(
          siteUrl: siteUrl,
          apiKey: apiKey,
          clientId: clientId,
          page: page,
        );
}

Finder _row(int categoryId) => find.byKey(ValueKey('category-row-$categoryId'));

Map<String, dynamic> _unreadMessage(int topicId, int categoryId) => {
  'topic_id': topicId,
  'message_type': 'unread',
  'payload': {
    'highest_post_number': 50,
    'last_read_post_number': 1,
    'notification_level': 2,
    'category_id': categoryId,
  },
};

Map<String, dynamic> _readMessage(int topicId) => {
  'topic_id': topicId,
  'message_type': 'read',
  'payload': {'last_read_post_number': 50},
};

/// Distinct elements rebuilt by [action], in the page and in the whole app.
Future<({int page, int total})> _rebuiltElements(
  Future<void> Function() action,
) async {
  final page = <Element>{};
  final total = <Element>{};
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    previous?.call(element, builtOnce);
    total.add(element);
    var inPage = element.widget is CategoriesPage;
    if (!inPage) {
      element.visitAncestorElements((ancestor) {
        inPage = ancestor.widget is CategoriesPage;
        return !inPage;
      });
    }
    if (inPage) page.add(element);
  };
  try {
    await action();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return (page: page.length, total: total.length);
}

String? _unreadBadge(WidgetTester tester, int categoryId) => tester
    .widget<DPlaceCard>(
      find.descendant(of: _row(categoryId), matching: find.byType(DPlaceCard)),
    )
    .unreadCount;

Future<void> _selectScope(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DSelect<CategoryDirectoryScope>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, mobile, layout, size, backToBeta) in [
    ('desktop', false, ShellLayout.expanded, _viewport, true),
    // A phone's Back rewinds the page, not which list was last on screen.
    ('phone', true, ShellLayout.compact, const Size(390, 844), false),
  ]) {
    testWidgets('only the list the tab came from is marked on $name', (
      tester,
    ) async {
      const beta = TopicCategory(id: 2, name: 'Beta', color: '222222');
      const gamma = TopicCategory(id: 3, name: 'Gamma', color: '333333');
      final controller = await _loadCategories(
        FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'Alpha', color: '111111'),
            beta,
            gamma,
          ],
        ),
        mobileNavigation: mobile,
      );
      await _pumpPage(
        tester,
        controller,
        width: size.width,
        size: size,
        layout: layout,
      );
      Iterable<int> marked() => [1, 2, 3].where(
        (id) => tester
            .widget<DPlaceCard>(
              find.descendant(of: _row(id), matching: find.byType(DPlaceCard)),
            )
            .selected,
      );
      Future<void> showDirectory() async {
        controller.selectDestination(
          controller
              .categorySidebarSectionFor(controller.currentInstance!.url)!
              .destinations
              .singleWhere((item) => item.id == 'all-categories'),
        );
        await tester.pumpAndSettle();
      }

      Future<void> goBack() async {
        expect(controller.focusedTabContext.handleBack(), isTrue);
        await tester.pumpAndSettle();
      }

      expect(marked(), isEmpty);

      controller.openCategory(beta);
      await tester.pumpAndSettle();
      await showDirectory();
      expect(marked(), [2]);

      await tester.tap(_row(3));
      await tester.pumpAndSettle();
      expect(controller.currentContent?.categoryId, 3);
      await showDirectory();
      expect(marked(), [3]);

      await goBack();
      await goBack();
      expect(marked(), backToBeta ? [2] : [3]);

      controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();
      await showDirectory();
      expect(marked(), isEmpty);
    });
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('directory controls use reference scaling on $platform', (
      tester,
    ) async {
      final controller = await _loadCategories(FakeDiscourseApi());
      for (final (appScale, platformScale, height, textSize) in [
        (AppTextScale.percent100, 1.0, 36.0, 14.0),
        (AppTextScale.percent125, 2.0, 67.5, 35.0),
      ]) {
        await controller.appSettings.setTextScale(appScale);
        tester.platformDispatcher.textScaleFactorTestValue = platformScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpPage(tester, controller);
        final filter = find.byKey(
          const ValueKey(('category-scope', 'https://meta.discourse.org')),
        );
        expect(tester.getSize(filter).height, height);
        final label = find
            .descendant(of: filter, matching: find.byType(Text))
            .first;
        final context = tester.element(label);
        expect(
          MediaQuery.textScalerOf(
            context,
          ).scale(DefaultTextStyle.of(context).style.fontSize!),
          textSize,
        );
        expect(tester.takeException(), isNull);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  group('loading', () {
    for (final (size, platform, layout) in [
      (const Size(390, 844), TargetPlatform.iOS, ShellLayout.compact),
      (const Size(1440, 1200), TargetPlatform.macOS, ShellLayout.expanded),
    ]) {
      testWidgets('category skeleton fills the page at $size on $platform', (
        tester,
      ) async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = platform;
        final semantics = tester.ensureSemantics();
        try {
          final api = _PendingCategoriesApi();
          final controller = await _loadCategories(
            api,
            waitForCategories: false,
          );
          await controller.appSettings.setLimitContentSize(true);

          await _pumpPage(
            tester,
            controller,
            size: size,
            width: size.width,
            layout: layout,
            settle: false,
          );

          expect(
            controller.categoryFeedFor(controller.currentInstance!.url).loading,
            isTrue,
          );
          expectSkeletonFillsViewport(
            tester,
            label: 'Loading categories',
            bottom: size.height - 16,
          );
          expect(find.bySemanticsLabel('Loading categories'), findsOneWidget);
          final region = tester.getRect(find.byType(DSkeletonRegion));
          if (platform == TargetPlatform.macOS) {
            expect(
              region.width,
              lessThanOrEqualTo(ContentReadingLane.maxWidth),
            );
            expect(region.center.dx, closeTo(size.width / 2, 1));
          }

          api.categoriesGate.complete(
            CategoryLoadResult(const [
              TopicCategory(id: 30, name: 'Support', color: '0088CC'),
            ]),
          );
          await tester.pumpAndSettle();

          expect(find.byType(DSkeletonRegion), findsNothing);
          expect(_row(30), findsOneWidget);

          api.categoriesGate = Completer<CategoryLoadResult>();
          final refresh = controller.loadCategories(
            controller.currentInstance!.url,
            force: true,
          );
          await tester.pump();
          expect(find.byType(DSkeletonRegion), findsNothing);
          expect(_row(30), findsOneWidget);

          api.categoriesGate.complete(
            CategoryLoadResult(const [
              TopicCategory(id: 30, name: 'Support', color: '0088CC'),
            ]),
          );
          await refresh;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      });
    }

    testWidgets(
      'category skeleton becomes the empty state and returns on refresh',
      (tester) async {
        final api = _PendingCategoriesApi();
        final controller = await _loadCategories(api, waitForCategories: false);
        await _pumpPage(tester, controller, settle: false);
        expect(find.byType(DSkeletonRegion), findsOneWidget);

        api.categoriesGate.complete(CategoryLoadResult(const []));
        await tester.pumpAndSettle();
        expect(find.byType(DSkeletonRegion), findsNothing);
        expect(find.text('No categories yet'), findsOneWidget);

        api.categoriesGate = Completer<CategoryLoadResult>();
        final refresh = controller.loadCategories(
          controller.currentInstance!.url,
          force: true,
        );
        await tester.pump();
        expect(find.byType(DSkeletonRegion), findsOneWidget);
        expect(find.text('No categories yet'), findsNothing);

        api.categoriesGate.complete(CategoryLoadResult(const []));
        await refresh;
        await tester.pumpAndSettle();
        expect(find.byType(DSkeletonRegion), findsNothing);
        expect(find.text('No categories yet'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'category skeleton becomes the error state and returns on retry',
      (tester) async {
        final api = _PendingCategoriesApi();
        final controller = await _loadCategories(api, waitForCategories: false);
        await _pumpPage(tester, controller, settle: false);
        expect(find.byType(DSkeletonRegion), findsOneWidget);

        api.categoriesGate.completeError(StateError('Offline'));
        await tester.pumpAndSettle();
        expect(find.byType(DSkeletonRegion), findsNothing);
        expect(find.text('Try again'), findsOneWidget);

        api.categoriesGate = Completer<CategoryLoadResult>();
        await tester.tap(find.text('Try again'));
        await tester.pump();
        expect(find.byType(DSkeletonRegion), findsOneWidget);
        expect(find.text('Try again'), findsNothing);

        api.categoriesGate.complete(
          CategoryLoadResult(const [
            TopicCategory(id: 30, name: 'Support', color: '0088CC'),
          ]),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DSkeletonRegion), findsNothing);
        expect(_row(30), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('retrying a failed refresh replaces cached categories', (
      tester,
    ) async {
      final api = _PendingCategoriesApi();
      api.categoriesGate.complete(
        CategoryLoadResult(const [
          TopicCategory(id: 30, name: 'Deleted category', color: '0088CC'),
        ]),
      );
      final controller = await _loadCategories(api);
      final siteUrl = controller.currentInstance!.url;
      await _pumpPage(tester, controller);
      expect(_row(30), findsOneWidget);

      api.categoriesGate = Completer<CategoryLoadResult>();
      final refresh = controller.loadCategories(siteUrl, force: true);
      await tester.pump();
      api.categoriesGate.completeError(StateError('Refresh failed'));
      await refresh;
      await tester.pumpAndSettle();
      expect(_row(30), findsOneWidget);

      api.categoriesGate = Completer<CategoryLoadResult>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      api.categoriesGate.complete(
        CategoryLoadResult(const [
          TopicCategory(id: 40, name: 'Fresh category', color: '0088CC'),
        ]),
      );
      await tester.pumpAndSettle();

      expect(_row(40), findsOneWidget);
      expect(_row(30), findsNothing);
      expect(find.text('Retry'), findsNothing);
    });
  });

  group('category directory', () {
    testWidgets(
      'shows destination cards in server order and keeps private and muted categories',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: [
            TopicCategory(
              id: 30,
              name: 'Alerts',
              color: 'F15A24',
              slug: 'alerts',
              readRestricted: true,
              featuredTopics: [
                CategoryFeaturedTopic(
                  id: 101,
                  title: 'Old pinned topic',
                  slug: 'old',
                  pinned: true,
                  activityAt: DateTime(2020),
                ),
                CategoryFeaturedTopic(
                  id: 102,
                  title: 'Latest topic',
                  slug: 'latest',
                  activityAt: DateTime.now().subtract(const Duration(hours: 2)),
                ),
              ],
            ),
            const TopicCategory(
              id: 31,
              name: 'Child',
              color: 'DD4411',
              slug: 'child',
              parentCategoryId: 30,
            ),
            const TopicCategory(
              id: 10,
              name: 'Muted',
              color: '999999',
              slug: 'muted',
              topicCount: 9,
              descriptionExcerpt: '<p>Quiet &amp; calm</p>',
              notificationLevel: CategoryNotificationLevel.muted,
              featuredTopics: [
                CategoryFeaturedTopic(
                  id: 104,
                  title: 'Hidden muted topic',
                  slug: 'hidden',
                ),
              ],
            ),
            const TopicCategory(
              id: 20,
              name: 'Product',
              color: '10AFA0',
              slug: 'product',
              topicCount: 2,
            ),
          ],
        );
        final controller = await _loadCategories(api);
        await _pumpPage(tester, controller);
        expect(_row(31), findsNothing);
        final cardRects = [
          for (final id in [30, 10, 20]) tester.getRect(_row(id)),
        ];
        for (var i = 1; i < cardRects.length; i++) {
          expect(cardRects[i].width, cardRects.first.width);
          expect(
            cardRects[i].top > cardRects[i - 1].top ||
                cardRects[i].left > cardRects[i - 1].left,
            isTrue,
          );
        }
        expect(find.text('Latest topic'), findsNothing);
        expect(find.text('Old pinned topic'), findsNothing);
        expect(find.text('Hidden muted topic'), findsNothing);
        expect(find.byType(DPlaceCard), findsNWidgets(3));
        expect(find.text('2h'), findsOneWidget);
        expect(find.text('9 topics'), findsOneWidget);
        expect(find.text('Quiet & calm'), findsOneWidget);
        expect(find.byType(DAvatar), findsNWidgets(3));
        expect(find.text('0 topics'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(CategoriesPage),
            matching: find.byType(DCard),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'opens category and subcategory feeds and Back restores the directory',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {
            '/latest.json': [],
            '/c/alerts/30.json': [],
            '/c/alerts/child/31.json': [],
          },
          categoryList: const [
            TopicCategory(
              id: 30,
              name: 'Alerts',
              color: 'F15A24',
              slug: 'alerts',
            ),
            TopicCategory(
              id: 31,
              name: 'Child',
              color: 'DD4411',
              slug: 'child',
              parentCategoryId: 30,
            ),
          ],
        );
        final controller = await _loadCategories(api);
        await _pumpPage(tester, controller);
        await tester.tap(find.text('Alerts'));
        await tester.pumpAndSettle();
        expect(controller.currentContent?.feedPath, '/c/alerts/30.json');
        expect(controller.handleBack(canReturnToSidebar: false), isTrue);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('categories-category-filter')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alerts').last);
        await tester.pumpAndSettle();
        expect(_row(30), findsNothing);
        expect(_row(31), findsOneWidget);
        await tester.tap(_row(31));
        await tester.pumpAndSettle();
        expect(controller.currentContent?.feedPath, '/c/alerts/child/31.json');
        expect(controller.handleBack(canReturnToSidebar: false), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(CategoriesPage), findsOneWidget);
      },
    );

    testWidgets(
      'category card is one keyboard action without a featured-topic target',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': [], '/c/alerts/30.json': []},
          categoryList: const [
            TopicCategory(
              id: 30,
              name: 'Alerts',
              slug: 'alerts',
              color: 'F15A24',
              featuredTopics: [
                CategoryFeaturedTopic(
                  id: 101,
                  title: 'Partly read topic',
                  slug: 'partly-read-topic',
                ),
              ],
            ),
          ],
        );
        final controller = await _loadCategories(api);
        final semantics = tester.ensureSemantics();
        try {
          await _pumpPage(tester, controller, width: 390);
          final card = find.byType(DPlaceCard);
          expect(
            tester.getSemantics(card).getSemanticsData().label,
            contains('Alerts'),
          );
          expect(find.text('Partly read topic'), findsNothing);
          final target = find.descendant(
            of: card,
            matching: find.byType(FocusableActionDetector),
          );
          Focus.of(
            tester.element(
              find
                  .descendant(
                    of: target,
                    matching: find.byType(GestureDetector),
                  )
                  .last,
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(controller.currentContent?.categoryId, 30);
          expect(controller.handleBack(canReturnToSidebar: false), isTrue);
          await tester.pumpAndSettle();
          expect(find.byType(CategoriesPage), findsOneWidget);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'search words stay in the category controls and clear in place',
      (tester) async {
        final controller = await _loadCategories(
          FakeDiscourseApi(
            feeds: const {'/latest.json': []},
            categoryList: const [
              TopicCategory(id: 1, name: 'Parent', color: '111111'),
              TopicCategory(
                id: 2,
                name: 'Child',
                parentCategoryId: 1,
                color: '222222',
              ),
            ],
          ),
        );
        final site = controller.currentInstance!.url;
        controller.search.setPageWords(
          site,
          controller.activeTabId,
          'all-categories',
          'Child',
        );
        await _pumpPage(tester, controller);
        expect(_row(1), findsNothing);
        expect(_row(2), findsOneWidget);
        final chip = find.byKey(const ValueKey('categories-search-words'));
        expect(
          find.descendant(of: find.byType(CategoriesPage), matching: chip),
          findsOneWidget,
        );
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(chip, findsNothing);
        expect(_row(1), findsOneWidget);
        expect(_row(2), findsNothing);
        expect(
          controller.search.wordsFor(
            site,
            controller.activeTabId,
            'all-categories',
          ),
          isEmpty,
        );
      },
    );

    testWidgets('search keeps decoded emoji and ignored-token navigation', (
      tester,
    ) async {
      final controller = await _loadCategories(
        FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'Parent', color: '111111'),
            TopicCategory(
              id: 2,
              name: 'Child',
              parentCategoryId: 1,
              color: '222222',
              descriptionExcerpt:
                  '<p>Café &amp; calm <img class="emoji" alt=":sailboat:" /></p>',
            ),
          ],
        ),
      );
      final site = controller.currentInstance!.url;
      await _pumpPage(tester, controller);
      for (final query in ['"sailboat" in:all @reader', 'CHILD CAFÉ']) {
        controller.search.setPageWords(
          site,
          controller.activeTabId,
          'all-categories',
          query,
        );
        await tester.pumpAndSettle();
        expect(_row(1), findsNothing);
        expect(_row(2), findsOneWidget);
        expect(find.text('Café & calm :sailboat:'), findsOneWidget);
      }
      controller.search.setPageWords(
        site,
        controller.activeTabId,
        'all-categories',
        'in:all @reader',
      );
      await tester.pumpAndSettle();
      expect(_row(1), findsOneWidget);
      expect(_row(2), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      testWidgets(
        'owns its page heading on $platform without a duplicate shell header',
        (tester) async {
          final prior = debugDefaultTargetPlatformOverride;
          debugDefaultTargetPlatformOverride = platform;
          try {
            final controller = await _loadCategories(
              FakeDiscourseApi(
                feeds: const {'/latest.json': []},
                categoryList: const [
                  TopicCategory(id: 1, name: 'General', color: '111111'),
                ],
              ),
              mobileNavigation: platform == TargetPlatform.iOS,
            );
            await _pumpPage(
              tester,
              controller,
              size: platform == TargetPlatform.iOS
                  ? const Size(390, 844)
                  : _viewport,
              width: platform == TargetPlatform.iOS ? 390 : 1100,
              layout: platform == TargetPlatform.iOS
                  ? ShellLayout.compact
                  : ShellLayout.expanded,
            );
            expect(
              find.ancestor(
                of: find.text('Categories'),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.header == true &&
                      widget.properties.headingLevel == 1,
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('content-header-separator')),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          } finally {
            debugDefaultTargetPlatformOverride = prior;
          }
        },
      );
    }

    testWidgets('category context menu opens its actual route in a new tab', (
      tester,
    ) async {
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': [], '/c/alerts/30.json': []},
        categoryList: const [
          TopicCategory(
            id: 30,
            name: 'Alerts',
            color: 'F15A24',
            slug: 'alerts',
          ),
        ],
      );
      final controller = await _loadCategories(api);
      await _pumpPage(tester, controller);
      await tester.tap(_row(30), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('Open in new main tab'), findsOneWidget);
      await tester.tap(find.text('Open in new main tab'));
      await tester.pumpAndSettle();
      expect(
        controller.tabsForCurrentForum.any(
          (tab) => tab.contentStack.any((route) => route.categoryId == 30),
        ),
        isTrue,
      );
    });

    testWidgets(
      'With topics uses server totals and retains descendants and read-only categories',
      (tester) async {
        final controller = await _loadCategories(
          FakeDiscourseApi(
            feeds: const {'/latest.json': []},
            categoryList: const [
              TopicCategory(id: 1, name: 'Empty', color: '111111'),
              TopicCategory(
                id: 2,
                name: 'Read only',
                color: '222222',
                permission: 2,
                topicCount: 12,
              ),
              TopicCategory(id: 3, name: 'Parent', color: '333333'),
              TopicCategory(
                id: 4,
                name: 'Child',
                color: '444444',
                parentCategoryId: 3,
                topicCount: 5,
              ),
            ],
          ),
        );
        await _pumpPage(tester, controller);
        await _selectScope(tester, 'With topics');
        expect(_row(1), findsNothing);
        expect(_row(2), findsOneWidget);
        expect(_row(3), findsOneWidget);
        expect(find.text('5 topics'), findsOneWidget);
        await _selectScope(tester, 'All categories');
        expect(_row(1), findsOneWidget);
        await tester.tap(find.byType(DSelect<CategoryDirectoryScope>));
        await tester.pumpAndSettle();
        final select = tester.widget<DSelect<CategoryDirectoryScope>>(
          find.byType(DSelect<CategoryDirectoryScope>),
        );
        expect(
          select.entries
              .whereType<DSelectOption<CategoryDirectoryScope>>()
              .singleWhere(
                (option) => option.value == CategoryDirectoryScope.unread,
              )
              .enabled,
          isFalse,
        );
      },
    );

    testWidgets(
      'Unread waits for the tracking snapshot before trusting live arrivals',
      (tester) async {
        final gate = Completer<void>();
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'General', color: '111111'),
          ],
          trackingStateGate: gate,
          trackingState: TopicTrackingState(const [
            TrackedTopicState(
              topicId: 10,
              categoryId: 1,
              highestPostNumber: 4,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
          ]),
        );
        final controller = await _loadCategories(api, connected: true);
        await _pumpPage(tester, controller);
        FakeSiteTracker.built.single.deliverTopicTracking(const {
          'topic_id': 10,
          'message_type': 'unread',
          'payload': {'highest_post_number': 4, 'category_id': 1},
        });
        await tester.pumpAndSettle();
        expect(
          controller.categoryUnreadTopicCountsFor('https://meta.discourse.org'),
          isNull,
        );
        await tester.tap(find.byType(DSelect<CategoryDirectoryScope>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unread').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('No categories with unread topics'), findsNothing);
        expect(_row(1), findsNothing);
        expect(find.text('Loading…'), findsNothing);
        expect(find.byType(DSkeletonRegion), findsOneWidget);
        expect(
          tester
              .widget<DSkeletonRegion>(find.byType(DSkeletonRegion))
              .semanticsLabel,
          'Loading categories',
        );
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.byType(DSkeletonRegion), findsNothing);
        expect(_row(1), findsOneWidget);
      },
    );

    testWidgets(
      'Unread follows live tracking and ignores muted and new-only topics',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'Unread parent', color: '111111'),
            TopicCategory(
              id: 2,
              name: 'Child',
              color: '222222',
              parentCategoryId: 1,
            ),
            TopicCategory(
              id: 3,
              name: 'Muted',
              color: '333333',
              notificationLevel: CategoryNotificationLevel.muted,
            ),
            TopicCategory(id: 4, name: 'Only new', color: '444444'),
          ],
          trackingState: TopicTrackingState(const [
            TrackedTopicState(
              topicId: 10,
              categoryId: 2,
              highestPostNumber: 4,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
            TrackedTopicState(
              topicId: 11,
              categoryId: 3,
              highestPostNumber: 4,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
            TrackedTopicState(
              topicId: 12,
              categoryId: 4,
              highestPostNumber: 1,
              createdInNewPeriod: true,
            ),
          ]),
        );
        final controller = await _loadCategories(api, connected: true);
        await _pumpPage(tester, controller);
        expect(
          controller.categoryUnreadTopicCountsFor('https://meta.discourse.org'),
          {2: 1, 3: 1},
        );
        expect(
          tester
              .renderObject<RenderParagraph>(find.text('Unread parent'))
              .text
              .style
              ?.fontWeight,
          FontWeight.w700,
        );
        await _selectScope(tester, 'Unread');
        expect(_row(1), findsOneWidget);
        expect(_row(3), findsNothing);
        expect(_row(4), findsNothing);
        FakeSiteTracker.built.single.deliverTopicTracking(const {
          'topic_id': 10,
          'message_type': 'read',
          'payload': {'last_read_post_number': 4},
        });
        await tester.pumpAndSettle();
        expect(_row(1), findsNothing);
        expect(find.text('No categories with unread topics'), findsOneWidget);
      },
    );

    testWidgets(
      'reflows cards at phone and desktop widths and 200 percent text',
      (tester) async {
        final controller = await _loadCategories(
          FakeDiscourseApi(
            feeds: const {'/latest.json': []},
            categoryList: const [
              TopicCategory(
                id: 1,
                name: 'A long category name that wraps with large text',
                color: '111111',
                topicCount: 42000,
                featuredTopics: [
                  CategoryFeaturedTopic(
                    id: 101,
                    title: 'A long latest topic that must fit within the row',
                    slug: 'long',
                  ),
                ],
              ),
              TopicCategory(id: 2, name: 'Two', color: '222222'),
              TopicCategory(id: 3, name: 'Three', color: '333333'),
            ],
          ),
        );
        for (final width in [1100.0, 700.0, 390.0]) {
          await _pumpPage(tester, controller, width: width);
          expect(tester.getSize(_row(1)).width, tester.getSize(_row(2)).width);
          if (width == 390) {
            expect(
              tester.getTopLeft(_row(1)).dy,
              lessThan(tester.getTopLeft(_row(2)).dy),
            );
          } else {
            expect(
              tester.getTopLeft(_row(1)).dy,
              tester.getTopLeft(_row(2)).dy,
            );
            expect(
              tester.getTopLeft(_row(2)).dx - tester.getRect(_row(1)).right,
              closeTo(10, .01),
            );
          }
          expect(tester.takeException(), isNull);
        }
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          await controller.appSettings.setTextScale(AppTextScale.percent200);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      },
    );
  });

  group('paging', () {
    testWidgets(
      'filtered empty pages continue until a matching category is found',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryPages: {
            1: [
              for (var id = 1; id <= 30; id++)
                TopicCategory(id: id, name: 'Empty $id', color: '111111'),
            ],
            2: const [
              TopicCategory(id: 31, name: 'Also empty', color: '222222'),
            ],
            3: const [
              TopicCategory(
                id: 32,
                name: 'With topics',
                color: '333333',
                topicCount: 12,
              ),
            ],
            4: const [],
          },
        );
        final controller = await _loadCategories(api);
        await _pumpPage(tester, controller);
        expect(api.categoryPagesRequested, [1]);
        await _selectScope(tester, 'With topics');
        expect(api.categoryPagesRequested, [1, 2, 3, 4]);
        expect(_row(1), findsNothing);
        expect(_row(32), findsOneWidget);
        expect(find.text('No categories with topics'), findsNothing);
      },
    );

    test('keeps paging after a short page until an empty response', () async {
      final firstPage = [
        for (var id = 1; id <= 20; id++)
          TopicCategory(id: id, name: 'Category $id', color: '0088CC'),
      ];
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        categoryPages: {
          1: firstPage,
          2: const [
            TopicCategory(id: 21, name: 'Category 21', color: '0088CC'),
          ],
          3: const [],
        },
      );
      final controller = await _loadCategories(api);
      final siteUrl = controller.currentInstance!.url;

      expect(controller.categoryFeedFor(siteUrl).categoryIds, [
        for (var id = 1; id <= 20; id++) id,
      ]);

      await controller.loadMoreCategories(siteUrl);

      expect(controller.categoryFeedFor(siteUrl).categoryIds, [
        for (var id = 1; id <= 21; id++) id,
      ]);
      expect(controller.categoryFeedFor(siteUrl).nextPage, 3);
      expect(api.categoryPagesRequested, [1, 2]);

      await controller.loadMoreCategories(siteUrl);

      expect(controller.categoryFeedFor(siteUrl).categoryIds, [
        for (var id = 1; id <= 21; id++) id,
      ]);
      expect(controller.categoryFeedFor(siteUrl).hasMore, isFalse);
      expect(api.categoryPagesRequested, [1, 2, 3]);
    });

    testWidgets(
      'fills a tall viewport until the server returns no categories',
      (tester) async {
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryPages: const {
            1: [TopicCategory(id: 1, name: 'One', color: '111111')],
            2: [TopicCategory(id: 2, name: 'Two', color: '222222')],
            3: [],
          },
        );
        final controller = await _loadCategories(api);

        await _pumpPage(tester, controller);

        expect(api.categoryPagesRequested, [1, 2, 3]);
        expect(_row(1), findsOneWidget);
        expect(_row(2), findsOneWidget);
        expect(
          controller.categoryFeedFor(controller.currentInstance!.url).hasMore,
          isFalse,
        );
      },
    );

    testWidgets(
      'preserves scroll position while appending and exposes lazy rows',
      (tester) async {
        final firstPage = [
          for (var id = 1; id <= 60; id++)
            TopicCategory(id: id, name: 'Category $id', color: '0088CC'),
        ];
        final secondPage = [
          for (var id = 61; id < 80; id++)
            TopicCategory(id: id, name: 'Category $id', color: '0088CC'),
          const TopicCategory(
            id: 80,
            name: 'Category 80',
            color: '0088CC',
            featuredTopics: [
              CategoryFeaturedTopic(
                id: 800,
                title: 'Lazy featured topic',
                slug: 'lazy-featured-topic',
              ),
            ],
          ),
        ];
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryPages: {1: firstPage, 2: secondPage, 3: const []},
        );
        final controller = await _loadCategories(api);
        await controller.appSettings.setLimitContentSize(true);
        final siteUrl = controller.currentInstance!.url;
        final semantics = tester.ensureSemantics();
        try {
          await _pumpPage(tester, controller);

          expect(api.categoryPagesRequested, [1]);
          expect(_row(80), findsNothing);

          final scrollView = tester.widget<CustomScrollView>(
            find.byType(CustomScrollView),
          );
          final scrollController = scrollView.controller!;
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -100),
          );
          await tester.pumpAndSettle();
          final offsetBeforeAppend = scrollController.offset;
          expect(offsetBeforeAppend, greaterThan(0));

          await controller.loadMoreCategories(siteUrl);
          await tester.pumpAndSettle();

          expect(api.categoryPagesRequested, [1, 2]);
          expect(scrollController.offset, offsetBeforeAppend);
          expect(controller.categoryFeedFor(siteUrl).categoryIds.last, 80);
          expect(_row(80), findsNothing);

          final scrollable = find.descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            _row(80),
            500,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();

          expect(_row(80), findsOneWidget);
          expect(
            tester
                .getSemantics(
                  find.descendant(
                    of: _row(80),
                    matching: find.byType(DPlaceCard),
                  ),
                )
                .getSemanticsData()
                .label,
            contains('Category 80'),
          );
          expect(find.text('Lazy featured topic'), findsNothing);
          expect(api.categoryPagesRequested, [1, 2, 3]);
          expect(controller.categoryFeedFor(siteUrl).hasMore, isFalse);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'stops automatic paging once rows overflow and keeps distant rows lazy',
      (tester) async {
        final secondPage = [
          for (var id = 2; id <= 51; id++)
            TopicCategory(id: id, name: 'Category $id', color: '0088CC'),
        ];
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryPages: {
            1: const [
              TopicCategory(id: 1, name: 'Category 1', color: '0088CC'),
            ],
            2: secondPage,
            3: const [
              TopicCategory(id: 52, name: 'Not loaded yet', color: '0088CC'),
            ],
          },
        );
        final controller = await _loadCategories(api);

        await _pumpPage(tester, controller);

        expect(api.categoryPagesRequested, [1, 2]);
        expect(
          controller
              .categoryFeedFor(controller.currentInstance!.url)
              .categoryIds
              .last,
          51,
        );
        expect(_row(51), findsNothing);
        expect(_row(52), findsNothing);
        expect(
          controller.categoryFeedFor(controller.currentInstance!.url).nextPage,
          3,
        );
      },
    );

    testWidgets('paging resumes when live tracking empties the Unread scope', (
      tester,
    ) async {
      final firstPage = [
        for (var id = 1; id <= 60; id++)
          TopicCategory(id: id, name: 'Category $id', color: '0088CC'),
      ];
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        categoryPages: {
          1: firstPage,
          2: const [TopicCategory(id: 61, name: 'Later', color: '0088CC')],
          3: const [],
        },
        trackingState: TopicTrackingState([
          for (var id = 1; id <= 60; id++)
            TrackedTopicState(
              topicId: 1000 + id,
              categoryId: id,
              highestPostNumber: 4,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
        ]),
      );
      final controller = await _loadCategories(api, connected: true);
      await controller.appSettings.setLimitContentSize(true);
      await _pumpPage(tester, controller);
      await _selectScope(tester, 'Unread');
      expect(api.categoryPagesRequested, [1]);

      for (var id = 1; id <= 60; id++) {
        FakeSiteTracker.built.single.deliverTopicTracking(
          _readMessage(1000 + id),
        );
      }
      await tester.pumpAndSettle();

      expect(api.categoryPagesRequested, [1, 2, 3]);
      expect(find.text('No categories with unread topics'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('shell notifications', () {
    for (final (name, size, platform) in [
      ('phone', phone, TargetPlatform.iOS),
      ('mac', desktop, TargetPlatform.macOS),
    ]) {
      testWidgets('$name page rebuilds only for what a notification changed', (
        tester,
      ) async {
        const site = 'https://meta.discourse.org';
        const user = DiscourseUser(id: 7, username: 'joffreyj');
        final categories = [
          for (var id = 1; id <= 12; id++)
            TopicCategory(
              id: id,
              name: 'Category $id',
              slug: 'c$id',
              color: '0088cc',
            ),
        ];
        await pumpShell(
          tester,
          size,
          instances: [
            instance('meta.discourse.org', title: 'Meta').copyWith(user: user),
          ],
          authenticator: FakeAuthenticator()..keys[site] = 'key',
          api: FakeDiscourseApi(
            user: user,
            feeds: const {'/latest.json': []},
            categoryList: categories,
            trackingState: TopicTrackingState(const [
              TrackedTopicState(
                topicId: 50,
                categoryId: 1,
                highestPostNumber: 4,
                lastReadPostNumber: 1,
                notificationLevel: 2,
              ),
            ]),
          ),
        );
        await tester.pumpAndSettle();
        final shell = ShellScope.read(tester.element(primaryMainContent));
        await shell.loadCategories(site);
        await tester.pumpAndSettle();
        shell.selectDestination(
          shell
              .categorySidebarSectionFor(site)!
              .destinations
              .singleWhere((d) => d.id == 'all-categories'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CategoriesPage), findsOneWidget);
        expect(_unreadBadge(tester, 1), '1');

        final notified = await _rebuiltElements(() async {
          shell.notifyPluginStateChanged();
          await tester.pump();
        });
        final tracked = await _rebuiltElements(() async {
          FakeSiteTracker.built.single.deliverTopicTracking(
            _unreadMessage(900, 1),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 1));
        });
        expect(_unreadBadge(tester, 1), '2');

        // ignore: avoid_print
        print(
          'PERF_PROOF categories-page ${name}_notify_page_elements='
          '${notified.page}',
        );
        // ignore: avoid_print
        print(
          'PERF_PROOF categories-page ${name}_notify_total_elements='
          '${notified.total}',
        );
        // ignore: avoid_print
        print(
          'PERF_PROOF categories-page ${name}_tracking_page_elements='
          '${tracked.page}',
        );
        expect(notified.page, 0);
        expect(tracked.page, lessThanOrEqualTo(67));
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('a taller window pages on without a notification', (
      tester,
    ) async {
      const site = 'https://meta.discourse.org';
      const user = DiscourseUser(id: 7, username: 'joffreyj');
      final api = FakeDiscourseApi(
        user: user,
        feeds: const {'/latest.json': []},
        categoryPages: {
          1: [
            for (var id = 1; id <= 60; id++)
              TopicCategory(
                id: id,
                name: 'Category $id',
                slug: 'c$id',
                color: '0088cc',
              ),
          ],
          2: const [
            TopicCategory(
              id: 61,
              name: 'Later',
              slug: 'later',
              color: '0088cc',
            ),
          ],
          3: const [],
        },
      );
      await pumpShell(
        tester,
        const Size(1440, 500),
        instances: [
          instance('meta.discourse.org', title: 'Meta').copyWith(user: user),
        ],
        authenticator: FakeAuthenticator()..keys[site] = 'key',
        api: api,
      );
      await tester.pumpAndSettle();
      final shell = ShellScope.read(tester.element(primaryMainContent));
      await shell.loadCategories(site);
      await tester.pumpAndSettle();
      shell.selectDestination(
        shell
            .categorySidebarSectionFor(site)!
            .destinations
            .singleWhere((d) => d.id == 'all-categories'),
      );
      await tester.pumpAndSettle();
      expect(api.categoryPagesRequested, [1]);

      tester.view.physicalSize = const Size(1440, 9000);
      await tester.pumpAndSettle();

      expect(api.categoryPagesRequested, [1, 2, 3]);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a card follows live tracking in the All scope', (
      tester,
    ) async {
      final controller = await _loadCategories(
        FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'Parent', color: '111111'),
            TopicCategory(
              id: 2,
              name: 'Child',
              color: '222222',
              parentCategoryId: 1,
            ),
            TopicCategory(id: 3, name: 'Quiet', color: '333333'),
          ],
          trackingState: TopicTrackingState(const [
            TrackedTopicState(
              topicId: 10,
              categoryId: 2,
              highestPostNumber: 4,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
          ]),
        ),
        connected: true,
      );
      await _pumpPage(tester, controller);
      final tracker = FakeSiteTracker.built.single;
      expect(_unreadBadge(tester, 1), '1');
      expect(_unreadBadge(tester, 3), isNull);

      tracker.deliverTopicTracking(_unreadMessage(11, 2));
      await tester.pumpAndSettle();
      expect(_unreadBadge(tester, 1), '2');
      expect(_unreadBadge(tester, 3), isNull);

      tracker.deliverTopicTracking(_unreadMessage(12, 3));
      await tester.pumpAndSettle();
      expect(_unreadBadge(tester, 3), '1');

      for (final topicId in [10, 11]) {
        tracker.deliverTopicTracking(_readMessage(topicId));
      }
      await tester.pumpAndSettle();
      expect(_unreadBadge(tester, 1), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a merged category list redraws the cards', (tester) async {
      const site = 'https://meta.discourse.org';
      final controller = await _loadCategories(
        FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'Original', color: '111111'),
          ],
          categorySearches: const {
            'renamed': [TopicCategory(id: 1, name: 'Renamed', color: '111111')],
          },
        ),
        connected: true,
      );
      await _pumpPage(tester, controller);
      expect(find.text('Original'), findsOneWidget);
      final originalCategories = _pathCategories(tester);

      await controller.searchFilterCategories(siteUrl: site, term: 'renamed');
      await tester.pumpAndSettle();

      expect(find.text('Renamed'), findsOneWidget);
      expect(find.text('Original'), findsNothing);
      expect(_pathCategories(tester), isNot(same(originalCategories)));
    });

    testWidgets('a site config loaded on resume updates the nesting limit', (
      tester,
    ) async {
      const site = 'https://meta.discourse.org';
      final siteConfigs = <String, SiteConfig>{};
      final controller = await _loadCategories(
        FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          categoryList: const [
            TopicCategory(id: 1, name: 'General', color: '111111'),
          ],
          siteConfigs: siteConfigs,
        ),
      );
      await _pumpPage(tester, controller);
      int nesting() => tester
          .widget<TopicCategoryPathSelector>(
            find.byType(TopicCategoryPathSelector),
          )
          .maxCategoryNesting;
      expect(nesting(), 2);
      final categories = _pathCategories(tester);

      siteConfigs[site] = SiteConfig.fromSettings(const {
        'max_category_nesting': 3,
      });
      controller.setForeground(false);
      controller.setForeground(true);
      await tester.pumpAndSettle();

      expect(nesting(), 3);
      expect(_pathCategories(tester), same(categories));
    });
  });
}

List<TopicCategory> _pathCategories(WidgetTester tester) => tester
    .widget<TopicCategoryPathSelector>(find.byType(TopicCategoryPathSelector))
    .categories;
