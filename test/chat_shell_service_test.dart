import 'dart:ui' show Rect;

import 'package:discourse_native/src/data/store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/core_plugin_host.dart';
import 'package:discourse_native/src/plugin_api/global_search.dart';
import 'package:discourse_native/src/plugin_api/plugin_manifest.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_controller.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _site = 'https://meta.discourse.org';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'core feed keys do not activate chat or prevent entering its extension',
    () async {
      final fixture = await _fixture(
        channels: ChatChannels(public: [_channel(9)]),
      );
      addTearDown(fixture.dispose);
      fixture.host.pushContent(
        const ContentRoute(
          destination: FeedDestination(
            key: 'chat-c-9',
            sourcePath: '/latest.json',
            mode: TopicListMode.latest,
          ),
          title: 'Feed',
          icon: DIcons.list,
        ),
      );
      expect(fixture.shell.fullPageChatActive, isFalse);
      fixture.shell.setPageSearchWords(_site, 'chat-c-9', 'stale chat query');
      expect(fixture.host.pageSearchWords, isEmpty);
      expect(await fixture.shell.openQuote(_site, 9, 'A quote'), isNotNull);
      fixture.shell.openChannel(9);
      expect(
        fixture.host.currentContent!.destination,
        isA<ExtensionDestination>(),
      );
      expect(fixture.host.currentContent!.id, 'chat-c-9');
    },
  );

  test('page search words stay with the current site and route', () async {
    final fixture = await _fixture(
      channels: ChatChannels(public: [_channel(9)]),
    );
    addTearDown(fixture.dispose);
    fixture.shell.openSearch();
    fixture.shell.setPageSearchWords(_site, ChatRoute.searchRouteId, 'needle');
    fixture.shell.setPageSearchWords(
      'https://other.example',
      ChatRoute.searchRouteId,
      'foreign',
    );
    fixture.shell.setPageSearchWords(_site, 'other-route', 'foreign');
    expect(fixture.host.pageSearchWords, [
      (_site, ChatRoute.searchRouteId, 'needle'),
    ]);
    fixture.shell.openChannel(9);
    fixture.shell.setPageSearchWords(_site, ChatRoute.searchRouteId, 'stale');
    expect(fixture.host.pageSearchWords, hasLength(1));
  });

  test('forum tracking counts do not invalidate chat presentation', () async {
    final fixture = await _fixture(
      channels: ChatChannels(public: [_channel(9)]),
    );
    addTearDown(fixture.dispose);
    var changes = 0;
    fixture.shell.addListener(() => changes++);

    fixture.host.totals = chatNotificationTotals(
      topicTrackingUnread: 4,
      topicTrackingNew: 2,
    );
    fixture.host.instance = fixture.host.instance.copyWith(
      notificationTotals: fixture.host.totals,
    );
    fixture.host._changes.notifyListeners();
    expect(changes, 0);
    expect(fixture.shell.currentTotals!.topicTrackingUnread, 4);

    fixture.host.totals = chatNotificationTotals(available: false);
    fixture.host.instance = fixture.host.instance.copyWith(
      notificationTotals: fixture.host.totals,
    );
    fixture.host._changes.notifyListeners();
    expect(changes, 1);
    expect(fixture.shell.chatAvailable(_site), isFalse);
  });

  test(
    'unrelated host updates do not notify chat presentation listeners',
    () async {
      final fixture = await _fixture(
        channels: ChatChannels(public: [_channel(9)]),
      );
      addTearDown(fixture.dispose);
      var changes = 0;
      fixture.shell.addListener(() => changes++);

      fixture.host._changes.notifyListeners();
      fixture.host._changes.notifyListeners();
      expect(changes, 0);

      fixture.host.pushContent(
        ContentRoute.topic(topicId: 42, slug: 'topic', title: 'Topic'),
      );
      expect(changes, 1);
      fixture.host._changes.notifyListeners();
      expect(changes, 1);

      // Reader bounds move on every frame of a resize or dock drag, and no
      // chat surface is laid out from them.
      fixture.host.bounds.value = const Rect.fromLTWH(0, 0, 600, 800);
      fixture.host._changes.notifyListeners();
      expect(changes, 1);

      fixture.host.instance = fixture.host.instance.copyWith(
        title: 'Renamed forum',
      );
      fixture.host._changes.notifyListeners();
      expect(changes, 2);
    },
  );

  test('Chat links from every origin open the full-page channel', () async {
    for (final origin in [
      PluginLinkOrigin.direct,
      PluginLinkOrigin.newTab,
      PluginLinkOrigin.mainPanel,
      PluginLinkOrigin.secondaryPanel,
      PluginLinkOrigin.secondaryPanelNewTab,
    ]) {
      final fixture = await _fixture(
        channels: ChatChannels(public: [_channel(9)]),
      );
      addTearDown(fixture.dispose);
      expect(
        await fixture.shell.openPluginUrl('$_site/chat/c/-/9', origin: origin),
        isTrue,
      );
      expect(fixture.shell.fullPageChatActive, isTrue);
      expect(
        fixture.host.currentContent?.id,
        ChatRoute.channel(9).routeId,
        reason: origin.name,
      );
    }
  });

  test('the Chat shortcut opens a channel in the main content', () async {
    final fixture = await _fixture(
      channels: ChatChannels(public: [_channel(9)]),
    );
    addTearDown(fixture.dispose);
    await fixture.shell.openShortcut();
    expect(fixture.shell.fullPageChatActive, isTrue);
    expect(fixture.host.currentContent?.id, ChatRoute.channel(9).routeId);
  });

  test('the Chat shortcut opens Chats when there are no channels', () async {
    final fixture = await _fixture(channels: const ChatChannels());
    addTearDown(fixture.dispose);
    await fixture.shell.openShortcut();
    expect(fixture.host.currentContent?.id, ChatRoute.inboxRouteId);
  });

  for (final mode in [
    ChatSeparateSidebarMode.never,
    ChatSeparateSidebarMode.always,
  ]) {
    test(
      'header restores the last chat and forum routes in ${mode.wireName}',
      () async {
        final fixture = await _fixture(
          channels: ChatChannels(public: [_channel(9)]),
          sidebarMode: mode,
        );
        addTearDown(fixture.dispose);
        final forum = ContentRoute.topic(
          topicId: 42,
          slug: 'topic',
          title: 'Topic',
        );
        fixture.host.pushContent(forum);
        await fixture.shell.openHeaderShortcut();
        expect(fixture.host.currentContent?.id, 'chat-c-9');

        fixture.shell.openBrowseChannels();
        final browse = fixture.host.currentContent;
        expect(
          browse?.id,
          ChatRoute.inboxRouteId,
          reason: 'Channels are browsed in a panel over the Chats page',
        );
        expect(fixture.shell.channelPanelRequest.value?.siteUrl, _site);
        await fixture.shell.openHeaderShortcut();
        expect(
          fixture.host.currentContent,
          mode == ChatSeparateSidebarMode.never ? browse : forum,
        );

        fixture.host.pushContent(forum);
        await fixture.shell.openHeaderShortcut();
        expect(fixture.host.currentContent, browse);
      },
    );
  }

  test('header shortcuts follow the preferred web landing page', () async {
    for (final scenario in [
      (
        mobile: false,
        index: ChatPreferredIndex.channels,
        starred: false,
        threads: false,
        expected: ChatRoute.inboxRouteId,
      ),
      (
        mobile: true,
        index: ChatPreferredIndex.channels,
        starred: false,
        threads: false,
        expected: ChatRoute.channelsRouteId,
      ),
      (
        mobile: true,
        index: ChatPreferredIndex.channels,
        starred: true,
        threads: false,
        expected: ChatRoute.starredRouteId,
      ),
      (
        mobile: true,
        index: ChatPreferredIndex.directMessages,
        starred: false,
        threads: false,
        expected: ChatRoute.directMessagesRouteId,
      ),
      (
        mobile: false,
        index: ChatPreferredIndex.directMessages,
        starred: false,
        threads: false,
        expected: ChatRoute.directMessagesRouteId,
      ),
      (
        mobile: false,
        index: ChatPreferredIndex.myThreads,
        starred: false,
        threads: true,
        expected: ChatRoute.myThreadsRouteId,
      ),
    ]) {
      final fixture = await _fixture(
        channels: ChatChannels(
          public: [_channel(9, starred: scenario.starred)],
          hasThreads: scenario.threads,
        ),
        settings: ChatSettings(preferredIndex: scenario.index),
        lastChannelId: null,
      );
      addTearDown(fixture.dispose);
      await fixture.shell.openHeaderShortcut(mobile: scenario.mobile);
      expect(
        fixture.host.currentContent?.id,
        scenario.expected,
        reason: scenario.toString(),
      );
      // With no channel to return to, the web app lands on its channel
      // browser. Here that is the panel, asked for over the Chats page.
      expect(
        fixture.shell.channelPanelRequest.value != null,
        scenario.expected == ChatRoute.inboxRouteId,
      );
    }
  });

  test('a forum without public channels is shown its chats, with no panel '
      'asked for', () async {
    final fixture = await _fixture(
      channels: ChatChannels(public: [_channel(9)]),
      settings: const ChatSettings(publicChannelsEnabled: false),
    );
    addTearDown(fixture.dispose);
    fixture.shell.openBrowseChannels();
    expect(fixture.host.currentContent?.id, ChatRoute.inboxRouteId);
    expect(fixture.shell.channelPanelRequest.value, isNull);
  });
}

