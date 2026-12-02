import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'chat_channel_header.dart';
import 'chat_channel_view.dart';
import 'chat_composer.dart';
import 'chat_controller.dart';
import 'chat_conversation_header.dart';
import 'chat_message.dart';
import 'chat_message_summary.dart';
import 'chat_route.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';
import 'chat_stream.dart';
import 'chat_stream_target.dart';
import 'chat_thread.dart';
import 'chat_thread_panel_width_store.dart';
import 'chat_thread_settings.dart';
import 'chat_view_lifetime.dart';

class ChatThreadWorkspace extends StatelessWidget {
  const ChatThreadWorkspace({super.key, required this.route});

  final ChatRoute route;

  @override
  Widget build(BuildContext context) {
    return PluginServiceSelector<ChatShellService, _WorkspaceShellInputs>(
      service: chatShellService,
      // Redrawing the workspace redraws every message its panes hold, so it
      // follows only what the panes and their rows read, and the setting that
      // chooses between one pane and two.
      select: (shell) => (
        pane: selectChatPaneShellInputs(shell),
        desktopPanels: shell.desktopPanelsEnabled,
      ),
      builder: (context, inputs, _) {
        final pane = inputs.pane;
        if (pane == null) return const SizedBox.shrink();
        final siteUrl = pane.siteUrl;
        final chat = PluginUiScope.require(context, chatControllerService);
        final target = ChatThreadTarget(
          channelId: route.channelId,
          threadId: route.threadId!,
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final expanded =
                !inputs.desktopPanels &&
                ShellLayout.forWidth(MediaQuery.sizeOf(context).width) ==
                    ShellLayout.expanded &&
                constraints.maxWidth >= _ChatThreadSplit.minimumTotalWidth;
            if (!expanded) {
              return ChatThreadView(
                siteUrl: siteUrl,
                target: target,
                chat: chat,
                showTimeGapDays: pane.showTimeGapDays,
              );
            }
            return _ChatThreadSplit(
              siteUrl: siteUrl,
              target: target,
              chat: chat,
              showTimeGapDays: pane.showTimeGapDays,
              widthStore: const ChatThreadPanelWidthStore(),
            );
          },
        );
      },
    );
  }
}

typedef _WorkspaceShellInputs = ({
  ChatPaneShellInputs? pane,
  bool desktopPanels,
});

class _ChatThreadSplit extends StatefulWidget {
  const _ChatThreadSplit({
    required this.siteUrl,
    required this.target,
    required this.chat,
    required this.showTimeGapDays,
    required this.widthStore,
  });

  static const double minimumPaneWidth = 320;
  static const double dividerWidth = 1;
  static const double minimumTotalWidth = minimumPaneWidth * 2 + dividerWidth;

  final String siteUrl;
  final ChatThreadTarget target;
  final ChatController chat;
  final int showTimeGapDays;
  final ChatThreadPanelWidthStore widthStore;

  @override
  State<_ChatThreadSplit> createState() => _ChatThreadSplitState();
}

