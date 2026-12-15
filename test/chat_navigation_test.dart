import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/forum_tab_store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/user_flair.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/plugin_ui_scope.dart';
import 'package:discourse_native/src/plugin_api/site_plugin_api.dart';
import 'package:discourse_native/src/plugins/chat/chat_api.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_controller.dart';
import 'package:discourse_native/src/plugins/chat/chat_direct_message_search.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_module.dart';
import 'package:discourse_native/src/plugins/chat/chat_my_threads_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_user_menu.dart';
import 'package:discourse_native/src/shell/adaptive_shell.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/desktop_panels.dart';
import 'package:discourse_native/src/shell/group_flair.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_presentation.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/bundled_plugins.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';

const String _site = 'https://meta.discourse.org';
const String _otherSite = 'https://other.example';
final DiscourseUser _user = DiscourseUser(
  id: 7,
  username: 'reader',
  name: 'Reader',
  plugins: PluginData.none.withValue(
    chatCurrentUserDataKey,
    const ChatCurrentUser(hasChatEnabled: true, canDirectMessage: true),
  ),
);

ChatChannel _channel(int id, {String title = 'Support'}) => ChatChannel(
  id: id,
  title: title,
  kind: ChatChannelKind.category,
  membership: const ChatMembership(following: true),
  tracking: const ChatTracking(),
  threadingEnabled: true,
);

/// A channel the reader was invited to but does not follow, so the followed
/// channel snapshot never lists it.
const ChatChannel _unlistedChannel = ChatChannel(
  id: 21,
  title: 'Invited',
  kind: ChatChannelKind.category,
  membership: ChatMembership(),
  tracking: ChatTracking(),
  threadingEnabled: true,
);

ChatThread _thread(int channelId, int threadId) {
  final originalMessageId = threadId == 3 ? 40 : threadId * 10;
  return ChatThread(
    id: threadId,
    channelId: channelId,
    status: 'open',
    replyCount: 1,
    lastMessageId: originalMessageId + 1,
    originalMessage: ChatThreadOriginalMessage(
      id: originalMessageId,
      channelId: channelId,
      author: const ChatMessageAuthor(id: 2, username: 'sam'),
      excerpt: 'Original message',
    ),
  );
}

const _aiFlair = UserFlair(
  groupId: 12,
  name: 'discourse_ai_users',
  url: 'discourse-ai',
);

