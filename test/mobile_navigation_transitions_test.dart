import 'package:discourse_native/discourse_plugin_sdk.dart'
    show
        PluginRouteNavigationHost,
        PluginRoutePresentationHost,
        PluginAccountEventsHost,
        PluginModule,
        PluginManifest,
        PluginDescriptor,
        PluginId,
        PluginRegistrar,
        PluginSessionContribution,
        PluginSessionLifecycle,
        corePluginRouteNavigationPort,
        corePluginAccountEventsPort;
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/search_results.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugins/chat/chat_mobile_sidebar.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/mobile_navigation.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' show pumpMobileShellFixture;
import 'support/bundled_plugins.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';

const _platforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

void _expectChrome() {
  expect(
    find.byKey(const ValueKey('mobile-forum-picker')).hitTestable(),
    findsOneWidget,
  );
  expect(
    find.byKey(const ValueKey('mobile-search-button')).hitTestable(),
    findsOneWidget,
  );
  expect(find.byKey(const ValueKey('mobile-bottom-bar')), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.discourse.native/notification_opens');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => null));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('Forward rebuilds a lost topic preview without opening it', (
    tester,
  ) async {
    const post = 'Text from the saved discussion';
    final shell = await pumpMobileShellFixture(
      tester,
      topic: topicPayload(
        id: 7,
        title: 'Shared topic card',
        posts: const [
          Post(
            id: 1,
            postNumber: 1,
            username: 'reader',
            cooked: '<p>$post</p>',
          ),
        ],
      ),
    );
    final list = shell.mobileNavigation.entryId;
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    final topic = shell.mobileNavigation.entryId;
    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();
    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();

    final bounds = tester.getRect(find.byKey(const ValueKey('mobile-root')));
    final preview = find.text(post, findRichText: true);

    for (final commit in [false, true]) {
      final gesture = await tester.startGesture(
        Offset(bounds.right - 5, bounds.center.dy),
      );
      await gesture.moveBy(
        const Offset(-270, 0),
        timeStamp: const Duration(milliseconds: 250),
      );
      await tester.pump();
      expect(preview, findsOneWidget);
      expect(preview.hitTestable(), findsNothing);
      expect(shell.mobileNavigation.entryId, same(list));

      if (commit) {
        await gesture.up(timeStamp: const Duration(milliseconds: 450));
      } else {
        await gesture.cancel();
      }
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(commit ? topic : list));
      if (!commit) expect(preview, findsNothing);
    }
  }, variant: _platforms);

  testWidgets('Back rebuilds a lost Topics preview from cached rows', (
    tester,
  ) async {
    const otherTitle = 'A second topic in the feed';
    final shell = await pumpMobileShellFixture(
      tester,
      topics: const [
        Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
        Topic(id: 8, title: otherTitle, slug: 'second'),
      ],
    );
    final list = shell.mobileNavigation.entryId;
    shell.pushContent(
      const ContentRoute(
        destination: PageDestination(CorePage.users),
        title: 'Users',
        icon: DIcons.user,
      ),
    );
    await tester.pumpAndSettle();
    final users = shell.mobileNavigation.entryId;

    final size = tester.view.physicalSize;
    tester.view.physicalSize = Size(size.width + 20, size.height);
    await tester.pumpAndSettle();

    final preview = find.descendant(
      of: find.byKey(const ValueKey('history-previous-preview')),
      matching: find.text(otherTitle),
    );
    expect(preview, findsNothing);
    final gesture = await tester.startGesture(const Offset(8, 400));
    await gesture.moveBy(const Offset(270, 0));
    await tester.pump();
    expect(preview, findsOneWidget);
    expect(preview.hitTestable(), findsNothing);
    expect(shell.mobileNavigation.entryId, same(users));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.entryId, same(list));
    expect(find.text(otherTitle).hitTestable(), findsOneWidget);
  }, variant: _platforms);

  testWidgets('category and tag links from Topics update the same visit', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      sidebarCategories: const [
        TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '3188CC',
        ),
      ],
      topics: const [
        Topic(
          id: 7,
          title: 'Shared topic card',
          slug: 'shared',
          categoryId: 42,
        ),
      ],
    );
    final listVisit = shell.mobileNavigation.entryId;
    await tester.tap(find.byKey(const ValueKey(('topic-row-category', 42))));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.categoryId, 42);
    expect(shell.canPopContent, isFalse);
    expect(shell.mobileNavigation.entryId, same(listVisit));

    await tester.dragFrom(const Offset(8, 400), const Offset(360, 0));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-dock-menu-sheet')),
      findsOneWidget,
    );
    expect(shell.currentContent?.categoryId, 42);
    expect(shell.canForwardContent, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.openListUrl('https://meta.discourse.org/tag/42'), isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.tagId, 42);
    expect(shell.mobileNavigation.entryId, same(listVisit));
    expect(shell.canPopContent, isFalse);
  }, variant: _platforms);

  testWidgets('changing the Topics feed keeps a topic available in Forward', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final listVisit = shell.mobileNavigation.entryId;
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();

    await shell.selectTopicListMode(TopicListMode.newActivity);
    await tester.pumpAndSettle();
    expect(shell.canForwardContent, isTrue);
    expect(shell.mobileNavigation.entryId, same(listVisit));
    expect(shell.handleForward(), isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    expect(shell.topicListContent, isNotNull);
    expect(
      TopicListMode.fromRoute(shell.topicListContent),
      TopicListMode.newActivity,
    );
    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentTopicListMode, TopicListMode.newActivity);
  }, variant: _platforms);

  testWidgets(
    'replacing the same channel visit keeps dismissal bound to that visit',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      shell.selectMobilePanel('chat');
      await tester.pumpAndSettle();
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      final previousVisit = shell.mobileNavigation.entryId;
      shell.replaceCurrentContent(shell.currentContent!);
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, isNot(previousVisit));
      await tester.drag(
        find.byKey(const ValueKey('sheet-drag-handle')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.atRoot, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('search cancel preserves the topic visit and its source list', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    shell.openTopic(
      const Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
    );
    await tester.pumpAndSettle();
    final list = find.byType(TopicListView, skipOffstage: false);
    final topic = find.byType(TopicView, skipOffstage: false);
    final listState = tester.state(list);
    final visit = shell.mobileNavigation.entryId;

    shell.pushContent(ContentRoute.search());
    await tester.pumpAndSettle();
    expect(tester.state(list), same(listState));
    expect(topic, findsOneWidget);
    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.entryId, visit);
    expect(tester.state(list), same(listState));
    expect(topic, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'chat restores chrome after topic and search dismissal',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      shell.selectMobilePanel('chat');
      await tester.pumpAndSettle();
      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
      shell.openSearchResult(
        const SearchPostHit(
          postId: 1,
          topicId: 7,
          postNumber: 1,
          topicTitle: 'Shared topic card',
          topicSlug: 'shared',
          username: 'reader',
          excerpt: SearchExcerpt([]),
        ),
        words: 'shared',
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 7);
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mobile-header')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mobile-bottom-bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
  for (final source in ['topics', 'messages', 'users', 'chat', 'voice']) {
    testWidgets('$source search returns with chrome after each dismissal', (
      tester,
    ) async {
      final shell = await pumpMobileShellFixture(
        tester,
        voice: source == 'voice',
      );
      switch (source) {
        case 'chat':
          shell.selectMobilePanel(source);
        case 'voice':
          shell.selectMobileDestination(
            const MobileTab.destination('voice-rooms'),
            const SidebarDestination(
              id: 'voice-rooms',
              label: 'Voice rooms',
              icon: DIcons.microphoneLines,
            ),
          );
        case 'messages' || 'users':
          shell.selectMobileDestination(
            source == 'messages' ? MobileTab.messages : MobileTab.users,
            SidebarDestination(id: source, label: source, icon: DIcons.list),
          );
      }
      await tester.pumpAndSettle();
      final originalRoute = shell.currentContent;
      final root = shell.mobileNavigation.entryId;
      const dismissals = ['cancel', 'system back', 'pull down'];
      for (final (index, dismissal) in dismissals.indexed) {
        final query = 'remember this $dismissal';
        await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
        await tester.enterText(find.byKey(ForumSearch.inputKey), query);
        await tester.pump(const Duration(milliseconds: 400));
        switch (dismissal) {
          case 'cancel':
            final sheet = tester.getRect(find.byType(DSheetContent));
            await tester.tapAt(Offset(sheet.center.dx, sheet.top - 10));
          case 'system back':
            final search = shell.mobileNavigation.entryId;
            await tester.dragFrom(const Offset(2, 400), const Offset(360, 0));
            await tester.pumpAndSettle();
            expect(shell.mobileNavigation.entryId, same(search));
            expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
            await tester.binding.handlePopRoute();
          case 'pull down':
            final gesture = await tester.startGesture(
              tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
            );
            await gesture.moveBy(const Offset(0, 140));
            await tester.pump();
            expect(shell.currentContent?.isGlobalSearch, isTrue);
            if (source == 'chat') {
              expect(find.byType(ChatMobileSidebar), findsOneWidget);
              expect(
                find.byType(ChatMobileSidebar).hitTestable(),
                findsNothing,
              );
            }
            await gesture.moveBy(const Offset(0, 450));
            await gesture.up();
        }
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.entryId, root, reason: dismissal);
        expect(
          shell.currentContent?.destination.identity,
          originalRoute?.destination.identity,
        );
        _expectChrome();
        expect(find.byKey(ForumSearch.inputKey), findsNothing);
        expect(shell.search.panelOpen, isFalse, reason: dismissal);

        expect(shell.handleForward(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
        expect(shell.globalSearch.query, query, reason: dismissal);
        expect(shell.handleBack(), isTrue);
        await tester.pumpAndSettle();
        _expectChrome();
        await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
        if (source == 'chat') {
          expect(shell.activeTab!.contentStack, hasLength(1));
          expect(shell.activeTab!.contentStack.single.isGlobalSearch, isTrue);
        }
        expect(shell.mobileNavigation.canGoForward, isFalse, reason: dismissal);
        expect(tester.takeException(), isNull, reason: dismissal);
        if (index + 1 < dismissals.length) {
          expect(shell.handleBack(), isTrue, reason: dismissal);
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.entryId, root, reason: dismissal);
        }
      }
    }, variant: _platforms);
  }

  for (final topicDepartures in [false, true]) {
    final destinations = topicDepartures
        ? const ['topic', 'topic link', 'topic post']
        : const ['push', 'replace', 'page link', 'channel'];
    testWidgets(
      'chat root starts fresh ${topicDepartures ? 'topic' : 'non-topic'} departures',
      (tester) async {
        final shell = await pumpMobileShellFixture(tester);
        shell.selectMobilePanel('chat');
        await tester.pumpAndSettle();
        for (final departure in destinations) {
          await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
          await tester.pumpAndSettle();
          shell.handleBack();
          await tester.pumpAndSettle();
          if (topicDepartures) {
            shell.openTopic(
              const Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
            );
            await tester.pumpAndSettle();
            shell.handleBack();
            await tester.pumpAndSettle();
            expect(shell.activeTab!.currentContent.topicId, 7);
          }
          expect(shell.currentContent, isNull);
          _expectChrome();
          switch (departure) {
            case 'push':
              shell.pushContent(ContentRoute.topicList(TopicListMode.latest));
            case 'replace':
              shell.replaceCurrentContent(
                ContentRoute.topicList(TopicListMode.latest),
              );
            case 'topic':
              shell.openTopic(
                const Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
              );
            case 'topic link':
              expect(
                shell.openTopicUrl('https://meta.discourse.org/t/shared/7'),
                isTrue,
              );
            case 'topic post':
              shell.openTopicPost(
                siteUrl: 'https://meta.discourse.org',
                topicId: 7,
                postNumber: 1,
              );
            case 'page link':
              expect(
                shell.openCorePageUrl('https://meta.discourse.org/u'),
                isTrue,
              );
            case 'channel':
              expect(shell.openChatChannel(10), isTrue);
          }
          await tester.pumpAndSettle();
          expect(shell.mobilePane, MobilePane.content);
          expect(shell.currentContent, isNotNull);
          expect(
            shell.activeTab!.contentStack,
            hasLength(1),
            reason: departure,
          );
          expect(
            shell.mobileNavigation.canGoForward,
            isFalse,
            reason: departure,
          );
          expect(shell.handleBack(), isTrue);
          await tester.pumpAndSettle();
          expect(shell.currentContent, isNull);
          expect(find.byType(ChatMobileSidebar), findsOneWidget);
          _expectChrome();
          expect(tester.takeException(), isNull, reason: departure);
        }
      },
      variant: _platforms,
    );
  }
  testWidgets('plugin content opened from Chat is visible until covered', (
    tester,
  ) async {
    final probe = _NavigationProbe();
    final shell = await pumpMobileShellFixture(
      tester,
      pluginManifest: PluginManifest([
        ...bundledWidgetTestManifest.modules,
        probe,
      ]),
    );
    shell.selectMobilePanel('chat');
    await tester.pumpAndSettle();
    final host = probe.navigation as PluginRoutePresentationHost;
    expect(probe.navigation.currentContent, isNull);
    expect(host.currentContentVisible, isFalse);
    probe.navigation.pushContent(ContentRoute.topicList(TopicListMode.latest));
    await tester.pumpAndSettle();
    expect(host.currentContentVisible, isTrue);
    expect(shell.mobileNavigation.panelOwner, 'chat');
    shell.toggleMobileSidebar();
    await tester.pumpAndSettle();
    expect(host.currentContentVisible, isFalse);
    shell.closeMobileSidebar();
    await tester.pumpAndSettle();
    expect(host.currentContentVisible, isTrue);
    shell.handleBack();
    await tester.pumpAndSettle();
    expect(host.currentContentVisible, isFalse);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'an unavailable boundary keeps navigation while search is parked',
    (tester) async {
      final probe = _NavigationProbe();
      final shell = await pumpMobileShellFixture(
        tester,
        pluginManifest: PluginManifest([
          ...bundledWidgetTestManifest.modules,
          probe,
        ]),
      );
      await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isGlobalSearch, isTrue);
      probe.events.markSiteUnreachable('https://meta.discourse.org');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('unavailable-forum-gate')),
        findsOneWidget,
      );
      _expectChrome();
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );
}

final class _NavigationProbe implements PluginModule {
  late PluginRouteNavigationHost navigation;
  late PluginAccountEventsHost events;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('navigation-probe'));

  @override
  void register(PluginRegistrar registrar) {
    registrar.addSession(
      (bindings, _) {
        navigation = bindings.require(corePluginRouteNavigationPort);
        events = bindings.require(corePluginAccountEventsPort);
        return PluginSessionContribution(lifecycle: _ProbeLifecycle());
      },
      requires: const [
        corePluginRouteNavigationPort,
        corePluginAccountEventsPort,
      ],
    );
  }
}

final class _ProbeLifecycle extends PluginSessionLifecycle {}