class _ChatThreadSplitState extends State<_ChatThreadSplit> {
  double? _preferredWidth;
  bool _widthChanged = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreWidth());
  }

  Future<void> _restoreWidth() async {
    final width = await widget.widthStore.read();
    if (mounted && !_widthChanged && width != null) {
      setState(() => _preferredWidth = width);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final maximum =
            available -
            _ChatThreadSplit.minimumPaneWidth -
            _ChatThreadSplit.dividerWidth;
        final initial = _preferredWidth ?? available / 2;
        final threadWidth = initial.clamp(
          _ChatThreadSplit.minimumPaneWidth,
          maximum,
        );

        final hitWidth = DResizableHandle.visualExtent();
        final hitOverlap = (hitWidth - _ChatThreadSplit.dividerWidth) / 2;
        return Stack(
          fit: StackFit.expand,
          children: [
            Row(
              children: [
                Expanded(
                  key: const ValueKey('chat-channel-pane'),
                  child: ChatChannelView(
                    channelId: widget.target.channelId,
                    autofocusMessageStream: false,
                    autofocusComposer: false,
                  ),
                ),
                const SizedBox(width: _ChatThreadSplit.dividerWidth),
                SizedBox(
                  key: const ValueKey('chat-thread-pane'),
                  width: threadWidth,
                  child: ChatThreadView(
                    siteUrl: widget.siteUrl,
                    target: widget.target,
                    chat: widget.chat,
                    showTimeGapDays: widget.showTimeGapDays,
                    showClose: true,
                  ),
                ),
              ],
            ),
            Positioned(
              top: 0,
              bottom: 0,
              right: threadWidth - hitOverlap,
              width: hitWidth,
              child: ChatThreadPaneDivider(
                width: threadWidth,
                minimumWidth: _ChatThreadSplit.minimumPaneWidth,
                maximumWidth: maximum,
                onDelta: (delta) => setState(() {
                  _widthChanged = true;
                  _preferredWidth = (threadWidth - delta).clamp(
                    _ChatThreadSplit.minimumPaneWidth,
                    maximum,
                  );
                }),
                onCommit: () {
                  final width = _preferredWidth;
                  if (width != null) unawaited(widget.widthStore.write(width));
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Physical-right thread width adapter; persistence remains with the split host.
class ChatThreadPaneDivider extends StatelessWidget {
  const ChatThreadPaneDivider({
    super.key,
    required this.width,
    required this.minimumWidth,
    required this.maximumWidth,
    required this.onDelta,
    required this.onCommit,
  });

  final double width;
  final double minimumWidth;
  final double maximumWidth;
  final ValueChanged<double> onDelta;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) => DResizableHandle.standalone(
    focusKey: const ValueKey('chat-thread-divider-focus'),
    dividerKey: const ValueKey('chat-thread-divider-border'),
    semanticLabel: context.l10n.threadPaneWidth,
    value: width,
    min: minimumWidth,
    max: maximumWidth,
    keyboardStep: 24,
    reverse: DDirection.of(context) == TextDirection.ltr,
    onChanged: (next) => onDelta(width - next),
    onChangeEnd: onCommit,
  );
}

class ChatThreadView extends StatefulWidget {
  const ChatThreadView({
    super.key,
    required this.siteUrl,
    required this.target,
    required this.chat,
    required this.showTimeGapDays,
    this.showClose = false,
  });

  final String siteUrl;
  final ChatThreadTarget target;
  final ChatController chat;
  final int showTimeGapDays;
  final bool showClose;

  @override
  State<ChatThreadView> createState() => _ChatThreadViewState();
}

class _ChatThreadViewState extends State<ChatThreadView> {
  late final ChatViewLifetime _viewing;
  Listenable? _navigation;
  Listenable? _timeChanges;
  bool _opened = false;
  bool _handledUnavailable = false;
  List<int>? _projectedMessageIds;
  List<int>? _projectedLocalMessageIds;
  int? _projectedLastRead;
  int? _projectedRevision;
  int? _projectedShowTimeGapDays;
  String? _projectedTimezone;
  List<ChatMessage> _messages = const [];
  ChatChannelActivity _activity = const ChatChannelActivity();
  List<ChatStreamItem> _items = const [];
  int _focusComposerRequest = 0;
  int? _highlightMessageId;
  int? _highlightAfterFetches;
  int _highlightRequest = 0;
  bool _selectingMessages = false;
  final Set<int> _selectedMessageIds = {};
  ChatMessage? _editingMessage;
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
  void initState() {
    super.initState();
    _viewing = ChatViewLifetime(
      chat: widget.chat,
      siteUrl: widget.siteUrl,
      target: widget.target,
      onAcquire: () {
        if (_opened) {
          unawaited(_viewing.reader.open());
        }
      },
      onShellChanged: _handleShellChanged,
      onReaderChanged: _handleTimeChanged,
    );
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
      unawaited(_viewing.reader.open());
    }
  }

  bool _consumeNavigation() {
    final shell = PluginUiScope.require(context, chatShellService);
    if (!mounted || !_viewing.tickerEnabled) {
      return false;
    }
    final pending = shell.navigation.take(
      siteUrl: widget.siteUrl,
      route: ChatRoute.thread(
        channelId: widget.target.channelId,
        threadId: widget.target.threadId,
      ),
      tabId: shell.tabIdOf(context),
    );
    if (pending == null) return false;
    _opened = true;
    setState(() {
      if (pending.focusComposer) _focusComposerRequest++;
      if (pending.messageId case final messageId?) {
        _highlightMessageId = messageId;
        _highlightAfterFetches = _viewing.reader.stream.fetches;
        _highlightRequest++;
      }
    });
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ChatStreamState>(
      valueListenable: _viewing.reader.changes,
      // The composer follows its own send state. Built outside the stream
      // builder, the same widget comes back on every arriving reply, so an
      // idle composer is not rebuilt once per reply.
      child: ChatComposer(
        reader: _viewing.reader,
        key: ValueKey((
          widget.siteUrl,
          widget.target.channelId,
          widget.target.threadId,
          'composer',
        )),
        siteUrl: widget.siteUrl,
        channelId: widget.target.channelId,
        threadId: widget.target.threadId,
        focusRequest: context.isTouch ? 0 : _focusComposerRequest,
        uploadDropController: _uploadDropController,
        editingMessage: _editingMessage,
        onEditMessage: _editMessage,
        onEditFinished: _finishEditing,
      ),
      builder: (context, stream, composer) =>
          _buildThread(stream, composer: composer!),
    );
  }

  Widget _buildThread(ChatStreamState stream, {required Widget composer}) {
    _handleUnavailable(stream);
    final hasMessages =
        stream.messageIds.isNotEmpty || stream.localMessageIds.isNotEmpty;
    _syncProjection(stream);
    final Widget content;
    if (hasMessages) {
      content = ChatMessageStream(
        reader: _viewing.reader,
        siteUrl: widget.siteUrl,
        target: widget.target,
        items: _items,
        stream: stream,
        highlightMessageId: _highlightMessageId,
        highlightRequest: _highlightRequest,
        onHighlightComplete: _clearHighlight,
        onJumpToMessage: _jumpToMessage,
        onEdit: _editMessage,
        showThreadSummaries: false,
        selectingMessages: _selectingMessages,
        selectedMessageIds: _selectedMessageIds,
        onStartSelecting: _startSelecting,
        onSelectionChanged: _setMessageSelected,
      );
    } else if (stream.loading) {
      content = const SizedBox.shrink();
    } else if (stream.error case final error?) {
      content = _ThreadStateMessage(
        icon: DIcons.triangleExclamation,
        text: error,
      );
    } else if (stream.isEmpty) {
      content = _ThreadStateMessage(
        icon: DIcons.comments,
        text: appL10n.noRepliesYet,
      );
    } else {
      content = const SizedBox.shrink();
    }

    Widget conversationHeader({bool compact = false}) => DSheetDragRegion(
      child: _ThreadHeader(
        siteUrl: widget.siteUrl,
        target: widget.target,
        showClose: widget.showClose,
        stream: stream,
        activity: _activity,
        compact: compact,
      ),
    );
    return ChatUploadDropRegion(
      controller: _uploadDropController,
      title: appL10n.dropFilesToUploadToThisThread,
      child: DPageSurface.scrollable(
        framed: false,
        floatingFooter: context.isTouch,
        hideHeaderOnScroll: !context.isTouch,
        measureCompactHeader: true,
        identity: (widget.siteUrl, widget.target, widget.chat),
        header: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            conversationHeader(),
            if (stream.notice case final notice?)
              Semantics(
                liveRegion: true,
                child: Container(
                  key: const ValueKey('chat-thread-notice'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: Text(
                    notice,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
          ],
        ),
        compactHeader: conversationHeader(compact: true),
        footer: _selectingMessages
            ? ChatMessageSelectionBar(
                siteUrl: widget.siteUrl,
                channelId: widget.target.channelId,
                messageIds: _selectedMessageIds,
                chat: widget.chat,
                onCancel: _cancelSelecting,
              )
            : !stream.threadUnavailable && (stream.error == null || hasMessages)
            ? composer
            : null,
        bodyBuilder: (_, header) =>
            hasMessages ? content : header.inset(content, fullExtent: true),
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

  void _handleUnavailable(ChatStreamState stream) {
    if (!stream.threadUnavailable || _handledUnavailable) return;
    _handledUnavailable = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final shell = PluginUiScope.require(context, chatShellService);
      shell.returnToChannel(widget.target.channelId);
      if (!context.mounted) return;
      DToast.show(
        context,
        appL10n.thisThreadIsNoLongerAvailable,
        type: DToastType.warning,
      );
    });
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

  void _syncProjection(ChatStreamState stream) {
    final showTimeGapDays = widget.showTimeGapDays;
    if (identical(_projectedMessageIds, stream.messageIds) &&
        identical(_projectedLocalMessageIds, stream.localMessageIds) &&
        _projectedLastRead == stream.lastReadOnOpen &&
        _projectedRevision == stream.revision &&
        _projectedShowTimeGapDays == showTimeGapDays &&
        _projectedTimezone == widget.chat.timeFor(widget.siteUrl).name) {
      return;
    }
    _retainMessageActionsIn(stream);
    _projectedMessageIds = stream.messageIds;
    _projectedLocalMessageIds = stream.localMessageIds;
    _projectedLastRead = stream.lastReadOnOpen;
    _projectedRevision = stream.revision;
    _projectedShowTimeGapDays = showTimeGapDays;
    _projectedTimezone = widget.chat.timeFor(widget.siteUrl).name;
    _messages = _viewing.reader.messages;
    _activity = const ChatChannelActivity().adding(_messages);
    _items = buildChatStream(
      _messages,
      threadContext: true,
      lastReadMessageId: stream.lastReadOnOpen,
      showTimeGapDays: showTimeGapDays,
      time: widget.chat.timeFor(widget.siteUrl),
    );
  }
}

class _ThreadHeader extends StatelessWidget {
  const _ThreadHeader({
    required this.siteUrl,
    required this.target,
    this.showClose = false,
    this.stream = const ChatStreamState(),
    this.activity = const ChatChannelActivity(),
    this.compact = false,
  });

  final String siteUrl;
  final ChatThreadTarget target;
  final bool showClose;
  final ChatStreamState stream;
  final ChatChannelActivity activity;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final shell = PluginUiScope.require(context, chatShellService);
    final chat = PluginUiScope.require(context, chatControllerService);
    return ListenableBuilder(
      listenable: Listenable.merge([
        chat.threadRef(siteUrl, target.threadId),
        chat.channelRef(siteUrl, target.channelId),
      ]),
      builder: (context, _) {
        final thread = chat.thread(siteUrl, target.threadId);
        final channel = chat.channel(siteUrl, target.channelId);
        final title = thread?.title?.trim();
        final root = thread?.originalMessage;
        // The original message's excerpt is decoded when parsed, so it is
        // plain text here and must not be read as markup a second time.
        final original = chatMessageSummary(
          cooked: root?.excerpt == null ? root?.cooked : null,
          raw: root?.excerpt ?? root?.message?.split('\n').first,
          deleted: root?.deletedAt != null,
        );
        return ChatConversationHeader(
          siteUrl: siteUrl,
          key: ValueKey(
            compact ? 'chat-thread-compact-header' : 'chat-thread-header',
          ),
          title: title?.isNotEmpty == true
              ? title!
              : original?.isNotEmpty == true
              ? original!
              : context.l10n.thread,
          kindLabel: context.l10n.threadInChannel(
            channel?.title ?? context.l10n.channel,
          ),
          color: channel?.categoryColor,
          direct: channel?.isDirectMessage == true,
          messageCount: stream.fetchedOnce || activity.messageCount > 0
              ? activity.messageCount
              : null,
          threadCount: activity.threadIds.length,
          partial: stream.canLoadMorePast || stream.canLoadMoreFuture,
          latest: activity.latestAt,
          compact: compact,
          titleBuilder: (title) => DPopover(
            content: DPopoverContent(
              width: null,
              align: DPopoverAlign.start,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DButton.iconOnly(
                    tooltip: showClose
                        ? context.l10n.closeThread
                        : context.l10n.back,
                    onPressed: () => shell.returnToChannel(target.channelId),
                    icon: DIcon(showClose ? DIcons.xmark : DIcons.arrowLeft),
                    variant: DButtonVariant.ghost,
                  ),
                  _NotificationLevelButton(
                    siteUrl: siteUrl,
                    target: target,
                    thread: thread,
                  ),
                  ChatThreadSettingsButton(siteUrl: siteUrl, target: target),
                ],
              ),
            ),
            child: DPopoverTrigger(
              builder: (context, state) => DButton(
                key: const ValueKey('chat-thread-title-action'),
                variant: DButtonVariant.inline,
                density: DButtonDensity.inlineMetadata,
                semanticLabel: context.l10n.threadActions,
                focusNode: state.focusNode,
                onPressed: state.toggle,
                label: title,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NotificationLevelButton extends StatelessWidget {
  const _NotificationLevelButton({
    required this.siteUrl,
    required this.target,
    required this.thread,
  });

  final String siteUrl;
  final ChatThreadTarget target;
  final ChatThread? thread;

  static List<DNotificationLevelOption<ChatThreadNotificationLevel>>
  get _options => [
    DNotificationLevelOption(
      value: ChatThreadNotificationLevel.normal,
      label: appL10n.normal,
      description: appL10n.mentionsOnly,
      icon: const DIcon(DNativeIcons.bell),
    ),
    DNotificationLevelOption(
      value: ChatThreadNotificationLevel.tracking,
      label: appL10n.tracking,
      description: appL10n.mentionsAndUnreadReplyCount,
      icon: const DIcon(DNativeIcons.bell),
    ),
    DNotificationLevelOption(
      value: ChatThreadNotificationLevel.watching,
      label: appL10n.watching,
      description: appL10n.everyReplyAndUnreadCount,
      icon: const DIcon(DNativeIcons.bellRing),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final level =
        thread?.membership?.notificationLevel ??
        ChatThreadNotificationLevel.normal;
    final chat = PluginUiScope.require(context, chatControllerService);
    final lease = chat.captureSession(siteUrl);
    // Muted is not offered for threads; display legacy values as Normal.
    final current = level == ChatThreadNotificationLevel.muted
        ? ChatThreadNotificationLevel.normal
        : level;
    return DNotificationLevelMenu<ChatThreadNotificationLevel>(
      key: ValueKey((chat, siteUrl, target)),
      size: DButtonSize.regular,
      semanticLabel: context.l10n.threadNotifications,
      value: current,
      options: _options,
      onChanged: thread == null
          ? null
          : (level) {
              if (!lease.isCurrent) return;
              unawaited(
                chat.updateThreadNotificationLevel(siteUrl, target, level),
              );
            },
    );
  }
}

class ChatThreadNotificationButton extends StatelessWidget {
  const ChatThreadNotificationButton({
    super.key,
    required this.siteUrl,
    required this.target,
  });

  final String siteUrl;
  final ChatThreadTarget target;

  @override
  Widget build(BuildContext context) {
    final chat = PluginUiScope.require(context, chatControllerService);
    return ValueListenableBuilder<ChatThread?>(
      valueListenable: chat.threadRef(siteUrl, target.threadId),
      builder: (context, thread, _) => _NotificationLevelButton(
        siteUrl: siteUrl,
        target: target,
        thread: thread,
      ),
    );
  }
}

class ChatThreadSettingsButton extends StatelessWidget {
  const ChatThreadSettingsButton({
    super.key,
    required this.siteUrl,
    required this.target,
  });

  final String siteUrl;
  final ChatThreadTarget target;

  @override
  Widget build(BuildContext context) {
    final chat = PluginUiScope.require(context, chatControllerService);
    return ListenableBuilder(
      listenable: Listenable.merge([
        chat.threadRef(siteUrl, target.threadId),
        chat.channelRef(siteUrl, target.channelId),
      ]),
      builder: (context, _) {
        final thread = chat.thread(siteUrl, target.threadId);
        if (!chat.canEditThreadTitle(siteUrl, thread)) {
          return const SizedBox.shrink();
        }
        return DButton.iconOnly(
          tooltip: context.l10n.threadSettings,
          onPressed: () => unawaited(
            showChatThreadSettings(
              context: context,
              chat: chat,
              siteUrl: siteUrl,
              target: target,
              thread: thread!,
            ),
          ),
          icon: const DIcon(DIcons.gear),
          variant: DButtonVariant.ghost,
        );
      },
    );
  }
}

class _ThreadStateMessage extends StatefulWidget {
  const _ThreadStateMessage({required this.icon, required this.text});

  final DIconData icon;
  final String text;

  @override
  State<_ThreadStateMessage> createState() => _ThreadStateMessageState();
}

class _ThreadStateMessageState extends State<_ThreadStateMessage> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary =
        PrimaryScrollController.shouldInherit(context, Axis.vertical)
        ? PrimaryScrollController.maybeOf(context)
        : null;
    final viewport = DScrollViewport(
      controller: primary ?? _scrollController,
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              DEmptyMedia(
                variant: DEmptyMediaVariant.icon,
                child: DIcon(widget.icon),
              ),
              DEmptyTitle(widget.text),
            ],
          ),
        ],
      ),
    );
    return Center(
      child: primary == null
          ? viewport
          : PrimaryScrollController.none(child: viewport),
    );
  }
}
