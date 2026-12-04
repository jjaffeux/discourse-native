import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'chat_browse_navigation.dart';
import 'chat_browse_skeleton.dart';
import 'chat_channel.dart';
import 'chat_controller.dart';
import 'chat_conversation_avatar.dart';
import 'chat_inbox_row.dart';
import 'chat_message.dart';
import 'chat_name_policy_builder.dart';
import 'chat_reader_time.dart';
import 'chat_route.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';
import 'chat_thread.dart';
import 'chat_thread_channel_filter.dart';
import 'chat_thread_directory.dart';
import 'chat_user_avatar.dart';

Future<void> showChatThreadsSheet(
  BuildContext context, {
  required String siteUrl,
}) => showDSheet<void>(
  context: context,
  side: DSheetSide.bottom,
  variant: DSheetVariant.adaptiveMenu,
  sizeToContent: false,
  builder: (context, sheet) => DSheetContent(
    key: const ValueKey('chat-threads-sheet'),
    side: DSheetSide.bottom,
    variant: DSheetVariant.adaptiveMenu,
    sizeToContent: false,
    scrollWholeSheet: false,
    showCloseButton: false,
    semanticLabel: context.l10n.threads,
    children: [
      const DSheetHeader(children: []),
      Expanded(
        child: PluginUiScope.own(
          chatControllerService.owner,
          ChatMyThreadsView(siteUrl: siteUrl, onOpenFromSheet: sheet.close),
        ),
      ),
    ],
  ),
);

class ChatMyThreadsView extends StatefulWidget {
  const ChatMyThreadsView({
    super.key,
    required this.siteUrl,
    this.onOpenFromSheet,
  });

  final String siteUrl;
  final VoidCallback? onOpenFromSheet;

  @override
  State<ChatMyThreadsView> createState() => _ChatMyThreadsViewState();
}

