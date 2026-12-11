import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../gifs/gifs_contract.dart';
import 'chat_channel.dart';
import 'chat_composer_draft_session.dart';
import 'chat_composer_target.dart';
import 'chat_controller.dart';
import 'chat_emoji_usage.dart';
import 'chat_message.dart';
import 'chat_plugin_data.dart';
import 'chat_services.dart';
import 'chat_stream_target.dart';

const chatComposerHostService = PluginServiceKey<PluginComposerHost>(
  owner: chatPluginId,
  name: 'composer-host',
);

bool get _usesCommandModifier =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

class ChatUploadDropController {
  ComposerController? _composer;
  bool Function()? _canAccept;

  bool get canAccept =>
      _composer?.imageUploader != null && (_canAccept?.call() ?? false);

  void attach(
    ComposerController composer, {
    required bool Function() canAccept,
  }) {
    _composer = composer;
    _canAccept = canAccept;
  }

  void detach(ComposerController? composer) {
    if (!identical(_composer, composer)) return;
    _composer = null;
    _canAccept = null;
  }

  void addDroppedItems(Iterable<DropItem> items) {
    final composer = _composer;
    if (composer == null || !canAccept) return;
    if (dropContainsDirectory(items)) {
      composer.showNotice(appL10n.foldersCannotBeUploadedHere);
    }
    final selection = composer.text.selection;
    final offset = selection.isValid
        ? selection.extentOffset
        : composer.text.text.length;
    composer.addFiles(composerUploadFilesFromDrop(items), offset);
    composer.focus.requestFocus();
  }
}

/// The web app binds chat uploads to the channel/thread root, not its textarea.
class ChatUploadDropRegion extends StatefulWidget {
  const ChatUploadDropRegion({
    super.key,
    required this.controller,
    required this.title,
    required this.child,
  });

  final ChatUploadDropController controller;
  final String title;
  final Widget child;

  @override
  State<ChatUploadDropRegion> createState() => _ChatUploadDropRegionState();
}

class _ChatUploadDropRegionState extends State<ChatUploadDropRegion> {
  bool _dragging = false;

  void _entered(DropEventDetails _) {
    if (widget.controller.canAccept && !_dragging) {
      setState(() => _dragging = true);
    }
  }

  void _exited(DropEventDetails _) {
    if (_dragging) setState(() => _dragging = false);
  }

  void _dropped(DropDoneDetails details) {
    if (_dragging) setState(() => _dragging = false);
    widget.controller.addDroppedItems(details.files);
  }

  @override
  Widget build(BuildContext context) => NativeDropTarget(
    key: const ValueKey('chat-upload-drop-target'),
    enable: !context.isTouch,
    onDragEntered: _entered,
    onDragExited: _exited,
    onDragDone: _dropped,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_dragging)
          Positioned.fill(
            child: IgnorePointer(
              child: Semantics(
                liveRegion: true,
                label: widget.title,
                child: DecoratedBox(
                  key: const ValueKey('chat-upload-drop-overlay'),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.primaryContainer.withValues(alpha: 0.94),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.siteUrl,
    required this.channelId,
    this.threadId,
    this.reader,
    this.focusRequest = 0,
    this.uploadDropController,
    this.editingMessage,
    this.onEditMessage,
    this.onEditFinished,
    this.pickFiles = pickComposerFiles,
    this.pickImages,
  });

  final String siteUrl;
  final int channelId;
  final int? threadId;
  final ChatConversationReader? reader;
  final ChatUploadDropController? uploadDropController;
  final ChatMessage? editingMessage;
  final ValueChanged<ChatMessage>? onEditMessage;
  final VoidCallback? onEditFinished;
  final ComposerFilePicker pickFiles;

  /// Null offers the photo library under the site's optimisation policy.
  final ComposerImagePicker? pickImages;

  /// A counter lets repeated Reply actions refocus an already-open composer.
  final int focusRequest;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  PluginComposerHost? _host;
  PluginEmojiHost? _emoji;

  ChatController? _chat;
  ChatComposerDraftSession<ComposerController>? _draftSession;
  _TargetSendState? _targetSendState;
  ComposerController? get _composer => _draftSession?.composer;
  String _cookingLocale = 'en';
  String? _sourceKey;
  bool _pickingGif = false;
  bool _pickingFiles = false;
  bool _pickingEmoji = false;
  bool _savingEdit = false;
  ChatReplyTo? get _replyTo => _draftSession?.replyTo;

  void _closeDisabledEmojiAutocomplete(bool emojiEnabled) {
    final composer = _composer;
    if (emojiEnabled || composer == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !(_host?.siteConfigFor(widget.siteUrl).emojiEnabled ?? true)) {
        composer.closeEmojiAutocomplete();
      }
    });
  }

  void _updateMarkdownLinkify(SiteConfig config) {
    final composer = _composer;
    if (composer == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_composer, composer)) return;
      final current = _host?.siteConfigFor(widget.siteUrl) ?? config;
      composer.updateMarkdownLinkify(
        enabled: current.enableMarkdownLinkify,
        tlds: current.markdownLinkifyTlds,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cookingLocale = Localizations.localeOf(context).toLanguageTag();
    _useComposer(
      PluginUiScope.require(context, chatComposerHostService),
      PluginUiScope.require(context, chatEmojiHostService),

      PluginUiScope.require(context, chatControllerService),
    );
  }