ChatChannel _channel(
  int id, {
  String title = 'Support',
  bool starred = false,
  bool muted = false,
  ChatTracking tracking = const ChatTracking(),
}) => ChatChannel(
  id: id,
  title: title,
  slug: title.toLowerCase(),
  kind: ChatChannelKind.category,
  membership: ChatMembership(following: true, starred: starred, muted: muted),
  tracking: tracking,
  threadingEnabled: true,
);

Future<_Fixture> _fixture({
  required ChatChannels channels,
  ChatSeparateSidebarMode sidebarMode = ChatSeparateSidebarMode.never,
  ChatSettings? settings,
  int? lastChannelId = 9,
}) async {
  final config = SiteConfig(
    plugins: PluginData.none.withValue(
      chatSettingsDataKey,
      settings ?? ChatSettings(separateSidebarMode: sidebarMode),
    ),
  );
  final user = DiscourseUser(
    id: 7,
    username: 'reader',
    plugins: PluginData.none.withValue(
      chatCurrentUserDataKey,
      ChatCurrentUser(
        hasChatEnabled: true,
        canDirectMessage: true,
        lastChannelId: lastChannelId,
      ),
    ),
  );
  final totals = chatNotificationTotals();
  final instance = DiscourseInstance(
    url: _site,
    title: 'Meta',
    user: user,
    notificationTotals: totals,
    config: config,
  );
  final api = FakeDiscourseApi(chatChannelsBySite: {_site: channels});
  final credentials = FakeApiCredentialReader()..keys[_site] = 'api-key';
  final store = Store();
  final chat = ChatController(
    api: api,
    requests: FakePluginRequestHost(credentials: credentials),
    store: store,
    currentUserFor: (_) => user,
    siteConfigFor: (_) => config,
  );
  await chat.loadChannels(_site);

  final host = _NavigationHost(instance: instance, totals: totals);
  final settingsListenable = ValueNotifier(config);
  final shell = ChatShellService(
    chat: chat,
    host: host,
    routeNavigation: host,
    openNewTopic: (_) async => OpenComposerResult.unavailable,
    store: store,
    postFlagCatalog: (_) => const [],
  );
  return _Fixture(
    chat: chat,
    host: host,
    shell: shell,
    settingsListenable: settingsListenable,
  );
}

