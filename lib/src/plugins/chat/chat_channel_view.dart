import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'chat_channel.dart';
import 'chat_channel_header.dart';
import 'chat_composer.dart';
import 'chat_controller.dart';
import 'chat_message.dart';
import 'chat_message_body_staging.dart';
import 'chat_message_tile.dart';
import 'chat_name_policy_builder.dart';
import 'chat_pinned_bar.dart';
import 'chat_preview.dart';
import 'chat_route.dart';
import 'chat_scroll_layout_observer.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';
import 'chat_stream.dart';
import 'chat_stream_target.dart';
import 'chat_view_lifetime.dart';
import 'chat_viewport_transitions.dart';

class ChatChannelView extends StatelessWidget {
  const ChatChannelView({
    super.key,
    required this.channelId,
    this.autofocusMessageStream = true,
    this.autofocusComposer = true,
    this.showHeader = true,
  });

  final int channelId;
  final bool autofocusMessageStream;
  final bool autofocusComposer;
  final bool showHeader;

  @override
  Widget build(BuildContext context) =>
      PluginServiceSelector<ChatShellService, ChatPaneShellInputs?>(
        service: chatShellService,
        select: selectChatPaneShellInputs,
        builder: (context, inputs, _) {
          if (inputs == null) return const SizedBox.shrink();
          final chat = PluginUiScope.require(context, chatControllerService);
          // Sheet and history motion can reuse the live pane's painted layer.
          return RepaintBoundary(
            child: _ChatChannelBody(
              key: ValueKey((inputs.siteUrl, channelId, chat)),
              siteUrl: inputs.siteUrl,
              channelId: channelId,
              showTimeGapDays: inputs.showTimeGapDays,
              chat: chat,
              autofocusMessageStream: autofocusMessageStream,
              autofocusComposer: autofocusComposer,
              showHeader: showHeader,
            ),
          );
        },
      );
}

/// What a chat pane and the message rows it holds read from the shell.
///
/// Notification totals, the current route and forum focus also notify
/// [ChatShellService], and redrawing a pane for them redrew every message it
/// held. Beyond a pane's own inputs, the account and the flag catalog are read
/// by message rows that have no listener for them. The account is selected as
/// the fields the permission checks read, because a draft count, a status or
/// do-not-disturb replaces its record too. The channel pane and the thread
/// workspace both select this, so a shell input that either pane or its rows
/// come to read belongs here.
typedef ChatPaneShellInputs = ({
  String siteUrl,
  int showTimeGapDays,
  ChatAccountAccess? account,
  List<PostFlagType> flagTypes,
});

/// Null while no site is current.
ChatPaneShellInputs? selectChatPaneShellInputs(ChatShellService shell) =>
    switch (shell.currentSiteUrl) {
      null => null,
      final siteUrl => (
        siteUrl: siteUrl,
        showTimeGapDays: shell.showTimeGapDaysFor(siteUrl),
        account: shell.currentUser?.chatAccountAccess,
        flagTypes: shell.postFlagTypesFor(siteUrl),
      ),
    };

class _ChatChannelBody extends StatefulWidget {
  const _ChatChannelBody({
    super.key,
    required this.siteUrl,
    required this.channelId,
    required this.showTimeGapDays,
    required this.chat,
    required this.autofocusMessageStream,
    required this.autofocusComposer,
    required this.showHeader,
  });

  final String siteUrl;
  final int channelId;
  final int showTimeGapDays;
  final ChatController chat;
  final bool autofocusMessageStream;
  final bool autofocusComposer;
  final bool showHeader;

  @override
  State<_ChatChannelBody> createState() => _ChatChannelBodyState();
}

class _ChatChannelBodyState extends State<_ChatChannelBody> {
  static const _maxHeaderShare = 0.4;
  static const _loading = DPageReadingLaneBox(
    limitContentSize: true,
    child: _ChatLoadingSkeleton(key: ValueKey('chat-loading-skeleton')),
  );
  bool _positioned = false;

  final _headerScrollController = ScrollController();
  late final ChatViewLifetime _viewing = ChatViewLifetime(
    chat: widget.chat,
    siteUrl: widget.siteUrl,
    target: ChatChannelTarget(widget.channelId),
    onAcquire: () {
      if (_opened) _openVisit();
    },
    onShellChanged: _handleShellChanged,
    onReaderChanged: _handleTimeChanged,
  );
  Listenable? _navigation;
  Listenable? _timeChanges;
  bool _opened = false;
  List<int>? _projectedMessageIds;
  List<int>? _projectedLocalMessageIds;
  int? _projectedLastRead;
  int? _projectedRevision;
  int? _projectedFetches;
  int? _projectedShowTimeGapDays;
  String? _projectedTimezone;
  List<ChatStreamItem> _items = const [];
  int? _highlightMessageId;
  int? _highlightAfterFetches;
  int _highlightRequest = 0;
  bool _selectingMessages = false;
  final Set<int> _selectedMessageIds = {};
  ChatMessage? _editingMessage;
  int _composerFocusRequest = 0;
  final ChatUploadDropController _uploadDropController =
      ChatUploadDropController();

  void _handleShellChanged() {
    if (_projectedTimezone != widget.chat.timeFor(widget.siteUrl).name) {
      _handleTimeChanged();
    }
  }

  void _handleTimeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final timeChanges = widget.chat.timeChanges;
    if (!identical(timeChanges, _timeChanges)) {
      _timeChanges?.removeListener(_handleTimeChanged);
      _timeChanges = timeChanges..addListener(_handleTimeChanged);
    }
    final shell = PluginUiScope.require(context, chatShellService);
    _viewing.bind(
      shell,
      tickerEnabled: TickerMode.valuesOf(context).enabled,
      readerId: shell.tabIdOf(context),
    );