  void _useComposer(
    PluginComposerHost host,
    PluginEmojiHost emoji,

    ChatController chat,
  ) {
    chat.setCookingLocale(widget.siteUrl, _cookingLocale);
    final sourceKey =
        '${widget.siteUrl}~${widget.channelId}~${widget.threadId ?? 'channel'}';
    if (identical(_host, host) &&
        identical(_emoji, emoji) &&
        identical(_chat, chat) &&
        _sourceKey == sourceKey) {
      _draftSession?.prepareEditCooking();
      return;
    }

    widget.uploadDropController?.detach(_composer);
    _draftSession?.dispose();
    _draftSession = null;
    _targetSendState?.dispose();
    _targetSendState = null;
    final channel = chat.channel(widget.siteUrl, widget.channelId);
    _host = host;
    _emoji = emoji;
    _chat = chat;
    _sourceKey = sourceKey;
    final composer = host.buildComposer(
      ComposerTargetRequest(
        kind: chatMessageComposerTarget,
        siteUrl: widget.siteUrl,
        title: channel?.title ?? appL10n.chat,
        data: {
          chatComposerChannelId: widget.channelId,
          chatComposerThreadId: ?widget.threadId,
        },
      ),
    );
    if (composer == null) return;
    _draftSession = ChatComposerDraftSession(
      chat: chat,
      siteUrl: widget.siteUrl,
      target: _target,
      composer: composer,
      editingMessage: widget.editingMessage,
    );
    _followTarget(chat);
    widget.uploadDropController?.attach(
      composer,
      canAccept: () =>
          mounted &&
          !_pickingFiles &&
          !_savingEdit &&
          (_chat?.canSendMessageTo(widget.siteUrl, _target) ?? false),
    );
    if (widget.editingMessage != null) {
      _requestFocus(sourceKey);
    }
    if (widget.focusRequest > 0) _requestFocus(sourceKey);
  }

  void _followTarget(ChatController chat) {
    _targetSendState?.dispose();
    _targetSendState = _TargetSendState(
      chat: chat,
      siteUrl: widget.siteUrl,
      target: _target,
      changes:
          widget.reader?.changes ??
          chat.streamListenableFor(widget.siteUrl, _target),
    );
  }

