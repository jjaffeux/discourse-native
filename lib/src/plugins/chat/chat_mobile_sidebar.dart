import 'dart:math' as math;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'chat_browse_navigation.dart';
import 'chat_browse_skeleton.dart';
import 'chat_inbox.dart';
import 'chat_inbox_filters.dart';
import 'chat_listing.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';

/// The Chats page, which is also chat's side on a phone: chat's list under
/// its controls, kept across a visit to a conversation.
class ChatMobileSidebar extends StatelessWidget {
  const ChatMobileSidebar({super.key, required this.siteUrl});

  final String siteUrl;

  @override
  Widget build(BuildContext context) {
    final chat = PluginUiScope.require(context, chatControllerService);
    final shell = PluginUiScope.require(context, chatShellService);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final page = DPageSurface.headed(
      title: Text(context.l10n.chats, key: const ValueKey('chat-inbox-title')),
      controls: ContentReadingLaneBox(
        padding: EdgeInsets.zero,
        child: ChatListingSearchField(
          siteUrl: siteUrl,
          place: ChatInboxPlace.page,
        ),
      ),
      adaptiveBodyBuilder: (context, lazy) => ContentReadingLane(
        builder: (context, lane) {
          final dock = DScrollChrome.bottomInsetOf(context);
          final padding = lane.padding.add(
            EdgeInsets.only(bottom: math.max(0, dock - keyboard)),
          );
          return ChatListing(
            siteUrl: siteUrl,
            place: ChatInboxPlace.page,
            frame: ChatInboxRowFrame.page,
            builder: (context, view) {
              final content = view.loading
                  ? ChatBrowseSkeleton(
                      page: ChatBrowsePage.chats,
                      scrollable: lazy,
                      padding: padding.add(
                        EdgeInsets.symmetric(
                          horizontal: ChatInboxRowFrame.page.edge,
                        ),
                      ),
                    )
                  : lazy
                  ? ListView.builder(
                      key: PageStorageKey(('mobile-chat-list', siteUrl)),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: padding,
                      itemCount: view.entries.length,
                      // Rows keep nothing alive, and the wrapper for it would
                      // be drawn again for every row on screen at each
                      // reorder.
                      addAutomaticKeepAlives: false,
                      // A chat that turns unread moves up its group. Finding
                      // a mounted row by its key keeps it, so only the row
                      // that changed is drawn again.
                      findChildIndexCallback: view.indexOf,
                      itemBuilder: (context, index) => view.entries[index],
                    )
                  : Padding(
                      padding: padding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: view.entries,
                      ),
                    );
              return lazy
                  ? DPullToRefresh(
                      key: ValueKey(siteUrl),
                      onRefresh:
                          view.loading ||
                              view.refreshing ||
                              !shell.chatAvailable(siteUrl)
                          ? null
                          : () => chat.loadChannels(siteUrl, force: true),
                      child: content,
                    )
                  : content;
            },
          );
        },
      ),
    );
    // The shell paints the sheet and dock behind the keyboard. Inset the
    // list viewport so every result can still scroll into view.
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: page,
    );
  }
}
