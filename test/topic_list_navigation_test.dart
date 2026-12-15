import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/category_sidebar.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/list_link.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/sidebar_tag.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_filter.dart';
import 'package:discourse_native/src/models/topic_tracking_state.dart';
import 'package:discourse_native/src/shell/adaptive_shell.dart';
import 'package:discourse_native/src/shell/content_reading_lane.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/open_link.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_create_button.dart';
import 'package:discourse_native/src/shell/topic_list_bottom_bar.dart';
import 'package:discourse_native/src/shell/topic_list_filter_bar.dart';
import 'package:discourse_native/src/shell/topic_list_navigation.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/button_surface.dart';
import 'support/fakes.dart';

const _legacyTotals = NotificationTotals(
  topicTrackingNew: 1054,
  topicTrackingUnread: 5,
);

const _unifiedTotals = NotificationTotals(topicTrackingNew: 1059);

const _user = DiscourseUser(
  id: 7,
  username: 'sam',
  unifiedNewEnabled: true,
  sidebarShowCountOfNewItems: true,
);

const _latestTopic = Topic(id: 1, title: 'Latest topic', slug: 'latest-topic');

const _allNewTopic = Topic(
  id: 2,
  title: 'All new activity',
  slug: 'all-new-activity',
);

const _newTopic = Topic(id: 3, title: 'New topic only', slug: 'new-topic-only');

const _newReply = Topic(id: 4, title: 'New reply only', slug: 'new-reply-only');

const _topYearTopic = Topic(id: 6, title: 'Top this year', slug: 'top-year');

const _topWeekTopic = Topic(id: 7, title: 'Top this week', slug: 'top-week');

const _popularTopic = Topic(id: 8, title: 'Popular topic', slug: 'popular');

const _unseenTopic = Topic(
  id: 9,
  title: 'Unseen untracked reply',
  slug: 'unseen-untracked-reply',
  highestPostNumber: 3,
  lastReadPostNumber: 1,
);

