import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart'
    show
        DButton,
        DButtonDecoration,
        DButtonShape,
        DMarker,
        DMarkerVariant,
        DSeparator,
        DTokens;
import 'package:discourse_native/src/data/store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/storable.dart';
import 'package:discourse_native/src/shell/app_settings_controller.dart';
import 'package:discourse_native/src/shell/content_reading_lane.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/stream_day_separator.dart';
import 'package:discourse_native/src/shell/topic_post_sliver.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/button_surface.dart';
import 'support/fakes.dart';
import 'support/finders.dart';
import 'support/topic_post_list.dart';

const newSinceLastVisit = 'New since your last visit';

void main() {
  testWidgets('first topic layout shares the date marker pass', (tester) async {
    final site = instance('meta.example');
    const postCount = 60;
    const firstOffscreenPost = 31;
    final store = _CountingPostStore(firstOffscreenPost);
    final controller = _controller(site, store: store);
    addTearDown(controller.dispose);
    await controller.load();
    final early = DateTime(2026, 10);
    final posts = [
      for (var id = 1; id <= postCount; id++)
        _post(id, day: early.add(Duration(days: id)), long: true),
    ];
    store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'First frame',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'first-frame', title: 'First frame'),
    );
    store.offscreenReads = 0;
    await tester.pumpWidget(_topicView(controller));
    expect(find.byType(TopicPostSliver), findsOneWidget);
    expect(find.text('Post $firstOffscreenPost'), findsNothing);
    // One read for the loaded window, one for both kinds of date markers.
    expect(
      store.offscreenReads,
      lessThanOrEqualTo(2 * (postCount - firstOffscreenPost + 1)),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('floating date push retains the date artwork', (tester) async {
    final site = instance('meta.example');
    final firstDay = DateTime(2020, 1, 2);
    final secondDay = DateTime(2020, 1, 3);
    final posts = [
      for (var id = 1; id <= 12; id++)
        _post(id, day: id <= 6 ? firstDay : secondDay),
    ];
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
    );
    await tester.pumpWidget(_topicView(controller));
    await tester.pumpAndSettle();
    final list = topicPostList(tester);
    list.listController!.jumpToItem(
      index: 5 * 2,
      scrollController: list.controller!,
      alignment: 0,
    );
    await tester.pumpAndSettle();
    final floating = find.byWidgetPredicate(
      (widget) => widget is StreamDaySeparator && widget.floating,
    );
    final date = find.descendant(of: floating, matching: find.byType(DButton));
    var moved = 0;
    for (var step = 0; step < 130; step++) {
      final before = tester.widget<StreamDaySeparator>(floating);
      final beforeElement = tester.element(floating);
      final beforeTop = tester.getTopLeft(date).dy;
      list.controller!.position.pointerScroll(2);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump();
      final after = tester.widget<StreamDaySeparator>(floating);
      if (before.day != after.day ||
          (tester.getTopLeft(date).dy - beforeTop).abs() <= .1) {
        continue;
      }
      moved++;
      expect(after, same(before));
      expect(tester.element(floating), same(beforeElement));
    }
    expect(moved, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  setUpAll(() async {
    if (Platform.environment['THREAD_NOTES_RENDER_DIR'] == null) return;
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
  testWidgets('last visit marker follows each entry boundary', (tester) async {
    for (final lastRead in <int?>[null, 0, 1, 2, 3]) {
      final site = instance('meta.example');
      final controller = _controller(site);
      addTearDown(controller.dispose);
      await controller.load();
      final posts = [
        for (var number = 1; number <= 3; number++)
          Post(
            id: number,
            postNumber: number,
            username: 'sam',
            cooked: '<p>Post $number</p>',
          ),
      ];
      controller.store
        ..put(
          site.url,
          TopicDetail(
            id: 1,
            title: 'A conversation',
            stream: const [1, 2, 3],
            postsCount: 3,
            lastReadPostNumber: lastRead,
          ),
        )
        ..putAll(site.url, posts);
      controller.pushContent(
        ContentRoute.topic(
          topicId: 1,
          slug: 'conversation',
          title: 'A conversation',
        ),
      );
      const capture = ValueKey('visit-capture');
      await tester.pumpWidget(
        RepaintBoundary(key: capture, child: _topicView(controller)),
      );
      await tester.pumpAndSettle();
      final shown = lastRead != null && lastRead > 0 && lastRead < 3;
      expect(
        find.text(newSinceLastVisit),
        shown ? findsOneWidget : findsNothing,
      );
      if (shown) {
        expect(
          find.byKey(ValueKey('topic-last-visit-${lastRead + 1}')),
          findsOneWidget,
        );
        // Read receipts must not move the marker during this visit.
        controller.store.put(
          site.url,
          const TopicDetail(
            id: 1,
            title: 'A conversation',
            stream: [1, 2, 3],
            postsCount: 3,
            lastReadPostNumber: 3,
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(
          find.byKey(ValueKey('topic-last-visit-${lastRead + 1}')),
          findsOneWidget,
        );
        controller.openCurrentTopicPost(1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('topic-last-visit-${lastRead + 1}')),
          findsOneWidget,
        );
      }
      final output = Platform.environment['THREAD_NOTES_RENDER_DIR'];
      if (lastRead == 1 && output != null) {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(capture),
          );
          final image = await boundary.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File(
            '$output/last-visit.png',
          ).writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final postType in [Post.smallActionPostType, Post.regularPostType]) {
    testWidgets('own live post does not introduce an unread marker $postType', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(800, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final site = instance(
        'meta.example',
        user: const DiscourseUser(id: 7, username: 'joffreyj'),
      );
      final controller = _controller(site);
      addTearDown(controller.dispose);
      await controller.load();
      controller.store
        ..put(
          site.url,
          const TopicDetail(
            id: 1,
            title: 'One',
            stream: [1],
            postsCount: 1,
            lastReadPostNumber: 1,
          ),
        )
        ..put(site.url, _post(1, day: DateTime(2026, 10, 28)));
      controller.pushContent(
        ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
      );
      await tester.pumpWidget(_topicView(controller));
      await tester.pumpAndSettle();
      expect(find.text(newSinceLastVisit), findsNothing);

      controller.store
        ..put(
          site.url,
          Post(
            id: 2,
            postNumber: 2,
            userId: 7,
            username: 'joffreyj',
            cooked: '<p>My reply</p>',
            postType: postType,
            actionCode: postType == Post.smallActionPostType ? 'closed' : null,
          ),
        )
        ..update<TopicDetail>(site.url, 1, (topic) => topic.withPostId(2));
      await tester.pumpWidget(_topicView(controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(2)), findsOneWidget);
      expect(find.text(newSinceLastVisit), findsNothing);

      controller.store
        ..put(site.url, _post(3, day: DateTime(2026, 10, 28)))
        ..update<TopicDetail>(site.url, 1, (topic) => topic.withPostId(3));
      await tester.pumpWidget(_topicView(controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-last-visit-3')), findsOneWidget);
      expect(find.text(newSinceLastVisit), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('unread entry markers skip the current user’s small actions', (
    tester,
  ) async {
    for (final scenario in [
      (authors: {2: 'JoffreyJ'}, loaded: [1, 2], marker: null),
      (authors: {2: 'JoffreyJ', 3: 'sam'}, loaded: [1, 2, 3], marker: 3),
      (authors: {2: 'sam', 3: 'JoffreyJ'}, loaded: [1, 2, 3], marker: 2),
      (authors: {2: 'sam'}, loaded: [1, 2], marker: 2),
      (authors: {3: 'JoffreyJ', 4: 'sam'}, loaded: [3, 4], marker: null),
    ]) {
      final site = instance(
        'meta.example',
        user: const DiscourseUser(username: 'joffreyj'),
      );
      final controller = _controller(site);
      addTearDown(controller.dispose);
      await controller.load();
      controller.store
        ..put(
          site.url,
          TopicDetail(
            id: 1,
            title: 'One',
            stream: scenario.loaded,
            postsCount: scenario.loaded.last,
            lastReadPostNumber: 1,
          ),
        )
        ..putAll(site.url, [
          if (scenario.loaded.first == 1) _post(1, day: DateTime(2026, 10, 28)),
          for (final entry in scenario.authors.entries)
            Post(
              id: entry.key,
              postNumber: entry.key,
              username: entry.value,
              cooked: '',
              postType: Post.smallActionPostType,
              actionCode: 'closed',
            ),
        ]);
      controller.pushContent(
        ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
      );
      // Small actions keep a post card's room; the whole stream stays built.
      tester.view
        ..physicalSize = const Size(800, 1200)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_topicView(controller));
      await tester.pumpAndSettle();
      expect(
        find.text(newSinceLastVisit),
        scenario.marker == null ? findsNothing : findsOneWidget,
      );
      if (scenario.marker case final number?) {
        expect(
          find.byKey(ValueKey('topic-last-visit-$number')),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final layout in [
    (width: 390.0, limited: false, dark: false),
    (width: 1200.0, limited: false, dark: true),
    (width: 1200.0, limited: true, dark: false),
  ]) {
    testWidgets(
      'last visit is said as a small action in the post lane $layout',
      (tester) async {
        tester.view
          ..physicalSize = Size(layout.width, 1000)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final settings = AppSettingsController();
        addTearDown(settings.dispose);
        await settings.setLimitContentSize(layout.limited);
        final site = instance('meta.example');
        final controller = _controller(site);
        addTearDown(controller.dispose);
        await controller.load();
        controller.store
          ..put(
            site.url,
            const TopicDetail(
              id: 1,
              title: 'A conversation',
              stream: [1, 2, 3],
              postsCount: 3,
              lastReadPostNumber: 1,
            ),
          )
          ..putAll(site.url, [
            for (var number = 1; number <= 3; number++)
              Post(
                id: number,
                postNumber: number,
                username: 'sam',
                cooked: '<p>Post $number</p>',
              ),
          ]);
        controller.pushContent(
          ContentRoute.topic(
            topicId: 1,
            slug: 'conversation',
            title: 'A conversation',
          ),
        );
        final theme = layout.dark ? AppTheme.dark : AppTheme.light;
        await tester.pumpWidget(
          ContentSettingsScope(
            controller: settings,
            child: _topicView(controller, theme: theme),
          ),
        );
        await tester.pumpAndSettle();

        final marker = find.byKey(const ValueKey('topic-last-visit-2'));
        final label = find.descendant(
          of: marker,
          matching: find.text(newSinceLastVisit),
        );
        expect(label, findsOneWidget);
        final style = DefaultTextStyle.of(tester.element(label)).style;
        expect(style.fontSize, 13);
        expect(style.fontWeight, FontWeight.w400);
        final tokens = DTokens.of(tester.element(label));
        expect(
          style.color,
          Color.lerp(tokens.background, tokens.foreground, .62),
        );
        final count = find.descendant(
          of: marker,
          matching: find.text('2 posts'),
        );
        expect(count, findsOneWidget);
        expect(
          DefaultTextStyle.of(tester.element(count)).style.color,
          tokens.mutedForeground,
        );
        expect(
          find.descendant(of: marker, matching: find.byType(DSeparator)),
          findsNothing,
        );
        final mark = find.descendant(
          of: marker,
          matching: find.dIcon(DIcons.envelopeOpen),
        );
        expect(tester.getSize(mark), const Size.square(15));
        final postRect = tester.getRect(
          find.byKey(const ValueKey('topic-post-keyboard-2')),
        );
        expect(postRect.width, layout.limited ? 825 : layout.width);
        expect(tester.getCenter(mark).dx, postRect.left + 16 + 15);
        expect(tester.getRect(label).left, postRect.left + 16 + 30 + 9);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('last visit marker follows posts read on an earlier visit', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final site = instance('meta.example');
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        const TopicDetail(
          id: 1,
          title: 'A conversation',
          stream: [1, 2, 3, 4],
          postsCount: 4,
          lastReadPostNumber: 1,
        ),
      )
      ..putAll(site.url, [
        for (var number = 1; number <= 4; number++)
          Post(
            id: number,
            postNumber: number,
            username: 'sam',
            cooked: '<p>Post $number</p>',
          ),
      ]);
    // An earlier visit this session read through post 3. The held detail
    // still carries the last read it was fetched with.
    await controller.markTopicRead(
      site.url,
      1,
      3,
      caughtUp: false,
      readPostNumbers: const [2],
    );
    controller.pushContent(
      ContentRoute.topic(
        topicId: 1,
        slug: 'conversation',
        title: 'A conversation',
      ),
    );

    await tester.pumpWidget(_topicView(controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('topic-last-visit-4')), findsOneWidget);
    expect(find.text(newSinceLastVisit), findsOneWidget);
  });

  for (final loaded in [
    const [1, 3],
    const [3],
  ]) {
    testWidgets('last visit respects the loaded stream $loaded', (
      tester,
    ) async {
      final site = instance('meta.example');
      final controller = _controller(site);
      addTearDown(controller.dispose);
      await controller.load();
      controller.store
        ..put(
          site.url,
          TopicDetail(
            id: 1,
            title: 'One',
            stream: loaded,
            postsCount: loaded.length,
            lastReadPostNumber: 1,
          ),
        )
        ..putAll(site.url, [
          for (final number in loaded)
            Post(
              id: number,
              postNumber: number,
              username: 'sam',
              cooked: '<p>Post $number</p>',
            ),
        ]);
      controller.pushContent(
        ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
      );
      await tester.pumpWidget(_topicView(controller));
      await tester.pumpAndSettle();
      expect(
        find.text(newSinceLastVisit),
        loaded.length == 2 ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('skips reveal for a sliver child without a layout offset', (
    tester,
  ) async {
    const targetKey = ValueKey('target');
    await tester.pumpWidget(
      MaterialApp(
        home: CustomScrollView(
          slivers: [
            SliverList.list(
              children: const [SizedBox(key: targetKey, height: 100)],
            ),
          ],
        ),
      ),
    );

    final target = tester.renderObject<RenderBox>(find.byKey(targetKey));
    final viewport = RenderAbstractViewport.of(target);
    expect(getOffsetToRevealIfLaidOut(viewport, target, 0), isNotNull);

    RenderObject sliverChild = target;
    while (sliverChild.parent is! RenderSliver) {
      sliverChild = sliverChild.parent!;
    }
    expect(sliverChild.parent, isA<RenderSliverMultiBoxAdaptor>());
    final parentData =
        sliverChild.parentData! as SliverMultiBoxAdaptorParentData;
    final layoutOffset = parentData.layoutOffset;
    expect(layoutOffset, isNotNull);

    parentData.layoutOffset = null;
    expect(getOffsetToRevealIfLaidOut(viewport, target, 0), isNull);
    parentData.layoutOffset = layoutOffset;
  });

  testWidgets('mobile date stays compact with a full touch target', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: StreamDaySeparator(
            day: DateTime(2020, 1, 2),
            onTap: () => taps++,
          ),
        ),
      ),
    );

    final separator = find.byType(StreamDaySeparator);
    final button = find.descendant(
      of: separator,
      matching: find.byType(DButton),
    );
    final date = find.descendant(
      of: separator,
      matching: find.text('2 January 2020'),
    );
    final separatorRect = tester.getRect(separator);
    final buttonRect = tester.getRect(button);
    final surface = find.descendant(
      of: button,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox && widget.decoration is DButtonDecoration,
      ),
    );

    expect(tester.getSize(surface).height, 24);
    expect(buttonRect, tester.getRect(surface));
    expect(buttonRect.height, lessThanOrEqualTo(separatorRect.height));
    expect(tester.widget<DButton>(button).shape, DButtonShape.pill);

    await tester.tapAt(separatorRect.centerLeft + const Offset(20, 0));
    await tester.pump();
    expect(taps, 0);

    await tester.tap(date);
    await tester.pump();
    expect(taps, 1);

    await tester.tapAt(buttonRect.topCenter + const Offset(0, 2));
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('does not separate a topic opening post made today', (
    tester,
  ) async {
    final now = DateTime(2026, 9, 1, 12);
    final today = DateTime(now.year, now.month, now.day);
    final site = instance('meta.example');
    final posts = [_post(1, day: today), _post(2, day: today)];
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
    );

    await tester.pumpWidget(_topicView(controller, now: () => now));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey(1)), findsOneWidget);
    expect(find.byKey(const ValueKey(2)), findsOneWidget);
    expect(find.byKey(ValueKey(('topic-day', today))), findsNothing);
    expect(find.byType(StreamDaySeparator), findsNothing);
  });

  for (final (width, scale) in [(900.0, 1.0), (390.0, 1.0), (390.0, 2.0)]) {
    testWidgets(
      'the opening date stays below the header at ${width}px and ${scale}x text',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final site = instance('meta.example');
        final day = DateTime(2020, 1, 2);
        final posts = [for (var id = 1; id <= 8; id++) _post(id, day: day)];
        final controller = _controller(site);
        addTearDown(controller.dispose);
        await controller.load();
        controller.store
          ..put(
            site.url,
            TopicDetail(
              id: 1,
              title: 'One',
              stream: [for (final post in posts) post.id],
              postsCount: posts.length,
            ),
          )
          ..putAll(site.url, posts);
        controller.pushContent(
          ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
        );
        await tester.pumpWidget(
          ShellScope(
            controller: controller,
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: const TopicView(inbox: true),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scroll = tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!;
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        // The taxonomy row is the header's last row; activity moved below the
        // opening post.
        final header = find.byKey(const ValueKey('topic-header-taxonomy'));
        final date = find.byKey(ValueKey(('topic-day', day)));
        final floating = find.byKey(ValueKey(('topic-floating-day', day)));
        expect(floating, findsNothing);
        expect(
          tester.getRect(date).top,
          greaterThan(tester.getRect(header).bottom),
        );
        final firstPost = find.byKey(const ValueKey('topic-post-highlight-1'));
        expect(
          tester.getRect(firstPost).top - tester.getRect(header).bottom,
          lessThanOrEqualTo(scale == 1 ? 48 : 64),
          reason: 'the opening should not reserve a full day-boundary gap',
        );
        final pinAt =
            tester.getRect(date).top - topicReadingViewportRect(tester).top;
        scroll.jumpTo(pinAt - 1);
        await tester.pumpAndSettle();
        expect(floating, findsNothing);
        scroll.jumpTo(pinAt + 1);
        await tester.pumpAndSettle();
        expect(floating, findsOneWidget);
        expect(
          tester.getRect(floating).top,
          topicReadingViewportRect(tester).top,
        );
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(floating, findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets('still separates today from an older topic opening post', (
    tester,
  ) async {
    final now = DateTime(2026, 9, 1, 12);
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final site = instance('meta.example');
    final posts = [_post(1, day: yesterday), _post(2, day: today)];
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
    );

    await tester.pumpWidget(_topicView(controller, now: () => now));
    await tester.pumpAndSettle();

    final openingDate = find.byKey(ValueKey(('topic-day', yesterday)));
    final nextDate = find.byKey(ValueKey(('topic-day', today)));
    expect(openingDate, findsOneWidget);
    expect(nextDate, findsOneWidget);
    expect(
      find.descendant(
        of: openingDate,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DMarker && widget.variant == DMarkerVariant.separator,
        ),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: nextDate,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DMarker && widget.variant == DMarkerVariant.separator,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('calls out a gap strictly longer than the site threshold', (
    tester,
  ) async {
    final site = instance('meta.example');
    final posts = [
      _post(1, day: DateTime(2020, 1, 1)),
      _post(2, day: DateTime(2020, 1, 8)),
      _post(3, day: DateTime(2020, 1, 16)),
    ];
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
    );

    await tester.pumpWidget(_topicView(controller));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey(('topic-time-gap', 2))),
      findsNothing,
      reason: 'the web rule is strictly greater than the seven-day default',
    );

    final list = topicPostList(tester);
    list.listController!.jumpToItem(
      index: 2 * 2,
      scrollController: list.controller!,
      alignment: 1,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey(('topic-time-gap', 3))), findsOneWidget);
    expect(find.text('8 days later'), findsOneWidget);
  });

  testWidgets('the last passed day floats and returns to its first post', (
    tester,
  ) async {
    final site = instance('meta.example');
    final firstDay = DateTime(2020, 1, 2);
    final secondDay = DateTime(2020, 1, 3);
    final posts = [
      for (var id = 1; id <= 12; id++)
        _post(id, day: id <= 6 ? firstDay : secondDay),
    ];
    final controller = _controller(site);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        ),
      )
      ..putAll(site.url, posts);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One'),
    );

    final theme = AppTheme.dark;
    await tester.pumpWidget(_topicView(controller, theme: theme));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey(('topic-day', firstDay))), findsOneWidget);
    expect(
      find.byKey(ValueKey(('topic-floating-day', firstDay))),
      findsNothing,
    );

    final list = topicPostList(tester);
    list.listController!.jumpToItem(
      index: 3 * 2,
      scrollController: list.controller!,
      alignment: 0,
    );
    await tester.pumpAndSettle();

    final floatingFirst = find.byKey(
      ValueKey(('topic-floating-day', firstDay)),
    );
    expect(floatingFirst, findsOneWidget);
    expect(tester.getSize(floatingFirst).height, StreamDaySeparator.height);
    final tokens = DTokens.of(tester.element(floatingFirst));
    final expectedBackground = tokens.raisedBackground;
    final expectedBorder = Color.lerp(
      tokens.background,
      tokens.foreground,
      .12,
    )!;
    final floatingDecoration = buttonSurface(tester, of: floatingFirst);
    expect(floatingDecoration.color, expectedBackground);
    expect(floatingDecoration.borderColor, expectedBorder);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(floatingFirst));
    await tester.pump();

    final hoveredDecoration = buttonSurface(tester, of: floatingFirst);
    expect(hoveredDecoration.color, theme.shell.hover);

    await mouse.moveTo(Offset.zero);
    await tester.pump();

    final floatingFirstSemantics = find.bySemanticsLabel(
      'Go to start of 2 January 2020',
    );
    expect(floatingFirstSemantics, findsOneWidget);
    expect(
      tester.getSemantics(floatingFirstSemantics),
      matchesSemantics(
        label: 'Go to start of 2 January 2020',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.tap(floatingFirst);
    await tester.pumpAndSettle();

    final viewport = topicReadingViewportRect(tester);
    expect(tester.getTopLeft(find.byKey(const ValueKey(1))).dy, viewport.top);
    expect(floatingFirst, findsNothing);

    list.listController!.jumpToItem(
      index: 8 * 2,
      scrollController: list.controller!,
      alignment: 0,
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey(('topic-floating-day', firstDay))),
      findsNothing,
    );
    expect(
      find.byKey(ValueKey(('topic-floating-day', secondDay))),
      findsOneWidget,
    );
  });

  for (final inbox in [false, true]) {
    testWidgets('floating dates never paint over the header (inbox: $inbox)', (
      tester,
    ) async {
      final site = instance('meta.example');
      final firstDay = DateTime(2020, 1, 2);
      final secondDay = DateTime(2020, 1, 3);
      final posts = [
        for (var id = 1; id <= 12; id++)
          _post(id, day: id <= 6 ? firstDay : secondDay),
      ];
      final controller = _controller(site);
      addTearDown(controller.dispose);
      await controller.load();
      controller.store
        ..put(
          site.url,
          TopicDetail(
            id: 1,
            title: 'One',
            stream: [for (final post in posts) post.id],
            postsCount: posts.length,
          ),
        )
        ..putAll(site.url, posts);
      controller.pushContent(
        ContentRoute.topic(
          topicId: 1,
          slug: 'one',
          title: 'One',
          postNumber: 7,
        ),
      );

      const captureKey = ValueKey('topic-capture');
      await tester.pumpWidget(
        ShellScope(
          controller: controller,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: RepaintBoundary(
                key: captureKey,
                child: TopicView(inbox: inbox),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final viewport = inbox
          ? find.byType(CustomScrollView)
          : topicPostListFinder();
      final scroll = tester.widget<ScrollView>(viewport).controller!;
      final boundaryOffset = scroll.offset;
      final openingHeader = await _headerPixels(tester, captureKey);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey(7))).dy,
        closeTo(topicReadingViewportRect(tester).top, 0.1),
      );

      scroll.jumpTo(boundaryOffset + StreamDaySeparator.height);
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey(('topic-floating-day', secondDay))),
        findsOneWidget,
      );
      final clearHeader = await _headerPixels(tester, captureKey);
      expect(
        listEquals(openingHeader, clearHeader),
        isTrue,
        reason: 'opening at a day boundary must not paint a date in the header',
      );

      // The preceding date is halfway through being pushed off the list.
      scroll.jumpTo(boundaryOffset - StreamDaySeparator.height / 2);
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey(('topic-floating-day', firstDay))),
        findsOneWidget,
      );
      expect(
        listEquals(await _headerPixels(tester, captureKey), clearHeader),
        isTrue,
        reason: 'a partially displaced date must stay below the header',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a date click pages back to the real start of that day', (
    tester,
  ) async {
    final site = instance('meta.example');
    final previousDay = DateTime(2020, 1, 1);
    final targetDay = DateTime(2020, 1, 2);
    final posts = {
      for (var id = 1; id <= 60; id++)
        id: _post(id, day: id <= 20 ? previousDay : targetDay, long: true),
    };
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': []},
      postsById: posts,
    );
    final controller = _controller(site, api: api);
    addTearDown(controller.dispose);
    await controller.load();
    controller.store
      ..put(
        site.url,
        TopicDetail(
          id: 1,
          title: 'One',
          stream: [for (var id = 1; id <= 60; id++) id],
          postsCount: 60,
        ),
      )
      ..putAll(site.url, [for (var id = 41; id <= 60; id++) posts[id]!]);
    controller.pushContent(
      ContentRoute.topic(topicId: 1, slug: 'one', title: 'One', postNumber: 59),
    );

    await tester.pumpWidget(_topicView(controller));
    await tester.pumpAndSettle();

    final floating = find.byKey(ValueKey(('topic-floating-day', targetDay)));
    expect(floating, findsOneWidget);
    expect(api.postFetches, isEmpty);

    await tester.tap(floating);
    await tester.pumpAndSettle();

    expect(api.postFetches, [
      [for (var id = 21; id <= 40; id++) id],
      [for (var id = 1; id <= 20; id++) id],
    ]);
    final viewport = topicReadingViewportRect(tester);
    expect(tester.getTopLeft(find.byKey(const ValueKey(21))).dy, viewport.top);
    expect(find.byKey(ValueKey(('topic-day', targetDay))), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(ValueKey(('topic-day', targetDay))),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DMarker && widget.variant == DMarkerVariant.separator,
        ),
      ),
      findsOneWidget,
    );
  });
}

Future<List<int>> _headerPixels(WidgetTester tester, Key captureKey) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(captureKey),
  );
  final taxonomy = find.byKey(const ValueKey('topic-header-taxonomy'));
  final headerBottom = taxonomy.evaluate().isEmpty
      ? tester
            .getBottomLeft(find.byKey(const ValueKey('topic-content-header')))
            .dy
      : tester.getBottomLeft(taxonomy).dy + 8;
  final headerHeight =
      (headerBottom - tester.getTopLeft(find.byKey(captureKey)).dy).floor();
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer
          .asUint8List(0, image.width * headerHeight * 4)
          .toList();
    } finally {
      image.dispose();
    }
  }))!;
}

Post _post(int id, {required DateTime day, bool long = false}) => Post(
  id: id,
  postNumber: id,
  username: 'sam',
  cooked: List.filled(long ? 8 : 4, '<p>Post $id</p>').join(),
  createdAt: day.add(Duration(minutes: id)),
);

class _CountingPostStore extends Store {
  _CountingPostStore(this.firstOffscreenPost);

  final int firstOffscreenPost;
  int offscreenReads = 0;

  @override
  T? read<T extends Storable<T>>(String siteUrl, Object id) {
    if (T == Post && id is int && id >= firstOffscreenPost) offscreenReads++;
    return super.read<T>(siteUrl, id);
  }
}

ShellController _controller(
  DiscourseInstance site, {
  FakeDiscourseApi? api,
  Store? store,
}) {
  final authenticator = FakeAuthenticator()..keys[site.url] = 'key';
  return ShellController(
    instanceStore: FakeInstanceStore([site]),
    store: store,
    api: api ?? FakeDiscourseApi(feeds: const {'/latest.json': []}),
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
  );
}

Widget _topicView(
  ShellController controller, {
  ThemeData? theme,
  DateTime Function()? now,
}) => ShellScope(
  controller: controller,
  child: MaterialApp(
    theme:
        theme ??
        (Platform.environment['THREAD_NOTES_RENDER_DIR'] == null
            ? AppTheme.light
            : AppTheme.forBrightness(Brightness.light, fontFamily: 'Lato')),
    home: Scaffold(body: TopicView(now: now)),
  ),
);