final class _Fixture {
  const _Fixture({
    required this.chat,
    required this.host,
    required this.shell,
    required this.settingsListenable,
  });

  final ChatController chat;
  final _NavigationHost host;
  final ChatShellService shell;
  final ValueNotifier<SiteConfig> settingsListenable;

  void dispose() {
    shell.dispose();
    chat.dispose();
    settingsListenable.dispose();
    host.dispose();
  }
}

final class _NavigationHost
    implements PluginNavigationHost, PluginRouteNavigationHost {
  @override
  bool get desktopPanelsEnabled => false;
  _NavigationHost({required this.instance, required this.totals})
    : _contentStack = [
        ContentRoute.fromDestination(instance.defaultDestination),
      ];

  DiscourseInstance instance;
  NotificationTotals totals;
  final ValueNotifier<Rect?> bounds = ValueNotifier(null);
  final ChangeNotifier _changes = ChangeNotifier();
  List<ContentRoute> _contentStack;
  List<ContentRoute>? _mainPaneStack;
  List<ContentRoute>? _pluginPaneStack;
  bool _pluginPaneActive = false;
  bool _disposed = false;
  final pageSearchWords = <(String, String, String)>[];

  @override
  void openSearch(String siteUrl, GlobalSearchContext context) {}

  @override
  void setPageSearchWords(String siteUrl, String routeId, String words) {
    pageSearchWords.add((siteUrl, routeId, words));
  }

  @override
  Listenable get changes => _changes;

  @override
  List<DiscourseInstance> get instances => [instance];

  @override
  DiscourseInstance get currentInstance => instance;

  @override
  List<PluginRouteSite> get sites => [currentSite];

  @override
  PluginRouteSite get currentSite => PluginRouteSite(
    url: instance.url,
    title: instance.title,
    isConnected: instance.isConnected,
  );

  @override
  bool get forumActive => true;

  @override
  bool get isDisposed => _disposed;

  @override
  String? get activeTabId => null;

  @override
  ContentRoute? get currentContent => _contentStack.lastOrNull;

  @override
  List<ContentRoute> get contentStack => List.unmodifiable(_contentStack);

  @override
  NotificationTotals get currentTotals => totals;

  @override
  PluginVisibleTopicContext? get visibleTopicContext => null;

  @override
  Rect? get readerContentBounds => bounds.value;

  @override
  ValueListenable<Rect?> get readerContentBoundsListenable => bounds;

  @override
  void selectInstance(int index) {}

  void switchTo(DiscourseInstance next) {
    instance = next;
    _contentStack = [ContentRoute.fromDestination(next.defaultDestination)];
    _changes.notifyListeners();
  }

  @override
  void selectDestination(SidebarDestination destination) {
    _contentStack = [ContentRoute.fromDestination(destination)];
    _changes.notifyListeners();
  }

  @override
  void openPageTab(ContentRoute route) => pushContent(route, newTab: true);

  @override
  bool pushContent(
    ContentRoute route, {
    bool newTab = false,
    ForumPanel? panel,
    String? siteUrl,
    PluginLinkOrigin origin = PluginLinkOrigin.direct,
    void Function()? onNavigated,
    void Function(String tabId)? onOpened,
  }) {
    _contentStack = [..._contentStack, route];
    _changes.notifyListeners();
    onNavigated?.call();
    return true;
  }

  @override
  void openTopicPost({
    required String siteUrl,
    required int topicId,
    required int postNumber,
    bool highlight = false,
  }) => pushContent(
    ContentRoute.topic(
      topicId: topicId,
      slug: '',
      title: 'Topic',
      postNumber: postNumber,
    ),
  );

  @override
  void replaceCurrentContent(ContentRoute route) {
    _contentStack = [..._contentStack.take(_contentStack.length - 1), route];
    _changes.notifyListeners();
  }

  @override
  void showPluginContent() {}

  @override
  bool activatePluginPane(PluginId owner) {
    if (_pluginPaneActive) return _pluginPaneStack != null;
    _pluginPaneActive = true;
    _mainPaneStack = [..._contentStack];
    final pluginStack = _pluginPaneStack;
    if (pluginStack == null) return false;
    _contentStack = [...pluginStack];
    _changes.notifyListeners();
    return true;
  }

  @override
  void deactivatePluginPane(PluginId owner) {
    if (!_pluginPaneActive) return;
    _pluginPaneStack = [..._contentStack];
    _contentStack = [...?_mainPaneStack];
    _mainPaneStack = null;
    _pluginPaneActive = false;
    _changes.notifyListeners();
  }

  void dispose() {
    _disposed = true;
    bounds.dispose();
    _changes.dispose();
  }
}
