import 'dart:async';

import 'package:discourse_native/src/app.dart';
import 'package:discourse_native/src/data/instance_store.dart';
import 'package:discourse_native/src/data/notification_opens.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/notification_types.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/plugins/reactions/reaction.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';
import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'topic notification queries survive opening and retargeting a tab',
    () async {
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42, title: 'Opaque intent')},
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      expect(
        await controller.openNotificationUrl(
          'https://one.example/t/opaque/42/3?view=first&token=a&token=b',
        ),
        isTrue,
      );
      await _waitForTopic(controller);
      expect(
        controller.currentContent?.topicQuery,
        'view=first&token=a&token=b',
      );
      controller.openCurrentTopicPost(4);
      await _waitForTopic(controller);
      expect(
        controller.currentContent?.topicQuery,
        'view=first&token=a&token=b',
      );

      expect(
        await controller.openNotificationUrl(
          'https://one.example/t/opaque/42?view=second',
        ),
        isTrue,
      );
      await _waitForTopic(controller);
      expect(controller.currentContent?.topicQuery, 'view=second');
      expect(controller.currentContent?.postNumber, 1);

      expect(
        await controller.openNotificationUrl(
          'https://one.example/t/opaque/42/7',
        ),
        isTrue,
      );
      await _waitForTopic(controller);
      expect(controller.currentContent?.topicQuery, isNull);
      expect(controller.currentContent?.postNumber, 7);
    },
  );

  test(
    'Android notification taps reach the existing navigation stream',
    () async {
      const channel = EventChannel('test.discourse.native/notification_opens');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            events.success('https://meta.discourse.org/t/android-push/42/3');
            events.endOfStream();
          },
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(channel, null));
      final opens = PlatformNotificationOpens(
        channel: channel,
        platform: TargetPlatform.android,
      );

      expect(await opens.urls.toList(), [
        'https://meta.discourse.org/t/android-push/42/3',
      ]);
    },
  );

  test('unsupported platforms expose no native notification opens', () async {
    final opens = PlatformNotificationOpens(platform: TargetPlatform.linux);

    expect(await opens.urls.toList(), isEmpty);
  });

  test(
    'notifications let plugins handle each route before core navigation',
    () async {
      for (final path in const [
        '/about',
        '/t/native-push/42/3',
        '/badges',
        '/g/support',
        '/c/support/5',
      ]) {
        final opened = <String>[];
        final plugins = PluginInstaller.install(
          PluginManifest([
            _NotificationLinkModule((url) async {
              opened.add(url);
              return true;
            }),
          ]),
        );
        addTearDown(plugins.close);
        final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
        final controller = ShellController(
          instanceStore: FakeInstanceStore([_connected('one.example')]),
          api: api,
          authenticator: _readerKeys(api),
          drafts: FakeDraftStore(),
          forumTabs: FakeForumTabStore(),
          trackers: FakeSiteTracker.reset(),
          plugins: plugins,
        );
        addTearDown(controller.dispose);
        await controller.load();
        final before = controller.currentContent;

        expect(
          await controller.openNotificationUrl('https://one.example$path'),
          isTrue,
        );

        expect(opened, ['https://one.example$path'], reason: path);
        expect(controller.currentContent, before);
        expect(api.topicsOpened, isEmpty);
      }
    },
  );

  test(
    'a notification switches forums and opens its exact topic post',
    () async {
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42, title: 'Native push')},
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([
          _connected('one.example'),
          _connected('two.example'),
        ]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();

      final opened = await controller.openNotificationUrl(
        'https://two.example/t/native-push/42/3',
      );
      await _waitForTopic(controller);

      expect(opened, isTrue);
      expect(controller.currentInstance?.url, 'https://two.example');
      expect(controller.currentContent?.topicId, 42);
      expect(controller.currentContent?.postNumber, 3);
      expect(api.topicPostNumbersOpened, [3]);

      expect(controller.topicListContent?.id, 'latest');
    },
  );

  test(
    'a last-post notification opens and settles the final visible post',
    () async {
      const post = Post(
        id: 120,
        postNumber: 12,
        username: 'author',
        cooked: '<p>Last</p>',
      );
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: const {
          42: (
            detail: TopicDetail(
              id: 42,
              title: 'Native push',
              stream: [120],
              postsCount: 3,
            ),
            posts: [post],
          ),
        },
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      expect(
        await controller.openNotificationUrl(
          'https://one.example/t/native-push/42/last',
        ),
        isTrue,
      );
      await _waitForTopic(controller);
      expect(controller.currentContent?.postNumber, 12);
      expect(api.topicPostNumbersOpened, [99999999]);
      await controller.loadTopic(42, 'native-push');
      expect(api.topicPostNumbersOpened, [99999999]);
    },
  );

  for (final rootFirst in [true, false]) {
    test(
      'notification chooses the subfolder forum (root first: $rootFirst)',
      () async {
        final root = _connected('one.example');
        final subfolder = _connected('one.example/forum');
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          topics: {42: topicPayload(id: 42, title: 'Subfolder push')},
        );
        final controller = ShellController(
          instanceStore: FakeInstanceStore(
            rootFirst ? [root, subfolder] : [subfolder, root],
          ),
          api: api,
          authenticator: _readerKeys(api),
          drafts: FakeDraftStore(),
          forumTabs: FakeForumTabStore(),
          trackers: FakeSiteTracker.reset(),
        );
        addTearDown(controller.dispose);
        await controller.load();

        final opened = await controller.openNotificationUrl(
          'https://one.example/forum/t/subfolder-push/42/3',
        );
        await _waitForTopic(controller);

        expect(opened, isTrue);
        expect(controller.currentInstance?.url, subfolder.url);
        expect(controller.currentContent?.topicId, 42);
        expect(controller.currentContent?.postNumber, 3);
        expect(api.topicPostNumbersOpened, [3]);

        controller.store.put(
          subfolder.url,
          const Topic(id: 42, title: 'Subfolder push', slug: 'topic'),
        );
        expect(
          controller.cachedTopicBookmarkLink('${subfolder.url}/t/topic/42'),
          isNotNull,
        );
        expect(
          await controller.resolveBookmarkLink('${subfolder.url}/t/topic/42'),
          isNotNull,
        );
        expect(
          controller.destinationBookmarkSiteForUrl(
            '${subfolder.url}/t/subfolder-push/42/3',
          ),
          subfolder.url,
        );
        expect(
          controller
              .destinationBookmarkRouteForUrl('${subfolder.url}/t/topic/42')
              ?.topicId,
          42,
        );
        expect(
          controller
              .destinationBookmarkRouteForUrl('${subfolder.url}/chat/c/-/9')
              ?.id,
          'chat-c-9',
        );

        for (final (path, routeId) in [
          ('about', 'forum-about'),
          ('u/reader/messages', 'messages'),
          ('c/support/5', 'list-/c/support/5.json'),
          ('g/support', 'group-support-core-members'),
          ('badges', 'badges'),
        ]) {
          expect(
            await controller.openNotificationUrl('${subfolder.url}/$path'),
            isTrue,
            reason: path,
          );
          expect(controller.currentInstance?.url, subfolder.url, reason: path);
          expect(controller.currentContent?.id, routeId, reason: path);
        }
      },
    );
  }

  test(
    'a disconnected subfolder never falls back to its connected root',
    () async {
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42)},
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([
          _connected('one.example'),
          instance('one.example/t'),
        ]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();

      expect(
        await controller.openNotificationUrl('https://one.example/t/42/3'),
        isFalse,
      );
      expect(controller.currentContent?.id, 'latest');
      expect(api.topicsOpened, isEmpty);
    },
  );

  test('a reaction notification refreshes its cached target post', () async {
    final topics = <int, TopicPayload>{42: _reactionTopic()};
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': []},
      topics: topics,
    );
    final controller = ShellController(
      instanceStore: FakeInstanceStore([_connected('one.example')]),
      api: api,
      authenticator: _readerKeys(api),
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      plugins: installedPlugins,
    );
    addTearDown(controller.dispose);
    await controller.load();

    const target = 'https://one.example/t/reactions/42/1';
    expect(await controller.openNotificationUrl(target), isTrue);
    await _waitForTopic(controller);
    expect(
      controller.store.read<Post>('https://one.example', 1)?.reactions?.entries,
      isEmpty,
    );

    topics[42] = _reactionTopic(
      reactions: const [Reaction(id: 'clap', count: 1)],
    );
    expect(await controller.openNotificationUrl(target), isTrue);
    await _waitForTopic(controller);

    expect(api.topicsOpened, [42, 42]);
    expect(
      controller.store.read<Post>('https://one.example', 1)?.reactions?.entries,
      const [Reaction(id: 'clap', count: 1)],
    );
  });

  for (final cached in [false, true]) {
    for (final existingInbox in [false, true]) {
      test('PM notification selects its list (cached: $cached, '
          'existing inbox: $existingInbox)', () async {
        final payload = topicPayload(id: 42, title: 'Private conversation');
        final message = (
          detail: payload.detail.copyWith(privateMessage: true),
          posts: payload.posts,
        );
        final api = FakeDiscourseApi(
          feeds: const {'/latest.json': []},
          topics: {42: message},
        );
        final controller = ShellController(
          instanceStore: FakeInstanceStore([_connected('one.example')]),
          api: api,
          authenticator: _readerKeys(api),
          drafts: FakeDraftStore(),
          forumTabs: FakeForumTabStore(),
          trackers: FakeSiteTracker.reset(),
        );
        addTearDown(controller.dispose);
        await controller.load();
        final inbox = ContentRoute.messages(
          groupName: 'team',
          mode: MessageListMode.archive,
        );
        if (existingInbox) controller.pushContent(inbox);
        if (cached) controller.store.put('https://one.example', message.detail);

        expect(
          await controller.openNotificationUrl(
            'https://one.example/t/private-conversation/42/3',
          ),
          isTrue,
        );
        await _waitForTopic(controller);

        expect(controller.currentContent?.topicId, 42);
        expect(controller.currentContent?.postNumber, 3);
        expect(
          controller.contentStack[controller.contentStack.length - 2].id,
          existingInbox ? inbox.id : 'messages',
        );
        if (!existingInbox) {
          expect(
            api.feedPaths,
            contains('/topics/private-messages/reader.json'),
          );
        }
        controller.handleBack();
        expect(controller.currentContent?.isMessages, isTrue);
        expect(controller.handleBack(canReturnToSidebar: false), isTrue);
        expect(controller.currentContent?.id, 'latest');
        expect(controller.handleForward(), isTrue);
        expect(controller.currentContent?.isMessages, isTrue);
        expect(controller.handleForward(), isTrue);
        expect(controller.currentContent?.topicId, 42);
      });
    }
  }

  for (final site in ['one.example', 'one.example/forum']) {
    test(
      'inbox notifications open their native message list ($site)',
      () async {
        final siteUrl = 'https://$site';
        final api = FakeDiscourseApi(
          feeds: const {
            '/latest.json': [],
            '/topics/private-messages/reader.json': [],
            '/topics/private-messages-group/reader/team.json': [],
          },
        );
        final controller = ShellController(
          instanceStore: FakeInstanceStore([
            _connected(site, groups: ['team']),
          ]),
          api: api,
          authenticator: _readerKeys(api, groups: ['team']),
          drafts: FakeDraftStore(),
          forumTabs: FakeForumTabStore(),
          trackers: FakeSiteTracker.reset(),
        );
        addTearDown(controller.dispose);
        await controller.load();

        for (final (notification, routeId, feedPath) in [
          (
            DiscourseNotification.test(
              id: 1,
              typeId: NotificationTypeId(
                CoreNotificationTypes.groupMessageSummary.wireId,
              ),
              data: const {
                'group_id': 3,
                'group_name': 'team',
                'inbox_count': 2,
                'username': 'reader',
              },
            ),
            'messages-group-team',
            '/topics/private-messages-group/reader/team.json',
          ),
          (
            DiscourseNotification.test(
              id: 2,
              typeId: NotificationTypeId(
                CoreNotificationTypes.membershipRequestConsolidated.wireId,
              ),
              data: const {'group_name': 'team', 'count': 3},
            ),
            'messages',
            '/topics/private-messages/reader.json',
          ),
        ]) {
          final path = resolveCoreNotification(
            siteUrl,
            notification,
            NamePolicy.usernameFirst,
          ).path!;
          final url = controller.siteLink(path, siteUrl: siteUrl);

          expect(
            await controller.openNotificationUrl(url),
            isTrue,
            reason: url,
          );
          await pumpEventQueue();

          expect(controller.currentContent?.id, routeId, reason: url);
          expect(controller.currentFeedId, routeId, reason: url);
          expect(api.feedPaths, contains(feedPath), reason: url);
        }
      },
    );
  }

  test(
    'inbox notifications for inboxes the reader lacks stay unhandled',
    () async {
      final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
      final controller = ShellController(
        instanceStore: FakeInstanceStore([
          _connected('one.example', groups: ['team']),
        ]),
        api: api,
        authenticator: _readerKeys(api, groups: ['team']),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
      );
      addTearDown(controller.dispose);
      await controller.load();

      for (final url in const [
        'https://one.example/u/reader/messages/group/other',
        'https://one.example/u/other/messages/group/team',
        'https://one.example/u/reader/messages/group/team/sent',
        'https://one.example/u/reader/messages/new',
      ]) {
        expect(await controller.openNotificationUrl(url), isFalse, reason: url);
      }
      expect(controller.currentContent?.id, 'latest');
    },
  );

  test('notification navigation rejects unsafe and unowned URLs', () async {
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
    final controller = ShellController(
      instanceStore: FakeInstanceStore([
        _connected('one.example'),
        instance('signed-out.example'),
      ]),
      api: api,
      authenticator: _readerKeys(api),
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    for (final url in const [
      'https://elsewhere.example/t/topic/1',
      'http://elsewhere.example/t/topic/1',
      'https://signed-out.example/t/topic/1',
      'http://signed-out.example/t/topic/1',
      'https://user:secret@one.example/t/topic/1',
      'http://user:secret@one.example/t/topic/1',
      'http://one.example:8080/t/topic/1',
      'ftp://one.example/t/topic/1',
      'https://one.example/u/reader/preferences',
      'https://elsewhere.example/u/reader',
      'https://signed-out.example/u/reader',
    ]) {
      expect(await controller.openNotificationUrl(url), isFalse, reason: url);
    }
    expect(controller.currentInstance?.url, 'https://one.example');
    expect(controller.currentContent?.topicId, isNull);
  });

  test('a push naming a person opens their profile on its forum', () async {
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
    final controller = ShellController(
      instanceStore: FakeInstanceStore([
        _connected('one.example'),
        _connected('two.example'),
      ]),
      api: api,
      authenticator: _readerKeys(api),
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    expect(
      await controller.openNotificationUrl('https://two.example/u/sam'),
      isTrue,
    );

    expect(controller.currentInstance?.url, 'https://two.example');
    expect(
      controller.currentContent?.destination,
      isA<PageDestination>()
          .having((page) => page.page, 'page', CorePage.profile)
          .having((page) => page.username, 'username', 'sam'),
    );
  });

  // Discourse spells a push URL with `http` unless the site forces https,
  // which it does not by default, while the app reaches the forum over https.
  test('a plaintext push URL opens its connected https forum', () async {
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': []},
      topics: {42: topicPayload(id: 42, title: 'Plaintext push')},
    );
    final controller = ShellController(
      instanceStore: FakeInstanceStore([
        _connected('one.example'),
        _connected('two.example'),
      ]),
      api: api,
      authenticator: _readerKeys(api),
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    expect(
      await controller.openNotificationUrl(
        'http://two.example/t/plaintext-push/42/3',
      ),
      isTrue,
    );
    await _waitForTopic(controller);

    expect(controller.currentInstance?.url, 'https://two.example');
    expect(controller.currentContent?.topicId, 42);
    expect(controller.currentContent?.postNumber, 3);
    expect(api.topicPostNumbersOpened, [3]);
  });

  test('a plaintext push URL reaches plugins spelled https', () async {
    final opened = <String>[];
    final plugins = PluginInstaller.install(
      PluginManifest([
        _NotificationLinkModule((url) async {
          opened.add(url);
          return true;
        }),
      ]),
    );
    addTearDown(plugins.close);
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
    final controller = ShellController(
      instanceStore: FakeInstanceStore([_connected('one.example')]),
      api: api,
      authenticator: _readerKeys(api),
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      plugins: plugins,
    );
    addTearDown(controller.dispose);
    await controller.load();

    expect(
      await controller.openNotificationUrl('http://one.example/chat/c/-/9/44'),
      isTrue,
    );
    expect(opened, ['https://one.example/chat/c/-/9/44']);
  });

  test(
    'a notification cannot navigate after its account lease expires',
    () async {
      final started = Completer<void>();
      final pluginResult = Completer<bool>();
      final plugins = PluginInstaller.install(
        PluginManifest([
          _NotificationLinkModule((_) {
            started.complete();
            return pluginResult.future;
          }),
        ]),
      );
      addTearDown(plugins.close);
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42, title: 'Expired notification')},
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        plugins: plugins,
      );
      addTearDown(controller.dispose);
      await controller.load();

      final opening = controller.openNotificationUrl(
        'https://one.example/t/expired/42/1',
      );
      await started.future;
      controller.lifecycle.invalidate('https://one.example');
      pluginResult.complete(false);

      expect(await opening, isFalse);
      expect(controller.currentContent?.topicId, isNull);
      expect(api.topicsOpened, isEmpty);
    },
  );

  test(
    'a notification keeps its owner while plugin handlers are pending',
    () async {
      final started = Completer<void>();
      final pluginResult = Completer<bool>();
      final plugins = PluginInstaller.install(
        PluginManifest([
          _NotificationLinkModule((_) {
            started.complete();
            return pluginResult.future;
          }),
        ]),
      );
      addTearDown(plugins.close);
      final api = FakeDiscourseApi(
        feeds: const {'/latest.json': []},
        topics: {42: topicPayload(id: 42)},
      );
      final controller = ShellController(
        instanceStore: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        plugins: plugins,
      );
      addTearDown(controller.dispose);
      await controller.load();

      final opening = controller.openNotificationUrl(
        'https://one.example/forum/t/topic/42/1',
      );
      await started.future;
      await controller.addInstance(instance('one.example/forum'));
      pluginResult.complete(false);

      expect(await opening, isFalse);
      expect(controller.currentContent?.topicId, isNull);
      expect(api.topicsOpened, isEmpty);
    },
  );

  testWidgets('a cold-start tap waits for stored forums before navigating', (
    tester,
  ) async {
    final stored = Completer<List<DiscourseInstance>>();
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': []},
      topics: {42: topicPayload(id: 42, title: 'Cold start')},
    );

    await tester.pumpWidget(
      DiscourseApp(
        store: _GatedInstanceStore(stored.future),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        updater: FakeUpdater(),
        updateStore: FakeUpdateStore(),
        initialRootMode: ShellRootMode.forum,
        notificationOpenUrls: opens.stream,
      ),
    );

    opens.add('https://one.example/t/cold-start/42/7');
    stored.complete([_connected('one.example')]);
    await tester.pumpAndSettle();

    final controller = tester
        .widget<ShellScope>(find.byType(ShellScope))
        .notifier!;
    expect(controller.currentContent?.topicId, 42);
    expect(controller.currentContent?.postNumber, 7);
    expect(api.topicPostNumbersOpened, [7]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shell replacement replays suspended and equal deliveries', (
    tester,
  ) async {
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final pending = Completer<bool>();
    final oldOpened = <String>[];
    final newOpened = <String>[];
    final oldPlugins = PluginInstaller.install(
      PluginManifest([
        _NotificationLinkModule((url) {
          oldOpened.add(url);
          return pending.future;
        }),
      ]),
    );
    final newPlugins = PluginInstaller.install(
      PluginManifest([
        _NotificationLinkModule((url) async {
          newOpened.add(url);
          return true;
        }),
      ]),
    );
    addTearDown(oldPlugins.close);
    addTearDown(newPlugins.close);
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
    final store = FakeInstanceStore([_connected('one.example')]);
    final authenticator = _readerKeys(api);
    final drafts = FakeDraftStore();
    final tabs = FakeForumTabStore();
    final trackers = FakeSiteTracker.reset();
    final updater = FakeUpdater();
    final updateStore = FakeUpdateStore();
    DiscourseApp app(InstalledPlugins plugins) => DiscourseApp(
      store: store,
      api: api,
      authenticator: authenticator,
      drafts: drafts,
      forumTabs: tabs,
      trackers: trackers,
      updater: updater,
      updateStore: updateStore,
      plugins: plugins,
      notificationOpenUrls: opens.stream,
    );

    await tester.pumpWidget(app(oldPlugins));
    await tester.pumpAndSettle();
    final retired = tester
        .widget<ShellScope>(find.byType(ShellScope))
        .notifier!;
    const url = 'https://one.example/t/suspended/42/1';
    opens.add(url);
    opens.add(url);
    await tester.pumpAndSettle();
    expect(oldOpened, [url]);

    await tester.pumpWidget(app(newPlugins));
    await tester.pumpAndSettle();
    expect(newOpened, [url, url]);
    expect(pending.isCompleted, isFalse);
    pending.complete(false);
    await tester.pumpAndSettle();

    expect(oldOpened, [url]);
    expect(newOpened, [url, url]);
    expect(retired.currentContent?.topicId, isNull);
    expect(api.topicsOpened, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('finishing an evicted delivery preserves a later equal URL', (
    tester,
  ) async {
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final pending = Completer<bool>();
    final opened = <String>[];
    final plugins = PluginInstaller.install(
      PluginManifest([
        _NotificationLinkModule((url) {
          opened.add(url);
          return opened.length == 1 ? pending.future : Future.value(true);
        }),
      ]),
    );
    addTearDown(plugins.close);
    final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
    await tester.pumpWidget(
      DiscourseApp(
        store: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        updater: FakeUpdater(),
        updateStore: FakeUpdateStore(),
        plugins: plugins,
        notificationOpenUrls: opens.stream,
      ),
    );
    await tester.pumpAndSettle();
    const equalUrl = 'https://one.example/t/equal/42/1';
    opens.add(equalUrl);
    for (var post = 2; post <= 16; post++) {
      opens.add('https://one.example/t/queued/42/$post');
    }
    opens.add(equalUrl);
    pending.completeError(StateError('nonfatal navigation failure'));
    await tester.pumpAndSettle();

    expect(opened, [
      equalUrl,
      for (var post = 2; post <= 16; post++)
        'https://one.example/t/queued/42/$post',
      equalUrl,
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'source replacement retains queued taps and errors are nonfatal',
    (tester) async {
      final stored = Completer<List<DiscourseInstance>>();
      final oldOpens = StreamController<String>.broadcast(sync: true);
      final newOpens = StreamController<String>.broadcast(sync: true);
      final oldSource = _RetainedNotificationCallbackStream(oldOpens.stream);
      final newSource = _RetainedNotificationCallbackStream(newOpens.stream);
      addTearDown(oldOpens.close);
      addTearDown(newOpens.close);
      final api = FakeDiscourseApi(feeds: const {'/latest.json': []});
      final opened = <String>[];
      final plugins = PluginInstaller.install(
        PluginManifest([
          _NotificationLinkModule((url) async {
            opened.add(url);
            return true;
          }),
        ]),
      );
      addTearDown(plugins.close);
      final store = _GatedInstanceStore(stored.future);
      final authenticator = _readerKeys(api);
      final drafts = FakeDraftStore();
      final tabs = FakeForumTabStore();
      final trackers = FakeSiteTracker.reset();
      final updater = FakeUpdater();
      final updateStore = FakeUpdateStore();
      DiscourseApp app(Stream<String> urls) => DiscourseApp(
        store: store,
        api: api,
        authenticator: authenticator,
        drafts: drafts,
        forumTabs: tabs,
        trackers: trackers,
        updater: updater,
        updateStore: updateStore,
        plugins: plugins,
        notificationOpenUrls: urls,
      );

      await tester.pumpWidget(app(oldSource));
      oldOpens.add('https://one.example/t/before/42/1');
      await tester.pumpWidget(app(newSource));
      oldOpens.add('https://one.example/t/retired/42/2');
      oldSource.deliverRetained('https://one.example/t/retired-callback/42/2');
      newOpens.addError(StateError('nonfatal source failure'));
      newOpens.add('');
      newOpens.add('https://one.example/t/after/42/3');
      stored.complete([_connected('one.example')]);
      await tester.pumpAndSettle();

      expect(opened, [
        'https://one.example/t/before/42/1',
        'https://one.example/t/after/42/3',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      newOpens.add('https://one.example/t/disposed/42/4');
      newSource.deliverRetained('https://one.example/t/disposed-callback/42/4');
      await tester.pump();
      expect(opened, hasLength(2));
    },
  );

  testWidgets('a burst of taps preserves the newest pending destinations', (
    tester,
  ) async {
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': []},
      topics: {42: topicPayload(id: 42, title: 'Notification queue')},
    );
    await tester.pumpWidget(
      DiscourseApp(
        store: FakeInstanceStore([_connected('one.example')]),
        api: api,
        authenticator: _readerKeys(api),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        updater: FakeUpdater(),
        updateStore: FakeUpdateStore(),
        initialRootMode: ShellRootMode.forum,
        notificationOpenUrls: opens.stream,
      ),
    );
    await tester.pumpAndSettle();

    final controller = tester
        .widget<ShellScope>(find.byType(ShellScope))
        .notifier!;
    final openedPosts = <int>[];
    controller.addListener(() {
      final post = controller.currentContent?.postNumber;
      if (post != null && openedPosts.lastOrNull != post) {
        openedPosts.add(post);
      }
    });
    for (var post = 1; post <= 20; post++) {
      opens.add('https://one.example/t/notification-queue/42/$post');
    }
    await tester.pumpAndSettle();

    expect(openedPosts, [1, for (var post = 5; post <= 20; post++) post]);
    expect(controller.currentContent?.postNumber, 20);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

DiscourseInstance _connected(String host, {List<String> groups = const []}) =>
    instance(host).copyWith(
      user: DiscourseUser(id: 1, username: 'reader', messageGroupNames: groups),
    );

/// Storage holding the reader's key for every forum these tests sign in,
/// each of which [site] answers as the reader.
FakeAuthenticator _readerKeys(
  FakeDiscourseApi site, {
  List<String> groups = const [],
}) => FakeAuthenticator.signedIn([
  for (final host in ['one.example', 'two.example', 'one.example/forum'])
    _connected(host, groups: groups),
], site: site);

TopicPayload _reactionTopic({List<Reaction> reactions = const []}) =>
    topicPayload(
      id: 42,
      title: 'Reactions',
      posts: [
        Post(
          id: 1,
          postNumber: 1,
          username: 'author',
          cooked: '<p>Post body</p>',
          plugins: PluginData.none.withValue(
            reactionsDataKey,
            Reactions(entries: reactions, userCount: reactions.length),
          ),
        ),
      ],
    );

Future<void> _waitForTopic(ShellController controller) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    await Future<void>.delayed(Duration.zero);
    if (!controller.currentTopicLoading) return;
  }
  fail('Topic did not finish loading');
}

final class _GatedInstanceStore implements InstanceStore {
  const _GatedInstanceStore(this.instances);

  final Future<List<DiscourseInstance>> instances;

  @override
  Future<List<DiscourseInstance>> load() => instances;

  @override
  Future<void> save(List<DiscourseInstance> instances) async {}
}

final class _NotificationLinkModule implements PluginModule {
  const _NotificationLinkModule(this.open);

  final Future<bool> Function(String url) open;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('notification-link-test'));

  @override
  void register(PluginRegistrar registrar) {
    registrar.addSession(
      (_, _) => PluginSessionContribution(
        lifecycle: _NotificationLinkLifecycle(),
        capabilities: [_NotificationLinkHandler(open)],
      ),
    );
  }
}

final class _NotificationLinkLifecycle extends PluginSessionLifecycle {}

final class _NotificationLinkHandler implements PluginLinkHandler {
  const _NotificationLinkHandler(this.open);

  final Future<bool> Function(String url) open;

  @override
  Future<bool> openPluginUrl(
    String url, {
    PluginLinkOrigin origin = PluginLinkOrigin.direct,
    void Function()? onNavigated,
  }) => open(url);
}

final class _RetainedNotificationCallbackStream extends Stream<String> {
  _RetainedNotificationCallbackStream(this.source);

  final Stream<String> source;
  void Function(String)? _onData;

  void deliverRetained(String url) => _onData?.call(url);

  @override
  StreamSubscription<String> listen(
    void Function(String)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _onData = onData;
    return source.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