class _ChatMyThreadsViewState extends State<ChatMyThreadsView> {
  late ChatController _chat;
  late final ScrollController _scroll;
  late ChatThreadDirectory _directory;
  ChatShellService? _shell;
  VoidCallback? _unregisterRefresher;
  bool _ready = false;
  String _words = '';
  final _field = FocusNode(debugLabel: 'Find a thread');

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindDirectory();
  }

  @override
  void didUpdateWidget(ChatMyThreadsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindDirectory();
  }

  void _bindDirectory() {
    final chat = PluginUiScope.require(context, chatControllerService);
    final shell = PluginUiScope.require(context, chatShellService);
    if (_ready &&
        identical(chat, _chat) &&
        identical(shell, _shell) &&
        _directory.siteUrl == widget.siteUrl &&
        _directory.isCurrent) {
      return;
    }
    _unregisterRefresher?.call();
    if (_ready) _directory.dispose();
    _chat = chat;
    _shell = shell;
    _ready = true;
    _directory = ChatThreadDirectory(_chat, widget.siteUrl);
    _unregisterRefresher = shell.registerRouteRefresher(
      widget.siteUrl,
      ChatRoute.myThreadsRouteId,
      () => _directory.load(reset: true),
    );
    unawaited(_directory.load());
  }

  @override
  void dispose() {
    _unregisterRefresher?.call();
    if (_ready) _directory.dispose();
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _directory,
    builder: (context, _) {
      final terms = _words.trim().toLowerCase().split(RegExp(r'\s+'));
      final threads = _words.trim().isEmpty
          ? _directory.threads
          : _directory.threads.where((thread) {
              final original = thread.originalMessage;
              final text = [
                thread.title,
                _chat.channel(widget.siteUrl, thread.channelId)?.title,
                thread.preview?.lastReplyExcerpt,
                original?.excerpt ?? original?.message,
              ].whereType<String>().join(' ').toLowerCase();
              return terms.every(text.contains);
            }).toList();
      final error = _directory.error;
      final hasMore = _directory.hasMore;
      final hasFooter = _directory.loading || error != null || hasMore;
      Widget item(BuildContext context, int index) {
        if (index < threads.length) {
          final row = ChatBrowseThreadRow(
            siteUrl: widget.siteUrl,
            thread: threads[index],
            onOpened: widget.onOpenFromSheet,
          );
          // The rule parts one read row from the next. A boxed row has none
          // on either side, and there is no row before the first.
          final ruled =
              index > 0 &&
              !threads[index].hasNewReplies &&
              !threads[index - 1].hasNewReplies;
          return !ruled
              ? row
              : Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: ChatInboxRowFrame.plain.edge,
                      ),
                      child: const DSeparator(),
                    ),
                    row,
                  ],
                );
        }
        if (_directory.loading) {
          return const ChatBrowseSkeleton(
            page: ChatBrowsePage.threads,
            rows: 2,
          );
        }
        if (error == null) {
          return ScrollPageTrigger(
            enabled: hasMore,
            onLoad: () => unawaited(_directory.load()),
            child: const SizedBox.shrink(),
          );
        }
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error),
              DButton(
                label: Text(context.l10n.tryAgain),
                onPressed: () => unawaited(_directory.load()),
              ),
            ],
          ),
        );
      }

      void selectChannel(ChatChannel? channel) {
        if (_directory.select(channel?.id) && _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      }

      if (widget.onOpenFromSheet != null) {
        final l10n = context.l10n;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DSpacing.md),
              child: SheetSearch(
                inputKey: const ValueKey('chat-threads-search'),
                focusNode: _field,
                hintText: l10n.findAThread,
                onChanged: (value) {
                  setState(() => _words = value);
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                },
              ),
            ),
            Expanded(
              child: SheetSearchHold(
                focusNode: _field,
                child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsets.all(DSpacing.sm),
                          child: ChatThreadChannelFilter(
                            directory: _directory,
                            onSelected: selectChannel,
                            sheet: true,
                          ),
                        ),
                      ),
                    ),
                    if (threads.isEmpty && !hasFooter)
                      SliverToBoxAdapter(
                        child: DEmpty(
                          children: [
                            DEmptyDescription(
                              _words.trim().isNotEmpty
                                  ? l10n.noResults
                                  : _directory.selectedChannel == null
                                  ? l10n.noChatThreadsYet
                                  : l10n.noThreadsInThisChannel,
                            ),
                          ],
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      sliver: SliverList.builder(
                        itemCount: threads.length + (hasFooter ? 1 : 0),
                        itemBuilder: item,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      }

      final content = DPageSurface.headed(
        title: Text(context.l10n.threads),
        controls: ContentReadingLaneBox(
          padding: EdgeInsets.zero,
          child: Wrap(
            spacing: DSpacing.sm,
            runSpacing: DSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const ChatBrowseBack(),
              ChatThreadChannelFilter(
                directory: _directory,
                onSelected: selectChannel,
              ),
            ],
          ),
        ),
        adaptiveBodyBuilder: (context, lazy) {
          Widget buildBody() {
            if (_directory.loading && !_directory.loaded) {
              return ContentReadingLane(
                basePadding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  16 + DScrollChrome.bottomInsetOf(context),
                ),
                builder: (context, lane) => ChatBrowseSkeleton(
                  page: ChatBrowsePage.threads,
                  scrollable: lazy,
                  padding: lane.padding,
                ),
              );
            }
            if (threads.isEmpty && !hasFooter) {
              return ChatThreadListMessage(
                scrollable: lazy,
                icon: DIcons.comments,
                message: _directory.selectedChannel == null
                    ? context.l10n.noChatThreadsYet
                    : context.l10n.noThreadsInThisChannel,
              );
            }
            final count = threads.length + (hasFooter ? 1 : 0);
            return ContentReadingLane(
              basePadding: EdgeInsets.only(
                bottom: 16 + DScrollChrome.bottomInsetOf(context),
              ),
              builder: (context, lane) => lazy
                  ? ListView.builder(
                      key: const PageStorageKey('chat-my-threads'),
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: lane.padding,
                      itemCount: count,
                      itemBuilder: item,
                    )
                  : Padding(
                      padding: lane.padding,
                      child: Column(
                        children: [
                          for (var index = 0; index < count; index++)
                            item(context, index),
                        ],
                      ),
                    ),
            );
          }

          return lazy
              ? DPullToRefresh(
                  key: ObjectKey(_directory),
                  onRefresh: _directory.loading
                      ? null
                      : () => _directory.load(reset: true),
                  child: buildBody(),
                )
              : buildBody();
        },
      );
      return DScrollChromePagination(
        hasMore: hasMore,
        loading: _directory.loading,
        child: content,
      );
    },
  );
}