  void _requestFocus(String sourceKey) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _sourceKey == sourceKey) {
        _composer?.focus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.uploadDropController,
      widget.uploadDropController,
    )) {
      oldWidget.uploadDropController?.detach(_composer);
      if (_composer case final composer?) {
        widget.uploadDropController?.attach(
          composer,
          canAccept: () =>
              mounted &&
              !_pickingFiles &&
              !_savingEdit &&
              (_chat?.canSendMessageTo(widget.siteUrl, _target) ?? false),
        );
      }
    }
    final sameTarget =
        oldWidget.siteUrl == widget.siteUrl &&
        oldWidget.channelId == widget.channelId &&
        oldWidget.threadId == widget.threadId;
    if (sameTarget) {
      if (!identical(oldWidget.reader, widget.reader) && _chat != null) {
        _followTarget(_chat!);
      }
      if (oldWidget.editingMessage?.id != widget.editingMessage?.id) {
        _draftSession?.updateEditingMessage(widget.editingMessage);
        if (widget.editingMessage != null) _requestFocus(_sourceKey!);
      }
      if (oldWidget.focusRequest != widget.focusRequest &&
          widget.focusRequest > 0) {
        _requestFocus(_sourceKey!);
      }
      return;
    }
    _useComposer(
      _host ?? PluginUiScope.require(context, chatComposerHostService),
      _emoji ?? PluginUiScope.require(context, chatEmojiHostService),
      _chat ?? PluginUiScope.require(context, chatControllerService),
    );
  }

  @override
  void dispose() {
    widget.uploadDropController?.detach(_composer);
    _draftSession?.dispose();
    _targetSendState?.dispose();
    super.dispose();
  }

  void _send(ComposerController composer) {
    final host = _host;
    final chat = _chat;
    if (host == null ||
        chat == null ||
        _savingEdit ||
        _pickingGif ||
        _pickingFiles ||
        _pickingEmoji ||
        !composer.canSubmit ||
        composer.hasActiveUploads) {
      return;
    }
    if (widget.editingMessage case final message?) {
      unawaited(_saveEdit(composer, chat, message));
      return;
    }
    final accepted = chat.sendMessageTo(
      widget.siteUrl,
      _target,
      OutgoingChatMessage.text(
        composer.raw,
        uploads: composer.completedUploads,
        replyTo: _replyTo,
      ),
    );
    if (accepted == null) return;

    // Once a row exists, it owns delivery; clear the document before queued I/O.
    // Focus must never leave the field here: on iOS even a one-frame gap
    // starts the keyboard's dismissal. The refocus only recovers a send
    // triggered from a control that took focus.
    _clearReply(refocus: false);
    composer.clearDocument();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_composer, composer)) {
        composer.focus.requestFocus();
      }
    });
  }

  bool _canSend(ComposerController composer) =>
      !_pickingGif &&
      !_pickingFiles &&
      !_pickingEmoji &&
      !_savingEdit &&
      composer.canSubmit &&
      !composer.hasActiveUploads &&
      (_chat?.canSendMessageTo(widget.siteUrl, _target) ?? false);

  bool get _sending =>
      _savingEdit ||
      (_chat?.hasSendingMessage(widget.siteUrl, _target) ?? false);

  Future<void> _saveEdit(
    ComposerController composer,
    ChatController chat,
    ChatMessage message,
  ) async {
    if (_savingEdit) return;
    setState(() => _savingEdit = true);
    composer.showNotice(null);
    final fieldGeneration = composer.fieldGeneration;
    final originalUploads = {
      for (final upload in message.uploads) upload.id: upload,
    };
    final error = await chat.editMessage(
      widget.siteUrl,
      message.id,
      composer.raw,
      cookingOwner: _draftSession!.editCookingOwner,
      uploads: [
        for (final upload in composer.completedUploads)
          originalUploads[upload.id] ?? ChatUpload.fromComposerUpload(upload),
      ],
    );
    if (!mounted || !identical(_composer, composer)) return;
    setState(() => _savingEdit = false);
    // The list can have opened another edit, even of the same message, while
    // this one was out. Its outcome belongs only to the submitted document.
    if (widget.editingMessage?.id != message.id ||
        composer.fieldGeneration != fieldGeneration) {
      return;
    }
    if (error != null) {
      composer.showNotice(error);
      return;
    }
    _draftSession?.cancelEditCooking();
    final finish = widget.onEditFinished;
    if (finish != null) {
      finish();
    } else {
      _draftSession?.clearEditDocument();
    }
  }

  void _cancelEdit() {
    if (_savingEdit) return;
    _draftSession?.cancelEditCooking();
    final finish = widget.onEditFinished;
    if (finish != null) {
      finish();
    } else {
      _draftSession?.clearEditDocument();
    }
  }

  void _clearReply({bool refocus = true}) {
    if (_replyTo == null) return;
    _draftSession?.clearReply();
    if (refocus) _requestFocus(_sourceKey!);
  }

  Future<void> _pickGif() async {
    final host = _host;
    final composer = _composer;
    final sourceKey = _sourceKey;
    final gifs = PluginUiScope.maybe(context, chatGifsService);
    if (host == null ||
        composer == null ||
        sourceKey == null ||
        gifs == null ||
        _pickingGif ||
        _pickingFiles ||
        _pickingEmoji ||
        _savingEdit ||
        widget.editingMessage != null ||
        !gifs.isAvailable(widget.siteUrl) ||
        !(_chat?.canSendMessageTo(widget.siteUrl, _target) ?? false)) {
      return;
    }

    setState(() => _pickingGif = true);
    try {
      final result = await gifs.showPicker(
        context: context,
        siteUrl: widget.siteUrl,
      );
      if (result == null || !_ownsComposer(host, composer, sourceKey)) {
        return;
      }
      _sendGif(host, composer, sourceKey, result);
    } finally {
      if (mounted) setState(() => _pickingGif = false);
      _refocus(host, composer, sourceKey);
    }
  }

  Future<void> _pickFiles() => _pickUpload(widget.pickFiles, photos: false);

  Future<void> _pickImages() => _pickUpload(
    widget.pickImages ??
        () => pickComposerMedia(
          optimization:
              _host?.siteConfigFor(widget.siteUrl).composerImageOptimization ??
              const ComposerImageOptimization(),
          limit: _composer?.simultaneousUploads,
        ),
    photos: true,
  );

  Future<void> _pickUpload(
    ComposerFilePicker picker, {
    required bool photos,
  }) async {
    final host = _host;
    final chat = _chat;
    final composer = _composer;
    final sourceKey = _sourceKey;
    if (host == null ||
        chat == null ||
        composer == null ||
        sourceKey == null ||
        composer.imageUploader == null ||
        _pickingGif ||
        _pickingFiles ||
        _pickingEmoji ||
        _savingEdit ||
        !chat.canSendMessageTo(widget.siteUrl, _target)) {
      return;
    }

    final lease = chat.captureSession(widget.siteUrl);
    bool ownsPicker() =>
        _ownsComposer(host, composer, sourceKey) &&
        identical(_chat, chat) &&
        lease.isCurrent;
    final selection = composer.text.selection;
    final offset = selection.isValid
        ? selection.extentOffset
        : composer.text.text.length;
    setState(() => _pickingFiles = true);
    try {
      final files = await picker();
      if (!ownsPicker()) return;
      composer.addFiles(files, offset);
    } catch (error) {
      if (ownsPicker()) {
        composer.showNotice(
          photos
              ? appL10n.couldnTOpenThePhotoLibrary
              : appL10n.couldnTOpenTheFilePicker,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingFiles = false);
      if (ownsPicker()) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (ownsPicker()) composer.focus.requestFocus();
        });
      }
    }
  }

  Future<void> _pickEmoji({
    required BuildContext pickerContext,
    String initialQuery = '',
    Rect? anchor,
  }) async {
    final host = _host;
    final emoji = _emoji;
    final composer = _composer;
    final sourceKey = _sourceKey;
    if (host == null ||
        emoji == null ||
        composer == null ||
        sourceKey == null ||
        _pickingGif ||
        _pickingFiles ||
        _pickingEmoji ||
        _savingEdit ||
        !host.siteConfigFor(widget.siteUrl).emojiEnabled ||
        !(_chat?.canSendMessage(widget.siteUrl, widget.channelId) ?? false)) {
      return;
    }

    setState(() => _pickingEmoji = true);
    try {
      await openEmojiPickerForComposer(
        context: pickerContext,
        emoji: emoji,
        composer: composer,
        pickerContext: chatEmojiUsageContext,
        stillOwns: () => _ownsComposer(host, composer, sourceKey),
        initialQuery: initialQuery,
        anchor: anchor,
      );
    } finally {
      if (mounted) setState(() => _pickingEmoji = false);
    }
  }

  void _sendGif(
    PluginComposerHost host,
    ComposerController composer,
    String sourceKey,
    GifResult result,
  ) {
    if (!_ownsComposer(host, composer, sourceKey) ||
        !(_chat?.canSendMessageTo(widget.siteUrl, _target) ?? false)) {
      return;
    }

    final accepted = _chat!.sendMessageTo(
      widget.siteUrl,
      _target,
      OutgoingChatMessage.trustedGif(
        raw: result.markdown,
        url: result.url,
        title: result.title,
        width: result.width,
        height: result.height,
        replyTo: _replyTo,
      ),
    );
    if (accepted != null) _clearReply(refocus: false);
    // A picked GIF is a separate message and never consumes draft text.
  }

  ChatStreamTarget get _target => switch (widget.threadId) {
    final threadId? => ChatThreadTarget(
      channelId: widget.channelId,
      threadId: threadId,
    ),
    null => ChatChannelTarget(widget.channelId),
  };

  bool _ownsComposer(
    PluginComposerHost host,
    ComposerController composer,
    String sourceKey,
  ) =>
      mounted &&
      identical(_host, host) &&
      identical(_composer, composer) &&
      _sourceKey == sourceKey;

  void _refocus(
    PluginComposerHost host,
    ComposerController composer,
    String sourceKey,
  ) {
    if (!_ownsComposer(host, composer, sourceKey)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_ownsComposer(host, composer, sourceKey)) {
        composer.focus.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final composer = _composer;
    final host = _host;
    if (composer == null || host == null) return const SizedBox.shrink();

    final chat = _chat!;
    return ListenableBuilder(
      listenable: _targetSendState!,
      builder: (context, _) {
        final channel = chat.channel(widget.siteUrl, widget.channelId);
        if (channel != null &&
            !chat.canSendMessageTo(widget.siteUrl, _target)) {
          if (channel.isCategoryChannel && !channel.membership.following) {
            return _composerLane(
              Padding(
                // Item paints its .5px outline outside its layout bounds.
                // Align that visible edge with the mobile navigation capsule.
                padding: EdgeInsets.symmetric(
                  horizontal: context.isTouch ? .5 : 0,
                ),
                child: _ChatJoinChannelPrompt(
                  key: ValueKey((widget.siteUrl, channel.id)),
                  siteUrl: widget.siteUrl,
                  channel: channel,
                  chat: chat,
                ),
              ),
            );
          }
          return _composerLane(
            Container(
              key: const ValueKey('chat-composer-read-only'),
              height: 58,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Theme.of(context).shell.divider),
              ),
              child: Text(
                channel.userSilenced
                    ? context.l10n.youCannotSendChatMessages
                    : context.l10n.thisChatIsReadOnly,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        return ListenableBuilder(
          listenable: Listenable.merge([composer, _draftSession!.replyChanges]),
          builder: (context, _) => _composerLaneBuilder((context) {
            final flat = context.isTouch && widget.threadId == null;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (flat) ...[
                  DSeparator(color: DTokens.of(context).footerBorder),
                  const SizedBox(height: 5),
                ],
                if (composer.uploads.isNotEmpty)
                  ComposerUploadQueue(composer: composer),
                if (composer.notice case final message?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        child: Text(
                          message,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ),
                _bar(context, composer, host, flat: flat),
              ],
            );
          }),
        );
      },
    );
  }

  Widget _composerLane(Widget child) => _composerLaneBuilder((_) => child);

  Widget _composerLaneBuilder(WidgetBuilder builder) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(12, DComposerDock.topInset, 12, 12),
    child: context.isTouch
        ? DReferenceTextScale(child: Builder(builder: builder))
        : ContentReadingLaneBox(child: builder(context)),
  );

  Widget _replyPreview(BuildContext context, ChatReplyTo reply) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        key: const ValueKey('chat-composer-reply'),
        children: [
          DIcon(
            DIcons.reply,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.replyingTo((reply.username).toString()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium,
                ),
                SiteEmojiText.plain(
                  reply.excerpt,
                  siteUrl: widget.siteUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          DButton.iconOnly(
            key: const ValueKey('chat-composer-cancel-reply'),
            onPressed: _clearReply,
            tooltip: context.l10n.cancelReply,
            icon: const DIcon(DIcons.xmark),
            variant: DButtonVariant.ghost,
          ),
        ],
      ),
    );
  }

  KeyEventResult _handleComposerKey(
    KeyEvent event,
    ComposerController composer,
  ) {
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || !composer.text.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final shortcut =
        _chat?.currentUserFor(widget.siteUrl)?.chatCurrentUser?.sendShortcut ??
        ChatSendShortcut.enter;
    final shouldSend =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        (shortcut == ChatSendShortcut.enter && !keyboard.isShiftPressed);
    if (!shouldSend) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _send(composer);
    return KeyEventResult.handled;
  }

  KeyEventResult _handleEditLastMessage(
    KeyEvent event,
    ComposerController composer,
  ) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowUp ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed ||
        widget.onEditMessage == null ||
        widget.editingMessage != null ||
        _replyTo != null ||
        composer.text.text.isNotEmpty ||
        composer.uploads.isNotEmpty) {
      return KeyEventResult.ignored;
    }

    final chat = _chat;
    final userId = chat?.currentUserFor(widget.siteUrl)?.id;
    if (chat == null || userId == null) return KeyEventResult.ignored;

    ChatMessage? lastUserMessage;
    for (final message
        in (widget.reader?.messages ??
                chat.messagesFor(widget.siteUrl, _target))
            .reversed) {
      if (message.author.id == userId && !message.isDeleted) {
        lastUserMessage = message;
        break;
      }
    }
    if (lastUserMessage == null ||
        !chat.canEditMessage(widget.siteUrl, lastUserMessage)) {
      return KeyEventResult.ignored;
    }

    composer.focus.unfocus();
    widget.onEditMessage?.call(lastUserMessage);
    return KeyEventResult.handled;
  }

  Widget _bar(
    BuildContext context,
    ComposerController composer,
    PluginComposerHost host, {
    required bool flat,
  }) {
    final channel = _chat?.channel(widget.siteUrl, widget.channelId);
    final hint = channel == null
        ? context.l10n.messageChat
        : channel.isDirectMessage
        ? context.l10n.message((channel.title).toString())
        : context.l10n.messageChatcomposer((channel.title).toString());
    final mobile = context.isTouch;
    final tokens = DTokens.of(context);
    final colors = flat
        ? (
            surface: null,
            text: tokens.foreground,
            muted: tokens.mutedControlForeground,
          )
        : _chatComposerColors(tokens);
    final toolSize = flat ? DButtonSize.large : DButtonSize.toolbar;
    final toolVariant = flat ? DButtonVariant.tool : DButtonVariant.ghost;
    final fontSize = flat
        ? 15.0
        : mobile
        ? DiscourseTypography.mobileBase
        : DiscourseTypography.base;
    final editorStyle = DInputGroup.composerTextStyleOf(
      context,
    ).copyWith(fontSize: fontSize, height: 20 / fontSize, color: colors.text);
    final lineExtent = DInputGroup.composerLineExtentOf(context);
    void openLink() =>
        unawaited(showComposerLinkDialog(context: context, composer: composer));
    Widget surface(Widget child) => flat
        ? child
        : DCard(
            borderRadius: DInputGroup.composerBorderRadius,
            spacing: 0,
            backgroundColor: colors.surface,
            borderColor: tokens.footerBorder,
            child: child,
          );

    return LayoutBuilder(
      builder: (context, constraints) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () =>
              composer.toggleMark(ComposerMark.bold),
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
              composer.toggleMark(ComposerMark.bold),
          const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
              composer.toggleMark(ComposerMark.italic),
          const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
              composer.toggleMark(ComposerMark.italic),
          const SingleActivator(LogicalKeyboardKey.keyE, meta: true):
              composer.toggleSelectedInlineCode,
          if (!_usesCommandModifier)
            const SingleActivator(LogicalKeyboardKey.keyE, control: true):
                composer.toggleSelectedInlineCode,
          const SingleActivator(LogicalKeyboardKey.keyL, meta: true): openLink,
          if (!_usesCommandModifier)
            const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                openLink,
          if (widget.editingMessage != null)
            const SingleActivator(LogicalKeyboardKey.escape): _cancelEdit
          else if (_replyTo != null)
            const SingleActivator(LogicalKeyboardKey.escape): _clearReply,
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            surface(
              DInputGroup(
                key: const ValueKey('chat-composer'),
                borderless: true,
                variant: flat
                    ? DInputGroupVariant.sheetComposer
                    : DInputGroupVariant.composer,
                action: _sendButton(
                  composer,
                  flat: flat,
                  width: constraints.maxWidth,
                ),
                children: [
                  DInputGroupControl(
                    focusNode: composer.focus,
                    multiline: true,
                    builder: (context, focusNode) => DInputFocusRegion(
                      focusNode: focusNode,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: lineExtent),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * .25,
                          ),
                          child: Focus(
                            canRequestFocus: false,
                            skipTraversal: true,
                            onKeyEvent: (_, event) =>
                                _handleEditLastMessage(event, composer),
                            child: ComposerEditor(
                              composer: composer,
                              autofocus: !mobile,
                              onKeyEvent: (event) =>
                                  _handleComposerKey(event, composer),
                              enableBlockReordering: false,
                              slashActions: (context) {
                                final gifs = PluginUiScope.maybe(
                                  context,
                                  chatGifsService,
                                );
                                final enabled =
                                    !_pickingGif &&
                                    !_pickingFiles &&
                                    !_pickingEmoji &&
                                    !_savingEdit &&
                                    (_chat?.canSendMessageTo(
                                          widget.siteUrl,
                                          _target,
                                        ) ??
                                        false);
                                return [
                                  if (enabled && composer.canUpload)
                                    ComposerSlashAction(
                                      label: context.l10n.files,
                                      icon: DIcons.paperclip,
                                      keywords: const [
                                        'image',
                                        'file',
                                        'attachment',
                                      ],
                                      onInvoke: () => unawaited(_pickFiles()),
                                    ),
                                  if (enabled && composer.canUpload)
                                    ComposerSlashAction(
                                      label: context.l10n.photoLibrary,
                                      icon: DIcons.paperclip,
                                      keywords: const [
                                        'image',
                                        'photo',
                                        'upload',
                                      ],
                                      onInvoke: () => unawaited(_pickImages()),
                                    ),
                                  if (enabled &&
                                      widget.editingMessage == null &&
                                      (gifs?.isAvailable(widget.siteUrl) ??
                                          false))
                                    ComposerSlashAction(
                                      label: context.l10n.insertGIF,
                                      icon: gifsPickerIcon,
                                      onInvoke: () => unawaited(_pickGif()),
                                    ),
                                  if (enabled &&
                                      host
                                          .siteConfigFor(
                                            composer.target.siteUrl,
                                          )
                                          .emojiEnabled)
                                    ComposerSlashAction(
                                      label: context.l10n.emoji,
                                      icon: DIcons.discourseEmojis,
                                      keywords: const ['reaction', 'smile'],
                                      onInvoke: () => unawaited(
                                        _pickEmoji(pickerContext: context),
                                      ),
                                    ),
                                ];
                              },
                              expands: false,
                              enableDropTarget:
                                  widget.uploadDropController == null,
                              onSuggestionAction:
                                  ({
                                    required context,
                                    required composer,
                                    required suggestion,
                                    anchor,
                                  }) async {
                                    if (suggestion.action !=
                                        ComposerSuggestionAction
                                            .openEmojiPicker) {
                                      return;
                                    }
                                    await _pickEmoji(
                                      pickerContext: context,
                                      initialQuery:
                                          composer
                                              .autocomplete
                                              .trigger
                                              ?.query ??
                                          suggestion.value,
                                      anchor: anchor,
                                    );
                                  },
                              hintText: hint,
                              textStyle: editorStyle,
                              hintStyle: editorStyle.copyWith(
                                color: colors.text.withValues(alpha: .5),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_replyTo case final reply?
                      when widget.editingMessage == null)
                    DInputGroupAddon(
                      alignment: DInputGroupAddonAlignment.blockStart,
                      child: _replyPreview(context, reply),
                    ),
                  DInputGroupAddon(
                    alignment: DInputGroupAddonAlignment.blockEnd,
                    child: Row(
                      mainAxisSize: flat ? MainAxisSize.min : MainAxisSize.max,
                      spacing: flat ? 8 : 4,
                      children: [
                        ValueListenableBuilder<SiteConfig>(
                          valueListenable: host.siteConfigListenableFor(
                            composer.target.siteUrl,
                          ),
                          builder: (context, _, _) {
                            final gifs = PluginUiScope.maybe(
                              context,
                              chatGifsService,
                            );
                            final canUpload = composer.imageUploader != null;
                            final canInsertGif =
                                widget.editingMessage == null &&
                                (gifs?.isAvailable(widget.siteUrl) ?? false);
                            if (!canUpload && !canInsertGif) {
                              return const SizedBox.shrink();
                            }

                            final enabled =
                                !_pickingGif &&
                                !_pickingFiles &&
                                !_pickingEmoji &&
                                !_savingEdit &&
                                (_chat?.canSendMessageTo(
                                      widget.siteUrl,
                                      _target,
                                    ) ??
                                    false);
                            return Center(
                              heightFactor: 1,
                              child: Semantics(
                                container: true,
                                explicitChildNodes: true,
                                child: DDropdownMenu(
                                  sheetOnMobile: true,
                                  mobileSheetVariant:
                                      DSheetVariant.adaptiveMenu,
                                  key: ValueKey((
                                    composer,
                                    widget.editingMessage?.id,
                                  )),
                                  content: DDropdownMenuContent(
                                    semanticLabel: context.l10n.addToMessage,
                                    side: DPopoverSide.top,
                                    width: 192,
                                    children: [
                                      if (canUpload)
                                        DDropdownMenuItem(
                                          key: const ValueKey(
                                            'chat-composer-upload',
                                          ),
                                          leading: const DIcon(
                                            DIcons.paperclip,
                                          ),
                                          onPressed: enabled
                                              ? () {
                                                  if (identical(
                                                    _composer,
                                                    composer,
                                                  )) {
                                                    unawaited(_pickFiles());
                                                  }
                                                }
                                              : null,
                                          child: Text(context.l10n.files),
                                        ),
                                      if (canUpload)
                                        DDropdownMenuItem(
                                          key: const ValueKey(
                                            'chat-composer-photos',
                                          ),
                                          leading: const DIcon(
                                            DIcons.paperclip,
                                          ),
                                          onPressed: enabled
                                              ? () {
                                                  if (identical(
                                                    _composer,
                                                    composer,
                                                  )) {
                                                    unawaited(_pickImages());
                                                  }
                                                }
                                              : null,
                                          child: Text(
                                            context.l10n.photoLibrary,
                                          ),
                                        ),
                                      if (canInsertGif)
                                        DDropdownMenuItem(
                                          key: const ValueKey(
                                            'chat-composer-gif',
                                          ),
                                          leading: const DIcon(gifsPickerIcon),
                                          onPressed: enabled
                                              ? () {
                                                  if (identical(
                                                    _composer,
                                                    composer,
                                                  )) {
                                                    unawaited(_pickGif());
                                                  }
                                                }
                                              : null,
                                          child: Text(context.l10n.insertGIF),
                                        ),
                                    ],
                                  ),
                                  child: DDropdownMenuTrigger(
                                    builder: (context, state) =>
                                        DButton.iconOnly(
                                          key: const ValueKey(
                                            'chat-composer-add',
                                          ),
                                          size: toolSize,
                                          foregroundColor: colors.muted,
                                          onPressed: enabled
                                              ? state.toggle
                                              : null,
                                          focusNode: state.focusNode,
                                          hasPopup: true,
                                          expanded: state.open,
                                          icon: const DIcon(
                                            DIcons.plus,
                                            key: ValueKey(
                                              'chat-composer-add-icon',
                                            ),
                                          ),
                                          tooltip: context.l10n.addToMessage,
                                          variant: toolVariant,
                                        ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        ValueListenableBuilder<SiteConfig>(
                          valueListenable: host.siteConfigListenableFor(
                            composer.target.siteUrl,
                          ),
                          builder: (context, config, _) {
                            final emojiEnabled = config.emojiEnabled;
                            _closeDisabledEmojiAutocomplete(emojiEnabled);
                            _updateMarkdownLinkify(config);
                            return emojiEnabled
                                ? EmojiPickerAnchor(
                                    child: Center(
                                      heightFactor: 1,
                                      child: Builder(
                                        builder: (buttonContext) =>
                                            DButton.iconOnly(
                                              key: const ValueKey(
                                                'chat-composer-emoji',
                                              ),
                                              size: toolSize,
                                              foregroundColor: colors.muted,
                                              onPressed:
                                                  _pickingGif ||
                                                      _pickingFiles ||
                                                      _pickingEmoji ||
                                                      _savingEdit ||
                                                      !(_chat?.canSendMessage(
                                                            widget.siteUrl,
                                                            widget.channelId,
                                                          ) ??
                                                          false)
                                                  ? null
                                                  : () => unawaited(
                                                      _pickEmoji(
                                                        pickerContext:
                                                            buttonContext,
                                                      ),
                                                    ),
                                              icon: const DIcon(
                                                DIcons.faceSmile,
                                              ),
                                              tooltip: context.l10n.addEmoji,
                                              variant: toolVariant,
                                            ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink();
                          },
                        ),
                        if (!flat) ...[
                          const Spacer(),
                          if (widget.editingMessage != null)
                            _cancelEditButton(),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cancelEditButton() => DButton.iconOnly(
    key: const ValueKey('chat-composer-edit-cancel'),
    onPressed: _savingEdit ? null : _cancelEdit,
    icon: const DIcon(DIcons.xmark),
    tooltip: context.l10n.cancelEdit,
    variant: DButtonVariant.ghost,
  );

  Widget _sendButton(
    ComposerController composer, {
    required bool flat,
    required double width,
  }) {
    final label = widget.editingMessage == null ? appL10n.send : appL10n.save;
    final tooltip = widget.editingMessage == null
        ? appL10n.sendMessage
        : appL10n.saveEdit;
    final VoidCallback? onPressed = _canSend(composer)
        ? () => _send(composer)
        : null;
    const icon = DIcon(DIcons.paperPlane, size: 12);
    final colors = DTokens.of(context).buttonTheme.primary;
    final send = !flat && width <= 480
        ? DButton.iconOnly(
            key: const ValueKey('chat-composer-send'),
            size: DButtonSize.toolbar,
            foregroundColor: colors.foreground,
            backgroundColor: colors.background,
            interactiveBackgroundColor: colors.hover,
            icon: icon,
            tooltip: tooltip,
            semanticLabel: label,
            onPressed: onPressed,
            loading: _sending,
          )
        : DButton(
            key: const ValueKey('chat-composer-send'),
            label: Text(label),
            size: DButtonSize.toolbar,
            density: flat
                ? DButtonDensity.sheetComposerAction
                : DButtonDensity.standard,
            foregroundColor: colors.foreground,
            backgroundColor: colors.background,
            interactiveBackgroundColor: colors.hover,
            loadingLabel: Text(label),
            onPressed: onPressed,
            loading: _sending,
            icon: icon,
            tooltip: tooltip,
            variant: DButtonVariant.primary,
          );
    if (!flat || widget.editingMessage == null) return send;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _cancelEditButton(),
        Flexible(child: send),
      ],
    );
  }
}

({Color surface, Color text, Color muted}) _chatComposerColors(DTokens tokens) {
  final text = tokens.foreground;
  final ground = tokens.background;
  Color raisedAt(double share) => Color.lerp(ground, text, share)!;
  Color hoveredAt(double share) => Color.lerp(raisedAt(share), text, .08)!;
  double contrast(Color first, Color second) {
    final a = first.computeLuminance() + .05;
    final b = second.computeLuminance() + .05;
    return a > b ? a / b : b / a;
  }

  var raised = .10;
  while (raised > 0 &&
      (contrast(text, raisedAt(raised)) < 4.55 ||
          contrast(text, hoveredAt(raised)) < 4.55)) {
    raised = (raised - .005).clamp(0.0, 1.0);
  }
  final panel = Color.lerp(ground, text, .03)!;
  Color tintAt(double share) => Color.lerp(panel, tokens.primary, share)!;
  var tint = .12;
  while (tint > 0 && contrast(text, tintAt(tint)) < 4.55) {
    tint = (tint - .005).clamp(0.0, 1.0);
  }
  final backgrounds = [
    panel,
    raisedAt(raised),
    hoveredAt(raised),
    tintAt(tint),
  ];
  Color ink(double need, double from) {
    bool passes(double share) => backgrounds.every(
      (background) => contrast(raisedAt(share), background) >= need,
    );
    if (passes(from)) return raisedAt(from);
    if (!passes(1)) return text;
    var low = from;
    var high = 1.0;
    for (var i = 0; i < 20; i++) {
      final mid = (low + high) / 2;
      if (passes(mid)) {
        high = mid;
      } else {
        low = mid;
      }
    }
    return raisedAt(high);
  }

  return (surface: raisedAt(raised), text: ink(7.05, .9), muted: ink(4.55, .5));
}

/// Core's channel preview card: until the reader follows a category channel,
/// Join takes the composer's place. Following republishes the channel, and the
/// composer returns with its retained draft.
class _ChatJoinChannelPrompt extends StatefulWidget {
  const _ChatJoinChannelPrompt({
    super.key,
    required this.siteUrl,
    required this.channel,
    required this.chat,
  });

  final String siteUrl;
  final ChatChannel channel;
  final ChatController chat;

  @override
  State<_ChatJoinChannelPrompt> createState() => _ChatJoinChannelPromptState();
}

class _ChatJoinChannelPromptState extends State<_ChatJoinChannelPrompt> {
  bool _joining = false;

  Future<void> _join() async {
    if (_joining) return;
    setState(() => _joining = true);
    final error = await widget.chat.updateChannelFollowing(
      widget.siteUrl,
      widget.channel,
      true,
    );
    if (!mounted) return;
    setState(() => _joining = false);
    if (error != null) DToast.show(context, error, type: DToastType.error);
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final canJoin = channel.canJoin && channel.status == ChatChannelStatus.open;
    return DItem(
      key: const ValueKey('chat-composer-join'),
      variant: DItemVariant.outline,
      children: [
        DItemContent(
          children: [
            DItemTitle(
              maxLines: 2,
              child: Text(
                canJoin
                    ? context.l10n.joinToStartChatting(
                        (channel.title).toString(),
                      )
                    : context.l10n.youCanTJoin((channel.title).toString()),
              ),
            ),
            DItemDescription(
              maxLines: null,
              child: Text(
                canJoin
                    ? context.l10n.youLlBeAbleToPostAndReplyAndItLl
                    : context.l10n.thisChannelIsnTOpenToNewMembersRightNow,
              ),
            ),
          ],
        ),
        if (canJoin)
          DItemActions(
            children: [
              DButton(
                key: const ValueKey('chat-composer-join-button'),
                label: Text(context.l10n.joinChannel),
                loadingLabel: Text(context.l10n.joining),
                variant: DButtonVariant.primary,
                loading: _joining,
                onPressed: _joining ? null : () => unawaited(_join()),
              ),
            ],
          ),
      ],
    );
  }
}

typedef _TargetSendAnswers = ({
  bool canSend,
  bool sending,
  String? channelTitle,
  bool directMessage,
  ChatChannel? blockedBy,
});

/// What the composer reads from the controller for its target: whether a
/// message can be sent there, whether one of its own is still on the wire, the
/// channel name its hint shows, and the channel a Join or read-only notice
/// stands in for. The records and stream behind those answers change on every
/// arriving message, so this follows those sources itself and notifies only
/// when an answer changes. A local row is followed from the moment the stream
/// lists it, so a send staged after the bar was built still reports its
/// delivery.
final class _TargetSendState extends ChangeNotifier {
  _TargetSendState({
    required this.chat,
    required this.siteUrl,
    required this.target,
    required this.changes,
  }) : _last = _read(chat, siteUrl, target) {
    changes.addListener(_followStream);
    _channel = chat.channelRef(siteUrl, target.channelId)
      ..addListener(_channelChanged);
    if (target.threadId case final threadId?) {
      _thread = chat.threadRef(siteUrl, threadId)..addListener(_reread);
    }
    _followStream();
  }

  final ChatController chat;
  final String siteUrl;
  final ChatStreamTarget target;
  final ValueListenable<ChatStreamState> changes;
  final Map<int, Listenable> _rows = {};
  late Listenable _channel;
  Listenable? _thread;
  _TargetSendAnswers _last;

  static _TargetSendAnswers _read(
    ChatController chat,
    String siteUrl,
    ChatStreamTarget target,
  ) {
    final channel = chat.channel(siteUrl, target.channelId);
    final canSend = chat.canSendMessageTo(siteUrl, target);
    return (
      canSend: canSend,
      sending: chat.hasSendingMessage(siteUrl, target),
      channelTitle: channel?.title,
      directMessage: channel?.isDirectMessage ?? false,
      blockedBy: canSend ? null : channel,
    );
  }

  /// Forgetting a site detaches its records' refs and notifies them, so the
  /// next account's channel is followed through a new one.
  void _channelChanged() {
    final channel = chat.channelRef(siteUrl, target.channelId);
    if (!identical(channel, _channel)) {
      _channel.removeListener(_channelChanged);
      _channel = channel..addListener(_channelChanged);
    }
    _reread();
  }

  void _followStream() {
    final ids = changes.value.localMessageIds;
    _rows.removeWhere((id, row) {
      if (ids.contains(id)) return false;
      row.removeListener(_reread);
      return true;
    });
    for (final id in ids) {
      _rows.putIfAbsent(
        id,
        () => chat.messageRef(siteUrl, id)..addListener(_reread),
      );
    }
    _reread();
  }

  void _reread() {
    final next = _read(chat, siteUrl, target);
    if (next == _last) return;
    _last = next;
    notifyListeners();
  }

  @override
  void dispose() {
    changes.removeListener(_followStream);
    _channel.removeListener(_channelChanged);
    _thread?.removeListener(_reread);
    for (final row in _rows.values) {
      row.removeListener(_reread);
    }
    _rows.clear();
    super.dispose();
  }
}