    final navigation = shell.navigation;
    if (!identical(navigation, _navigation)) {
      _navigation?.removeListener(_consumeNavigation);
      _navigation = navigation;
      navigation.addListener(_consumeNavigation);
    }
    if (!_consumeNavigation() && !_opened) {
      _opened = true;
      _openVisit();
    }
  }

  void _openVisit() {
    final storage = PluginUiScope.visitStorageOf(context);
    final saved =
        storage?.readState(
              context,
              identifier: _chatHistoryKey(widget.siteUrl, widget.channelId),
            )
            as _ChatHistoryPosition?;
    unawaited(_viewing.reader.open(resumeMessageId: saved?.messageId));
  }

  bool _consumeNavigation() {
    if (!mounted) return false;
    final shell = PluginUiScope.require(context, chatShellService);
    if (!_viewing.tickerEnabled) {
      return false;
    }
    final pending = shell.navigation.take(
      siteUrl: widget.siteUrl,
      route: ChatRoute.channel(widget.channelId),
      tabId: shell.tabIdOf(context),
    );
    if (pending == null) return false;

    _opened = true;
    if (pending.messageId case final messageId?) {
      setState(() {
        _highlightMessageId = messageId;
        _highlightAfterFetches = _viewing.reader.stream.fetches;
        _highlightRequest++;
      });
    }
    unawaited(
      _viewing.reader.open(targetMessageId: pending.messageId, force: true),
    );
    return true;
  }

  @override
  void dispose() {
    _viewing.dispose();
    _timeChanges?.removeListener(_handleTimeChanged);
    _navigation?.removeListener(_consumeNavigation);
    _headerScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ChatStreamState>(
      valueListenable: _viewing.reader.changes,
      // The composer follows its own send state. Built outside the stream
      // builder, the same widget comes back on every arriving message, so an
      // idle composer is not rebuilt once per message.
      child: _buildComposer(context),
      builder: (context, stream, composer) =>
          ValueListenableBuilder<ChatChannel?>(
            valueListenable: widget.chat.channelRef(
              widget.siteUrl,
              widget.channelId,
            ),
            // The transcript and its rows watch the few channel fields they
            // read on their own. Built outside the channel builder, the same
            // transcript widget comes back when only the channel changes,
            // which the reader's dwell does every half second, so the held
            // rows are not rebuilt.
            child: _buildContent(stream),
            builder: (context, channel, content) => _buildChannel(
              stream,
              channel: channel,
              content: content!,
              composer: composer!,
            ),
          ),
    );
  }

  Widget _buildComposer(BuildContext context) => RepaintBoundary(
    child: ChatComposer(
      reader: _viewing.reader,
      key: ValueKey((widget.siteUrl, widget.channelId, 'composer')),
      siteUrl: widget.siteUrl,
      channelId: widget.channelId,
      uploadDropController: _uploadDropController,
      focusRequest:
          _composerFocusRequest +
          (widget.autofocusComposer && !context.isTouch ? 1 : 0),
      editingMessage: _editingMessage,
      onEditMessage: _editMessage,
      onEditFinished: _finishEditing,
    ),
  );

  Widget _buildContent(ChatStreamState stream) {
    final hasMessages =
        stream.messageIds.isNotEmpty || stream.localMessageIds.isNotEmpty;
    if (hasMessages) {
      // Local sends remain visible while the first page loads or has failed.
      _syncProjection(stream);
      return RepaintBoundary(
        child: ChatMessageStream(
          reader: _viewing.reader,
          siteUrl: widget.siteUrl,
          target: ChatChannelTarget(widget.channelId),
          items: _items,
          stream: stream,
          onLandingSettled: _preparingPhoneLayout ? _finishPhoneLayout : null,
          highlightMessageId: _highlightMessageId,
          highlightRequest: _highlightRequest,
          onHighlightComplete: _clearHighlight,
          onOpenThread: (preview) =>
              _openThread(context, widget.siteUrl, widget.channelId, preview),
          onJumpToMessage: _jumpToMessage,
          onReply: (message) => _replyToMessage(context, message),
          onEdit: _editMessage,
          selectingMessages: _selectingMessages,
          selectedMessageIds: _selectedMessageIds,
          onStartSelecting: _startSelecting,
          onSelectionChanged: _setMessageSelected,
          autofocus: widget.autofocusMessageStream,
        ),
      );
    } else if (stream.loading) {
      return _loading;
    } else if (stream.error case final error?) {
      return _Message(icon: DIcons.triangleExclamation, text: error);
    } else if (stream.isEmpty) {
      // The empty state is already at the live edge. Its first incoming
      // message must not put an active composer back into the loading state.
      _positioned = true;
      return _Message(icon: DIcons.comment, text: appL10n.noMessagesHereYet);
    }
    return const SizedBox.shrink();
  }

  bool get _preparingPhoneLayout =>
      !_positioned && context.isTouch && DScrollChrome.maybeOf(context) != null;

  void _finishPhoneLayout(ScrollPosition position) {
    DScrollChrome.settleInitialPosition(position);
    // Let the measured footer and the reversed list lay out together before
    // either paints. Normal scroll and focus transitions resume on reveal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_positioned) setState(() => _positioned = true);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget _buildChannel(
    ChatStreamState stream, {
    required ChatChannel? channel,
    required Widget content,
    required Widget composer,
  }) {
    final hasMessages =
        stream.messageIds.isNotEmpty || stream.localMessageIds.isNotEmpty;
    final prepare =
        _preparingPhoneLayout && (hasMessages || stream.error == null);
    final footer = context.isTouch
        ? Visibility(
            visible: !prepare,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: composer,
          )
        : composer;
    return ChatUploadDropRegion(
      controller: _uploadDropController,
      title: appL10n.dropFilesToUploadTo(
        (channel?.title ?? appL10n.chat).toString(),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => DPageSurface.scrollable(
          framed: false,
          titleText: channel?.title ?? appL10n.chat,
          holdTitleInBar: context.isTouch,
          titleLeading: context.isTouch
              ? DAvatar(
                  dimension: 11,
                  border: false,
                  decorative: true,
                  borderRadius: BorderRadius.circular(
                    channel?.isDirectMessage == true ? 6 : 3,
                  ),
                  fallback: DAvatarFallback(
                    backgroundColor:
                        channel?.categoryColor ??
                        DTokens.of(context).mutedForeground,
                    child: const SizedBox.shrink(),
                  ),
                )
              : null,
          floatingFooter: context.isTouch,
          hideHeaderOnScroll: true,
          minimumScrollExtent: 0,
          identity: (widget.siteUrl, widget.channelId, widget.chat),
          // Large text or pinned content can crowd a short page. Keep the
          // transcript reachable by limiting the header's share of the page.
          header: DSheetDragRegion(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight.isFinite
                    ? constraints.maxHeight * _maxHeaderShare
                    : double.infinity,
              ),
              child: DScrollViewport(
                controller: _headerScrollController,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.showHeader)
                      ChatChannelHeader(
                        siteUrl: widget.siteUrl,
                        channelId: widget.channelId,
                        channel: channel,
                        onOpenDetails: () =>
                            PluginUiScope.require(
                              context,
                              chatShellService,
                            ).openChannelInfo(
                              siteUrl: widget.siteUrl,
                              channelId: widget.channelId,
                            ),
                      ),
                    if (channel?.hasPinnedMessages == true)
                      ChatPinnedBar(
                        siteUrl: widget.siteUrl,
                        channel: channel!,
                        chat: widget.chat,
                        onJumpToMessage: _jumpToMessage,
                      ),
                  ],
                ),
              ),
            ),
          ),
          footer: _selectingMessages
              ? ChatMessageSelectionBar(
                  siteUrl: widget.siteUrl,
                  channelId: widget.channelId,
                  messageIds: _selectedMessageIds,
                  chat: widget.chat,
                  onCancel: _cancelSelecting,
                  allowMove: true,
                )
              : stream.error == null || hasMessages
              ? footer
              : null,
          bodyBuilder: (_, header) {
            if (!hasMessages) return header.inset(content, fullExtent: true);
            if (!context.isTouch) return content;
            return Stack(
              fit: StackFit.expand,
              children: [
                Offstage(offstage: prepare, child: content),
                if (prepare) header.inset(_loading, fullExtent: true),
              ],
            );
          },
        ),
      ),
    );
  }

  void _startSelecting(int messageId) {
    setState(() {
      _selectingMessages = true;
      _selectedMessageIds.add(messageId);
    });
  }

  void _editMessage(ChatMessage message) {
    setState(() => _editingMessage = message);
  }

  void _finishEditing() {
    if (_editingMessage != null) setState(() => _editingMessage = null);
  }

  void _setMessageSelected(int messageId, bool selected) {
    setState(() {
      if (selected) {
        _selectedMessageIds.add(messageId);
      } else {
        _selectedMessageIds.remove(messageId);
      }
    });
  }

  void _cancelSelecting() {
    setState(() {
      _selectingMessages = false;
      _selectedMessageIds.clear();
    });
  }

  void _retainMessageActionsIn(ChatStreamState stream) {
    final retained = {...stream.messageIds, ...stream.localMessageIds};
    _selectedMessageIds.removeWhere((id) => !retained.contains(id));
    if (_selectedMessageIds.isEmpty) _selectingMessages = false;
    if (_editingMessage case final editing?
        when !retained.contains(editing.id)) {
      _editingMessage = null;
    }
    if (_highlightMessageId case final highlighted?
        when !retained.contains(highlighted) &&
            (_highlightAfterFetches == null ||
                stream.fetches > _highlightAfterFetches!)) {
      _highlightMessageId = null;
    }
    if (_highlightAfterFetches != null &&
        stream.fetches > _highlightAfterFetches!) {
      _highlightAfterFetches = null;
    }
  }

  void _clearHighlight(int request) {
    if (!mounted || request != _highlightRequest) return;
    setState(() => _highlightMessageId = null);
  }

  void _jumpToMessage(int messageId) {
    setState(() {
      _highlightMessageId = messageId;
      _highlightAfterFetches = _viewing.reader.stream.fetches;
      _highlightRequest++;
    });
    unawaited(_viewing.reader.open(targetMessageId: messageId, force: true));
  }

  Future<void> _replyToMessage(
    BuildContext context,
    ChatMessage message,
  ) async {
    if (!widget.chat.canReplyToMessage(widget.siteUrl, message)) return;
    final channel = widget.chat.channel(widget.siteUrl, widget.channelId)!;
    if (!channel.threadingEnabled) {
      final target = ChatChannelTarget(widget.channelId);
      final draft = widget.chat.composerDraftFor(widget.siteUrl, target);
      widget.chat.retainComposerDraft(
        widget.siteUrl,
        target,
        raw: draft?.raw ?? '',
        uploads: draft?.uploads ?? const [],
        replyTo: ChatReplyTo.fromMessage(message),
      );
      setState(() {
        _editingMessage = null;
        _composerFocusRequest++;
      });
      return;
    }

    final shell = PluginUiScope.require(context, chatShellService);
    final threadId = message.thread?.threadId ?? message.threadId;
    if (threadId != null) {
      shell.openThread(
        siteUrl: widget.siteUrl,
        channelId: widget.channelId,
        threadId: threadId,
        messageId: message.thread?.lastReplyId,
        focusComposer: true,
      );
      return;
    }

    final created = await widget.chat.createThread(
      widget.siteUrl,
      channelId: widget.channelId,
      originalMessageId: message.id,
    );
    if (!mounted || !context.mounted) return;
    if (created == null) {
      DToast.show(
        context,
        appL10n.couldNotStartThisThreadTryAgain,
        type: DToastType.error,
      );
      return;
    }
    shell.openThread(
      siteUrl: widget.siteUrl,
      channelId: widget.channelId,
      threadId: created.id,
      focusComposer: true,
    );
  }

  void _openThread(
    BuildContext context,
    String siteUrl,
    int channelId,
    ChatThreadPreview preview,
  ) {
    final shell = PluginUiScope.require(context, chatShellService);
    shell.openThread(
      siteUrl: siteUrl,
      channelId: channelId,
      threadId: preview.threadId,
      messageId: preview.lastReplyId,
    );
  }

  void _syncProjection(ChatStreamState stream) {
    // Paging changes flags without changing immutable ids; avoid regrouping all
    // accumulated history for those states.
    if (identical(_projectedMessageIds, stream.messageIds) &&
        identical(_projectedLocalMessageIds, stream.localMessageIds) &&
        _projectedLastRead == stream.lastReadOnOpen &&
        _projectedRevision == stream.revision &&
        _projectedFetches == stream.fetches &&
        _projectedShowTimeGapDays == widget.showTimeGapDays &&
        _projectedTimezone == widget.chat.timeFor(widget.siteUrl).name) {
      return;
    }

    _retainMessageActionsIn(stream);

    final sameTimezone =
        _projectedTimezone == widget.chat.timeFor(widget.siteUrl).name;
    final extended =
        sameTimezone &&
        (_extendProjectionIntoPast(stream) ||
            _extendProjectionIntoFuture(stream));
    if (!extended) {
      final messages = _viewing.reader.messages;
      // Use the opening snapshot so read receipts cannot move the divider.
      _items = buildChatStream(
        messages,
        lastReadMessageId: stream.lastReadOnOpen,
        showTimeGapDays: widget.showTimeGapDays,
        time: widget.chat.timeFor(widget.siteUrl),
      );
    }

    _projectedMessageIds = stream.messageIds;
    _projectedLocalMessageIds = stream.localMessageIds;
    _projectedLastRead = stream.lastReadOnOpen;
    _projectedRevision = stream.revision;
    _projectedFetches = stream.fetches;
    _projectedShowTimeGapDays = widget.showTimeGapDays;
    _projectedTimezone = widget.chat.timeFor(widget.siteUrl).name;
  }

  /// Reprojects a past-page prefix through the first old non-deleted seam;
  /// other changes take the full fallback.
  bool _extendProjectionIntoPast(ChatStreamState stream) {
    final previous = _projectedMessageIds;
    if (previous == null || previous.isEmpty) return false;
    if (stream.messageIds.isEmpty ||
        stream.localMessageIds.isNotEmpty ||
        !identical(_projectedLocalMessageIds, stream.localMessageIds) ||
        _projectedLastRead != stream.lastReadOnOpen ||
        _projectedRevision != stream.revision ||
        _projectedFetches != stream.fetches ||
        _projectedShowTimeGapDays != widget.showTimeGapDays) {
      return false;
    }

    final added = stream.messageIds.indexOf(previous.first);
    if (added <= 0) return false;
    final retained = stream.messageIds.length - added;
    if (retained > previous.length) return false;
    if (retained < previous.length) {
      if (!_messageIdsAscend(previous) ||
          !_messageIdsAscend(stream.messageIds)) {
        return false;
      }
      for (var index = 0; index < retained; index++) {
        if (stream.messageIds[added + index] != previous[index]) return false;
      }
    } else if (stream.messageIds.last != previous.last) {
      return false;
    }

    final prepended = <ChatMessage>[];
    for (var index = 0; index < added; index++) {
      final message = _message(stream.messageIds[index]);
      if (message == null) return false;
      prepended.add(message);
    }

    final existingLeading = <ChatMessage>[];
    for (var index = 0; index < retained; index++) {
      final message = _message(previous[index]);
      if (message == null) return false;
      existingLeading.add(message);
      if (!message.isDeleted) break;
    }

    var existingItems = _items;
    if (retained < previous.length) {
      final existingTrailing = <ChatMessage>[];
      for (var index = retained - 1; index >= 0; index--) {
        final message = _message(previous[index]);
        if (message == null) return false;
        existingTrailing.add(message);
        if (!message.isDeleted) break;
      }
      final trimmed = trimChatStreamEnd(
        existingItems: existingItems,
        retainedTrailing: existingTrailing.reversed.toList(),
        lastReadMessageId: stream.lastReadOnOpen,
        showTimeGapDays: widget.showTimeGapDays,
        time: widget.chat.timeFor(widget.siteUrl),
      );
      if (trimmed == null) return false;
      existingItems = trimmed;
    }

    final projected = prependChatStream(
      existingItems: existingItems,
      prepended: prepended,
      existingLeading: existingLeading,
      lastReadMessageId: stream.lastReadOnOpen,
      newestMessageId: stream.messageIds.last,
      showTimeGapDays: widget.showTimeGapDays,
      time: widget.chat.timeFor(widget.siteUrl),
    );
    if (projected == null) return false;
    _items = projected;
    return true;
  }

  /// Reprojects an appended run through the last held non-deleted seam;
  /// other changes take the full fallback.
  bool _extendProjectionIntoFuture(ChatStreamState stream) {
    final previous = _projectedMessageIds;
    if (previous == null || previous.isEmpty) return false;
    if (stream.messageIds.isEmpty ||
        stream.localMessageIds.isNotEmpty ||
        !identical(_projectedLocalMessageIds, stream.localMessageIds) ||
        _projectedLastRead != stream.lastReadOnOpen ||
        _projectedRevision != stream.revision ||
        _projectedFetches != stream.fetches ||
        _projectedShowTimeGapDays != widget.showTimeGapDays) {
      return false;
    }

    final dropped = previous.indexOf(stream.messageIds.first);
    if (dropped < 0) return false;
    final retained = previous.length - dropped;
    if (stream.messageIds.length <= retained) return false;
    if (dropped > 0) {
      if (!_messageIdsAscend(previous) ||
          !_messageIdsAscend(stream.messageIds)) {
        return false;
      }
      for (var index = 0; index < retained; index++) {
        if (stream.messageIds[index] != previous[dropped + index]) return false;
      }
    } else if (stream.messageIds[retained - 1] != previous.last) {
      return false;
    }

    final appended = <ChatMessage>[];
    for (var index = retained; index < stream.messageIds.length; index++) {
      final message = _message(stream.messageIds[index]);
      if (message == null) return false;
      appended.add(message);
    }

    final existingTrailing = <ChatMessage>[];
    for (var index = previous.length - 1; index >= dropped; index--) {
      final message = _message(previous[index]);
      if (message == null) return false;
      existingTrailing.add(message);
      if (!message.isDeleted) break;
    }

    var existingItems = _items;
    if (dropped > 0) {
      final existingLeading = <ChatMessage>[];
      for (var index = dropped; index < previous.length; index++) {
        final message = _message(previous[index]);
        if (message == null) return false;
        existingLeading.add(message);
        if (!message.isDeleted) break;
      }
      final trimmed = trimChatStreamStart(
        existingItems: existingItems,
        retainedLeading: existingLeading,
        lastReadMessageId: stream.lastReadOnOpen,
        newestMessageId: stream.messageIds.last,
        showTimeGapDays: widget.showTimeGapDays,
        time: widget.chat.timeFor(widget.siteUrl),
      );
      if (trimmed == null) return false;
      existingItems = trimmed;
    }

    final projected = appendChatStream(
      existingItems: existingItems,
      existingTrailing: existingTrailing.reversed.toList(),
      appended: appended,
      lastReadMessageId: stream.lastReadOnOpen,
      newestMessageId: stream.messageIds.last,
      showTimeGapDays: widget.showTimeGapDays,
      time: widget.chat.timeFor(widget.siteUrl),
    );
    if (projected == null) return false;
    _items = projected;
    return true;
  }

  bool _messageIdsAscend(List<int> ids) {
    for (var index = 1; index < ids.length; index++) {
      if (ids[index] <= ids[index - 1]) return false;
    }
    return true;
  }

  ChatMessage? _message(int id) =>
      widget.chat.messageRef(widget.siteUrl, id).value;
}

