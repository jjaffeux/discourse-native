import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_feed.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/shell/open_link.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart' show watchBrowser;

void main() {
  setUpAll(() async {
    if (Platform.environment['LINK_BOOKMARK_CAPTURE_DIR'] == null) return;
    await (FontLoader('BookmarkMenuReview')
          ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
        .load();
  });

  testWidgets('ordinary links preserve plugin precedence by destination', (
    tester,
  ) async {
    const paths = [
      '/t/a-topic/42',
      '/badges',
      '/g/support',
      '/c/support/5',
      '/about',
    ];
    final opened = <String>[];
    var navigated = 0;
    final plugins = PluginInstaller.install(
      PluginManifest([
        _OrdinaryLinkModule((url, onNavigated) async {
          opened.add(url);
          onNavigated?.call();
          return true;
        }),
      ]),
    );
    addTearDown(plugins.close);
    final controller = await _pumpLink(
      tester,
      destinations: paths,
      plugins: plugins,
      onNavigated: () => navigated++,
    );

    for (final (index, path) in paths.indexed) {
      final corePage = path == '/about';
      final before = controller.currentContent;
      await tester.tap(find.text('Open $path'));
      await tester.pumpAndSettle();

      expect(
        opened,
        corePage ? isEmpty : ['https://one.example$path'],
        reason: path,
      );
      expect(navigated, index + 1, reason: path);
      expect(
        controller.currentContent?.id,
        corePage ? 'forum-about' : before?.id,
        reason: path,
      );
      opened.clear();
    }
  });

  testWidgets('ordinary links preserve each destination title policy', (
    tester,
  ) async {
    const destinations = [
      ('/about', 'About this forum'),
      ('/g/support', 'support'),
      ('/badges', 'Clicked title'),
      ('/t/a-topic/42', 'A topic'),
    ];
    final gate = Completer<void>();
    var navigated = 0;
    final controller = await _pumpLink(
      tester,
      destinations: [for (final (path, _) in destinations) path],
      title: 'Clicked title',
      onNavigated: () => navigated++,
      api: FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42)},
        topicGate: gate,
      ),
    );
    final originalRoute = controller.currentContent;
    for (final (index, (path, expectedTitle)) in destinations.indexed) {
      await tester.tap(find.text('Open $path'));
      await tester.pumpAndSettle();
      expect(controller.currentContent?.title, expectedTitle, reason: path);
      expect(navigated, index + 1, reason: path);
      if (index + 1 < destinations.length) {
        expect(controller.handleBack(), isTrue, reason: path);
        await tester.pumpAndSettle();
        expect(controller.currentContent, originalRoute, reason: path);
      }
    }
    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('ordinary category link preserves its title policy', (
    tester,
  ) async {
    var navigated = 0;
    final controller = await _pumpLink(
      tester,
      url: '/c/support/5',
      title: 'Clicked title',
      onNavigated: () => navigated++,
      api: FakeDiscourseApi(
        feeds: const {'/latest.json': [], '/c/support/5.json': []},
      ),
    );
    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();
    expect(controller.currentContent?.title, 'Clicked title');
    expect(navigated, 1);
  });

  for (final (path, navigates) in const [
    ('/t/a-topic/42/3', true),
    ('/about', false),
  ]) {
    testWidgets('ordinary $path rechecks ownership after plugins decline', (
      tester,
    ) async {
      final launched = watchBrowser(tester);
      final started = Completer<void>();
      final result = Completer<bool>();
      final plugins = PluginInstaller.install(
        PluginManifest([
          _OrdinaryLinkModule((_, _) {
            started.complete();
            return result.future;
          }),
        ]),
      );
      addTearDown(plugins.close);
      final url = 'https://one.example/forum$path';
      final controller = await _pumpLink(
        tester,
        url: url,
        plugins: plugins,
        api: FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          topics: {42: topicPayload(id: 42)},
        ),
      );

      await tester.tap(find.text('Open link'));
      await tester.pump();
      expect(started.isCompleted, isTrue);
      await controller.addInstance(instance('one.example/forum'));
      controller.selectInstance(0);
      result.complete(false);
      await tester.pumpAndSettle();

      expect(launched, navigates ? isEmpty : [url]);
      expect(
        controller.currentInstance?.url,
        navigates ? 'https://one.example/forum' : 'https://one.example',
      );
      expect(controller.currentContent?.topicId, navigates ? 42 : isNull);
    });
  }

  for (final rootFirst in [true, false]) {
    testWidgets('ordinary links choose the subfolder forum '
        '(root first: $rootFirst)', (tester) async {
      var navigated = 0;
      final sites = rootFirst
          ? ['one.example', 'one.example/forum']
          : ['one.example/forum', 'one.example'];
      final controller = await _pumpLink(
        tester,
        sites: sites,
        url: 'https://one.example/forum/t/a-topic/42/3',
        onNavigated: () => navigated++,
        api: FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          topics: {42: topicPayload(id: 42)},
        ),
      );
      controller.selectInstance(sites.indexOf('one.example'));

      await tester.tap(find.text('Open link'));
      await tester.pumpAndSettle();

      expect(controller.currentInstance?.url, 'https://one.example/forum');
      expect(controller.currentContent?.topicId, 42);
      expect(controller.currentContent?.postNumber, 3);
      expect(navigated, 1);
    });
  }

  testWidgets('topic list bookmark is actionable in the first menu frame', (
    tester,
  ) async {
    final gate = Completer<void>();
    final api = _LinkBookmarkApi(topicGate: gate);
    final controller = await _pumpLink(
      tester,
      signedIn: true,
      api: api,
      listTopic: const Topic(
        id: 42,
        title: 'Instant topic bookmark',
        slug: 'clicked',
        lastReadPostNumber: 2,
        highestPostNumber: 3,
      ),
    );
    final before = controller.currentContent;
    await tester.tap(
      find.text('Instant topic bookmark'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    expect(find.text('Bookmark'), findsOneWidget);
    expect(tester.getSize(find.text('Bookmark')).height, greaterThan(0));
    expect(api.topicsOpened, isEmpty);
    await tester.pumpAndSettle();
    await _captureBookmarkMenu(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();
    expect(api.createdBookmarks.single.targetType, BookmarkTargetType.topic);
    expect(api.createdBookmarks.single.targetId, 42);
    expect(controller.currentContent, before);
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final postBookmark in [false, true]) {
    testWidgets('topic list shows an immediate action while resolving a '
        '${postBookmark ? 'post' : 'topic'} bookmark', (tester) async {
      final gate = Completer<void>();
      final api = _LinkBookmarkApi(
        topicGate: gate,
        bookmark: Bookmark(
          id: 73,
          bookmarkableId: postBookmark ? 99 : 42,
          bookmarkableType: postBookmark ? 'Post' : 'Topic',
          postNumber: postBookmark ? 3 : null,
        ),
      );
      final controller = await _pumpLink(
        tester,
        signedIn: true,
        api: api,
        listTopic: const Topic(
          id: 42,
          title: 'Bookmarked topic',
          slug: 'clicked',
          bookmarked: true,
        ),
      );
      final before = controller.currentContent;
      await tester.tap(
        find.text('Bookmarked topic'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      expect(find.text('Bookmarks'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bookmarks'));
      await tester.pumpAndSettle();
      expect(api.createdBookmarks, isEmpty);
      expect(api.deletedBookmarks, isEmpty);
      expect(api.topicsOpened, [42]);
      gate.complete();
      await tester.pumpAndSettle();
      if (postBookmark) {
        expect(
          api.createdBookmarks.single.targetType,
          BookmarkTargetType.topic,
        );
        expect(api.createdBookmarks.single.targetId, 42);
        expect(api.deletedBookmarks, isEmpty);
      } else {
        expect(api.createdBookmarks, isEmpty);
        expect(api.deletedBookmarks, [73]);
      }
      expect(controller.currentContent, before);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cached topic bookmark removal needs no menu lookup', (
    tester,
  ) async {
    const bookmark = Bookmark(
      id: 73,
      bookmarkableId: 42,
      bookmarkableType: 'Topic',
    );
    final api = _LinkBookmarkApi(bookmark: bookmark);
    final controller = await _pumpLink(
      tester,
      signedIn: true,
      api: api,
      listTopic: const Topic(
        id: 42,
        title: 'Bookmarked topic',
        slug: 'clicked',
        bookmarked: true,
      ),
    );
    controller.store.put(
      'https://one.example',
      _LinkBookmarkApi._payload(bookmark).detail,
    );
    await tester.tap(
      find.text('Bookmarked topic'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    expect(find.text('Remove bookmark'), findsOneWidget);
    expect(api.topicsOpened, isEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove bookmark'));
    await tester.pumpAndSettle();
    expect(api.deletedBookmarks, [73]);
    expect(tester.takeException(), isNull);
  });

  for (final post in [false, true]) {
    testWidgets(
      'shared menu bookmarks and removes the clicked ${post ? 'post' : 'topic'}',
      (tester) async {
        final api = _LinkBookmarkApi();
        final controller = await _pumpLink(
          tester,
          signedIn: true,
          api: api,
          url: '/t/clicked/42${post ? '/3' : ''}',
        );
        final before = controller.currentContent;
        await tester.tap(
          find.text('Open link'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Bookmark'), findsOneWidget);
        await tester.tap(find.text('Bookmark'));
        await tester.pumpAndSettle();
        expect(api.createdBookmarks.single.targetId, post ? 99 : 42);
        expect(
          api.createdBookmarks.single.targetType,
          post ? BookmarkTargetType.post : BookmarkTargetType.topic,
        );
        expect(controller.currentContent, before);
        await tester.tap(
          find.text('Open link'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove bookmark'), findsOneWidget);
        await tester.tap(find.text('Remove bookmark'));
        await tester.pumpAndSettle();
        expect(api.deletedBookmarks, [1000]);
        expect(controller.currentContent, before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('topic item bookmark identity ignores its navigation position', (
    tester,
  ) async {
    final api = _LinkBookmarkApi();
    await _pumpLink(
      tester,
      signedIn: true,
      api: api,
      url: '/t/clicked/42/3',
      bookmarkUrl: '/t/clicked/42',
    );
    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();
    expect(api.createdBookmarks.single.targetType, BookmarkTargetType.topic);
    expect(api.createdBookmarks.single.targetId, 42);
  });

  testWidgets('dismissed menu ignores a late bookmark lookup', (tester) async {
    final gate = Completer<void>();
    final api = FakeDiscourseApi(
      topics: {42: topicPayload(id: 42)},
      topicGate: gate,
    );
    await _pumpLink(
      tester,
      signedIn: true,
      api: api,
      listTopic: const Topic(
        id: 42,
        title: 'Open link',
        slug: 'clicked',
        bookmarked: true,
      ),
    );
    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Bookmarks'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Bookmark'), findsNothing);
    expect(api.createdBookmarks, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final signedIn in [false, true]) {
    testWidgets(
      'shared menus expose category bookmarks only when signed in ($signedIn)',
      (tester) async {
        await _pumpLink(
          tester,
          signedIn: signedIn,
          url: signedIn ? '/c/general/1' : '/t/topic/42',
          api: _LinkBookmarkApi(),
        );
        await tester.tap(
          find.text('Open link'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Open in main panel'), findsOneWidget);
        expect(find.text('Bookmark'), signedIn ? findsOneWidget : findsNothing);
        expect(find.text('Remove bookmark'), findsNothing);
      },
    );
  }

  for (final (path, expectedRoute) in [
    ('/u', 'users'),
    ('/latest', 'latest'),
  ]) {
    testWidgets('opens $path in the active tab and in a new tab', (
      tester,
    ) async {
      final launched = watchBrowser(tester);
      final controller = await _pumpLink(
        tester,
        url: 'https://one.example$path',
      );
      controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();
      final originalTab = controller.activeTabId;

      for (final newTab in [false, true]) {
        await tester.tap(
          find.text('Open link'),
          kind: PointerDeviceKind.mouse,
          buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(launched, isEmpty);
        expect(controller.activeTabId, originalTab);
        expect(controller.tabsForCurrentForum, hasLength(newTab ? 2 : 1));
        if (newTab) {
          controller.selectTab(controller.tabsForCurrentForum.last.id);
          await tester.pumpAndSettle();
        }
        expect(controller.currentContent?.id, expectedRoute);
        if (expectedRoute == 'latest') {
          expect(controller.currentFeedId, 'latest');
        }
        if (!newTab && expectedRoute == 'users') {
          controller.handleBack();
          await tester.pumpAndSettle();
          expect(controller.currentContent?.id, 'latest');
        }
      }
    });
  }

  for (final (url, newTab) in const [
    ('https://one.example/my/messages', false),
    ('https://one.example/u/j.jaffeux/messages', true),
  ]) {
    testWidgets('opens $url natively (new tab: $newTab)', (tester) async {
      final launched = watchBrowser(tester);
      final controller = await _pumpLink(
        tester,
        url: url,
        signedIn: true,
        api: FakeDiscourseApi(
          feeds: const {
            '/latest.json': [],
            '/topics/private-messages/j.jaffeux.json': [],
          },
        ),
      );
      controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();

      await tester.tap(
        find.text('Open link'),
        kind: PointerDeviceKind.mouse,
        buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(launched, isEmpty);
      if (newTab) {
        expect(controller.tabsForCurrentForum, hasLength(2));
        controller.selectTab(controller.tabsForCurrentForum.last.id);
        await tester.pumpAndSettle();
      }
      expect(controller.currentContent?.id, 'messages');
      expect(controller.currentFeedId, 'messages');
    });
  }

  for (final (url, routeId, feedPath, newTab) in const [
    (
      'https://one.example/u/j.jaffeux/messages/group/team',
      'messages-group-team',
      '/topics/private-messages-group/j.jaffeux/team.json',
      false,
    ),
    (
      'https://one.example/my/messages/group/Team/archive',
      'messages-group-team/archive',
      '/topics/private-messages-group/j.jaffeux/team/archive.json',
      true,
    ),
    (
      'https://one.example/u/J.Jaffeux/messages/sent',
      'messages-sent',
      '/topics/private-messages-sent/j.jaffeux.json',
      false,
    ),
  ]) {
    testWidgets('opens $url natively (new tab: $newTab)', (tester) async {
      final launched = watchBrowser(tester);
      final api = FakeDiscourseApi(
        feeds: {'/latest.json': const [], feedPath: const []},
      );
      final controller = await _pumpLink(
        tester,
        url: url,
        signedIn: true,
        messageGroupNames: const ['team'],
        api: api,
      );
      controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();

      await tester.tap(
        find.text('Open link'),
        kind: PointerDeviceKind.mouse,
        buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(launched, isEmpty);
      if (newTab) {
        expect(controller.tabsForCurrentForum, hasLength(2));
        controller.selectTab(controller.tabsForCurrentForum.last.id);
        await tester.pumpAndSettle();
      }
      expect(controller.currentContent?.id, routeId);
      expect(controller.currentFeedId, routeId);
      expect(api.feedPaths, contains(feedPath));
    });
  }

  testWidgets('foreign users and unknown groups stay outside native messages', (
    tester,
  ) async {
    const urls = [
      'https://one.example/u/another-user/messages',
      'https://one.example/u/another-user/messages/group/team',
      'https://one.example/u/j.jaffeux/messages/group/other',
    ];
    final launched = watchBrowser(tester);
    final controller = await _pumpLink(
      tester,
      destinations: urls,
      signedIn: true,
      messageGroupNames: const ['team'],
    );

    for (final url in urls) {
      await tester.tap(find.text('Open $url'));
      await tester.pumpAndSettle();
      expect(controller.currentContent?.isMessages, isFalse, reason: url);
      expect(launched, [url], reason: url);
      launched.clear();
    }
  });

  const forumLists = <(String, String, String?, List<bool>)>[
    (
      '/top?period=weekly',
      'top-weekly',
      '/top.json?period=weekly',
      [false, true],
    ),
    ('/top', 'top-yearly', '/top.json?period=yearly', [false]),
    ('/new', 'new', '/new.json', [false]),
    // Only a reader on the unified New list can ask for part of it.
    ('/new?subset=topics', 'new', '/new.json', [true]),
    ('/unread?page=2', 'unread', '/unread.json', [false]),
    ('/hot', 'hot', '/hot.json', [true]),
    (
      '/latest?order=views',
      'topic-list-filter-/latest.json?order=views',
      '/latest.json?order=views',
      [false],
    ),
    (
      '/top?period=monthly&order=views',
      'topic-list-filter-/top.json?order=views&period=monthly',
      '/top.json?order=views&period=monthly',
      [true],
    ),
    (
      '/filter?q=in:bookmarked',
      'topic-list-filter-/filter.json?q=in%3Abookmarked',
      '/filter.json?q=in%3Abookmarked',
      [false],
    ),
    ('/tags', 'all-tags', null, [false, true]),
  ];
  for (final newTab in [false, true]) {
    testWidgets(
      'opens the forum destination list natively (new tab: $newTab)',
      (tester) async {
        final cases = forumLists.where((entry) => entry.$4.contains(newTab));
        final launched = watchBrowser(tester);
        final api = FakeDiscourseApi(
          feeds: {
            '/latest.json': const [],
            for (final (_, _, feed, _) in cases) ?feed: const [],
          },
        );
        final controller = await _pumpLink(
          tester,
          destinations: [
            for (final (path, _, _, _) in cases) 'https://one.example$path',
          ],
          signedIn: true,
          api: api,
        );
        final original = controller.tabsForCurrentForum.single.id;
        final latest = ContentRoute.topicList(TopicListMode.latest);
        controller.pushContent(latest);
        await tester.pumpAndSettle();
        for (final (path, id, feed, _) in cases) {
          expect(controller.currentContent?.id, latest.id, reason: path);
          final before = api.feedPaths.length;
          await tester.tap(
            find.text('Open https://one.example$path'),
            kind: PointerDeviceKind.mouse,
            buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(launched, isEmpty, reason: path);
          if (newTab) {
            expect(controller.tabsForCurrentForum, hasLength(2), reason: path);
            controller.selectTab(controller.tabsForCurrentForum.last.id);
            await tester.pumpAndSettle();
          }
          expect(controller.currentContent?.id, id, reason: path);
          if (feed != null) {
            expect(controller.currentFeedId, id, reason: path);
            expect(api.feedPaths.skip(before), contains(feed), reason: path);
            expect(controller.currentFeed?.loaded, isTrue, reason: path);
            expect(controller.currentFeed?.error, isNull, reason: path);
          }
          if (newTab) {
            controller.closeTab(controller.tabsForCurrentForum.last.id);
            controller.selectTab(original);
            expect(controller.tabsForCurrentForum, hasLength(1), reason: path);
          } else {
            controller.replaceCurrentContent(latest);
          }
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets('signed-out /unread clicks open the browser', (tester) async {
    const url = 'https://one.example/unread';
    final launched = watchBrowser(tester);
    final controller = await _pumpLink(tester, url: url);
    final expectedLaunches = <String>[];

    for (final button in [kPrimaryMouseButton, kMiddleMouseButton]) {
      await tester.tap(
        find.text('Open link'),
        kind: PointerDeviceKind.mouse,
        buttons: button,
      );
      await tester.pumpAndSettle();

      expectedLaunches.add(url);
      expect(launched, expectedLaunches);
      expect(controller.tabsForCurrentForum, hasLength(1));
      expect(controller.currentContent?.id, isNot('unread'));
    }
  });

  testWidgets('a link to the list on screen does not stack it again', (
    tester,
  ) async {
    final launched = watchBrowser(tester);
    final controller = await _pumpLink(
      tester,
      url: 'https://one.example/top?period=weekly',
      api: FakeDiscourseApi(
        feeds: const {'/latest.json': [], '/top.json?period=weekly': []},
      ),
    );
    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();
    final stack = controller.contentStack;
    expect(stack.last.id, 'top-weekly');

    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();

    expect(launched, isEmpty);
    expect(controller.contentStack, stack);
  });

  for (final newTab in [false, true]) {
    testWidgets('opens the forum categories URL natively (new tab: $newTab)', (
      tester,
    ) async {
      final launched = watchBrowser(tester);
      final controller = await _pumpLink(
        tester,
        url: 'https://one.example/categories',
      );
      controller.pushContent(ContentRoute.topicList(TopicListMode.latest));
      await tester.pumpAndSettle();

      await tester.tap(
        find.text('Open link'),
        kind: PointerDeviceKind.mouse,
        buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(launched, isEmpty);
      if (newTab) {
        expect(controller.tabsForCurrentForum, hasLength(2));
        controller.selectTab(controller.tabsForCurrentForum.last.id);
        await tester.pumpAndSettle();
      }
      expect(controller.currentContent?.id, 'all-categories');
      expect(controller.categoryFeedFor('https://one.example').loaded, isTrue);
    });
  }

  testWidgets('primary click keeps navigation in the active tab', (
    tester,
  ) async {
    final controller = await _pumpLink(tester);
    final originalId = controller.activeTabId;

    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();

    expect(controller.activeTabId, originalId);
    expect(controller.tabsForCurrentForum, hasLength(1));
    expect(controller.currentContent?.topicId, 42);
  });

  for (final newTab in [false, true]) {
    testWidgets('opens filtered category links natively (new tab: $newTab)', (
      tester,
    ) async {
      const feedPath = '/c/todo.json?status=open&assigned=nobody';
      final api = FakeDiscourseApi(
        feeds: const {
          '/latest.json': [],
          feedPath: [Topic(id: 7, title: 'Open task', slug: 'open-task')],
        },
      );
      final launched = watchBrowser(tester);
      final controller = await _pumpLink(
        tester,
        url: '/c/todo?status=open&assigned=nobody',
        api: api,
      );
      final originalId = controller.activeTabId;

      await tester.tap(
        find.text('Open link'),
        kind: PointerDeviceKind.mouse,
        buttons: newTab ? kMiddleMouseButton : kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(launched, isEmpty);
      expect(controller.activeTabId, originalId);
      expect(controller.tabsForCurrentForum, hasLength(newTab ? 2 : 1));
      if (newTab) {
        controller.selectTab(controller.tabsForCurrentForum.last.id);
        await tester.pumpAndSettle();
      }
      expect(controller.currentContent?.feedPath, feedPath);
      expect(controller.currentFeed?.topicIds, [7]);
      expect(api.feedPaths, ['/latest.json', feedPath]);
    });
  }

  testWidgets('middle-click falls back to the browser for an external URL', (
    tester,
  ) async {
    final launched = watchBrowser(tester);
    final controller = await _pumpLink(
      tester,
      url: 'https://other.example/page',
    );
    final original = controller.activeTab;

    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();

    expect(launched, ['https://other.example/page']);
    expect(controller.activeTab, original);
    expect(controller.tabsForCurrentForum, hasLength(1));
  });

  testWidgets('middle-click reports a full workspace without navigating', (
    tester,
  ) async {
    final launched = watchBrowser(tester);
    final controller = await _pumpLink(tester);
    for (var i = 1; i < ForumWorkspace.maximumTabs; i++) {
      controller.createTab();
    }
    final original = controller.activeTab;

    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();

    expect(controller.activeTab, original);
    expect(
      controller.tabsForCurrentForum,
      hasLength(ForumWorkspace.maximumTabs),
    );
    expect(launched, isEmpty);
    expect(find.text('Close a tab before opening another.'), findsOneWidget);
  });

  testWidgets('middle-button drags and cancelled clicks do not open links', (
    tester,
  ) async {
    final controller = await _pumpLink(tester);
    final position = tester.getCenter(find.text('Open link'));
    final gesture = await tester.startGesture(
      position,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await gesture.moveBy(const Offset(100, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    final cancelled = await tester.startGesture(
      position,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await cancelled.cancel();
    await tester.pumpAndSettle();

    expect(controller.tabsForCurrentForum, hasLength(1));
    expect(controller.currentContent?.topicId, isNull);
  });

  testWidgets('middle-click uses ordinary navigation when tabs are disabled', (
    tester,
  ) async {
    final controller = await _pumpLink(tester, tabsEnabled: false);

    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();

    expect(controller.tabsForCurrentForum, hasLength(1));
    expect(controller.currentContent?.topicId, 42);
  });

  testWidgets('middle-click opens a new tab in the active panel', (
    tester,
  ) async {
    final controller = await _pumpLink(tester, desktopPanels: true);
    final original = controller.activeTabId;
    final secondary = controller.selectedTabIn(ForumPanel.secondary);

    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();

    expect(controller.activeTabId, original);
    expect(controller.tabsForCurrentForum.last.panel, ForumPanel.main);
    expect(controller.selectedTabIn(ForumPanel.secondary), same(secondary));
    expect(controller.tabsForCurrentForum.last.currentContent.topicId, 42);
  });

  testWidgets('Shift-click opens in the secondary panel', (tester) async {
    final controller = await _pumpLink(tester, desktopPanels: true);
    final original = controller.activeTabId;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('Open link'), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(controller.selectedTabIn(ForumPanel.main)?.id, original);
    expect(controller.activeTab?.panel, ForumPanel.secondary);
    expect(controller.currentContent?.topicId, 42);
  });

  testWidgets('Shift-middle-click opens a new secondary tab', (tester) async {
    final controller = await _pumpLink(tester, desktopPanels: true);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(controller.activeTab?.panel, ForumPanel.main);
    expect(controller.tabsForCurrentForum, hasLength(3));
    expect(controller.tabsForCurrentForum.last.panel, ForumPanel.secondary);
    expect(controller.tabsForCurrentForum.last.currentContent.topicId, 42);
  });

  testWidgets('right-click offers explicit panel destinations', (tester) async {
    final controller = await _pumpLink(tester, desktopPanels: true);

    await tester.tap(
      find.text('Open link'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in main panel'), findsOneWidget);
    expect(find.text('Open in secondary panel'), findsOneWidget);

    await tester.tap(find.text('Open in secondary panel'));
    await tester.pumpAndSettle();
    expect(controller.activeTab?.panel, ForumPanel.secondary);
    expect(controller.currentContent?.topicId, 42);
  });

  testWidgets('right-clicking another link closes the previous menu', (
    tester,
  ) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              LinkTarget.action(
                action: ({required newTab, panel}) => chosen.add('first'),
                child: const Text('First link'),
              ),
              const SizedBox(height: 300),
              LinkTarget.action(
                action: ({required newTab, panel}) => chosen.add('second'),
                child: const Text('Second link'),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(
      find.text('First link'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in main panel'), findsOneWidget);

    await tester.tap(
      find.text('Second link'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in main panel'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, ['second']);
  });
}

Future<ShellController> _pumpLink(
  WidgetTester tester, {
  String url = '/t/a-topic/42',
  List<String> destinations = const [],
  String? bookmarkUrl,
  bool tabsEnabled = true,
  bool desktopPanels = false,
  bool signedIn = false,
  List<String> messageGroupNames = const [],
  FakeDiscourseApi? api,
  Topic? listTopic,
  InstalledPlugins? plugins,
  List<String> sites = const ['one.example'],
  String? title,
  VoidCallback? onNavigated,
}) async {
  final instances = [
    for (final site in sites)
      instance(site).copyWith(
        user: signedIn
            ? DiscourseUser(
                username: 'j.jaffeux',
                messageGroupNames: messageGroupNames,
              )
            : null,
      ),
  ];
  final site = api ?? FakeDiscourseApi(feeds: const {'/latest.json': []});
  final controller = ShellController(
    instanceStore: FakeInstanceStore(instances),
    api: site,
    authenticator: FakeAuthenticator.signedIn(instances, site: site),
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: tabsEnabled,
    trackers: FakeSiteTracker.reset(),
    plugins: plugins,
  );
  addTearDown(controller.dispose);
  await controller.load();
  if (listTopic != null) controller.store.put('https://one.example', listTopic);
  controller.desktopTopicTabs = desktopPanels;
  await tester.pumpWidget(
    ShellScope(
      controller: controller,
      child: MaterialApp(
        theme: listTopic == null
            ? null
            : AppTheme.forBrightness(
                Brightness.light,
                fontFamily:
                    Platform.environment['LINK_BOOKMARK_CAPTURE_DIR'] == null
                    ? null
                    : 'BookmarkMenuReview',
              ).copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => RepaintBoundary(
          key: const ValueKey('link-bookmark-capture'),
          child: DToaster(child: child!),
        ),
        home: Scaffold(
          body: listTopic != null
              ? TopicListView(
                  feed: TopicFeed(topicIds: [listTopic.id], loaded: true),
                )
              : Builder(
                  builder: (context) {
                    Widget link(String destination, String label) => LinkTarget(
                      url: destination,
                      bookmarkUrl: bookmarkUrl,
                      child: DButton(
                        isLink: true,
                        variant: DButtonVariant.inline,
                        density: DButtonDensity.inlineMetadata,
                        onPressed: () => openLink(
                          context,
                          destination,
                          title: title,
                          onNavigated: onNavigated,
                        ),
                        label: Text(label),
                      ),
                    );
                    return Center(
                      child: destinations.isEmpty
                          ? link(url, 'Open link')
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final destination in destinations)
                                  link(destination, 'Open $destination'),
                              ],
                            ),
                    );
                  },
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

final class _OrdinaryLinkModule implements PluginModule {
  const _OrdinaryLinkModule(this.open);

  final Future<bool> Function(String url, VoidCallback? onNavigated) open;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('ordinary-link-test'));

  @override
  void register(PluginRegistrar registrar) {
    registrar.addSession(
      (_, _) => PluginSessionContribution(
        lifecycle: _OrdinaryLinkLifecycle(),
        capabilities: [_OrdinaryLinkHandler(open)],
      ),
    );
  }
}

final class _OrdinaryLinkLifecycle extends PluginSessionLifecycle {}

final class _OrdinaryLinkHandler implements PluginLinkHandler {
  const _OrdinaryLinkHandler(this.open);

  final Future<bool> Function(String url, VoidCallback? onNavigated) open;

  @override
  Future<bool> openPluginUrl(
    String url, {
    PluginLinkOrigin origin = PluginLinkOrigin.direct,
    VoidCallback? onNavigated,
  }) => open(url, onNavigated);
}

final class _LinkBookmarkApi extends FakeDiscourseApi {
  _LinkBookmarkApi({super.topicGate, Bookmark? bookmark})
    : super(topics: {42: _payload(bookmark)});

  static TopicPayload _payload([Bookmark? bookmark]) => topicPayload(
    id: 42,
    posts: [
      Post(
        id: 99,
        postNumber: 3,
        username: 'author',
        cooked: '<p>Clicked</p>',
        bookmark: bookmark?.coreTargetType == BookmarkTargetType.post
            ? bookmark
            : null,
      ),
    ],
    bookmarks: [?bookmark],
  );

  @override
  Future<int> createBookmark({
    required String siteUrl,
    required String apiKey,
    required BookmarkTargetType targetType,
    required int targetId,
    String? name,
    DateTime? reminderAt,
    BookmarkAutoDeletePreference? autoDeletePreference,
    String? clientId,
  }) async {
    final id = await super.createBookmark(
      siteUrl: siteUrl,
      apiKey: apiKey,
      targetType: targetType,
      targetId: targetId,
      name: name,
      reminderAt: reminderAt,
      autoDeletePreference: autoDeletePreference,
      clientId: clientId,
    );
    topics[42] = _payload(
      Bookmark(
        id: id,
        bookmarkableId: targetId,
        bookmarkableType: targetType.wireName,
        postNumber: 3,
      ),
    );
    return id;
  }

  @override
  Future<bool?> deleteBookmark({
    required String siteUrl,
    required String apiKey,
    required int bookmarkId,
    required BookmarkTargetType targetType,
    String? clientId,
  }) async {
    await super.deleteBookmark(
      siteUrl: siteUrl,
      apiKey: apiKey,
      bookmarkId: bookmarkId,
      targetType: targetType,
      clientId: clientId,
    );
    topics[42] = _payload();
    return false;
  }
}

Future<void> _captureBookmarkMenu(WidgetTester tester) async {
  final directory = Platform.environment['LINK_BOOKMARK_CAPTURE_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final image = await tester
        .renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('link-bookmark-capture')),
        )
        .toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$directory/instant-topic-bookmark-menu.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