void main() {
  setUpAll(() async {
    await (FontLoader('TopicListReview')
          ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
        .load();
  });
  for (final count in [0, 7]) {
    testWidgets(
      'feed overflow has round ends on hover and open with $count topics',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              body: RepaintBoundary(
                key: const ValueKey('topic-list-production-review'),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: TopicFeedMenu(
                    mode: TopicListMode.latest,
                    maxVisibleViews: 1,
                    unreadCount: count,
                    onSelected: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final trigger = find.byKey(const ValueKey('topic-list-feed-menu'));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(trigger));
        await tester.pumpAndSettle();
        await _captureProductionRow(
          tester,
          Platform.environment['TOPIC_LIST_CAPTURE_DIR'],
          'feed-overflow-hover-$count',
        );
        for (final open in [false, true]) {
          if (open) {
            await tester.tap(trigger);
            await tester.pumpAndSettle();
            expect(find.byType(DDropdownMenuContent), findsOneWidget);
          }
          final size = tester.getSize(trigger);
          if (count == 0) {
            expect(size.width, size.height);
          } else {
            expect(
              find.descendant(of: trigger, matching: find.text('$count')),
              findsOneWidget,
            );
            expect(size.width, greaterThan(size.height));
          }
          final surface = buttonSurface(tester, of: trigger);
          expect(surface.color.a, greaterThan(0));
          final radius = surface.borderRadius;
          for (final corner in [
            radius.topLeft,
            radius.topRight,
            radius.bottomLeft,
            radius.bottomRight,
          ]) {
            expect(corner.x, greaterThanOrEqualTo(size.height / 2));
            expect(corner.y, greaterThanOrEqualTo(size.height / 2));
          }
        }
      },
    );
  }
  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
  ]) {
    testWidgets('refresh keeps the $platform topic header stable each frame', (
      tester,
    ) async {
      tester.view.physicalSize = Size(
        platform == TargetPlatform.macOS ? 1100 : 390,
        844,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gates = <String, Completer<void>>{};
      final setup = await _controller(feedGates: gates);
      final controller = setup.controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ShellScope(
          controller: controller,
          child: MaterialApp(
            theme: AppTheme.light.copyWith(platform: platform),
            home: Scaffold(
              body: MainContent(
                layout: platform == TargetPlatform.macOS
                    ? ShellLayout.expanded
                    : ShellLayout.compact,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('topic-list-navigation'));
      final views = find.byKey(
        ValueKey(
          platform == TargetPlatform.macOS
              ? 'topic-list-view-switch'
              : 'topic-list-feed-menu',
        ),
      );
      final headerRect = tester.getRect(header);
      final viewsRect = tester.getRect(views);
      final labels = find.descendant(of: views, matching: find.byType(Text));
      final visibleLabels = tester
          .widgetList<Text>(labels)
          .map((t) => t.data)
          .toList();
      setup.api.feeds['/latest.json'] = const [
        Topic(id: 91, title: 'Refreshed topic', slug: 'refreshed-topic'),
      ];
      final gate = gates['/latest.json'] = Completer<void>();
      final refresh = controller.refreshCurrentTab();
      for (var frame = 0; frame < 12; frame++) {
        if (frame == 6) gate.complete();
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getRect(header), headerRect, reason: 'frame $frame');
        expect(tester.getRect(views), viewsRect, reason: 'frame $frame');
        expect(
          tester.widgetList<Text>(labels).map((t) => t.data).toList(),
          visibleLabels,
          reason: 'frame $frame',
        );
      }
      await refresh;
      await tester.pumpAndSettle();
      expect(find.text('Refreshed topic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets('topics list uses the mockup quiet picker row in '
        '${theme.brightness.name}', (tester) async {
      const baking = TopicCategory(
        id: 21,
        name: 'baking',
        slug: 'baking',
        color: 'F5AB00',
      );
      const breads = TopicCategory(
        id: 22,
        name: 'Breads',
        slug: 'breads',
        parentCategoryId: 21,
        color: '9464B8',
      );
      final setup = await _controller(
        config: const SiteConfig(taggingEnabled: true),
        categoryList: const [baking, breads],
        extraFeeds: const {
          '/c/baking/21.json': [_latestTopic],
        },
      );
      addTearDown(setup.controller.dispose);
      setup.controller.selectDestination(
        buildCategoryDestination(
          baking,
          categoriesById: const {21: baking, 22: breads},
        ),
      );
      tester.view.physicalSize = const Size(1100, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(
            theme: theme.copyWith(
              platform: TargetPlatform.macOS,
              textTheme: Platform.environment['TOPIC_LIST_CAPTURE_DIR'] == null
                  ? theme.textTheme
                  : theme.textTheme.apply(fontFamily: 'TopicListReview'),
            ),
            home: const Scaffold(
              body: RepaintBoundary(
                key: ValueKey('topic-list-capture'),
                child: MainContent(layout: ShellLayout.expanded),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final feed = find.byKey(const ValueKey('topic-list-feed-menu'));
      expect(tester.widget<DButton>(feed).variant, DButtonVariant.ghost);
      expect(
        tester
            .widget<DToggle>(
              find.byKey(const ValueKey('topic-list-view-latest')),
            )
            .pressed,
        isTrue,
      );
      expect(tester.getSize(feed).height, 26);
      final tag = find.byKey(const ValueKey('topic-list-tag-filter'));
      expect(tester.widget<DButton>(tag).variant, DButtonVariant.quiet);
      expect(
        buttonSurface(tester, of: tag).color,
        DTokens.of(tester.element(tag)).foreground.withValues(alpha: .05),
      );
      final group = find.ancestor(
        of: find.byKey(const ValueKey('topic-list-category-filter')),
        matching: find.byWidgetPredicate(
          (widget) => widget is DButtonGroup && widget.quiet,
        ),
      );
      expect(group, findsOneWidget);
      expect(tester.widget<DButtonGroup>(group).quietSelected, isTrue);
      final category = find
          .descendant(of: group, matching: find.byType(DButton))
          .first;
      expect(buttonSurface(tester, of: category).color.a, 0);
      expect(buttonSurface(tester, of: category).borderColor.a, 0);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: category, matching: find.text('baking')),
      );
      expect(paragraph.text.style!.fontWeight, FontWeight.w500);
      expect(paragraph.text.style!.fontSize, 12.5);
      final directory = Platform.environment['TOPIC_LIST_CAPTURE_DIR'];
      if (directory != null) {
        await tester.runAsync(() async {
          final image = await tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('topic-list-capture')),
              )
              .toImage(pixelRatio: 2);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File(
              '$directory/topics-list-${theme.brightness.name}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await tester.tap(feed);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-list-popular')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('production view row remains reachable across available widths', (
    tester,
  ) async {
    const support = TopicCategory(
      id: 42,
      name: 'Support',
      slug: 'support',
      color: '0088CC',
    );
    final setup = await _controller(
      config: const SiteConfig(taggingEnabled: true),
      categoryList: const [support],
      trackingState: TopicTrackingState([
        const TrackedTopicState(
          topicId: 90,
          categoryId: 99,
          createdInNewPeriod: true,
        ),
        const TrackedTopicState(
          topicId: 91,
          categoryId: 99,
          highestPostNumber: 2,
          lastReadPostNumber: 1,
          notificationLevel: 2,
        ),
        for (var id = 10; id <= 12; id++)
          TrackedTopicState(
            topicId: id,
            categoryId: 42,
            createdInNewPeriod: true,
          ),
        for (var id = 13; id <= 16; id++)
          TrackedTopicState(
            topicId: id,
            categoryId: 42,
            highestPostNumber: 2,
            lastReadPostNumber: 1,
            notificationLevel: 2,
          ),
      ]),
      extraFeeds: const {
        '/c/support/42.json': [_latestTopic],
      },
    );
    addTearDown(setup.controller.dispose);
    setup.controller.selectDestination(
      buildCategoryDestination(support, categoriesById: const {42: support}),
    );
    addTearDown(tester.view.reset);
    final directory = Platform.environment['TOPIC_LIST_CAPTURE_DIR'];
    final name = Platform.environment['TOPIC_LIST_REVIEW_NAME'] ?? 'production';
    final measurements = <String>[
      'platform,viewport,row_max,switch_max,remaining,switch_width,views,category_y,tag_y,switch_y,one_row',
    ];
    for (final scenario in [
      for (final width in [
        1100.0,
        760.0,
        680.0,
        600.0,
        560.0,
        520.0,
        480.0,
        440.0,
        390.0,
        340.0,
      ])
        (platform: TargetPlatform.macOS, width: width),
      (platform: TargetPlatform.iOS, width: 390.0),
    ]) {
      final mobile = scenario.platform == TargetPlatform.iOS;
      final size = Size(scenario.width, mobile ? 844 : 520);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(
        top: mobile ? 44 : 0,
        bottom: mobile ? 34 : 0,
      );
      tester.view.viewPadding = FakeViewPadding(
        top: mobile ? 44 : 0,
        bottom: mobile ? 34 : 0,
      );
      final base = mobile ? AppTheme.dark : AppTheme.light;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('topic-list-production-review'),
          child: ShellScope(
            controller: setup.controller,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: base.copyWith(
                platform: scenario.platform,
                textTheme: base.textTheme.apply(fontFamily: 'TopicListReview'),
              ),
              home: DTouchTargets(
                child: Scaffold(
                  body: SafeArea(
                    child: MainContent(
                      layout: mobile
                          ? ShellLayout.compact
                          : ShellLayout.expanded,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(TopicListFilterBar);
      // A phone's view is its one pill.
      final switcher = find.byKey(
        ValueKey(mobile ? 'topic-list-feed-menu' : 'topic-list-view-switch'),
      );
      final category = find.byKey(const ValueKey('topic-list-category-filter'));
      final tag = find.byKey(const ValueKey('topic-list-tag-filter'));
      final switches = tester.getRect(switcher);
      final categoryBounds = tester.getRect(category);
      final tagBounds = tester.getRect(tag);
      final row = tester.renderObject<RenderBox>(
        find.descendant(of: bar, matching: find.byType(DFitRow)).first,
      );
      final layout = mobile
          ? null
          : tester.renderObject<RenderBox>(
              find
                  .descendant(
                    of: find.byType(TopicFeedMenu),
                    matching: find.byType(LayoutBuilder),
                  )
                  .first,
            );
      final toggles = find
          .descendant(of: switcher, matching: find.byType(DToggle))
          .evaluate()
          .length;
      final oneRow =
          (switches.center.dy - categoryBounds.center.dy).abs() < 1 &&
          (switches.center.dy - tagBounds.center.dy).abs() < 1;
      final remaining = DFitRow.availableWidthOf(
        tester.element(find.byType(TopicFeedMenu)),
      );
      if (!mobile && (scenario.width == 560 || scenario.width == 520)) {
        expect(
          oneRow,
          isTrue,
          reason:
              'At ${scenario.width}: remaining=$remaining, views=$toggles, switch=$switches, category=$categoryBounds, tag=$tagBounds',
        );
        expect(switches.width, lessThanOrEqualTo(remaining! + 1));
      }
      measurements.add(
        '${scenario.platform.name},${scenario.width},${row.constraints.maxWidth},${layout?.constraints.maxWidth},$remaining,${switches.width},$toggles,${categoryBounds.top},${tagBounds.top},${switches.top},$oneRow',
      );
      for (final rect in [switches, categoryBounds, tagBounds]) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
      }
      expect(
        mobile
            ? find.descendant(of: switcher, matching: find.text('Latest'))
            : find.byKey(const ValueKey('topic-list-view-latest')),
        findsOneWidget,
      );
      if (toggles <= 1) {
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('topic-list-feed-menu')),
            matching: find.text('7'),
          ),
          findsOneWidget,
        );
      }
      expect(
        tester.takeException(),
        isNull,
        reason: '${scenario.platform} at ${scenario.width}px',
      );
      final filename =
          '$name-${scenario.platform.name}-${scenario.width.toInt()}';
      await _captureProductionRow(tester, directory, filename);
      if (mobile) {
        await tester.tap(find.byKey(const ValueKey('topic-list-feed-menu')));
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsOneWidget);
        for (final (entry, count) in [
          ('new-all', '7'),
          ('new-topics', '3'),
          ('new-replies', '4'),
          ('unread', '4'),
        ]) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('topic-list-$entry')),
              matching: find.text(count),
            ),
            findsOneWidget,
          );
        }
        await _captureProductionRow(tester, directory, '$filename-overflow');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    }
    if (directory != null) {
      await tester.runAsync(
        () => File(
          '$directory/$name-layout.csv',
        ).writeAsString('${measurements.join('\n')}\n'),
      );
    }
  });

  const sortableModes = [
    TopicListMode.latest,
    TopicListMode.topWeekly,
    TopicListMode.popular,
  ];
  for (final display in TopicListDisplayMode.values) {
    testWidgets(
      '$display fields request server sorting and cycle back to default',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final setup = await _controller(
          extraFeeds: {
            for (final mode in sortableModes)
              for (final column in ['category', 'posts', 'activity'])
                for (final ascending in [false, true])
                  ContentRoute.topicList(mode)
                      .withTopicListSort(column, ascending: ascending)
                      .feedPath!: ascending
                      ? [_latestTopic, _popularTopic]
                      : [_popularTopic, _latestTopic],
          },
        );
        final controller = setup.controller;
        addTearDown(controller.dispose);
        await controller.appSettings.setTopicListMode(display);
        for (final mode in sortableModes) {
          final source = ContentRoute.topicList(mode);
          await controller.selectTopicListMode(mode);
          await tester.pumpWidget(
            ShellScope(
              controller: controller,
              child: MaterialApp(
                theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
                home: const Scaffold(
                  body: MainContent(layout: ShellLayout.expanded),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.ancestor(
              of: find.text('Last reply'),
              matching: find.byType(DButton),
            ),
            findsNothing,
          );
          expect(
            find.ancestor(
              of: find.text('Topic'),
              matching: find.byType(DButton),
            ),
            findsNothing,
          );
          for (final (column, label, value) in [
            ('posts', 'Replies', '0 replies'),
            ('activity', 'Activity', '—'),
          ]) {
            final header = find.byKey(ValueKey('topic-sort-$column')).first;
            for (final ascending in [false, true]) {
              await tester.tap(header);
              await tester.pumpAndSettle();
              expect(
                setup.api.feedPaths.last,
                source.withTopicListSort(column, ascending: ascending).feedPath,
                reason: mode.name,
              );
              expect(
                controller.currentFeed?.topicIds,
                ascending ? [1, 8] : [8, 1],
              );
              expect(controller.currentTopicListMode, mode, reason: mode.name);
              expect(
                tester.widget<DButton>(header).semanticLabel,
                '$value, sort by $label, '
                '${ascending ? 'ascending' : 'descending'}',
              );
            }
            await tester.tap(header);
            await tester.pumpAndSettle();
            expect(controller.topicListContent?.topicListOrder, isNull);
            expect(controller.topicListContent?.topicListAscending, isFalse);
            expect(controller.currentTopicListMode, mode, reason: mode.name);
            expect(
              tester.widget<DButton>(header).semanticLabel,
              '$value, sort by $label, unsorted',
            );
          }
          expect(tester.takeException(), isNull, reason: mode.name);
        }
      },
    );
  }

  test('sorting preserves the open reader and category/tag filters', () async {
    const category = TopicCategory(
      id: 42,
      name: 'Support',
      slug: 'support',
      color: '3188CC',
    );
    const path = '/tags/c/support/42/design.json';
    final setup = await _controller(
      categoryList: [category],
      extraFeeds: {
        '/c/support/42.json': [_latestTopic],
        path: [_latestTopic],
        '$path?order=posts': [_latestTopic],
      },
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.selectTopicListCategory(category);
    await Future<void>.delayed(Duration.zero);
    controller.selectTopicListTag('design');
    await Future<void>.delayed(Duration.zero);
    controller.openTopicFromList(_latestTopic);
    await controller.sortTopicList('posts');
    expect(controller.currentContent?.topicId, _latestTopic.id);
    expect(controller.topicListContent?.categoryId, category.id);
    expect(controller.topicListContent?.tagNames, ['design']);
    expect(controller.topicListContent?.topicListOrder, 'posts');
    expect(setup.api.feedPaths.last, '$path?order=posts');
    final requests = setup.api.feedPaths.length;
    await controller.sortTopicList('last-poster');
    expect(setup.api.feedPaths.length, requests);
  });

  test(
    'applying a category scope uses its current canonical name and path',
    () async {
      const original = TopicCategory(
        id: 42,
        name: 'Support',
        slug: 'support',
        color: '3188CC',
      );
      const renamed = TopicCategory(
        id: 42,
        name: 'Help',
        slug: 'help',
        color: 'AA5500',
      );
      final setup = await _controller(
        categoryList: [original],
        extraFeeds: {
          '/c/help/42.json': [_popularTopic],
        },
      );
      final controller = setup.controller;
      addTearDown(controller.dispose);
      final site = controller.currentInstance!.url;
      await controller.loadCategories(site);
      controller.store.put(site, renamed);
      expect(controller.filterCategoriesFor(site).single.slug, 'support');

      await controller.applyTopicListFilterQuery('category:42');

      expect(controller.topicListContent?.feedPath, '/c/help/42.json');
      expect(controller.topicListContent?.title, 'Help');
      expect(setup.api.feedPaths.last, '/c/help/42.json');
      expect(controller.currentFeed?.topicIds, [_popularTopic.id]);
    },
  );

  for (final submit in [false, true]) {
    test(
      '${submit ? 'submitting' : 'applying'} an empty filter query preserves '
      '${submit ? 'scope and resets sorting' : 'sorting and clears scope'}',
      () async {
        const category = TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '3188CC',
        );
        final setup = await _controller(
          categoryList: [category],
          extraFeeds: {
            '/c/support/42.json': [_latestTopic],
            '/tags/c/support/42/design.json': [_latestTopic],
            '/tags/c/support/42/design.json?order=posts': [_latestTopic],
            '/latest.json?order=posts': [_popularTopic],
            '/latest.json?category=42&tags%5B%5D=design&match_all_tags=true': [
              _latestTopic,
            ],
          },
        );
        final controller = setup.controller;
        addTearDown(controller.dispose);
        await controller.loadCategories(controller.currentInstance!.url);
        controller.selectTopicListCategory(category);
        await controller.focusedTabContext.loadFeed(
          controller.topicListContent!.id,
        );
        controller.selectTopicListTag('design');
        await controller.focusedTabContext.loadFeed(
          controller.topicListContent!.id,
        );
        await controller.sortTopicList('posts');
        expect(controller.topicListContent?.categoryId, category.id);
        expect(controller.topicListContent?.tagNames, ['design']);
        expect(controller.topicListContent?.topicListOrder, 'posts');

        if (submit) {
          await controller.submitTopicFilter('  ');
        } else {
          await controller.focusedTabContext.applyTopicListFilterQuery('  ');
        }

        expect(controller.currentTopicListMode, TopicListMode.latest);
        expect(controller.topicListContent?.isAdvancedTopicFilter, isFalse);
        expect(controller.topicListContent?.categoryId, submit ? 42 : null);
        expect(
          controller.topicListContent?.tagNames,
          submit ? ['design'] : <String>[],
        );
        expect(
          controller.topicListContent?.topicListOrder,
          submit ? null : 'posts',
        );
        expect(
          setup.api.feedPaths.last,
          submit
              ? '/latest.json?category=42&tags%5B%5D=design&match_all_tags=true'
              : '/latest.json?order=posts',
        );
        expect(controller.currentFeed?.topicIds, submit ? [1] : [8]);
      },
    );
  }

  test('a captured filter transition retains its reader when another tab opens '
      'during the feed request', () async {
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final setup = await _controller(
      forumTabsEnabled: true,
      feedGates: {'/filter.json?q=status%3Aopen': release},
      extraFeeds: {
        '/filter.json?q=status%3Aopen': [_popularTopic],
      },
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.openTopicFromList(_latestTopic);
    final captured = controller.focusedTabContext;
    final originalId = captured.activeTabId;
    final pending = captured.applyTopicListFilterQuery('status:open');
    await Future<void>.delayed(Duration.zero);
    expect(setup.api.feedPaths.last, '/filter.json?q=status%3Aopen');
    expect(captured.currentContent?.topicId, _latestTopic.id);
    expect(captured.topicListContent?.topicFilterQuery, 'status:open');
    expect(captured.activeTab?.rootDestinationId, 'latest');
    expect(captured.contentStack, hasLength(2));
    controller.createTab();
    final focusedId = controller.activeTabId;
    expect(focusedId, isNot(originalId));
    final focusedRoute = controller.currentContent;

    release.complete();
    await pending;

    expect(controller.activeTabId, focusedId);
    expect(controller.currentContent, focusedRoute);
    expect(captured.currentContent?.topicId, _latestTopic.id);
    expect(captured.topicListContent?.topicFilterQuery, 'status:open');
    expect(captured.currentFeed?.topicIds, [_popularTopic.id]);
    expect(captured.activeTab?.rootDestinationId, 'latest');
    expect(captured.contentStack, hasLength(2));
  });

  test(
    'numeric tag names survive each filter and category selection',
    () async {
      for (final multiple in [false, true]) {
        for (final withCategory in [false, true]) {
          const category = TopicCategory(
            id: 42,
            name: 'Support',
            slug: 'support',
            color: '3188CC',
          );
          const numericTag = SidebarTag(id: 456, name: '123', slug: '123');
          const otherTag = SidebarTag(id: 123, name: 'Other', slug: 'other');
          const selectedTopic = Topic(
            id: 456,
            title: 'Numeric tag topic',
            slug: 'numeric-tag-topic',
            categoryId: 42,
            tags: [TopicTag(id: 456, name: '123', slug: '123')],
          );
          const otherTopic = Topic(
            id: 123,
            title: 'Other tag topic',
            slug: 'other-tag-topic',
            tags: [TopicTag(id: 123, name: 'Other', slug: 'other')],
          );
          final setup = await _controller(
            categoryList: const [category],
            categorySiteTopTags: const [numericTag, otherTag],
            extraFeeds: {
              // Discourse resolves the numeric path as an ID before a name.
              '/tag/123.json': [otherTopic],
              '/c/support/42.json': [_latestTopic],
              for (final mode in [TopicListMode.latest, TopicListMode.unread])
                for (final categoryId in [null, category.id])
                  ContentRoute.filteredTopicList(
                    mode,
                    categoryId: categoryId,
                    tags: [numericTag.name],
                  ).feedPath!: [
                    selectedTopic,
                  ],
            },
          );
          final controller = setup.controller;
          addTearDown(controller.dispose);
          await controller.loadCategories(controller.currentInstance!.url);
          if (withCategory) {
            controller.selectTopicListCategory(category);
            await controller.loadFeed(controller.topicListContent!.id);
          }
          if (multiple) {
            controller.selectTopicListTags([numericTag.name]);
          } else {
            controller.selectTopicListTag(numericTag.name);
          }
          await controller.loadFeed(controller.currentContent!.id);

          void expectSelection(TopicListMode mode, int? categoryId) {
            final route = controller.currentContent!;
            expect(controller.currentFeed?.topicIds, [selectedTopic.id]);
            expect(route.tagNames, [
              numericTag.name,
            ], reason: "multiple=$multiple category=$withCategory");
            expect(route.tagId, isNull);
            expect(route.categoryId, categoryId);
            expect(
              route.feedPath,
              ContentRoute.filteredTopicList(
                mode,
                categoryId: categoryId,
                tags: [numericTag.name],
              ).feedPath,
            );
          }

          final selectedCategoryId = withCategory ? category.id : null;
          expectSelection(TopicListMode.latest, selectedCategoryId);
          expect(
            setup.api.feedPaths.last,
            controller.topicListContent!.feedPath,
          );
          await controller.selectTopicListMode(TopicListMode.unread);
          expectSelection(TopicListMode.unread, selectedCategoryId);
          await controller.selectTopicListMode(TopicListMode.latest);
          expectSelection(TopicListMode.latest, selectedCategoryId);

          controller.selectTopicListCategory(withCategory ? null : category);
          await controller.loadFeed(controller.topicListContent!.id);
          expectSelection(
            TopicListMode.latest,
            withCategory ? null : category.id,
          );

          if (multiple) {
            controller.selectTopicListTags(const []);
          } else {
            controller.selectTopicListTag(null);
          }
          await controller.loadFeed(controller.topicListContent!.id);
          expect(controller.topicListContent?.tagNames, isEmpty);
          expect(
            controller.topicListContent?.categoryId,
            withCategory ? null : category.id,
          );
          expect(
            controller.topicListContent!.feedPath ?? '/latest.json',
            withCategory ? '/latest.json' : '/c/support/42.json',
          );
          controller.clearTopicListFilters();
          await controller.loadFeed(controller.topicListContent!.id);
          expect(controller.topicListContent?.categoryId, isNull);
          expect(controller.topicListContent?.tagNames, isEmpty);
          expect(controller.currentFeed?.topicIds, [_latestTopic.id]);
        }
      }
    },
  );

  for (final limit in [2, 3]) {
    testWidgets(
      'forum category nesting $limit controls the active category path',
      (tester) async {
        const parent = TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '0088CC',
        );
        const child = TopicCategory(
          id: 43,
          name: 'Installation',
          slug: 'installation',
          color: 'CC8800',
          parentCategoryId: 42,
        );
        const grandchild = TopicCategory(
          id: 44,
          name: 'Mobile',
          slug: 'mobile',
          color: '663399',
          parentCategoryId: 43,
        );
        final setup = await _controller(
          remoteConfig: SiteConfig.fromSettings({
            'max_category_nesting': limit,
          }),
          categoryList: [parent, child, if (limit == 3) grandchild],
        );
        final shell = setup.controller;
        addTearDown(shell.dispose);
        await shell.loadCategories(shell.currentInstance!.url);
        shell.selectTopicListCategory(child);
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: const Scaffold(
                body: TopicListNavigation(child: SizedBox()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(shell.currentSiteConfig.maxCategoryNesting, limit);
        expect(shell.topicListContent?.categoryId, child.id);
        await _openFilter(tester, 'category');
        await tester.tap(
          find.byKey(const ValueKey('topic-filter-category-into-42')),
        );
        await tester.pumpAndSettle();
        final thirdLevel = find.byKey(
          const ValueKey('topic-filter-category-into-43'),
        );
        expect(thirdLevel, limit == 3 ? findsOneWidget : findsNothing);
        if (limit == 3) {
          await tester.tap(thirdLevel);
          await tester.pumpAndSettle();
          await tester.tap(_filterOption(tester, 'category:44'));
          await tester.pumpAndSettle();
          expect(shell.topicListContent?.categoryId, grandchild.id);
          expect(
            find.byKey(const ValueKey('topic-filter-input')),
            findsNothing,
          );
        } else {
          await _finishFilter(tester);
          expect(shell.topicListContent?.categoryId, child.id);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'fresh settings open an explicit Hot homepage before requesting topics',
    () async {
      final gate = Completer<void>();
      final setup = await _controller(
        remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
        siteConfigGate: gate,
      );
      addTearDown(setup.controller.dispose);
      expect(setup.api.feedPaths, isEmpty);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(setup.controller.currentTopicListMode, TopicListMode.popular);
      expect(setup.api.feedPaths, ['/hot.json']);
    },
  );

  test(
    'an explicit Latest homepage takes precedence over the menu order',
    () async {
      final setup = await _controller(
        remoteConfig: const SiteConfig(
          defaultHomepage: 'latest',
          topMenu: ['hot', 'latest'],
        ),
      );
      addTearDown(setup.controller.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(setup.api.feedPaths, ['/latest.json']);
    },
  );

  test('a tab moved to the other panel before the homepage settings answer '
      'still opens the Hot homepage', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.desktopTopicTabs = true;
    final tab = controller.activeTabId!;

    controller.moveTabToPanel(tab, ForumPanel.secondary);
    gate.complete();
    await Future<void>.delayed(Duration.zero);

    expect(
      controller.currentWorkspace!.tabById(tab)!.contentStack.single.id,
      'hot',
    );
    // The main panel opens a fresh Latest tab in the moved tab's place.
    expect(setup.api.feedPaths, contains('/hot.json'));
  });

  test('a homepage the known settings name Hot draws no Latest another tab '
      'loaded while the settings are refreshed', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      config: const SiteConfig(defaultHomepage: 'hot'),
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.desktopTopicTabs = true;
    final tab = controller.activeTabId!;
    controller.moveTabToPanel(tab, ForumPanel.secondary);
    await Future<void>.delayed(Duration.zero);
    final site = controller.currentInstance!.url;

    expect(controller.topicFeeds.feedFor(site, 'latest')?.topicIds, isNotEmpty);
    expect(controller.tabContext(tab).currentFeed, isNull);
    gate.complete();
    await Future<void>.delayed(Duration.zero);

    expect(controller.tabContext(tab).currentFeedId, 'hot');
    expect(controller.tabContext(tab).currentFeed, isNotNull);
  });

  for (final panels in [false, true]) {
    test('Latest opened over the waiting homepage keeps Latest '
        '(panels: $panels)', () async {
      final gate = Completer<void>();
      final setup = await _controller(
        config: const SiteConfig(defaultHomepage: 'hot'),
        remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
        siteConfigGate: gate,
        forumTabsEnabled: true,
      );
      final controller = setup.controller;
      addTearDown(controller.dispose);
      controller.desktopTopicTabs = panels;
      await Future<void>.delayed(Duration.zero);

      if (panels) {
        controller.openLinkInPanel(
          '${controller.currentInstance!.url}/latest',
          panel: ForumPanel.main,
        );
      } else {
        controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      }
      await Future<void>.delayed(Duration.zero);
      if (panels) {
        expect(controller.focusedTabContext.currentFeed?.topicIds, isNotEmpty);
      }
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(controller.currentTopicListMode, TopicListMode.latest);
      expect(setup.api.feedPaths, isNot(contains('/hot.json')));
    });
  }

  test('a Latest chosen while the homepage waits stays Latest in history when '
      'a page beside it opens there', () async {
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    final gate = Completer<void>();
    final setup = await _controller(
      config: const SiteConfig(defaultHomepage: 'hot'),
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.desktopTopicTabs = true;
    await settle();
    final home = controller.activeTabId!;
    final site = controller.currentInstance!.url;
    controller.openLinkInPanel('$site/t/other/43', panel: ForumPanel.secondary);
    await settle();
    final beside = controller.activeTabId!;
    controller.selectTab(home);
    await controller.selectTopicListMode(TopicListMode.latest);
    await settle();
    controller.selectTab(beside);
    controller.openLinkInPanel('$site/t/notified/42', panel: ForumPanel.main);
    await settle();

    gate.complete();
    await settle();
    final settled = controller.currentWorkspace!.tabById(home)!;
    expect(settled.contentStack.first.id, 'hot');
    expect(controller.activeTabId, home);
    expect(controller.handleBack(), isTrue);
    await settle();
    expect(controller.currentContent?.id, 'latest');
  });

  for (final panels in [false, true]) {
    test('an empty search while reading over the waiting homepage only closes '
        'the reader (panels: $panels)', () async {
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      final gate = Completer<void>();
      final setup = await _controller(
        config: const SiteConfig(defaultHomepage: 'hot'),
        remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
        siteConfigGate: gate,
        forumTabsEnabled: true,
      );
      final controller = setup.controller;
      addTearDown(controller.dispose);
      controller.desktopTopicTabs = panels;
      await settle();
      controller.pushContent(
        ContentRoute.topic(topicId: 42, slug: 'notified', title: 'Notified'),
      );
      await settle();
      final reads = setup.api.feedPaths.length;

      controller.applySearchToList('', const [], clearFilters: true);
      await settle();
      expect(controller.currentContent?.isTopic, isFalse);
      expect(controller.currentFeed, isNull);

      gate.complete();
      await settle();
      expect(controller.currentContent?.id, 'hot');
      expect(setup.api.feedPaths.skip(reads), isNot(contains('/latest.json')));
    });
  }

  group('pages copied twice from the waiting homepage', () {
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    Future<ShellController> waitingPanels(Completer<void> gate) async {
      final setup = await _controller(
        config: const SiteConfig(defaultHomepage: 'hot'),
        remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
        siteConfigGate: gate,
        forumTabsEnabled: true,
      );
      addTearDown(setup.controller.dispose);
      setup.controller.desktopTopicTabs = true;
      setup.controller.presentForumPanels(ForumPanel.values.toSet());
      await settle();
      return setup.controller;
    }

    test('a second topic opened beside it keeps Trending beneath', () async {
      final gate = Completer<void>();
      final controller = await waitingPanels(gate);
      final site = controller.currentInstance!.url;
      final home = controller.activeTabId!;
      controller.openLinkInPanel(
        '$site/t/other/43',
        panel: ForumPanel.secondary,
      );
      await settle();
      final beside = controller.activeTabId!;
      controller.selectTab(home);
      await settle();
      controller.openLinkInPanel(
        '$site/t/third/44',
        panel: ForumPanel.secondary,
      );
      await settle();
      expect(controller.activeTabId, beside);
      expect(controller.tabContext(beside).currentFeed, isNull);

      gate.complete();
      await settle();
      final settled = controller.currentWorkspace!.tabById(beside)!;
      expect(settled.contentStack.first.id, 'hot');
    });

    test('an empty search in a reader beside a copy of it keeps the home tab '
        'waiting', () async {
      final gate = Completer<void>();
      final controller = await waitingPanels(gate);
      final site = controller.currentInstance!.url;
      final home = controller.activeTabId!;
      controller.openLinkInPanel(
        '$site/t/notified/42',
        panel: ForumPanel.secondary,
      );
      await settle();
      final beside = controller.activeTabId!;
      controller.openLinkInPanel('$site/t/other/43', panel: ForumPanel.main);
      await settle();
      controller.selectTab(beside);
      controller.closeTopicListReader();
      await settle();

      controller.applySearchToList('', const [], clearFilters: true);
      await settle();
      expect(controller.activeTabId, home);
      expect(controller.currentContent?.isTopic, isFalse);
      expect(controller.currentFeed, isNull);

      gate.complete();
      await settle();
      expect(controller.activeTabId, home);
      expect(controller.currentContent?.id, 'hot');
    });

    test(
      'a topic opened from beside over it closes back to Trending',
      () async {
        final gate = Completer<void>();
        final controller = await waitingPanels(gate);
        final site = controller.currentInstance!.url;
        final home = controller.activeTabId!;
        controller.openLinkInPanel(
          '$site/t/other/43',
          panel: ForumPanel.secondary,
        );
        await settle();
        controller.openLinkInPanel(
          '$site/t/notified/42',
          panel: ForumPanel.main,
        );
        await settle();
        expect(controller.activeTabId, home);
        expect(controller.tabContext(home).currentFeed, isNull);

        gate.complete();
        await settle();
        controller.closeTopic();
        await settle();
        expect(controller.activeTabId, home);
        expect(controller.currentContent?.id, 'hot');
      },
    );
  });

  test('Home over a page covering the waiting homepage leaves it to settle '
      'as Hot in history', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      config: const SiteConfig(defaultHomepage: 'hot'),
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    controller.pushContent(ContentRoute.forumAbout());
    controller.openDesktopHome();
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(controller.currentTopicListMode, TopicListMode.latest);
    expect(controller.handleBack(), isTrue);
    expect(controller.handleBack(), isTrue);
    expect(controller.currentContent?.id, 'hot');
  });

  test('a page opened in a new tab over the waiting homepage settles it as '
      'Hot beneath', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      config: const SiteConfig(defaultHomepage: 'hot'),
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    final home = controller.activeTabId;
    controller.pushContent(ContentRoute.forumAbout(), newTab: true);
    final opened = controller.currentWorkspace!.tabs
        .firstWhere((tab) => tab.id != home)
        .id;
    controller.selectTab(opened);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(controller.handleBack(), isTrue);
    expect(controller.currentContent?.id, 'hot');
    await Future<void>.delayed(Duration.zero);
    expect(setup.api.feedPaths, isNot(contains('/latest.json')));
  });

  test('a homepage whose list position changed before its settings answer '
      'still opens as Hot', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);

    controller.saveFeedScrollRow('latest', 3);
    gate.complete();
    await Future<void>.delayed(Duration.zero);

    expect(controller.currentTopicListMode, TopicListMode.popular);
    expect(setup.api.feedPaths, ['/hot.json']);
  });

  test('Home while the homepage waits for its settings keeps Latest', () async {
    final gate = Completer<void>();
    final setup = await _controller(
      remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
      siteConfigGate: gate,
      forumTabsEnabled: true,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);

    expect(controller.openDesktopHome(), isTrue);
    gate.complete();
    await Future<void>.delayed(Duration.zero);

    expect(controller.currentTopicListMode, TopicListMode.latest);
    expect(setup.api.feedPaths, ['/latest.json']);
  });

  test(
    'late homepage settings preserve an explicit filter selection',
    () async {
      final gate = Completer<void>();
      final setup = await _controller(
        remoteConfig: const SiteConfig(defaultHomepage: 'hot'),
        siteConfigGate: gate,
      );
      addTearDown(setup.controller.dispose);
      await setup.controller.selectTopicListMode(TopicListMode.topWeekly);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(setup.controller.currentTopicListMode, TopicListMode.topWeekly);
      expect(setup.api.feedPaths, isNot(contains('/hot.json')));
    },
  );

  test('homepage is ordinary unfiltered Latest', () {
    expect(
      ContentRoute.homepage(),
      ContentRoute.topicList(TopicListMode.latest),
    );
  });

  test('initial topics and Topics navigation always use Latest', () async {
    final setup = await _controller(
      config: const SiteConfig(
        defaultHomepage: 'top',
        topPageDefaultPeriod: 'weekly',
      ),
    );
    addTearDown(setup.controller.dispose);
    expect(setup.controller.currentTopicListMode, TopicListMode.latest);
    await Future<void>.delayed(Duration.zero);
    expect(setup.api.feedPaths, contains('/latest.json'));
    expect(setup.api.feedPaths, isNot(contains('/top.json?period=weekly')));
    await setup.controller.selectTopicListMode(TopicListMode.latest);
    expect(setup.controller.currentTopicListMode, TopicListMode.latest);
    setup.controller.selectDestination(
      setup.controller.currentInstance!.defaultDestination,
    );
    await Future<void>.delayed(Duration.zero);
    expect(setup.controller.currentTopicListMode, TopicListMode.latest);
  });

  testWidgets('restored list search survives category, tag and feed changes', (
    tester,
  ) async {
    const category = TopicCategory(
      id: 42,
      name: 'UX',
      slug: 'ux',
      color: '123456',
    );
    final setup = await _controller(categoryList: [category]);
    addTearDown(setup.controller.dispose);
    await tester.pumpWidget(
      ShellScope(
        controller: setup.controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final restored = ContentRoute.fromJson(
      ContentRoute.topicList(
        TopicListMode.latest,
      ).withTopicListSearch('layout').toJson(),
    );
    setup.controller.pushContent(restored);
    await setup.controller.loadFeed(restored.id);
    await tester.pumpAndSettle();
    expect(setup.api.feedPaths.last, '/latest.json?search=layout');
    expect(setup.controller.topicListContent!.topicListSearch, 'layout');
    setup.controller.selectTopicListCategory(category);
    await tester.pumpAndSettle();
    expect(
      Uri.parse(setup.api.feedPaths.last).queryParameters['search'],
      'layout',
    );
    expect(setup.controller.topicListContent!.categoryId, 42);
    setup.controller.selectTopicListTags(['design', 'mobile']);
    await tester.pumpAndSettle();
    expect(setup.controller.topicListContent!.tagNames, ['design', 'mobile']);
    expect(setup.controller.topicListContent!.topicListSearch, 'layout');
    await setup.controller.selectTopicListMode(TopicListMode.unread);
    await tester.pumpAndSettle();
    expect(Uri.parse(setup.api.feedPaths.last).path, '/unread.json');
    expect(
      Uri.parse(setup.api.feedPaths.last).queryParameters['search'],
      'layout',
    );
    expect(setup.controller.topicListContent!.topicListSearch, 'layout');
    expect(setup.controller.topicListContent!.categoryId, 42);
    expect(setup.controller.topicListContent!.tagNames, ['design', 'mobile']);
  });

  testWidgets('focused toolbar fits each width and text scale including RTL', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const parent = TopicCategory(
      id: 21,
      name: 'Product design and accessibility',
      slug: 'design',
      color: '3188CC',
    );
    const child = TopicCategory(
      id: 22,
      parentCategoryId: 21,
      name: 'Keyboard navigation and assistive technology',
      slug: 'keyboard',
      color: '3188CC',
    );
    final setup = await _controller(
      canCreateTopics: true,
      categoryList: [parent, child],
    );
    addTearDown(setup.controller.dispose);
    await setup.controller.selectTopicListMode(TopicListMode.newActivity);
    setup.controller.selectTopicListCategory(child);
    for (final width in [320.0, 760.0, 1120.0]) {
      tester.view.physicalSize = Size(width, 850);
      for (final scale in [1.0, 2.0]) {
        for (final direction in TextDirection.values) {
          final reason = '$width at ${scale}x in ${direction.name}';
          await tester.pumpWidget(
            ShellScope(
              controller: setup.controller,
              child: MaterialApp(
                theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 850),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Directionality(
                    textDirection: direction,
                    child: const Scaffold(
                      body: MainContent(layout: ShellLayout.expanded),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('topic-list-category-filter')),
            findsOneWidget,
          );
          for (final key in [
            'topic-list-category-filter',
            'topic-list-tag-filter',
            'topic-list-feed-menu',
          ]) {
            final rect = tester.getRect(find.byKey(ValueKey(key)));
            expect(rect.left, greaterThanOrEqualTo(0), reason: '$key $reason');
            expect(
              rect.right,
              lessThanOrEqualTo(width),
              reason: '$key $reason',
            );
          }
          expect(find.text('Clear all'), findsNothing);
          expect(tester.takeException(), isNull, reason: reason);
        }
      }
    }
  });

  testWidgets('narrow selectors combine tags with AND and preserve filters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const parent = TopicCategory(
      id: 42,
      name: 'Support',
      slug: 'support',
      color: '3188CC',
    );
    const child = TopicCategory(
      id: 43,
      parentCategoryId: 42,
      name: 'Installation',
      slug: 'installation',
      color: '3188CC',
    );
    final setup = await _controller(
      categoryList: [parent, child],
      categorySiteTopTags: const [
        SidebarTag(id: 5, name: 'release', slug: 'release'),
        SidebarTag(id: 6, name: 'approved', slug: 'approved'),
      ],
    );
    final shell = setup.controller;
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      ShellScope(
        controller: shell,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _chooseCategory(tester, parent.id);
    expect(shell.topicListContent?.categoryId, 42);
    final parentRect = tester.getRect(
      find.byKey(const ValueKey('topic-list-category-filter')),
    );
    final tagRect = tester.getRect(
      find.byKey(const ValueKey('topic-list-tag-filter')),
    );
    final feedRect = tester.getRect(
      find.byKey(const ValueKey('topic-list-feed-menu')),
    );
    expect(parentRect.center.dy, greaterThanOrEqualTo(feedRect.center.dy));
    expect(parentRect.overlaps(feedRect), isFalse);
    expect(tagRect.overlaps(parentRect), isFalse);
    expect(tagRect.overlaps(feedRect), isFalse);
    final rowRect = tester.getRect(
      find.byKey(const ValueKey('topic-list-feed-row')),
    );
    expect(rowRect.left, 16);
    expect(rowRect.right, 390 - 16);
    for (final rect in [feedRect, parentRect, tagRect]) {
      expect(rect.left, greaterThanOrEqualTo(rowRect.left));
      expect(rect.right, lessThanOrEqualTo(rowRect.right));
    }
    await _chooseCategory(tester, child.id, parents: [parent.id]);
    expect(shell.topicListContent?.categoryId, 43);
    await _openFilter(tester, 'tag');
    await _toggleTag(tester, 'release');
    await _finishFilter(tester);
    expect(shell.topicListContent?.categoryId, 43);
    expect(shell.topicListContent?.tagNames, ['release']);
    expect(
      setup.api.feedPaths.last,
      '/tags/c/support/installation/43/release.json',
    );
    await _openFilter(tester, 'tag');
    await tester.tap(find.widgetWithText(DToggle, 'All'));
    await tester.pumpAndSettle();
    await _toggleTag(tester, 'approved');
    await _finishFilter(tester);
    expect(shell.topicListContent?.tagNames, ['approved', 'release']);
    final taggedFeed = Uri.parse(setup.api.feedPaths.last);
    expect(taggedFeed.path, '/latest.json');
    expect(taggedFeed.queryParameters['category'], '43');
    expect(taggedFeed.queryParametersAll['tags[]'], ['approved', 'release']);
    expect(taggedFeed.queryParameters['match_all_tags'], 'true');

    // Returning to the parent retains tags and clears only the subcategory.
    await _chooseCategory(tester, parent.id);
    expect(shell.topicListContent?.categoryId, 42);
    expect(shell.topicListContent?.tagNames, ['approved', 'release']);
    await _selectFeed(tester, 'topic-list-top-period-weekly');
    final topFeed = Uri.parse(setup.api.feedPaths.last);
    expect(topFeed.path, '/top.json');
    expect(topFeed.queryParameters['period'], 'weekly');
    expect(topFeed.queryParameters['category'], '42');
    expect(topFeed.queryParametersAll['tags[]'], ['approved', 'release']);
    expect(topFeed.queryParameters['match_all_tags'], 'true');

    await _openFilter(tester, 'tag');
    await _toggleTag(tester, 'approved');
    await _finishFilter(tester);
    expect(shell.topicListContent?.tagNames, ['release']);
    expect(shell.topicListContent?.categoryId, 42);
    expect(shell.currentTopicListMode, TopicListMode.topWeekly);

    await _openFilter(tester, 'tag');
    await _toggleTag(tester, 'release');
    await _finishFilter(tester);
    expect(shell.topicListContent?.tagNames, isEmpty);
    expect(shell.topicListContent?.categoryId, 42);
    expect(setup.api.feedPaths.last, '/top.json?period=weekly&category=42');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'retired direct selector cannot change a replaced feed before rebuild',
    (tester) async {
      final setup = await _controller();
      addTearDown(setup.controller.dispose);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final select = tester
          .widget<TopicListFilterBar>(find.byType(TopicListFilterBar))
          .onTagSelected;
      await setup.controller.selectTopicListMode(TopicListMode.topYearly);
      final replacement = setup.controller.topicListContent;
      final requests = [...setup.api.feedPaths];
      select('stale');
      await tester.pumpAndSettle();
      expect(setup.controller.topicListContent, replacement);
      expect(setup.api.feedPaths, requests);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('slug category links show working category and tag dropdowns', (
    tester,
  ) async {
    const query = 'status=open&assigned=nobody';
    const todo = TopicCategory(
      id: 5,
      name: 'Todo',
      slug: 'todo',
      color: '112233',
    );
    const later = TopicCategory(
      id: 6,
      name: 'Later',
      slug: 'later',
      color: '223344',
    );
    final setup = await _controller(
      config: const SiteConfig(taggingEnabled: true),
      categoryList: const [todo, later],
      categorySiteTopTags: const [
        SidebarTag(id: 4, name: 'urgent', slug: 'urgent'),
      ],
      extraFeeds: const {
        '/c/todo/5.json?$query': [],
        '/tags/c/todo/5/urgent.json?$query': [],
        '/tags/c/later/6/urgent.json?$query': [],
      },
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: MainContent(layout: ShellLayout.expanded)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final opened = await openLink(
      tester.element(find.byType(MainContent)),
      '/c/todo?$query',
    );
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    final category = find.byKey(const ValueKey('topic-list-category-filter'));
    final tags = find.byKey(const ValueKey('topic-list-tag-filter'));
    expect(category, findsOneWidget);
    expect(tags, findsOneWidget);
    expect(
      find.descendant(of: category, matching: find.text('Todo')),
      findsOneWidget,
    );

    await _openFilter(tester, 'tag');
    await _toggleTag(tester, 'urgent');
    await _finishFilter(tester);
    expect(controller.topicListContent?.categoryId, todo.id);
    expect(controller.topicListContent?.tagNames, ['urgent']);

    await _chooseCategory(tester, later.id);
    expect(controller.topicListContent?.categoryId, later.id);
    expect(controller.topicListContent?.tagNames, ['urgent']);
    expect(setup.api.feedPaths.where((path) => path != '/filter.json'), [
      '/latest.json',
      '/c/todo/5.json?$query',
      '/tags/c/todo/5/urgent.json?$query',
      '/tags/c/later/6/urgent.json?$query',
    ]);
  });

  testWidgets('category loading resolves restored and background slug routes', (
    tester,
  ) async {
    final categories = <TopicCategory>[];
    const path = '/c/todo.json?status=open&assigned=nobody';
    final setup = await _controller(
      categoryList: categories,
      forumTabsEnabled: true,
      extraFeeds: const {path: []},
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await tester.pump();
    final restored = ContentRoute.fromJson(
      ContentRoute.list(
        ListLink.parse('/c/todo?status=open&assigned=nobody')!,
      ).toJson(),
    );
    controller.pushContent(restored);
    controller.openLinkInNewTab('/c/todo?status=open&assigned=nobody');
    final tabId = controller.activeTabId;
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    categories.add(
      const TopicCategory(id: 5, name: 'Todo', slug: 'todo', color: '112233'),
    );

    await controller.loadCategories(
      controller.currentInstance!.url,
      force: true,
    );
    await tester.pumpAndSettle();

    expect(controller.activeTabId, tabId);
    for (final tab in controller.tabsForCurrentForum) {
      expect(tab.currentContent.id, restored.id);
      expect(tab.currentContent.categoryId, 5);
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-category-filter')),
        matching: find.text('Todo'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('retains hydrated filter controls on unrelated notifications', (
    tester,
  ) async {
    final directoryTags = [
      for (var id = 1; id <= 1000; id++)
        SidebarTag(id: id, name: 'Tag $id', slug: 'tag-$id'),
    ];
    final setup = await _controller(
      categoryList: const [
        TopicCategory(id: 1, name: 'Support', color: '123456'),
      ],
      tagList: directoryTags,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await controller.loadTags(controller.currentInstance!.url);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: TopicListNavigation(child: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    TopicListFilterBar filters() =>
        tester.widget<TopicListFilterBar>(find.byType(TopicListFilterBar));
    final hydrated = filters();
    expect(hydrated.knownTags, hasLength(1000));
    var notifications = 0;
    controller.addListener(() => notifications++);
    var recreatedControls = 0;
    var previous = hydrated;
    for (var index = 0; index < 20; index++) {
      if (index.isEven) {
        controller.openAppSettingsModal();
      } else {
        controller.closeAppSettingsModal();
      }
      await tester.pump();
      final next = filters();
      if (!identical(next, previous)) recreatedControls++;
      previous = next;
    }
    expect(notifications, 20);
    expect(recreatedControls, 0);

    const added = SidebarTag(id: 1001, name: 'New tag', slug: 'new-tag');
    directoryTags.add(added);
    await controller.loadTags(controller.currentInstance!.url, force: true);
    await tester.pumpAndSettle();
    expect(filters(), isNot(same(hydrated)));
    expect(filters().knownTags.last, added);

    controller.selectTopicListTag(added.name);
    await tester.pumpAndSettle();
    expect(find.text(added.name), findsOneWidget);
  });

  test('keeps New out of the connected sidebar', () {
    final site = instance('meta.discourse.org').copyWith(user: _user);
    final destinationIds = [
      for (final section in site.sections) ...[
        for (final destination in section.destinations) destination.id,
        for (final destination in section.moreDestinations) destination.id,
      ],
    ];

    expect(destinationIds, isNot(contains('new')));
  });

  testWidgets(
    'open tag picker keeps its query and selection through shell notifications',
    (tester) async {
      const tag = SidebarTag(id: 1, name: 'User experience', slug: 'ux');
      final setup = await _controller(
        categorySiteTopTags: const [tag],
        filterTagSearches: const {
          'experience': [TopicFilterLookupValue(name: 'User experience')],
        },
      );
      final controller = setup.controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ShellScope(
          controller: controller,
          child: MaterialApp(
            theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
            home: const Scaffold(
              body: TopicListNavigation(child: SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-list-tag-filter')));
      await tester.pumpAndSettle();
      final query = find.byKey(const ValueKey('topic-filter-input'));
      await tester.enterText(_filterField(), 'experience');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      controller.openAppSettingsModal();
      await tester.pump();
      controller.closeAppSettingsModal();
      await tester.pump();
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: query, matching: find.byType(TextField)),
            )
            .controller!
            .text,
        'experience',
      );
      await _toggleTag(tester, 'User experience');
      await _finishFilter(tester);
      expect(controller.topicListContent?.tagNames, ['User experience']);
      expect(find.text('User experience'), findsOneWidget);
    },
  );

  test('topic-list routes round trip with the Discourse subset paths', () {
    const expectations = {
      TopicListMode.latest: (id: 'latest', path: null),
      TopicListMode.newActivity: (id: 'new', path: '/new.json'),
      TopicListMode.newTopics: (
        id: 'new-topics',
        path: '/new.json?subset=topics',
      ),
      TopicListMode.newReplies: (
        id: 'new-replies',
        path: '/new.json?subset=replies',
      ),
      TopicListMode.unread: (id: 'unread', path: '/unread.json'),
      TopicListMode.unseen: (id: 'unseen', path: '/unseen.json'),
      TopicListMode.topAll: (id: 'top-all', path: '/top.json?period=all'),
      TopicListMode.topYearly: (
        id: 'top-yearly',
        path: '/top.json?period=yearly',
      ),
      TopicListMode.topQuarterly: (
        id: 'top-quarterly',
        path: '/top.json?period=quarterly',
      ),
      TopicListMode.topMonthly: (
        id: 'top-monthly',
        path: '/top.json?period=monthly',
      ),
      TopicListMode.topWeekly: (
        id: 'top-weekly',
        path: '/top.json?period=weekly',
      ),
      TopicListMode.topDaily: (id: 'top-daily', path: '/top.json?period=daily'),
      TopicListMode.popular: (id: 'hot', path: '/hot.json'),
    };

    for (final entry in expectations.entries) {
      final route = ContentRoute.topicList(entry.key);
      final restored = ContentRoute.fromJson(route.toJson());

      expect(route.id, entry.value.id);
      expect(route.feedPath, entry.value.path);
      expect(restored.id, entry.value.id);
      expect(restored.feedPath, entry.value.path);
      expect(TopicListMode.fromRoute(restored), entry.key);
    }
  });

  testWidgets(
    'waits for the unified tracking snapshot before splitting counts',
    (tester) async {
      final trackingStateGate = Completer<void>();
      final setup = await _controller(trackingStateGate: trackingStateGate);
      final controller = setup.controller;
      addTearDown(controller.dispose);
      await tester.pump();

      expect(setup.api.topicTrackingRequests, ['https://meta.discourse.org']);

      FakeSiteTracker.built.single.deliverTopicTracking(const {
        'topic_id': 4000,
        'message_type': 'unread',
        'payload': {'highest_post_number': 2, 'notification_level': 2},
      });

      expect(controller.topicListNewCounts, (all: 1059, topics: 0, replies: 0));

      trackingStateGate.complete();
      await tester.pumpAndSettle();

      expect(controller.topicListNewCounts, (
        all: 1060,
        topics: 1054,
        replies: 6,
      ));
    },
  );

  testWidgets('empty categories hide New counts despite forum activity', (
    tester,
  ) async {
    const category = TopicCategory(
      id: 42,
      name: 'Credentials',
      color: 'ff5500',
    );
    final setup = await _controller(categoryList: [category]);
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await tester.pumpAndSettle();
    controller.selectTopicListCategory(category);
    await controller.selectTopicListMode(TopicListMode.newActivity);
    expect(controller.topicListContent?.categoryId, category.id);

    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.topicListNewCounts, (all: 0, topics: 0, replies: 0));
    expect(controller.sidebarBadgeFor('latest').count, 1059);
    await _openFeed(tester);
    for (final entry in {
      'all': 'All',
      'topics': 'Topics',
      'replies': 'Replies',
    }.entries) {
      expect(
        tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(ValueKey('topic-list-new-${entry.key}')),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data),
        [entry.value],
      );
    }
  });

  testWidgets('category counts wait for a complete tracking snapshot', (
    tester,
  ) async {
    const category = TopicCategory(
      id: 42,
      name: 'Credentials',
      color: 'ff5500',
    );
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final setup = await _controller(
      categoryList: [category],
      trackingStateGate: gate,
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await tester.pumpAndSettle();
    controller.selectTopicListCategory(category);
    await controller.selectTopicListMode(TopicListMode.newActivity);
    expect(controller.topicListContent?.categoryId, category.id);
    await tester.pump();

    FakeSiteTracker.built.single.deliverTopicTracking(const {
      'topic_id': 4000,
      'message_type': 'unread',
      'payload': {
        'category_id': 42,
        'highest_post_number': 2,
        'notification_level': 2,
      },
    });
    expect(controller.topicListNewCounts, (all: 0, topics: 0, replies: 0));
    expect(controller.sidebarBadgeFor('latest').count, 1059);

    gate.complete();
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 1, topics: 0, replies: 1));
    expect(controller.sidebarBadgeFor('latest').count, 1060);
  });

  testWidgets('Feed counts follow category and tag filters and live reads', (
    tester,
  ) async {
    const parent = TopicCategory(id: 1, name: 'Parent', color: '111111');
    const child = TopicCategory(
      id: 2,
      name: 'Child',
      color: '222222',
      parentCategoryId: 1,
    );
    final setup = await _controller(
      categoryList: [parent, child],
      categorySiteTopTags: const [
        SidebarTag(id: 7, name: 'Bug Fixes', slug: 'bug-fixes'),
        SidebarTag(id: 8, name: 'urgent', slug: 'urgent'),
      ],
      trackingState: TopicTrackingState(const [
        TrackedTopicState(
          topicId: 10,
          categoryId: 1,
          createdInNewPeriod: true,
          tagIds: {7, 8},
        ),
        TrackedTopicState(
          topicId: 11,
          categoryId: 2,
          highestPostNumber: 8,
          lastReadPostNumber: 1,
          notificationLevel: 2,
          tagIds: {7},
        ),
        TrackedTopicState(
          topicId: 12,
          categoryId: 99,
          createdInNewPeriod: true,
          tagIds: {7, 8},
        ),
        TrackedTopicState(
          topicId: 13,
          categoryId: 1,
          createdInNewPeriod: true,
          tagIds: {8},
        ),
      ]),
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await controller.selectTopicListMode(TopicListMode.newActivity);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 4, topics: 3, replies: 1));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      4,
    );
    // Unified New's totals carry no unread count; Unread is Replies' count.
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).unreadCount,
      1,
    );

    controller.selectTopicListCategory(parent);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 3, topics: 2, replies: 1));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      3,
    );
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).unreadCount,
      1,
    );

    controller.selectTopicListTags(['bug-fixes']);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 2, topics: 1, replies: 1));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      2,
    );
    await _openFeed(tester);
    expect(_tabText(tester, 'topic-list-new-all').data, 'All');
    expect(_tabText(tester, 'topic-list-new-topics').data, 'Topics');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-new-topics')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(_tabText(tester, 'topic-list-new-replies').data, 'Replies');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-new-replies')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-unread')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('topic-list-new-replies')));
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 2, topics: 1, replies: 1));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      2,
    );
    expect(controller.sidebarBadgeFor('latest').count, 4);

    FakeSiteTracker.built.single.deliverTopicTracking(const {
      'topic_id': 11,
      'message_type': 'read',
      'payload': {'last_read_post_number': 8},
    });
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-feed-menu')),
        matching: find.text('New · Replies'),
      ),
      findsOneWidget,
    );
    expect(controller.sidebarBadgeFor('latest').count, 3);
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      1,
    );
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).unreadCount,
      0,
    );

    controller.selectTopicListTags(['Bug Fixes', 'urgent']);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 1, topics: 1, replies: 0));

    controller.selectTopicListCategory(null);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 2, topics: 2, replies: 0));

    controller.selectTopicListTags(['unknown']);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 0, topics: 0, replies: 0));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      0,
    );

    controller.selectTopicListTags([]);
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 3, topics: 3, replies: 0));

    FakeSiteTracker.built.single.deliverTopicTracking(const {
      'topic_id': 14,
      'message_type': 'unread',
      'payload': {'highest_post_number': 3, 'notification_level': 2},
    });
    await tester.pumpAndSettle();
    expect(controller.topicListNewCounts, (all: 4, topics: 3, replies: 1));
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).unreadCount,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy Unread counts the filtered category, not the forum', (
    tester,
  ) async {
    const support = TopicCategory(id: 1, name: 'Support', color: '111111');
    const general = TopicCategory(id: 2, name: 'General', color: '222222');
    final setup = await _controller(
      user: const DiscourseUser(id: 7, username: 'sam'),
      categoryList: [support, general],
      trackingState: TopicTrackingState(const [
        TrackedTopicState(
          topicId: 10,
          categoryId: 1,
          highestPostNumber: 4,
          lastReadPostNumber: 1,
          notificationLevel: 2,
        ),
        TrackedTopicState(topicId: 11, categoryId: 1, createdInNewPeriod: true),
        TrackedTopicState(
          topicId: 12,
          categoryId: 2,
          highestPostNumber: 4,
          lastReadPostNumber: 1,
          notificationLevel: 2,
        ),
        TrackedTopicState(
          topicId: 13,
          categoryId: 2,
          highestPostNumber: 6,
          lastReadPostNumber: 2,
          notificationLevel: 3,
        ),
      ]),
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    TopicFeedMenu menu() =>
        tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu));

    // The forum-wide legacy list keeps core's totals, as its New count does.
    expect((menu().newCount, menu().unreadCount), (1054, 5));

    controller.selectTopicListCategory(support);
    await tester.pumpAndSettle();
    expect((menu().newCount, menu().unreadCount), (1, 1));
    await _openFeed(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-unread')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    controller.selectTopicListCategory(general);
    await tester.pumpAndSettle();
    expect((menu().newCount, menu().unreadCount), (0, 2));

    FakeSiteTracker.built.single.deliverTopicTracking(const {
      'topic_id': 12,
      'message_type': 'read',
      'payload': {'last_read_post_number': 4},
    });
    await tester.pumpAndSettle();
    expect((menu().newCount, menu().unreadCount), (0, 1));

    controller.selectTopicListCategory(null);
    await tester.pumpAndSettle();
    expect((menu().newCount, menu().unreadCount), (1054, 5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches every web discovery list inside Topics', (
    tester,
  ) async {
    final setup = await _controller();
    final controller = setup.controller;
    final api = setup.api;
    addTearDown(controller.dispose);

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: MainContent(layout: ShellLayout.compact)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('topic-list-navigation')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic-list-category-filter')),
      findsOneWidget,
    );
    expect(find.text('1059'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-list-feed-menu')), findsOneWidget);
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      1059,
    );
    expect(find.text('Top'), findsNothing);
    expect(find.text('Trending'), findsNothing);
    expect(find.text('Latest topic'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-list-new-all')), findsNothing);
    expect(controller.sidebarBadgeFor('latest').count, 1059);

    await _selectFeed(tester, 'topic-list-unseen');
    expect(controller.currentTopicListMode, TopicListMode.unseen);
    expect(controller.activeTab?.rootDestinationId, 'latest');
    expect(find.text('Unseen untracked reply'), findsOneWidget);
    expect(find.text('Latest topic'), findsNothing);
    expect(find.byKey(const ValueKey('topic-list-new-all')), findsNothing);

    await _selectFeed(tester, 'topic-list-new');
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.newActivity);
    expect(controller.activeTab?.rootDestinationId, 'latest');
    expect(controller.contentStack, hasLength(1));
    await _openFeed(tester);
    expect(_tabText(tester, 'topic-list-new-all').data, 'All');
    expect(find.text('1059'), findsNWidgets(2));
    expect(find.text('1054'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-new-replies')),
        matching: find.text('5'),
      ),
      findsOneWidget,
    );
    expect(find.text('All new activity'), findsOneWidget);

    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is DDropdownMenuGroup &&
              widget.semanticLabel == 'New activity',
        ),
        matching: find.byType(DBadge),
      ),
      findsNWidgets(3),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    FakeSiteTracker.built.single.deliverTopicTracking(const {
      'topic_id': 4000,
      'message_type': 'unread',
      'payload': {'highest_post_number': 2, 'notification_level': 2},
    });
    // Tracking delivery and the adaptive switch both schedule their redraws.
    await tester.pumpAndSettle();

    expect(find.text('1060'), findsOneWidget);
    await _openFeed(tester);
    expect(_tabText(tester, 'topic-list-new-all').data, 'All');
    expect(find.text('1054'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-list-new-replies')),
        matching: find.text('6'),
      ),
      findsOneWidget,
    );
    expect(controller.sidebarBadgeFor('latest').count, 1060);

    await tester.tap(find.byKey(const ValueKey('topic-list-new-topics')));
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.newTopics);
    expect(find.text('New topic only'), findsOneWidget);

    await _selectFeed(tester, 'topic-list-new-replies');

    expect(controller.currentTopicListMode, TopicListMode.newReplies);
    expect(find.text('New reply only'), findsOneWidget);
    await _selectFeed(tester, 'topic-list-top');
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.topYearly);
    expect(find.text('Top this year'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-list-top-period')), findsNothing);

    // The phone's pill opens every view, Top's periods among them.
    await _openFeed(tester);
    await tester.ensureVisible(find.text('Week'));
    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.topWeekly);
    expect(find.text('Top this week'), findsOneWidget);
    await _selectFeed(tester, 'topic-list-popular');
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.popular);
    expect(find.text('Popular topic'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-list-top-period')), findsNothing);
    expect(
      api.feedPaths,
      containsAllInOrder(const [
        '/latest.json',
        '/unseen.json',
        '/new.json',
        '/new.json?subset=topics',
        '/new.json?subset=replies',
        '/top.json?period=yearly',
        '/top.json?period=weekly',
        '/hot.json',
      ]),
    );
    expect(tester.takeException(), isNull);

    await _selectFeed(tester, 'topic-list-latest');
    await tester.pumpAndSettle();

    expect(controller.currentTopicListMode, TopicListMode.latest);
    expect(find.byKey(const ValueKey('topic-list-new-all')), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'Inbox new activity is inset and scales without clipping ($dark)',
      (tester) async {
        tester.view.physicalSize = const Size(325, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final setup = await _controller();
        addTearDown(setup.controller.dispose);
        await setup.controller.selectTopicListMode(TopicListMode.newActivity);
        final theme = (dark ? AppTheme.dark : AppTheme.light).copyWith(
          platform: TargetPlatform.macOS,
        );
        Future<void> pump(double scale) async {
          await tester.pumpWidget(
            ShellScope(
              controller: setup.controller,
              child: MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(325, 700),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: const Scaffold(
                    body: TopicListNavigation(child: SizedBox()),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await pump(1);
        final tabs = tester.getRect(
          find.byKey(const ValueKey('topic-list-view-switch')),
        );
        expect(tabs.left, 16);
        expect(tabs.right, lessThanOrEqualTo(325 - 16));
        await _openFeed(tester);
        final topics = find.byKey(const ValueKey('topic-list-new-topics'));
        expect(
          find.descendant(of: topics, matching: find.byType(DBadge)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(topics);
        await tester.pumpAndSettle();
        await tester.tap(topics);
        await tester.pumpAndSettle();
        expect(setup.controller.currentTopicListMode, TopicListMode.newTopics);
        final semantics = tester.ensureSemantics();
        try {
          await _openFeed(tester);
          expect(
            tester.getSemantics(topics).label,
            'Topics, 1054 topics, selected',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        } finally {
          semantics.dispose();
        }
        await pump(2);
        await _selectFeed(tester, 'topic-list-new-replies');
        expect(setup.controller.currentTopicListMode, TopicListMode.newReplies);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'time range picker applies keyboard choices and cancels cleanly',
    (tester) async {
      final setup = await _controller();
      final controller = setup.controller;
      addTearDown(controller.dispose);
      await controller.selectTopicListMode(TopicListMode.topYearly);
      await tester.pumpWidget(
        ShellScope(
          controller: controller,
          child: MaterialApp(
            theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
            home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final trigger = find.byKey(const ValueKey('topic-list-view-top'));
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(find.text('Year'), findsOneWidget);
      expect(find.text('Week'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.currentTopicListMode, TopicListMode.topYearly);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.currentTopicListMode, TopicListMode.topWeekly);
      expect(find.text('Top · Week'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide toolbar keeps selectors in one row without secondary tabs',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final setup = await _controller();
      addTearDown(setup.controller.dispose);
      await setup.controller.selectTopicListMode(TopicListMode.newActivity);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(
              body: MainContent(layout: ShellLayout.expanded),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final category = tester.getRect(
        find.byKey(const ValueKey('topic-list-category-filter')),
      );
      final feed = tester.getRect(
        find.byKey(const ValueKey('topic-list-feed-menu')),
      );
      expect(category.center.dy, feed.center.dy);
      expect(find.text('People'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final fullShell in [false, true]) {
    testWidgets(
      'feed select retains keyboard focus across routes (full shell: $fullShell)',
      (tester) async {
        final setup = await _controller();
        addTearDown(setup.controller.dispose);
        final semantics = tester.ensureSemantics();
        try {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            ShellScope(
              controller: setup.controller,
              child: MaterialApp(
                theme: fullShell ? AppTheme.dark : AppTheme.light,
                home: Scaffold(
                  body: fullShell
                      ? const MainContent(layout: ShellLayout.compact)
                      : const TopicListNavigation(child: SizedBox()),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await _selectFeed(tester, 'topic-list-top');
          expect(
            setup.controller.currentTopicListMode,
            TopicListMode.topYearly,
          );
          await setup.controller.selectTopicListMode(TopicListMode.topWeekly);
          await tester.pumpAndSettle();
          final trigger = find.byKey(const ValueKey('topic-list-feed-menu'));
          expect(
            find.descendant(of: trigger, matching: find.text('Top · Week')),
            findsOneWidget,
          );
          await tester.tap(trigger);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.end);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(setup.controller.currentTopicListMode, TopicListMode.popular);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets(
    'new activity menu preserves keyboard selection and route state',
    (tester) async {
      final setup = await _controller();
      addTearDown(setup.controller.dispose);
      await setup.controller.selectTopicListMode(TopicListMode.newActivity);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          ShellScope(
            controller: setup.controller,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: const Scaffold(
                body: TopicListNavigation(child: SizedBox()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final all = find.byKey(const ValueKey('topic-list-new-all'));
        final topics = find.byKey(const ValueKey('topic-list-new-topics'));
        final replies = find.byKey(const ValueKey('topic-list-new-replies'));
        await _openFeed(tester);
        expect(tester.getSemantics(all).label, 'All, 1059 topics, selected');
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        // Latest, Unread, All, Topics.
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        }
        expect(
          setup.controller.currentTopicListMode,
          TopicListMode.newActivity,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(setup.controller.currentTopicListMode, TopicListMode.newTopics);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('topic-list-feed-menu')),
            matching: find.text('New · Topics'),
          ),
          findsOneWidget,
        );
        await _openFeed(tester);
        expect(
          tester.getSemantics(topics).label,
          'Topics, 1054 topics, selected',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        for (var i = 0; i < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(setup.controller.currentTopicListMode, TopicListMode.newReplies);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('topic-list-feed-menu')),
            matching: find.text('New · Replies'),
          ),
          findsOneWidget,
        );
        await _openFeed(tester);
        expect(
          tester.getSemantics(replies).label,
          'Replies, 5 topics, selected',
        );
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(
          setup.controller.currentTopicListMode,
          TopicListMode.newActivity,
        );
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final scenario in [
    (
      name: 'desktop',
      platform: TargetPlatform.macOS,
      size: const Size(1000, 700),
      layout: ShellLayout.expanded,
      forumTabsEnabled: true,
    ),
    (
      name: 'compact',
      platform: TargetPlatform.iOS,
      size: const Size(360, 800),
      layout: ShellLayout.compact,
      forumTabsEnabled: false,
    ),
  ]) {
    testWidgets(
      'signed-out ${scenario.name} discovery keeps the feed selector above filters and loads their feeds',
      (tester) async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = scenario.platform;
        try {
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          const category = TopicCategory(
            id: 42,
            name: 'Support',
            slug: 'support',
            color: '3188CC',
          );
          const categoryTopic = Topic(
            id: 9,
            title: 'Public support topic',
            slug: 'public-support-topic',
          );
          final setup = await _controller(
            user: null,
            forumTabsEnabled: scenario.forumTabsEnabled,
            categoryList: const [category],
            extraFeeds: const {
              '/c/support/42.json': [categoryTopic],
            },
          );
          final controller = setup.controller;
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            ShellScope(
              controller: controller,
              child: MaterialApp(
                theme: AppTheme.dark,
                home: Scaffold(body: MainContent(layout: scenario.layout)),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(controller.currentInstance?.user, isNull);
          final primary = find.byKey(const ValueKey('topic-list-primary-row'));
          expect(primary, findsOneWidget);
          // A phone's view is one pill, a desktop's a switch of segments.
          final phone = scenario.platform == TargetPlatform.iOS;
          final pill = find.byKey(const ValueKey('topic-list-feed-menu'));
          expect(
            phone ? pill : find.byKey(const ValueKey('topic-list-view-switch')),
            findsOneWidget,
          );
          expect(
            phone
                ? find.descendant(of: pill, matching: find.text('Latest'))
                : find.byKey(const ValueKey('topic-list-view-latest')),
            findsOneWidget,
          );
          expect(find.text('More'), findsNothing);
          expect(find.byKey(TopicCreateButton.buttonKey), findsNothing);
          final categoryFilter = tester.getRect(
            find.byKey(const ValueKey('topic-list-category-filter')),
          );
          expect(
            categoryFilter.top,
            greaterThanOrEqualTo(tester.getRect(primary).bottom),
          );
          await _selectFeed(tester, 'topic-list-top');
          await tester.pumpAndSettle();
          expect(controller.currentTopicListMode, TopicListMode.topYearly);
          expect(find.text('Top this year'), findsOneWidget);
          await tester.tap(
            phone ? pill : find.byKey(const ValueKey('topic-list-view-top')),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Week'));
          await tester.tap(find.text('Week'));
          await tester.pumpAndSettle();
          expect(controller.currentTopicListMode, TopicListMode.topWeekly);
          expect(find.text('Top this week'), findsOneWidget);
          await _selectFeed(tester, 'topic-list-popular');
          await tester.pumpAndSettle();
          expect(controller.currentTopicListMode, TopicListMode.popular);
          expect(find.text('Popular topic'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('topic-list-top-period')),
            findsNothing,
          );
          await _selectFeed(tester, 'topic-list-latest');
          await tester.pumpAndSettle();
          expect(find.text('Latest topic'), findsOneWidget);

          await tester.ensureVisible(
            find.byKey(const ValueKey('topic-list-category-filter')),
          );
          await _chooseCategory(tester, category.id);
          expect(controller.currentContent?.categoryId, category.id);
          expect(find.text('Public support topic'), findsOneWidget);
          expect(primary, findsOneWidget);
          expect(find.byKey(const ValueKey('topic-list-new')), findsNothing);
          expect(find.byKey(const ValueKey('topic-list-unseen')), findsNothing);
          expect(setup.api.feedPaths.where((path) => path != '/filter.json'), [
            '/latest.json',
            '/top.json?period=yearly',
            '/top.json?period=weekly',
            '/hot.json',
            '/c/support/42.json',
          ]);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      },
    );
  }

  for (final signedIn in [false, true]) {
    testWidgets('empty touch topic footer collapses (signed in: $signedIn)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final setup = await _controller(user: signedIn ? _user : null);
      addTearDown(setup.controller.dispose);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(
            theme: AppTheme.dark.copyWith(platform: TargetPlatform.android),
            home: const Scaffold(body: TopicListBottomBar()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final footer = find.byKey(const ValueKey('topic-list-bottom-bar'));
      expect(footer, findsNothing);
      if (signedIn) {
        await setup.controller.selectTopicListMode(TopicListMode.newActivity);
        await tester.pumpAndSettle();
        expect(footer, findsOneWidget);
        expect(
          find.byKey(const ValueKey('dismiss-new-topics')),
          findsOneWidget,
        );
        await setup.controller.selectTopicListMode(TopicListMode.latest);
        await tester.pumpAndSettle();
        expect(footer, findsNothing);
      }
      setup.controller.openTopicFromList(_latestTopic);
      await tester.pumpAndSettle();
      expect(footer, findsOneWidget);
      expect(find.byKey(const ValueKey('inbox-next-topic')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('signed-out readers cannot select personal topic lists', () async {
    final setup = await _controller(user: null);
    addTearDown(setup.controller.dispose);
    await setup.controller.loadFeed('latest');
    final initialPaths = List<String>.of(setup.api.feedPaths);
    for (final mode in [
      TopicListMode.newActivity,
      TopicListMode.newTopics,
      TopicListMode.newReplies,
      TopicListMode.unread,
      TopicListMode.unseen,
    ]) {
      await setup.controller.selectTopicListMode(mode);
      expect(setup.controller.currentTopicListMode, TopicListMode.latest);
    }
    expect(setup.api.feedPaths, initialPaths);
  });

  for (final unifiedNewEnabled in [false, true]) {
    testWidgets(
      'Unseen preserves category and tags with unified New $unifiedNewEnabled',
      (tester) async {
        const category = TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '3188CC',
        );
        final filtered = ContentRoute.filteredTopicList(
          TopicListMode.unseen,
          categoryId: category.id,
          tags: const ['design', 'mobile'],
        );
        final filteredLatest = ContentRoute.filteredTopicList(
          TopicListMode.latest,
          categoryId: category.id,
          tags: const ['design', 'mobile'],
        );
        final setup = await _controller(
          user: DiscourseUser(
            id: 7,
            username: 'sam',
            unifiedNewEnabled: unifiedNewEnabled,
          ),
          categoryList: const [category],
          extraFeeds: {
            '/c/support/42.json': [_latestTopic],
            filteredLatest.feedPath!: [_latestTopic],
            filtered.feedPath!: [_unseenTopic],
          },
        );
        final controller = setup.controller;
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          ShellScope(
            controller: controller,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: const Scaffold(
                body: MainContent(layout: ShellLayout.expanded),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        controller.selectTopicListCategory(category);
        await tester.pumpAndSettle();
        controller.selectTopicListTags(['mobile', 'design']);
        await tester.pumpAndSettle();

        await _selectFeed(tester, 'topic-list-unseen');
        expect(setup.api.feedPaths.last, filtered.feedPath);
        expect(controller.currentTopicListMode, TopicListMode.unseen);
        expect(controller.topicListContent?.categoryId, category.id);
        expect(controller.topicListContent?.tagNames, ['design', 'mobile']);
        expect(find.text('Unseen untracked reply'), findsOneWidget);

        controller.clearTopicListFilters();
        await tester.pumpAndSettle();
        expect(setup.api.feedPaths.last, '/unseen.json');
        expect(controller.currentTopicListMode, TopicListMode.unseen);
        expect(controller.topicListContent?.categoryId, isNull);
        expect(controller.topicListContent?.tagNames, isEmpty);
        expect(find.text('Unseen untracked reply'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('toolbar retains aligned filters without a local search field', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final setup = await _controller(canCreateTopics: true);
    addTearDown(setup.controller.dispose);
    for (final width in [1800.0, 1120.0, 390.0]) {
      tester.view.physicalSize = Size(width, 700);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const Scaffold(
              body: MainContent(layout: ShellLayout.expanded),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-list-bottom-bar')), findsNothing);
      final card = tester.getRect(find.byKey(const ValueKey('topic-card-1')));
      final filters = tester.getRect(
        find.byKey(const ValueKey('topic-list-filter-bar')),
      );
      final refinement = tester.getRect(
        find.byKey(const ValueKey('topic-list-feed-row')),
      );
      expect(filters.left, greaterThanOrEqualTo(card.left));
      expect(refinement.right, closeTo(card.right, 1));
      if (width >= 1120) {
        final feed = tester.getRect(
          find.byKey(const ValueKey('topic-list-feed-menu')),
        );
        final category = tester.getRect(
          find.byKey(const ValueKey('topic-list-category-filter')),
        );
        final tags = tester.getRect(
          find.byKey(const ValueKey('topic-list-tag-filter')),
        );
        expect(category.center.dy, closeTo(feed.center.dy, 1));
        expect(tags.center.dy, closeTo(feed.center.dy, 1));
        expect(category.left, greaterThan(feed.right));
        expect(tags.left, greaterThan(category.right));
      }
      expect(tester.takeException(), isNull);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('feed, category and tag controls share the content limit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final setup = await _controller();
    addTearDown(setup.controller.dispose);
    for (final direction in TextDirection.values) {
      for (final width in [1800.0, 600.0]) {
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpWidget(
          ContentSettingsScope(
            controller: setup.controller.appSettings,
            child: ShellScope(
              controller: setup.controller,
              child: MaterialApp(
                theme: AppTheme.dark,
                home: Directionality(
                  textDirection: direction,
                  child: const Scaffold(
                    body: MainContent(layout: ShellLayout.expanded),
                  ),
                ),
              ),
            ),
          ),
        );
        for (final limited in [false, true, false]) {
          await setup.controller.appSettings.setLimitContentSize(limited);
          await tester.pumpAndSettle();
          final row = tester.getRect(
            find.byKey(const ValueKey('topic-list-feed-row')),
          );
          final pane = tester.getRect(
            find.byKey(const ValueKey('inbox-topic-list-pane')),
          );
          final inset = limited && pane.width > 825
              ? (pane.width - 825) / 2
              : 0.0;
          expect(row.left, closeTo(pane.left + inset + 16, 0.001));
          expect(row.right, closeTo(pane.right - inset - 16, 0.001));
          for (final key in [
            'topic-list-feed-menu',
            'topic-list-category-filter',
            'topic-list-tag-filter',
          ]) {
            final control = tester.getRect(find.byKey(ValueKey(key)));
            expect(control.left, greaterThanOrEqualTo(row.left));
            expect(control.right, lessThanOrEqualTo(row.right));
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'heading and feed selector fit with shell creation when resizing',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final setup = await _controller(canCreateTopics: true);
      addTearDown(setup.controller.dispose);
      for (final width in [1800.0, 390.0]) {
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpWidget(
          ShellScope(
            controller: setup.controller,
            child: MaterialApp(
              theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
              home: const Scaffold(body: AdaptiveShell()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final heading = tester.getRect(
          find.byKey(const ValueKey('topic-list-heading')),
        );
        final select = tester.getRect(
          find.byKey(const ValueKey('topic-list-feed-menu')),
        );
        final create = tester.getRect(find.byKey(TopicCreateButton.buttonKey));
        expect(select.top, greaterThanOrEqualTo(heading.top));
        expect(
          create.bottom,
          lessThanOrEqualTo(tester.view.physicalSize.height),
        );
        expect(select.right, lessThanOrEqualTo(tester.view.physicalSize.width));
        expect(
          find.byKey(const ValueKey('topic-list-category-filter')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('category and tag selections preserve each other in the feed', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 21,
      name: 'Discourse Native App',
      color: '563A93',
      slug: 'discourse-native-app',
    );
    const child = TopicCategory(
      id: 22,
      name: 'Design',
      color: '3188CC',
      slug: 'design',
      parentCategoryId: 21,
    );
    const ux = SidebarTag(id: 31, name: 'UX', slug: 'ux');
    const categoryTopic = Topic(
      id: 30,
      title: 'Category topic',
      slug: 'category-topic',
    );
    const combinedTopic = Topic(
      id: 31,
      title: 'Combined topic',
      slug: 'combined-topic',
    );
    final setup = await _controller(
      categoryList: const [parent, child],
      categorySiteTopTags: const [ux],
      extraFeeds: const {
        '/c/discourse-native-app/21.json': [categoryTopic],
        '/tag/ux.json': [combinedTopic],
        '/tags/c/discourse-native-app/21/ux.json': [combinedTopic],
        '/tags/c/discourse-native-app/design/22/ux.json': [combinedTopic],
        '/c/discourse-native-app/design/22.json': [categoryTopic],
      },
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);

    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: MainContent(layout: ShellLayout.expanded)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectHeading(String title) => expect(
      tester.widget<Text>(find.byKey(const ValueKey('topic-list-title'))).data,
      title,
    );
    expectHeading('Latest topics');
    controller.selectTopicListCategory(parent);
    await tester.pumpAndSettle();
    expect(controller.currentContent?.categoryId, parent.id);
    expectHeading(parent.name);
    expect(controller.currentContent?.tagName, isNull);
    expect(controller.currentTopicListMode, TopicListMode.latest);
    expect(find.text('Category topic'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic-list-category-filter')),
      findsOneWidget,
    );

    controller.selectTopicListTag(ux.slug);
    await tester.pumpAndSettle();
    expect(
      controller.currentContent?.feedPath,
      '/tags/c/discourse-native-app/21/ux.json',
    );
    expect(controller.currentContent?.categoryId, parent.id);
    expect(controller.currentContent?.tagName, ux.slug);
    expectHeading(parent.name);
    expect(find.text('Combined topic'), findsOneWidget);

    controller.selectTopicListCategory(null);
    await tester.pumpAndSettle();
    expect(controller.currentContent?.feedPath, '/tag/ux.json');
    expect(controller.currentContent?.categoryId, isNull);
    expectHeading('Latest topics');
    expect(controller.currentContent?.tagName, ux.slug);

    controller.selectTopicListCategory(parent);
    await tester.pumpAndSettle();
    expect(
      controller.currentContent?.feedPath,
      '/tags/c/discourse-native-app/21/ux.json',
    );

    controller.selectTopicListCategory(child);
    await tester.pumpAndSettle();
    expect(
      controller.currentContent?.feedPath,
      '/tags/c/discourse-native-app/design/22/ux.json',
    );
    expect(controller.currentContent?.categoryId, child.id);
    expectHeading(child.name);
    expect(controller.currentContent?.tagName, ux.slug);

    tester.view.physicalSize = const Size(651, 700);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-list-category-filter')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('topic-list-tag-filter')), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.selectTopicListTag(null);
    await tester.pumpAndSettle();
    expect(
      controller.currentContent?.feedPath,
      '/c/discourse-native-app/design/22.json',
    );
    expect(controller.currentContent?.categoryId, child.id);
    expect(controller.currentContent?.tagName, isNull);
    expectHeading(child.name);

    controller.clearTopicListFilters();
    await tester.pumpAndSettle();
    expect(
      controller.currentContent,
      ContentRoute.topicList(TopicListMode.latest),
    );
    expect(find.text('Latest topic'), findsOneWidget);
    expectHeading('Latest topics');
    expect(find.textContaining('matching topics'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category routes show their names and retain the feed selector', (
    tester,
  ) async {
    const parent = TopicCategory(
      id: 21,
      name: 'Discourse Native App',
      color: '563A93',
      slug: 'discourse-native-app',
    );
    const child = TopicCategory(
      id: 22,
      name: 'Design',
      color: '3188CC',
      slug: 'design',
      parentCategoryId: 21,
    );
    const categories = [parent, child];
    final categoriesById = {
      for (final category in categories) category.id: category,
    };
    final setup = await _controller(
      categoryList: categories,
      extraFeeds: const {
        '/c/discourse-native-app/21.json': [],
        '/c/discourse-native-app/design/22.json': [],
      },
    );
    final controller = setup.controller;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
          home: const Scaffold(body: MainContent(layout: ShellLayout.expanded)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final category in categories) {
      controller.selectDestination(
        buildCategoryDestination(category, categoriesById: categoriesById),
      );
      await tester.pumpAndSettle();

      expect(controller.currentContent?.categoryId, category.id);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('topic-list-title')))
            .data,
        category.name,
      );
      expect(controller.currentTopicListMode, TopicListMode.latest);
      expect(
        find.byKey(const ValueKey('topic-list-primary-row')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic-list-feed-menu')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('category-notification-level-button')),
        findsOneWidget,
      );
    }

    const renamed = TopicCategory(
      id: 22,
      name: 'Design and product research across all community experiences',
      slug: 'design',
      color: '3188CC',
      parentCategoryId: 21,
    );
    controller.store.put(controller.currentInstance!.url, renamed);
    await tester.pump();
    final heading = find.byKey(const ValueKey('topic-list-title'));
    expect(tester.widget<Text>(heading).data, renamed.name);
    expect(find.byTooltip(renamed.name), findsNothing);
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(heading).maxLines, 1);
    expect(tester.widget<Text>(heading).overflow, TextOverflow.ellipsis);
    expect(tester.getRect(heading).right, lessThan(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'feed tabs can be reached and clicked in the desktop topic pane',
    (tester) async {
      final setup = await _controller();
      addTearDown(setup.controller.dispose);
      setup.api.topics[_latestTopic.id] = topicPayload(
        id: _latestTopic.id,
        title: _latestTopic.title,
        posts: const [
          Post(
            id: 11,
            postNumber: 1,
            username: 'sam',
            cooked: '<p>Latest topic body</p>',
          ),
        ],
      );
      await setup.controller.loadFeed('latest');
      tester.view.physicalSize = const Size(1800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      setup.controller.openTopic(_latestTopic);
      final theme = AppTheme.dark.copyWith(platform: TargetPlatform.macOS);
      await tester.pumpWidget(
        ShellScope(
          controller: setup.controller,
          child: MaterialApp(theme: theme, home: const AdaptiveShell()),
        ),
      );
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer();
      await tester.tap(find.byKey(const ValueKey('topic-list-feed-menu')));
      await tester.pumpAndSettle();
      final tab = find.byKey(const ValueKey('topic-list-popular'));
      await tester.ensureVisible(tab);
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(tab));
      await tester.pumpAndSettle();
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(setup.controller.currentTopicListMode, TopicListMode.popular);
    },
  );

  testWidgets('wide shell divides the sidebar from main content', (
    tester,
  ) async {
    final setup = await _controller();
    final controller = setup.controller;
    addTearDown(controller.dispose);

    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(theme: AppTheme.dark, home: const AdaptiveShell()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('rail-sidebar-toggle')));
    await tester.pumpAndSettle();

    final handle = find.byKey(const ValueKey('sidebar-resize-handle'));
    expect(handle, findsOneWidget);
    expect(tester.getSize(handle).width, greaterThan(0));
    expect(
      tester.getTopLeft(find.byType(MainContent)).dx,
      greaterThanOrEqualTo(tester.getTopRight(find.byType(InstanceSidebar)).dx),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('legacy New has no reply subset and counts only new topics', (
    tester,
  ) async {
    const user = DiscourseUser(
      id: 8,
      username: 'lee',
      sidebarShowCountOfNewItems: true,
    );
    final setup = await _controller(user: user);
    final controller = setup.controller;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: TopicListNavigation(child: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TopicFeedMenu>(find.byType(TopicFeedMenu)).newCount,
      1054,
    );
    expect(controller.newActivityCount, 1054);
    expect(controller.sidebarBadgeFor('latest').count, 5);

    await controller.selectTopicListMode(TopicListMode.newReplies);

    expect(controller.currentTopicListMode, TopicListMode.latest);
    expect(setup.api.feedPaths, isNot(contains('/new.json?subset=replies')));

    await controller.selectTopicListMode(TopicListMode.newActivity);

    expect(controller.currentTopicListMode, TopicListMode.newActivity);
    expect(setup.api.feedPaths, contains('/new.json'));
    await tester.pumpAndSettle();
  });

  test('uses the forum-configured default period when entering Top', () async {
    final setup = await _controller(
      config: const SiteConfig(topPageDefaultPeriod: 'monthly'),
    );
    addTearDown(setup.controller.dispose);

    expect(setup.controller.defaultTopTopicListMode, TopicListMode.topMonthly);
  });
}

Future<void> _captureProductionRow(
  WidgetTester tester,
  String? directory,
  String name,
) async {
  if (directory == null) return;
  await tester.runAsync(() async {
    final image = await tester
        .renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('topic-list-production-review')),
        )
        .toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$directory/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Text _tabText(WidgetTester tester, String key) => tester.widget<Text>(
  find
      .descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text))
      .first,
);

Future<({ShellController controller, FakeDiscourseApi api})> _controller({
  DiscourseUser? user = _user,
  SiteConfig config = const SiteConfig.unknown(),
  SiteConfig? remoteConfig,
  Completer<void>? siteConfigGate,
  Completer<void>? trackingStateGate,
  TopicTrackingState? trackingState,
  List<TopicCategory> categoryList = const [],
  List<SidebarTag> categorySiteTopTags = const [],
  List<SidebarTag> tagList = const [],
  Map<String, List<TopicFilterLookupValue>> filterTagSearches = const {},
  Map<String, List<Topic>> extraFeeds = const {},
  Map<String, Completer<void>> feedGates = const {},
  bool canCreateTopics = false,
  bool forumTabsEnabled = false,
}) async {
  final totals = user == null
      ? const NotificationTotals()
      : user.unifiedNewEnabled
      ? _unifiedTotals
      : _legacyTotals;
  final site = instance(
    'meta.discourse.org',
    title: 'Discourse Meta',
  ).copyWith(user: user, notificationTotals: totals, config: config);
  final authenticator = FakeAuthenticator();
  if (user != null) authenticator.keys[site.url] = 'api-key';
  final api = FakeDiscourseApi(
    topics: {},
    feedGates: feedGates,
    siteConfigGate: siteConfigGate,
    siteConfigs: {site.url: ?remoteConfig},
    creatableFeedPaths: canCreateTopics ? const {'/latest.json'} : const {},
    user: user,
    totals: totals,
    trackingStateGate: trackingStateGate,
    trackingState:
        trackingState ??
        TopicTrackingState([
          for (var index = 0; index < 1054; index++)
            TrackedTopicState(
              topicId: 1000 + index,
              highestPostNumber: 1,
              createdInNewPeriod: true,
            ),
          for (var index = 0; index < 5; index++)
            TrackedTopicState(
              topicId: 3000 + index,
              highestPostNumber: 2,
              lastReadPostNumber: 1,
              notificationLevel: 2,
            ),
        ]),
    feeds: {
      '/latest.json': [_latestTopic],
      '/new.json': [_allNewTopic],
      '/new.json?subset=topics': [_newTopic],
      '/new.json?subset=replies': [_newReply],
      '/unseen.json': [_unseenTopic],
      '/top.json?period=yearly': [_topYearTopic],
      '/top.json?period=weekly': [_topWeekTopic],
      '/hot.json': [_popularTopic],
      ...extraFeeds,
    },
    categoryList: categoryList,
    categorySiteTopTags: categorySiteTopTags,
    filterTagSearches: {
      '': [
        for (final tag in categorySiteTopTags)
          TopicFilterLookupValue(name: tag.name),
      ],
      ...filterTagSearches,
    },
    tagList: tagList,
  );
  final controller = ShellController(
    instanceStore: FakeInstanceStore([site]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: forumTabsEnabled,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
  );
  await controller.load();
  return (controller: controller, api: api);
}

Future<void> _selectFeed(WidgetTester tester, String key) async {
  final view = key.startsWith('topic-list-top')
      ? 'top'
      : key.contains('new')
      ? 'newActivity'
      : key.endsWith('popular')
      ? 'trending'
      : key.substring('topic-list-'.length);
  final segment = find.byKey(ValueKey('topic-list-view-$view'));
  if (segment.evaluate().isNotEmpty) {
    await tester.tap(segment);
    await tester.pumpAndSettle();
    if (find.byType(DDropdownMenuContent).evaluate().isEmpty) return;
  } else {
    await tester.tap(find.byKey(const ValueKey('topic-list-feed-menu')));
    await tester.pumpAndSettle();
  }
  if (key == 'topic-list-new' &&
      find.byKey(const ValueKey('topic-list-new-all')).evaluate().isNotEmpty) {
    key = 'topic-list-new-all';
  }
  final choice = find.byKey(
    ValueKey(key == 'topic-list-top' ? 'topic-list-top-period-yearly' : key),
  );
  final handle = find.byKey(const ValueKey('sheet-drag-handle'));
  if (handle.evaluate().isNotEmpty) {
    await tester.drag(handle, const Offset(0, -350));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(choice);
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

Future<void> _openFeed(WidgetTester tester) async {
  final fresh = find.byKey(const ValueKey('topic-list-view-newActivity'));
  final mobile = switch (Theme.of(
    tester.element(find.byType(TopicFeedMenu)),
  ).platform) {
    TargetPlatform.iOS ||
    TargetPlatform.android ||
    TargetPlatform.fuchsia => true,
    _ => false,
  };
  await tester.tap(
    !mobile && fresh.evaluate().isNotEmpty
        ? fresh
        : find.byKey(const ValueKey('topic-list-feed-menu')),
  );
  await tester.pumpAndSettle();
}

Finder _filterField() => find.descendant(
  of: find.byKey(const ValueKey('topic-filter-input')),
  matching: find.byType(TextField),
);

Finder _filterOption(WidgetTester tester, String value) {
  final list = tester.widget<DCommandList<String>>(
    find.byType(DCommandList<String>),
  );
  final items = list.children
      .whereType<DCommandGroup<String>>()
      .expand((group) => group.items)
      .toList();
  expect(
    items.map((item) => item.value),
    contains(value),
    reason:
        'Filter draft: ${tester.widget<TextField>(_filterField()).controller!.text}',
  );
  final item = items.singleWhere((item) => item.value == value);
  return find.byKey(item.key!);
}

Future<void> _openFilter(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey('topic-list-$key-filter')));
  await tester.pumpAndSettle();
}

Future<void> _finishFilter(WidgetTester tester) async {
  final done = find.byKey(const ValueKey('topic-filter-done-tags'));
  if (done.evaluate().isNotEmpty) {
    await tester.ensureVisible(done);
    await tester.tap(done);
  } else {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  }
  await tester.pumpAndSettle();
}

Future<void> _chooseCategory(
  WidgetTester tester,
  int id, {
  List<int> parents = const [],
}) async {
  await _openFilter(tester, 'category');
  for (final parent in parents) {
    await tester.tap(
      find.byKey(ValueKey('topic-filter-category-into-$parent')),
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(_filterOption(tester, 'category:$id'));
  await tester.pumpAndSettle();
}

Future<void> _toggleTag(WidgetTester tester, String tag) async {
  final value = tag.contains(RegExp(r'\s')) ? '"$tag"' : tag;
  final option = _filterOption(tester, 'tag:$value');
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
}