class ChatMessageStream extends StatefulWidget {
  const ChatMessageStream({
    super.key,
    required this.siteUrl,
    required this.target,
    required this.items,
    required this.stream,
    this.reader,
    this.highlightMessageId,
    this.highlightRequest = 0,
    this.onHighlightComplete,
    this.onOpenThread,
    this.onJumpToMessage,
    this.onReply,
    this.onEdit,
    this.showThreadSummaries = true,
    this.selectingMessages = false,
    this.selectedMessageIds = const {},
    this.onStartSelecting,
    this.onSelectionChanged,
    this.autofocus = true,
    this.clock = DateTime.now,
    this.onLandingSettled,
  });

  final String siteUrl;
  final ChatStreamTarget target;
  final List<ChatStreamItem> items;
  final ChatStreamState stream;
  final ChatConversationReader? reader;
  final int? highlightMessageId;

  final int highlightRequest;
  final ValueChanged<int>? onHighlightComplete;
  final ValueChanged<ChatThreadPreview>? onOpenThread;
  final ValueChanged<int>? onJumpToMessage;
  final ValueChanged<ChatMessage>? onReply;
  final ValueChanged<ChatMessage>? onEdit;
  final bool showThreadSummaries;
  final bool selectingMessages;
  final Set<int> selectedMessageIds;
  final ValueChanged<int>? onStartSelecting;
  final void Function(int messageId, bool selected)? onSelectionChanged;
  final bool autofocus;

  /// Time source for preserving read dwell across inactive surfaces.
  final DateTime Function() clock;

  /// Called once the list has landed using measured row heights.
  final ValueChanged<ScrollPosition>? onLandingSettled;

  int get channelId => target.channelId;

  @override
  State<ChatMessageStream> createState() => _StreamState();
}

class _ChatDayExtents {
  List<({DateTime day, int row})>? _days;
  int? _rowCount;
  final _rowExtents = <double>[];
  final _sums = <int, double>{};
  final _laidOut = <int>{};

  void noteLayout(int row) => _laidOut.add(row);

  void clear() {
    _days = null;
    _rowCount = null;
    _rowExtents.clear();
    _sums.clear();
    _laidOut.clear();
  }

  ({Map<int, double> sums, bool initialized, int rows}) sync(
    List<({DateTime day, int row})> days,
    ListController list,
  ) {
    final initialized =
        !identical(_days, days) || _rowCount != list.numberOfItems;
    if (initialized) {
      clear();
      _days = days;
      _rowCount = list.numberOfItems;
      final dayRows = {for (final day in days) day.row};
      var sum = 0.0;
      for (var row = 0; row <= days.first.row; row++) {
        final extent = list.extentForIndex(row).$1;
        _rowExtents.add(extent);
        sum += extent;
        if (dayRows.contains(row)) _sums[row] = sum;
      }
      return (sums: _sums, initialized: true, rows: _rowExtents.length);
    }

    // The virtualizer writes measured extents after each child layout returns.
    // Read them here, after layout, including unchanged first measurements.
    final rows = _laidOut.where((row) => row < _rowExtents.length).toList()
      ..sort();
    _laidOut.clear();
    if (rows.isEmpty) return (sums: _sums, initialized: false, rows: 0);
    var rowIndex = 0;
    var delta = 0.0;
    for (final day in days.reversed) {
      while (rowIndex < rows.length && rows[rowIndex] <= day.row) {
        final row = rows[rowIndex++];
        final extent = list.extentForIndex(row).$1;
        delta += extent - _rowExtents[row];
        _rowExtents[row] = extent;
      }
      _sums[day.row] = _sums[day.row]! + delta;
    }
    return (sums: _sums, initialized: false, rows: rows.length);
  }
}

typedef _ChatHistoryPosition = ({
  double pixels,
  int? newestId,
  int? messageId,
  double? offsetFromRowTop,
});