const ChatThread _myThread = ChatThread(
  id: 3,
  channelId: 9,
  status: 'open',
  replyCount: 4,
  title: 'Support thread',
  tracking: ChatTracking(unreadCount: 2),
  preview: ChatThreadPreview(
    threadId: 3,
    replyCount: 4,
    lastReplyId: 44,
    lastReplyExcerpt: 'Latest answer',
    lastReplyUser: ChatMessageAuthor(
      id: 3,
      username: 'lee',
      name: 'Lee',
      flair: _aiFlair,
    ),
    participantCount: 3,
    participantUsers: [
      ChatMessageAuthor(id: 2, username: 'sam', name: 'Sam'),
      ChatMessageAuthor(id: 3, username: 'lee', name: 'Lee', flair: _aiFlair),
      ChatMessageAuthor(id: 4, username: 'kris', name: 'Kris'),
    ],
  ),
  originalMessage: ChatThreadOriginalMessage(
    id: 40,
    channelId: 9,
    author: ChatMessageAuthor(
      id: 2,
      username: 'sam',
      name: 'Sam',
      flair: _aiFlair,
    ),
    excerpt: 'Can someone check this?',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ShellController shell;
  late FakeDiscourseApi api;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    api = FakeDiscourseApi(
      user: _user,
      totals: chatNotificationTotals(),
      chatNotificationList: const [
        DiscourseNotification.test(
          id: 51,
          typeId: NotificationTypeId(40),
          title: 'Support thread',
          data: {
            'display_username': 'sam',
            'chat_channel_id': 9,
            'chat_thread_id': 3,
            'chat_message_id': 44,
          },
        ),
      ],
      feeds: const {'/latest.json': []},
      chatChannelsBySite: {
        _site: ChatChannels(
          public: [_channel(9)],
          direct: const [],
          hasThreads: true,
        ),
        _otherSite: ChatChannels(
          public: [_channel(12, title: 'Other support')],
          direct: const [],
        ),
      },
      chatChannelsById: const {21: _unlistedChannel},
      chatDirectMessageSearches: {
        'sam': ChatDirectMessageSearchResults(const [
          ChatDirectMessageUser(
            identifier: 'u-2',
            matchQuality: 1,
            enabled: true,
            username: 'sam',
            name: 'Sam',
          ),
        ]),
        'previous': ChatDirectMessageSearchResults(const [
          ChatDirectMessageChannel(
            identifier: 'c-56',
            matchQuality: 1,
            enabled: true,
            channel: ChatChannel(
              id: 56,
              title: 'Previous conversation',
              kind: ChatChannelKind.directMessage,
              membership: ChatMembership(following: true),
              tracking: ChatTracking(),
            ),
          ),
        ]),
        'team': ChatDirectMessageSearchResults(const [
          ChatDirectMessageGroup(
            identifier: 'g-8',
            matchQuality: 1,
            enabled: true,
            name: 'moderators',
            fullName: 'Moderators',
            memberCount: 3,
          ),
        ]),
      },
      directMessageChannelsByUsername: const {
        'sam': ChatChannel(
          id: 55,
          title: 'Sam',
          kind: ChatChannelKind.directMessage,
          users: [ChatUser(id: 2, username: 'sam', name: 'Sam')],
          membership: ChatMembership(following: true),
          tracking: ChatTracking(),
        ),
      },
      directMessageGroupChannel: const ChatChannel(
        id: 57,
        title: 'Triage crew',
        kind: ChatChannelKind.directMessage,
        isGroup: true,
        membership: ChatMembership(following: true),
        tracking: ChatTracking(),
      ),
      chatThreadsByKey: {
        FakeDiscourseApi.chatThreadKey(9, 3): _thread(9, 3),
        FakeDiscourseApi.chatThreadKey(9, 4): _thread(9, 4),
        FakeDiscourseApi.chatThreadKey(12, 7): _thread(12, 7),
        FakeDiscourseApi.chatThreadKey(21, 5): _thread(21, 5),
      },
      chatThreadPagesByOffset: {
        0: ChatThreadPage(threads: const [_myThread], channels: [_channel(9)]),
      },
      chatBrowsePagesByKey: {
        FakeDiscourseApi.chatBrowseKey(): ChatChannelBrowsePage(
          channels: [_channel(9)],
        ),
      },
      chatChannelThreadPagesByKey: {
        FakeDiscourseApi.chatChannelThreadPageKey(9, 0): ChatThreadPage(
          threads: [
            ChatThread(
              id: 3,
              channelId: 9,
              status: 'open',
              replyCount: 4,
              title: 'Support thread',
              lastMessageId: 44,
              tracking: const ChatTracking(unreadCount: 2),
              preview: ChatThreadPreview(
                threadId: 3,
                replyCount: 4,
                lastReplyId: 44,
                lastReplyAt: DateTime.utc(2026, 8, 24, 12),
                lastReplyExcerpt: 'Latest answer',
              ),
              originalMessage: const ChatThreadOriginalMessage(
                id: 40,
                channelId: 9,
                author: ChatMessageAuthor(id: 2, username: 'sam'),
                excerpt: 'Can someone check this?',
              ),
            ),
          ],
        ),
      },
    );
    final authenticator = FakeAuthenticator()
      ..keys[_site] = 'meta-key'
      ..keys[_otherSite] = 'other-key';
    shell = ShellController(
      plugins: installedPlugins,
      instanceStore: FakeInstanceStore([
        instance('meta.discourse.org').copyWith(
          user: _user,
          config: SiteConfig(
            plugins: PluginData.none.withValue(
              chatSettingsDataKey,
              const ChatSettings(searchEnabled: true),
            ),
          ),
        ),
        instance('other.example').copyWith(user: _user),
      ]),
      api: api,
      authenticator: authenticator,
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      ownsApi: false,
      pluginNotificationFeedRefreshDebounce: Duration.zero,
    );
    addTearDown(() async {
      shell.dispose();
      await shell.pluginTeardown;
    });
    await shell.load();
    // `load` starts account refresh in the background; let its Chat hydration
    // finish before a randomized widget test owns the runner's first frame.
    for (
      var attempt = 0;
      attempt < 20 && !shell.chat.channelsLoaded(_site);
      attempt++
    ) {
      await Future<void>.delayed(Duration.zero);
    }
  });

  group('Chat navigation', () {
    group('desktop panels', () {
      setUp(() => shell.desktopTopicTabs = true);

      test('threads reuse the active tab and its history', () {
        final mainId = shell.activeTabId;
        expect(shell.openChatChannel(9), isTrue);
        final channel = shell.activeTab!;
        expect(channel.id, mainId);

        shell.openChatThread(siteUrl: _site, channelId: 9, threadId: 3);
        final readerId = shell.activeTabId;
        expect(shell.activeTab?.panel, ForumPanel.main);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(readerId, channel.id);
        expect(shell.tabsForCurrentForum, hasLength(2));

        shell.createTab(panel: ForumPanel.secondary);
        final other = shell.activeTab;
        shell.selectTab(readerId!);
        shell.openChatThread(siteUrl: _site, channelId: 9, threadId: 4);
        expect(shell.activeTabId, readerId);
        expect(shell.currentContent?.id, 'chat-c-9-t-4');
        expect(shell.selectedTabIn(ForumPanel.main)?.id, channel.id);
        expect(shell.currentWorkspace?.tabById(other!.id), other);
        expect(shell.tabsForCurrentForum, hasLength(3));
        expect(shell.handleBack(canReturnToSidebar: false), isTrue);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.handleForward(), isTrue);
        expect(shell.currentContent?.id, 'chat-c-9-t-4');

        expect(shell.openChatChannel(9), isTrue);
        expect(shell.activeTabId, readerId);
        expect(shell.currentContent?.id, 'chat-c-9');
        expect(shell.tabsForCurrentForum, hasLength(3));
      });

      test(
        'explicit secondary channel links reuse the selected panel tab',
        () async {
          final original = shell.activeTab!;
          shell.createTab(panel: ForumPanel.secondary);
          final reader = shell.activeTab!;
          shell.selectTab(original.id);
          final service = shell.pluginSession.require(chatShellService);
          expect(
            await service.openPluginUrl(
              '$_site/chat/c/-/9',
              origin: PluginLinkOrigin.secondaryPanel,
            ),
            isTrue,
          );
          expect(shell.activeTab?.panel, ForumPanel.secondary);
          expect(shell.currentContent?.id, 'chat-c-9');
          expect(shell.selectedTabIn(ForumPanel.main)?.id, original.id);
          expect(shell.activeTabId, reader.id);
          expect(shell.tabsForCurrentForum, hasLength(3));
        },
      );

      test('leaving chat returns to the forum in the current tab', () {
        final originalId = shell.activeTabId;
        shell.openChatChannel(9);

        shell.deactivatePluginPane(chatPluginId);

        expect(shell.activeTabId, originalId);
        expect(shell.currentContent?.id, 'latest');
        expect(shell.tabsForCurrentForum, hasLength(2));
        expect(shell.handleBack(canReturnToSidebar: false), isTrue);
        expect(shell.currentContent?.id, 'chat-c-9');
      });

      test('channel thread lists reuse the channel tab', () {
        shell.openChatChannel(9);
        final channel = shell.activeTab;
        final service = shell.pluginSession.require(chatShellService);
        expect(
          service.openChannelThreads(siteUrl: _site, channelId: 9),
          isTrue,
        );
        expect(shell.tabsForCurrentForum, hasLength(2));
        expect(shell.activeTab?.panel, ForumPanel.main);
        expect(shell.activeTabId, channel!.id);
        expect(shell.currentContent?.id, ChatRoute.channelThreadsRouteId(9));
      });

      testWidgets('a channel and its thread render in independent panels', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        shell.openChatChannel(9);
        final channel = shell.activeTabId!;
        final service = shell.pluginSession.require(chatShellService);
        await service.openPluginUrl(
          '$_site/chat/c/-/9/t/3',
          origin: PluginLinkOrigin.secondaryPanel,
        );
        final thread = shell.activeTabId!;
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: const TopicPresentationPreferences(
                child: Scaffold(body: DesktopPanels()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ChatChannelView), findsOneWidget);
        expect(find.byType(ChatThreadView), findsOneWidget);
        final channelState = tester.element(find.byType(ChatChannelView));
        final threadState = tester.state(find.byType(ChatThreadView));
        shell.selectTab(channel);
        await tester.pumpAndSettle();
        expect(shell.selectedTabIn(ForumPanel.secondary)?.id, thread);
        expect(
          tester.element(find.byType(ChatChannelView)),
          same(channelState),
        );
        expect(tester.state(find.byType(ChatThreadView)), same(threadState));
        expect(tester.takeException(), isNull);
      });
    });

    group('plugin host integration', () {
      test(
        'opens a thread route and publishes its target message to the view handoff',
        () async {
          expect(
            shell.pluginSession.require(chatShellService),
            isNot(isA<ShellController>()),
          );
          expect(
            shell.pluginSession.require(chatBookmarkHostService),
            isNot(isA<ShellController>()),
          );
          expect(
            shell.pluginSession.require(chatNotificationHostService),
            isNot(isA<ShellController>()),
          );

          expect(await shell.openChatUrl('$_site/chat/c/-/9/t/3/44'), isTrue);

          expect(shell.destinationId, 'chat-c-9');
          expect(shell.contentStack.map((route) => route.id), [
            'chat-c-9',
            'chat-c-9-t-3',
          ]);
          expect(shell.currentContent?.title, 'Thread');
          expect(shell.currentContent?.subtitle, 'Support');
          expect(shell.chatNavigation.value?.siteUrl, _site);
          expect(
            shell.chatNavigation.value?.route,
            ChatRoute.thread(channelId: 9, threadId: 3),
          );
          expect(shell.chatNavigation.value?.messageId, 44);
        },
      );

      test('rejects foreign composer target namespaces', () {
        final composerHost = shell.pluginSession.require(
          chatComposerHostService,
        );
        const foreignTarget = ComposerTargetKind(
          owner: PluginId('foreign'),
          name: 'message',
        );

        expect(
          () => composerHost.buildComposer(
            const ComposerTargetRequest(
              kind: foreignTarget,
              siteUrl: _site,
              title: 'Foreign message',
            ),
          ),
          throwsA(
            isA<PluginInstallationException>().having(
              (error) => error.message,
              'message',
              allOf(contains('chat'), contains(foreignTarget.id)),
            ),
          ),
        );

        final composer = composerHost.buildComposer(
          const ComposerTargetRequest(
            kind: chatMessageComposerTarget,
            siteUrl: _site,
            title: 'Support',
            data: {chatComposerChannelId: 9},
          ),
        );
        expect(composer, isNotNull);
        final activeComposer = composer!;
        addTearDown(activeComposer.dispose);
        expect(
          (activeComposer.target as PluginComposerTarget).policy.kind,
          chatMessageComposerTarget,
        );
        expect(activeComposer.target.draftKey, 'chat_9');
      });

      test(
        'Chat composers admit authoring until their owner disposes them',
        () {
          final composerHost = shell.pluginSession.require(
            chatComposerHostService,
          );
          const request = ComposerTargetRequest(
            kind: chatMessageComposerTarget,
            siteUrl: _site,
            title: 'Support',
            data: {chatComposerChannelId: 9},
          );
          final firstComposer = composerHost.buildComposer(request)!;
          final fullPageComposer = composerHost.buildComposer(request)!;
          addTearDown(() {
            if (!firstComposer.isDisposed) firstComposer.dispose();
            fullPageComposer.dispose();
          });

          expect(shell.visibleComposer, isNull);
          firstComposer.insertText('first draft');
          fullPageComposer.insertText('full-page draft');
          expect(firstComposer.raw, 'first draft');
          expect(fullPageComposer.raw, 'full-page draft');
          expect(firstComposer.isCurrent, isTrue);
          expect(fullPageComposer.isCurrent, isTrue);

          firstComposer.dispose();
          firstComposer.insertText('late text');
          fullPageComposer.insertText(' continues');
          expect(firstComposer.isEditing, isFalse);
          expect(firstComposer.raw, 'first draft');
          expect(fullPageComposer.isEditing, isTrue);
          expect(fullPageComposer.raw, 'full-page draft continues');
        },
      );

      test('rejects foreign and undeclared notification feeds', () async {
        final notificationHost = shell.pluginSession.require(
          chatNotificationHostService,
        );
        const foreignFeedId = PluginNotificationFeedId(
          owner: PluginId('foreign'),
          name: 'notifications',
        );
        const foreignFeed = PluginNotificationFeedSource(
          id: foreignFeedId,
          filterByTypes: [NotificationTypeName('chat_message')],
          reconnectMessage: 'Reconnect.',
          failureMessage: 'Failed.',
          emptyMessage: 'Empty.',
        );

        for (final access in <void Function()>[
          () => notificationHost.notificationFeedListenable(foreignFeedId),
          () => notificationHost.notificationFeedFor(foreignFeedId, _site),
          () => notificationHost.loadPluginNotificationFeed(_site, foreignFeed),
          () => notificationHost.dismissPluginNotifications(_site, foreignFeed),
        ]) {
          expect(
            access,
            throwsA(
              isA<PluginInstallationException>().having(
                (error) => error.message,
                'message',
                allOf(contains('chat'), contains(foreignFeedId.id)),
              ),
            ),
          );
        }

        const undeclaredFeedId = PluginNotificationFeedId(
          owner: PluginId('chat'),
          name: 'undeclared',
        );
        expect(
          () => notificationHost.notificationFeedFor(undeclaredFeedId, _site),
          throwsA(
            isA<PluginInstallationException>().having(
              (error) => error.message,
              'message',
              allOf(contains('chat'), contains(undeclaredFeedId.id)),
            ),
          ),
        );
        expect(
          () => notificationHost.loadPluginNotificationFeed(
            _site,
            const PluginNotificationFeedSource(
              id: PluginNotificationFeedId(
                owner: PluginId('chat'),
                name: 'notifications',
              ),
              filterByTypes: [NotificationTypeName('chat_message')],
              reconnectMessage: 'Different reconnect message.',
              failureMessage: 'Different failure message.',
              emptyMessage: 'Different empty message.',
            ),
          ),
          throwsA(isA<PluginInstallationException>()),
        );

        expect(
          () => notificationHost.notificationFeedListenable(
            chatNotificationFeed.id,
          ),
          returnsNormally,
        );
        await notificationHost.loadPluginNotificationFeed(
          _site,
          chatNotificationFeed,
        );
        expect(
          () => notificationHost.dismissPluginNotifications(
            _site,
            chatNotificationFeed,
          ),
          throwsA(isA<PluginInstallationException>()),
        );
        expect(
          notificationHost
              .notificationFeedFor(chatNotificationFeed.id, _site)
              .notifications
              .map((notification) => notification.id),
          [51],
        );
      });

      test(
        'debounces live notification state into one loaded plugin feed refresh',
        () async {
          final notificationHost = shell.pluginSession.require(
            chatNotificationHostService,
          );
          await notificationHost.loadPluginNotificationFeed(
            _site,
            chatNotificationFeed,
          );
          final before = api.chatNotificationCalls;
          final tracker = FakeSiteTracker.built.singleWhere(
            (candidate) => candidate.siteUrl == _site,
          );

          tracker.deliverNotification(const {
            'all_unread_notifications_count': 2,
          });
          tracker.deliverNotification(const {
            'all_unread_notifications_count': 3,
          });
          await pumpEventQueue();

          expect(api.chatNotificationCalls, before + 1);
        },
      );

      test(
        'a retired live notification generation cannot refresh a feed',
        () async {
          final notificationHost = shell.pluginSession.require(
            chatNotificationHostService,
          );
          await notificationHost.loadPluginNotificationFeed(
            _site,
            chatNotificationFeed,
          );
          final before = api.chatNotificationCalls;
          final tracker = FakeSiteTracker.built.singleWhere(
            (candidate) => candidate.siteUrl == _site,
          );

          tracker.deliverNotification(const {
            'all_unread_notifications_count': 2,
          });
          shell.lifecycle.invalidate(_site);
          await pumpEventQueue();

          expect(api.chatNotificationCalls, before);
        },
      );

      test(
        'the session foreground hook revalidates Chat after a long absence',
        () async {
          var now = DateTime.utc(2026, 9, 27, 12);
          final plugins = PluginInstaller.install(
            PluginManifest([
              ChatModule(
                apiFactory: (transport) => transport as ChatApi,
                clock: () => now,
              ),
            ]),
          );
          final chatApi = FakeDiscourseApi(
            user: _user,
            chatChannelsBySite: {
              _site: ChatChannels(public: [_channel(9)]),
            },
          );
          final resumed = ShellController(
            plugins: plugins,
            instanceStore: FakeInstanceStore([
              instance('meta.discourse.org').copyWith(user: _user),
            ]),
            api: chatApi,
            authenticator: FakeAuthenticator()..keys[_site] = 'meta-key',
            drafts: FakeDraftStore(),
            trackers: FakeSiteTracker.factory,
            updateStore: FakeUpdateStore(),
            ownsApi: false,
          );
          addTearDown(() async {
            resumed.dispose();
            await resumed.pluginTeardown;
            await plugins.close();
          });
          await resumed.load();
          await resumed.chat.loadChannels(_site);
          final before = chatApi.chatChannelsRequested.length;

          resumed.setForeground(false);
          await pumpEventQueue();
          now = now.add(ChatController.resumeResyncThreshold);
          resumed.setForeground(true);
          await pumpEventQueue();

          expect(chatApi.chatChannelsRequested, hasLength(before + 1));
        },
      );
    });

    group('native URL routing', () {
      test('a root forum does not shadow a subfolder Chat link', () async {
        const subfolder = '$_site/forum';
        (shell.authenticator as FakeAuthenticator).keys[subfolder] = 'sub-key';
        api.chatChannelsBySite[subfolder] = ChatChannels(public: [_channel(9)]);
        await shell.addInstance(
          instance(
            'meta.discourse.org/forum',
          ).copyWith(user: _user, config: shell.currentInstance!.config),
        );
        shell.selectInstance(0);

        expect(await shell.openChatUrl('$subfolder/chat/c/-/9/44'), isTrue);
        expect(shell.currentInstance?.url, subfolder);
        expect(shell.currentContent?.id, 'chat-c-9');
        expect(shell.chatNavigation.value?.messageId, 44);
      });

      Future<(ShellController, _ChannelDetailGateApi)> gatedShell({
        Completer<void>? channelGate,
        Completer<void>? channelDetailGate,
        Completer<void>? threadGate,
        int? lastChannelId,
      }) async {
        final currentUser = lastChannelId == null
            ? _user
            : _user.withPlugins(
                _user.plugins.withValue(
                  chatCurrentUserDataKey,
                  ChatCurrentUser(
                    hasChatEnabled: true,
                    canDirectMessage: true,
                    lastChannelId: lastChannelId,
                  ),
                ),
              );
        final gatedApi = _ChannelDetailGateApi(
          user: currentUser,
          feeds: const {'/latest.json': []},
          chatChannelGate: channelGate,
          channelDetailGate: channelDetailGate,
          chatThreadGate: threadGate,
          chatChannelsBySite: {
            _site: ChatChannels(public: [_channel(9)]),
          },
          chatChannelsById: const {21: _unlistedChannel},
          chatThreadsByKey: {
            FakeDiscourseApi.chatThreadKey(9, 3): _thread(9, 3),
            FakeDiscourseApi.chatThreadKey(21, 3): _thread(21, 3),
          },
          chatBrowsePagesByKey: {
            FakeDiscourseApi.chatBrowseKey(): const ChatChannelBrowsePage(
              channels: [_unlistedChannel],
            ),
          },
          chatChannelThreadPagesByKey: {
            FakeDiscourseApi.chatChannelThreadPageKey(21, 0): ChatThreadPage(
              threads: [_thread(21, 3)],
            ),
          },
        );
        final gated = ShellController(
          plugins: installedPlugins,
          instanceStore: FakeInstanceStore([
            instance('meta.discourse.org').copyWith(
              user: currentUser,
              config: SiteConfig(
                plugins: PluginData.none.withValue(
                  chatSettingsDataKey,
                  const ChatSettings(),
                ),
              ),
            ),
            instance('other.example').copyWith(user: currentUser),
          ]),
          api: gatedApi,
          authenticator: FakeAuthenticator()
            ..keys[_site] = 'meta-key'
            ..keys[_otherSite] = 'other-key',
          drafts: FakeDraftStore(),
          trackers: FakeSiteTracker.reset(),
          updater: FakeUpdater(),
          updateStore: FakeUpdateStore(),
          ownsApi: false,
        );
        addTearDown(gated.dispose);
        await gated.load();
        return (gated, gatedApi);
      }

      test('header shortcut completion acts only in its opening tab', () async {
        for (final stage in ['snapshot', 'channel detail']) {
          for (final switchedTab in [false, true]) {
            final gate = Completer<void>();
            addTearDown(() {
              if (!gate.isCompleted) gate.complete();
            });
            final (gated, gatedApi) = await gatedShell(
              channelGate: stage == 'snapshot' ? gate : null,
              channelDetailGate: stage == 'channel detail' ? gate : null,
              lastChannelId: stage == 'channel detail' ? 21 : null,
            );
            gated.accountActivity.applyCounts(
              _site,
              (_) => chatNotificationTotals(),
            );
            gated.desktopTopicTabs = true;
            gated.openTopicUrl('$_site/t/better-images/77/4');
            final sourceTab = gated.activeTabId!;
            gated.createTab();
            final otherTab = gated.activeTabId!;
            gated.openTopicUrl('$_site/t/better-images/77/4');
            gated.selectTab(sourceTab);
            final before = gated.tabsForCurrentForum.toList();
            final shortcut = gated.pluginSession
                .require(chatShellService)
                .openHeaderShortcut();
            await pumpEventQueue();
            if (stage == 'snapshot') {
              expect(gatedApi.chatChannelsRequested, contains(_site));
            } else {
              expect(gatedApi.heldChannelDetails, [21]);
            }
            if (switchedTab) gated.selectTab(otherTab);
            gate.complete();
            await shortcut;

            expect(
              gated.activeTabId,
              switchedTab ? otherTab : sourceTab,
              reason: '$stage with switched tab $switchedTab',
            );
            if (switchedTab) {
              expect(gated.currentContent?.id, 'topic-77');
              expect(gated.tabsForCurrentForum, before);
              expect(gated.chatNavigation.value, isNull);
            } else {
              expect(
                gated.currentContent?.id,
                stage == 'snapshot' ? ChatRoute.inboxRouteId : 'chat-c-21',
              );
              expect(
                gated.currentWorkspace!.tabById(otherTab),
                before.singleWhere((tab) => tab.id == otherTab),
              );
            }
          }
        }
      });

      testWidgets(
        'held channel thread actions follow the original route through each movement',
        (tester) async {
          for (final movement in [
            'unchanged',
            'tab before repaint',
            'tab after repaint',
            'route before repaint',
          ]) {
            final moved = movement != 'unchanged';
            final switchedTab = movement.startsWith('tab');
            final gate = Completer<void>();
            addTearDown(() {
              if (!gate.isCompleted) gate.complete();
            });
            final (gated, gatedApi) = await gatedShell(channelDetailGate: gate);
            await gated.chat.loadChannels(_site);
            gated.accountActivity.applyCounts(
              _site,
              (_) => chatNotificationTotals(),
            );
            gated.desktopTopicTabs = true;
            await gated.chat.loadChannelThreads(
              _site,
              21,
              directoryChannel: _unlistedChannel,
            );
            final routeId = ChatRoute.channelThreadsRouteId(21);
            void openList() => gated.selectDestination(
              SidebarDestination(
                id: routeId,
                label: 'Threads',
                icon: DIcons.comments,
              ),
            );
            openList();
            final sourceTab = gated.activeTabId!;
            gated.createTab();
            final otherTab = gated.activeTabId!;
            openList();
            gated.selectTab(sourceTab);
            tester.view.physicalSize = const Size(1000, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              ShellScope(
                controller: gated,
                child: MaterialApp(
                  theme: AppTheme.light.copyWith(
                    platform: TargetPlatform.macOS,
                  ),
                  home: Scaffold(
                    body: MainContent(layout: ShellLayout.forWidth(1000)),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final row = find.byKey(const ValueKey('chat-channel-thread-3'));
            expect(row, findsOneWidget, reason: movement);
            final rowElement = tester.element(row);
            await tester.tap(row);
            await tester.pump();
            expect(gatedApi.heldChannelDetails, [21]);
            if (switchedTab) {
              gated.selectTab(otherTab);
              expect(gated.currentContent?.id, routeId);
              if (movement == 'tab after repaint') {
                await tester.pumpAndSettle();
              }
            } else if (moved) {
              gated.selectDestination(
                gated.currentInstance!.defaultDestination,
              );
            }
            if (movement.endsWith('before repaint')) {
              expect(rowElement.mounted, isTrue);
            }
            final destinationRoute = gated.currentContent!.id;
            final before = gated.tabsForCurrentForum
                .map((tab) => (tab.id, tab.currentContent.id))
                .toList();
            gate.complete();
            await tester.pumpAndSettle();
            expect(gated.activeTabId, switchedTab ? otherTab : sourceTab);
            expect(
              gated.currentContent?.id,
              moved ? destinationRoute : 'chat-c-21-t-3',
            );
            if (moved) {
              expect(
                gated.tabsForCurrentForum.map(
                  (tab) => (tab.id, tab.currentContent.id),
                ),
                before,
              );
              expect(gated.chatNavigation.value, isNull);
            } else {
              expect(
                gated.currentWorkspace!.tabById(otherTab)!.currentContent.id,
                routeId,
              );
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        },
      );

      test('a direct Chat URL opens full-page', () async {
        final chatShell = shell.pluginSession.require(chatShellService);

        expect(await shell.openChatUrl('$_site/chat/c/-/9/t/3/44'), isTrue);

        expect(chatShell.fullPageChatActive, isTrue);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.chatNavigation.value?.messageId, 44);
      });

      for (final superseded in [false, true]) {
        test(
          'navigation receipts require this open to commit (superseded: $superseded)',
          () async {
            final gate = Completer<void>();
            final (gated, _) = await gatedShell(channelGate: gate);
            final destinations = <(String?, String?)>[];
            final opening = gated.openPluginUrl(
              '$_site/chat/c/-/9/44',
              onNavigated: () => destinations.add((
                gated.activeTabId,
                gated.currentContent?.id,
              )),
            );
            await pumpEventQueue();
            expect(destinations, isEmpty);
            if (superseded) {
              gated.pushContent(
                const ContentRoute(
                  destination: ExtensionDestination('chat-c-9'),
                  title: 'Support',
                  icon: DIcons.comments,
                ),
              );
            }
            gate.complete();

            expect(await opening, isTrue);
            expect(gated.currentContent?.id, 'chat-c-9');
            expect(
              destinations,
              superseded ? isEmpty : [(gated.activeTabId, 'chat-c-9')],
            );
          },
        );
      }

      test('notification reveals its chat thread from a forum page', () async {
        expect(
          await shell.openNotificationUrl('$_site/chat/c/-/9/t/3/44'),
          isTrue,
        );

        expect(shell.rootMode, ShellRootMode.forum);
        expect(shell.currentInstance?.url, _site);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.chatNavigation.value?.messageId, 44);
      });

      test(
        'retargets the same route without duplicating its stack entry',
        () async {
          await shell.openChatUrl('$_site/chat/c/-/9/t/3/44');
          final stack = shell.contentStack;

          expect(await shell.openChatUrl('$_site/chat/c/-/9/t/3/45'), isTrue);

          expect(shell.contentStack, same(stack));
          expect(shell.chatNavigation.value?.messageId, 45);
        },
      );

      test('reactivates compact content for same-route links', () async {
        expect(await shell.openChatUrl('$_site/chat/c/-/9/t/3/44'), isTrue);
        shell.selectInstance(0);
        expect(shell.mobilePane, MobilePane.sidebar);

        expect(await shell.openChatUrl('$_site/chat/c/-/9/t/3/45'), isTrue);

        expect(shell.mobilePane, MobilePane.content);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.chatNavigation.value?.messageId, 45);
      });

      test(
        'preserves the latest intent when an earlier native open completes late',
        () async {
          final channelGate = Completer<void>();
          final (gated, _) = await gatedShell(channelGate: channelGate);

          final first = gated.openChatUrl('$_site/chat/c/-/9/44');
          expect(
            await gated.openChatUrl('https://unknown.example/chat/c/-/9'),
            isFalse,
          );
          channelGate.complete();

          expect(await first, isTrue);
          expect(gated.currentContent?.id, 'latest');
          expect(gated.chatNavigation.value, isNull);
        },
      );

      test(
        'a late channel check does not bury a topic opened meanwhile',
        () async {
          final channelGate = Completer<void>();
          final (gated, _) = await gatedShell(channelGate: channelGate);

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/9/44');
          await pumpEventQueue();
          expect(
            await gated.openNotificationUrl('$_site/t/better-images/77/4'),
            isTrue,
          );
          expect(gated.currentContent?.id, 'topic-77');
          channelGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.currentContent?.id, 'topic-77');
          expect(
            gated.contentStack.map((route) => route.id),
            isNot(contains(startsWith('chat-'))),
          );
          expect(gated.chatNavigation.value, isNull);
        },
      );

      test(
        'a late thread check does not bury a topic opened meanwhile',
        () async {
          final threadGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(threadGate: threadGate);

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/9/t/3/44');
          await pumpEventQueue();
          expect(gatedApi.chatThreadsRequested, [(channelId: 9, threadId: 3)]);
          expect(
            await gated.openNotificationUrl('$_site/t/better-images/77/4'),
            isTrue,
          );
          threadGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.currentContent?.id, 'topic-77');
          expect(
            gated.contentStack.map((route) => route.id),
            isNot(contains(startsWith('chat-'))),
          );
          expect(gated.chatNavigation.value, isNull);
        },
      );

      for (final stage in ['snapshot', 'channel detail', 'thread']) {
        test(
          'a late $stage check does not navigate another tab with the same route',
          () async {
            final gate = Completer<void>();
            final (gated, gatedApi) = await gatedShell(
              channelGate: stage == 'snapshot' ? gate : null,
              channelDetailGate: stage == 'channel detail' ? gate : null,
              threadGate: stage == 'thread' ? gate : null,
            );
            gated.desktopTopicTabs = true;
            final sourceTab = gated.activeTabId!;
            final topicReader = stage != 'snapshot';
            if (topicReader) {
              expect(gated.openTopicUrl('$_site/t/better-images/77/4'), isTrue);
            }
            final sourceRoute = gated.currentContent!.id;
            gated.createTab();
            final otherTab = gated.activeTabId!;
            if (topicReader) {
              expect(gated.openTopicUrl('$_site/t/better-images/77/4'), isTrue);
            } else {
              gated.selectDestination(
                gated.currentInstance!.defaultDestination,
              );
            }
            expect(gated.currentContent?.id, sourceRoute);
            gated.selectTab(sourceTab);
            final url = switch (stage) {
              'channel detail' => '$_site/chat/c/-/21/44',
              'thread' => '$_site/chat/c/-/9/t/3/44',
              _ => '$_site/chat/c/-/9/44',
            };

            final routesBefore = gated.tabsForCurrentForum
                .map((tab) => (tab.id, tab.currentContent.id))
                .toList();
            final chatTap = gated.openNotificationUrl(url);
            await pumpEventQueue();
            if (stage == 'channel detail') {
              expect(gatedApi.heldChannelDetails, [21]);
            } else if (stage == 'thread') {
              expect(gatedApi.chatThreadsRequested, [
                (channelId: 9, threadId: 3),
              ]);
            }
            gated.selectTab(otherTab);
            expect(gated.currentContent?.id, sourceRoute);
            gate.complete();

            expect(await chatTap, isTrue);
            expect(gated.activeTabId, otherTab);
            expect(gated.currentContent?.id, sourceRoute);
            expect(
              gated.tabsForCurrentForum.map(
                (tab) => (tab.id, tab.currentContent.id),
              ),
              routesBefore,
            );
            expect(gated.chatNavigation.value, isNull);
          },
        );
      }

      test(
        'a late channel check does not pull back a site selected meanwhile',
        () async {
          final channelGate = Completer<void>();
          final (gated, _) = await gatedShell(channelGate: channelGate);

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/9/44');
          await pumpEventQueue();
          gated.selectInstance(1);
          expect(gated.currentInstance?.url, _otherSite);
          channelGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.currentInstance?.url, _otherSite);
          expect(gated.currentContent?.id, 'latest');
          expect(gated.chatNavigation.value, isNull);
        },
      );

      test(
        'a late Chat notification still opens when nothing moved meanwhile',
        () async {
          final channelGate = Completer<void>();
          final threadGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(
            channelGate: channelGate,
            threadGate: threadGate,
          );

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/9/t/3/44');
          await pumpEventQueue();
          channelGate.complete();
          await pumpEventQueue();
          expect(gatedApi.chatThreadsRequested, [(channelId: 9, threadId: 3)]);
          threadGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.currentInstance?.url, _site);
          expect(gated.currentContent?.id, 'chat-c-9-t-3');
          expect(gated.chatNavigation.value?.messageId, 44);
        },
      );

      test(
        'a delayed foreground open still lands in its unchanged desktop tab',
        () async {
          final channelGate = Completer<void>();
          final threadGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(
            channelGate: channelGate,
            threadGate: threadGate,
          );
          gated.desktopTopicTabs = true;
          final sourceTab = gated.activeTabId!;
          gated.createTab();
          gated.selectDestination(gated.currentInstance!.defaultDestination);
          final otherTab = gated.activeTabId!;
          gated.selectTab(sourceTab);

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/9/t/3/44');
          await pumpEventQueue();
          channelGate.complete();
          await pumpEventQueue();
          expect(gatedApi.chatThreadsRequested, [(channelId: 9, threadId: 3)]);
          threadGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.activeTabId, sourceTab);
          expect(gated.currentContent?.id, 'chat-c-9-t-3');
          expect(
            gated.currentWorkspace!.tabById(otherTab)!.currentContent.id,
            'latest',
          );
          expect(gated.chatNavigation.value?.messageId, 44);
        },
      );

      test(
        'a late background-tab open still lands after the reader moves on',
        () async {
          final threadGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(threadGate: threadGate);
          gated.desktopTopicTabs = true;
          final service = gated.pluginSession.require(chatShellService);

          final backgroundOpen = service.openPluginUrl(
            '$_site/chat/c/-/9/t/3/44',
            origin: PluginLinkOrigin.newTab,
          );
          await pumpEventQueue();
          expect(gatedApi.chatThreadsRequested, [(channelId: 9, threadId: 3)]);
          expect(gated.openTopicUrl('$_site/t/better-images/77/4'), isTrue);
          threadGate.complete();

          expect(await backgroundOpen, isTrue);
          expect(gated.currentContent?.id, 'topic-77');
          expect(
            gated.tabsForCurrentForum.map((tab) => tab.currentContent.id),
            contains('chat-c-9-t-3'),
          );
        },
      );

      test(
        'a cross-forum background chat link preserves the source reader',
        () async {
          shell.desktopTopicTabs = true;
          shell.selectInstance(1);
          final source = shell.activeTab;
          final targetTabs = shell.workspaceFor(_site)!.tabs.length;
          var navigated = 0;

          expect(
            await shell.pluginSession
                .require(chatShellService)
                .openPluginUrl(
                  '$_site/chat/c/-/9/t/3/44',
                  origin: PluginLinkOrigin.secondaryPanelNewTab,
                  onNavigated: () => navigated++,
                ),
            isTrue,
          );

          expect(shell.currentInstance?.url, _otherSite);
          expect(shell.activeTab, source);
          expect(shell.workspaceFor(_site)!.tabs, hasLength(targetTabs + 1));
          final opened = shell.workspaceFor(_site)!.tabs.last;
          expect(opened.currentContent.id, 'chat-c-9-t-3');
          expect(opened.panel, ForumPanel.secondary);
          expect(shell.chatNavigation.value?.messageId, 44);
          expect(navigated, 0);
        },
      );

      for (final retiredSite in [_site, _otherSite]) {
        test(
          'a cross-forum background check stops when $retiredSite retires',
          () async {
            final gate = Completer<void>();
            final (gated, gatedApi) = await gatedShell(threadGate: gate);
            gated.desktopTopicTabs = true;
            gated.selectInstance(1);
            final source = gated.activeTab;
            final before = gated.workspaceFor(_site)!.tabs;
            final opening = gated.pluginSession
                .require(chatShellService)
                .openPluginUrl(
                  '$_site/chat/c/-/9/t/3/44',
                  origin: PluginLinkOrigin.newTab,
                );
            await pumpEventQueue();
            expect(gatedApi.chatThreadsRequested, [
              (channelId: 9, threadId: 3),
            ]);

            gated.lifecycle.invalidate(retiredSite);
            gate.complete();

            expect(await opening, isTrue);
            expect(gated.currentInstance?.url, _otherSite);
            expect(gated.activeTab, source);
            expect(gated.workspaceFor(_site)!.tabs, before);
            expect(gated.chatNavigation.value, isNull);
          },
        );
      }

      test(
        'a full destination workspace refuses a background chat link',
        () async {
          shell.desktopTopicTabs = true;
          shell.selectInstance(1);
          final source = shell.activeTab;
          while (shell.workspaceFor(_site)!.tabs.length <
              ForumWorkspace.maximumTabs) {
            shell.openContentInNewTab(
              ContentRoute.topic(
                topicId: 1000 + shell.workspaceFor(_site)!.tabs.length,
                slug: 'held',
                title: 'Held topic',
              ),
              siteUrl: _site,
              select: false,
            );
          }

          expect(
            await shell.pluginSession
                .require(chatShellService)
                .openPluginUrl(
                  '$_site/chat/c/-/9/44',
                  origin: PluginLinkOrigin.newTab,
                ),
            isTrue,
          );

          expect(shell.currentInstance?.url, _otherSite);
          expect(shell.activeTab, source);
          expect(
            shell.workspaceFor(_site)!.tabs,
            hasLength(ForumWorkspace.maximumTabs),
          );
          expect(shell.chatNavigation.value, isNull);
        },
      );

      test(
        'replaces previous thread history when the thread changes',
        () async {
          await shell.openChatUrl('$_site/chat/c/-/9/t/3');
          await shell.openChatUrl('$_site/chat/c/-/9/t/4');

          expect(shell.contentStack.map((route) => route.id), [
            'chat-c-9',
            'chat-c-9-t-4',
          ]);
          expect(shell.handleBack(), isTrue);
          expect(shell.currentContent?.id, 'chat-c-9');
        },
      );

      test('switches sites only after channel access is confirmed', () async {
        expect(await shell.openChatUrl('$_otherSite/chat/c/-/12/88'), isTrue);

        expect(shell.currentInstance?.url, _otherSite);
        expect(shell.currentContent?.id, 'chat-c-12');
        expect(shell.chatNavigation.value?.messageId, 88);
      });

      test(
        'preserves browser fallback for unknown sites and channels',
        () async {
          expect(
            await shell.openChatUrl('https://unknown.example/chat/c/-/9'),
            isFalse,
          );
          expect(await shell.openChatUrl('$_otherSite/chat/c/-/99'), isFalse);

          expect(shell.currentInstance?.url, _site);
          expect(shell.currentContent?.id, 'latest');
          expect(shell.chatNavigation.value, isNull);
        },
      );

      test('fetches a channel the followed snapshot omits', () async {
        expect(shell.chat.channel(_site, 21), isNull);

        expect(await shell.openChatUrl('$_site/chat/c/-/21/88'), isTrue);

        expect(api.chatChannelDetailsRequested, [21]);
        expect(shell.currentContent?.id, 'chat-c-21');
        expect(shell.chatNavigation.value?.messageId, 88);
        expect(shell.chat.channel(_site, 21)?.membership.following, isFalse);
      });

      test('fetches the channel of a thread the snapshot omits', () async {
        expect(await shell.openChatUrl('$_site/chat/c/-/21/t/5/89'), isTrue);

        expect(api.chatChannelDetailsRequested, [21]);
        expect(shell.currentContent?.id, 'chat-c-21-t-5');
        expect(shell.chatNavigation.value?.messageId, 89);
      });

      test(
        'a late channel fetch does not bury a topic opened meanwhile',
        () async {
          final detailGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(
            channelDetailGate: detailGate,
          );

          final chatTap = gated.openNotificationUrl('$_site/chat/c/-/21/88');
          await pumpEventQueue();
          expect(gatedApi.heldChannelDetails, [21]);
          expect(
            await gated.openNotificationUrl('$_site/t/better-images/77/4'),
            isTrue,
          );
          detailGate.complete();

          expect(await chatTap, isTrue);
          expect(gated.currentContent?.id, 'topic-77');
          expect(
            gated.contentStack.map((route) => route.id),
            isNot(contains(startsWith('chat-'))),
          );
          expect(gated.chatNavigation.value, isNull);
        },
      );

      test(
        'a refused channel fetch stands down once the reader moved on',
        () async {
          final detailGate = Completer<void>();
          final (gated, gatedApi) = await gatedShell(
            channelDetailGate: detailGate,
          );

          final chatOpen = gated.openChatUrl('$_site/chat/c/-/99/88');
          await pumpEventQueue();
          expect(gatedApi.heldChannelDetails, [99]);
          expect(gated.openTopicUrl('$_site/t/better-images/77/4'), isTrue);
          detailGate.complete();

          expect(await chatOpen, isTrue);
          expect(gated.currentContent?.id, 'topic-77');
          expect(gated.chatNavigation.value, isNull);
        },
      );

      test('preserves browser fallback for an inaccessible thread', () async {
        expect(await shell.openChatUrl('$_site/chat/c/-/9/t/99/44'), isFalse);

        expect(shell.currentInstance?.url, _site);
        expect(shell.currentContent?.id, 'latest');
        expect(shell.chatNavigation.value, isNull);
      });

      test(
        'restores a persisted thread route and hydrates its channel',
        () async {
          final restoredApi = FakeDiscourseApi(
            user: _user,
            feeds: const {'/latest.json': []},
            chatChannelsBySite: {
              _site: ChatChannels(public: [_channel(9)], direct: const []),
            },
          );
          final restored = ShellController(
            plugins: installedPlugins,
            instanceStore: FakeInstanceStore([
              instance('meta.discourse.org').copyWith(user: _user),
            ]),
            api: restoredApi,
            authenticator: FakeAuthenticator()..keys[_site] = 'meta-key',
            drafts: FakeDraftStore(),
            forumTabs: FakeForumTabStore([
              ForumWorkspace(
                siteUrl: _site,
                accountIdentity: 'user:reader',
                tabs: [
                  ForumTab(
                    id: 'persisted-tab',
                    rootDestinationId: 'chat-c-9',
                    contentStack: const [
                      ContentRoute(
                        destination: ExtensionDestination('chat-c-9'),
                        title: 'Support',
                        icon: DIcons.comment,
                      ),
                      ContentRoute(
                        destination: ExtensionDestination('chat-c-9-t-3'),
                        title: 'Thread',
                        icon: DIcons.comments,
                      ),
                    ],
                  ),
                ],
                activeTabId: 'persisted-tab',
              ),
            ]),
            trackers: FakeSiteTracker.reset(),
            updater: FakeUpdater(),
            updateStore: FakeUpdateStore(),
            ownsApi: false,
          );
          addTearDown(restored.dispose);

          await restored.load();
          for (
            var attempt = 0;
            attempt < 20 && restored.chat.channel(_site, 9) == null;
            attempt++
          ) {
            await Future<void>.delayed(Duration.zero);
          }

          expect(restored.currentContent?.id, 'chat-c-9-t-3');
          expect(restoredApi.chatChannelsRequested, contains(_site));
          expect(restored.chat.channel(_site, 9)?.title, 'Support');
        },
      );

      test(
        'an overflowing saved thread-list route does not block forum navigation',
        () async {
          const routeId = 'chat-c-9223372036854775808-threads';
          final persistence = MemoryForumTabPersistence()
            ..value = jsonEncode({
              'version': ForumTabStore.formatVersion,
              'workspaces': [
                ForumWorkspace(
                  siteUrl: _site,
                  accountIdentity: 'user:reader',
                  tabs: [
                    ForumTab(
                      id: 'persisted-tab',
                      rootDestinationId: 'latest',
                      contentStack: [
                        ContentRoute.topicList(TopicListMode.latest),
                        const ContentRoute(
                          destination: ExtensionDestination(routeId),
                          title: 'Saved threads',
                          icon: DIcons.comments,
                        ),
                      ],
                    ),
                  ],
                  activeTabId: 'persisted-tab',
                ).toJson(),
              ],
            });
          final forumTabs = ForumTabStore(persistence: persistence);
          expect(
            (await forumTabs.load())
                .workspaces
                .single
                .activeTab
                .currentContent
                .id,
            routeId,
          );
          final restored = ShellController(
            plugins: installedPlugins,
            instanceStore: FakeInstanceStore([
              instance('meta.discourse.org').copyWith(user: _user),
            ]),
            api: FakeDiscourseApi(user: _user),
            authenticator: FakeAuthenticator()..keys[_site] = 'meta-key',
            drafts: FakeDraftStore(),
            forumTabs: forumTabs,
            trackers: FakeSiteTracker.reset(),
            updater: FakeUpdater(),
            updateStore: FakeUpdateStore(),
          );
          addTearDown(() async {
            restored.dispose();
            await restored.pluginTeardown;
          });

          await restored.load();
          expect(restored.currentContent?.id, routeId);

          restored.pushContent(ContentRoute.topicList(TopicListMode.unread));

          expect(restored.contentStack.map((route) => route.id), [
            'latest',
            routeId,
            'unread',
          ]);
          expect(restored.handleBack(), isTrue);
          expect(restored.currentContent?.id, routeId);
        },
      );
    });

    group('entry-point dispatch', () {
      test('in-app Chat links open a full-page thread', () async {
        final chatShell = shell.pluginSession.require(chatShellService);
        final opened = await shell.openPluginUrl(
          '/chat/c/-/9/t/3/44',
          origin: PluginLinkOrigin.inApp,
        );

        expect(opened, isTrue);
        expect(chatShell.currentContent?.id, 'chat-c-9-t-3');
        expect(chatShell.fullPageChatActive, isTrue);
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.chatNavigation.value?.messageId, 44);
      });

      test('a Chat invitation opens the channel it invites to', () async {
        final invitation = shell.plugins.registry.resolveNotification(
          _site,
          const DiscourseNotification.test(
            id: 52,
            typeId: NotificationTypeId(31),
            data: {
              'invited_by_username': 'sam',
              'chat_channel_id': 21,
              'chat_message_id': 88,
            },
          ),
          NamePolicy.usernameFirst,
        );
        expect(invitation.path, '/chat/c/-/21/88');

        expect(
          await shell.openNotificationUrl('$_site${invitation.path}'),
          isTrue,
        );

        expect(shell.currentContent?.id, 'chat-c-21');
        expect(shell.chatNavigation.value?.messageId, 88);
        expect(shell.chat.channel(_site, 21)?.membership.following, isFalse);
      });

      test(
        'a Chat notification opens its exact message in full-page Chat',
        () async {
          final chatShell = shell.pluginSession.require(chatShellService);
          expect(
            await shell.openNotificationUrl('$_site/chat/c/-/9/t/3/44'),
            isTrue,
          );

          expect(chatShell.currentContent?.id, 'chat-c-9-t-3');
          expect(chatShell.fullPageChatActive, isTrue);
          expect(shell.currentContent?.id, 'chat-c-9-t-3');
          expect(shell.chatNavigation.value?.messageId, 44);
        },
      );
    });

    group('sidebar workflows', () {
      testWidgets('the desktop side is the one list under its controls', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        expect(shell.openChatChannel(9), isTrue);
        late List<SidebarSection> sections;
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: PluginUiScope.own(
                chatPluginId,
                Scaffold(
                  body: DSidebarProvider(
                    child: Builder(
                      builder: (context) {
                        sections = const ChatPlugin().sidebarSections(context);
                        return const InstanceSidebar();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(sections.map((section) => section.id), [
          'chat-inbox',
        ], reason: 'The ways to the threads and to every channel are its rows');
        final inbox = sections.last;
        expect(inbox.id, 'chat-inbox');
        expect(inbox.showHeader, isFalse);
        expect(inbox.collapsible, isFalse);
        expect(inbox.actionAboveHeader, isFalse);
        // Starting a message is reached from the mobile tab bar and the
        // section's keyboard shortcut, not from a footer button.
        expect(inbox.actionLabel, 'Start a message');
        expect(inbox.onAction, isNotNull);
        final filters = find.byKey(const ValueKey('chat-search-entry'));
        expect(filters, findsOneWidget);
        final conversation = find.byKey(const ValueKey('chat-inbox-channel-9'));
        expect(conversation, findsOneWidget);
        // The way to the threads heads the channels, under the controls.
        final threads = find.byKey(const ValueKey('chat-inbox-threads-card'));
        expect(threads, findsOneWidget);
        expect(
          tester.getTopLeft(threads).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(filters).dy),
        );
        expect(
          tester.getBottomLeft(threads).dy,
          lessThanOrEqualTo(tester.getTopLeft(conversation).dy),
        );
        for (final routeId in [
          ChatRoute.inboxRouteId,
          ChatRoute.browseRouteId,
          ChatRoute.myThreadsRouteId,
        ]) {
          expect(find.byKey(ValueKey(routeId)), findsNothing);
        }
      });

      testWidgets(
        'opens a new direct message with Command+K and advertises the shortcut',
        (tester) async {
          final previousPlatform = debugDefaultTargetPlatformOverride;
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          tester.view.physicalSize = const Size(1000, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          try {
            await shell.chat.loadChannels(_site);
            await tester.pumpWidget(
              ShellScope(
                controller: shell,
                child: MaterialApp(
                  theme: AppTheme.light,
                  home: const AdaptiveShell(),
                ),
              ),
            );
            await tester.pumpAndSettle();

            if (find.byTooltip('Expand sidebar').evaluate().isNotEmpty) {
              await tester.tap(find.byTooltip('Expand sidebar'));
              await tester.pumpAndSettle();
            }
            await tester.tap(
              find.byKey(const ValueKey('sidebar-panel-switch-chat')),
            );
            await tester.pumpAndSettle();
            final inbox = const ChatPlugin()
                .sidebarSections(
                  tester.element(
                    find.byKey(const ValueKey('chat-search-entry')),
                  ),
                )
                .singleWhere((section) => section.id == 'chat-inbox');
            expect(inbox.actionLabel, 'Start a message');
            final shortcut = inbox.actionShortcut!;
            expect(shortcut.trigger, LogicalKeyboardKey.keyK);
            expect(shortcut.meta, isTrue);
            expect(shortcut.control, isFalse);
            expect(shortcut.includeRepeats, isFalse);

            await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
            expect(await tester.sendKeyEvent(LogicalKeyboardKey.keyK), isTrue);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
            await tester.pumpAndSettle();

            expect(
              find.byKey(const ValueKey('chat-new-direct-message-dialog')),
              findsOneWidget,
            );
          } finally {
            debugDefaultTargetPlatformOverride = previousPlatform;
          }
        },
      );

      testWidgets('desktop Threads loads thread rows and opens a thread', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        shell.accountActivity.applyCounts(
          _site,
          (_) => chatNotificationTotals(),
        );
        expect(shell.currentTotals?.hasChatEnabled, isTrue);
        expect(shell.chat.hasThreads(_site), isTrue);
        expect(shell.openChatChannel(9), isTrue);
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: PluginUiScope.own(
                chatPluginId,
                const Scaffold(
                  body: DSidebarProvider(child: InstanceSidebar()),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final threads = find.byKey(const ValueKey('chat-inbox-threads-card'));
        expect(threads, findsOneWidget);
        await tester.tap(threads);
        await tester.pump();
        expect(shell.currentContent?.id, ChatRoute.myThreadsRouteId);
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: Scaffold(
                body: MainContent(layout: ShellLayout.forWidth(900)),
              ),
            ),
          ),
        );
        for (
          var attempt = 0;
          attempt < 20 && find.text('Support thread').evaluate().isEmpty;
          attempt++
        ) {
          await tester.pump();
        }

        expect(find.text('Support thread'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-my-thread-unread-3')),
          findsOneWidget,
        );
        // The row says what was last replied and when, not how many replies.
        expect(
          find.byKey(const ValueKey('chat-my-thread-replies-3')),
          findsNothing,
        );
        expect(find.text('Latest answer'), findsOneWidget);
        expect(find.text('4 replies'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('chat-my-thread-3')));
        await tester.pump();
        expect(shell.currentContent?.id, 'chat-c-9-t-3');
        expect(shell.contentStack.map((route) => route.id), [
          ChatRoute.myThreadsRouteId,
          'chat-c-9-t-3',
        ]);
        expect(shell.handleBack(), isTrue);
        expect(shell.currentContent?.id, ChatRoute.myThreadsRouteId);
        expect(shell.handleBack(), isTrue);
        expect(shell.currentContent?.id, 'chat-c-9');
      });

      for (final nestedPreview in [false, true]) {
        testWidgets(
          'show author flair in My threads with nestedPreview=$nestedPreview',
          (tester) async {
            await shell.chat.loadChannels(_site);
            await tester.pumpWidget(
              ShellScope(
                controller: shell,
                child: MaterialApp(
                  theme: AppTheme.light,
                  home: Scaffold(
                    body: PluginUiScope.own(
                      chatPluginId,
                      ChatThreadListRow(
                        siteUrl: _site,
                        thread: _myThread,
                        nestedPreview: nestedPreview,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              find.byType(GroupFlairBadge),
              findsNWidgets(nestedPreview ? 2 : 1),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('adapt a nested My threads row to a narrow pane', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 320,
                    child: PluginUiScope.own(
                      chatPluginId,
                      const ChatThreadListRow(
                        siteUrl: _site,
                        thread: _myThread,
                        nestedPreview: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('chat-my-thread-preview-3')),
          findsOneWidget,
        );
        expect(find.text('Latest answer'), findsOneWidget);
        expect(find.text('4 replies'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('limit nested My threads hover feedback to the reply card', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 900,
                    child: PluginUiScope.own(
                      chatPluginId,
                      const ChatThreadListRow(
                        siteUrl: _site,
                        thread: _myThread,
                        nestedPreview: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final row = find.byKey(const ValueKey('chat-my-thread-3'));
        final surface = find.byKey(
          const ValueKey('chat-my-thread-preview-surface-3'),
        );
        BoxDecoration cardDecoration() =>
            tester
                    .widget<AnimatedContainer>(
                      find
                          .descendant(
                            of: surface,
                            matching: find.byType(AnimatedContainer),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        Color? rowFill() =>
            (tester
                        .widget<Container>(
                          find
                              .descendant(
                                of: row,
                                matching: find.byType(Container),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration?)
                ?.color;
        final restingDecoration = cardDecoration();

        expect(rowFill(), Colors.transparent);
        expect(
          restingDecoration.color,
          AppTheme.dark.colorScheme.surfaceContainerHighest,
        );

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(-10, -10));
        await mouse.moveTo(tester.getCenter(row));
        await tester.pumpAndSettle();

        final hoveredDecoration = cardDecoration();
        expect(hoveredDecoration.color, isNot(restingDecoration.color));
        expect(rowFill(), Colors.transparent);

        await mouse.moveTo(const Offset(-10, -10));
        await tester.pumpAndSettle();
        final restoredDecoration = cardDecoration();
        expect(restoredDecoration.color, restingDecoration.color);
        await mouse.removePointer();
      });

      testWidgets('open new and existing direct messages from search', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        shell.accountActivity.applyCounts(
          _site,
          (_) => chatNotificationTotals(),
        );
        late SidebarSection directMessages;
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light,
              home: PluginUiScope.own(
                chatPluginId,
                Scaffold(
                  body: Builder(
                    builder: (context) {
                      directMessages = const ChatPlugin()
                          .sidebarSections(context)
                          .singleWhere((section) => section.id == 'chat-inbox');
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        expect(directMessages.actionLabel, 'Start a message');
        directMessages.onAction!();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-new-direct-message-sheet')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('chat-new-direct-message-search')),
          'sam',
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(api.chatDirectMessageSearchesRequested, ['sam']);
        await tester.tap(
          find.byKey(const ValueKey('chat-new-direct-message-user-sam')),
        );
        await tester.pumpAndSettle();

        expect(api.directMessageChannelsRequested, ['sam']);
        expect(shell.currentContent?.id, 'chat-c-55');
        expect(
          find.byKey(const ValueKey('chat-new-direct-message-sheet')),
          findsNothing,
        );

        directMessages.onAction!();
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('chat-new-direct-message-search')),
          'previous',
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat-new-direct-message-channel-56')),
        );
        await tester.pumpAndSettle();

        expect(api.chatDirectMessageSearchesRequested, ['sam', 'previous']);
        expect(api.directMessageChannelsRequested, ['sam']);
        expect(shell.currentContent?.id, 'chat-c-56');
      });

      testWidgets('a public channel found by search stays out of DMs', (
        tester,
      ) async {
        await shell.chat.loadChannels(_site);
        api.chatDirectMessageSearches['general'] =
            ChatDirectMessageSearchResults([
              ChatDirectMessageChannel(
                identifier: 'c-13',
                matchQuality: 1,
                enabled: true,
                channel: _channel(13, title: 'General'),
              ),
            ]);

        final results = await shell.chat.searchDirectMessages(
          _site,
          'general',
          includeCategoryChannels: true,
        );

        expect(results.items, hasLength(1));
        expect(
          api.chatDirectMessageSearchRequests.single.includeCategoryChannels,
          isTrue,
        );
        expect(shell.chat.directChannels(_site), isEmpty);
        expect(shell.chat.channel(_site, 13)?.title, 'General');
        expect(shell.openChatChannel(13), isTrue);
      });

      testWidgets('create a named group from users and groups', (tester) async {
        await shell.chat.loadChannels(_site);
        shell.accountActivity.applyCounts(
          _site,
          (_) => chatNotificationTotals(),
        );
        late SidebarSection directMessages;
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.iOS),
              home: PluginUiScope.own(
                chatPluginId,
                Scaffold(
                  body: Builder(
                    builder: (context) {
                      directMessages = const ChatPlugin()
                          .sidebarSections(context)
                          .singleWhere((section) => section.id == 'chat-inbox');
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        directMessages.onAction!();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat-new-group-direct-message')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-new-direct-message-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('chat-new-group-name')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<DButton>(
                find.byKey(const ValueKey('chat-create-group-direct-message')),
              )
              .onPressed,
          isNull,
        );

        await tester.enterText(
          find.byKey(const ValueKey('chat-new-direct-message-search')),
          'sam',
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat-new-direct-message-user-sam')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('chat-new-group-member-u-2')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('chat-new-direct-message-search')),
          'team',
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            const ValueKey('chat-new-direct-message-group-moderators'),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('chat-new-group-member-g-8')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('chat-new-group-name')),
          'Triage crew',
        );
        await tester.tap(
          find.byKey(const ValueKey('chat-create-group-direct-message')),
        );
        await tester.pumpAndSettle();

        expect(api.directMessageChannelRequests, hasLength(1));
        final request = api.directMessageChannelRequests.single;
        expect(request.usernames, ['sam']);
        expect(request.groups, ['moderators']);
        expect(request.name, 'Triage crew');
        expect(request.upsert, isFalse);
        expect(
          api.chatDirectMessageSearchRequests.map(
            (request) => (
              request.term,
              request.includeGroups,
              request.includeDirectMessageChannels,
            ),
          ),
          [('sam', true, false), ('team', true, false)],
        );
        expect(shell.currentContent?.id, 'chat-c-57');
      });
    });

    group('channel navigation and controls', () {
      testWidgets(
        'keeps thread navigation out of the channel header and preserves Back',
        (tester) async {
          await shell.chat.loadChannels(_site);
          shell.accountActivity.applyCounts(
            _site,
            (_) => chatNotificationTotals(),
          );
          expect(shell.openChatChannel(9), isTrue);

          await tester.pumpWidget(
            ShellScope(
              controller: shell,
              child: MaterialApp(
                theme: AppTheme.light,
                home: Scaffold(
                  body: MainContent(layout: ShellLayout.forWidth(900)),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(
            shell.pluginSession
                .require(chatShellService)
                .openChannelThreads(siteUrl: _site, channelId: 9),
            isTrue,
          );
          await tester.pump();
          expect(shell.currentContent?.id, ChatRoute.channelThreadsRouteId(9));

          for (
            var attempt = 0;
            attempt < 20 &&
                find
                    .byKey(const ValueKey('chat-channel-thread-3'))
                    .evaluate()
                    .isEmpty;
            attempt++
          ) {
            await tester.pump();
          }
          expect(find.text('Support thread'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('chat-channel-thread-unread-3')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const ValueKey('chat-channel-thread-3')));
          await tester.pump();
          expect(shell.contentStack.map((route) => route.id), [
            'chat-c-9',
            ChatRoute.channelThreadsRouteId(9),
            'chat-c-9-t-3',
          ]);

          expect(shell.handleBack(), isTrue);
          await tester.pump();
          expect(shell.currentContent?.id, ChatRoute.channelThreadsRouteId(9));
          expect(
            find.byKey(const ValueKey('chat-channel-thread-3')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'star and unstar the current channel from its header context menu',
        (tester) async {
          await shell.chat.loadChannels(_site);
          expect(shell.openChatChannel(9), isTrue);

          await tester.pumpWidget(
            ShellScope(
              controller: shell,
              child: MaterialApp(
                theme: AppTheme.light,
                home: Scaffold(
                  body: MainContent(layout: ShellLayout.forWidth(900)),
                ),
              ),
            ),
          );
          await tester.pump();

          final titleAction = find.byKey(
            const ValueKey('content-header-title-action'),
          );
          final button = tester.widget<DButton>(titleAction);
          expect(button.variant, DButtonVariant.inline);
          expect(
            find.byKey(const ValueKey('chat-channel-header-marker')),
            findsOneWidget,
          );
          expect(tester.getSize(titleAction).width, lessThan(200));
          expect(
            find.byKey(const ValueKey('chat-channel-star-button')),
            findsNothing,
          );
          await tester.tap(titleAction, buttons: kSecondaryMouseButton);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('chat-channel-menu-star-9')),
          );
          await tester.pumpAndSettle();

          expect(api.chatChannelStarsUpdated, const [
            (channelId: 9, starred: true),
          ]);
          expect(shell.chat.channel(_site, 9)?.membership.starred, isTrue);
          await tester.tap(titleAction, buttons: kSecondaryMouseButton);
          await tester.pumpAndSettle();
          expect(find.text('Remove from starred channels'), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('chat-channel-menu-star-9')),
          );
          await tester.pumpAndSettle();
          expect(api.chatChannelStarsUpdated, const [
            (channelId: 9, starred: true),
            (channelId: 9, starred: false),
          ]);
          expect(shell.chat.channel(_site, 9)?.membership.starred, isFalse);
        },
      );

      test('select the owning site for imperative thread opening', () async {
        await shell.chat.loadChannels(_otherSite);

        shell.openChatThread(
          siteUrl: _otherSite,
          channelId: 12,
          threadId: 7,
          messageId: 91,
          focusComposer: true,
        );

        expect(shell.currentInstance?.url, _otherSite);
        expect(shell.contentStack.map((route) => route.id), [
          'chat-c-12',
          'chat-c-12-t-7',
        ]);
        expect(shell.chatNavigation.value?.messageId, 91);
        expect(shell.chatNavigation.value?.focusComposer, isTrue);
      });
    });
  });

  test('chat opened in a new tab from the waiting homepage and left again '
      'lands on Trending', () async {
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    SiteConfig config() => SiteConfig(
      defaultHomepage: 'hot',
      plugins: PluginData.none.withValue(
        chatSettingsDataKey,
        const ChatSettings(searchEnabled: true),
      ),
    );
    final gate = Completer<void>();
    final api = FakeDiscourseApi(
      user: _user,
      siteConfigGate: gate,
      siteConfigs: {_site: config()},
      feeds: const {'/latest.json': [], '/hot.json': []},
      chatChannelsBySite: {
        _site: ChatChannels(public: [_channel(9)]),
      },
    );
    final shell = ShellController(
      plugins: installedPlugins,
      instanceStore: FakeInstanceStore([
        instance('meta.discourse.org').copyWith(user: _user, config: config()),
      ]),
      api: api,
      authenticator: FakeAuthenticator()..keys[_site] = 'meta-key',
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      ownsApi: false,
    );
    addTearDown(() async {
      shell.dispose();
      await shell.pluginTeardown;
    });
    await shell.load();
    shell.desktopTopicTabs = true;
    await settle();
    final home = shell.activeTabId!;
    // The second panel opens on a Latest list of its own.
    final launchReads = api.feedPaths.length;
    await shell.pluginSession
        .require(chatShellService)
        .openPluginUrl('$_site/chat/c/-/9', origin: PluginLinkOrigin.newTab);
    await settle();
    final chatTab = shell.currentWorkspace!.tabs
        .firstWhere((tab) => tab.id != home && tab.panel == ForumPanel.main)
        .id;
    shell.selectTab(chatTab);
    await settle();
    shell.deactivatePluginPane(chatPluginId);
    await settle();
    expect(shell.currentFeed, isNull);

    gate.complete();
    await settle();
    expect(shell.activeTabId, chatTab);
    expect(shell.currentContent?.id, 'hot');
    expect(api.feedPaths.skip(launchReads), isNot(contains('/latest.json')));
  });
}

/// Holds only channel-detail reads, so a link can pass the followed snapshot
/// and then wait on the channel it has to fetch on its own.
final class _ChannelDetailGateApi extends FakeDiscourseApi {
  _ChannelDetailGateApi({
    super.user,
    super.feeds,
    super.chatChannelGate,
    super.chatThreadGate,
    super.chatChannelsBySite,
    super.chatChannelsById,
    super.chatThreadsByKey,
    super.chatBrowsePagesByKey,
    super.chatChannelThreadPagesByKey,
    this.channelDetailGate,
  });

  final Completer<void>? channelDetailGate;

  /// Channel-detail reads that reached the gate, before any is released.
  final List<int> heldChannelDetails = [];

  @override
  Future<ChatChannel> chatChannel({
    required String siteUrl,
    required String apiKey,
    required int channelId,
    String? clientId,
  }) async {
    heldChannelDetails.add(channelId);
    await channelDetailGate?.future;
    return super.chatChannel(
      siteUrl: siteUrl,
      apiKey: apiKey,
      channelId: channelId,
      clientId: clientId,
    );
  }
}
