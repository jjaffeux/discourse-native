import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/badge_route.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/forum_theme_preferences.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/group_route.dart';
import 'package:discourse_native/src/models/list_link.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/sidebar_tag.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_filter.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/plugins/boards/boards_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_mobile_sidebar.dart';
import 'package:discourse_native/src/plugins/chat/chat_my_threads_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_data.dart';
import 'package:discourse_native/src/plugins/voice/voice_module.dart';
import 'package:discourse_native/src/plugins/voice/voice_services.dart';
import 'package:discourse_native/src/plugins/voice/voice_settings.dart';
import 'package:discourse_native/src/shell/bookmark_list.dart';
import 'package:discourse_native/src/shell/category_notifications.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/draft_list.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/forum_tabs_bar.dart';
import 'package:discourse_native/src/shell/instance_rail.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/mobile_navigation.dart';
import 'package:discourse_native/src/shell/mobile_place_order_controller.dart';
import 'package:discourse_native/src/shell/mobile_shell.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/title_bar.dart';
import 'package:discourse_native/src/shell/topic_list_actions.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/shell/user_activity.dart';
import 'package:discourse_native/src/shell/user_menu.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:discourse_native/src/shell/user_summary.dart';
import 'package:discourse_native/src/shell/users_page.dart';
import 'package:discourse_native/src/theme/d_icon_glyph.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/badge_fixtures.dart';
import 'support/boards_fixture.dart';
import 'support/bundled_plugins.dart';
import 'support/button_surface.dart';
import 'support/chat_shell.dart';
import 'support/dock_panel.dart';
import 'support/fakes.dart';
import 'support/keyboard_test_harness.dart';
import 'support/native_ui_evidence.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
DiscourseUser _reader({bool staff = false, bool canCreateTopic = true}) =>
    DiscourseUser(
      id: 7,
      username: 'reader',
      hidePresence: false,
      canCreateTopic: canCreateTopic,
      canSendPrivateMessages: true,
      staff: staff,
      plugins: PluginData.none.withValue(
        chatCurrentUserDataKey,
        const ChatCurrentUser(hasChatEnabled: true, canDirectMessage: true),
      ),
    );
final _user = _reader();
final _bar = find.byKey(const ValueKey('mobile-bottom-bar'));
final _header = find.byKey(const ValueKey('mobile-header'));

final _notifications = find.byKey(const ValueKey('mobile-mode-notifications'));

void _expectPageRadius(WidgetTester tester, BorderRadiusGeometry? geometry) =>
    expect(
      geometry,
      BorderRadius.vertical(
        top: const Radius.circular(31),
        bottom: Radius.circular(tester.view.viewPadding.bottom > 0 ? 55 : 0),
      ),
    );

Future<void> _loadChromeCaptureFonts(WidgetTester tester) async {
  if (!const bool.fromEnvironment('captureMobileChrome')) return;
  await tester.runAsync(() async {
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(entry['family'] as String);
      for (final face
          in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(face['asset'] as String));
      }
      await loader.load();
    }
  });
}

Future<void> _captureChrome(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('captureMobileChrome')) return;
  await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(
      tester.view.physicalSize.width.toInt(),
      tester.view.physicalSize.height.toInt(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '/private/tmp/inset-body-${Theme.of(tester.element(find.byType(MobileForumRoot))).platform.name}-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
    scene.dispose();
  });
}

Future<void> _toggleNavigation(WidgetTester tester) async {
  if (_header.evaluate().isEmpty) {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  } else {
    ShellScope.read(tester.element(_header)).toggleMobileSidebar();
  }
}

Future<void> _chatWheel(
  WidgetTester tester,
  Finder messages,
  double delta,
) async {
  // The shared chrome holds its fully shown/hidden state before a reversal.
  await tester.pump(const Duration(milliseconds: 450));
  await tester.sendEventToBinding(
    PointerScrollEvent(
      position: tester.getCenter(messages),
      scrollDelta: Offset(0, delta),
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 16));
}

final _panel = find.byKey(DMobileDock.panelKey);
final _dim = find.byKey(DMobileDock.dimKey);

/// The labels on the bar, left to right.
List<String> _dockLabels(WidgetTester tester) => [
  for (final element
      in find
          .descendant(
            of: find.byKey(const ValueKey('mobile-dock-surface')),
            matching: find.byType(DMobileDockItem),
          )
          .evaluate())
    if (element.widget.key != const ValueKey('mobile-mode-notifications') &&
        element.widget.key != const ValueKey('mobile-dock-menu') &&
        element.widget.key != const ValueKey('mobile-mode-theme'))
      (element.widget as DMobileDockItem).label,
];

/// The destination names on the panel, excluding its action tiles.
List<String> _panelLabels(WidgetTester tester) => [
  for (final element
      in find
          .descendant(of: _panel, matching: find.byType(DMobileDockItem))
          .evaluate())
    if (element.widget.key !=
            DMobileDock.tileKey(const ValueKey('mobile-mode-profile')) &&
        element.widget.key !=
            DMobileDock.tileKey(const ValueKey('mobile-mode-theme')) &&
        element.widget.key !=
            DMobileDock.tileKey(const ValueKey('mobile-dock-forum-picker')))
      (element.widget as DMobileDockItem).label,
];

/// The panel's tile for the place called [label].
Finder _panelTile(String label) => find.descendant(
  of: _panel,
  matching: find.widgetWithText(DMobileDockItem, label),
);

/// Grows the bar into its panel and returns every place in the order a
/// person meets them: the bar first, then the panel.
Future<List<String>> _placesInOrder(WidgetTester tester) async {
  await openDockPanel(tester);
  return [..._dockLabels(tester), ..._panelLabels(tester)];
}

/// Picks a place from the panel.
Future<void> _chooseFromPanel(WidgetTester tester, String label) async {
  await openDockPanel(tester);
  await tester.tap(_panelTile(label));
  await tester.pumpAndSettle();
}

const _topicDraft = UserDraft(
  key: 'new_topic',
  sequence: 1,
  title: 'Unfinished topic',
  data: ComposerDraft(
    reply: 'A reply',
    action: ComposerDraft.createTopicAction,
    title: 'Unfinished topic',
  ),
);

Future<void> _tapDockTab(
  WidgetTester tester,
  String tab, {
  bool settle = true,
}) async {
  final button = find.byKey(ValueKey('mobile-mode-$tab'));
  // The panel from the previous choice may still be closing over the bar,
  // which cannot be pulled again until it has.
  if (_panel.evaluate().isNotEmpty) await tester.pumpAndSettle();
  final reveal = find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable();
  if (reveal.evaluate().isNotEmpty) {
    await tester.tap(reveal);
    await tester.pumpAndSettle();
  }
  if (button.hitTestable().evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    final label = switch (tab) {
      'panel/chat' => 'Chat',
      'messages' => 'Inbox',
      'users' => 'Users',
      'destination/events-upcoming' => 'Events',
      'destination/boards' => 'Boards',
      'destination/user-bookmarks' => 'Bookmarks',
      'destination/summary' => 'Summary',
      'destination/activity' => 'Activity',
      _ => throw StateError('No panel label for $tab'),
    };
    await openDockPanel(tester);
    await tester.tap(
      button.hitTestable().evaluate().isNotEmpty ? button : _panelTile(label),
    );
  }
  if (settle) await tester.pumpAndSettle();
}

Future<ShellController> pumpMobileShellFixture(
  WidgetTester tester, {
  Size size = phone,
  bool voice = false,
  bool events = false,
  bool chat = true,
  bool chatSearch = false,
  DiscourseUser? user,
  int chatUnreadCount = 0,
  TopicPayload? topic,
  Completer<void>? topicGate,
  Completer<void>? postGate,
  Map<int, Post> postsById = const {},
  List<DiscourseNotification>? notifications,
  PluginManifest? pluginManifest,
  ChatChannels? conversations,
  List<Topic>? topics,
  List<TopicCategory> sidebarCategories = const [],
  List<Topic> moreTopics = const [],
  Completer<void>? moreTopicsGate,
  List<ChatMessage>? chatMessages,
  ChatThread? chatThread,
  ChatChannelBrowsePage? chatBrowsePage,
  Map<String, ChatThreadPage> channelThreadPages = const {},
  Map<String, dynamic>? board,
  Map<String, Map<String, dynamic>> pluginResponses = const {},
  FakeForumTabStore? forumTabs,
  List<TopicFilterOption> filterOptions = const [],
  List<SiteEmoji> emojis = const [],
  Key? key,
  void Function(FakeDiscourseApi api)? onApi,
}) async {
  final config = SiteConfig(
    userStatusEnabled: true,
    plugins: PluginData.none
        .withValue(
          chatSettingsDataKey,
          ChatSettings(
            chatEnabled: chat,
            searchEnabled: chatSearch,
            publicChannelsEnabled: true,
            threadsEnabled: true,
          ),
        )
        .withValue(voiceSettingsDataKey, VoiceClientConfig(enabled: voice))
        .withValue(eventSettingsKey, EventSettings(enabled: events))
        .withValue(boardsSettingsKey, BoardsSettings(enabled: board != null)),
  );
  final account = user ?? _user;
  final api = FakeDiscourseApi(
    filterOptionsByPath: {'/filter.json': filterOptions},
    topicGate: topicGate,
    postGate: postGate,
    postsById: postsById,
    notificationList: notifications,
    user: account,
    doNotDisturbUntil: DateTime.now().add(const Duration(minutes: 30)),
    customSidebarSectionsBySite: const {
      _site: [
        SidebarSection(
          id: 'custom-1',
          title: 'Team links',
          destinations: [
            SidebarDestination(
              id: 'custom-1-link',
              label: 'Handbook',
              icon: DIcons.link,
              url: '/t/shared/7',
            ),
          ],
        ),
      ],
    },
    totals: chatNotificationTotals(available: true),
    siteConfigs: {_site: config},
    emojisBySite: {_site: emojis},
    pluginResponses: {
      'GET /badges.json?only_listable=true': badgeCatalogWire,
      if (board != null) ...{
        'GET /boards/api/boards.json': {
          'boards': [board['board']],
        },
        'GET /boards/api/boards/${(board['board'] as Map)['id']}.json': board,
      },
      if (voice)
        'GET /live/rooms.json': {
          'rooms': [
            {
              'id': 7,
              'name': 'Watercooler',
              'slug': 'watercooler',
              'room_type': 'conference',
              'active_participants': <Object>[],
            },
          ],
          'can_create_room': true,
        },
      ...pluginResponses,
    },
    feeds: {
      '/latest.json':
          topics ??
          const [Topic(id: 7, title: 'Shared topic card', slug: 'shared')],
      '/new.json': const [
        Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
      ],
      '/c/support/42.json': const [
        Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
      ],
      if (moreTopics.isNotEmpty) '/latest.json?page=1': moreTopics,
    },
    feedCategoriesByPath: {'/latest.json': sidebarCategories},
    nextPages: {
      if (moreTopics.isNotEmpty) '/latest.json': '/latest.json?page=1',
    },
    feedGates: {'/latest.json?page=1': ?moreTopicsGate},
    topics: {7: topic ?? topicPayload(id: 7, title: 'Shared topic card')},
    composerCapabilities: const TopicComposerCapabilities(canTagTopics: true),
    topicTagSearches: const {
      '': TopicTagSearch(tags: [TopicTag(id: 1, name: 'show-and-tell')]),
    },
    chatMessagesByKey: {
      FakeDiscourseApi.chatMessagesKey(10): (
        messages: chatMessages ?? const [],
        canLoadMorePast: false,
        canLoadMoreFuture: false,
        targetMessageId: null,
      ),
      if (chatThread != null)
        'thread-10-${chatThread.id}': (
          messages: chatMessages ?? const [],
          canLoadMorePast: false,
          canLoadMoreFuture: false,
          targetMessageId: null,
        ),
    },
    chatBrowsePagesByKey: {FakeDiscourseApi.chatBrowseKey(): ?chatBrowsePage},
    chatChannelThreadPagesByKey: channelThreadPages,
    chatThreadsByKey: {
      for (final thread in [?chatThread])
        FakeDiscourseApi.chatThreadKey(10, thread.id): thread,
    },
    chatChannelsBySite: {
      _site:
          conversations ??
          ChatChannels(
            hasThreads: true,
            public: [
              ChatChannel(
                id: 9,
                title: 'General',
                kind: ChatChannelKind.category,
                membership: const ChatMembership(following: true),
                tracking: ChatTracking(unreadCount: chatUnreadCount),
              ),
            ],
            direct: const [
              ChatChannel(
                id: 10,
                title: 'sam',
                kind: ChatChannelKind.directMessage,
                users: [ChatUser(id: 2, username: 'sam')],
                membership: ChatMembership(following: true),
              ),
            ],
          ),
    },
  );
  onApi?.call(api);
  await pumpShell(
    tester,
    size,
    pluginManifest:
        pluginManifest ??
        PluginManifest([
          ...bundledWidgetTestManifest.modules,
          if (voice) const VoiceModule(),
        ]),
    instances: [
      instance(
        'meta.discourse.org',
        title: 'Meta',
      ).copyWith(user: account, config: config),
    ],
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    api: api,
    forumTabs: forumTabs,
    key: key,
  );
  final shell = ShellScope.read(tester.element(find.byType(MobileForumRoot)));
  if (voice) {
    await shell.pluginSession
        .require(voiceControllerService)
        .ensureLoaded(_site);
    await tester.pumpAndSettle();
  }
  return shell;
}

/// The label of the place the bar marks as the current page, null when it
/// marks none.
String? _markedPlace(WidgetTester tester) => tester
    .widget<DMobileDock>(_bar)
    .places
    .where((place) => place.selected)
    .singleOrNull
    ?.label;

void _expectPage() {
  expect(_bar, findsOneWidget);
  expect(_header, findsOneWidget);
  expect(find.byType(InstanceRail), findsNothing);
  expect(find.byType(ShellTitleBar), findsNothing);
  expect(find.byType(ForumTabsBar), findsNothing);
}

void _mobileTest(String name, WidgetTesterCallback callback) => testWidgets(
  name,
  callback,
  variant: const TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  }),
);

FakeForumTabStore _savedMobileVisits(
  List<ContentRoute> routes, {
  String place = 'topics',
  bool missingRoot = false,
}) {
  final tab = ForumTab(
    id: 'saved-tab',
    rootDestinationId: routes.last.id,
    contentStack: [routes.last],
  );
  final workspace = ForumWorkspace(
    siteUrl: _site,
    accountIdentity: 'user:${_user.username}',
    tabs: [tab],
    activeTabId: tab.id,
    mobile: MobileNavigationState(
      place: place,
      visits: [
        if (missingRoot) null,
        for (final route in routes)
          ForumTabLocation(rootDestinationId: route.id, contentStack: [route]),
      ],
      index: routes.length - (missingRoot ? 0 : 1),
    ),
  );
  return FakeForumTabStore([
    ForumWorkspace.tryFromJson(jsonDecode(jsonEncode(workspace)))!,
  ]);
}

/// Each order is its mark alone in the switch, named by its tooltip.
Future<void> _selectChatOrder(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('chat-inbox-sort-filter')),
      matching: find.byTooltip(label),
    ),
  );
  await tester.pumpAndSettle();
}

const _teamUrl = 'https://team.discourse.org';
final _persistedTopic = ContentRoute.topic(
  topicId: 42,
  slug: 'persisted',
  title: 'Persisted topic',
);

/// A mobile shell on the first of [twoSites], with a persisted workspace for
/// the second one that shows a topic above a non-default feed.
Future<
  ({
    ShellController shell,
    FakeDiscourseApi api,
    _RecordingSiteActivator activator,
  })
>
_forumSwitchFixture() async {
  final api = FakeDiscourseApi(
    feeds: const {'/latest.json': [], '/hot.json': []},
    topics: {42: topicPayload(id: 42, title: 'Persisted topic')},
  );
  final activator = _RecordingSiteActivator();
  final plugins = PluginInstaller.install(
    PluginManifest([_SiteActivationModule(activator)]),
  );
  final shell = ShellController(
    instanceStore: FakeInstanceStore(twoSites),
    api: api,
    authenticator: FakeAuthenticator(),
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore([
      ForumWorkspace(
        siteUrl: _teamUrl,
        accountIdentity: 'anonymous',
        activeTabId: 'persisted',
        tabs: [
          ForumTab(
            id: 'persisted',
            rootDestinationId: 'hot',
            contentStack: [
              ContentRoute.topicList(TopicListMode.popular),
              _persistedTopic,
            ],
          ),
        ],
      ),
    ]),
    forumTabsEnabled: false,
    mobileNavigationEnabled: true,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    plugins: plugins,
  );
  addTearDown(() async {
    shell.dispose();
    await plugins.close();
  });
  await shell.load();
  await pumpEventQueue();
  return (shell: shell, api: api, activator: activator);
}

final class _SiteActivationModule implements PluginModule {
  const _SiteActivationModule(this.activator);

  final _RecordingSiteActivator activator;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('site-activation-test'));

  @override
  void register(PluginRegistrar registrar) {
    registrar.addSession(
      (_, _) => PluginSessionContribution(
        lifecycle: _SiteActivationLifecycle(),
        capabilities: [activator],
      ),
      requires: const [],
    );
  }
}

final class _SiteActivationLifecycle extends PluginSessionLifecycle {}

final class _RecordingSiteActivator implements PluginSiteActivator {
  final List<String> sites = [];

  @override
  void activatePluginSite(String siteUrl, {required bool connected}) =>
      sites.add(siteUrl);
}