Object _chatHistoryKey(String siteUrl, int channelId) =>
    (#chatHistory, siteUrl, channelId);

class _StreamState extends State<ChatMessageStream>
    with WidgetsBindingObserver {
  static const EdgeInsets _streamPadding = EdgeInsets.symmetric(vertical: 8);

  final ListController _list = ListController();
  final _recentMessages = _RecentChatMessages();

  final ScrollController _scroll = ScrollController();
  DPageHeaderGeometry? _headerGeometry;
  final DMessageScrollerController _messageScroller =
      DMessageScrollerController();

  final Set<int> _expandedDeletedMessageIds = {};

  late final _readDwell = ReadDwell(
    isActive: () => _readerActive && _appResumed,
    onCredit: _creditReaderNow,
    clock: () => widget.clock(),
  );
  bool _recheckVisibleRead = false;
  bool _tickerEnabled = true;

  /// Includes target identity because the dwell timer may outlive the route.
  ({String siteUrl, ChatStreamTarget target, int messageId})? _seen;

  final _viewport = ChatViewportTransitions();
  PageStorageBucket? _historyStorage;
  _ChatHistoryPosition? _historyPosition;
  VoidCallback? _releaseHistoryReveal;

  Object get _historyKey => _chatHistoryKey(widget.siteUrl, widget.channelId);

  final _floatingDay = FrameSafeValueNotifier<DateTime?>(null);
  final _floatingDayOffset = FrameSafeValueNotifier<double>(0);
  final _presentState = FrameSafeValueNotifier<({bool away, int pendingCount})>(
    (away: false, pendingCount: 0),
  );
  int? _highlightMessageId;
  int? _pendingHighlightMessageId;
  int? _handledHighlightRequest;
  Timer? _highlightTimer;

  bool get _readerActive => _tickerEnabled && (_shell?.forumActive ?? false);

  bool get _followsLiveEdge =>
      _readerActive &&
      _appResumed &&
      _distanceFromPresent <= ChatViewportTransitions.liveEdgeDistance;

  /// Null covers launch before the first lifecycle event and tests.
  bool get _appResumed {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  bool _adjustingArrival = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _list.addListener(_noteExtentsChanged);
    _scroll.addListener(_noteScrollPosition);
    _acceptHighlightRequest();
    _scheduleLook();
  }

  @override
  void didUpdateWidget(ChatMessageStream oldWidget) {
    super.didUpdateWidget(oldWidget);

    final change = _viewport.observeWindow(
      _viewportWindow(oldWidget),
      _viewportWindow(widget),
      followLiveEdge: _followsLiveEdge,
    );
    final changedStream = change.changedRoute;

    // A route/pane transition before the dwell completes is not a read. Clear
    // the old target rather than flushing it during teardown.
    if (changedStream) {
      _readDwell.cancel();
      _recheckVisibleRead = false;
      _seen = null;
      _dayExtents.clear();
      _floatingDay.value = null;
      _floatingDayOffset.value = 0;
      _expandedDeletedMessageIds.clear();
      _clearHighlight(notify: false);
      _watchChannel();
      _watchTyping();
    }

    if (changedStream ||
        oldWidget.highlightRequest != widget.highlightRequest) {
      _acceptHighlightRequest();
    }

    if (change.holdArrival) _holdStillThroughTrailingChange();
    if (change.forwardAnchorId case final messageId?) {
      _holdStillThroughForwardPage(messageId);
    }
    _publishPresentState();
    _scheduleLook();
  }

  /// Offsets changes to the reversed list below the reader so the same
  /// messages stay in view when the pane is away from the live edge.
  void _holdStillThroughTrailingChange() {
    _viewport.cancelArrivalHold();
    if (_viewport.anchoring || !_list.isAttached || !_scroll.hasClients) return;
    // Correcting is a jump, and a jump ends a drag or fling. A moving reader
    // keeps the gesture and sees the shift.
    if (_scroll.position.isScrollingNotifier.value) return;
    final range = _list.visibleRange;
    final row = range == null ? null : _recentMessages.middleIn(range);
    final top = row == null ? null : _topScrollOffsetOf(row);
    if (row == null || top == null) return;

    final messageId = row.widget.messages.firstOrNull?.value?.id;
    if (messageId == null) return;
    final hold = (top: top, pixels: _scroll.position.pixels);
    final token = _viewport.beginArrivalHold();
    // The sliver estimates offscreen rows. A correction can bring a row into
    // layout and refine that estimate, so retain the same anchor until settled.
    void restore(int attemptsLeft) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_viewport.isCurrentArrival(token)) return;
        if (!_scroll.hasClients ||
            _scroll.position.isScrollingNotifier.value ||
            !_list.isAttached) {
          _viewport.cancelArrivalHold();
          return;
        }
        final range = _list.visibleRange;
        final index = _rowOf(messageId);
        if (index == null) {
          _viewport.cancelArrivalHold();
          return;
        }
        final row = _recentMessages._mountedRows
            .where((row) => row.widget.index == index)
            .firstOrNull;
        if (range == null ||
            index < range.$1 ||
            index > range.$2 ||
            row == null) {
          if (attemptsLeft <= 1) {
            _viewport.cancelArrivalHold();
            return;
          }
          // Window trimming can evict the anchor while estimates are revised.
          // Mount the same message again before measuring its new offset.
          _adjustingArrival = true;
          try {
            _jumpToRow(index, .5);
          } finally {
            _adjustingArrival = false;
          }
          restore(attemptsLeft - 1);
          return;
        }
        final top = _topScrollOffsetOf(row);
        if (top == null) {
          _viewport.cancelArrivalHold();
          return;
        }
        final position = _scroll.position;
        final target = (hold.pixels + top - hold.top).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((target - position.pixels).abs() <= precisionErrorTolerance) {
          _viewport.cancelArrivalHold();
          return;
        }
        _adjustingArrival = true;
        try {
          _scroll.jumpTo(target);
        } finally {
          _adjustingArrival = false;
        }
        if (attemptsLeft > 1) {
          restore(attemptsLeft - 1);
        } else {
          _viewport.cancelArrivalHold();
        }
      });
    }

    restore(3);
  }

  /// The scroll offset that brings [row]'s top edge to the top of the
  /// viewport. It is read from the row's last layout, so a scroll that has not
  /// been laid out yet leaves it unchanged.
  static double? _topScrollOffsetOf(_RetainedChatMessageState row) {
    if (!row.mounted) return null;
    final box = row.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final viewport = RenderAbstractViewport.maybeOf(box);
    // In the reversed list, an alignment of one is the top, oldest edge.
    return viewport?.getOffsetToReveal(box, 1).offset;
  }

  ChatViewportWindow _viewportWindow(ChatMessageStream view) =>
      ChatViewportWindow(
        revision: view.stream,
        route: (siteUrl: view.siteUrl, target: view.target),
        fetches: view.stream.fetches,
        messageIds: view.stream.messageIds,
        atPresent: view.stream.atPresent,
        canLoadMoreFuture: view.stream.canLoadMoreFuture,
        foregroundResyncs: view.stream.foregroundResyncs,
        revalidating: view.stream.revalidating,
      );

  void _holdStillThroughForwardPage(int was) {
    final row = _rowOf(was);
    if (row == null) return;

    final token = _viewport.beginForwardPage();
    // New row heights exist only after layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_viewport.isCurrentLanding(token)) return;
      _landOn(row, alignment: 0);
    });
  }

  @override
  void dispose() {
    _viewport.retire();
    _releaseHistoryReveal?.call();
    WidgetsBinding.instance.removeObserver(this);
    _headerGeometry?.removeListener(_scheduleLook);
    _shell?.removeListener(_readDwell.sync);
    _channel?.removeListener(_channelChanged);
    _detachTyping();
    _readDwell.cancel();
    _highlightTimer?.cancel();
    _list.dispose();
    _scroll.dispose();
    _messageScroller.dispose();
    _floatingDay.dispose();
    _floatingDayOffset.dispose();
    _presentState.dispose();
    super.dispose();
  }

  void _acceptHighlightRequest() {
    if (widget.highlightMessageId case final messageId?) {
      _pendingHighlightMessageId = messageId;
    }
  }

  void _startHighlightIfReady() {
    final messageId = _pendingHighlightMessageId;
    if (messageId == null ||
        _handledHighlightRequest == widget.highlightRequest ||
        _rowOf(messageId) == null) {
      return;
    }
    _highlightTimer?.cancel();
    _pendingHighlightMessageId = null;
    _handledHighlightRequest = widget.highlightRequest;
    _highlightMessageId = messageId;
    _highlightTimer = Timer(const Duration(seconds: 2), _clearHighlight);
  }

  void _clearHighlight({bool notify = true}) {
    _highlightTimer?.cancel();
    _highlightTimer = null;
    if (_highlightMessageId == null) return;
    _highlightMessageId = null;
    if (notify && mounted) {
      setState(() {});
      widget.onHighlightComplete?.call(widget.highlightRequest);
    }
  }

  void _scheduleLook() {
    if (_lookScheduled) return;
    _lookScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _lookScheduled = false;
      if (!mounted) return;
      final recheckVisibleRead = _recheckVisibleRead;
      _recheckVisibleRead = false;
      _recentMessages.syncVisible(
        _list.isAttached ? _list.visibleRange : null,
        visibleBounds: _visibleMessageBounds,
      );
      if (_anchorIfFresh()) return;

      _rememberHistoryPosition();
      _syncFloatingDay();
      _fillTowardsPresent();
      _noteWhatIsOnScreen(recheckVisibleRead: recheckVisibleRead);
    });
  }

  bool _lookScheduled = false;

  void _noteScrollPosition() {
    _recentMessages.noteScroll(_scroll.position);
  }

  final _scrollGestures = UserScrollGestures();

  void _fillTowardsPresent() {
    if (!widget.stream.newerPaging.admits || !_scroll.hasClients) return;
    if (_scroll.position.extentBefore >
        paginationPrefetchDistance(_scroll.position)) {
      return;
    }

    unawaited(
      widget.reader?.loadNewer() ??
          _chat?.loadNewerFor(widget.siteUrl, widget.target),
    );
  }

  bool _anchorIfFresh() {
    final stream = widget.stream;
    final anchor = _viewportWindow(widget).anchor;
    if (!_viewport.needsAnchor(anchor)) return false;
    if (!_list.isAttached || !_scroll.hasClients) return false;
    final landing = _viewport.beginAnchor(
      anchor,
      anchorMessageId: stream.anchorMessageId,
      lastReadOnOpen: stream.lastReadOnOpen,
      newestId: stream.newestId,
    );
    final saved = _historyPosition;
    _historyPosition = null;
    if (saved != null &&
        widget.highlightMessageId == null &&
        _restoreHistoryPosition(saved)) {
      _readDwell.cancel();
      _seen = null;
      return true;
    }
    final target = landing.messageId;
    final index = target == null ? null : _rowOf(target);

    if (index == null) {
      // Reversed offset zero is the present; discard offsets from replaced history.
      _scroll.jumpTo(0);
      _settleAnchor();
    } else {
      _landOn(index, alignment: 0.5);
    }

    // Seed from the known landing point; layout still reports the old range.
    final canonicalId = landing.seenId;
    _readDwell.cancel();
    _seen = canonicalId == null
        ? null
        : (
            siteUrl: widget.siteUrl,
            target: widget.target,
            messageId: canonicalId,
          );
    _syncAwayFromPresent();
    return true;
  }

  void _rememberHistoryPosition() {
    final storage = _historyStorage;
    if (storage == null ||
        !_tickerEnabled ||
        _viewport.anchoring ||
        !_list.isAttached ||
        !_scroll.hasClients) {
      return;
    }
    final position = _scroll.position;
    final pixels = position.pixels.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final range = _list.visibleRange;
    final anchor = pixels == 0 || range == null
        ? null
        : _recentMessages.middleIn(range);
    final top = anchor == null ? null : _topScrollOffsetOf(anchor);
    final saved = (
      pixels: pixels,
      newestId: widget.stream.newestId,
      messageId: anchor?.widget.messages.firstOrNull?.value?.id,
      offsetFromRowTop: top == null ? null : pixels - top,
    );
    storage.writeState(context, saved, identifier: _historyKey);
  }

  bool _restoreHistoryPosition(_ChatHistoryPosition saved) {
    final position = _scroll.position;
    void jumpTo(double pixels) => _scroll.jumpTo(
      pixels.clamp(position.minScrollExtent, position.maxScrollExtent),
    );

    if (saved.pixels == 0 || saved.newestId == widget.stream.newestId) {
      jumpTo(saved.pixels);
      _settleAnchor();
      return true;
    }
    final id = saved.messageId;
    final row = id == null ? null : _rowOf(id);
    if (row == null) return false;

    _jumpToRow(row, .5);
    final token = _viewport.beginLanding();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_viewport.isCurrentLanding(token)) return;
      final anchor = _recentMessages._mountedRows
          .where((candidate) => candidate.widget.index == row)
          .firstOrNull;
      final top = anchor == null ? null : _topScrollOffsetOf(anchor);
      if (top != null) jumpTo(top + (saved.offsetFromRowTop ?? 0));
      _settleAnchor();
    });
    WidgetsBinding.instance.scheduleFrame();
    return true;
  }

  /// The second jump uses measured rather than estimated row heights.
  void _landOn(int row, {required double alignment}) {
    final token = _viewport.beginLanding();
    _jumpToRow(row, alignment);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_viewport.isCurrentLanding(token)) return;
      _jumpToRow(row, alignment);
      _settleAnchor();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _settleAnchor() {
    final token = _viewport.beginLanding();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_viewport.isCurrentLanding(token)) return;
      _viewport.settleLanding(token);
      if (_scroll.hasClients) widget.onLandingSettled?.call(_scroll.position);
      _releaseHistoryReveal?.call();
      _releaseHistoryReveal = null;
      _syncFloatingDay();
      _fillTowardsPresent();
      if (_seen != null) _readDwell.restart();
      _noteWhatIsOnScreen();
    });
    // Post-frame callbacks and no-op jumps do not themselves schedule a frame.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// In a reversed list, zero aligns to the newest edge and one to the oldest.
  void _jumpToRow(int row, double alignment) {
    if (!_list.isAttached || !_scroll.hasClients) return;
    _list.jumpToItem(
      index: row,
      scrollController: _scroll,
      alignment: alignment,
    );
  }

  void _jumpToOldestLoadedMessage() {
    final revision = _viewport.beginBoundaryJump();
    if (!_list.isAttached || !_scroll.hasClients || _list.numberOfItems == 0) {
      return;
    }

    final target = _list.numberOfItems - 1;
    void correctToOldestEdge({bool repeat = true}) {
      if (!mounted ||
          !_viewport.isCurrentBoundaryJump(revision) ||
          !_list.isAttached ||
          !_scroll.hasClients) {
        return;
      }
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      if (!repeat) return;

      WidgetsBinding.instance.addPostFrameCallback(
        (_) => correctToOldestEdge(repeat: false),
      );
      WidgetsBinding.instance.scheduleFrame();
    }

    // Reveal and measure the oldest row before including trailing padding.
    _jumpToRow(target, 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => correctToOldestEdge());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _noteWhatIsOnScreen({bool recheckVisibleRead = false}) {
    if (_viewport.anchoring) return;

    final messageId = _newestVisibleMessageId();
    if (messageId == null) return;

    final seen = (
      siteUrl: widget.siteUrl,
      target: widget.target,
      messageId: messageId,
    );
    if (seen == _seen) {
      // A hidden pane takes the recheck too. The dwell banks it and credits
      // only after the reader is back for a full dwell, as web does.
      if (recheckVisibleRead) _readDwell.creditIfIdle();
      return;
    }
    _seen = seen;
    // Web debounces this, so a reader credits the edge they settle on rather
    // than every edge they scroll past.
    _readDwell.restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _readDwell.sync();

  void _creditReaderNow() {
    final seen = _seen;
    if (seen == null) return;
    unawaited(
      widget.reader?.markRead(seen.messageId) ??
          _chat?.markReadFor(seen.siteUrl, widget.target, seen.messageId),
    );
  }

  ValueListenable<List<FoundUser>>? _typing;
  ({ChatController chat, String siteUrl, ChatStreamTarget target})?
  _typingSource;
  List<FoundUser> _renderedTypingUsers = const [];
  bool get _hasTypingRow => _renderedTypingUsers.isNotEmpty;

  void _watchTyping() {
    final chat = _chat;
    if (chat == null) return;
    final next = chat.typingUsers(widget.siteUrl, widget.target);
    if (identical(next, _typing)) return;
    _detachTyping();
    _typing = next..addListener(_typingChanged);
    _typingSource = (
      chat: chat,
      siteUrl: widget.siteUrl,
      target: widget.target,
    );
  }

  void _detachTyping() {
    _typing?.removeListener(_typingChanged);
    _typing = null;
    if (_typingSource case final source?) {
      source.chat.releaseTyping(source.siteUrl, source.target);
    }
    _typingSource = null;
  }

  void _typingChanged() => setState(() {});

  int get _leadingRows =>
      _hasTypingRow || widget.stream.loadingNewer && !widget.stream.revalidating
      ? 1
      : 0;

  /// Centralizes reversal: `_leadingRows` is newest and indices count backward.
  ChatStreamItem? _itemAt(int row) {
    final index = row - _leadingRows;
    if (index < 0 || index >= widget.items.length) return null;
    return widget.items[widget.items.length - 1 - index];
  }

  ChatBodyStaging _bodyStaging(int row) {
    if (!_list.isAttached || _scroll.positions.length != 1) {
      return chatBodyAtOnce;
    }
    return chatBodyStagingFor(
      row: row,
      direction: _scroll.position.userScrollDirection,
      visibleRange: _list.visibleRange,
      extentForIndex: _list.extentForIndex,
    );
  }

  int? _previousMessageId(int messageId) {
    final ids = widget.stream.messageIds;
    final index = ids.indexOf(messageId);
    if (index > 0) return ids[index - 1];
    if (index == 0) return null;
    final locals = widget.stream.localMessageIds;
    final localIndex = locals.indexOf(messageId);
    return localIndex > 0
        ? locals[localIndex - 1]
        : localIndex == 0
        ? ids.lastOrNull
        : null;
  }

  String _rowId(int row, {required int lastRow}) {
    if (row < _leadingRows) return _hasTypingRow ? 'typing' : 'loading-newer';
    if (row > lastRow) return 'loading-older';
    return switch (_itemAt(row)) {
      ChatStreamMessage(:final id) => 'message-$id',
      ChatStreamDay(:final day) => 'day-${day.microsecondsSinceEpoch}',
      ChatStreamTimeGap(:final messageId) => 'time-gap-$messageId',
      ChatStreamDeleted(:final messageIds) =>
        'deleted-${messageIds.first}-${messageIds.last}',
      ChatStreamNewDivider() => 'new-divider',
      null => 'empty-$row',
    };
  }

  List<({DateTime day, int row})> _daySeparatorRows() {
    if (identical(_daySeparatorsFor, widget.items) &&
        _daySeparatorsLeadingRows == _leadingRows) {
      return _daySeparators;
    }
    final days = <({DateTime day, int row})>[];
    for (var index = 0; index < widget.items.length; index++) {
      if (widget.items[index] case ChatStreamDay(:final day)) {
        days.add((
          day: day,
          row: _leadingRows + widget.items.length - 1 - index,
        ));
      }
    }
    _daySeparators = days;
    _daySeparatorsFor = widget.items;
    _daySeparatorsLeadingRows = _leadingRows;
    return days;
  }

  List<({DateTime day, int row})> _daySeparators = const [];
  List<ChatStreamItem>? _daySeparatorsFor;
  int _daySeparatorsLeadingRows = 0;

  final _dayExtents = _ChatDayExtents();

  void _noteExtentsChanged() {
    _scheduleLook();
  }

  void _noteDayRowLayout(int row) {
    _dayExtents.noteLayout(row);
    _scheduleLook();
  }

  /// In the reversed list, a separator floats below the visible page header
  /// until the next newer separator pushes it out.
  void _syncFloatingDay() {
    if (!_list.isAttached || !_scroll.hasClients) return;

    final days = _daySeparatorRows();
    if (days.isEmpty) {
      _dayExtents.clear();
      _setFloatingDay(null, 0);
      return;
    }

    final extents = _dayExtents.sync(days, _list);

    final fromBottom =
        _scroll.position.viewportDimension -
        _streamPadding.bottom -
        (_headerGeometry?.footerExtent ?? 0) +
        _scroll.position.pixels;
    final headerExtent = _headerGeometry?.visibleExtent ?? 0;

    double topOf(int row) => fromBottom - extents.sums[row]!;

    var candidateIndex = -1;
    for (var index = 0; index < days.length; index++) {
      if (topOf(days[index].row) > headerExtent) break;
      candidateIndex = index;
    }
    if (candidateIndex < 0) {
      _setFloatingDay(null, 0);
      return;
    }

    var offset = 0.0;
    final nextIndex = candidateIndex + 1;
    if (nextIndex < days.length) {
      final nextTop = topOf(days[nextIndex].row);
      if (nextTop < headerExtent + StreamDaySeparator.height) {
        offset = nextTop - headerExtent - StreamDaySeparator.height;
      }
    }
    _setFloatingDay(days[candidateIndex].day, offset);
  }

  void _setFloatingDay(DateTime? day, double offset) {
    final dayChanged = _floatingDay.value != day;
    if (!dayChanged && (_floatingDayOffset.value - offset).abs() < 0.1) {
      return;
    }
    if (!mounted) return;

    _floatingDayOffset.value = offset;
    _floatingDay.value = day;
  }

  Future<void> _jumpToDayStart(DateTime day) async {
    final chat = _chat;
    if (chat == null) return;
    final siteUrl = widget.siteUrl;
    final target = widget.target;
    final token = _viewport.beginDayJump();
    bool isCurrent() =>
        mounted &&
        _viewport.isCurrentDayJump(token) &&
        widget.siteUrl == siteUrl &&
        widget.target == target;

    while (isCurrent()) {
      final stream = (widget.reader?.stream ?? chat.streamFor(siteUrl, target));
      final oldest = stream.oldestId;
      if (!stream.canLoadMorePast ||
          oldest == null ||
          chat
                  .timeFor(siteUrl)
                  .day(chat.messageRef(siteUrl, oldest).value?.createdAt) !=
              day) {
        break;
      }
      await (widget.reader?.loadOlder() ?? chat.loadOlderFor(siteUrl, target));
      if (!isCurrent()) return;
      if ((widget.reader?.stream ?? chat.streamFor(siteUrl, target)).oldestId ==
          oldest) {
        break;
      }
      // Let the stream rebuild its rows before resolving the day's separator.
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!isCurrent()) return;
    for (final entry in _daySeparatorRows()) {
      if (entry.day == day) {
        _landOn(entry.row, alignment: 1);
        return;
      }
    }
  }

  int? _rowOf(int messageId) {
    final items = widget.items;
    for (var index = 0; index < items.length; index++) {
      final item = items[items.length - 1 - index];
      if (item is ChatStreamMessage && item.id == messageId) {
        return index + _leadingRows;
      }
    }
    return null;
  }

  _ChatMessageVisibleBounds? get _visibleMessageBounds {
    final footerExtent = _headerGeometry?.footerExtent ?? 0;
    if (footerExtent == 0 || !_scroll.hasClients) return null;
    final viewport = _scroll.position.context.notificationContext
        ?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return null;
    return _ChatMessageVisibleBounds(
      viewport: viewport,
      bounds: Rect.fromLTWH(
        0,
        0,
        viewport.size.width,
        math.max(0, viewport.size.height - footerExtent),
      ),
    );
  }

  /// Counts partially visible rows, unlike Discourse.
  int? _newestVisibleMessageId() {
    if (!_list.isAttached) return null;
    final range = _list.visibleRange;
    if (range == null) return null;

    final visibleBounds = _visibleMessageBounds;
    for (var row = range.$1; row <= range.$2; row++) {
      if (visibleBounds != null &&
          !_recentMessages.overlaps(row, visibleBounds)) {
        continue;
      }
      final messageId = switch (_itemAt(row)) {
        ChatStreamMessage(:final id) => id,
        // Core tracks a collapsed deleted run using its newest message ID.
        ChatStreamDeleted(:final messageIds) => messageIds.lastOrNull,
        _ => null,
      };
      if (messageId != null && messageId > 0) {
        return messageId;
      }
    }
    return null;
  }

  double get _distanceFromPresent =>
      _scroll.hasClients ? _scroll.position.pixels : 0;

  void _syncAwayFromPresent() {
    _viewport.observePresent(
      atPresent: widget.stream.atPresent,
      distanceFromPresent: _distanceFromPresent,
    );
    _publishPresentState();
  }

  void _publishPresentState() {
    _presentState.value = _viewport.presentState(
      widget.stream.pendingNewMessages,
    );
  }

  static const _composerFadeExtent = 40.0;

  /// Held because dispose cannot depend on an inherited-widget lookup.
  ChatController? _chat;
  ChatShellService? _shell;

  /// Watched here rather than passed down, so that the pane need not rebuild
  /// this stream, and every row it holds, each time the channel is replaced.
  ValueListenable<ChatChannel?>? _channel;
  ChatTracking? _channelTracking;
  bool _directMessage = false;

  void _watchChannel() {
    final channel = _chat?.channelRef(widget.siteUrl, widget.channelId);
    if (identical(channel, _channel)) return;
    _channel?.removeListener(_channelChanged);
    _channel = channel?..addListener(_channelChanged);
    _channelTracking = channel?.value?.tracking;
    _directMessage = channel?.value?.isDirectMessage ?? false;
  }

  void _channelChanged() {
    final channel = _channel?.value;
    final tracking = channel?.tracking;
    if (!identical(tracking, _channelTracking)) {
      _channelTracking = tracking;
      // Core rechecks the visible edge when tracking changes so a delayed
      // aggregate cannot restore unread state after that edge was credited.
      // A thread pane credits its thread, which channel tracking does not count.
      if (!widget.target.isThread &&
          ((tracking?.unreadCount ?? 0) > 0 ||
              (tracking?.mentionCount ?? 0) > 0)) {
        _recheckVisibleRead = true;
        _scheduleLook();
        // A post-frame callback does not itself schedule a frame.
        WidgetsBinding.instance.scheduleFrame();
      }
    }
    // Desktop direct messages group rows by sender, which only the channel
    // says; it can arrive after the messages it groups.
    final directMessage = channel?.isDirectMessage ?? false;
    if (directMessage != _directMessage) {
      setState(() => _directMessage = directMessage);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final historyStorage = widget.target.isThread
        ? null
        : PluginUiScope.visitStorageOf(context);
    if (!identical(historyStorage, _historyStorage)) {
      _historyStorage = historyStorage;
      _historyPosition =
          historyStorage?.readState(context, identifier: _historyKey)
              as _ChatHistoryPosition?;
      if (_historyPosition != null) {
        _releaseHistoryReveal ??= DHistoryTransition.deferPageRevealOf(context);
      }
    }
    final header = DPageSurface.headerGeometryOf(context);
    if (!identical(header, _headerGeometry)) {
      _headerGeometry?.removeListener(_scheduleLook);
      _headerGeometry = header;
      header?.addListener(_scheduleLook);
    }
    _chat = PluginUiScope.require(context, chatControllerService);
    _watchChannel();
    _watchTyping();
    final shell = PluginUiScope.require(context, chatShellService);
    if (!identical(_shell, shell)) {
      _shell?.removeListener(_readDwell.sync);
      _shell = shell..addListener(_readDwell.sync);
    }
    final wasTickerEnabled = _tickerEnabled;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _readDwell.sync();
    if (wasTickerEnabled && !_tickerEnabled && context.isTouch) {
      // TickerMode only mutes a fling. Stop it while covered so elapsed time
      // behind the sheet cannot move the transcript when it is revealed.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _tickerEnabled || !_scroll.hasClients) return;
        final position = _scroll.position;
        if (!position.hasContentDimensions ||
            !position.isScrollingNotifier.value) {
          return;
        }
        position.jumpTo(
          position.pixels.clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final siteUrl = widget.siteUrl;
    final channelId = widget.channelId;
    final items = widget.items;
    final stream = widget.stream;
    final chat = PluginUiScope.require(context, chatControllerService);
    _startHighlightIfReady();
    _watchTyping();

    final typingUsers = stream.atPresent
        ? _typing?.value ?? const <FoundUser>[]
        : const <FoundUser>[];
    if (!identical(_renderedTypingUsers, typingUsers)) {
      // The typing row contributes to the same reversed scroll extent as a
      // live message. Capture the old layout even when both change together.
      if (stream.atPresent &&
          !_followsLiveEdge &&
          !_viewport.needsAnchor(_viewportWindow(widget).anchor)) {
        _holdStillThroughTrailingChange();
      }
      _renderedTypingUsers = typingUsers;
      _scheduleLook();
    }

    final leading = _leadingRows;
    final lastRow = leading + items.length - 1;
    final header = _headerGeometry;
    final contentRows = leading + items.length + (stream.loadingOlder ? 1 : 0);
    final _ChatRowAmbient ambient = (
      pane: selectChatPaneShellInputs(_shell!),
      timezone: chat.timeFor(siteUrl).name,
      site: chat.siteConfigFor(siteUrl),
    );

    final content = DPageReadingLane(
      // Chat keeps a readable, centered transcript independently of the forum's
      // optional content-width preference. The scroll viewport stays full width.
      limitContentSize: true,
      basePadding: _streamPadding,
      builder: (context, lane) => DMessageScrollerProvider(
        controller: _messageScroller,
        manageInitialPosition: false,
        child: DMessageScroller(
          children: [
            DMessageScrollerViewport.builder(
              scrollController: _scroll,
              listController: _list,
              reverse: true,
              gap: 0,
              // Parsing and laying out offscreen HTML adds work to fast jumps.
              cacheExtent: 0,
              preserveScrollOnPrepend: false,
              preserveReaderPositionOnResize: false,
              contentPadding: lane.padding,
              // Reversal puts the final spacer at the physical top. Its full
              // header extent stays fixed while the visible header retracts.
              itemCount: contentRows + (header == null ? 0 : 1),
              itemIdBuilder: (row) => row == contentRows
                  ? 'page-header-spacer'
                  : _rowId(row, lastRow: lastRow),
              scrollAnchorBuilder: (row) =>
                  _itemAt(row) is ChatStreamNewDivider,
              scrollableBuilder: (context, controller, scrollable) =>
                  ListBoundaryShortcuts(
                    key: const ValueKey('chat-message-stream-keyboard-focus'),
                    debugLabel: 'chat message stream',
                    initiallyActive: widget.autofocus,
                    scrollController: controller,
                    onStart: _jumpToOldestLoadedMessage,
                    onEnd: () {
                      _viewport.cancelBoundaryJump();
                      if (_chat case final chat?) {
                        unawaited(
                          _jumpToPresent(
                            chat,
                            widget.siteUrl,
                            widget.target.channelId,
                          ),
                        );
                      }
                    },
                    child: scrollable,
                  ),
              onScrollNotification: (notification) {
                if (notification.depth != 0) return false;
                // Whoever scrolled since, the reader or a landing, now owns
                // the position a pending arrival hold would restore.
                if (notification is ScrollUpdateNotification &&
                    !_adjustingArrival) {
                  _viewport.cancelArrivalHold();
                }

                if (_scrollGestures.starts(notification)) {
                  if (widget.reader case final reader?) {
                    reader.allowFailedPageRetry();
                  } else {
                    chat.allowFailedPageRetryFor(siteUrl, widget.target);
                  }
                }

                // Read past the widget: a page that failed since this build
                // must already bar the next update.
                final live =
                    widget.reader?.stream ??
                    chat.streamFor(siteUrl, widget.target);

                // In the reversed list, extentAfter points toward older messages
                // and extentBefore back toward the present.
                if (live.olderPaging.admits &&
                    notification.metrics.extentAfter <
                        paginationPrefetchDistance(notification.metrics)) {
                  unawaited(
                    (widget.reader?.loadOlder() ??
                        chat.loadOlderFor(siteUrl, widget.target)),
                  );
                }
                if (live.newerPaging.admits &&
                    notification.metrics.extentBefore <
                        paginationPrefetchDistance(notification.metrics)) {
                  unawaited(
                    (widget.reader?.loadNewer() ??
                        chat.loadNewerFor(siteUrl, widget.target)),
                  );
                }
                _syncAwayFromPresent();
                _scheduleLook();

                return false;
              },
              itemBuilder: (context, row) {
                if (row == contentRows && header != null) return header.spacer;

                if (row < leading) {
                  return ChatScrollLayoutObserver(
                    index: row,
                    onLayout: _noteDayRowLayout,
                    child: typingUsers.isNotEmpty
                        ? _ChatTypingBubble(
                            siteUrl: siteUrl,
                            users: typingUsers,
                          )
                        : const _LoadingNewerRow(),
                  );
                }
                if (row > lastRow) return const _LoadingOlderRow();

                // The oldest row drives fill-pane fallback when no scroll fires.
                if (row == lastRow && stream.canLoadMorePast) {
                  _scheduleOlderPage(chat, siteUrl, channelId, stream);
                }

                final child = switch (_itemAt(row)) {
                  ChatStreamMessage(:final id, :final chained) =>
                    _RetainedChatMessage(
                      key: ValueKey((siteUrl, widget.target, id)),
                      recent: _recentMessages,
                      index: row,
                      messages: [chat.messageRef(siteUrl, id)],
                      child: ChatMessageBodyStaging(
                        staging: _bodyStaging(row),
                        child: ConstrainedBox(
                          // Reserve hover overflow only when the live-edge row is short.
                          constraints: BoxConstraints(
                            minHeight: row == 0
                                ? ChatMessageTile.hoverActionsHeight(context)
                                : 0,
                          ),
                          child: _HighlightedChatMessage(
                            highlighted: id == _highlightMessageId,
                            child: _heldMessageTile(
                              chat,
                              id: id,
                              chained: chained,
                              row: row,
                              ambient: ambient,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ChatStreamDay(:final day) => ValueListenableBuilder(
                    valueListenable: _floatingDay,
                    builder: (context, floating, child) => IgnorePointer(
                      ignoring: day == floating,
                      child: Opacity(
                        opacity: day == floating ? 0 : 1,
                        child: child,
                      ),
                    ),
                    child: StreamDaySeparator(
                      key: ValueKey(('chat-day', day)),
                      day: day,
                      now: _chat!.timeFor(siteUrl).local(DateTime.now()),
                    ),
                  ),
                  ChatStreamTimeGap(:final messageId, :final daysSince) =>
                    TimeGapNotice(
                      key: ValueKey(('chat-time-gap', messageId)),
                      daysSince: daysSince,
                    ),
                  ChatStreamDeleted(:final messageIds) => _RetainedChatMessage(
                    key: ValueKey((
                      siteUrl,
                      widget.target,
                      'deleted',
                      messageIds.first,
                    )),
                    recent: _recentMessages,
                    index: row,
                    messages:
                        messageIds.every(_expandedDeletedMessageIds.contains)
                        ? [
                            for (final id in messageIds)
                              chat.messageRef(siteUrl, id),
                          ]
                        : const [],
                    child: _DeletedRun(
                      siteUrl: siteUrl,
                      messageIds: messageIds,
                      expanded: messageIds.every(
                        _expandedDeletedMessageIds.contains,
                      ),
                      contextThreadId: widget.target.threadId,
                      onOpenThread: widget.onOpenThread,
                      onJumpToMessage: widget.onJumpToMessage,
                      showThreadSummaries: widget.showThreadSummaries,
                      onExpand: () => setState(
                        () => _expandedDeletedMessageIds.addAll(messageIds),
                      ),
                    ),
                  ),
                  ChatStreamNewDivider() => const _NewDivider(),
                  null => const SizedBox.shrink(),
                };
                return ChatScrollLayoutObserver(
                  index: row,
                  onLayout: _noteDayRowLayout,
                  child: child,
                );
              },
            ),
            ValueListenableBuilder(
              valueListenable: _floatingDay,
              builder: (context, day, _) {
                if (day == null) return const SizedBox.shrink();
                final separator = StreamDaySeparator(
                  key: ValueKey(('chat-floating-day', day)),
                  day: day,
                  now: _chat!.timeFor(siteUrl).local(DateTime.now()),
                  floating: true,
                  onTap: () => _jumpToDayStart(day),
                );
                return ValueListenableBuilder(
                  valueListenable: _floatingDayOffset,
                  builder: (context, offset, child) => Positioned(
                    left: lane.leftInset,
                    right: lane.rightInset,
                    top: offset,
                    child: child!,
                  ),
                  child: header?.inset(separator) ?? separator,
                );
              },
            ),
            ValueListenableBuilder(
              valueListenable: _presentState,
              builder: (context, present, _) {
                if (!present.away) return const SizedBox.shrink();
                final button = Center(
                  child: _JumpToPresent(
                    pendingCount: present.pendingCount,
                    onTap: () => _jumpToPresent(chat, siteUrl, channelId),
                  ),
                );
                return Positioned(
                  left: lane.leftInset,
                  right: lane.rightInset,
                  bottom: 16,
                  child: header?.footerInset(button) ?? button,
                );
              },
            ),
          ],
        ),
      ),
    );
    return DScrollChromePagination(
      hasMore: stream.canLoadMoreFuture,
      loading: stream.loadingNewer,
      hasMoreBefore: stream.canLoadMorePast,
      loadingBefore: stream.loadingOlder,
      revealOnlyAtEnd: true,
      child: DScrollFadeScope(
        bottomExtent: context.isTouch ? _composerFadeExtent : 0,
        topInset: header == null ? null : _fadeTopInset,
        bottomInset: context.isTouch && header != null
            ? _fadeBottomInset
            : null,
        repaint: header,
        child: content,
      ),
    );
  }

  Widget _heldMessageTile(
    ChatController chat, {
    required int id,
    required bool chained,
    required int row,
    required _ChatRowAmbient ambient,
  }) {
    final previousMessageId = _previousMessageId(id);
    final endsGroup = switch (_itemAt(row - 1)) {
      ChatStreamMessage(:final chained) => !chained,
      _ => true,
    };
    final selected = widget.selectedMessageIds.contains(id);
    return _HeldChatMessageTile(
      inputs: (
        message: chat.messageRef(widget.siteUrl, id).value,
        chained: chained,
        previousMessageId: previousMessageId,
        endsGroup: endsGroup,
        selecting: widget.selectingMessages,
        selected: selected,
        ambient: ambient,
      ),
      tile: ChatMessageTile(
        siteUrl: widget.siteUrl,
        messageId: id,
        chained: chained,
        previousMessageId: previousMessageId,
        endsGroup: endsGroup,
        contextThreadId: widget.target.threadId,
        onOpenThread: widget.onOpenThread,
        onJumpToMessage: widget.onJumpToMessage,
        onReply: widget.onReply,
        onEdit: widget.onEdit,
        showThreadSummary: widget.showThreadSummaries,
        onSelect: id > 0 && widget.onStartSelecting != null
            ? () => widget.onStartSelecting!(id)
            : null,
        selecting: widget.selectingMessages,
        selected: selected,
        onSelectedChanged: (selected) =>
            widget.onSelectionChanged?.call(id, selected),
      ),
    );
  }

  // Tear-offs of these compare equal across builds. A fresh closure on every
  // stream publish would notify the fade scope, replacing the list's
  // ScrollPosition and rebuilding each row that reads it.
  double _fadeTopInset() => _headerGeometry?.visibleExtent ?? 0;

  double _fadeBottomInset() => math.max(
    0,
    (_headerGeometry?.footerExtent ?? 0) - DComposerDock.topInset,
  );

  void _scheduleOlderPage(
    ChatController chat,
    String siteUrl,
    int channelId,
    ChatStreamState stream,
  ) {
    if (identical(_olderPageScheduledFor, stream)) return;
    if (!stream.olderPaging.admits) return;
    _olderPageScheduledFor = stream;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_olderPageScheduledFor, stream)) {
        _olderPageScheduledFor = null;
      }
      if (!mounted ||
          widget.siteUrl != siteUrl ||
          widget.channelId != channelId ||
          !identical(widget.stream, stream) ||
          !identical(
            (widget.reader?.stream ?? chat.streamFor(siteUrl, widget.target)),
            stream,
          )) {
        return;
      }
      unawaited(
        (widget.reader?.loadOlder() ??
            chat.loadOlderFor(siteUrl, widget.target)),
      );
    });
  }

  ChatStreamState? _olderPageScheduledFor;

  Future<void> _jumpToPresent(
    ChatController chat,
    String siteUrl,
    int channelId,
  ) async {
    if (!widget.stream.atPresent) {
      await (widget.reader?.showLatest() ??
          chat.showLatestFor(siteUrl, widget.target));
      // The state is reused across channels, so the count cleared here must
      // belong to the channel that asked for the present, not whichever one
      // is on screen when the fetch resolves.
      if (!mounted ||
          widget.siteUrl != siteUrl ||
          widget.channelId != channelId) {
        return;
      }
      _viewport.clearUnseen();
      _publishPresentState();
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _syncAwayFromPresent();
    _noteWhatIsOnScreen();
  }
}

class ChatMessageSelectionBar extends StatefulWidget {
  const ChatMessageSelectionBar({
    super.key,
    required this.siteUrl,
    required this.channelId,
    required this.messageIds,
    required this.chat,
    required this.onCancel,
    this.allowMove = false,
  });

  final String siteUrl;
  final int channelId;
  final Set<int> messageIds;
  final ChatController chat;
  final VoidCallback onCancel;

  /// Whether this pane may offer moving the selection to another channel.
  ///
  /// The site moves every message sharing a selected message's thread, root
  /// included, so only the channel stream, where a thread is represented by
  /// its original message, offers it; a thread pane never does.
  final bool allowMove;

  @override
  State<ChatMessageSelectionBar> createState() =>
      _ChatMessageSelectionBarState();
}

class _ChatMessageSelectionBarState extends State<ChatMessageSelectionBar> {
  bool _copying = false;
  bool _deleting = false;
  bool _moving = false;
  bool _quoting = false;

  Future<void> _copy() async {
    if (_copying ||
        _deleting ||
        _moving ||
        _quoting ||
        widget.messageIds.isEmpty) {
      return;
    }
    setState(() => _copying = true);
    final result = await widget.chat.generateMessageQuote(
      widget.siteUrl,
      widget.channelId,
      widget.messageIds,
    );
    var notice = result.error;
    if (result.markdown case final markdown?) {
      try {
        await Clipboard.setData(ClipboardData(text: markdown));
        notice = appL10n.messagesCopied;
      } catch (_) {
        notice = appL10n.couldnTCopyMessages;
      }
    }
    if (!mounted) return;
    setState(() => _copying = false);
    if (notice != null) {
      DToast.show(context, notice);
    }
  }

  Future<void> _quote() async {
    if (_copying ||
        _deleting ||
        _moving ||
        _quoting ||
        widget.messageIds.isEmpty) {
      return;
    }
    final shell = PluginUiScope.require(context, chatShellService);
    final chat = widget.chat;
    final siteUrl = widget.siteUrl;
    final channelId = widget.channelId;
    final sourceTabId = shell.activeTabId;
    final sourceRoute = shell.currentContent;
    final session = chat.captureSession(siteUrl);
    bool sourceIsCurrent() =>
        mounted &&
        session.isCurrent &&
        identical(widget.chat, chat) &&
        widget.siteUrl == siteUrl &&
        widget.channelId == channelId &&
        shell.currentSiteUrl == siteUrl &&
        shell.activeTabId == sourceTabId &&
        identical(shell.currentContent, sourceRoute);
    setState(() => _quoting = true);
    final result = await chat.generateMessageQuote(
      siteUrl,
      channelId,
      widget.messageIds,
    );
    if (!mounted) return;
    if (!sourceIsCurrent()) {
      setState(() => _quoting = false);
      return;
    }
    var notice = result.error;
    if (result.markdown case final markdown?) {
      notice = await shell.openQuote(siteUrl, channelId, markdown);
    }
    if (!mounted) return;
    setState(() => _quoting = false);
    if (notice != null && sourceIsCurrent()) {
      DToast.show(context, notice);
    }
  }

  Future<void> _move(List<ChatChannel> destinations) async {
    if (_copying ||
        _deleting ||
        _moving ||
        _quoting ||
        widget.messageIds.isEmpty ||
        destinations.isEmpty) {
      return;
    }
    final count = widget.messageIds.length;
    final destinationId = await showDDialog<int>(
      context: context,
      useRootNavigator: true,
      builder: (dialogContext, dialog) {
        int? selected;
        return StatefulBuilder(
          builder: (context, setDialogState) => DDialogContent(
            showCloseButton: false,
            maxWidth: 520,
            children: [
              DDialogHeader(
                children: [DDialogTitle(child: Text(appL10n.moveMessages))],
              ),
              SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(appL10n.moveSelectedTo(count)),
                    const SizedBox(height: 16),
                    DSelect<int>.controlled(
                      isExpanded: true,
                      key: const ValueKey('chat-move-destination'),
                      value: selected,
                      label: Text(appL10n.destinationChannel),
                      entries: [
                        for (final channel in destinations)
                          DSelectOption(
                            value: channel.id,
                            label: channel.title,
                            child: Text(channel.title),
                          ),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => selected = value),
                      initialValue: selected,
                    ),
                  ],
                ),
              ),
              DDialogFooter(
                children: [
                  DButton(
                    onPressed: () => dialog.close(),
                    label: Text(appL10n.cancel),
                  ),
                  DButton(
                    key: const ValueKey('confirm-move-chat-messages'),
                    onPressed: selected == null
                        ? null
                        : () => dialog.close(selected),
                    variant: DButtonVariant.primary,
                    label: Text(appL10n.move),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (destinationId == null || !mounted) return;

    final ids = widget.messageIds.toSet();
    final shell = PluginUiScope.require(context, chatShellService);
    setState(() => _moving = true);
    final result = await widget.chat.moveMessages(
      widget.siteUrl,
      widget.channelId,
      destinationId,
      ids,
    );
    if (!mounted) return;
    setState(() => _moving = false);
    if (result.error case final error?) {
      DToast.show(context, error, type: DToastType.error);
      return;
    }
    if (result.move case final move?) {
      widget.onCancel();
      shell.openChannel(
        move.destinationChannelId,
        messageId: move.firstMovedMessageId,
      );
    }
  }

  Future<void> _delete() async {
    if (_copying ||
        _deleting ||
        _moving ||
        _quoting ||
        widget.messageIds.isEmpty) {
      return;
    }
    final ids = widget.messageIds.toSet();
    final count = ids.length;
    final confirmed = await showDDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (dialogContext, dialog) => DDialogContent(
        showCloseButton: false,
        maxWidth: 520,
        children: [
          DDialogHeader(
            children: [
              DDialogTitle(child: Text(appL10n.deleteSelectedMessages)),
            ],
          ),
          Text(appL10n.areYouSureYouWantToDelete(count)),
          DDialogFooter(
            children: [
              DButton(
                onPressed: () => dialog.close(false),
                label: Text(appL10n.cancel),
              ),
              DButton(
                key: const ValueKey('confirm-delete-chat-messages'),
                onPressed: () => dialog.close(true),
                variant: DButtonVariant.destructive,
                label: Text(appL10n.delete),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    final error = await widget.chat.deleteMessages(
      widget.siteUrl,
      widget.channelId,
      ids,
    );
    if (!mounted) return;
    setState(() => _deleting = false);
    DToast.show(
      context,
      error ?? appL10n.messagesDeleted,
      type: error == null ? DToastType.success : DToastType.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.messageIds.length;
    final canDelete = widget.chat.canDeleteMessages(
      widget.siteUrl,
      widget.channelId,
      widget.messageIds,
    );
    final source = widget.chat.channel(widget.siteUrl, widget.channelId);
    final moveDestinations = widget.chat.messageMoveDestinations(
      widget.siteUrl,
      widget.channelId,
    );
    final offersMove =
        widget.allowMove &&
        source?.isCategoryChannel == true &&
        source?.canModerate == true &&
        moveDestinations.isNotEmpty;
    final canMove = widget.chat.canMoveMessages(
      widget.siteUrl,
      widget.channelId,
      widget.messageIds,
    );
    final busy = _copying || _deleting || _moving || _quoting;
    return DCard(
      key: const ValueKey('chat-message-selection-bar'),
      spacing: 0,
      border: false,
      borderRadius: BorderRadius.zero,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: DSpacing.controlGap,
            overflowSpacing: DSpacing.controlGap,
            children: [
              Text(
                context.l10n.selectedChatchannelview(count),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: DSpacing.controlGap,
                children: [
                  DButton.iconOnly(
                    key: const ValueKey('chat-quote-selection'),
                    onPressed: count == 0 || busy ? null : _quote,
                    variant: DButtonVariant.ghost,
                    tooltip: context.l10n.quoteSelectedMessages,
                    loading: _quoting,
                    icon: const DIcon(DIcons.quoteLeft),
                  ),
                  DButton(
                    key: const ValueKey('chat-copy-selection'),
                    onPressed: count == 0 || busy ? null : _copy,
                    variant: DButtonVariant.primary,
                    loading: _copying,
                    icon: const DIcon(DIcons.copy),
                    label: Text(context.l10n.copy),
                  ),
                  const SizedBox(width: DSpacing.controlGap),
                  if (offersMove)
                    DButton.iconOnly(
                      key: const ValueKey('chat-move-selection'),
                      onPressed: canMove && !busy
                          ? () => _move(moveDestinations)
                          : null,
                      variant: DButtonVariant.ghost,
                      tooltip:
                          context.l10n.moveSelectedMessagesToAnotherChannel,
                      loading: _moving,
                      icon: const DIcon(DIcons.rightFromBracket),
                    ),
                  DButton.iconOnly(
                    key: const ValueKey('chat-delete-selection'),
                    onPressed: canDelete && !busy ? _delete : null,
                    variant: DButtonVariant.ghost,
                    tooltip: count > ChatController.maximumBulkDeleteMessages
                        ? context.l10n.selectNoMoreThanMessages(
                            (ChatController.maximumBulkDeleteMessages)
                                .toString(),
                          )
                        : context.l10n.deleteSelectedMessagesChatchannelview,
                    loading: _deleting,
                    icon: const DIcon(DIcons.trashCan),
                  ),
                  DButton.iconOnly(
                    key: const ValueKey('chat-cancel-selection'),
                    onPressed: busy ? null : widget.onCancel,
                    variant: DButtonVariant.ghost,
                    tooltip: context.l10n.cancelSelection,
                    icon: const DIcon(DIcons.xmark),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightedChatMessage extends StatelessWidget {
  const _HighlightedChatMessage({
    required this.highlighted,
    required this.child,
  });

  final bool highlighted;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    key: highlighted ? const ValueKey('chat-message-highlight') : null,
    duration: const Duration(milliseconds: 180),
    color: highlighted
        ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.45)
        : Colors.transparent,
    child: child,
  );
}

class _JumpToPresent extends StatelessWidget {
  const _JumpToPresent({required this.onTap, this.pendingCount = 0});

  final VoidCallback onTap;
  final int pendingCount;

  @override
  Widget build(BuildContext context) {
    final label = pendingCount > 0
        ? context.l10n.jumpToLatestMessagesNew((pendingCount).toString())
        : context.l10n.jumpToLatestMessages;
    final chip = StreamChip.of(context, floating: true);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DButton.iconOnly(
          size: DButtonSize.regular,
          density: DButtonDensity.floatingDate,
          shape: DButtonShape.pill,
          variant: DButtonVariant.outline,
          backgroundColor: chip.background,
          interactiveBackgroundColor: chip.hover,
          foregroundColor: chip.foreground,
          borderColor: chip.border,
          icon: const DIcon(DIcons.chevronDown),
          semanticLabel: label,
          tooltip: label,
          onPressed: onTap,
        ),
        if (pendingCount > 0)
          Positioned(
            key: const ValueKey('chat-jump-pending-count'),
            right: 0,
            top: 0,
            child: ExcludeSemantics(
              child: DBadge.overlay(
                child: Text(pendingCount > 99 ? '99+' : '$pendingCount'),
              ),
            ),
          ),
      ],
    );
  }
}

class _ChatTypingBubble extends StatelessWidget {
  const _ChatTypingBubble({required this.siteUrl, required this.users});

  final String siteUrl;
  final List<FoundUser> users;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _bubble);

  Widget _bubble(BuildContext context, NamePolicy policy) {
    final names = [
      for (final user in users)
        policy.author(username: user.username, name: user.name),
    ];
    final l10n = context.l10n;
    final label = switch (names) {
      [final name] => l10n.chatOnePersonTyping(name),
      [final first, final second] => l10n.chatTwoPeopleTyping(first, second),
      [final first, final second, final third] => l10n.chatThreePeopleTyping(
        first,
        second,
        third,
      ),
      [final first, final second, final third, ...final rest] =>
        l10n.chatMorePeopleTyping(first, second, third, rest.length),
      _ => '',
    };
    final single = users.length == 1 ? users.single : null;
    const avatarSize = 28.0;
    return Semantics(
      key: const ValueKey('chat-typing-bubble'),
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          ChatMessageTile.rowStartInset,
          14,
          ChatMessageTile.rowEndInset,
          0,
        ),
        child: DMessage(
          spacing: 9,
          children: [
            DMessageAvatar(
              minimumExtent: avatarSize,
              child: DAvatar(
                decorative: true,
                dimension: avatarSize,
                child: single == null
                    ? const DAvatarFallback(
                        child: DIcon(DIcons.userGroup, size: 12),
                      )
                    : AvatarImage(
                        url: single.avatarUrl,
                        size: avatarSize,
                        fallback: DAvatarFallback(
                          child: Text(
                            single.username.characters.firstOrNull
                                    ?.toUpperCase() ??
                                '?',
                          ),
                        ),
                      ),
              ),
            ),
            DMessageContent(
              spacing: 4,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: DiscourseTypography.metadata,
                    color: DTokens.of(context).mutedForeground,
                  ),
                ),
                const DBubble(
                  variant: DBubbleVariant.neutral,
                  children: [DBubbleContent.typing()],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NewDivider extends StatelessWidget {
  const _NewDivider();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        children: [
          Expanded(child: DSeparator(space: 1, color: theme.colorScheme.error)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              context.l10n.messageNew,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(child: DSeparator(space: 1, color: theme.colorScheme.error)),
        ],
      ),
    );
  }
}

class _DeletedRun extends StatelessWidget {
  const _DeletedRun({
    required this.siteUrl,
    required this.messageIds,
    required this.expanded,
    required this.contextThreadId,
    required this.onOpenThread,
    required this.onJumpToMessage,
    required this.showThreadSummaries,
    required this.onExpand,
  });

  final String siteUrl;
  final List<int> messageIds;
  final bool expanded;
  final int? contextThreadId;
  final ValueChanged<ChatThreadPreview>? onOpenThread;
  final ValueChanged<int>? onJumpToMessage;
  final bool showThreadSummaries;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final chat = PluginUiScope.require(context, chatControllerService);
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        if (expanded) {
          return Column(
            children: [
              for (final messageId in messageIds)
                ColoredBox(
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: ChatMessageTile(
                      siteUrl: siteUrl,
                      messageId: messageId,
                      chained: false,
                      contextThreadId: contextThreadId,
                      onOpenThread: onOpenThread,
                      onJumpToMessage: onJumpToMessage,
                      showThreadSummary: showThreadSummaries,
                    ),
                  ),
                ),
            ],
          );
        }

        final label = messageIds.length == 1
            ? context.l10n.aMessageWasDeletedView
            : context.l10n.messagesWereDeletedViewAll(
                (messageIds.length).toString(),
              );
        return ColoredBox(
          color: theme.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              16 + ChatMessageTile.gutter,
              4,
              16,
              4,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: DButton(
                onPressed: onExpand,
                variant: DButtonVariant.ghost,
                label: Text(label),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LoadingNewerRow extends StatelessWidget {
  const _LoadingNewerRow();

  @override
  Widget build(BuildContext context) => _ChatPaginationSkeleton(
    key: const ValueKey('chat-loading-newer-skeleton'),
    semanticsLabel: context.l10n.loadingNewerMessages,
    nameWidth: 0.28,
    lineWidth: 0.58,
    chainedLineWidth: 0.34,
  );
}

class _LoadingOlderRow extends StatelessWidget {
  const _LoadingOlderRow();

  @override
  Widget build(BuildContext context) => _ChatPaginationSkeleton(
    key: const ValueKey('chat-loading-older-skeleton'),
    semanticsLabel: context.l10n.loadingOlderMessages,
    nameWidth: 0.22,
    lineWidth: 0.66,
    chainedLineWidth: 0.40,
  );
}

class _ChatPaginationSkeleton extends StatelessWidget {
  const _ChatPaginationSkeleton({
    super.key,
    required this.semanticsLabel,
    required this.nameWidth,
    required this.lineWidth,
    required this.chainedLineWidth,
  });

  final String semanticsLabel;
  final double nameWidth;
  final double lineWidth;
  final double chainedLineWidth;

  @override
  Widget build(BuildContext context) {
    return DSkeletonRegion(
      expand: true,
      semanticsLabel: semanticsLabel,
      color: skeletonFill(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ChatSkeletonMessage(nameWidth: nameWidth, lineWidths: [lineWidth]),
            _ChatSkeletonChainedMessage(lineWidth: chainedLineWidth),
          ],
        ),
      ),
    );
  }
}

class _ChatLoadingSkeleton extends StatelessWidget {
  const _ChatLoadingSkeleton({super.key});

  static const _patternHeight =
      (ChatMessageTile.minimumUnchainedHeight * 3) +
      (ChatMessageTile.minimumChainedHeight * 3);

  @override
  Widget build(BuildContext context) {
    return DSkeletonRegion(
      expand: true,
      semanticsLabel: context.l10n.loadingChatChannel,
      color: skeletonFill(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final patternCount = constraints.hasBoundedHeight
              ? (constraints.maxHeight / _patternHeight).ceil()
              : 1;

          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.bottomCenter,
              minHeight: 0,
              maxHeight: double.infinity,
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  key: const ValueKey('chat-loading-skeleton-content'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (
                      var index = 0;
                      index < patternCount;
                      index++
                    ) ...const [
                      _ChatSkeletonMessage(
                        nameWidth: 0.22,
                        lineWidths: [0.68, 0.42],
                      ),
                      _ChatSkeletonChainedMessage(lineWidth: 0.26),
                      _ChatSkeletonMessage(nameWidth: 0.30, lineWidths: [0.90]),
                      _ChatSkeletonChainedMessage(lineWidth: 0.44),
                      _ChatSkeletonChainedMessage(lineWidth: 0.64),
                      _ChatSkeletonMessage(
                        nameWidth: 0.24,
                        lineWidths: [0.66, 0.30],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ChatSkeletonMessage extends StatelessWidget {
  const _ChatSkeletonMessage({
    required this.nameWidth,
    required this.lineWidths,
  });

  final double nameWidth;
  final List<double> lineWidths;

  @override
  Widget build(BuildContext context) {
    final message = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gutterWidth = constraints.maxWidth < ChatMessageTile.gutter
              ? constraints.maxWidth
              : ChatMessageTile.gutter;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: gutterWidth,
                child: const Align(
                  alignment: AlignmentDirectional.topStart,
                  child: DSkeleton.circle(diameter: 28),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ChatSkeletonHeader(nameWidth: nameWidth),
                    for (final width in lineWidths) ...[
                      const SizedBox(height: 7),
                      _ChatSkeletonLine(width: width),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: ChatMessageTile.minimumUnchainedHeight,
      ),
      child: message,
    );
  }
}

class _ChatSkeletonHeader extends StatelessWidget {
  const _ChatSkeletonHeader({required this.nameWidth});

  final double nameWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 10,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: nameWidth,
              child: const DSkeleton(height: 10),
            ),
          ),
          const Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DSkeleton(width: 36, height: 7),
          ),
        ],
      ),
    );
  }
}

class _ChatSkeletonChainedMessage extends StatelessWidget {
  const _ChatSkeletonChainedMessage({required this.lineWidth});

  final double lineWidth;

  @override
  Widget build(BuildContext context) {
    final message = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 3),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gutterWidth = constraints.maxWidth < ChatMessageTile.gutter
              ? constraints.maxWidth
              : ChatMessageTile.gutter;
          return Padding(
            padding: EdgeInsetsDirectional.only(start: gutterWidth),
            child: _ChatSkeletonLine(width: lineWidth),
          );
        },
      ),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: ChatMessageTile.minimumChainedHeight,
      ),
      child: message,
    );
  }
}

class _ChatSkeletonLine extends StatelessWidget {
  const _ChatSkeletonLine({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: width,
        child: const DSkeleton(height: 9),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final DIconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              DEmptyMedia(variant: DEmptyMediaVariant.icon, child: DIcon(icon)),
              DEmptyTitle(text),
            ],
          ),
        ],
      ),
    ),
  );
}

class _ChatMessageVisibleBounds {
  const _ChatMessageVisibleBounds({
    required this.viewport,
    required this.bounds,
  });
  final RenderBox viewport;
  final Rect bounds;

  bool overlaps(RenderBox row) =>
      (row.localToGlobal(Offset.zero, ancestor: viewport) & row.size).overlaps(
        bounds,
      );
}

// Keep recently mounted rows available for direction reversals without retaining
// the full history. The sliver still builds no offscreen rows in advance.
class _RecentChatMessages {
  static const capacity = 24;
  static const largeBodyCapacity = 3;
  static const characterCapacity = 256 * 1024;
  final _rows =
      <_RetainedChatMessageState, ({int characters, int largeBodies})>{};
  final _mountedRows = <_RetainedChatMessageState>{};
  double? _lastPixels;

  void add(_RetainedChatMessageState row) {
    _mountedRows.add(row);
    _rows[row] = row._weight;
    _trim(row);
  }

  void updateWeight(_RetainedChatMessageState row) {
    final previous = _rows[row];
    if (previous == null) return;
    final weight = row._weight;
    if (previous == weight) return;
    _rows[row] = weight;
    _trim(row);
  }

  void _trim(_RetainedChatMessageState changed) {
    final weight = _rows[changed]!;
    if (weight.characters > characterCapacity ||
        weight.largeBodies > largeBodyCapacity) {
      _rows.remove(changed);
      changed.release();
      return;
    }
    var characters = 0;
    var largeBodies = 0;
    for (final weight in _rows.values) {
      characters += weight.characters;
      largeBodies += weight.largeBodies;
    }
    while (largeBodies > largeBodyCapacity) {
      final oldestLarge = _rows.keys.firstWhere(
        (row) => _rows[row]!.largeBodies > 0,
      );
      final removed = _rows.remove(oldestLarge)!;
      characters -= removed.characters;
      largeBodies -= removed.largeBodies;
      oldestLarge.release();
    }
    while (_rows.length > capacity || characters > characterCapacity) {
      final oldest = _rows.keys.first;
      characters -= _rows.remove(oldest)!.characters;
      oldest.release();
    }
  }

  void noteScroll(ScrollMetrics metrics) {
    final jumped =
        _lastPixels != null &&
        (metrics.pixels - _lastPixels!).abs() > metrics.viewportDimension;
    _lastPixels = metrics.pixels;
    if (jumped) {
      // Release the old window before mounting the destination where possible.
      // Otherwise its rich trees increase GC work throughout rapid traversal.
      final previous = _rows.keys.toList();
      _rows.clear();
      for (final row in previous) {
        row.release();
      }
    }
  }

  /// Prefer the middle of the viewport so newly inserted rows do not push
  /// the anchor out of layout before its offset can be measured again.
  _RetainedChatMessageState? middleIn((int, int) range) {
    final middle = (range.$1 + range.$2) / 2;
    _RetainedChatMessageState? newest;
    for (final row in _mountedRows) {
      final index = row.widget.index;
      if (index < range.$1 || index > range.$2) continue;
      if (newest == null ||
          (index - middle).abs() < (newest.widget.index - middle).abs()) {
        newest = row;
      }
    }
    return newest;
  }

  bool overlaps(int index, _ChatMessageVisibleBounds visibleBounds) {
    for (final row in _mountedRows) {
      if (row.widget.index == index) return _overlaps(row, visibleBounds);
    }
    return false;
  }

  bool _overlaps(
    _RetainedChatMessageState row,
    _ChatMessageVisibleBounds visibleBounds,
  ) {
    final box = row.context.findRenderObject();
    return box is RenderBox && box.hasSize && visibleBounds.overlaps(box);
  }

  void syncVisible(
    (int, int)? range, {
    _ChatMessageVisibleBounds? visibleBounds,
  }) {
    for (final row in _mountedRows) {
      final visible =
          range != null &&
          row.widget.index >= range.$1 &&
          row.widget.index <= range.$2 &&
          (visibleBounds == null || _overlaps(row, visibleBounds));
      row.setVisible(visible);
    }
  }

  void remove(_RetainedChatMessageState row) {
    _rows.remove(row);
    _mountedRows.remove(row);
  }
}

/// What a row reads without listening for it. A change reaches a held row
/// only through the transcript rebuilding, so each field must replace its tile.
typedef _ChatRowAmbient = ({
  ChatPaneShellInputs? pane,
  String timezone,
  SiteConfig site,
});

typedef _ChatRowInputs = ({
  ChatMessage? message,
  bool chained,
  int? previousMessageId,
  bool endsGroup,
  bool selecting,
  bool selected,
  _ChatRowAmbient ambient,
});

/// Keeps one [ChatMessageTile] while the row's [inputs] are unchanged, so a
/// stream publish skips the row instead of rebuilding its HTML. Living in the
/// row's element bounds this to the retained window and to the row's target.
///
/// The kept tile holds the callbacks of the build that made it. Each stream
/// host's callbacks are bound only to its own State, so they stay current.
class _HeldChatMessageTile extends StatefulWidget {
  const _HeldChatMessageTile({required this.inputs, required this.tile});

  final _ChatRowInputs inputs;
  final ChatMessageTile tile;

  @override
  State<_HeldChatMessageTile> createState() => _HeldChatMessageTileState();
}

class _HeldChatMessageTileState extends State<_HeldChatMessageTile> {
  late ChatMessageTile _tile = widget.tile;

  @override
  void didUpdateWidget(_HeldChatMessageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputs != oldWidget.inputs) _tile = widget.tile;
  }

  @override
  Widget build(BuildContext context) => _tile;
}

class _RetainedChatMessage extends StatefulWidget {
  const _RetainedChatMessage({
    super.key,
    required this.recent,
    required this.index,
    required this.messages,
    required this.child,
  });
  final _RecentChatMessages recent;
  final int index;
  final List<ValueListenable<ChatMessage?>> messages;
  final Widget child;
  @override
  State<_RetainedChatMessage> createState() => _RetainedChatMessageState();
}

class _RetainedChatMessageState extends State<_RetainedChatMessage>
    with AutomaticKeepAliveClientMixin {
  bool _retained = true;
  // Newly built rows are visible (the sliver does not prefetch). Keep their
  // animations active until the post-layout visible range says otherwise.
  bool _visible = true;
  // Cached sliver children remain mounted but may rebuild without layout.
  // They must stay out of keyboard traversal until visible and laid out.
  final _focus = FocusNode(
    skipTraversal: true,
    canRequestFocus: false,
    descendantsAreFocusable: false,
  );
  @override
  bool get wantKeepAlive => _retained;

  @override
  void initState() {
    super.initState();
    for (final message in widget.messages) {
      message.addListener(_updateWeight);
    }
    widget.recent.add(this);
  }

  ({int characters, int largeBodies}) get _weight {
    var characters = 0;
    var largeBodies = 0;
    for (final ref in widget.messages) {
      final message = ref.value;
      if (message == null) continue;
      final html = message.canonicalReceived
          ? message.cooked
          : message.provisionalCooked;
      if (html != null) {
        characters += html.length;
        if (CookedHtml.buildsAsynchronously(html)) largeBodies++;
      } else {
        characters += switch (message.preview) {
          ProjectedPreview(:final document) => document.source.length,
          _ => message.optimisticRaw?.length ?? 0,
        };
      }
    }
    return (characters: characters, largeBodies: largeBodies);
  }

  void _updateWeight() => widget.recent.updateWeight(this);

  @override
  void didUpdateWidget(covariant _RetainedChatMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.messages, widget.messages)) {
      for (final message in oldWidget.messages) {
        message.removeListener(_updateWeight);
      }
      for (final message in widget.messages) {
        message.addListener(_updateWeight);
      }
    }
    _updateWeight();
  }

  void setVisible(bool visible) {
    _focus.descendantsAreFocusable = visible;
    if (_visible == visible) return;
    setState(() => _visible = visible);
  }

  void release() {
    // Newly mounted rows finish applying their initial keep-alive in a
    // post-frame callback. Let those callbacks finish before releasing one.
    void releaseNow() {
      if (!mounted || !_retained) return;
      _retained = false;
      updateKeepAlive();
    }

    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => scheduleMicrotask(releaseNow));
    } else if (binding.schedulerPhase == SchedulerPhase.postFrameCallbacks) {
      scheduleMicrotask(releaseNow);
    } else {
      releaseNow();
    }
  }

  @override
  void dispose() {
    for (final message in widget.messages) {
      message.removeListener(_updateWeight);
    }
    widget.recent.remove(this);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Focus.withExternalFocusNode(
      focusNode: _focus,
      includeSemantics: false,
      // Retention preserves row state for reversals, not animation work.
      // Reuse the child so visibility transitions only update this boundary
      // and descendants that actually depend on TickerMode (including Image).
      child: TickerMode(enabled: _visible, child: widget.child),
    );
  }
}