/// A thread on the Threads page, laid out as a channel is in chat's list: its
/// channel's mark, where it is with how much is new at the top right, its
/// title, then the last reply by its writer's face with when at the bottom
/// right.
class ChatBrowseThreadRow extends StatelessWidget {
  const ChatBrowseThreadRow({
    super.key,
    required this.siteUrl,
    required this.thread,
    this.onOpened,
  });
  final String siteUrl;
  final ChatThread thread;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _row);

  Widget _row(BuildContext context, NamePolicy policy) {
    final chat = PluginUiScope.require(context, chatControllerService);
    final tokens = DTokens.of(context);
    final channel = chat.channel(siteUrl, thread.channelId);
    final preview = thread.preview;
    final original = thread.originalMessage;
    final author =
        preview?.lastReplyUser ?? (preview == null ? original?.author : null);
    final title =
        _text(thread.title) ??
        _text(original?.excerpt) ??
        _text(original?.message) ??
        context.l10n.thread;
    final excerpt =
        _text(preview?.lastReplyExcerpt) ??
        (preview == null
            ? _text(original?.excerpt) ?? _text(original?.message)
            : null) ??
        context.l10n.noRepliesYetChatmythreadsview;
    final tracking = thread.tracking;
    // The server splits unread replies by notification level. Mentions can
    // be among those replies, or the only count for a mentions-only thread.
    final unreadReplies =
        tracking.unreadCount + tracking.watchedThreadsUnreadCount;
    final count = unreadReplies > 0 ? unreadReplies : tracking.mentionCount;
    final unread = count > 0;
    final time = chatTimeFor(context, siteUrl);
    final repliedAt =
        preview?.lastReplyAt ?? (preview == null ? original?.createdAt : null);
    final currentUserId = PluginUiScope.require(
      context,
      chatShellService,
    ).currentUser?.id;
    return ChatInboxRowSurface(
      itemKey: ValueKey('chat-my-thread-${thread.id}'),
      frame: ChatInboxRowFrame.plain,
      boxed: unread,
      semanticLabel: context.l10n.openThread(
        (channel == null).toString(),
        (unread).toString(),
        (title).toString(),
        (_replyCountLabel(thread.replyCount)).toString(),
        ((!(channel == null)) ? (channel.title) : '').toString(),
      ),
      onPressed: () => unawaited(_open(context, chat)),
      mark: channel == null
          ? DAvatar(
              dimension: ChatInboxRowFrame.mark,
              border: false,
              borderRadius: BorderRadius.circular(DRadius.bubble),
              decorative: true,
              fallback: const DAvatarFallback(child: DIcon(DIcons.hashtag)),
            )
          : ChatConversationAvatar(
              siteUrl: siteUrl,
              channel: channel,
              size: ChatInboxRowFrame.mark,
            ),
      words: ChatInboxRowWords(
        over: Text(channel?.title ?? context.l10n.chat),
        count: unread
            ? DBadge.unreadChip(
                key: ValueKey('chat-my-thread-unread-${thread.id}'),
                count: count,
                semanticLabel: context.l10n.unreadChatplugin(count),
              )
            : null,
        name: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
            color: unread ? tokens.foreground : tokens.titleRead,
          ),
        ),
        line: Row(
          children: [
            if (author != null && author.id != currentUserId)
              ChatSaidBy(
                key: ValueKey('chat-my-thread-said-by-${thread.id}'),
                siteUrl: siteUrl,
                userId: author.id,
                name: policy.author(
                  username: author.username,
                  name: author.name,
                ),
                avatarUrl: author.avatarUrl ?? preview?.lastReplyAvatarUrl,
              ),
            Expanded(
              child: Text(
                excerpt,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        tail: repliedAt == null
            ? null
            : Text(
                chatInboxActivityLabel(
                  context,
                  time.local(repliedAt),
                  time.local(DateTime.now()),
                ),
              ),
      ),
    );
  }

  Future<void> _open(BuildContext context, ChatController chat) async {
    await _openThreadRow(context, chat, siteUrl, thread, onOpened: onOpened);
  }
}

class ChatThreadListRow extends StatelessWidget {
  const ChatThreadListRow({
    super.key,
    required this.siteUrl,
    required this.thread,
    this.showChannel = true,
    this.nestedPreview = false,
    this.keyPrefix = 'chat-my-thread',
  });

  final String siteUrl;
  final ChatThread thread;
  final bool showChannel;
  final bool nestedPreview;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _row);

  Widget _row(BuildContext context, NamePolicy policy) {
    final chat = PluginUiScope.require(context, chatControllerService);
    final channel = chat.channel(siteUrl, thread.channelId);
    final original = thread.originalMessage;
    final author = original?.author;
    final preview = thread.preview;
    final unread =
        thread.tracking.unreadCount > 0 ||
        thread.tracking.mentionCount > 0 ||
        thread.tracking.watchedThreadsUnreadCount > 0;
    final title =
        _text(thread.title) ??
        _text(original?.excerpt) ??
        _text(original?.message) ??
        context.l10n.thread;
    final latestName =
        _text(_authorLabel(policy, preview?.lastReplyUser)) ??
        _text(preview?.lastReplyUsername);
    final latestExcerpt = _text(preview?.lastReplyExcerpt);
    Widget latestText(String? latestTime) {
      final latest = [
        if (latestName != null) '$latestName:',
        ?latestExcerpt,
        if (latestTime != null) '· $latestTime',
      ].join(' ');
      return Text(
        latest.isEmpty ? _replyCountLabel(thread.replyCount) : latest,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final semantics = StringBuffer(
      context.l10n.openThreadChatmythreadsview((title).toString()),
    );
    if (channel != null) {
      semantics.write(
        context.l10n.messageInChatmythreadsview((channel.title).toString()),
      );
    }
    if (unread) semantics.write(context.l10n.unreadChatmythreadsview);
    semantics.write(', ${_replyCountLabel(thread.replyCount)}.');
    if (preview case final value?) {
      final participants = _participantTotal(value);
      if (participants > 0) {
        semantics.write(context.l10n.messageChatmessagetile(participants));
      }
    }

    if (nestedPreview) {
      return _NestedThreadListRow(
        semanticLabel: semantics.toString(),
        rowKey: ValueKey<String>('$keyPrefix-${thread.id}'),
        siteUrl: siteUrl,
        thread: thread,
        channelTitle: channel?.title ?? context.l10n.chat,
        title: title,
        unread: unread,
        showChannel: showChannel,
        keyPrefix: keyPrefix,
        onTap: () => unawaited(_open(context, chat)),
      );
    }
    return DItem(
      key: ValueKey<String>('$keyPrefix-${thread.id}'),
      shape: DItemShape.fullWidth,
      semanticLabel: semantics.toString(),
      onPressed: () => unawaited(_open(context, chat)),
      children: [
        DItemMedia(
          child: ChatUserAvatar(
            siteUrl: siteUrl,
            userId: author?.id ?? 0,
            url: author?.avatarUrl,
            flair: author?.flair,
            size: 40,
            fallback: _AvatarFallback(name: _authorLabel(policy, author)),
          ),
        ),
        DItemContent(
          children: [
            DItemTitle(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showChannel)
                    Text(
                      channel?.title ?? context.l10n.chat,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: unread
                        ? const TextStyle(fontWeight: FontWeight.w700)
                        : null,
                  ),
                ],
              ),
            ),
            DItemDescription(
              child: Row(
                children: [
                  UserStatusMessage(
                    siteUrl: siteUrl,
                    userId: preview?.lastReplyUser?.id,
                    status: preview?.lastReplyUser?.status,
                    size: 14,
                  ),
                  if (preview?.lastReplyUser?.status != null)
                    const SizedBox(width: 4),
                  Expanded(
                    child: switch (preview?.lastReplyAt) {
                      final at? => RelativeTimeBuilder(
                        when: at,
                        builder: (context, time) => latestText(time),
                      ),
                      null => latestText(null),
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        if (unread)
          DItemActions(
            children: [
              _ThreadUnreadBadge(
                thread: thread,
                key: ValueKey<String>('$keyPrefix-unread-${thread.id}'),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _open(BuildContext context, ChatController chat) async {
    await _openThreadRow(context, chat, siteUrl, thread);
  }
}

Future<void> _openThreadRow(
  BuildContext context,
  ChatController chat,
  String siteUrl,
  ChatThread thread, {
  VoidCallback? onOpened,
}) async {
  final shell = PluginUiScope.require(context, chatShellService);
  final session = chat.captureSession(siteUrl);
  final sourceTab = shell.activeTabId;
  final sourceIdentity = shell.currentContent?.destination.identity;
  bool ownsActivation() =>
      context.mounted &&
      session.isCurrent &&
      shell.currentSiteUrl == siteUrl &&
      shell.activeTabId == sourceTab &&
      shell.currentContent?.destination.identity == sourceIdentity &&
      identical(PluginUiScope.optional(context, chatControllerService), chat) &&
      identical(PluginUiScope.optional(context, chatShellService), shell);
  if (!ownsActivation()) return;
  try {
    final channel = await chat.ensureChannel(siteUrl, thread.channelId);
    if (!context.mounted || !ownsActivation()) return;
    if (channel == null) throw StateError('Channel unavailable');
    onOpened?.call();
    shell.openThread(
      siteUrl: siteUrl,
      channelId: channel.id,
      threadId: thread.id,
    );
  } catch (_) {
    if (!context.mounted || !ownsActivation()) return;
    DToast.show(
      context,
      appL10n.couldNotOpenThisChatThread,
      type: DToastType.error,
    );
  }
}

class _NestedThreadListRow extends StatelessWidget {
  const _NestedThreadListRow({
    required this.rowKey,
    required this.semanticLabel,
    required this.siteUrl,
    required this.thread,
    required this.channelTitle,
    required this.title,
    required this.unread,
    required this.showChannel,
    required this.keyPrefix,
    required this.onTap,
  });

  final Key rowKey;
  final String semanticLabel;
  final String siteUrl;
  final ChatThread thread;
  final String channelTitle;
  final String title;
  final bool unread;
  final bool showChannel;
  final String keyPrefix;
  final VoidCallback onTap;

  static const double _compactBreakpoint = 560;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DItem.preview(
      key: rowKey,
      semanticLabel: semanticLabel,
      onPressed: onTap,
      previewKey: ValueKey<String>('$keyPrefix-preview-surface-${thread.id}'),
      builder: (context, constraints) {
        final width = ContentReadingLane.breakpointWidthOf(
          context,
          constraints.maxWidth,
        );
        final compact = width < _compactBreakpoint;
        return (
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showChannel) ...[
                Row(
                  children: [
                    DIcon(
                      DIcons.comment,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        channelTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: compact ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (unread) ...[
                    const SizedBox(width: 12),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _ThreadUnreadBadge(
                        thread: thread,
                        key: ValueKey<String>('$keyPrefix-unread-${thread.id}'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          preview: _LatestReplyCard(
            key: ValueKey<String>('$keyPrefix-preview-${thread.id}'),
            siteUrl: siteUrl,
            thread: thread,
            compact: compact,
            keyPrefix: keyPrefix,
          ),
        );
      },
    );
  }
}

class _LatestReplyCard extends StatelessWidget {
  const _LatestReplyCard({
    super.key,
    required this.siteUrl,
    required this.thread,
    required this.compact,
    required this.keyPrefix,
  });

  final String siteUrl;
  final ChatThread thread;
  final bool compact;
  final String keyPrefix;

  static const double _avatarSize = 40;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _row);

  Widget _row(BuildContext context, NamePolicy policy) {
    final original = thread.originalMessage;
    final originalAuthor = original?.author;
    final preview = thread.preview;
    final replyUser = preview?.lastReplyUser;
    final fallbackAuthor = preview == null ? originalAuthor : null;
    final displayedUser = replyUser ?? fallbackAuthor;
    final latestName =
        _text(_authorLabel(policy, replyUser)) ??
        _text(preview?.lastReplyUsername) ??
        _text(_authorLabel(policy, fallbackAuthor));
    final latestExcerpt =
        _text(preview?.lastReplyExcerpt) ??
        (preview == null
            ? _text(original?.excerpt) ?? _text(original?.message)
            : null);
    final latestAt =
        preview?.lastReplyAt ?? (preview == null ? original?.createdAt : null);
    final latestAvatarUrl =
        replyUser?.avatarUrl ??
        preview?.lastReplyAvatarUrl ??
        fallbackAuthor?.avatarUrl;
    final latestStatus = replyUser?.status ?? fallbackAuthor?.status;
    final avatar = ChatUserAvatar(
      siteUrl: siteUrl,
      userId: displayedUser?.id ?? 0,
      url: latestAvatarUrl,
      flair: displayedUser?.flair,
      size: _avatarSize,
      fallback: _AvatarFallback(name: latestName),
    );
    final copy = _LatestReplyCopy(
      siteUrl: siteUrl,
      userId: displayedUser?.id,
      status: latestStatus,
      name: latestName,
      at: latestAt,
      excerpt:
          latestExcerpt ??
          (thread.replyCount == 0
              ? context.l10n.noRepliesYetChatmythreadsview
              : context.l10n.latestReplyChatmythreadsview),
      compact: compact,
    );
    final activity = _ThreadActivity(
      siteUrl: siteUrl,
      thread: thread,
      keyPrefix: keyPrefix,
    );

    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 11),
                  Expanded(child: copy),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: _avatarSize + 11),
                child: activity,
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              avatar,
              const SizedBox(width: 11),
              Expanded(child: copy),
              const SizedBox(width: 16),
              activity,
            ],
          );
  }
}

class _LatestReplyCopy extends StatelessWidget {
  const _LatestReplyCopy({
    required this.siteUrl,
    required this.userId,
    required this.status,
    required this.name,
    required this.at,
    required this.excerpt,
    required this.compact,
  });

  final String siteUrl;
  final int? userId;
  final UserStatus? status;
  final String? name;
  final DateTime? at;
  final String excerpt;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (name != null || at != null || status != null)
          Row(
            children: [
              if (name case final value?)
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              UserStatusMessage(
                siteUrl: siteUrl,
                userId: userId,
                status: status,
                size: 14,
                leadingGap: name == null ? 0 : 4,
              ),
              if (at case final value?) ...[
                if (name != null || status != null) const SizedBox(width: 6),
                RelativeTimeText(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        if (name != null || at != null || status != null)
          const SizedBox(height: 3),
        Text(
          excerpt,
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

class _ThreadActivity extends StatelessWidget {
  const _ThreadActivity({
    required this.siteUrl,
    required this.thread,
    required this.keyPrefix,
  });

  final String siteUrl;
  final ChatThread thread;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = thread.preview;
    final participants = preview == null ? 0 : _participantTotal(preview);
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          _replyCountLabel(thread.replyCount),
          key: ValueKey<String>('$keyPrefix-replies-${thread.id}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        if (preview != null && participants > 0)
          _ThreadParticipants(
            key: ValueKey<String>('$keyPrefix-participants-${thread.id}'),
            siteUrl: siteUrl,
            preview: preview,
            background: DCard.surfaceColorOf(context),
          ),
      ],
    );
  }
}

class _ThreadParticipants extends StatelessWidget {
  const _ThreadParticipants({
    super.key,
    required this.siteUrl,
    required this.preview,
    required this.background,
  });

  final String siteUrl;
  final ChatThreadPreview preview;
  final Color background;

  static const double _avatarSize = 24;
  static const double _avatarStep = 16;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _row);

  Widget _row(BuildContext context, NamePolicy policy) {
    final theme = Theme.of(context);
    final users = _visibleParticipants(preview.participantUsers);
    final hidden = (_participantTotal(preview) - users.length).clamp(
      0,
      1 << 31,
    );
    final stackWidth = users.isEmpty
        ? 0.0
        : _avatarSize + ((users.length - 1) * _avatarStep);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (users.isNotEmpty)
          SizedBox(
            width: stackWidth,
            height: _avatarSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final (index, user) in users.indexed)
                  Positioned(
                    left: index * _avatarStep,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: background,
                        shape: BoxShape.circle,
                        border: Border.all(color: background),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(1),
                        child: ChatUserAvatar(
                          siteUrl: siteUrl,
                          userId: user.id,
                          url: user.avatarUrl,
                          flair: user.flair,
                          size: _avatarSize - 4,
                          fallback: _AvatarFallback(
                            name: policy.author(
                              username: user.username,
                              name: user.name,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (hidden > 0) ...[
          if (users.isNotEmpty) const SizedBox(width: 5),
          Text(
            '+$hidden',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _AvatarFallback extends StatelessWidget {
  const _AvatarFallback({this.name});

  final String? name;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Center(
      child: Text(switch (_text(name)) {
        final value? => value.characters.first.toUpperCase(),
        _ => '?',
      }),
    ),
  );
}

class ChatThreadListMessage extends StatelessWidget {
  const ChatThreadListMessage({
    super.key,
    required this.icon,
    required this.message,
    this.action,
    this.onAction,
    this.scrollable = true,
  });

  final bool scrollable;
  final DIconData icon;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final content = DEmpty(
      children: [
        DEmptyHeader(
          children: [
            DEmptyMedia(variant: DEmptyMediaVariant.icon, child: DIcon(icon)),
            DEmptyTitle(message),
          ],
        ),
        if (action case final label?)
          DEmptyContent(
            children: [DButton(label: Text(label), onPressed: onAction)],
          ),
      ],
    );
    return scrollable
        ? CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverFillRemaining(hasScrollBody: false, child: content),
            ],
          )
        : Center(child: content);
  }
}

String _replyCountLabel(int count) => countLabel(count, CountNoun.reply);

int _participantTotal(ChatThreadPreview preview) {
  final serialized = preview.participantUsers.length;
  final reported = preview.participantCount ?? serialized;
  return reported < serialized ? serialized : reported;
}

List<ChatMessageAuthor> _visibleParticipants(
  List<ChatMessageAuthor> participants,
) => participants.length <= 3
    ? participants
    : [participants[0], participants[1], participants.last];

String? _text(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

class _ThreadUnreadBadge extends StatelessWidget {
  const _ThreadUnreadBadge({super.key, required this.thread});

  final ChatThread thread;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).discourse;
    final tracking = thread.tracking;
    final urgent = tracking.mentionCount + tracking.watchedThreadsUnreadCount;
    // ChatThreadUnreadIndicator prefers urgent counts to ordinary unreads.
    final count = urgent > 0 ? urgent : tracking.unreadCount;
    return DBadge(
      backgroundColor: urgent > 0
          ? colors.success
          : colors.notificationIndicator,
      foregroundColor: colors.notificationForeground,
      semanticLabel: context.l10n.unreadChatplugin(count),
      child: Text(count > 99 ? '99+' : '$count'),
    );
  }
}

String? _authorLabel(NamePolicy policy, ChatMessageAuthor? author) =>
    author == null
    ? null
    : policy.author(username: author.username, name: author.name);
