import 'dart:io';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:path_provider/path_provider.dart';

import '../gifs/gifs_contract.dart';
import 'chat_api.dart';
import 'chat_api_client.dart';
import 'chat_bookmark.dart';
import 'chat_bookmark_link_resolver.dart';
import 'chat_composer.dart';
import 'chat_controller.dart';
import 'chat_conversation.dart';
import 'chat_inbox_rooms.dart';
import 'chat_message_contract.dart';
import 'chat_notification_counter.dart';
import 'chat_plugin.dart';
import 'chat_preview_contract.dart';
import 'chat_search_controller.dart';
import 'chat_send_outbox.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';
import 'chat_typing.dart';

const chatModule = ChatModule();

// Message history gets the largest partition in this private plugin store;
// site fairness keeps an extended channel session from flushing other forums.
const _chatEntityStorePolicy = StorePolicy(
  maxEntries: 4096,
  maxEntriesPerSite: 2048,
  maxEntriesPerSiteAndType: 1536,
);

typedef ChatApiFactory = ChatApi Function(PluginApiTransport transport);

/// Builds Chat's private record store under the policy Chat sizes it with.
typedef ChatStoreFactory = Store Function(StorePolicy policy);

final class ChatModule implements PluginModule {
  const ChatModule({
    this.apiFactory,
    this.storeFactory,
    this.clock,
    this.sendOutbox,
  });

  /// Null keeps failed messages in the application support directory.
  final ChatSendOutbox? sendOutbox;

  final ChatApiFactory? apiFactory;
  final ChatStoreFactory? storeFactory;

  /// Chat's wall clock, which also measures how long the app was away.
  final DateTime Function()? clock;

  @override
  PluginDescriptor get descriptor => PluginDescriptor(
    id: chatPluginId,
    dependencies: [const PluginDependency(gifsPluginId, optional: true)],
    routeNamespaces: {'chat'},
    liveChannelScopes: {
      const PluginLiveChannelScope.prefix('/chat'),
      const PluginLiveChannelScope.prefix('/presence/chat'),
      const PluginLiveChannelScope.prefix('/presence/chat-reply'),
    },
  );