void main() {
  // Raster assertions let platform messages complete outside the fake clock.
  // Keep the channel alive through app disposal between mobile variants.
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('org.discourse.native/notification_opens');
  setUpAll(
    () => messenger.setMockMethodCallHandler(channel, (_) async => null),
  );
  tearDownAll(() => messenger.setMockMethodCallHandler(channel, null));
  group('forum switching', () {
    test(
      'activates the site once and never loads the replaced persisted route',
      () async {
        final (:shell, :api, :activator) = await _forumSwitchFixture();
        final feedsBeforeSwitch = api.feedPaths.length;
        activator.sites.clear();

        shell.selectInstance(1);
        await pumpEventQueue();

        expect(shell.currentContent?.id, 'latest');
        expect(api.feedPaths.sublist(feedsBeforeSwitch), ['/latest.json']);
        expect(api.topicsOpened, isEmpty);
        expect(activator.sites, [_teamUrl]);
      },
    );

    test(
      'returns to the default route when the current forum is reselected',
      () async {
        final (:shell, :api, :activator) = await _forumSwitchFixture();
        shell.selectInstance(1);
        shell.pushContent(_persistedTopic);
        await pumpEventQueue();
        expect(shell.currentContent?.id, _persistedTopic.id);
        final feedsBeforeReselect = api.feedPaths.length;
        final topicsBeforeReselect = api.topicsOpened.length;
        activator.sites.clear();

        shell.selectInstance(1);
        await pumpEventQueue();

        expect(shell.currentContent?.id, 'latest');
        expect(api.feedPaths.sublist(feedsBeforeReselect), ['/latest.json']);
        expect(api.topicsOpened, hasLength(topicsBeforeReselect));
        expect(activator.sites, [_teamUrl]);
      },
    );
  });

  _mobileTest(
    'scrolling Topics retracts the tab bar while its page title stays in the top bar',
    (tester) async {
      final shell = await pumpMobileShellFixture(
        tester,
        topics: [
          for (var id = 1; id <= 50; id++)
            Topic(
              id: id,
              title: 'Scrollable topic $id',
              slug: 'scrollable-$id',
            ),
        ],
      );
      final panel = find.byKey(const ValueKey('mobile-content-panel'));
      final page = tester.element(find.byType(TopicListView));
      final originalPanel = tester.getRect(panel);
      final originalHeader = tester.getRect(_header);
      final list = find.byType(TopicListView);
      final title = find.byKey(const ValueKey('mobile-page-title'));
      expect(title.hitTestable(), findsOneWidget);
      await tester.timedDrag(
        list,
        const Offset(0, -240),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(title.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.getRect(panel), originalPanel);
      expect(tester.getRect(_header), originalHeader);
      expect(tester.element(list), same(page));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.drag(list, const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(title.hitTestable(), findsOneWidget);
      expect(_bar.hitTestable(), findsOneWidget);
      expect(tester.getRect(panel), originalPanel);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.drag(list, const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
        findsOneWidget,
      );
      shell.selectMobilePanel('chat');
      await tester.pumpAndSettle();
      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      expect(_bar.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'tapping the collapsed tab bar stops a Topics fling and opens it',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        topics: [
          for (var id = 1; id <= 50; id++)
            Topic(
              id: id,
              title: 'Scrollable topic $id',
              slug: 'scrollable-$id',
            ),
        ],
      );
      final list = find.byType(TopicListView);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      final reveal = find.byKey(const ValueKey('mobile-dock-reveal'));

      await tester.drag(list, const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(reveal.hitTestable(), findsOneWidget);
      await tester.fling(list, const Offset(0, -240), 2200);
      await tester.pump(const Duration(milliseconds: 16));
      final movingOffset = position.pixels;
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.pixels, greaterThan(movingOffset));

      await tester.tap(reveal.hitTestable());
      final scrollingAfterTap = position.isScrollingNotifier.value;
      await tester.pumpAndSettle();
      expect(reveal.hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('mobile-mode-topics')).hitTestable(),
        findsOneWidget,
      );
      expect(scrollingAfterTap, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'phone topic filters follow the finger and stay put during pauses',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        topics: [
          for (var id = 1; id <= 50; id++)
            Topic(
              id: id,
              title: 'Scrollable topic $id',
              slug: 'scrollable-$id',
            ),
        ],
      );
      final list = find.byType(TopicListView);
      final element = tester.element(list);
      final row = find.byKey(const ValueKey('topic-list-feed-row'));
      final category = find.byKey(const ValueKey('topic-list-category-filter'));
      final title = find.byKey(const ValueKey('mobile-page-title'));
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      scroll.jumpTo(600);
      await tester.pumpAndSettle();
      final shownTop = tester.getTopLeft(row).dy;
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump();
      final partialTop = tester.getTopLeft(row).dy;
      expect(partialTop, lessThan(shownTop));

      await gesture.moveBy(const Offset(0, -12));
      await tester.pump();
      expect(tester.getTopLeft(row).dy, closeTo(partialTop - 12, .01));
      final pausedTop = tester.getTopLeft(row).dy;
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getTopLeft(row).dy, closeTo(pausedTop, .01));

      await gesture.moveBy(const Offset(0, 8));
      await tester.pump();
      expect(tester.getTopLeft(row).dy, closeTo(pausedTop + 8, .01));
      expect(title.hitTestable(), findsOneWidget);

      await gesture.moveBy(const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(category.hitTestable(), findsNothing);
      expect(title.hitTestable(), findsOneWidget);
      final hiddenTop = tester.getTopLeft(row).dy;
      await gesture.moveBy(const Offset(0, 8));
      await tester.pump();
      expect(tester.getTopLeft(row).dy, closeTo(hiddenTop + 8, .01));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.element(list), same(element));
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('pulling back to the top refreshes after hiding phone filters', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    await pumpMobileShellFixture(
      tester,
      topics: [
        for (var id = 1; id <= 50; id++)
          Topic(id: id, title: 'Scrollable topic $id', slug: 'scrollable-$id'),
      ],
      onApi: (value) => api = value,
    );
    final list = find.byType(TopicListView);
    final element = tester.element(list);
    final firstRow = find.byKey(const ValueKey('topic-card-1'));
    final initialRowTop = tester.getTopLeft(firstRow).dy;
    await tester.timedDrag(
      list,
      const Offset(0, -240),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    final category = find.byKey(const ValueKey('topic-list-category-filter'));
    expect(category.hitTestable(), findsNothing);
    final requests = api.feedPaths
        .where((path) => path == '/latest.json')
        .length;
    final gesture = await tester.startGesture(tester.getCenter(list));
    for (var i = 0; i < 30; i++) {
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      api.feedPaths.where((path) => path == '/latest.json').length,
      requests + 1,
    );
    expect(find.byType(DSpinner), findsNothing);
    expect(category.hitTestable(), findsOneWidget);
    expect(firstRow.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(firstRow).dy, closeTo(initialRowTop, .1));
    expect(tester.element(list), same(element));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('returning from Chat keeps the scrolled topic row stable', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await pumpMobileShellFixture(
      tester,
      onApi: (value) => api = value,
      topics: [
        for (var id = 1; id <= 100; id++)
          Topic(
            id: id,
            title: 'Scrollable topic $id ' * (id % 4 + 1),
            slug: 'scrollable-$id',
            excerpt: 'A discussion with a variable length excerpt. ' * (id % 3),
          ),
      ],
    );
    final list = find.byType(TopicListView);
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: list,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Scrollable && widget.axis == Axis.vertical,
                ),
              )
              .first,
        )
        .position;
    await tester.drag(list, const Offset(0, -1500));
    await tester.pumpAndSettle();
    await _chatWheel(tester, list, -100);
    expect(position().pixels, greaterThan(1000));
    final visibleRow = find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              RegExp(
                r'^topic-card-\d+$',
              ).hasMatch((widget.key! as ValueKey<String>).value),
        )
        .evaluate()
        .firstWhere((element) {
          final rect = tester.getRect(
            find.byElementPredicate((e) => e == element),
          );
          return rect.top > 200 && rect.bottom < 650;
        });
    final row = find.byKey(visibleRow.widget.key!);
    final requests = api.feedPaths.length;
    api.feedGates['/latest.json'] = gate;
    await _tapDockTab(tester, 'panel/chat');
    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    await _tapDockTab(tester, 'topics', settle: false);
    double? firstTop;
    double? firstOffset;
    for (var frame = 0; frame < 30; frame++) {
      if (frame == 5) gate.complete();
      await tester.pump(const Duration(milliseconds: 16));
      firstOffset ??= position().pixels;
      expect(firstOffset, greaterThan(1000));
      expect(
        position().pixels,
        closeTo(firstOffset, .5),
        reason: 'frame $frame',
      );
      expect(row, findsOneWidget, reason: 'frame $frame');
      final top = tester.getTopLeft(row).dy;
      // Returning shows the heading again; the row must then stay still
      // throughout the tab transition and a delayed server response.
      firstTop ??= top;
      expect(top, closeTo(firstTop, .5), reason: 'frame $frame');
      expect(find.byType(TopicListLoadingSkeleton), findsNothing);
    }
    expect(api.feedPaths, hasLength(requests));

    // An explicit reselect still asks the server for fresh topics.
    await _tapDockTab(tester, 'topics');
    expect(api.feedPaths, hasLength(requests + 1));
    expect(api.feedPaths.last, '/latest.json');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('rapid Topics tab taps share the pending feed request', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await pumpMobileShellFixture(tester, onApi: (value) => api = value);
    const path = '/latest.json';
    api.feedGates[path] = gate;
    final requests = api.feedPaths.length;

    await _tapDockTab(tester, 'topics', settle: false);
    await tester.pump();
    for (var tap = 0; tap < 5; tap++) {
      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(api.feedPaths.sublist(requests), [path]);

    gate.complete();
    await tester.pumpAndSettle();
    expect(api.feedPaths.sublist(requests), [path]);
    expect(find.text('Shared topic card'), findsOneWidget);

    await _tapDockTab(tester, 'topics');
    expect(api.feedPaths.sublist(requests), [path, path]);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Topics keeps the dock compact across a delayed infinite page', (
    tester,
  ) async {
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    List<Topic> topics(int first, int last) => [
      for (var id = first; id <= last; id++)
        Topic(id: id, title: 'Scrollable topic $id', slug: 'scrollable-$id'),
    ];
    final shell = await pumpMobileShellFixture(
      tester,
      topics: topics(1, 50),
      moreTopics: topics(51, 100),
      moreTopicsGate: gate,
    );
    final list = find.byType(TopicListView);
    final scroll = tester.state<ScrollableState>(
      find
          .descendant(
            of: list,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          )
          .first,
    );
    final chrome = DScrollChrome.maybeOf(scroll.context)!;
    await tester.drag(list, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(chrome.hiddenFraction, 1);
    expect(shell.currentFeed!.hasMore, isTrue);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(list),
        scrollDelta: const Offset(0, 100000),
      ),
    );
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(chrome.hiddenFraction, 1);
    }
    expect(shell.currentFeed!.loadingMore, isTrue);
    expect(scroll.position.extentAfter, closeTo(0, 1));
    gate.complete();
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(chrome.hiddenFraction, 1);
    }
    expect(shell.currentFeed!.topicIds, hasLength(100));
    expect(shell.currentFeed!.hasMore, isFalse);
    expect(scroll.position.extentAfter, greaterThan(0));
    await _chatWheel(tester, list, 100);
    expect(chrome.hiddenFraction, 1);
    await _chatWheel(tester, list, -100);
    expect(chrome.hiddenFraction, 0);
    await _chatWheel(tester, list, 100);
    expect(chrome.hiddenFraction, 1);
    await _chatWheel(tester, list, 100000);
    expect(chrome.hiddenFraction, 0);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'scrolling the Chat inbox hides and restores the shared tab bar',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        conversations: ChatChannels(
          public: [
            for (var id = 1; id <= 40; id++)
              ChatChannel(
                id: id,
                title: 'Channel $id',
                kind: ChatChannelKind.category,
                membership: const ChatMembership(following: true),
              ),
          ],
          direct: const [],
        ),
      );
      await _tapDockTab(tester, 'panel/chat');
      final list = find.descendant(
        of: find.byType(ChatMobileSidebar),
        matching: find.byType(ListView),
      );
      expect(list, findsOneWidget);
      await tester.drag(list, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.drag(list, const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(_bar.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('a short channel swipe keeps its bar title and retracts navigation', (
    tester,
  ) async {
    final exportDirectory = Platform.environment['CHAT_HEADER_EXPORT_DIR'];
    if (exportDirectory != null) {
      await (FontLoader(
        'Open Sans',
      )..addFont(rootBundle.load('assets/fonts/OpenSans.ttf'))).load();
      await (FontLoader('Lato')
            ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
          .load();
    }
    Future<void> capture(String state) async {
      if (exportDirectory == null) return;
      await tester.runAsync(() async {
        final builder = ui.SceneBuilder();
        tester.binding.renderViews.first.debugLayer!.addToScene(builder);
        final scene = builder.build();
        final image = await scene.toImage(
          tester.view.physicalSize.width.toInt(),
          tester.view.physicalSize.height.toInt(),
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(exportDirectory).create(recursive: true);
        await File(
          '$exportDirectory/mobile-channel-${Theme.of(tester.element(_header)).platform.name}-$state.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        scene.dispose();
      });
    }

    final shell = await pumpMobileShellFixture(
      tester,
      conversations: const ChatChannels(
        public: [
          ChatChannel(
            id: 10,
            title: 'Support',
            kind: ChatChannelKind.category,
            membership: ChatMembership(following: true),
          ),
        ],
        direct: [],
      ),
      chatMessages: [
        for (var id = 1; id <= 20; id++)
          ChatMessage(
            id: id,
            channelId: 10,
            cooked: '<p>Message $id</p>',
            author: const ChatMessageAuthor(id: 2, username: 'sam'),
            createdAt: DateTime(2026, 10, 1).add(Duration(minutes: id)),
          ),
      ],
    );
    if (exportDirectory != null) {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.openSans,
          interfaceFont: ForumFont.openSans,
        ),
      );
      await tester.pumpAndSettle();
    }
    await _tapDockTab(tester, 'panel/chat');
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    final messages = find.byType(DMessageScrollerViewport);
    final scroll = tester
        .widget<DMessageScrollerViewport>(messages)
        .scrollController!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, greaterThan(100));
    expect(
      scroll.position.maxScrollExtent,
      lessThan(scroll.position.viewportDimension),
    );
    // Exercise less overflow than an ordinary page's 120px cutoff as well as
    // less than two screens. Only this active channel should set the policy.
    tester.view.physicalSize = Size(
      phone.width,
      phone.height + scroll.position.maxScrollExtent - 100,
    );
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, closeTo(100, .01));
    scroll.jumpTo(scroll.position.maxScrollExtent - 10);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('mobile-page-title'));
    expect(title.hitTestable(), findsOneWidget);
    await capture('shown');
    await tester.timedDrag(
      messages,
      const Offset(0, -80),
      const Duration(milliseconds: 1000),
    );
    await tester.pumpAndSettle();
    expect(
      title.hitTestable(),
      findsOneWidget,
      reason:
          'offset=${scroll.offset}, max=${scroll.position.maxScrollExtent}, chrome=${DScrollChrome.maybeOf(tester.element(messages))?.hiddenFraction}',
    );
    expect(
      find.byKey(const ValueKey('mobile-mode-topics')).hitTestable(),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chat-composer-send')).hitTestable(),
      findsOneWidget,
    );
    await capture('navigation-hidden');
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'channel scrolling retracts navigation and keeps Send available',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        chatMessages: [
          for (var id = 1; id <= 50; id++)
            ChatMessage(
              id: id,
              channelId: 10,
              cooked: '<p>Scrollable chat message $id</p>',
              author: ChatMessageAuthor(
                id: id % 2 + 1,
                username: 'reader${id % 2}',
              ),
              createdAt: DateTime(2026, 10, 1).add(Duration(minutes: id)),
            ),
        ],
      );
      await _tapDockTab(tester, 'panel/chat');
      await _selectChatOrder(tester, 'Newest');
      await tester.tap(find.text('sam').first);
      await tester.pumpAndSettle();
      final messages = find.byType(DMessageScrollerViewport);
      final topics = find.byKey(const ValueKey('mobile-mode-topics'));
      final send = find.byKey(const ValueKey('chat-composer-send'));
      final originalSend = tester.getRect(send);
      final originalBar = tester.getRect(_bar);
      final scroll = tester
          .widget<DMessageScrollerViewport>(messages)
          .scrollController!;
      scroll.jumpTo(700);
      await tester.pumpAndSettle();
      await _chatWheel(tester, messages, 160);
      expect(topics.hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('mobile-page-title')).hitTestable(),
        findsOneWidget,
      );
      expect(send.hitTestable(), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(ComposerEditor),
          matching: find.byType(TextField),
        ),
        'Send remains available',
      );
      await tester.pumpAndSettle();
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.widget<DButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ComposerEditor>(find.byType(ComposerEditor))
            .composer
            .text
            .text,
        isEmpty,
      );
      // Sending refocuses the full composer. Resume reading before checking
      // the shared scroll reversal slack.
      expect(topics.hitTestable(), findsNothing);
      tester
          .widget<ComposerEditor>(find.byType(ComposerEditor))
          .composer
          .focus
          .unfocus();
      await tester.pumpAndSettle();
      await _chatWheel(tester, messages, 160);
      await _chatWheel(tester, messages, -20);
      expect(topics.hitTestable(), findsNothing);
      expect(send.hitTestable(), findsOneWidget);
      // Chat keeps navigation folded until the live end, even after reversal.
      await _chatWheel(tester, messages, -80);
      expect(topics.hitTestable(), findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(topics.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mobile-page-title')).hitTestable(),
        findsOneWidget,
      );
      final restoredSend = tester.getRect(send);
      expect(restoredSend.size, originalSend.size);
      expect(restoredSend.left, originalSend.left);
      // Floating-dock clearance is measured to half a logical pixel.
      expect(restoredSend.top, closeTo(originalSend.top, .5));
      expect(tester.getRect(_bar), originalBar);
      expect(tester.takeException(), isNull);
    },
  );

  group('a channel starts its chrome where its landing will leave it', () {
    final history = [
      for (var id = 1; id <= 50; id++)
        ChatMessage(
          id: id,
          channelId: 10,
          cooked: '<p>Scrollable message $id</p>',
          author: ChatMessageAuthor(
            id: id % 2 + 1,
            username: 'reader${id % 2}',
          ),
          createdAt: DateTime(2026, 10, 1).add(Duration(minutes: id)),
        ),
    ];

    ChatChannels support({required int lastRead, required int unread}) =>
        ChatChannels(
          public: [
            ChatChannel(
              id: 10,
              title: 'Support',
              kind: ChatChannelKind.category,
              membership: ChatMembership(
                following: true,
                lastReadMessageId: lastRead,
              ),
              tracking: ChatTracking(unreadCount: unread),
              lastMessageId: 50,
            ),
          ],
          direct: const [],
        );

    final dock = find.byType(DComposerDock);

    // A fold after the first page lands would show here as a run of partial
    // fractions, and as a composer that changes shape partway through.
    Future<List<(double, bool)>> openRecordingFrames(
      WidgetTester tester, {
      VoidCallback? onVisibleFrame,
    }) async {
      await _tapDockTab(tester, 'panel/chat');
      await tester.tap(find.text('Support').first);
      final frames = <(double, bool)>[];
      for (var frame = 0; frame < 45; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (dock.evaluate().isEmpty) continue;
        final visible = Visibility.of(tester.element(dock));
        if (find.byType(DMessageScrollerViewport).evaluate().isEmpty) {
          expect(visible, isFalse);
          continue;
        }
        expect(visible, isTrue);
        onVisibleFrame?.call();
        frames.add((
          DScrollChrome.maybeOf(tester.element(dock))!.hiddenFraction,
          tester.widget<DInputGroup>(find.byType(DInputGroup).first).compact,
        ));
      }
      expect(frames, isNotEmpty);
      return frames;
    }

    for (final (name, lastRead, unread, expected) in [
      ('folded, far from its newest message', 20, 30, (1.0, true)),
      ('open, already at its newest message', 50, 0, (0.0, false)),
      ('open, a single unread message from it', 49, 1, (0.0, false)),
    ]) {
      _mobileTest(name, (tester) async {
        await pumpMobileShellFixture(
          tester,
          conversations: support(lastRead: lastRead, unread: unread),
          chatMessages: history,
        );

        final frames = await openRecordingFrames(tester);

        expect(frames.toSet(), {expected});
        expect(tester.takeException(), isNull);
      });
    }

    _mobileTest('one tall unread message opens with a stable composer', (
      tester,
    ) async {
      await pumpMobileShellFixture(
        tester,
        conversations: support(lastRead: 49, unread: 1),
        chatMessages: [
          ...history.take(49),
          ChatMessage(
            id: 50,
            channelId: 10,
            author: history.last.author,
            createdAt: history.last.createdAt,
            cooked: '<p>${List.filled(45, 'Another line').join('<br>')}</p>',
          ),
        ],
      );

      final composer = find.byKey(const ValueKey('chat-composer'));
      final message = find.byKey(const ValueKey('chat-message-bubble-49'));
      final composerRects = <Rect>[];
      final messageTops = <double>[];
      final frames = await openRecordingFrames(
        tester,
        onVisibleFrame: () {
          final origin = tester.getTopLeft(
            find.byType(DMessageScrollerViewport),
          );
          composerRects.add(tester.getRect(composer).shift(-origin));
          messageTops.add(tester.getTopLeft(message).dy - origin.dy);
        },
      );
      expect(frames.toSet(), {(1.0, true)});
      expect(
        composerRects,
        everyElement(rectMoreOrLessEquals(composerRects.first)),
      );
      expect(messageTops, everyElement(closeTo(messageTops.first, .01)));
    });

    _mobileTest('a folded start rests where a fold would have left it', (
      tester,
    ) async {
      await pumpMobileShellFixture(
        tester,
        conversations: support(lastRead: 20, unread: 30),
        chatMessages: history,
      );
      await openRecordingFrames(tester);
      await tester.pumpAndSettle();
      final send = find.byKey(const ValueKey('chat-composer-send'));
      final topics = find.byKey(const ValueKey('mobile-mode-topics'));
      final messages = find.byType(DMessageScrollerViewport);
      final startedFolded = (tester.getRect(send), tester.getRect(_bar));
      expect(topics.hitTestable(), findsNothing);

      final scroll = tester
          .widget<DMessageScrollerViewport>(messages)
          .scrollController!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(topics.hitTestable(), findsOneWidget);

      scroll.jumpTo(700);
      await tester.pumpAndSettle();
      await _chatWheel(tester, messages, 160);
      expect(topics.hitTestable(), findsNothing);
      expect((tester.getRect(send), tester.getRect(_bar)), startedFolded);
      expect(tester.takeException(), isNull);
    });
  });

  for (final thread in [false, true]) {
    for (final readOnly in [false, true]) {
      testWidgets(
        '${thread ? 'thread' : 'public channel'} scrolling keeps its own header '
        '(read only: $readOnly)',
        (tester) async {
          final shell = await pumpMobileShellFixture(
            tester,
            conversations: ChatChannels(
              public: [
                ChatChannel(
                  id: 10,
                  title: 'Support',
                  kind: ChatChannelKind.category,
                  status: readOnly
                      ? ChatChannelStatus.readOnly
                      : ChatChannelStatus.open,
                  membership: const ChatMembership(following: true),
                  threadingEnabled: true,
                ),
              ],
              direct: const [],
            ),
            chatThread: thread
                ? const ChatThread(
                    id: 3,
                    channelId: 10,
                    title: 'Support thread',
                    status: 'open',
                    replyCount: 49,
                  )
                : null,
            chatMessages: [
              for (var id = 1; id <= 50; id++)
                ChatMessage(
                  id: id,
                  channelId: 10,
                  threadId: thread ? 3 : null,
                  cooked: '<p>Scrollable message $id</p>',
                  author: ChatMessageAuthor(
                    id: id % 2 + 1,
                    username: 'reader${id % 2}',
                  ),
                  createdAt: DateTime(2026, 10, 1).add(Duration(minutes: id)),
                ),
            ],
          );
          await _tapDockTab(tester, 'panel/chat');
          if (thread) {
            shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
          } else {
            shell.openChatChannel(10);
          }
          await tester.pumpAndSettle();
          final messages = find.byType(DMessageScrollerViewport);
          expect(messages, findsOneWidget);
          final scroll = tester
              .widget<DMessageScrollerViewport>(messages)
              .scrollController!;
          final topics = find.byKey(const ValueKey('mobile-mode-topics'));
          final panel = find.byKey(const ValueKey('mobile-content-panel'));
          final originalBar = tester.getRect(_bar);
          final title = thread
              ? find.text('Support thread')
              : find.byKey(const ValueKey('mobile-page-title'));
          final originalPanel = tester.getRect(panel);
          final send = find.byKey(const ValueKey('chat-composer-send'));
          expect(send, readOnly ? findsNothing : findsOneWidget);
          final streamElement = tester.element(messages);
          scroll.jumpTo(700);
          await tester.pumpAndSettle();
          expect(title.hitTestable(), findsOneWidget);
          await tester.timedDrag(
            messages,
            const Offset(0, -160),
            const Duration(milliseconds: 300),
          );
          await tester.pumpAndSettle();
          expect(topics.hitTestable(), findsNothing);
          expect(title.hitTestable(), findsOneWidget);
          expect(send.hitTestable(), readOnly ? findsNothing : findsOneWidget);
          expect(tester.getRect(panel).bottom, originalPanel.bottom);
          expect(tester.element(messages), same(streamElement));
          await _chatWheel(tester, messages, -20);
          expect(topics.hitTestable(), findsNothing);
          expect(title.hitTestable(), findsOneWidget);
          await _chatWheel(tester, messages, -80);
          expect(topics.hitTestable(), findsNothing);
          scroll.jumpTo(0);
          await tester.pumpAndSettle();
          expect(topics.hitTestable(), findsOneWidget);
          expect(title.hitTestable(), findsOneWidget);
          expect(tester.getRect(_bar), originalBar);
          // The physical bottom reveals navigation even without reversing.
          await _chatWheel(tester, messages, 100);
          expect(title.hitTestable(), findsOneWidget);
          await _chatWheel(tester, messages, 2000);
          expect(scroll.offset, 0);
          expect(title.hitTestable(), findsOneWidget);
          expect(topics.hitTestable(), findsOneWidget);
          await tester.tap(topics);
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.tab, MobileTab.topics);
          expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant({
          if (thread || !readOnly) TargetPlatform.iOS,
          if (thread || readOnly) TargetPlatform.android,
        }),
      );
    }
  }

  _mobileTest('Voice keeps the redesigned Chat inbox and its filters', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, voice: true, chatUnreadCount: 4);
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();

    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    expect(find.text('Recent'), findsNothing);
    expect(find.byTooltip('By type'), findsOneWidget);
    expect(find.byKey(const ValueKey('user-presence-menu')), findsNothing);
    // Compact presets grow with the mobile text baseline. Their hit areas
    // must still match the painted controls exactly.
    for (final (key, size) in [
      ('chat-inbox-sort-filter', DControlSize.segment),
    ]) {
      final control = find.byKey(ValueKey(key));
      final surface = find.descendant(
        of: control,
        matching: find.byType(DButtonGroup),
      );
      final context = tester.element(control);
      expect(
        tester.getSize(surface).height,
        DControlStyle.scaledHeight(
              size,
              MediaQuery.textScalerOf(context),
              context: context,
            ) +
            4,
        reason: key,
      );
      expect(tester.getRect(control), tester.getRect(surface));
    }
    expect(find.text('Starred channels'), findsNothing);
    expect(find.text('General'), findsOneWidget);
    expect(find.text('sam'), findsOneWidget);

    await _selectChatOrder(tester, 'Newest');
    expect(find.text('General'), findsOneWidget);
    expect(find.text('All chats'), findsOneWidget);
    expect(find.text('sam'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the Chat tab offers Start a message in the tab bar', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester);
    final action = find.byKey(const ValueKey('mobile-panel-action'));
    expect(action, findsNothing);

    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mobile-bottom-bar')),
        matching: action,
      ),
      findsOneWidget,
    );

    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-new-direct-message-sheet')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chat-new-direct-message-dialog')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the Start a message backdrop matches the Chats header', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      size: const Size(430, 932),
    );
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    await _tapDockTab(tester, 'panel/chat');
    await _loadChromeCaptureFonts(tester);

    for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
      await shell.forumSettings.setThemeMode(_site, mode);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-panel-action')));
      await tester.pumpAndSettle();
      if (Theme.of(tester.element(_header)).platform == TargetPlatform.iOS) {
        await sendKeyboardFrame(tester, milliseconds: 0);
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = const FakeViewPadding(top: 62);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-new-direct-message-sheet')),
        findsOneWidget,
      );
      await _captureChrome(tester, 'chat-start-${mode.name}');

      final (corner, header) = (await tester.runAsync(() async {
        final builder = ui.SceneBuilder();
        tester.binding.renderViews.first.debugLayer!.addToScene(builder);
        final scene = builder.build();
        final size = tester.view.physicalSize;
        final image = await scene.toImage(
          size.width.toInt(),
          size.height.toInt(),
        );
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        List<int> pixel(int x, int y) =>
            bytes.buffer.asUint8List((y * image.width + x) * 4, 4);
        final colors = (pixel(2, 2), pixel(image.width ~/ 2, 40));
        image.dispose();
        scene.dispose();
        return colors;
      }))!;
      for (var channel = 0; channel < 4; channel++) {
        expect(
          corner[channel],
          closeTo(header[channel], 1),
          reason: '${mode.name} corner $corner should match header $header',
        );
      }

      await tester.tapAt(const Offset(20, 30));
      tester.view.resetViewInsets();
      tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
      await tester.pumpAndSettle();
    }
  });

  _mobileTest('chat filters the mixed recent list and live unread state', (
    tester,
  ) async {
    final now = DateTime.now();
    ChatChannel channel(
      int id,
      String title,
      int minutes, {
      bool dm = false,
      int unread = 0,
      bool starred = false,
      bool muted = false,
    }) => ChatChannel(
      id: id,
      title: title,
      kind: dm ? ChatChannelKind.directMessage : ChatChannelKind.category,
      membership: ChatMembership(
        following: true,
        starred: starred,
        muted: muted,
      ),
      tracking: ChatTracking(unreadCount: unread),
      lastMessageId: id * 10,
      lastMessageAt: now.subtract(Duration(minutes: minutes)),
      lastMessageUserId: dm ? 4 : 7,
      lastMessagePreview: 'Will follow up in the morning.',
    );
    await pumpMobileShellFixture(
      tester,
      conversations: ChatChannels(
        public: [
          channel(1, 'general', 8),
          channel(2, 'baking', 3, unread: 4, starred: true),
          channel(3, 'muted', 6, unread: 9, muted: true),
        ],
        direct: [
          channel(4, 'flourpower', 1, dm: true, unread: 3),
          channel(5, 'verdant_vera', 4, dm: true, starred: true),
        ],
      ),
    );
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    Finder row(int id) => find.byKey(ValueKey('chat-inbox-channel-$id'));
    await _selectChatOrder(tester, 'Newest');
    List<double> tops(List<int> ids) =>
        ids.map((id) => tester.getTopLeft(row(id)).dy).toList();
    // Unread and starred, the rest that is unread, read and starred, the
    // rest that is read, then what is muted, however much is in it.
    var positions = tops([2, 4, 5, 1, 3]);
    expect(positions, orderedEquals([...positions]..sort()));
    Finder count(int id, String text) => find.descendant(
      of: find.byKey(ValueKey('chat-inbox-unread-$id')),
      matching: find.text(text),
    );
    expect(count(2, '4'), findsOneWidget);
    expect(count(4, '3'), findsOneWidget);
    // A muted chat keeps quiet: a dot for what is unread in it, no count.
    expect(find.byKey(const ValueKey('chat-inbox-unread-3')), findsNothing);
    expect(
      find.byKey(const ValueKey('chat-inbox-muted-unread-3')),
      findsOneWidget,
    );
    for (final id in [1, 5]) {
      expect(
        find.descendant(
          of: row(id),
          matching: find.text('Will follow up in the morning.'),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey('chat-inbox-said-by-1')),
      findsNothing,
      reason: 'Your own turn has no face before it',
    );
    await _selectChatOrder(tester, 'By type');
    expect(find.text('Starred'), findsOneWidget);
    await _selectChatOrder(tester, 'Newest');
    expect(find.text('All chats'), findsOneWidget);
    FakeSiteTracker.built
        .singleWhere((tracker) => tracker.siteUrl == _site)
        .deliverPluginMessage('/chat/user-tracking-state/7', {
          'channel_id': 4,
          'last_read_message_id': 40,
          'unread_count': 0,
          'mention_count': 0,
          'watched_threads_unread_count': 0,
        });
    await tester.pumpAndSettle();
    // Read, it falls back among the read, the most recent of them.
    expect(find.byKey(const ValueKey('chat-inbox-unread-4')), findsNothing);
    positions = tops([2, 5, 4, 1, 3]);
    expect(positions, orderedEquals([...positions]..sort()));
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'standalone status menu edits status, toggles presence and pauses notifications',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      await _tapDockTab(tester, 'panel/chat');
      await tester.pumpAndSettle();
      final entry = OverlayEntry(
        builder: (_) => ShellScope(
          controller: shell,
          child: const Align(
            alignment: Alignment.topRight,
            child: UserPresenceMenu(siteUrl: _site),
          ),
        ),
      );
      Overlay.of(tester.element(find.byType(ChatMobileSidebar))).insert(entry);
      await tester.pumpAndSettle();
      final trigger = find.byKey(const ValueKey('user-presence-menu'));
      expect(tester.widget<DButton>(trigger).size, DControlSize.filter);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(find.text('Set a custom status'), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);
      expect(find.text('Pause notifications'), findsOneWidget);
      expect(find.text('Disconnect'), findsNothing);
      await tester.tap(find.text('Online'));
      await tester.pumpAndSettle();
      expect(shell.hidePresenceFor(_site), isTrue);
      final presence = find.byKey(const ValueKey('user-menu-hide-presence'));
      expect(
        tester.widget<DDropdownMenuCheckboxItem>(presence).checked,
        isFalse,
      );
      await tester.tap(presence);
      await tester.pumpAndSettle();
      expect(shell.hidePresenceFor(_site), isFalse);
      await tester.tap(find.text('Pause notifications'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('do-not-disturb-halfHour')),
        findsOneWidget,
      );
      await tester.tap(find.text('30 minutes'));
      await tester.pumpAndSettle();
      expect(
        shell.doNotDisturb.stateFor(_site).isActiveAt(DateTime.now()),
        isTrue,
      );
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpause notifications'));
      await tester.pumpAndSettle();
      expect(
        shell.doNotDisturb.stateFor(_site).isActiveAt(DateTime.now()),
        isFalse,
      );
      await tester.tap(find.text('Set a custom status'));
      await tester.pumpAndSettle();
      // Chat's own field stands on the page under the status editor.
      await tester.enterText(find.byType(EditableText).last, 'In the garden');
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(shell.currentInstance?.user?.status?.description, 'In the garden');
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('user-menu-row-user-status')),
          matching: find.text('In the garden'),
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
      entry.remove();
      await tester.pumpAndSettle();
      entry.dispose();
    },
  );

  _mobileTest('chat filters fit a narrow phone and enlarged text', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, size: const Size(320, 740));
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    await _selectChatOrder(tester, 'By type');
    expect(tester.takeException(), isNull);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('chat-search-entry')),
      'zebra',
    );
    await tester.pumpAndSettle();
    expect(find.text('None of your chats match “zebra”'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('topics startup keeps chat mounted but inactive until selected', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final chatPanel = find.byWidgetPredicate(
      (widget) => widget is InstanceSidebar && widget.panelOwner == 'chat',
      skipOffstage: false,
    );
    void expectChatActive(bool active) {
      expect(chatPanel, findsOneWidget);
      final offstage = tester.widget<Offstage>(
        find
            .ancestor(
              of: chatPanel,
              matching: find.byType(Offstage, skipOffstage: false),
            )
            .first,
      );
      expect(offstage.offstage, !active);
      expect(tester.takeException(), isNull);
    }

    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expectChatActive(false);
    final initialPanel = tester.element(chatPanel);
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    expectChatActive(true);
    await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
    await tester.pumpAndSettle();
    expectChatActive(false);
    expect(tester.element(chatPanel), same(initialPanel));
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
  });

  _mobileTest('the Chat tab returns to the channel left open', (tester) async {
    const channelMessage = 'A message from the Support channel';
    final shell = await pumpMobileShellFixture(
      tester,
      conversations: const ChatChannels(
        public: [
          ChatChannel(
            id: 10,
            title: 'Support',
            kind: ChatChannelKind.category,
            membership: ChatMembership(following: true),
          ),
        ],
        direct: [],
      ),
      chatMessages: [
        ChatMessage(
          id: 1,
          channelId: 10,
          cooked: '<p>$channelMessage</p>',
          author: const ChatMessageAuthor(id: 2, username: 'sam'),
          createdAt: DateTime(2026, 10, 1),
        ),
      ],
    );
    final channel = find.byKey(const ValueKey('chat-inbox-channel-10'));
    final message = find.text(channelMessage, findRichText: true);
    await _tapDockTab(tester, 'panel/chat');
    await tester.tap(channel);
    await tester.pumpAndSettle();
    expect(message.hitTestable(), findsOneWidget);

    await _tapDockTab(tester, 'topics');
    expect(
      find.byKey(const ValueKey('topic-card-7')).hitTestable(),
      findsOneWidget,
    );
    await _tapDockTab(tester, 'panel/chat');
    expect(message.hitTestable(), findsOneWidget);

    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(channel.hitTestable(), findsOneWidget);
    await _tapDockTab(tester, 'topics');
    await _tapDockTab(tester, 'panel/chat');
    expect(channel.hitTestable(), findsOneWidget);
  });

  for (final bottom in [0.0, 34.0]) {
    _mobileTest(
      'all mobile roots keep their body above the platform bottom edge ($bottom)',
      (tester) async {
        tester.view.padding = FakeViewPadding(top: 44, bottom: bottom);
        tester.view.viewPadding = FakeViewPadding(top: 44, bottom: bottom);
        final shell = await pumpMobileShellFixture(tester);
        final android =
            Theme.of(tester.element(_header)).platform ==
            TargetPlatform.android;
        final usableBottom = phone.height - (android ? bottom : 0);
        final foot = android ? 0.0 : bottom;
        void expectBody() {
          final body = find.byKey(const ValueKey('mobile-content-panel'));
          expect(tester.getRect(body).bottom, usableBottom);
          expect(tester.getRect(body).top, tester.getRect(_header).bottom + 6);
          final surface = find
              .descendant(of: body, matching: find.byType(DPageSurface))
              .first;
          _expectPageRadius(
            tester,
            tester.widget<DPageSurface>(surface).borderRadius,
          );
          final page = tester.element(body);
          expect(MediaQuery.paddingOf(page).bottom, foot);
          final dock = tester.getRect(
            find.byKey(const ValueKey('mobile-dock-surface')),
          );
          // The app's baseline text scale grows the 50 row a little.
          final growth = MediaQuery.textScalerOf(page).scale(11) - 11;
          final row = tester.getRect(
            find.byKey(const ValueKey('mobile-mode-topics')),
          );
          expect(row.height, closeTo(50 + growth, .01));
          expect(row.top, closeTo(dock.top + 6, .01));
          if (foot > 0) {
            // The bar runs the screen's width down to its foot, its row held
            // 30 above the bottom edge by its own padding.
            expect(dock.left, 0);
            expect(dock.right, phone.width);
            expect(dock.bottom, closeTo(phone.height, .01));
            expect(dock.height, closeTo(86 + growth, .01));
            expect(row.bottom, closeTo(phone.height - 30, .01));
            expect(
              DScrollChrome.bottomInsetOf(page),
              closeTo(dock.height + 6, .01),
            );
          } else {
            expect(dock.left, 6);
            expect(dock.right, phone.width - 6);
            expect(dock.bottom, closeTo(usableBottom - 6, .01));
            expect(dock.height, closeTo(62 + growth, .01));
            expect(
              DScrollChrome.bottomInsetOf(page),
              closeTo(dock.height + 12, .01),
            );
          }
        }

        expectBody();
        await _tapDockTab(tester, 'destination/user-bookmarks');
        expectBody();
        await _tapDockTab(tester, 'panel/chat');
        expectBody();
        shell.selectMobileDestination(
          MobileTab.users,
          const SidebarDestination(
            id: 'users',
            label: 'Users',
            icon: DIcons.users,
          ),
        );
        await tester.pumpAndSettle();
        expectBody();
        expect(find.byType(UsersPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  _mobileTest('the phone ground is the bar\'s own fill', (tester) async {
    final shell = await pumpMobileShellFixture(tester);
    for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
      await shell.forumSettings.setThemeMode(_site, mode);
      await tester.pumpAndSettle();
      final canvas = find.byKey(const ValueKey('forum-window-canvas'));
      final ground =
          (tester.widget<DecoratedBox>(canvas).decoration as BoxDecoration)
              .color!;
      final bar = find.byKey(const ValueKey('mobile-dock-surface'));
      final fill =
          (tester.widget<AnimatedContainer>(bar).decoration as BoxDecoration)
              .color!;
      final tokens = DTokens.of(tester.element(canvas));
      expect(ground, tokens.wellFill, reason: mode.name);
      expect(fill, ground, reason: mode.name);
      expect(ground.a, 1);
      expect(
        Oklab.of(ground).lightness,
        closeTo(Oklab.of(tokens.background).lightness - .08, .005),
      );
    }
    expect(tester.takeException(), isNull);
  });

  for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
    for (final scale in [1.0, 1.5]) {
      _mobileTest(
        'body and plugin page keep their corners and dock at $scale text '
        '${mode.name} flat',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _loadChromeCaptureFonts(tester);
          final shell = await pumpMobileShellFixture(tester);
          await shell.forumSettings.setThemeMode(_site, mode);
          await shell.forumSettings.setThemes(
            _site,
            ForumThemePreferences.preset('dracula'),
          );
          await shell.forumSettings.setShared(
            shell.forumSettings.shared.copyWith(),
          );
          await tester.pumpAndSettle();
          final body = find.byKey(const ValueKey('mobile-content-panel'));
          final bodyElement = tester.element(body);
          BorderRadiusGeometry? bodyRadius() => tester
              .widget<DPageSurface>(
                find
                    .descendant(of: body, matching: find.byType(DPageSurface))
                    .first,
              )
              .borderRadius;

          final topics = find.byKey(const ValueKey('mobile-mode-topics'));
          // Closed, the bar's places are their glyphs alone.
          expect(
            find.descendant(of: topics, matching: find.text('Topics')),
            findsNothing,
          );
          final glyph = find.descendant(
            of: topics,
            matching: find.byType(DIcon),
          );
          final button = find.descendant(
            of: topics,
            matching: find.byType(DButton),
          );
          final before = (
            dockHeight: tester.getSize(_bar).height,
            buttonHeight: tester.getSize(button).height,
            glyphSize: tester.getSize(glyph),
          );
          _expectPageRadius(tester, bodyRadius());
          await _captureChrome(tester, 'dock-topics-$scale-${mode.name}-flat');
          shell.openChatChannel(10);
          await tester.pumpAndSettle();
          expect(tester.element(body), same(bodyElement));
          expect(tester.getSize(_bar).height, before.dockHeight);
          expect(tester.getSize(button).height, before.buttonHeight);
          expect(tester.getSize(glyph), before.glyphSize);
          // The chat sheet covers the body now and owns the rounded clip.
          expect(bodyRadius(), BorderRadius.zero);
          final sheet = find
              .descendant(
                of: find.byType(DSheetContent),
                matching: find.byType(DPageSurface),
              )
              .first;
          _expectPageRadius(
            tester,
            tester.widget<DPageSurface>(sheet).borderRadius,
          );
          await _captureChrome(tester, 'dock-chat-$scale-${mode.name}-flat');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  _mobileTest('Topics shares the rounded inset mobile body', (tester) async {
    await _loadChromeCaptureFonts(tester);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(
      tester,
      size: const Size(390, 844),
    );
    for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
      await shell.forumSettings.setThemeMode(_site, mode);
      await shell.forumSettings.setThemes(
        _site,
        ForumThemePreferences.preset('dracula'),
      );
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.lato,
          interfaceFont: ForumFont.lato,
        ),
      );
      await tester.pumpAndSettle();
      await _captureChrome(tester, 'topics-${mode.name}-flat');
      final body = find.byKey(const ValueKey('mobile-content-panel'));
      final android =
          Theme.of(tester.element(body)).platform == TargetPlatform.android;
      expect(tester.getRect(body).bottom, android ? 810 : 844);
      expect(tester.getRect(body).top, tester.getRect(_header).bottom + 6);
      final surface = find
          .descendant(of: body, matching: find.byType(DPageSurface))
          .first;
      _expectPageRadius(
        tester,
        tester.widget<DPageSurface>(surface).borderRadius,
      );
      expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    if (const bool.fromEnvironment('captureMobileChrome')) {
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      await _captureChrome(tester, 'navigation-open');
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(const Offset(1, 350));
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      final navigation = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('mobile-navigation-page')),
      );
      final panel = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('mobile-navigation-panel')),
      );
      final panelBottom = panel
          .localToGlobal(
            panel.size.bottomLeft(Offset.zero),
            ancestor: navigation,
          )
          .dy;
      expect(navigation.size.height - panelBottom, 6 + 34 / 2);
      expect(tester.getRect(find.byType(DScrollChrome)).bottom, 810);
      await _captureChrome(tester, 'navigation-preview');
      await gesture.cancel();
      await tester.pumpAndSettle();
    }
  });

  for (final reduced in [false, true]) {
    _mobileTest(
      'mobile titles follow foreground pages and topics (reduced: $reduced)',
      (tester) async {
        await _loadChromeCaptureFonts(tester);
        const topicTitle = 'A long community discussion';
        final shell = await pumpMobileShellFixture(
          tester,
          topics: [
            const Topic(id: 7, title: topicTitle, slug: 'shared'),
            for (var id = 8; id < 40; id++)
              Topic(
                id: id,
                title: 'Community discussion $id',
                slug: 'discussion-$id',
              ),
          ],
          topic: topicPayload(
            id: 7,
            title: topicTitle,
            posts: [
              for (var id = 1; id <= 50; id++)
                Post(
                  id: id,
                  postNumber: id,
                  username: 'reader',
                  createdAt: DateTime.utc(2026, 9, 1, 0, id),
                  cooked:
                      '<p>Post $id discusses mobile navigation, reading and the community.</p>',
                ),
            ],
          ),
        );
        await shell.appSettings.setReduceMotion(reduced);
        if (const bool.fromEnvironment('captureMobileChrome')) {
          tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
          tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          await shell.forumSettings.setShared(
            shell.forumSettings.shared.copyWith(
              font: ForumFont.lato,
              interfaceFont: ForumFont.lato,
            ),
          );
        }
        await tester.pumpAndSettle();
        final barTitle = find.byKey(const ValueKey('mobile-page-title'));
        expect(barTitle.hitTestable(), findsOneWidget);
        final list = find.byType(TopicListView);
        final listPosition = tester
            .stateList<ScrollableState>(
              find.descendant(of: list, matching: find.byType(Scrollable)),
            )
            .where((state) => state.position.axis == Axis.vertical)
            .first
            .position;
        const pageTitle = 'Latest topics';
        await tester.drag(list, const Offset(0, -550));
        await tester.pumpAndSettle();
        expect(barTitle.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: _header, matching: find.text(pageTitle)),
          findsOneWidget,
        );
        await _captureChrome(tester, 'item1-page-title-$reduced');
        await tester.tap(barTitle);
        await tester.pumpAndSettle();
        expect(listPosition.pixels, 0);
        expect(barTitle.hitTestable(), findsOneWidget);
        // Retain a scrolled list behind the topic. Its title and scroll position
        // must not become the topic bar's identity or target, even during swipes.
        await tester.drag(list, const Offset(0, -400));
        await tester.pumpAndSettle();
        final retainedOffset = listPosition.pixels;
        shell.openTopic(const Topic(id: 7, title: topicTitle, slug: 'shared'));
        await tester.pumpAndSettle();
        expect(barTitle.hitTestable(), findsNothing);
        final reader = find.byType(TopicView);
        final posts = find
            .descendant(of: reader, matching: find.byType(CustomScrollView))
            .first;
        final topicScroll = tester.widget<CustomScrollView>(posts).controller!;
        await tester.drag(posts, const Offset(0, -850));
        await tester.pumpAndSettle();
        expect(barTitle.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: _header, matching: find.text(topicTitle)),
          findsOneWidget,
        );
        await _captureChrome(tester, 'item1-topic-title-$reduced');
        final swipe = await tester.startGesture(
          tester.getCenter(
            find.byKey(const ValueKey('sheet-drag-handle')).last,
          ),
        );
        await swipe.moveBy(const Offset(0, 20));
        await swipe.moveBy(const Offset(0, 80));
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.descendant(of: _header, matching: find.text(topicTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _header, matching: find.text(pageTitle)),
          findsOneWidget,
        );
        await swipe.cancel();
        await tester.pumpAndSettle();
        await tester.tap(barTitle);
        await tester.pump();
        expect(topicScroll.offset, reduced ? 0 : greaterThan(0));
        await tester.pumpAndSettle();
        expect(topicScroll.offset, 0);
        expect(listPosition.pixels, retainedOffset);
        expect(barTitle.hitTestable(), findsNothing);
        await _tapDockTab(tester, 'panel/chat');
        shell.openChatChannel(10);
        await tester.pumpAndSettle();
        expect(barTitle.hitTestable(), findsOneWidget);
        expect(
          find
              .byKey(const ValueKey('content-header-title-action'))
              .hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _mobileTest('reader fades its header without changing topic or viewport', (
    tester,
  ) async {
    await _loadChromeCaptureFonts(tester);

    final shell = await pumpMobileShellFixture(
      tester,
      topics: const bool.fromEnvironment('captureMobileChrome')
          ? [
              const Topic(
                id: 7,
                title: 'A long community discussion',
                slug: 'shared',
              ),
              for (var id = 8; id < 30; id++)
                Topic(
                  id: id,
                  title: 'Community discussion $id',
                  slug: 'discussion-$id',
                ),
            ]
          : null,
      topic: topicPayload(
        id: 7,
        title: 'A long community discussion',
        canCreatePost: true,
        tags: const [
          TopicTag(id: 1, name: 'support'),
          TopicTag(id: 2, name: 'design'),
          TopicTag(id: 3, name: 'mobile'),
        ],
        posts: [
          for (var id = 1; id <= 50; id++)
            Post(
              id: id,
              postNumber: id,
              username: 'reader',
              createdAt: DateTime.utc(2026, 9, 1, 0, id),
              cooked:
                  '<p>Post $id discusses mobile navigation, reading and the community.</p>',
            ),
        ],
      ),
    );
    if (const bool.fromEnvironment('captureMobileChrome')) {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.lato,
          interfaceFont: ForumFont.lato,
        ),
      );
      await tester.pumpAndSettle();
    }
    Future<void> capture(String name) => _captureChrome(tester, name);

    await capture('root');
    final controls = tester.getRect(
      find.byKey(const ValueKey('topic-list-feed-row')),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('topic-card-7'))).top,
      closeTo(controls.bottom + 14, 1),
    );
    final mobileSurface = find
        .descendant(
          of: find.byKey(const ValueKey('mobile-content-panel')),
          matching: find.byType(DPageSurface),
        )
        .first;
    expect(tester.widget<DPageSurface>(mobileSurface).framed, isTrue);
    _expectPageRadius(
      tester,
      tester.widget<DPageSurface>(mobileSurface).borderRadius,
    );
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    expect(tester.widget<DPageSurface>(mobileSurface).framed, isTrue);
    expect(
      tester.widget<DPageSurface>(mobileSurface).backgroundColor,
      Colors.transparent,
    );
    final sheetSurface = find
        .descendant(
          of: find.byType(DSheetContent),
          matching: find.byType(DPageSurface),
        )
        .first;
    _expectPageRadius(
      tester,
      tester.widget<DPageSurface>(sheetSurface).borderRadius,
    );
    final reader = find.byType(TopicView);
    final element = tester.element(reader);
    final viewport = tester.getRect(reader);
    final expandedPageRadius = tester
        .widget<DPageSurface>(sheetSurface)
        .borderRadius;
    await capture('reader-full');
    final list = find
        .descendant(of: reader, matching: find.byType(CustomScrollView))
        .first;
    await tester.drag(list, const Offset(0, -850));
    if (const bool.fromEnvironment('captureMobileChrome')) {
      for (var frame = 0; frame < 24; frame++) {
        await tester.pump(const Duration(milliseconds: 33));
        await capture('fold-${frame.toString().padLeft(2, '0')}');
      }
    }
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-header-compact-layout')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
      findsOneWidget,
    );
    final controller = tester.widget<CustomScrollView>(list).controller!;
    final offset = controller.offset;
    expect(
      tester.widget<DPageSurface>(sheetSurface).borderRadius,
      expandedPageRadius,
    );
    expect(
      find
          .descendant(
            of: _header,
            matching: find.text('A long community discussion'),
          )
          .hitTestable(),
      findsOneWidget,
    );
    final foldedDock = tester.getRect(
      find.byKey(const ValueKey('mobile-dock-surface')),
    );
    final progress = tester.getRect(
      find.byKey(const ValueKey('topic-progress-button')),
    );
    expect(foldedDock.size, const Size(48, 48));
    expect(progress.height, 48);
    expect(progress.center.dy, closeTo(foldedDock.center.dy, .01));
    await capture('reader-folded');
    await tester.tap(find.byKey(const ValueKey('mobile-dock-reveal')));
    if (const bool.fromEnvironment('captureMobileChrome')) {
      for (var frame = 0; frame < 24; frame++) {
        await tester.pump(const Duration(milliseconds: 33));
        await capture('unfold-${frame.toString().padLeft(2, '0')}');
      }
    }
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-header-compact-layout')),
      findsNothing,
    );
    expect(controller.offset, offset);
    expect(tester.getRect(reader), viewport);
    expect(tester.element(reader), same(element));
    expect(shell.currentContent?.topicId, 7);
    expect(
      find.byKey(const ValueKey('topic-more-actions')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mobile-page-title')).hitTestable(),
      findsOneWidget,
    );
    await capture('reader-compact');
    await tester.tap(find.byKey(const ValueKey('topic-more-actions')));
    await tester.pumpAndSettle();
    final menuSheet = find
        .ancestor(
          of: find.byType(DDropdownMenuContent),
          matching: find.byType(DSheetContent),
        )
        .first;
    expect(
      tester.widget<DSheetContent>(menuSheet).variant,
      DSheetVariant.adaptiveMenu,
    );
    final menuBounds = tester.getRect(menuSheet);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(menuBounds.left, 0);
    expect(menuBounds.right, screen.width);
    expect(menuBounds.top, greaterThan(screen.height / 2));
    expect(menuBounds.bottom, screen.height);
    expect(
      find.descendant(of: menuSheet, matching: find.byType(DSheetTitle)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('topic-close-reader')), findsNothing);
    expect(find.text('Share topic').hitTestable(), findsOneWidget);
    expect(find.text('Mark unread').hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic-header-taxonomy')).hitTestable(),
      findsNothing,
    );
    expect(controller.offset, offset);
    expect(shell.currentContent?.topicId, 7);
    await capture('reader-compact-menu-sheet');
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(controller.offset, offset);
    await tester.tap(find.byKey(const ValueKey('topic-more-actions')));
    await tester.pumpAndSettle();
    final menuHandle = find.descendant(
      of: menuSheet,
      matching: find.byKey(const ValueKey('sheet-drag-handle')),
    );
    expect(tester.getSize(menuHandle), const Size(36, 5));
    await tester.drag(menuHandle, const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(controller.offset, offset);
    expect(shell.currentContent?.topicId, 7);
    // Dismissal restores focus to More. Leave the header before restoring the
    // full layout, so a keyboard user's focused control is not replaced.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-header-compact-layout')),
      findsNothing,
    );
    expect(tester.getRect(reader), viewport);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'persistent header and independent buttons surround the content',
    (tester) async {
      await pumpMobileShellFixture(tester, size: phone, events: true);
      final panel = find.byKey(const ValueKey('mobile-content-panel'));
      expect(
        tester.getRect(_header).bottom,
        lessThanOrEqualTo(tester.getRect(panel).top),
      );
      expect(find.descendant(of: panel, matching: _header), findsNothing);
      expect(find.byType(InstanceRail), findsNothing);
      expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
      double right = -1;
      for (final tab in ['topics', 'panel/chat', 'notifications']) {
        final button = find.byKey(ValueKey('mobile-mode-$tab'));
        final rect = tester.getRect(button);
        expect(rect.left, greaterThanOrEqualTo(right));
        expect(rect.right, lessThanOrEqualTo(phone.width));
        right = rect.right;
        expect(
          find.descendant(of: button, matching: find.byType(DButton)),
          findsOneWidget,
        );
        expect(tester.widget<DMobileDockItem>(button).label, isNotEmpty);
        final icon = find.descendant(of: button, matching: find.byType(DIcon));
        const iconHeight = 22.36;
        expect(tester.getSize(icon).height, closeTo(iconHeight, .01));
        final glyph = find.descendant(
          of: icon,
          matching: find.byType(TintedIconGlyph),
        );
        expect(tester.getSize(glyph).height, closeTo(iconHeight, .01));
      }
      // Closed, the bar names no place; each is its glyph, named to a reader.
      expect(_dockLabels(tester), containsAll(['Topics', 'Chat']));
      expect(
        find.descendant(of: _bar, matching: find.text('Chat')),
        findsNothing,
      );
      expect(find.text('More'), findsNothing);
      expect(
        find.descendant(of: _bar, matching: find.byType(DTabList<String>)),
        findsNothing,
      );
      for (final key in [
        const ValueKey('forum-identity-logo'),
        const ValueKey('mobile-search-button'),
      ]) {
        expect(
          find.descendant(of: _header, matching: find.byKey(key)),
          findsOneWidget,
        );
      }
      // The bell is a desktop's: a phone's notifications are a place in the
      // bar, fixed before the action.
      expect(
        find.descendant(
          of: _header,
          matching: find.byKey(UserMenuButton.bellKey),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: _bar, matching: _notifications),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _header,
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon.name == 'bars',
          ),
        ),
        findsNothing,
      );
      final identity = tester.getRect(
        find.byKey(const ValueKey('forum-identity-logo')),
      );
      final home = tester.getRect(
        find.byKey(const ValueKey('mobile-forum-picker')),
      );
      final search = tester.getRect(
        find.byKey(const ValueKey('mobile-search-button')),
      );
      expect(home.left, tester.getRect(_header).left + 14);
      expect(identity.center, home.center);
      // Nothing follows Search: it ends at the header's 14-point end inset.
      expect(search.right, tester.getRect(_header).right - 14);
      expect(find.byKey(UserMenuButton.avatarKey), findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('forum-identity-logo'))),
        const Size.square(32),
      );
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('the dock menu opens as an adaptive sheet and keeps the feed', (
    tester,
  ) async {
    await prepareNativeUiEvidence(tester);
    await _loadChromeCaptureFonts(tester);
    final shell = await pumpMobileShellFixture(
      tester,
      events: true,
      board: boardFixtureJson(),
      user: const DiscourseUser(
        id: 7,
        username: 'reader',
        staff: true,
        displaySidebarTags: true,
        sidebarTags: [SidebarTag(id: 1, name: 'feature', slug: 'feature')],
      ),
      sidebarCategories: const [
        TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '0088cc',
        ),
      ],
    );
    final menu = find.byKey(const ValueKey('mobile-dock-menu'));
    final topics = find.byKey(const ValueKey('mobile-mode-topics'));
    final feed = shell.currentContent;
    expect(tester.getCenter(menu).dx, lessThan(tester.getCenter(topics).dx));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('mobile-dock-menu-sheet'));
    expect(sheet, findsOneWidget);
    Finder row(String label) =>
        find.descendant(of: sheet, matching: find.text(label));
    expect(
      find.descendant(of: sheet, matching: find.byType(DSidebar)),
      findsNothing,
    );
    for (final label in [
      'Chat',
      'Shortcuts',
      'Drafts',
      'Handbook',
      'Boards',
      'Admin',
    ]) {
      expect(row(label), findsNothing);
    }
    void expectOrder(List<String> labels) {
      final positions = labels
          .map((label) => tester.getTopLeft(row(label)).dy)
          .toList();
      expect(positions, orderedEquals(positions.toList()..sort()));
    }

    expectOrder([
      'Topics',
      'Messages',
      'Users',
      'Events',
      'More',
      'Categories',
      'Support',
    ]);
    await _captureChrome(tester, 'forum-menu');
    final restingTop = tester.getTopLeft(sheet).dy;
    expect(restingTop, greaterThan(200));
    await tester.dragFrom(
      tester.getCenter(
        find.descendant(
          of: sheet,
          matching: find.byKey(const ValueKey('sheet-drag-handle')),
        ),
      ),
      const Offset(0, -350),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(sheet).dy, lessThan(restingTop));
    expectOrder(['Support', 'All categories', 'Tags', 'feature', 'All tags']);
    await tester.tap(row('More'));
    await tester.pumpAndSettle();
    await _captureChrome(tester, 'forum-more');
    expectOrder([
      'Events',
      'Groups',
      'Badges',
      'Bookmarks',
      'Boards',
      'Settings',
      'Preferences',
      'Dashboard',
      'Less',
    ]);
    await tester.tap(row('Less'));
    await tester.pumpAndSettle();
    expect(row('More'), findsOneWidget);
    expect(row('Settings'), findsNothing);
    await tester.tap(row('Edit').first);
    await tester.pumpAndSettle();
    expect(find.text('Edit your categories'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    await tester.tap(row('Categories'));
    await tester.pumpAndSettle();
    expect(row('Support'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(shell.currentContent, same(feed));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the dock menu always shows forum places from Chat', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    final menu = find.byKey(const ValueKey('mobile-dock-menu'));
    final sheet = find.byKey(const ValueKey('mobile-dock-menu-sheet'));
    Finder row(String label) =>
        find.descendant(of: sheet, matching: find.text(label));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(row('Events'), findsNothing);
    expect(row('Shortcuts'), findsNothing);
    await tester.tap(row('More'));
    await tester.pumpAndSettle();
    expect(row('Dashboard'), findsNothing);
    expect(row('Boards'), findsNothing);
    await tester.tap(row('Groups'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(shell.mobileNavigation.tab, const MobileTab.destination('groups'));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(row('Groups'), findsOneWidget);
    expect(row('More'), findsOneWidget);
    expect(row('Less'), findsNothing);
    await tester.tap(row('Topics'));
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(sheet, findsNothing);
  });

  _mobileTest(
    'ordinary chat activity uses a dot on the glyph\'s corner within one tap '
    'target',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester, chatUnreadCount: 32);
      final button = find.byKey(const ValueKey('mobile-mode-panel/chat'));
      final badge = find.byKey(const ValueKey('chat-mobile-unread-badge'));
      void expectPosition() {
        final buttonRect = tester.getRect(button);
        final badgeRect = tester.getRect(badge);
        // Closed, the bar names no place: the dot rides the glyph's corner.
        expect(
          find.descendant(of: button, matching: find.text('Chat')),
          findsNothing,
        );
        expect(badgeRect.top, buttonRect.top + 6);
        expect(badgeRect.left, closeTo(buttonRect.center.dx + 6, .01));
        expect(badgeRect.right, lessThanOrEqualTo(buttonRect.right));
      }

      expectPosition();
      expect(tester.widget(badge), isA<DNotificationDot>());
      expect(find.text('32'), findsNothing);
      await tester.tapAt(tester.getCenter(badge));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.tab, const MobileTab.panel('chat'));
      expectPosition();
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'whole dock destination selects and clears without changing bounds',
    (tester) async {
      await pumpMobileShellFixture(tester);
      final button = find.byKey(const ValueKey('mobile-mode-panel/chat'));
      final bounds = tester.getRect(button);
      expect(tester.widget<DMobileDockItem>(button).selected, isFalse);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.widget<DMobileDockItem>(button).selected, isTrue);
      expect(tester.getRect(button), bounds);
      expect(tester.getSize(button).height, closeTo(52.36, .01));

      await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
      await tester.pumpAndSettle();
      expect(tester.widget<DMobileDockItem>(button).selected, isFalse);
      expect(tester.getRect(button), bounds);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('the current place is marked on the bar\'s top edge', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester);
    final surface = find.byKey(const ValueKey('mobile-dock-surface'));
    List<Rect> marks() => [
      for (final element
          in find
              .descendant(
                of: _bar,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is AnimatedContainer &&
                      widget.key is ValueKey<String> &&
                      (widget.key! as ValueKey<String>).value.startsWith(
                        'mobile-dock-mark-',
                      ),
                ),
              )
              .evaluate())
        tester.getRect(find.byElementPredicate((e) => e == element)),
    ].where((rect) => rect.width > 0).toList();
    void expectMarkOver(String tab) {
      final shown = marks();
      expect(shown, hasLength(1), reason: tab);
      expect(shown.single.width, closeTo(28, .01), reason: tab);
      expect(shown.single.height, closeTo(4, .01), reason: tab);
      expect(
        shown.single.top,
        closeTo(tester.getRect(surface).top, .01),
        reason: tab,
      );
      expect(
        shown.single.center.dx,
        closeTo(
          tester.getCenter(find.byKey(ValueKey('mobile-mode-$tab'))).dx,
          .01,
        ),
        reason: tab,
      );
    }

    expectMarkOver('topics');
    await _tapDockTab(tester, 'panel/chat');
    expectMarkOver('panel/chat');
    await _tapDockTab(tester, 'users');
    expectMarkOver('users');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('sidebar covers the header and switches forum appearance', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(tester);
    await shell.forumSettings.setThemeMode(_site, AppThemeMode.light);
    await tester.pumpAndSettle();
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('mobile-navigation-panel'));
    expect(tester.getTopLeft(panel), const Offset(68, 50));
    expect(_header, findsNothing);
    expect(find.byKey(UserMenuButton.bellKey), findsNothing);
    expect(find.byKey(const ValueKey('styleguide-rail-button')), findsNothing);
    expect(sidebarDestination('New Topic'), findsNothing);
    final toggle = find.byKey(const ValueKey('theme-mode-rail-button'));
    expect(
      tester.getSize(find.descendant(of: toggle, matching: find.byType(DIcon))),
      const Size.square(18),
    );
    expect(tester.widget<DButton>(toggle).tooltip, 'Switch to dark');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(shell.forumSettings.themeModeFor(_site), AppThemeMode.dark);
    expect(tester.widget<DButton>(toggle).tooltip, 'Switch to light');
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(shell.forumSettings.themeModeFor(_site), AppThemeMode.light);
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    expect(_header, findsOneWidget);
    expect(_notifications, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
    _mobileTest('mobile sidebar mockup parity ${mode.name} flat', (
      tester,
    ) async {
      if (const bool.fromEnvironment('captureMobileSidebar')) {
        await tester.runAsync(() async {
          final manifest =
              jsonDecode(await rootBundle.loadString('FontManifest.json'))
                  as List;
          for (final entry in manifest.cast<Map<String, dynamic>>()) {
            final loader = FontLoader(entry['family'] as String);
            for (final face
                in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
              loader.addFont(rootBundle.load(face['asset'] as String));
            }
            await loader.load();
          }
        });
      }
      final shell = await pumpMobileShellFixture(tester, voice: true);
      await shell.forumSettings.setThemeMode(_site, mode);
      await shell.forumSettings.setThemes(
        _site,
        ForumThemePreferences.preset('dracula'),
      );
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: const bool.fromEnvironment('captureMobileSidebar')
              ? ForumFont.lato
              : null,
          interfaceFont: const bool.fromEnvironment('captureMobileSidebar')
              ? ForumFont.lato
              : null,
        ),
      );
      await tester.pumpAndSettle();
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      final route = shell.currentContent;
      final tab = shell.mobileNavigation.tab;
      final switcher = find.byKey(const ValueKey('sidebar-panel-tabs'));
      final list = find.descendant(
        of: switcher,
        matching: find.byType(DTabList<String>),
      );
      expect(tester.widget<DTabList<String>>(list).expandSelected, isTrue);
      final panel = tester.getRect(
        find.byKey(const ValueKey('mobile-navigation-panel')),
      );
      final frame = find
          .descendant(
            of: find.byKey(const ValueKey('mobile-navigation-panel')),
            matching: find.byType(DPageSurface),
          )
          .first;
      expect(
        (tester.widget<DPageSurface>(frame).borderRadius! as BorderRadius)
            .topLeft,
        const Radius.circular(18),
      );
      expect(tester.widget<DPageSurface>(frame).border, isFalse);
      expect(tester.getRect(list).left, panel.left + 8);
      expect(tester.getRect(list).right, panel.right - 8);
      expect(tester.getRect(list).top, greaterThan(panel.center.dy));
      expect(find.text('Watercooler'), findsNothing);

      Future<void> capture(String state) async {
        if (!const bool.fromEnvironment('captureMobileSidebar')) return;
        await tester.runAsync(() async {
          final builder = ui.SceneBuilder();
          tester.binding.renderViews.first.debugLayer!.addToScene(builder);
          final scene = builder.build();
          final image = await scene.toImage(390, 844);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final platform = Theme.of(tester.element(switcher)).platform.name;
          await File(
            '/private/tmp/mobile-sidebar-$platform-${mode.name}-flat-$state.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
          scene.dispose();
        });
      }

      await capture('forum');
      await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-chat')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-inbox-sort-filter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('chat-inbox-channel-9')),
        findsOneWidget,
      );
      expect(find.text('Voice rooms'), findsOneWidget);
      expect(find.text('Watercooler'), findsOneWidget);
      expect(find.byType(ChatMobileSidebar), findsNothing);
      // A phone has no directory destinations; the list's own row is the
      // one way to the threads.
      for (final label in ['Chats', 'Channels']) {
        expect(sidebarDestination(label), findsNothing);
      }
      expect(
        find.byKey(const ValueKey('chat-inbox-threads-card')),
        findsOneWidget,
      );
      expect(shell.currentContent, same(route));
      expect(shell.mobileNavigation.tab, tab);
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      await capture('chat');
      await tester.tap(
        find.byKey(const ValueKey('sidebar-panel-switch-shortcuts')),
      );
      await tester.pumpAndSettle();
      expect(sidebarDestination('Handbook'), findsOneWidget);
      expect(find.text('Watercooler'), findsNothing);
      expect(find.byKey(const ValueKey('chat-inbox-channel-9')), findsNothing);
      await capture('shortcuts');
      await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-main')));
      await tester.pumpAndSettle();
      expect(find.text('Categories'), findsOneWidget);
      expect(sidebarDestination('Handbook'), findsNothing);
      expect(shell.currentContent, same(route));
      expect(tester.takeException(), isNull);
    });
  }

  for (final conversation in ['direct message', 'thread']) {
    _mobileTest('opening navigation from a $conversation selects Chat', (
      tester,
    ) async {
      final direct = conversation == 'direct message';
      final channel = ChatChannel(
        id: 10,
        title: 'Support',
        kind: direct ? ChatChannelKind.directMessage : ChatChannelKind.category,
        membership: const ChatMembership(following: true),
        threadingEnabled: true,
      );
      final shell = await pumpMobileShellFixture(
        tester,
        conversations: ChatChannels(
          public: [if (!direct) channel],
          direct: [if (direct) channel],
        ),
        chatThread: conversation == 'thread'
            ? const ChatThread(
                id: 3,
                channelId: 10,
                title: 'Support thread',
                status: 'open',
                replyCount: 0,
              )
            : null,
      );
      final tabs = find.byKey(const ValueKey('sidebar-panel-tabs'));
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(tester.widget<DTabs<String>>(tabs).value, 'forum');
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();

      if (conversation == 'thread') {
        shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
      } else {
        shell.openChatChannel(10);
      }
      await tester.pumpAndSettle();
      final route = shell.currentContent;
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(tester.widget<DTabs<String>>(tabs).value, 'chat');
      expect(
        find.byKey(const ValueKey('chat-inbox-channel-10')),
        findsOneWidget,
      );
      expect(shell.currentContent, route);

      await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-main')));
      await tester.pumpAndSettle();
      expect(tester.widget<DTabs<String>>(tabs).value, 'forum');
      expect(shell.currentContent, route);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(tester.widget<DTabs<String>>(tabs).value, 'chat');
      expect(shell.currentContent, route);
      expect(tester.takeException(), isNull);
    });
  }

  _mobileTest('mobile sidebar hides unavailable Chat and opens conversations', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, chat: false);
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('sidebar-panel-switch-chat')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('sidebar-panel-switch-main')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sidebar-panel-switch-shortcuts')),
      findsOneWidget,
    );
    // Replace the account fixture, then open Chat from the navigation switch.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final shell = await pumpMobileShellFixture(tester);
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-chat')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-inbox-channel-10')));
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.currentContent?.id, 'chat-c-10');
    expect(find.byType(InstanceRail), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'navigation page exposes forum identity, destinations and custom Shortcuts',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(find.byType(InstanceRail), findsOneWidget);
      expect(find.byType(DSheetContent), findsNothing);
      expect(_bar, findsNothing);
      expect(_header, findsNothing);
      expect(find.byKey(const ValueKey('mobile-content-panel')), findsNothing);
      expect(find.text('Forum'), findsOneWidget);
      expect(find.text('Shortcuts'), findsOneWidget);
      final sidebar = find.descendant(
        of: find.byKey(const ValueKey('mobile-navigation-page')),
        matching: find.byType(DSidebar),
      );
      expect(
        tester.widget<DSidebar>(sidebar).backgroundColor,
        Colors.transparent,
      );
      expect(
        find.descendant(
          of: sidebar,
          matching: find.byType(ForumIdentityHeader),
        ),
        findsOneWidget,
      );
      for (final label in ['Topics', 'Messages', 'Users']) {
        expect(sidebarDestination(label), findsOneWidget);
      }
      expect(sidebarDestination('Handbook'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('mobile-navigation-page')),
          matching: find.text('Categories'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('sidebar-panel-switch-shortcuts')),
      );
      await tester.pumpAndSettle();
      expect(sidebarDestination('Handbook'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('mobile-navigation-page')),
          matching: find.text('Categories'),
        ),
        findsNothing,
      );
      await tester.tap(sidebarDestination('Handbook'));
      await tester.pumpAndSettle();
      expect(find.byType(InstanceRail), findsNothing);
      expect(shell.currentContent?.topicId, 7);
      expect(_bar, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('navigation pushes the content and restores the same page', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final page = find.byType(MainContent, skipOffstage: false);
    final originalPage = tester.element(page);
    final visit = shell.mobileNavigation.entryId;
    final header = tester.getRect(_header);
    final content = tester.getRect(
      find.byKey(const ValueKey('mobile-content-panel')),
    );

    for (final open in [true, false]) {
      await _toggleNavigation(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final incoming = tester.widget<Transform>(
        find.byKey(
          ValueKey(
            open ? 'history-live-navigation-frame' : 'history-navigation-frame',
          ),
        ),
      );
      final outgoing = tester.widget<Transform>(
        find.byKey(const ValueKey('history-outgoing-navigation')),
      );
      final direction = open ? -1 : 1;
      expect(incoming.transform.getTranslation().x * direction, greaterThan(0));
      expect(outgoing.transform.getTranslation().x * direction, lessThan(0));
      expect(_header, findsOneWidget);
      expect(tester.getRect(_header).left, header.left);
      expect(tester.getRect(_header).top, lessThan(header.top));
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('mobile-header-opacity')),
            )
            .opacity,
        inExclusiveRange(0, 1),
      );
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(visit));
      expect(tester.element(page), same(originalPage));
      expect(shell.mobileNavigation.sidebarOpen, open);
      expect(_bar, open ? findsNothing : findsOneWidget);
      expect(find.byType(MainContent), open ? findsNothing : findsOneWidget);
      if (open) {
        final navigation = tester.getRect(
          find.byKey(const ValueKey('mobile-navigation-page')),
        );
        expect(navigation.left, content.left);
        expect(navigation.right, content.right);
        expect(navigation.top, header.top);
        expect(navigation.bottom, content.bottom);
      }
    }
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.mobileNavigation.entryId, same(visit));
    expect(tester.element(page), same(originalPage));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('system Back closes navigation before leaving the topic', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    final visit = shell.mobileNavigation.entryId;
    expect(shell.currentContent?.topicId, 7);
    expect(shell.canPopContent, isTrue);
    await tester.dragFrom(const Offset(12, 35), const Offset(180, 0));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.mobileNavigation.entryId, same(visit));
    expect(shell.currentContent?.topicId, 7);
    expect(_bar, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('an open topic subscribes to its live channels until left', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final tracker = FakeSiteTracker.built.singleWhere(
      (tracker) => tracker.siteUrl == _site,
    );
    expect(shell.desktopPanelsEnabled, isFalse);
    expect(tracker.watchedTopic, isNull);

    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();

    expect(shell.currentContent?.topicId, 7);
    expect(tracker.watchedTopic, 7);
    expect(tracker.watchedChannels, contains('/topic/7'));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(tracker.watchedTopic, isNull);
    expect(tracker.watchedChannels, isEmpty);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('mobile sheets keep one pixel above the keyboard', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await pumpMobileShellFixture(tester);
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    final page = find.byKey(const ValueKey('mobile-navigation-page'));
    expect(tester.getRect(page).bottom, phone.height - 280 - 1);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.getRect(page).bottom, phone.height);
    expect(tester.takeException(), isNull);
  });

  for (final (bottom, keyboard) in [(34.0, 0.0), (0.0, 280.0)]) {
    _mobileTest(
      'navigation panel consumes bottom safe area once ($bottom, $keyboard)',
      (tester) async {
        tester.view.padding = FakeViewPadding(top: 44, bottom: bottom);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        final shell = await pumpMobileShellFixture(tester);
        await _toggleNavigation(tester);
        await tester.pumpAndSettle();
        final page = tester.getRect(
          find.byKey(const ValueKey('mobile-navigation-page')),
        );
        final panel = tester.getRect(
          find.byKey(const ValueKey('mobile-navigation-panel')),
        );
        final frame = find
            .descendant(
              of: find.byKey(const ValueKey('mobile-navigation-panel')),
              matching: find.byType(DPageSurface),
            )
            .first;
        // Both drawer columns end above the account card, which clears the
        // home indicator by the same lift as a sheet at its end.
        final android =
            Theme.of(tester.element(frame)).platform == TargetPlatform.android;
        final lift = android ? 6.0 : 6 + bottom / 2;
        expect(
          tester.widget<DPageSurface>(frame).borderRadius,
          const BorderRadius.vertical(
            top: Radius.circular(18),
            bottom: Radius.circular(26),
          ),
        );
        expect(tester.widget<DPageSurface>(frame).border, isFalse);
        final account = tester.getRect(
          find.byKey(const ValueKey('user-profile-card')),
        );
        expect(page.bottom - account.bottom, lift);
        expect(account.top - panel.bottom, 6);
        expect(
          page.bottom,
          phone.height -
              keyboard -
              (keyboard > 0 ? 1 : 0) -
              (android ? bottom : 0),
        );
        expect(panel.top - page.top, 6);
        final rail = tester.getRect(find.byType(InstanceRail));
        expect(rail.bottom, panel.bottom);
        final railColumn = tester.getRect(
          find
              .descendant(
                of: find.byType(InstanceRail),
                matching: find.byType(Column),
              )
              .first,
        );
        expect(rail.bottom, railColumn.bottom);
        expect(panel.left, rail.right);
        expect(page.right - panel.right, 6);
        expect(_header, findsNothing);
        expect(page.top, 44);
        expect(panel.top, 50);
        await _toggleNavigation(tester);
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.sidebarOpen, isFalse);
        await _toggleNavigation(tester);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byKey(const ValueKey('mobile-navigation-panel'))),
          panel,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _mobileTest('navigation uses the full viewport with large text', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, size: const Size(320, 844));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final width in [320.0, 600.0]) {
      tester.view.physicalSize = Size(width, 844);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      final panel = tester.getRect(
        find.byKey(const ValueKey('mobile-content-panel')),
      );
      final content = tester.getRect(find.byType(MainContent));
      expect(panel.left, 0);
      expect(panel.right, width);
      expect(panel.width, width);
      expect(content.left, greaterThanOrEqualTo(0));
      expect(content.right, lessThanOrEqualTo(width));
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      final navigation = tester.getRect(
        find.byKey(const ValueKey('mobile-navigation-page')),
      );
      expect(navigation.left, 0);
      expect(navigation.width, width);
      final rail = tester.getRect(find.byType(InstanceRail));
      expect(rail.left, 0);
      expect(rail.width, 68);
      expect(_header, findsNothing);
      expect(navigation.top, 0);
      final navigationPanel = tester.getRect(
        find.byKey(const ValueKey('mobile-navigation-panel')),
      );
      expect(navigationPanel.left, rail.right);
      expect(navigationPanel.right, width - 6);
      expect(navigationPanel.top, navigation.top + 6);
      final account = tester.getRect(
        find.byKey(const ValueKey('user-profile-card')),
      );
      expect(navigationPanel.bottom, account.top - 6);
      expect(account.bottom, navigation.bottom - 6);
      final addButton = tester.getRect(
        find.byKey(const ValueKey('add-instance-rail-button')),
      );
      expect(addButton.left, greaterThanOrEqualTo(rail.left));
      expect(addButton.right, lessThanOrEqualTo(rail.right));
      expect(_bar, findsNothing);
      expect(find.text('Shortcuts'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _toggleNavigation(tester);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      _expectPage();
    }
  });

  _mobileTest('Forum destinations leave Chat for their own place', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    // The drawer opens on the foreground's side; the forum is one switch
    // away at its foot.
    final sides = find.byKey(const ValueKey('sidebar-panel-tabs'));
    expect(tester.widget<DTabs<String>>(sides).value, 'chat');
    expect(sidebarDestination('All categories'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-main')));
    await tester.pumpAndSettle();
    expect(tester.widget<DTabs<String>>(sides).value, 'forum');
    await tester.ensureVisible(sidebarDestination('All categories'));
    await tester.pumpAndSettle();
    await tester.tap(sidebarDestination('All categories'));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'all-categories');
    // A forum page leaves Chat for its own place, the one the dock's
    // Categories item selects.
    expect(
      shell.mobileNavigation.tab,
      const MobileTab.destination('all-categories'),
    );
    expect(shell.canPopContent, isFalse);
    expect(find.byType(InstanceRail), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('contextual actions follow the active tab and open composers', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final topic = find.byKey(const ValueKey('mobile-new-topic'));
    expect(topic, findsOneWidget);
    expect(
      tester
          .widget<DIcon>(
            find.descendant(of: topic, matching: find.byType(DIcon)),
          )
          .icon,
      DIcons.penToSquare,
    );
    expect(tester.getRect(topic).right, lessThan(tester.getRect(_bar).right));
    expect(tester.getCenter(topic).dy, tester.getCenter(_bar).dy);
    expect(tester.widget<DButton>(topic).tooltip, 'New topic');
    await tester.tap(topic);
    await tester.pumpAndSettle();
    expect(shell.visibleComposer, isNotNull);
    shell.closeComposer();
    await tester.pumpAndSettle();
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    expect(topic, findsNothing);
    await _tapDockTab(tester, 'messages');
    final message = find.byKey(const ValueKey('new-message-button'));
    expect(message, findsOneWidget);
    expect(
      tester
          .widget<DIcon>(
            find.descendant(of: message, matching: find.byType(DIcon)),
          )
          .icon
          .name,
      'envelope-circle-plus',
    );
    await tester.tap(message);
    await tester.pumpAndSettle();
    expect(shell.visibleComposer, isNotNull);
    expect(shell.visibleComposer!.target.isPrivateMessage, isTrue);
    expect(shell.visibleComposer!.target.targetRecipients, '');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('rapid root switches keep each incoming action and its target', (
    tester,
  ) async {
    // Keep destinations visible while inspecting each transition frame.
    await pumpMobileShellFixture(tester, size: const Size(700, 844));

    await _tapDockTab(tester, 'panel/chat');
    for (final (tab, key) in [
      ('messages', 'new-message-button'),
      ('panel/chat', 'mobile-panel-action'),
      ('topics', 'mobile-new-topic'),
      ('panel/chat', 'mobile-panel-action'),
      ('messages', 'new-message-button'),
    ]) {
      await _tapDockTab(tester, tab, settle: false);
      await tester.pump();
      final actions = find.byKey(ValueKey(key));
      expect(actions, findsAtLeastNWidgets(1));

      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Switch roots again before the incoming action has fully settled.
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-message-button')));
    await tester.pumpAndSettle();
    final shell = ShellScope.read(tester.element(find.byType(MobileForumRoot)));
    expect(shell.visibleComposer!.target.isPrivateMessage, isTrue);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('minimized composer and dock consume the bottom safe area once', (
    tester,
  ) async {
    await pumpMobileShellFixture(
      tester,
      topics: [
        for (var id = 7; id < 30; id++)
          Topic(id: id, title: 'Discussion $id', slug: 'discussion-$id'),
      ],
    );
    final bottom = 34.0 * tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(bottom: bottom);
    tester.view.viewPadding = FakeViewPadding(bottom: bottom);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpAndSettle();
    final listElement = tester.element(find.byType(TopicListView));
    final android = Theme.of(listElement).platform == TargetPlatform.android;
    final usableBottom = phone.height - (android ? 34 : 0);
    expect(
      tester.getRect(find.byType(TopicListView)).bottom,
      closeTo(usableBottom, .01),
    );
    await tester.tap(find.byKey(const ValueKey('mobile-new-topic')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('composer-topic-title')),
      'Keep this draft above the dock',
    );
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    final restore = find.byKey(const ValueKey('composer-restore'));
    expect(restore.hitTestable(), findsOneWidget);
    final dock = tester.getRect(
      find.byKey(const ValueKey('mobile-dock-surface')),
    );
    expect(dock.bottom, closeTo(usableBottom - (android ? 6 : 0), .01));
    expect(dock.left, android ? 6 : 0);
    expect(dock.right, phone.width - (android ? 6 : 0));
    expect(tester.getRect(restore).bottom, closeTo(dock.top - 8, .01));
    expect(tester.getRect(restore).left, closeTo(6, .01));
    expect(tester.getRect(restore).right, closeTo(phone.width - 6, .01));
    final pill = tester.widget<DButton>(restore);
    expect(pill.variant, DButtonVariant.resume);
    expect(
      buttonSurface(tester, of: restore).color,
      DTokens.of(tester.element(restore)).wellFill,
    );
    expect(
      tester.getRect(find.byType(TopicListView)).bottom,
      closeTo(usableBottom, .01),
    );
    expect(tester.element(find.byType(TopicListView)), same(listElement));
    final list = find
        .descendant(
          of: find.byType(TopicListView),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(tester.getRect(list).bottom, closeTo(usableBottom, .01));
    await tester.drag(list, const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('topic-card-29'))).bottom,
      lessThanOrEqualTo(tester.getRect(restore).top),
    );
    expect(
      find.byKey(const ValueKey('topic-card-29')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'a parked draft keeps out of a chat, whose composer stands there',
    (tester) async {
      await pumpMobileShellFixture(tester);
      await tester.tap(find.byKey(const ValueKey('mobile-new-topic')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('composer-topic-title')),
        'Parked while chatting',
      );
      await tester.dragFrom(
        tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      final restore = find.byKey(const ValueKey('composer-restore'));
      expect(restore.hitTestable(), findsOneWidget);
      await _tapDockTab(tester, 'panel/chat');
      await _selectChatOrder(tester, 'Newest');
      expect(restore.hitTestable(), findsOneWidget);
      await tester.tap(find.text('sam').first);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-composer-send')).hitTestable(),
        findsOneWidget,
      );
      expect(restore.hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('composer-restore'), skipOffstage: false),
        findsOneWidget,
        reason: 'the parked editor is kept while it is out of the way',
      );
      await _tapDockTab(tester, 'topics');
      expect(restore.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('every dock action takes the send button colours', (
    tester,
  ) async {
    await pumpMobileShellFixture(
      tester,
      topic: topicPayload(id: 7, canCreatePost: true),
    );
    final primary = DTokens.of(tester.element(_bar)).buttonTheme.primary;
    void expectTinted(String key) {
      final button = tester.widget<DButton>(find.byKey(ValueKey(key)));
      expect(
        (button.foregroundColor, button.backgroundColor),
        (primary.foreground, primary.background),
        reason: key,
      );
    }

    expectTinted('mobile-new-topic');
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    expectTinted('mobile-topic-reply');
    await _tapDockTab(tester, 'panel/chat');
    expectTinted('mobile-panel-action');
    await _tapDockTab(tester, 'messages');
    expectTinted('new-message-button');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('leaving a topic replaces Reply with the Chat creation action', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      topic: topicPayload(id: 7, canCreatePost: true),
    );
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-topic-reply')), findsOneWidget);

    await _tapDockTab(tester, 'panel/chat');
    // Panel roots keep the shared content route parked behind the panel.
    expect(shell.currentContent, isNull);
    expect(shell.activeTab?.currentContent.isTopic, isTrue);
    expect(shell.mobileNavigation.atRoot, isTrue);
    expect(find.byKey(const ValueKey('mobile-topic-reply')), findsNothing);
    final action = find.byKey(const ValueKey('mobile-panel-action'));
    expect(action, findsOneWidget);
    expect(
      tester
          .widget<DIcon>(
            find.descendant(of: action, matching: find.byType(DIcon)),
          )
          .icon,
      DIcons.plus,
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-new-direct-message-sheet')),
      findsOneWidget,
    );
    expect(shell.visibleComposer, isNull);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'matching compose glyphs stay still and changed glyphs transition',
    (tester) async {
      final shell = await pumpMobileShellFixture(
        tester,
        size: const Size(700, 844),
      );
      final scales = find.descendant(
        of: find.byType(DActionTransition),
        matching: find.byType(ScaleTransition),
      );
      final originalTransition = tester.element(scales);
      for (final (tab, key) in [
        ('messages', 'new-message-button'),
        ('topics', 'mobile-new-topic'),
        ('messages', 'new-message-button'),
        ('topics', 'mobile-new-topic'),
      ]) {
        await _tapDockTab(tester, tab, settle: false);
        await tester.pump();
        expect(scales, findsOneWidget, reason: tab);
        final animation = tester.widget<ScaleTransition>(scales).scale;
        expect(tester.element(scales), same(originalTransition), reason: tab);
        expect(animation.value, 1, reason: tab);
        expect(find.byKey(ValueKey(key)), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 60));
        expect(animation.value, 1, reason: tab);
      }
      await _tapDockTab(tester, 'messages');
      await tester.tap(find.byKey(const ValueKey('new-message-button')));
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.target.isPrivateMessage, isTrue);
      shell.closeComposer();
      await tester.pumpAndSettle();
      // Chat creates a conversation with a plus, so it now has distinct artwork.
      await _tapDockTab(tester, 'panel/chat', settle: false);
      await tester.pump();
      expect(scales, findsNWidgets(2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-panel-action')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-new-direct-message-sheet')),
        findsOneWidget,
      );
      expect(shell.visibleComposer, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('the dock action is an icon-only circle even on a wide phone', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, size: const Size(800, 1000));
    final topic = find.byKey(const ValueKey('mobile-new-topic'));
    expect(
      find.descendant(of: topic, matching: find.text('New topic')),
      findsNothing,
    );
    expect(tester.widget<DButton>(topic).tooltip, 'New topic');
    expect(tester.getSize(topic).width, tester.getSize(topic).height);
    final bar = tester.getRect(_bar);
    final geometry = tester
        .widget<DMobileDock>(find.byType(DMobileDock))
        .geometry;
    final actionSlot = geometry
        .rowSlots(bar.width, places: 3, fixed: true, action: true)
        .action!;
    expect(
      tester.getCenter(topic).dx,
      closeTo(
        bar.left +
            geometry.padding.start +
            actionSlot.start +
            actionSlot.width / 2,
        .01,
      ),
    );
    await _tapDockTab(tester, 'messages', settle: false);
    await tester.pump();
    final message = find.byKey(const ValueKey('new-message-button'));
    expect(
      find.descendant(of: message, matching: find.text('New message')),
      findsNothing,
    );
    expect(tester.widget<DButton>(message).tooltip, 'New message');
    expect(tester.getSize(message).width, tester.getSize(message).height);
    await tester.pump(const Duration(milliseconds: 60));
    expect(topic, findsNothing);
    expect(
      tester
          .widget<ScaleTransition>(
            find
                .ancestor(of: message, matching: find.byType(ScaleTransition))
                .first,
          )
          .scale
          .value,
      1,
    );
    await tester.pumpAndSettle();
    expect(topic, findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'fallback creation stays reachable on Bookmarks and dock slots stay put',
    (tester) async {
      await pumpMobileShellFixture(tester);
      final topic = find.byKey(const ValueKey('mobile-new-topic'));
      final topics = find.byKey(const ValueKey('mobile-mode-topics'));
      final topicsRect = tester.getRect(topics);
      await _tapDockTab(tester, 'destination/user-bookmarks');
      expect(topic.hitTestable(), findsOneWidget);
      expect(tester.getRect(topics), topicsRect);
      await _tapDockTab(tester, 'topics');
      expect(topic.hitTestable(), findsOneWidget);
      // Replace an action before its entrance has finished.
      await _tapDockTab(tester, 'panel/chat', settle: false);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(topic, findsNothing);
      expect(find.byKey(const ValueKey('mobile-panel-action')), findsOneWidget);
      expect(tester.getRect(topics), topicsRect);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('Topics to topic and back animates the contextual action', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      topic: topicPayload(id: 7, canCreatePost: true),
    );
    final transition = find.descendant(
      of: _bar,
      matching: find.byType(DActionTransition),
    );
    final element = tester.element(transition);
    final dockRect = tester.getRect(
      find.byKey(const ValueKey('mobile-mode-topics')),
    );
    shell.openTopic(
      const Topic(id: 7, slug: 'shared', title: 'Shared topic card'),
    );
    await tester.pump();
    await tester.pump();
    final reply = find.byKey(const ValueKey('mobile-topic-reply'));
    for (var frame = 0; frame < 20 && reply.evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(reply, findsOneWidget);
    expect(tester.element(transition), same(element));
    await tester.pump(const Duration(milliseconds: 60));
    Rect paintedReply() {
      final box = tester.renderObject<RenderBox>(reply);
      return Rect.fromPoints(
        box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)),
      );
    }

    final entering = paintedReply();
    expect(
      tester
          .widget<ScaleTransition>(
            find
                .ancestor(of: reply, matching: find.byType(ScaleTransition))
                .first,
          )
          .scale
          .value,
      allOf(greaterThanOrEqualTo(0), lessThan(1)),
    );
    await tester.pumpAndSettle();
    final settled = paintedReply();
    expect(entering.width, lessThan(settled.width * .92));
    expect(entering.center.dx, closeTo(settled.center.dx, .001));
    expect(entering.center.dy, closeTo(settled.center.dy, .001));
    expect(
      tester.getRect(find.byKey(const ValueKey('mobile-mode-topics'))),
      dockRect,
    );
    expect(shell.handleBack(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(reply, findsOneWidget);
    expect(paintedReply().width, lessThan(settled.width));
    expect(paintedReply().center.dx, closeTo(settled.center.dx, .001));
    expect(paintedReply().center.dy, closeTo(settled.center.dy, .001));
    expect(
      tester
          .widget<ScaleTransition>(
            find
                .ancestor(of: reply, matching: find.byType(ScaleTransition))
                .first,
          )
          .scale
          .value,
      allOf(greaterThanOrEqualTo(0), lessThan(1)),
    );
    await tester.pumpAndSettle();
    expect(reply, findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Inbox uses the recent slot when New Topic is unavailable', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      user: _reader(canCreateTopic: false),
    );
    final inbox = find.byKey(const ValueKey('mobile-mode-messages'));
    expect(find.byType(DMobileDockAction), findsNothing);
    expect(_dockLabels(tester), ['Topics', 'Chat', 'Bookmarks']);
    expect(_notifications.hitTestable(), findsOneWidget);
    expect(inbox, findsNothing);

    await _chooseFromPanel(tester, 'Inbox');
    expect(shell.mobileNavigation.tab, MobileTab.messages);
    expect(inbox.hitTestable(), findsOneWidget);
    expect(_dockLabels(tester), ['Topics', 'Inbox']);
    expect(_panel, findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('dock slots keep their geometry across every tab', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, events: true);
    for (final width in [320.0, 390.0, 430.0]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpAndSettle();
      List<Rect> bounds() => [
        for (final item
            in find
                .descendant(of: _bar, matching: find.byType(DMobileDockItem))
                .evaluate())
          tester.getRect(find.byElementPredicate((e) => e == item)),
      ];
      final expected = bounds();
      for (final tab in [
        'destination/user-bookmarks',
        'topics',
        'panel/chat',
        'messages',
        'destination/user-bookmarks',
      ]) {
        await _tapDockTab(tester, tab);
        expect(bounds(), expected, reason: '$tab at $width');
      }
    }
    expect(tester.takeException(), isNull);
  });

  for (final swipeDismiss in [false, true]) {
    _mobileTest('feed chooser remains tappable after leaving a scrolled topic '
        '(swipe: $swipeDismiss)', (tester) async {
      final shell = await pumpMobileShellFixture(
        tester,
        topic: topicPayload(
          id: 7,
          title: 'Shared topic card',
          posts: [
            for (var id = 1; id <= 30; id++)
              Post(
                id: id,
                postNumber: id,
                username: 'reader',
                cooked:
                    '<p>Post $id discusses mobile navigation and reading.</p>',
              ),
          ],
        ),
      );
      tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pumpAndSettle();
      final posts = find
          .descendant(
            of: find.byType(TopicView),
            matching: find.byType(CustomScrollView),
          )
          .first;
      final scroll = tester.widget<CustomScrollView>(posts).controller!;
      await tester.drag(posts, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(100));
      if (swipeDismiss) {
        await tester.dragFrom(
          tester.getCenter(
            find.byKey(const ValueKey('sheet-drag-handle')).last,
          ),
          const Offset(0, 600),
        );
      } else {
        shell.handleBack();
      }
      await tester.pumpAndSettle();
      expect(find.byType(TopicView), findsNothing);

      final chooser = find.byKey(const ValueKey('topic-list-feed-menu'));
      for (final fraction in [.85, .5, .15]) {
        final rect = tester.getRect(chooser);
        await tester.tapAt(
          Offset(rect.center.dx, rect.top + rect.height * fraction),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic-list-unseen')),
          findsOneWidget,
          reason: 'tap at $fraction of the visible chooser $rect',
        );
        await tester.tap(find.byKey(const ValueKey('topic-list-latest')));
        await tester.pumpAndSettle();
      }
    });
  }

  _mobileTest('list page actions sit with the list, not in the dock', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final dock = tester.getRect(_notifications);
    final row = find.byKey(const ValueKey('topic-list-feed-row'));

    await shell.selectTopicListMode(TopicListMode.newActivity);
    await tester.pumpAndSettle();
    final dismiss = find.byKey(const ValueKey('dismiss-new-topics'));
    expect(find.descendant(of: row, matching: dismiss), findsOneWidget);
    expect(find.descendant(of: _bar, matching: dismiss), findsNothing);

    shell.openCategory(
      const TopicCategory(
        id: 42,
        name: 'Support',
        slug: 'support',
        color: '3188CC',
      ),
    );
    await tester.pumpAndSettle();
    final notifications = find.byType(CategoryNotificationLevelButton);
    expect(find.descendant(of: row, matching: notifications), findsOneWidget);
    expect(find.descendant(of: _bar, matching: notifications), findsNothing);
    expect(tester.getRect(_notifications), dock);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'Topics is titled by its feed and leaves advanced Filters to Search',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      final title = find.byKey(const ValueKey('mobile-page-title'));
      final row = find.byKey(const ValueKey('topic-list-feed-row'));
      final tags = find.byKey(const ValueKey('topic-list-tag-filter'));
      final filters = find.byWidgetPredicate(
        (widget) => widget is TopicListFilterMenu && widget.filterKey == null,
      );
      // Advanced filters live in the phone Search sheet, not beside Tags.
      void expectFiltersInSearchOnly() {
        expect(tags, findsOneWidget);
        expect(filters, findsNothing);
      }

      expect(
        find.descendant(of: title, matching: find.text('Latest topics')),
        findsOneWidget,
      );
      expectFiltersInSearchOnly();

      await shell.selectTopicListMode(TopicListMode.newActivity);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: title, matching: find.text('New topics')),
        findsOneWidget,
      );

      shell.openCategory(
        const TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '3188CC',
        ),
      );
      await tester.pumpAndSettle();
      final bell = tester.getRect(find.byType(CategoryNotificationLevelButton));
      expect(bell.right, tester.getRect(row).right);
      // A phone's view is one pill rather than a switch; the bell stands on
      // its line, level with it.
      expect(
        find.byKey(const ValueKey('topic-list-view-switch')),
        findsNothing,
      );
      expect(
        bell.top,
        tester.getRect(find.byKey(const ValueKey('topic-list-feed-menu'))).top,
      );
      expectFiltersInSearchOnly();
      expect(tester.getRect(tags).right, lessThan(bell.left));
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'creation actions adapt their labels and remain inside the dock at every width',
    (tester) async {
      await pumpMobileShellFixture(tester, events: true);
      for (final tab in ['topics', 'messages']) {
        await _tapDockTab(tester, tab);
        final action = find.byKey(
          ValueKey(tab == 'topics' ? 'mobile-new-topic' : 'new-message-button'),
        );
        for (final width in [800.0, 600.0, 390.0, 320.0]) {
          tester.view.physicalSize = Size(width, 844);
          await tester.pumpAndSettle();
          expect(tester.widget<DButton>(action).onPressed, isNotNull);
          expect(tester.getCenter(action).dy, tester.getCenter(_bar).dy);
          expect(
            tester.getRect(action).right,
            lessThan(tester.getRect(_bar).right),
          );
          expect(tester.getSize(action).height, closeTo(52.36, .01));
          expect(
            tester.getRect(action).width,
            greaterThanOrEqualTo(tester.getRect(action).height - .001),
          );
          for (final button
              in find
                  .descendant(of: _bar, matching: find.byType(DMobileDockItem))
                  .evaluate()) {
            expect(
              tester.getCenter(find.byElementPredicate((e) => e == button)).dy,
              tester.getCenter(action).dy,
            );
          }
          expect(tester.takeException(), isNull);
        }
        // At narrow widths notifications keeps its column and creation stays
        // pinned on the right, the two touching on the narrowest bar.
        expect(
          tester.getRect(_notifications).right,
          lessThanOrEqualTo(tester.getRect(action).left + .01),
        );
        expect(find.byKey(const ValueKey('mobile-mode-users')), findsNothing);
        tester.view.physicalSize = phone;
        await tester.pumpAndSettle();
      }
    },
  );

  _mobileTest(
    'dock destinations and actions stay within their own visible bounds',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        topic: topicPayload(id: 7, canCreatePost: true),
      );
      for (final width in [320.0, 390.0, 430.0]) {
        tester.view.physicalSize = Size(width, 844);
        await tester.pumpAndSettle();
        for (final (tab, key) in [
          ('topics', 'mobile-new-topic'),
          ('messages', 'new-message-button'),
          ('panel/chat', 'mobile-panel-action'),
          ('topics', 'mobile-topic-reply'),
        ]) {
          await _tapDockTab(tester, tab);
          if (key == 'mobile-topic-reply') {
            await tester.tap(find.byKey(const ValueKey('topic-card-7')));
            await tester.pumpAndSettle();
          }
          final action = find.byKey(ValueKey(key));
          final icon = find.descendant(
            of: action,
            matching: find.byType(DIcon),
          );
          final dockIcon = find.descendant(
            of: find.byKey(const ValueKey('mobile-mode-topics')),
            matching: find.byType(DIcon),
          );
          expect(tester.widget<DButton>(action).onPressed, isNotNull);
          expect(tester.getSize(action).height, closeTo(52.36, .01));
          expect(
            tester.getRect(action).width,
            greaterThanOrEqualTo(tester.getRect(action).height - .001),
          );

          const iconDifference = 0;
          expect(
            tester.getSize(icon).height,
            tester.getSize(dockIcon).height - iconDifference,
          );
          final actionLabel = tester.widget<DButton>(action).label;
          if (actionLabel is! Text) {
            expect(
              tester.getCenter(icon).dx,
              closeTo(tester.getCenter(action).dx, .5),
            );
          } else {
            final label = find.byWidget(actionLabel);
            expect(
              tester.getRect(action).contains(tester.getCenter(icon)),
              isTrue,
            );
            expect(
              tester.getRect(icon).right,
              lessThanOrEqualTo(tester.getRect(label).left),
            );
          }
          final bar = tester.getRect(_bar);
          final visibleDestinations = find.descendant(
            of: _bar,
            matching: find.byType(DMobileDockItem),
          );
          for (final item in visibleDestinations.evaluate()) {
            final rect = tester.getRect(
              find.byElementPredicate((e) => e == item),
            );
            expect(rect.left, greaterThanOrEqualTo(bar.left));
            expect(rect.right, lessThanOrEqualTo(bar.right));
            expect(rect.right, lessThanOrEqualTo(tester.getRect(action).left));
          }
          final surface = find.descendant(
            of: action,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox &&
                  widget.decoration is DButtonDecoration,
            ),
          );
          expect(tester.getRect(surface), tester.getRect(action));
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  _mobileTest('a pull grows the bar into a panel of places over the whole '
      'app', (tester) async {
    final shell = await pumpMobileShellFixture(tester);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpAndSettle();
    final content = shell.currentContent;
    final tab = shell.mobileNavigation.tab;
    final android =
        Theme.of(tester.element(_bar)).platform == TargetPlatform.android;
    final usableBottom = phone.height - (android ? 34 : 0);
    final rest = tester.getRect(_bar);
    expect(rest.bottom, usableBottom - (android ? 6 : 0));
    expect(_panel, findsNothing);
    await openDockPanel(tester);

    // The panel rises from the foot the height its rows need, the bar risen
    // to be its head, and the dim lies over everything else, header and all.
    final tiles = _panelLabels(tester).length + 1;
    final geometry = DMobileDockGeometry.of(
      tester.element(_bar),
    ).panel(tiles: tiles);
    expect(geometry.bar.foot, android ? 0 : 34);
    expect(geometry.rows, 3);
    final panel = tester.getRect(_panel);
    expect(panel.left, 0);
    expect(panel.right, phone.width);
    expect(panel.bottom, usableBottom);
    expect(panel.height, geometry.height);
    expect(
      tester.getRect(find.byKey(const ValueKey('mobile-dock-surface'))).top,
      closeTo(rest.top - geometry.travel, .01),
    );
    expect(tester.getRect(_dim), Offset.zero & phone);
    expect(tester.getRect(_dim).contains(tester.getCenter(_header)), isTrue);
    expect(shell.currentContent, same(content));
    expect(shell.mobileNavigation.tab, tab);
    for (final label in ['Inbox', 'Users', 'Groups', 'Badges']) {
      expect(_panelTile(label).hitTestable(), findsOneWidget, reason: label);
    }
    expect(
      tester.getSize(find.byKey(DMobileDock.grabberKey)),
      const Size(36, 5),
    );
    // You are its last tile, named as the account menu names you, with your
    // presence said as the header's account button says it.
    final you = find.byKey(
      DMobileDock.tileKey(const ValueKey('mobile-mode-profile')),
    );
    expect(you.hitTestable(), findsOneWidget);
    expect(tester.widget<DMobileDockItem>(you).label, 'reader');
    expect(
      tester.widget<DMobileDockItem>(you).semanticLabel,
      'Your account, Online',
    );
    expect(_panelLabels(tester).last, isNot('reader'));

    // A press on the dim over the header closes the panel; the header under
    // it takes nothing.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('mobile-forum-picker'))),
    );
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(tester.getRect(_bar), rest);
    expect(shell.currentContent, same(content));
    expect(shell.mobileNavigation.tab, tab);

    // The profile tile opens the account menu.
    await openDockPanel(tester);
    await tester.tap(you);
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(find.byKey(const ValueKey('user-menu-own-card')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'the panel opens groups, badges and bookmarks using shared pages',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      // Bookmarks is the bar's third place, so the panel does not hold it.
      for (final (label, id) in [
        ('Groups', 'groups'),
        ('Badges', 'badges'),
        ('Bookmarks', 'user-bookmarks'),
      ]) {
        if (label == 'Bookmarks') {
          await _tapDockTab(tester, 'destination/user-bookmarks');
        } else {
          await openDockPanel(tester);
          for (final (item, listed) in [
            ('Groups', true),
            ('Badges', true),
            ('Bookmarks', false),
          ]) {
            expect(_panelTile(item), listed ? findsOneWidget : findsNothing);
          }
          await tester.tap(_panelTile(label));
          await tester.pumpAndSettle();
        }
        expect(_panel, findsNothing);
        expect(shell.currentContent?.id, id);
        expect(shell.mobileNavigation.tab, MobileTab.destination(id));
        expect(
          find.descendant(of: _header, matching: find.text(label)),
          findsOneWidget,
        );
        _expectPage();
      }
      expect(find.byType(BookmarkSection), findsOneWidget);
      expect(shell.accountActivity.bookmarkListFor(_site).loaded, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (label, id) in [
    ('Categories', 'all-categories'),
    ('Badges', 'badges'),
    ('Interface', 'appearance'),
  ]) {
    _mobileTest('a relaunch on $label marks $label as the current place', (
      tester,
    ) async {
      final forumTabs = FakeForumTabStore();
      final shell = await pumpMobileShellFixture(tester, forumTabs: forumTabs);
      await _chooseFromPanel(tester, label);
      expect(shell.currentContent?.id, id);
      expect(_markedPlace(tester), label);

      final relaunched = await pumpMobileShellFixture(
        tester,
        forumTabs: forumTabs,
        key: UniqueKey(),
      );
      expect(relaunched, isNot(same(shell)));
      expect(relaunched.currentContent?.id, id);
      expect(relaunched.mobileNavigation.tab, MobileTab.destination(id));
      expect(_markedPlace(tester), label);
      expect(relaunched.mobileNavigation.canGoBack, isFalse);

      // The restored page is that place's root, so Topics starts its own.
      await _tapDockTab(tester, 'topics');
      expect(relaunched.currentContent?.id, 'latest');
      expect(_markedPlace(tester), 'Topics');
      expect(relaunched.mobileNavigation.canGoBack, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  _mobileTest('a relaunch in a chat channel keeps Chat and its list behind', (
    tester,
  ) async {
    final forumTabs = FakeForumTabStore();
    await pumpMobileShellFixture(tester, forumTabs: forumTabs);
    await _tapDockTab(tester, 'panel/chat');
    await tester.tap(find.byKey(const ValueKey('chat-inbox-channel-10')));
    await tester.pumpAndSettle();

    final relaunched = await pumpMobileShellFixture(
      tester,
      forumTabs: FakeForumTabStore([
        for (final workspace in forumTabs.workspaces)
          ForumWorkspace.tryFromJson(jsonDecode(jsonEncode(workspace)))!,
      ]),
      key: UniqueKey(),
    );
    expect(relaunched.currentContent?.id, 'chat-c-10');
    expect(relaunched.mobileNavigation.tab, const MobileTab.panel('chat'));
    expect(_markedPlace(tester), 'Chat');

    expect(relaunched.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    expect(relaunched.mobileNavigation.panelOwner, 'chat');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a saved page without its place starts on the default page', (
    tester,
  ) async {
    final forumTabs = FakeForumTabStore();
    final shell = await pumpMobileShellFixture(tester, forumTabs: forumTabs);
    await _chooseFromPanel(tester, 'Categories');
    expect(shell.currentContent?.id, 'all-categories');

    final olderBuild = FakeForumTabStore([
      for (final workspace in forumTabs.workspaces)
        ForumWorkspace.tryFromJson(
          jsonDecode(jsonEncode(workspace)) as Map<String, Object?>
            ..remove('mobile'),
        )!,
    ]);
    final relaunched = await pumpMobileShellFixture(
      tester,
      forumTabs: olderBuild,
      key: UniqueKey(),
    );
    expect(relaunched.currentContent?.id, 'latest');
    expect(_markedPlace(tester), 'Topics');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a relaunch in a topic keeps its list behind it', (tester) async {
    final forumTabs = FakeForumTabStore();
    final shell = await pumpMobileShellFixture(tester, forumTabs: forumTabs);
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.isTopic, isTrue);

    final relaunched = await pumpMobileShellFixture(
      tester,
      forumTabs: forumTabs,
      key: UniqueKey(),
    );
    expect(relaunched.currentContent?.isTopic, isTrue);
    expect(_markedPlace(tester), 'Topics');
    expect(relaunched.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(relaunched.currentContent?.id, 'latest');
    expect(tester.takeException(), isNull);
  });

  for (final missingRoot in [false, true]) {
    _mobileTest(
      'restored Search returns to Topics with missing root=$missingRoot',
      (tester) async {
        final shell = await pumpMobileShellFixture(
          tester,
          forumTabs: _savedMobileVisits(
            [ContentRoute.search()],
            place: 'messages',
            missingRoot: missingRoot,
          ),
        );
        expect(shell.currentContent?.isGlobalSearch, isTrue);
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
        );
        await gesture.moveBy(const Offset(0, 200));
        await tester.pump();
        expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
        expect(shell.currentContent?.isGlobalSearch, isTrue);
        await gesture.moveBy(const Offset(0, 450));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'latest');
        expect(_markedPlace(tester), 'Topics');
        expect(
          find.byKey(const ValueKey('topic-card-7')).hitTestable(),
          findsOneWidget,
        );
        expect(shell.handleForward(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'latest');
        expect(tester.takeException(), isNull);
      },
    );
  }

  _mobileTest('a topic restored on its own returns to Topics', (tester) async {
    final topic = ContentRoute.topic(
      topicId: 7,
      slug: 'shared',
      title: 'Topic',
    );
    final shell = await pumpMobileShellFixture(
      tester,
      forumTabs: _savedMobileVisits([topic]),
    );
    expect(shell.currentContent?.topicId, 7);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-card-7')).hitTestable(),
      findsOneWidget,
    );

    expect(shell.handleForward(), isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    await tester.dragFrom(
      Offset(100, tester.getCenter(_header).dy),
      const Offset(180, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic-card-7')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a restored topic returns to its actual filtered feed', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      forumTabs: _savedMobileVisits([
        ContentRoute.topicList(TopicListMode.newActivity),
        ContentRoute.topic(topicId: 7, slug: 'shared', title: 'Topic'),
      ]),
    );
    expect(shell.currentContent?.topicId, 7);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'new');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a restored detail returns to its directory', (tester) async {
    for (final (detail, directory) in [
      (ContentRoute.group(GroupRoute.detail('staff')), 'groups'),
      (ContentRoute.badges(BadgeRoute.detail(1)), 'badges'),
      (ContentRoute.userActivity(username: 'sam'), 'users'),
      (ContentRoute.userProfile(username: 'sam'), 'users'),
      (ContentRoute.list(ListLink.parse('/c/support')!), 'all-categories'),
      (ContentRoute.list(ListLink.parse('/tag/roadmap')!), 'all-tags'),
      for (final id in ['chat-c-10-info-members', 'chat-c-10-threads'])
        (
          ContentRoute(
            destination: ExtensionDestination(id),
            title: 'sam',
            icon: DIcons.comment,
          ),
          'chat-c-10',
        ),
    ]) {
      final shell = await pumpMobileShellFixture(
        tester,
        forumTabs: _savedMobileVisits([detail]),
      );
      expect(shell.currentContent?.id, detail.id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, directory, reason: detail.id);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  _mobileTest('a restored board card can be dismissed back to Boards', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      board: boardFixtureJson(),
      forumTabs: _savedMobileVisits(const [
        ContentRoute(
          destination: ExtensionDestination('boards/1/cards/101'),
          title: 'Product roadmap',
          icon: DIcons.list,
        ),
      ]),
    );
    expect(shell.currentContent?.id, 'boards/1/cards/101');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'boards');
    expect(find.text('Product roadmap').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a message restored in Inbox returns to Inbox', (tester) async {
    final shell = await pumpMobileShellFixture(
      tester,
      forumTabs: _savedMobileVisits([
        ContentRoute.topic(topicId: 7, slug: 'shared', title: 'Message'),
      ], place: 'messages'),
    );
    expect(shell.currentContent?.topicId, 7);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.isMessages, isTrue);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'a restored Voice room returns to the room list with Chat disabled',
    (tester) async {
      final shell = await pumpMobileShellFixture(
        tester,
        voice: true,
        chat: false,
        forumTabs: _savedMobileVisits(const [
          ContentRoute(
            destination: ExtensionDestination('voice-room-7'),
            title: 'Watercooler',
            icon: DIcons.microphoneLines,
          ),
        ]),
      );
      expect(shell.currentContent?.id, 'voice-room-7');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-inbox-room-7')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('Start is not a place: the bar and its panel are Start', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-mode-start')), findsNothing);
    expect(await _placesInOrder(tester), isNot(contains('Start')));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a phone left on the Start page lands on Topics', (tester) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    shell.selectMobileDestination(
      const MobileTab.destination('new-tab'),
      const SidebarDestination(
        id: 'new-tab',
        label: 'Start page',
        icon: DIcons.house,
      ),
    );
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(shell.currentContent?.id, 'latest');
    expect(find.byKey(const ValueKey('start-page-content')), findsNothing);
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the dock and More offer what the Start page offered, in order', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, events: true);
    expect(await _placesInOrder(tester), [
      'Topics',
      'Chat',
      'Bookmarks',
      'Inbox',
      'Users',
      'Events',
      'Categories',
      'Groups',
      'Badges',
      'Interface',
      'Preferences',
      'Summary',
      'Activity',
      'Threads',
      'Shortcuts',
    ]);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the places a person has placed come first, in the bar and the '
      'panel, and a name the forum no longer offers is dropped', (
    tester,
  ) async {
    final placed = MobilePlaceOrderController(_site, 'user:reader');
    await placed.set(['destination/appearance', 'destination/gone', 'users']);
    placed.dispose();
    await pumpMobileShellFixture(tester);
    expect(await _placesInOrder(tester), [
      'Interface',
      'Topics',
      'Users',
      'Chat',
      'Bookmarks',
      'Inbox',
      'Categories',
      'Groups',
      'Badges',
      'Preferences',
      'Summary',
      'Activity',
      'Threads',
      'Shortcuts',
    ]);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a place dropped across the current one moves it over without '
      'the page changing tabs', (tester) async {
    final shell = await pumpMobileShellFixture(tester);
    await openDockPanel(tester);
    final topics = tester.getCenter(
      find.byKey(const ValueKey('mobile-mode-topics')),
    );
    final gesture = await tester.createGesture();
    await gesture.down(
      tester.getCenter(find.byKey(const ValueKey('mobile-mode-panel/chat'))),
      timeStamp: Duration.zero,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await gesture.moveTo(topics, timeStamp: const Duration(milliseconds: 340));
    await tester.pump();
    await gesture.up(timeStamp: const Duration(milliseconds: 400));
    // The frame that brings the places in their new order, and the next.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(_dockLabels(tester).take(2), ['Chat', 'Topics']);
    // Topics is the page still, in another column: nothing slides, and the
    // page takes input.
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(find.byKey(const ValueKey('history-outgoing-tab')), findsNothing);
    expect(find.byKey(const ValueKey('history-incoming-tab')), findsNothing);
    final live = find.byKey(const ValueKey('history-live-page'));
    expect(live, findsOneWidget);
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .descendant(of: live, matching: find.byType(IgnorePointer))
                .first,
          )
          .ignoring,
      isFalse,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  _mobileTest('staff reach Dashboard right after Bookmarks', (tester) async {
    await pumpMobileShellFixture(tester, user: _reader(staff: true));
    final places = await _placesInOrder(tester);
    expect(places.take(5), [
      'Topics',
      'Chat',
      'Bookmarks',
      'Dashboard',
      'Inbox',
    ]);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a signed-out phone offers no account pages', (tester) async {
    await pumpShell(
      tester,
      phone,
      instances: [instance('meta.discourse.org')],
      api: FakeDiscourseApi(),
    );
    // Signed out, the header lays out the sign-in actions after Search.
    final search = tester.getRect(
      find.byKey(const ValueKey('mobile-search-button')),
    );
    final signUp = tester.getRect(
      find.descendant(
        of: _header,
        matching: find.byKey(UserMenuButton.signUpKey),
      ),
    );
    final signIn = tester.getRect(
      find.descendant(
        of: _header,
        matching: find.byKey(UserMenuButton.signInKey),
      ),
    );
    expect(signUp.left, search.right + 10);
    expect(signIn.right, tester.getRect(_header).right - 14);
    final places = await _placesInOrder(tester);
    expect(places.first, 'Topics');
    expect(places, containsAll(['Users', 'Categories', 'Groups', 'Badges']));
    for (final label in [
      'Bookmarks',
      'Preferences',
      'Summary',
      'Activity',
      'Drafts',
    ]) {
      expect(places, isNot(contains(label)));
    }
    expect(tester.takeException(), isNull);
  });

  for (final (label, id, page) in [
    ('Summary', 'summary', find.byType(UserSummaryView)),
    ('Activity', 'activity', find.byType(UserActivityView)),
  ]) {
    _mobileTest(
      '$label opens its page from the panel and becomes the current place',
      (tester) async {
        final shell = await pumpMobileShellFixture(tester);
        await _chooseFromPanel(tester, label);
        expect(page, findsOneWidget);
        expect(shell.currentContent?.id, id);
        expect(shell.mobileNavigation.tab, MobileTab.destination(id));
        // The page takes the recent slot before notifications, marked current.
        final place = find.byKey(ValueKey('mobile-mode-destination/$id'));
        expect(place.hitTestable(), findsOneWidget);
        expect(tester.widget<DMobileDockItem>(place).selected, isTrue);
        expect(tester.widget<DMobileDockItem>(place).hasPopup, isFalse);
        expect(
          tester.getRect(place).right,
          lessThanOrEqualTo(tester.getRect(_notifications).left),
        );
        _expectPage();
        expect(tester.takeException(), isNull);
      },
    );
  }

  _mobileTest('Threads opens over the current dock page', (tester) async {
    final shell = await pumpMobileShellFixture(
      tester,
      conversations: const ChatChannels(
        hasThreads: true,
        public: [
          ChatChannel(
            id: 9,
            title: 'General',
            kind: ChatChannelKind.category,
            threadingEnabled: true,
            membership: ChatMembership(following: true),
          ),
        ],
      ),
      channelThreadPages: {
        FakeDiscourseApi.chatChannelThreadPageKey(9, 0): const ChatThreadPage(
          threads: [
            ChatThread(
              id: 1,
              channelId: 9,
              status: 'open',
              title: 'Release notes',
              lastMessageId: 10,
              replyCount: 1,
            ),
            ChatThread(
              id: 2,
              channelId: 9,
              status: 'open',
              title: 'Design samples',
              lastMessageId: 20,
              replyCount: 1,
            ),
          ],
        ),
      },
    );
    final chat = shell.pluginSession.require(chatControllerService);
    await chat.loadChannels(_site);
    await chat.loadChannelThreads(_site, 9);
    final content = shell.currentContent;
    await _chooseFromPanel(tester, 'Threads');
    final sheet = find.byKey(const ValueKey('chat-threads-sheet'));
    expect(sheet, findsOneWidget);
    expect(find.byType(ChatMyThreadsView), findsOneWidget);
    expect(shell.currentContent, same(content));
    expect(find.text('All channels'), findsOneWidget);
    expect(
      find.text('Release notes'),
      findsOneWidget,
      reason: chat
          .channelThreads(_site, 9)
          .map((thread) => thread.title)
          .join(', '),
    );
    expect(find.text('Design samples'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(EditableText)),
      'release',
    );
    await tester.pumpAndSettle();
    expect(find.text('Release notes'), findsOneWidget);
    expect(find.text('Design samples'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(shell.currentContent, same(content));
    await _chooseFromPanel(tester, 'Threads');
    await tester.tap(find.text('Release notes'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(
      shell.currentContent?.id,
      ChatRoute.thread(channelId: 9, threadId: 1).routeId,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Drafts comes last and only while a draft can be resumed', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    final shell = await pumpMobileShellFixture(
      tester,
      events: true,
      onApi: (fake) => api = fake,
    );
    // An edit draft cannot be resumed from a list.
    api.userDraftList = const [
      UserDraft(
        key: 'edit_topic_7',
        sequence: 1,
        topicId: 7,
        data: ComposerDraft(reply: 'An edit', action: 'edit'),
      ),
    ];
    await shell.draftList.load(shell.currentInstance!);
    await tester.pumpAndSettle();
    expect(await _placesInOrder(tester), isNot(contains('Drafts')));
    await tester.tapAt(const Offset(195, 100));
    await tester.pumpAndSettle();

    api.userDraftList = [...api.userDraftList, _topicDraft];
    await shell.draftList.load(shell.currentInstance!, refresh: true);
    await tester.pumpAndSettle();
    final places = await _placesInOrder(tester);
    expect(places.last, 'Drafts');
    expect(places.where((label) => label == 'Drafts'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a move keeps the slot of a place hidden for now, as Drafts is '
      'between drafts', (tester) async {
    final placed = MobilePlaceOrderController(_site, 'user:reader');
    await placed.set(['destination/drafts']);
    placed.dispose();
    late FakeDiscourseApi api;
    final shell = await pumpMobileShellFixture(
      tester,
      onApi: (fake) => api = fake..userDraftList = const [_topicDraft],
    );
    await shell.draftList.load(shell.currentInstance!);
    await tester.pumpAndSettle();
    expect(_dockLabels(tester).first, 'Drafts');
    // The draft finished, Drafts goes, and Chat is moved before Topics.
    shell.draftList.recordDeleted(_site, 'new_topic', knownToExist: true);
    await tester.pumpAndSettle();
    expect(_dockLabels(tester), ['Topics', 'Chat']);
    final semantics = tester.ensureSemantics();
    await openDockPanel(tester);
    final chat = tester.getSemantics(
      find.byKey(const ValueKey('mobile-mode-panel/chat')),
    );
    chat.owner!.performAction(
      chat.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Move earlier'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_dockLabels(tester), ['Chat', 'Topics']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    semantics.dispose();
    // A new draft brings Drafts back where the person had put it.
    api.userDraftList = const [_topicDraft];
    await shell.draftList.load(shell.currentInstance!, refresh: true);
    await tester.pumpAndSettle();
    final saved = MobilePlaceOrderController(_site, 'user:reader');
    addTearDown(saved.dispose);
    await saved.load();
    expect(saved.order.take(3), ['destination/drafts', 'panel/chat', 'topics']);
    expect((await _placesInOrder(tester)).take(3), [
      'Drafts',
      'Topics',
      'Chat',
    ]);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Drafts opens the drafts page and stays while it is open', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      onApi: (api) => api.userDraftList = const [_topicDraft],
    );
    await shell.draftList.load(shell.currentInstance!);
    await tester.pumpAndSettle();
    await _chooseFromPanel(tester, 'Drafts');
    expect(find.byType(DraftListView), findsOneWidget);
    expect(shell.currentContent?.id, 'drafts');
    expect(shell.mobileNavigation.tab, const MobileTab.destination('drafts'));

    // Deleting the last draft empties the page, which stays on screen.
    shell.draftList.recordDeleted(_site, 'new_topic', knownToExist: true);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'drafts');
    expect(shell.mobileNavigation.tab, const MobileTab.destination('drafts'));
    expect(find.byType(DraftListView), findsOneWidget);

    await _tapDockTab(tester, 'topics');
    expect(await _placesInOrder(tester), isNot(contains('Drafts')));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('no two places on the bar share a glyph', (tester) async {
    await pumpMobileShellFixture(tester);
    await _chooseFromPanel(tester, 'Categories');
    final glyphs = [
      for (final item in tester.widgetList<DMobileDockItem>(
        find.descendant(
          of: find.byType(DMobileDock),
          matching: find.byType(DMobileDockItem),
        ),
      ))
        (item.icon as DIcon).icon,
    ];
    // Menu, Topics, the recent place and notifications.
    expect(glyphs, hasLength(4));
    expect(glyphs.toSet(), hasLength(glyphs.length));
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a page past the bar\'s columns takes the recent slot', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester, events: true);
    final users = find.byKey(const ValueKey('mobile-mode-users'));
    expect(users, findsNothing);
    final chat = tester.getRect(
      find.byKey(const ValueKey('mobile-mode-panel/chat')),
    );
    await openDockPanel(tester);
    for (final label in ['Inbox', 'Users', 'Events']) {
      expect(_panelTile(label), findsOneWidget);
    }
    await tester.tap(_panelTile('Users'));
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.users);
    expect(users.hitTestable(), findsOneWidget);
    expect(tester.widget<DMobileDockItem>(users).selected, isTrue);
    expect(tester.getRect(users), chat);
    expect(
      tester.getRect(users).right,
      lessThanOrEqualTo(tester.getRect(_notifications).left),
    );
    final reveal =
        tester
                .widget<DMobileDock>(find.byType(DMobileDock))
                .collapsedDestination
            as DMobileDockItem;
    expect((reveal.icon as DIcon).icon, DIcons.users);
    await openDockPanel(tester);
    expect(_panel, findsOneWidget);
    expect(tester.widget<DMobileDockItem>(users).selected, isTrue);
    expect(shell.mobileNavigation.tab, MobileTab.users);
    await tester.tap(_panelTile('Events'));
    await tester.pumpAndSettle();
    final events = find.byKey(
      const ValueKey('mobile-mode-destination/events-upcoming'),
    );
    final circle = find.byKey(const ValueKey('mobile-dock-reveal'));
    expect(circle.hitTestable(), findsOneWidget);
    expect(events.hitTestable(), findsNothing);
    await tester.tap(circle);
    await tester.pumpAndSettle();
    expect(events.hitTestable(), findsOneWidget);
    expect(users, findsNothing);

    tester.view.physicalSize = const Size(800, 844);
    await tester.pumpAndSettle();
    expect(events, findsOneWidget);
    await _tapDockTab(tester, 'topics');
    expect(events.hitTestable(), findsOneWidget);
    expect(tester.widget<DMobileDockItem>(events).selected, isFalse);
    expect(_notifications.hitTestable(), findsOneWidget);
    expect(tester.widget<DMobileDockItem>(_notifications).selected, isFalse);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('large text keeps the menu, places, notifications and the action '
      'on a narrow bar', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMobileShellFixture(tester, size: const Size(320, 720));
    final action = find.byKey(const ValueKey('mobile-new-topic'));
    expect(_notifications, findsOneWidget);
    expect(
      find.byKey(const ValueKey('mobile-dock-menu')).hitTestable(),
      findsOneWidget,
    );
    for (final tab in ['topics', 'panel/chat']) {
      expect(
        find.byKey(ValueKey('mobile-mode-$tab')).hitTestable(),
        findsOneWidget,
      );
    }
    // On a bar this narrow notifications and the action touch, and neither
    // overlaps.
    expect(
      tester.getRect(_notifications).right,
      lessThanOrEqualTo(tester.getRect(action).left + .01),
    );
    expect(tester.getSize(action).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(action).width, tester.getSize(action).height);
    await openDockPanel(tester);
    for (final (label, listed) in [('Chat', false), ('Inbox', true)]) {
      expect(_panelTile(label), listed ? findsOneWidget : findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Events keeps a date chip beside the folded dock', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, events: true);
    await _tapDockTab(tester, 'destination/events-upcoming');
    final circle = find.byKey(const ValueKey('mobile-dock-reveal'));
    final date = find.byKey(const ValueKey('events-footer-date'));
    expect(circle.hitTestable(), findsOneWidget);
    expect(date.hitTestable(), findsOneWidget);
    expect(tester.getRect(circle).right, lessThan(tester.getRect(date).left));
    await tester.drag(find.byType(DCalendarDayPanels), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.byType(DCalendarDaySchedule), findsOneWidget);
    expect(circle.hitTestable(), findsOneWidget);
    expect(date.hitTestable(), findsOneWidget);
    await tester.tap(date);
    await tester.pumpAndSettle();
    final calendar = find.byType(DCalendar);
    expect(calendar, findsOneWidget);
    final scrubber = find.byKey(const ValueKey('events-day-scrubber'));
    await tester.tapAt(tester.getTopRight(scrubber) + const Offset(-10, 11));
    await tester.pumpAndSettle();
    final slider = tester.widget<DSlider>(scrubber);
    expect(slider.value, slider.max);
    expect(calendar, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the Events footer date picker reopens a dismissed agenda', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, events: true);
    await _tapDockTab(tester, 'destination/events-upcoming');
    final panels = find.byType(DCalendarDayPanels);
    await tester.drag(panels, const Offset(0, 170));
    await tester.pumpAndSettle();
    expect(panels, findsNothing);

    await tester.tap(find.byKey(const ValueKey('events-footer-date')));
    await tester.pumpAndSettle();
    final pickerDay = find.descendant(
      of: find.byType(DCalendar),
      matching: find.byWidgetPredicate(
        (widget) => widget is DCalendarDayButton && widget.details.selected,
      ),
    );
    await tester.ensureVisible(pickerDay);
    await tester.pumpAndSettle();
    expect(pickerDay.hitTestable(), findsOneWidget);
    await tester.tap(pickerDay);
    await tester.pumpAndSettle();

    expect(find.byType(DCalendar), findsNothing);
    expect(panels, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('a narrow Events footer fits large text beside its dock', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMobileShellFixture(
      tester,
      size: const Size(320, 720),
      events: true,
    );
    await _tapDockTab(tester, 'destination/events-upcoming');
    final date = find.byKey(const ValueKey('events-footer-date'));
    final circle = find.byKey(const ValueKey('mobile-dock-reveal'));
    expect(date.hitTestable(), findsOneWidget);
    expect(tester.getRect(circle).right, lessThan(tester.getRect(date).left));
    expect(tester.getRect(date).right, lessThan(320));
    await tester.tap(date);
    await tester.pumpAndSettle();
    final scrubber = find.byKey(const ValueKey('events-day-scrubber'));
    expect(scrubber, findsOneWidget);
    expect(
      scrubber.hitTestable(),
      findsOneWidget,
      reason: 'scrubber bounds ${tester.getRect(scrubber)}',
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest('users and events publish their names in the top bar', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, events: true);
    for (final (tab, heading) in [
      ('users', 'Users'),
      ('destination/events-upcoming', 'Events'),
    ]) {
      await _tapDockTab(tester, tab);
      expect(
        find.descendant(of: _header, matching: find.text(heading)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });

  _mobileTest('unavailable optional plugins have no navigation button', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, chat: false);
    expect(find.byKey(const ValueKey('mobile-mode-panel/chat')), findsNothing);
    expect(
      find.byKey(const ValueKey('mobile-mode-destination/events-upcoming')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('mobile-mode-topics')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('site changes clear unavailable tabs and private actions', (
    tester,
  ) async {
    final config = SiteConfig(
      plugins: PluginData.none
          .withValue(chatSettingsDataKey, const ChatSettings(chatEnabled: true))
          .withValue(eventSettingsKey, const EventSettings(enabled: true)),
    );
    final anonymousConfig = SiteConfig(
      userDirectoryEnabled: false,
      plugins: PluginData.none.withValue(
        chatSettingsDataKey,
        const ChatSettings(chatEnabled: false),
      ),
    );
    await pumpShell(
      tester,
      phone,
      instances: [
        instance('meta.discourse.org').copyWith(user: _user, config: config),
        instance('public.example').copyWith(config: anonymousConfig),
      ],
      authenticator: FakeAuthenticator()..keys[_site] = 'key',
      api: FakeDiscourseApi(
        user: _user,
        totals: chatNotificationTotals(available: true),
        siteConfigs: {_site: config, 'https://public.example': anonymousConfig},
      ),
    );
    final shell = ShellScope.read(tester.element(find.byType(MobileForumRoot)));
    await _tapDockTab(tester, 'destination/events-upcoming');
    expect(
      shell.mobileNavigation.tab,
      const MobileTab.destination('events-upcoming'),
    );
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    shell.selectInstance(1);
    await tester.pump();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(find.byKey(const ValueKey('mobile-navigation-page')), findsNothing);
    expect(find.byKey(const ValueKey('history-outgoing-tab')), findsNothing);
    await tester.pumpAndSettle();
    for (final tab in [
      'panel/chat',
      'messages',
      'users',
      'destination/events-upcoming',
    ]) {
      expect(find.byKey(ValueKey('mobile-mode-$tab')), findsNothing);
    }
    expect(find.byKey(const ValueKey('mobile-new-topic')), findsNothing);
    expect(find.byKey(const ValueKey('new-message-button')), findsNothing);
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    expect(shell.canPopContent, isFalse);
    expect(shell.canForwardContent, isFalse);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('server capabilities do not expose plugins absent from the app', (
    tester,
  ) async {
    final config = SiteConfig(
      plugins: PluginData.none
          .withValue(chatSettingsDataKey, const ChatSettings(chatEnabled: true))
          .withValue(eventSettingsKey, const EventSettings(enabled: true)),
    );
    await pumpShell(
      tester,
      phone,
      pluginManifest: const PluginManifest([]),
      instances: [
        instance('meta.discourse.org').copyWith(user: _user, config: config),
      ],
      authenticator: FakeAuthenticator()..keys[_site] = 'key',
      api: FakeDiscourseApi(
        user: _user,
        totals: chatNotificationTotals(available: true),
        siteConfigs: {_site: config},
      ),
    );
    expect(find.byKey(const ValueKey('mobile-mode-panel/chat')), findsNothing);
    expect(
      find.byKey(const ValueKey('mobile-mode-destination/events-upcoming')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'tab movement carries the panel in visual order and keeps chrome still',
    (tester) async {
      await pumpMobileShellFixture(
        tester,
        events: true,
        size: const Size(1024, 844),
      );
      final header = tester.getRect(_header);
      final bar = tester.getRect(_bar);
      final panel = find.byKey(const ValueKey('mobile-content-panel'));
      // Each move ends on a place the bar shows: a place chosen from the panel
      // moves only once its sheet has closed, after the frames read here.
      for (final (from, to, direction) in [
        ('messages', 'panel/chat', -1),
        ('panel/chat', 'destination/user-bookmarks', 1),
        ('destination/events-upcoming', 'topics', -1),
        ('destination/summary', 'topics', -1),
        ('destination/activity', 'destination/user-bookmarks', -1),
      ]) {
        await _tapDockTab(tester, from);
        final restingPanel = tester.getRect(panel);
        await _tapDockTab(tester, to, settle: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final incoming = tester.widget<Transform>(
          find.byKey(const ValueKey('history-incoming-tab')),
        );
        final outgoing = tester.widget<Transform>(
          find.byKey(const ValueKey('history-outgoing-tab')),
        );
        expect(
          incoming.transform.getTranslation().x * direction,
          greaterThan(0),
        );
        expect(outgoing.transform.getTranslation().x * direction, lessThan(0));
        final boundary = find.byWidgetPredicate(
          (widget) =>
              widget is ClipRRect &&
              widget.clipper != null &&
              widget.clipBehavior != Clip.none,
        );
        expect(boundary, findsOneWidget);
        final clip = tester
            .widget<ClipRRect>(boundary)
            .clipper!
            .getClip(tester.getSize(boundary));
        final box = tester.renderObject<RenderBox>(boundary);
        expect(
          clip.outerRect.shift(box.localToGlobal(Offset.zero)),
          restingPanel,
        );
        expect(clip.tlRadius, const Radius.circular(31));
        expect(clip.trRadius, const Radius.circular(31));
        expect(clip.blRadius, Radius.zero);
        expect(clip.brRadius, Radius.zero);
        expect(
          (tester.getRect(panel).left - restingPanel.left) * direction,
          greaterThan(0),
        );
        expect(tester.getRect(_header), header);
        expect(tester.getRect(_bar), bar);
        expect(
          find.byType(MainContent).evaluate().length,
          lessThanOrEqualTo(1),
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), restingPanel);
        expect(
          find.byKey(const ValueKey('history-incoming-tab')),
          findsNothing,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'voice rooms belong to the navigation Chat tab and the Chat inbox',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester, voice: true);
      final voice = shell.pluginSession.require(voiceControllerService);
      expect(find.byKey(const ValueKey('mobile-mode-voice')), findsNothing);
      await _tapDockTab(tester, 'panel/chat');
      await tester.pumpAndSettle();
      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      // The mixed inbox lists rooms beneath its conversations.
      expect(
        find.descendant(
          of: find.byType(ChatMobileSidebar),
          matching: find.byKey(const ValueKey('chat-inbox-room-7')),
        ),
        findsOneWidget,
      );
      expect(find.text('General'), findsOneWidget);
      expect(find.byType(InstanceRail), findsNothing);
      expect(voice.call, isNull);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      // The drawer opens on the foreground's side, Chat, with its rooms;
      // the forum side lists none.
      final sides = find.byKey(const ValueKey('sidebar-panel-tabs'));
      expect(tester.widget<DTabs<String>>(sides).value, 'chat');
      expect(find.text('Voice rooms'), findsOneWidget);
      expect(find.text('Watercooler'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-main')));
      await tester.pumpAndSettle();
      expect(find.text('Voice rooms'), findsNothing);
      expect(find.text('Watercooler'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('sidebar-panel-switch-chat')));
      await tester.pumpAndSettle();
      expect(find.text('Voice rooms'), findsOneWidget);
      expect(find.text('Watercooler'), findsOneWidget);
      expect(find.text('Starred channels'), findsNothing);
      voice.forget(_site);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-mode-voice')), findsNothing);
      expect(find.text('Voice rooms'), findsNothing);
      expect(find.text('Watercooler'), findsNothing);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(find.byType(InstanceRail), findsNothing);
      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      expect(shell.mobileNavigation.panelOwner, 'chat');
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'the bar holds notifications, the drawer the profile; search opens a sheet',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      expect(_bar, findsOneWidget);
      expect(_header, findsOneWidget);
      expect(find.byType(InstanceRail), findsNothing);
      expect(find.byKey(UserMenuButton.bellKey), findsNothing);
      expect(_notifications, findsOneWidget);
      expect(find.byKey(UserMenuButton.avatarKey), findsNothing);
      expect(find.byKey(ForumSearch.inputKey), findsNothing);
      expect(find.text('Filter'), findsNothing);
      expect(find.byKey(const ValueKey('sidebar-panel-tabs')), findsNothing);
      final topics = find.byKey(const ValueKey('mobile-content-panel'));
      final topicsBounds = tester.getRect(topics);
      await tester.tap(_notifications);
      await tester.pumpAndSettle();
      final notificationsSheet = find.ancestor(
        of: find.byType(UserMenuPanel),
        matching: find.byType(DSheetContent),
      );
      expect(notificationsSheet, findsOneWidget);
      expect(
        tester.widget<DSheetContent>(notificationsSheet).variant,
        DSheetVariant.adaptiveMenu,
      );
      expect(find.byType(UserMenuPanel), findsOneWidget);
      expect(tester.getRect(topics), topicsBounds);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(UserMenuPanel), findsNothing);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      final sidebar = find.byType(InstanceRail);
      final sidebarBounds = tester.getRect(sidebar);
      await tester.tap(find.byKey(UserMenuButton.avatarKey));
      await tester.pumpAndSettle();
      final profileSheet = find.ancestor(
        of: find.byKey(const ValueKey('user-menu-own-card')),
        matching: find.byType(DSheetContent),
      );
      expect(profileSheet, findsOneWidget);
      expect(
        tester.widget<DSheetContent>(profileSheet).variant,
        DSheetVariant.adaptiveMenu,
      );
      expect(tester.getRect(sidebar), sidebarBounds);
      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Preferences'), findsOneWidget);
      await tester.drag(
        find.descendant(
          of: profileSheet,
          matching: find.byKey(const ValueKey('sheet-drag-handle')),
        ),
        const Offset(0, 500),
      );
      await tester.pumpAndSettle();
      expect(profileSheet, findsNothing);
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      expect(find.byType(InstanceRail), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('forum-identity-logo')));
      await tester.pumpAndSettle();
      expect(find.text('Remove forum'), findsNothing);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
      expect(find.byType(InstanceRail), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
      await tester.pumpAndSettle();
      expect(find.byType(DSheetContent), findsOneWidget);
      expect(_bar, findsNothing);
      expect(shell.currentContent?.isGlobalSearch, isTrue);
      expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      // The content-sized sheet rises behind the keyboard and keeps its
      // Search panel, field included, above it.
      expect(tester.getRect(find.byType(DSheetContent)).bottom, 844);
      expect(
        tester.getRect(find.byKey(ForumSearch.panelKey)).bottom,
        closeTo(844 - 300, .01),
      );
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(ForumSearch.inputKey), 'test');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DSheetContent), findsNothing);
      expect(_bar, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(ForumSearch.inputKey), findsNothing);
      expect(_bar, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'notifications keeps the focus as its count hides behind its open menu',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      FakeSiteTracker.built
          .singleWhere(
            (tracker) => tracker.siteUrl == shell.currentInstance!.url,
          )
          .deliverNotification(const {'all_unread_notifications_count': 3});
      await tester.pumpAndSettle();
      final count = find.descendant(
        of: _notifications,
        matching: find.byKey(UserMenuButton.unreadDotKey),
      );
      expect(count, findsOneWidget);
      final focus = Focus.of(
        tester.element(
          find.descendant(of: _notifications, matching: find.byType(DIcon)),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(UserMenuPanel), findsOneWidget);
      expect(count, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(UserMenuPanel), findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('a signed-in header with large text is its one row', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await pumpMobileShellFixture(tester);
    final header = tester.getRect(_header);
    final search = tester.getRect(
      find.byKey(const ValueKey('mobile-search-button')),
    );
    // The row is centred between the header's 8-point top and 4-point
    // bottom insets, with no second row of actions under it.
    expect(
      search.center.dy - (header.top + 8),
      closeTo(header.bottom - 4 - search.center.dy, .01),
    );
    expect(search.right, header.right - 14);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('header icons stay on one line with enlarged text', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMobileShellFixture(tester);

    final controls = [
      find.byKey(const ValueKey('mobile-forum-picker')),
      find.byKey(const ValueKey('mobile-search-button')),
    ];
    for (final width in [320.0, 390.0, 430.0, 600.0, 1024.0]) {
      tester.view.physicalSize = Size(width, 844);
      for (final scale in [1.0, 1.15, 1.3, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();

        final header = tester.getRect(_header);
        final centerY = tester.getCenter(controls.first).dy;
        for (final control in controls) {
          final rect = tester.getRect(control);
          if (scale < 2) expect(rect.center.dy, closeTo(centerY, .01));
          expect(rect.top, greaterThanOrEqualTo(header.top));
          expect(rect.bottom, lessThanOrEqualTo(header.bottom));
          expect(rect.left, greaterThanOrEqualTo(header.left));
          expect(rect.right, lessThanOrEqualTo(header.right));
          expect(control.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  _mobileTest('forum identity stays logo-only and opens the forum picker', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    try {
      final shell = await pumpMobileShellFixture(tester);
      final identity = find.byType(ForumIdentityHeader);
      final logo = find.byKey(const ValueKey('forum-identity-logo'));

      void expectForumLogo() {
        expect(
          find.descendant(of: _header, matching: identity),
          findsOneWidget,
        );
        expect(tester.getSize(logo), const Size.square(32));
        expect(
          find.descendant(of: identity, matching: find.text('Meta')),
          findsNothing,
        );
        expect(
          find.descendant(of: identity, matching: find.byType(DButton)),
          findsNothing,
        );
        expect(
          find.descendant(of: identity, matching: find.byType(DDropdownMenu)),
          findsNothing,
        );
        expect(
          find.descendant(of: identity, matching: find.byType(Tooltip)),
          findsNothing,
        );
        final action = tester
            .getSemantics(find.byKey(const ValueKey('mobile-forum-picker')))
            .getSemanticsData();
        expect(action.label, 'Switch forum');
        expect(action.flagsCollection.isButton, isTrue);
        expect(action.hasAction(ui.SemanticsAction.tap), isTrue);
      }

      for (final size in [const Size(320, 720), phone, const Size(1024, 768)]) {
        tester.view.physicalSize = size;
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();
          expectForumLogo();
          final content = shell.currentContent;
          await tester.tap(logo);
          await tester.pumpAndSettle();
          expect(shell.currentContent, same(content));
          expect(shell.mobileNavigation.sidebarOpen, isFalse);
          expect(
            find.byKey(const ValueKey('mobile-forum-sheet')),
            findsOneWidget,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('mobile-forum-sheet')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
      }

      shell.pushContent(
        ContentRoute.topic(
          topicId: 7,
          slug: 'shared',
          title: 'Shared topic card',
        ),
      );
      await tester.pumpAndSettle();
      expectForumLogo();
      expect(
        find.byKey(const ValueKey('mobile-forum-picker')).hitTestable(),
        findsOneWidget,
      );
      expect(shell.currentContent?.topicId, 7);
      await tester.tap(find.byKey(const ValueKey('mobile-forum-picker')));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 7);
      expect(find.byKey(const ValueKey('mobile-forum-sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  _mobileTest('the forum picker selects another saved forum', (tester) async {
    final other = instance('other.example', title: 'Other forum');
    await pumpShell(
      tester,
      phone,
      instances: [
        instance('meta.discourse.org', title: 'Meta'),
        other,
      ],
      api: FakeDiscourseApi(),
    );
    final shell = ShellScope.read(tester.element(find.byType(MobileForumRoot)));
    expect(shell.currentInstance?.title, 'Meta');
    await openDockPanel(tester);
    final tile = find.byKey(
      DMobileDock.tileKey(const ValueKey('mobile-dock-forum-picker')),
    );
    expect(tile.hitTestable(), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Forums'), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-forum-add')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey(('mobile-forum', other.url))));
    await tester.pumpAndSettle();
    expect(shell.currentInstance?.url, other.url);
    expect(find.byKey(const ValueKey('mobile-forum-sheet')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Shortcuts opens a page of the forum’s saved links', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _chooseFromPanel(tester, 'Shortcuts');
    expect(shell.currentContent?.id, 'shortcuts');
    expect(find.text('Team links'), findsOneWidget);
    expect(find.text('Handbook'), findsOneWidget);
    await tester.tap(find.text('Handbook'));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'topics have their own history and switching tabs starts a fresh journey',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      expect(shell.canPopContent, isFalse);
      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pumpAndSettle();
      _expectPage();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
      expect(shell.canPopContent, isFalse);
      expect(shell.handleForward(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 7);
      await _tapDockTab(tester, 'users');
      expect(find.byType(UsersPage), findsOneWidget);
      expect(shell.canPopContent, isFalse);
      expect(shell.canForwardContent, isFalse);
      _expectPage();
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest(
    'chat focus hides navigation and keeps Send inside the composer',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      await _tapDockTab(tester, 'panel/chat');
      await tester.pumpAndSettle();
      await _selectChatOrder(tester, 'Newest');
      await tester.tap(find.text('sam').first);
      await tester.pumpAndSettle();
      final composer = tester
          .widget<ComposerEditor>(find.byType(ComposerEditor))
          .composer;
      composer.focus.unfocus();
      await tester.pumpAndSettle();
      expect(_bar.hitTestable(), findsOneWidget);
      final panel = find.byKey(const ValueKey('mobile-content-panel'));
      final initialHeight = tester.getSize(panel).height;
      composer.focus.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, initialHeight);
      expect(_bar.hitTestable(), findsNothing);
      final send = find.byKey(const ValueKey('chat-composer-send'));
      expect(find.descendant(of: _bar, matching: send), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-composer')),
          matching: send,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-new-topic')).hitTestable(),
        findsNothing,
      );
      expect(tester.widget<DButton>(send).onPressed, isNull);
      await tester.enterText(
        find.descendant(
          of: find.byType(ComposerEditor),
          matching: find.byType(TextField),
        ),
        'Hello from mobile',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<DButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(composer.text.text, isEmpty);
      expect(composer.focus.hasFocus, isTrue);
      expect(_bar.hitTestable(), findsNothing);
      composer.focus.unfocus();
      await tester.pumpAndSettle();
      expect(_bar.hitTestable(), findsOneWidget);
      expect(tester.getSize(panel).height, initialHeight);
      composer.focus.requestFocus();
      await tester.pumpAndSettle();
      shell.handleBack();
      await tester.pumpAndSettle();
      expect(_bar.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('chat mixes conversations and restores the selected order', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    expect(find.byType(InstanceRail), findsNothing);
    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    expect(find.text('sam'), findsOneWidget);
    expect(find.text('General'), findsOneWidget);
    await _selectChatOrder(tester, 'Newest');
    expect(find.text('sam'), findsWidgets);
    await tester.tap(find.text('sam').first);
    await tester.pumpAndSettle();
    _expectPage();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chat-composer')),
        matching: find.byKey(const ValueKey('chat-composer-send')),
      ),
      findsOneWidget,
    );
    expect(shell.currentContent?.id, contains('10'));
    shell.pushContent(
      ContentRoute.topic(
        topicId: 7,
        slug: 'shared',
        title: 'Shared topic card',
      ),
    );
    await tester.pumpAndSettle();
    _expectPage();
    expect(find.byKey(const ValueKey('chat-composer-send')), findsNothing);
    expect(shell.handleBack(), isTrue);
    await tester.pumpAndSettle();
    _expectPage();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chat-composer')),
        matching: find.byKey(const ValueKey('chat-composer-send')),
      ),
      findsOneWidget,
    );
    expect(shell.currentContent?.id, contains('10'));
    shell.handleBack();
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    expect(find.text('All chats'), findsOneWidget);
    expect(find.text('General'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Search keeps the Chats title visible during a pull', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    final title = find.descendant(of: _header, matching: find.text('Chats'));
    expect(title, findsOneWidget);
    final titlePosition = tester.getTopLeft(title);
    final chat = find.byType(ChatMobileSidebar);
    final fullWidth = tester.getRect(chat).width;

    await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title), titlePosition);
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));

    final handle = find.byKey(const ValueKey('sheet-drag-handle'));
    final start = tester.getCenter(handle);
    final swipe = await tester.startGesture(start);
    await swipe.moveBy(const Offset(0, 20));
    await swipe.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(tester.getCenter(handle).dy, greaterThan(start.dy));
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));
    expect(shell.currentContent?.isGlobalSearch, isTrue);
    expect(tester.getTopLeft(title), titlePosition);

    await swipe.cancel();
    await tester.pumpAndSettle();
    expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
    expect(tester.getTopLeft(title), titlePosition);
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));

    await tester.drag(handle, const Offset(0, 400));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(ForumSearch.inputKey), findsNothing);
    expect(title.hitTestable(), findsOneWidget);
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));

    await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
    await tester.pumpAndSettle();
    expect(shell.handleBack(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));
    await tester.pumpAndSettle();
    expect(tester.getRect(chat).width, closeTo(fullWidth, .01));
  });

  _mobileTest('chat retains Browse channels and Browse threads navigation', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _tapDockTab(tester, 'panel/chat');
    await tester.pumpAndSettle();
    // The ways to the rest of chat are rows of its list.
    Finder peer(String label) => find.descendant(
      of: find.byKey(
        ValueKey(
          label == 'Threads'
              ? 'chat-inbox-threads-card'
              : 'chat-inbox-channels-card',
        ),
      ),
      matching: find.text(label),
    );
    expect(find.byKey(const ValueKey('chat-inbox-title')), findsNothing);
    expect(
      find.byKey(const ValueKey('mobile-page-title')).hitTestable(),
      findsOneWidget,
    );
    expect(peer('Browse channels'), findsOneWidget);
    expect(peer('Threads'), findsOneWidget);
    final chats = shell.currentContent?.id;
    await tester.ensureVisible(peer('Browse channels'));
    await tester.tap(peer('Browse channels'));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('chat-channel-panel-field'));
    expect(panel, findsOneWidget);
    expect(
      shell.currentContent?.id,
      chats,
      reason: 'Channels are browsed in a panel over the page, not on one',
    );
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await tester.ensureVisible(peer('Threads'));
    await tester.tap(peer('Threads'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-threads-sheet')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final directory in ['threads']) {
    _mobileTest('Chat compose survives returning from $directory', (
      tester,
    ) async {
      final shell = await pumpMobileShellFixture(tester);
      await _tapDockTab(tester, 'panel/chat');
      final action = find.byKey(const ValueKey('mobile-panel-action'));
      expect(tester.widget<DButton>(action).tooltip, 'Start a message');

      await tester.tap(find.byKey(ValueKey('chat-inbox-$directory-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-threads-sheet')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ChatMobileSidebar), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-new-topic')), findsNothing);
      expect(tester.widget<DButton>(action).tooltip, 'Start a message');
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-new-direct-message-sheet')),
        findsOneWidget,
      );
      expect(shell.visibleComposer, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  _mobileTest('filters replace the tab root without adding Back steps', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await shell.selectTopicListMode(TopicListMode.unread);
    await tester.pumpAndSettle();
    expect(shell.currentTopicListMode, TopicListMode.unread);
    expect(shell.canPopContent, isFalse);
    expect(shell.canForwardContent, isFalse);
    _expectPage();
    expect(tester.takeException(), isNull);
  });

  _mobileTest('Pulling down to restored Bookmarks previews its title', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    const bookmarks = ContentRoute(
      destination: PageDestination(CorePage.bookmarks),
      title: 'Bookmarks',
      icon: DIcons.bookmark,
    );
    final topic = ContentRoute.topic(
      topicId: 7,
      slug: 'shared',
      title: 'Shared topic card',
    );
    final shell = await pumpMobileShellFixture(
      tester,
      forumTabs: _savedMobileVisits([
        bookmarks,
        topic,
      ], place: 'destination/user-bookmarks'),
    );
    final title = find.descendant(
      of: _header,
      matching: find.text('Bookmarks'),
    );
    expect(shell.currentContent?.isTopic, isTrue);
    expect(title, findsNothing);

    Future<TestGesture> startSwipe() async {
      final handle = find.byKey(const ValueKey('sheet-drag-handle'));
      final swipe = await tester.startGesture(tester.getCenter(handle.last));
      await swipe.moveBy(const Offset(0, 20));
      await swipe.moveBy(
        const Offset(0, 300),
        timeStamp: const Duration(milliseconds: 240),
      );
      await tester.pump();
      expect(shell.currentContent?.isTopic, isTrue);
      expect(title, findsOneWidget);
      expect(title.hitTestable(), findsNothing);
      return swipe;
    }

    final cancelled = await startSwipe();
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(title, findsNothing);

    final swipe = await startSwipe();
    await swipe.up();
    for (var frame = 0; frame < 32; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(title, findsOneWidget, reason: 'return frame $frame');
    }
    expect(shell.currentContent?.isPage(CorePage.bookmarks), isTrue);
    expect(title.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('edge history gestures move content while chrome remains fixed', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    shell.pushContent(
      const ContentRoute(
        destination: PageDestination(CorePage.users),
        title: 'Users',
        icon: DIcons.user,
      ),
    );
    await tester.pumpAndSettle();
    final header = tester.getRect(_header);
    final bar = tester.getRect(_bar);
    final origin = tester.getTopLeft(find.byType(UsersPage));
    final back = await tester.startGesture(const Offset(8, 400));
    await back.moveBy(const Offset(120, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(UsersPage)).dx - origin.dx, 120);
    expect(tester.getRect(_header), header);
    expect(tester.getRect(_bar), bar);
    await back.up();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(shell.handleForward(), isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'users');
    expect(tester.takeException(), isNull);
  });

  _mobileTest('dismissing a raised topic keeps the list below the logo', (
    tester,
  ) async {
    await _loadChromeCaptureFonts(tester);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(tester);
    final logo = tester.getRect(
      find.byKey(const ValueKey('forum-identity-logo')),
    );
    final listTop = tester
        .getTopLeft(find.byKey(const ValueKey('mobile-content-panel')))
        .dy;
    shell.openTopic(
      const Topic(id: 7, title: 'Shared topic card', slug: 'shared-topic-card'),
    );
    await tester.pumpAndSettle();

    for (final cancel in [true, false]) {
      final handle = find.byKey(const ValueKey('sheet-drag-handle'));
      final origin = tester.getCenter(handle.last);
      final gesture = await tester.startGesture(origin);
      await gesture.moveBy(const Offset(0, 20));
      for (final fraction in [.25, .5, .9]) {
        await gesture.moveTo(
          origin + Offset(0, phone.height * fraction),
          timeStamp: Duration(milliseconds: (fraction * 1000).round()),
        );
        await tester.pump();
        final row = find.byKey(const ValueKey('topic-card-7'));
        expect(tester.getTopLeft(row).dy, greaterThan(logo.bottom));
        await _captureChrome(tester, 'topic-pull-$cancel-$fraction');
      }
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isTopic, cancel);
    }
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('mobile-content-panel'))).dy,
      listTop,
    );
    expect(tester.takeException(), isNull);
  });

  _mobileTest('edge swipes cover the full mobile navigation surface', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(tester);
    shell.pushContent(
      const ContentRoute(
        destination: PageDestination(CorePage.users),
        title: 'Users',
        icon: DIcons.user,
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.getRect(find.byKey(const ValueKey('mobile-root')));
    final header = tester.getRect(_header);
    final bar = tester.getRect(_bar);
    final page = tester.getRect(
      find.byKey(const ValueKey('mobile-content-panel')),
    );
    for (final y in [
      page.center.dy,
      surface.top + 1,
      header.center.dy,
      page.top + 1,
      page.bottom - 1,
      bar.center.dy,
      surface.bottom - 1,
    ]) {
      for (final back in [true, false]) {
        final live = find.byKey(const ValueKey('mobile-content-panel'));
        final origin = tester.getTopLeft(live);
        final gesture = await tester.startGesture(
          Offset(
            back
                ? surface.left + (y < surface.top + 56 ? 80 : 1)
                : surface.right - 1,
            y,
          ),
        );
        await gesture.moveBy(
          Offset(back ? 120 : -120, 0),
          timeStamp: const Duration(milliseconds: 200),
        );
        await tester.pump();
        final left = tester.getTopLeft(live).dx;
        if (back) {
          expect(left - origin.dx, closeTo(120, .001), reason: 'Back at $y');
        } else {
          // The inset shrinks with the background page while its outer
          // viewport stays fixed, keeping a visible gutter at every edge.
          expect(left, closeTo(surface.left, .001), reason: 'Forward at $y');
        }
        expect(tester.getRect(_header), header);
        expect(tester.getRect(_bar), bar);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, back ? 'latest' : 'users');
      }
    }
    shell.handleBack();
    await tester.pumpAndSettle();
    for (final y in [surface.top + 1, surface.top + 55]) {
      await tester.dragFrom(Offset(surface.left + 1, y), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      expect(_header, findsNothing);
      await tester.dragFrom(
        Offset(surface.right - 1, y),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
      expect(tester.getRect(_header), header);
      expect(tester.getRect(_bar), bar);
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest('sidebar header and container follow and reverse the reveal', (
    tester,
  ) async {
    await _loadChromeCaptureFonts(tester);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(tester);
    if (const bool.fromEnvironment('captureMobileChrome')) {
      await shell.forumSettings.setThemeMode(_site, AppThemeMode.dark);
      await shell.forumSettings.setThemes(
        _site,
        ForumThemePreferences.preset('dracula'),
      );
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.lato,
          interfaceFont: ForumFont.lato,
        ),
      );
      await tester.pumpAndSettle();
    }
    final header = tester.getRect(_header);
    final panel = find.byKey(const ValueKey('mobile-content-panel'));
    final resting = tester.getRect(panel);
    final page = tester.element(panel);
    final gesture = await tester.startGesture(Offset(1, header.top + 12));
    var step = 0;
    for (final fraction in [.2, .6, .35]) {
      await gesture.moveTo(
        Offset(1 + phone.width * fraction, header.top + 12),
        timeStamp: Duration(milliseconds: ++step * 200),
      );
      await tester.pump();
      expect(
        tester.getRect(_header).top,
        closeTo(header.top - header.height * fraction, .01),
      );
      expect(
        tester.getRect(panel).top,
        closeTo(resting.top - header.height * fraction, .01),
      );
      expect(
        tester.getRect(panel).height,
        closeTo(resting.height + header.height * fraction, .01),
      );
      expect(tester.getRect(panel).bottom, closeTo(resting.bottom, .01));
      expect(tester.getRect(_header).left, header.left);
      expect(tester.getRect(_header).width, header.width);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('mobile-header-opacity')),
            )
            .opacity,
        closeTo(1 - fraction, .001),
      );
      await _captureChrome(tester, 'sidebar-reveal-$fraction');
      final held = tester.getRect(panel);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(panel), held);
    }
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.getRect(_header), header);
    expect(tester.getRect(panel), resting);
    expect(tester.element(panel), same(page));

    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    await _toggleNavigation(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.descendant(of: _header, matching: find.text('Latest topics')),
      findsOneWidget,
    );
    final closingHeader = tester.getRect(_header);
    final closingPanel = tester.getRect(panel);
    expect(closingHeader.top, greaterThan(header.top - header.height));
    expect(closingHeader.top, lessThan(header.top));
    expect(closingHeader.left, header.left);
    expect(closingHeader.width, header.width);
    final reveal = (header.top - closingHeader.top) / header.height;
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('mobile-header-opacity')))
          .opacity,
      closeTo(1 - reveal, .001),
    );
    expect(closingPanel.top, closeTo(closingHeader.bottom + 6, .01));
    expect(closingPanel.bottom, closeTo(resting.bottom, .01));
    await _captureChrome(tester, 'sidebar-toggle-closing');
    await tester.pumpAndSettle();
    expect(tester.getRect(_header), header);
    expect(tester.getRect(panel), resting);
    expect(tester.element(panel), same(page));
    if (const bool.fromEnvironment('captureMobileChrome')) {
      for (final direction in ['open', 'close']) {
        await _captureChrome(tester, 'sidebar-toggle-$direction-00');
        await _toggleNavigation(tester);
        await tester.pump();
        for (var frame = 1; frame <= 10; frame++) {
          await tester.pump(const Duration(milliseconds: 30));
          await _captureChrome(
            tester,
            'sidebar-toggle-$direction-${frame.toString().padLeft(2, '0')}',
          );
        }
        await tester.pumpAndSettle();
      }
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'reduced motion keeps sidebar header and container changes instant',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      await shell.appSettings.setReduceMotion(true);
      await tester.pumpAndSettle();
      final header = tester.getRect(_header);
      final panel = find.byKey(const ValueKey('mobile-content-panel'));
      final resting = tester.getRect(panel);
      final gesture = await tester.startGesture(Offset(1, header.top + 12));
      await gesture.moveBy(
        const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump();
      expect(tester.getRect(_header), header);
      expect(tester.getRect(panel), resting);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      expect(_header, findsNothing);
      await _toggleNavigation(tester);
      await tester.pumpAndSettle();
      expect(tester.getRect(_header), header);
      expect(tester.getRect(panel), resting);
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('sidebar fades in for swipes and programmatic opens', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    double sidebarOpacity() => tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.byType(InstanceRail),
            matching: find.byType(Opacity),
          ),
        )
        .fold(1, (opacity, widget) => opacity * widget.opacity);

    const start = Offset(1, 400);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(
      const Offset(40, 0),
      timeStamp: const Duration(milliseconds: 200),
    );
    await tester.pump();
    var step = 1;
    for (final (progress, opacity) in <(double, Matcher)>[
      (0, equals(0)),
      (.02, inExclusiveRange(0, .05)),
      (.5, inExclusiveRange(.1, .5)),
      (.9, greaterThan(.5)),
      (.3, inExclusiveRange(0, .3)),
      (0, equals(0)),
    ]) {
      await gesture.moveTo(
        start + Offset(phone.width * progress, 0),
        timeStamp: Duration(milliseconds: ++step * 200),
      );
      await tester.pump();
      expect(sidebarOpacity(), opacity, reason: 'reveal $progress');
    }
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);

    await _toggleNavigation(tester);
    await tester.pump();
    expect(sidebarOpacity(), 0);
    await tester.pump(const Duration(milliseconds: 80));
    expect(sidebarOpacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(sidebarOpacity(), 1);
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('outgoing sidebar fades before a return finishes and reverses', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    await _toggleNavigation(tester);
    await tester.pumpAndSettle();
    final start = Offset(phone.width - 1, 400);
    final gesture = await tester.startGesture(start);
    var step = 0;
    for (final progress in [.4, .9, .5]) {
      await gesture.moveTo(
        start - Offset(phone.width * progress, 0),
        timeStamp: Duration(milliseconds: ++step * 200),
      );
      await tester.pump();
      final opacity = tester
          .widget<Opacity>(
            find.byKey(const ValueKey('history-live-sidebar-opacity')),
          )
          .opacity;
      expect(opacity, closeTo((1 - progress) * (1 - progress), .001));
      if (progress == .9) expect(opacity, lessThan(.02));
    }
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('history-live-sidebar-opacity')),
          )
          .opacity,
      1,
    );
    await _toggleNavigation(tester);
    await tester.pump();
    await tester.pump(DMotion.change * .8);
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('history-outgoing-sidebar-opacity')),
          )
          .opacity,
      lessThan(.02),
    );
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'sidebar return preserves the rounded page edge and final colors',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      final sample = Offset(phone.width - 40, phone.height - 180);
      Future<List<int>> pixelAt(Offset sample) async {
        late List<int> color;
        await tester.runAsync(() async {
          final builder = ui.SceneBuilder();
          tester.binding.renderViews.first.debugLayer!.addToScene(builder);
          final scene = builder.build();
          final image = await scene.toImage(
            phone.width.toInt(),
            phone.height.toInt(),
          );
          final pixels = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final offset =
              (sample.dy.floor() * image.width + sample.dx.floor()) * 4;
          color = List.generate(
            3,
            (channel) => pixels!.getUint8(offset + channel),
          );
          image.dispose();
          scene.dispose();
        });
        return color;
      }

      for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
        await shell.forumSettings.setThemeMode(_site, mode);
        await tester.pumpAndSettle();
        for (final tab in ['panel/chat', 'topics']) {
          await _tapDockTab(tester, tab);
          final logoSample = tester.getCenter(
            find.byKey(const ValueKey('mobile-forum-picker')),
          );
          final resting = await pixelAt(sample);
          final restingLogo = await pixelAt(logoSample);
          await _toggleNavigation(tester);
          await tester.pumpAndSettle();
          final gesture = await tester.startGesture(
            Offset(phone.width - 1, 400),
          );
          await gesture.moveBy(
            Offset(-phone.width * .53, 0),
            timeStamp: const Duration(milliseconds: 200),
          );
          await tester.pump();
          await _captureChrome(
            tester,
            'sidebar-surface-${mode.name}-$tab-midway'.replaceAll('/', '-'),
          );
          if (tab == 'panel/chat' && mode == AppThemeMode.dark) {
            final sidebarBeforePageEdge = await pixelAt(const Offset(186, 34));
            final sidebarAbovePageCorner = await pixelAt(const Offset(191, 34));
            for (var channel = 0; channel < 3; channel++) {
              expect(
                sidebarAbovePageCorner[channel],
                closeTo(sidebarBeforePageEdge[channel], 2),
                reason: 'The sidebar is continuous above the incoming corner',
              );
            }
          }
          await gesture.moveBy(
            Offset(-phone.width * .469, 0),
            timeStamp: const Duration(milliseconds: 400),
          );
          await tester.pump();
          final arriving = await pixelAt(sample);
          final arrivingLogo = await pixelAt(logoSample);
          await _captureChrome(
            tester,
            'sidebar-surface-${mode.name}-$tab-arriving'.replaceAll('/', '-'),
          );
          await gesture.up();
          await tester.pumpAndSettle();
          final arrived = await pixelAt(sample);
          final arrivedLogo = await pixelAt(logoSample);
          await _captureChrome(
            tester,
            'sidebar-surface-${mode.name}-$tab-arrived'.replaceAll('/', '-'),
          );
          expect(shell.mobileNavigation.sidebarOpen, isFalse);
          expect(arrived, resting);
          expect(arrivedLogo, restingLogo);
          for (var channel = 0; channel < 3; channel++) {
            expect(
              arriving[channel],
              closeTo(arrived[channel], 1),
              reason:
                  '$tab ${mode.name} surface changes when the swipe commits',
            );
            expect(
              arrivingLogo[channel],
              closeTo(arrivedLogo[channel], 1),
              reason:
                  '$tab ${mode.name} forum logo changes when the swipe commits',
            );
          }
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('returning from the sidebar paints the tab bar above the page', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await pumpMobileShellFixture(tester);
    for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
      await shell.forumSettings.setThemeMode(_site, mode);
      await tester.pumpAndSettle();
      final bar = tester.getRect(_bar);
      final travel = DMobileDockGeometry.of(tester.element(_bar)).footerExtent;
      final surface = find.byKey(const ValueKey('mobile-dock-surface'));
      final fill =
          (tester.widget<AnimatedContainer>(surface).decoration
                  as BoxDecoration)
              .color!;
      shell.toggleMobileSidebar();
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(Offset(phone.width - 1, 400));
      await gesture.moveBy(
        Offset(-phone.width * .5, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump();
      final sample = Offset(phone.width * .75, bar.top + travel * .5 + 8);
      expect(tester.getRect(_bar).contains(sample), isTrue);
      await tester.runAsync(() async {
        final builder = ui.SceneBuilder();
        tester.binding.renderViews.first.debugLayer!.addToScene(builder);
        final scene = builder.build();
        final image = await scene.toImage(
          phone.width.toInt(),
          phone.height.toInt(),
        );
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final offset =
            (sample.dy.floor() * image.width + sample.dx.floor()) * 4;
        expect(
          List.generate(3, (channel) => pixels!.getUint8(offset + channel)),
          [
            (fill.r * 255).round(),
            (fill.g * 255).round(),
            (fill.b * 255).round(),
          ],
          reason:
              'The incoming page must paint below the tab bar (${mode.name})',
        );
        image.dispose();
        scene.dispose();
      });
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest(
    'sidebar swipe moves the tab bar with the finger in both directions',
    (tester) async {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await pumpMobileShellFixture(tester);
      final header = tester.getRect(_header);
      final bar = tester.getRect(_bar);
      final page = tester.getSize(
        find.byKey(const ValueKey('mobile-content-panel')),
      );
      final travel = DMobileDockGeometry.of(tester.element(_bar)).footerExtent;

      for (final opening in [true, false]) {
        for (final cancel in [true, false]) {
          final start = Offset(
            opening ? 1 : phone.width - 1,
            opening ? header.top + 12 : 400,
          );
          final gesture = await tester.startGesture(start);
          var step = 0;
          for (final fraction in [.2, .6, .35]) {
            await gesture.moveTo(
              start + Offset(phone.width * fraction * (opening ? 1 : -1), 0),
              timeStamp: Duration(milliseconds: ++step * 200),
            );
            await tester.pump();
            final hidden = opening ? fraction : 1 - fraction;
            expect(
              tester.getTopLeft(_bar).dy,
              closeTo(bar.top + travel * hidden, .01),
            );
            expect(tester.getRect(_bar).left, bar.left);
            expect(tester.getRect(_header).left, closeTo(header.left, .01));
            expect(
              tester.getRect(_header).top,
              closeTo(header.top - header.height * hidden, .01),
            );
            if (opening) {
              expect(
                tester.getSize(
                  find.byKey(const ValueKey('mobile-content-panel')),
                ),
                Size(page.width, page.height + header.height * fraction),
              );
              expect(
                tester.getRect(_header).top,
                closeTo(header.top - header.height * fraction, .01),
              );
            }
            // Holding the finger still must hold the bar at the same position.
            final held = tester.getRect(_bar);
            await tester.pump(const Duration(milliseconds: 100));
            expect(tester.getRect(_bar), held);
          }
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          final open = cancel ? !opening : opening;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 32));
          final settlingTop = tester.getTopLeft(_bar).dy;
          final releaseTop = bar.top + travel * (opening ? .35 : .65);
          if (open) {
            expect(settlingTop, greaterThan(releaseTop));
            expect(settlingTop, lessThan(bar.top + travel));
          } else {
            expect(settlingTop, lessThan(releaseTop));
            expect(settlingTop, greaterThan(bar.top));
          }
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.sidebarOpen, open);
          if (open) {
            expect(_bar, findsNothing);
          } else {
            expect(tester.getRect(_bar), bar);
          }
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  _mobileTest('content swipes open navigation across mobile root tabs', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      board: boardFixtureJson(),
    );
    final header = tester.getRect(_header);
    for (final tab in [
      'topics',
      'destination/user-bookmarks',
      'panel/chat',
      'destination/boards',
      'messages',
      'users',
    ]) {
      await _tapDockTab(tester, tab);
      expect(shell.mobileNavigation.tab.name, tab);
      expect(shell.canPopContent, isFalse);
      final history = shell.mobileNavigation.historyId;
      final visit = shell.mobileNavigation.entryId;
      final content = shell.currentContent;
      final panel = tester.element(
        find.byKey(const ValueKey('mobile-content-panel')),
      );
      final navigationPage = find.byKey(
        const ValueKey('mobile-navigation-page'),
        skipOffstage: false,
      );
      final navigationElement = tester.element(navigationPage);
      expect(find.byType(InstanceRail), findsNothing);

      final open = await tester.startGesture(const Offset(160, 400));
      await open.moveBy(
        const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump();
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
      expect(find.byType(InstanceRail), findsOneWidget);
      expect(find.text('Forum'), findsOneWidget);
      expect(tester.element(navigationPage), same(navigationElement));
      expect(tester.getRect(_header).left, closeTo(header.left, .01));
      await open.up();
      await tester.pump();
      await tester.pump(DMotion.change);
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      expect(find.byKey(const ValueKey('history-incoming-tab')), findsNothing);
      expect(find.byKey(const ValueKey('history-outgoing-tab')), findsNothing);
      expect(tester.element(navigationPage), same(navigationElement));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.sidebarOpen, isTrue, reason: tab);
      expect(find.byType(InstanceRail), findsOneWidget);
      expect(_bar, findsNothing);

      final page = tester.getRect(
        find.byKey(const ValueKey('mobile-navigation-page')),
      );
      final close = await tester.startGesture(Offset(page.right - 4, 400));
      await close.moveBy(
        const Offset(-120, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump();
      expect(shell.mobileNavigation.sidebarOpen, isTrue);
      final preview = find.byKey(const ValueKey('history-frame-preview'));
      expect(preview, findsOneWidget);
      expect(tester.getSize(preview).height, phone.height);
      expect(tester.getRect(_header).left, header.left);
      expect(tester.getRect(_header).top, lessThan(header.top));
      await close.up();
      await tester.pump();
      await tester.pump(DMotion.change);
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
      expect(find.byKey(const ValueKey('history-incoming-tab')), findsNothing);
      expect(find.byKey(const ValueKey('history-outgoing-tab')), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.element(navigationPage), same(navigationElement));
      expect(shell.mobileNavigation.sidebarOpen, isFalse, reason: tab);
      expect(shell.mobileNavigation.tab.name, tab);
      expect(shell.mobileNavigation.historyId, same(history));
      expect(shell.mobileNavigation.entryId, same(visit));
      expect(shell.currentContent, same(content));
      expect(shell.canPopContent, isFalse);
      expect(shell.canForwardContent, isFalse);
      expect(
        tester.element(find.byKey(const ValueKey('mobile-content-panel'))),
        same(panel),
      );
      _expectPage();
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest('rail stays inside the viewport during swipes', (tester) async {
    final shell = await pumpMobileShellFixture(
      tester,
      size: const Size(320, 844),
    );
    for (final width in [320.0, 600.0]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpAndSettle();
      final header = tester.getRect(_header);

      void expectRailInsideViewport() {
        for (final finder in [
          find.byType(InstanceRail),
          find.byKey(const ValueKey('add-instance-rail-button')),
        ]) {
          final box = tester.renderObject<RenderBox>(finder);
          final left = box.localToGlobal(Offset.zero).dx;
          final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
          expect(left, greaterThanOrEqualTo(-.001));
          expect(right, lessThan(width));
        }
        expect(tester.getRect(_header).left, header.left);
      }

      for (final open in [true, false]) {
        for (final cancel in [true, false]) {
          final gesture = await tester.startGesture(
            Offset(open ? 1 : width - 1, open ? header.top + 12 : 400),
          );
          for (final fraction in [.1, .45, .8]) {
            await gesture.moveTo(
              Offset(
                open ? 1 + width * fraction : width - 1 - width * fraction,
                open ? header.top + 12 : 400,
              ),
            );
            await tester.pump();
            expectRailInsideViewport();
          }
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.sidebarOpen, cancel ? !open : open);
        }
      }
      expect(tester.takeException(), isNull);
    }
  });

  _mobileTest('rail swipes preserve Back and Forward visits', (tester) async {
    final shell = await pumpMobileShellFixture(tester);
    final root = shell.mobileNavigation.entryId;
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    final topic = shell.mobileNavigation.entryId;
    final page = tester.getRect(
      find.byKey(const ValueKey('mobile-content-panel')),
    );
    Future<void> swipe(bool right, {bool sidebar = false}) async {
      final gesture = await tester.startGesture(
        Offset(
          right ? page.right - 4 : page.left + 4,
          sidebar ? tester.getRect(_header).top + 12 : 400,
        ),
      );
      await gesture.moveBy(
        Offset(right ? -120 : 120, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump();
      if (right && shell.mobileNavigation.sidebarOpen) {
        expect(
          find.byKey(const ValueKey('history-frame-preview')),
          findsOneWidget,
        );
      } else if (right) {
        expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.mobileNavigation.entryId, same(root));
    expect(shell.currentContent?.id, 'latest');
    expect(shell.canForwardContent, isTrue);
    await swipe(false, sidebar: true);
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    await swipe(true);
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.mobileNavigation.entryId, same(root));
    expect(shell.currentContent?.id, 'latest');
    expect(shell.canForwardContent, isTrue);
    await swipe(true);
    expect(shell.mobileNavigation.entryId, same(topic));
    expect(shell.currentContent?.topicId, 7);

    shell.toggleMobileSidebar();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    await swipe(true);
    expect(shell.mobileNavigation.sidebarOpen, isFalse);
    expect(shell.mobileNavigation.entryId, same(topic));
    expect(shell.currentContent?.topicId, 7);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('short and cancelled rail swipes retain the current surface', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    final visit = shell.mobileNavigation.entryId;
    final page = tester.getRect(
      find.byKey(const ValueKey('mobile-content-panel')),
    );
    for (final open in [false, true]) {
      if (open) {
        await _toggleNavigation(tester);
        await tester.pumpAndSettle();
      }
      for (final cancel in [false, true]) {
        final gesture = await tester.startGesture(
          Offset(
            open ? page.right - 4 : page.left + 4,
            open ? 400 : tester.getRect(_header).top + 12,
          ),
        );
        await gesture.moveBy(
          Offset(open ? -30 : 30, 0),
          timeStamp: const Duration(milliseconds: 400),
        );
        await tester.pump();
        if (cancel) {
          await gesture.cancel();
        } else {
          await gesture.up();
        }
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.sidebarOpen, open);
        expect(shell.mobileNavigation.entryId, same(visit));
      }
    }
    expect(tester.takeException(), isNull);
  });

  _mobileTest('chat badge updates retain mobile sidebar roots and previews', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    final shell = await pumpMobileShellFixture(
      tester,
      onApi: (value) => api = value,
    );
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    final sidebars = find
        .byType(InstanceSidebar, skipOffstage: false)
        .evaluate()
        .toList();
    expect(sidebars, isNotEmpty);
    final preview = tester
        .widget<MobileHistoryGestures>(find.byType(MobileHistoryGestures))
        .navigationPreview;
    final rebuilt = <Element>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (sidebars.contains(element)) rebuilt.add(element);
      previous?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    api.chatChannelsBySite[_site] = const ChatChannels(
      public: [
        ChatChannel(
          id: 9,
          title: 'General',
          kind: ChatChannelKind.category,
          membership: ChatMembership(following: true),
          tracking: ChatTracking(unreadCount: 3),
        ),
      ],
    );
    await shell.chat.loadChannels(_site, force: true);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-mobile-unread-badge')),
      findsOneWidget,
    );
    expect(
      rebuilt,
      isEmpty,
      reason: 'A dock badge must not rebuild retained sidebar roots',
    );
    expect(
      tester
          .widget<MobileHistoryGestures>(find.byType(MobileHistoryGestures))
          .navigationPreview,
      same(preview),
    );
    api.chatChannelsBySite[_site] = const ChatChannels(
      public: [
        ChatChannel(
          id: 9,
          title: 'Updated General',
          kind: ChatChannelKind.category,
          membership: ChatMembership(following: true),
          tracking: ChatTracking(unreadCount: 3),
        ),
      ],
    );
    await shell.chat.loadChannels(_site, force: true);
    await tester.pumpAndSettle();
    await _tapDockTab(tester, 'panel/chat');
    expect(find.text('Updated General', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('topic feed refreshes redraw the list without the chrome', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(tester);
    expect(shell.currentFeedId, 'latest');
    var shellNotifications = 0;
    void countShellNotification() => shellNotifications++;
    shell.addListener(countShellNotification);
    addTearDown(() => shell.removeListener(countShellNotification));
    var feedNotifications = 0;
    void countFeedNotification() => feedNotifications++;
    shell.topicFeeds.addListener(countFeedNotification);
    addTearDown(() => shell.topicFeeds.removeListener(countFeedNotification));

    // The header and bar are render-object elements, which report no rebuild
    // of their own; a rebuilt root shows up in the components beneath them.
    Iterable<Element> subtree(Finder root) => find
        .descendant(of: root, matching: find.byWidgetPredicate((_) => true))
        .evaluate();
    final dockItems = find.byType(DMobileDockItem).evaluate().toList();
    expect(dockItems, isNotEmpty);
    final panels = find
        .byType(InstanceSidebar, skipOffstage: false)
        .evaluate()
        .toList();
    expect(panels, isNotEmpty);
    final chrome = {
      ...subtree(_header),
      ...subtree(_bar),
      ...dockItems,
      ...panels,
      tester.element(find.byType(MobileHistoryGestures)),
    };
    final list = tester.element(find.byType(TopicListView));
    final rebuilt = <Element>{};
    final previousRebuildCallback = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      rebuilt.add(element);
      previousRebuildCallback?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previousRebuildCallback);

    final refresh = shell.loadFeed('latest', force: true);
    await tester.pump();
    await refresh;
    await tester.pump();

    expect(feedNotifications, greaterThan(0));
    expect(shellNotifications, 0);
    expect(rebuilt, contains(list));
    expect(rebuilt.intersection(chrome), isEmpty);
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('tablet retains mobile navigation with no desktop tab strip', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, size: const Size(1024, 768));
    expect(_bar, findsOneWidget);
    expect(find.byType(ShellTitleBar), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mobile-mode-topics')));
    await tester.pumpAndSettle();
    _expectPage();
    expect(find.byKey(const ValueKey('topic-card-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  _mobileTest('composer category and tag pickers use phone sheets', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      sidebarCategories: const [
        TopicCategory(
          id: 42,
          name: 'Support',
          slug: 'support',
          color: '0088cc',
          permission: 1,
        ),
      ],
    );
    final topics = find.byKey(const ValueKey('mobile-content-panel'));
    final before = tester.getRect(topics);
    final composerSheet = find.byKey(const ValueKey('composer-mobile-sheet'));
    await tester.tap(find.byKey(const ValueKey('mobile-new-topic')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final enteringTop = tester.getTopLeft(composerSheet).dy;
    expect(tester.getRect(topics), before);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(composerSheet).dy, lessThan(enteringTop));
    expect(tester.getRect(topics), before);

    await _loadChromeCaptureFonts(tester);
    await tester.pumpAndSettle();
    final category = find.byKey(const ValueKey('composer-category'));
    await tester.tap(category);
    await tester.pumpAndSettle();
    await _captureChrome(tester, 'composer-category-picker');
    final categorySheet = find.ancestor(
      of: find.byKey(const ValueKey('category-selector-query')),
      matching: find.byType(DSheetContent),
    );
    expect(categorySheet, findsOneWidget);
    await tester.tap(
      find.descendant(of: categorySheet, matching: find.text('Support')),
    );
    await tester.pumpAndSettle();
    expect(shell.visibleComposer!.categoryId, 42);

    await tester.tap(find.byKey(const ValueKey('composer-tags')));
    await tester.pumpAndSettle();
    final option = find.byKey(
      const ValueKey(('tag-selector-option', 'show-and-tell')),
    );
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(shell.visibleComposer!.tags.single.name, 'show-and-tell');
    await _captureChrome(tester, 'composer-tag-picker');
    expect(option, findsNothing);
    expect(
      find.descendant(
        of: find.byType(DSheetFooter),
        matching: find.byType(DComboboxChip<TopicTag>),
      ),
      findsOneWidget,
    );
    final footer = find.byType(DSheetFooter);
    expect(
      find.descendant(of: footer, matching: find.text('show-and-tell')),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Remove show-and-tell'));
    await tester.pumpAndSettle();
    expect(shell.visibleComposer!.tags, isEmpty);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('the search button counts additional topic filters', (
    tester,
  ) async {
    await _loadChromeCaptureFonts(tester);
    final shell = await pumpMobileShellFixture(tester);
    final badge = find.byKey(const ValueKey('mobile-search-filter-count'));
    expect(badge, findsNothing);
    await shell.applyTopicListFilterQuery('tag:show-and-tell');
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    await shell.applyTopicListFilterQuery('tag:show-and-tell status:open');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: badge, matching: find.text('1')),
      findsOneWidget,
    );
    await _captureChrome(tester, 'search-filter-count');
    await shell.applyTopicListFilterQuery('');
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    expect(tester.takeException(), isNull);
  });

  _mobileTest('narrow large text keeps settings and keyboard search usable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await pumpMobileShellFixture(
      tester,
      size: const Size(320, 720),
    );
    await tester.tap(_notifications);
    await tester.pumpAndSettle();
    expect(find.byType(UserMenuPanel), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(UserMenuPanel), findsNothing);
    expect(shell.canPopContent, isFalse);
    await _tapDockTab(tester, 'panel/chat');
    await _selectChatOrder(tester, 'Newest');
    expect(
      find.byKey(const ValueKey('chat-inbox-threads-card')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mobile-new-topic')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('forum-identity-logo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('forum-identity-logo')));
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.topics);
    await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
    await tester.pumpAndSettle();
    final sheet = find.ancestor(
      of: find.byKey(ForumSearch.panelKey),
      matching: find.byType(DSheetContent),
    );
    expect(sheet, findsOneWidget);
    expect(
      find.byKey(const ValueKey('global-search-filters-fold')),
      findsNothing,
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(ForumSearch.panelKey)).bottom,
      lessThanOrEqualTo(440.01),
    );
    expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
  });
}