  @override
  void register(PluginRegistrar registrar) {
    registrar.addStaticContributionPoint(chatPreviewContributions);
    registrar.addStaticContributionPoint(chatMessageContributions);
    registrar.addCapability(const ChatPlugin());
    registrar.addRouteNamespace('chat');
    registrar.addLiveChannelScope(const PluginLiveChannelScope.prefix('/chat'));
    registrar.addLiveChannelScope(
      const PluginLiveChannelScope.prefix('/presence/chat'),
    );
    registrar.addLiveChannelScope(
      const PluginLiveChannelScope.prefix('/presence/chat-reply'),
    );
    registrar.addSession(
      (bindings, dependencies) {
        final transport = bindings.require(corePluginTransportPort);
        final requests = bindings.require(corePluginRequestPort);
        final store =
            storeFactory?.call(_chatEntityStorePolicy) ??
            Store(policy: _chatEntityStorePolicy);
        final siteState = bindings.require(corePluginSiteStatePort);
        final timezone = bindings.require(corePluginTimezonePort);
        final accountEvents = bindings.require(corePluginAccountEventsPort);
        final composerHost = bindings.require(corePluginComposerPort);
        final navigation = bindings.require(corePluginNavigationPort);

        final messages = ChatMessageCodec(
          bindings
              .require(corePluginStaticContributionsPort)
              .contributions(chatMessageContributions),
        );
        final chatApi =
            apiFactory?.call(transport) ??
            ChatApiClient(transport, decodeMessage: messages.decode);
        final gifs = dependencies.maybe(gifsPickerSessionService);
        final controller = ChatController(
          api: chatApi,
          typingApi: ChatTypingApi(transport),
          decodeMessage: messages.decode,
          messageContributions: messages.contributions,
          userOptionsHost: bindings.require(corePluginUserOptionsPort),
          requests: requests,
          store: store,
          currentUserFor: siteState.currentUserFor,
          siteConfigFor: siteState.siteConfigFor,
          siteConfigListenableFor: siteState.siteConfigListenableFor,
          cookingHost: bindings.require(corePluginCookingPort),
          timezoneHost: timezone,

          onChatNotificationsDelta: (siteUrl, delta) =>
              accountEvents.updateNotificationCounter(
                siteUrl,
                chatNotificationCounter.id,
                (current) => current + delta,
              ),
          onSiteUnreachable: accountEvents.markSiteUnreachable,
          clock: clock,
          sendOutbox:
              sendOutbox ??
              createChatSendOutbox(() async {
                final support = await getApplicationSupportDirectory();
                return File(
                  '${support.path}/plugins/chat/failed-sends-v1.json',
                );
              }),
          messageContextFor: (siteUrl) {
            final context = navigation.visibleTopicContext;
            if (context == null || context.siteUrl != siteUrl) return null;
            return (
              topicId: context.topicId,
              postIds: List.unmodifiable(context.postIds),
            );
          },
        );
        late final ChatShellService shell;
        final inboxRooms = ChatInboxRooms(
          controller.inboxFilters,
          listedInSide: (siteUrl) => shell.listsSide(siteUrl),
        );
        final conversations = ChatControllerConversationCapability(controller);
        final searchController = ChatSearchController(
          api: chatApi,
          requests: requests,
        );
        final bookmarkHost = bindings
            .require(corePluginBookmarkPort)
            .forTarget(chatMessageBookmarkTarget);
        final routeNavigation = bindings.require(corePluginRouteNavigationPort);
        shell = ChatShellService(
          chat: controller,
          host: navigation,
          routeNavigation: routeNavigation,
          presentationHost: switch (routeNavigation) {
            final PluginRoutePresentationHost host => host,
            _ => null,
          },
          openNewTopic: composerHost.openNewTopic,
          store: store,
          postFlagCatalog: bindings.require(corePluginPostFlagCatalogPort),
        );
        return PluginSessionContribution(
          lifecycle: _ChatSessionLifecycle(
            controller: controller,
            inboxRooms: inboxRooms,
            searchController: searchController,
            shell: shell,
          ),
          services: [
            PluginService<Object>(chatInboxRoomsService, inboxRooms),
            PluginService<Object>(chatConversationService, conversations),
            PluginService<Object>(chatControllerService, controller),
            PluginService<Object>(
              chatSearchControllerService,
              searchController,
            ),
            PluginService<Object>(chatShellService, shell),
            PluginService<Object>(chatBookmarkHostService, bookmarkHost),
            PluginService<Object>(chatComposerHostService, composerHost),

            PluginService<Object>(
              chatEmojiHostService,
              bindings.require(corePluginEmojiPort),
            ),
            PluginService<Object>(
              chatNotificationHostService,
              bindings.require(corePluginNotificationFeedPort),
            ),
            if (gifs case final GifPickerSession value)
              PluginService<Object>(chatGifsService, value),
          ],
          capabilities: [
            shell,
            ChatBookmarkLinkResolver(controller, bookmarkHost),
          ],
        );
      },
      requires: const [
        corePluginTransportPort,
        corePluginStaticContributionsPort,
        corePluginRequestPort,
        corePluginUserOptionsPort,
        corePluginSiteStatePort,
        corePluginCookingPort,
        corePluginTimezonePort,
        corePluginAccountEventsPort,
        corePluginNavigationPort,
        corePluginRouteNavigationPort,
        corePluginBookmarkPort,
        corePluginComposerPort,
        corePluginEmojiPort,
        corePluginNotificationFeedPort,

        corePluginPostFlagCatalogPort,
      ],
    );
  }
}

final class _ChatSessionLifecycle extends PluginSessionLifecycle {
  _ChatSessionLifecycle({
    required this.controller,
    required this.inboxRooms,
    required this.searchController,
    required this.shell,
  });

  final ChatController controller;
  final ChatInboxRooms inboxRooms;
  final ChatSearchController searchController;
  final ChatShellService shell;

  @override
  void setForeground(bool foreground) => controller.setForeground(foreground);

  @override
  void forget(String siteUrl) {
    controller.forget(siteUrl);
    searchController.forget(siteUrl);
  }

  @override
  void close() {
    inboxRooms.dispose();
    shell.dispose();
    controller.dispose();
    searchController.dispose();
  }
}
