import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/bookmark_reminder_store.dart';
import '../foundation/clock_time.dart';
import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../foundation/timezone_environment.dart';
import '../models/bookmark.dart';
import '../models/bookmark_reminder.dart';
import '../models/post.dart';
import '../plugin_api/bookmark_host.dart';
import '../plugin_api/plugin_scope.dart';
import '../theme/discourse_typography.dart';
import 'adaptive_dialog_action.dart';
import 'bookmark_reminder_picker.dart';
import 'platform.dart';
import 'post_mutation_feedback.dart';
import 'shell_scope.dart';
import 'shell_sheet.dart';

final class _QuickMenuResult {
  const _QuickMenuResult.edit(this.bookmark);

  final Bookmark bookmark;
}

abstract interface class _BookmarkUiHost {
  BookmarkSession get session;

  Future<BookmarkWriteResult> createBookmark({
    required String siteUrl,
    required int targetId,
  });

  Future<BookmarkWriteResult> updateBookmark({
    required String siteUrl,
    required Bookmark bookmark,
    String? name,
    DateTime? reminderAt,
    required BookmarkAutoDeletePreference autoDeletePreference,
  });

  Future<BookmarkWriteResult> clearBookmarkReminder({
    required String siteUrl,
    required Bookmark bookmark,
  });

  Future<BookmarkWriteResult> deleteBookmark({
    required String siteUrl,
    required Bookmark bookmark,
  });
}

final class _CoreBookmarkUiHost implements _BookmarkUiHost {
  const _CoreBookmarkUiHost(this._host, this._topicId, this.session);

  final BookmarkTargetHost _host;
  final int _topicId;

  @override
  final BookmarkSession session;

  @override
  Future<BookmarkWriteResult> createBookmark({
    required String siteUrl,
    required int targetId,
  }) => _host.createBookmark(
    siteUrl: siteUrl,
    topicId: _topicId,
    targetId: targetId,
  );

  @override
  Future<BookmarkWriteResult> updateBookmark({
    required String siteUrl,
    required Bookmark bookmark,
    String? name,
    DateTime? reminderAt,
    required BookmarkAutoDeletePreference autoDeletePreference,
  }) => _host.updateBookmark(
    siteUrl: siteUrl,
    topicId: _topicId,
    bookmark: bookmark,
    name: name,
    reminderAt: reminderAt,
    autoDeletePreference: autoDeletePreference,
  );

  @override
  Future<BookmarkWriteResult> clearBookmarkReminder({
    required String siteUrl,
    required Bookmark bookmark,
  }) => _host.clearBookmarkReminder(
    siteUrl: siteUrl,
    topicId: _topicId,
    bookmark: bookmark,
  );

  @override
  Future<BookmarkWriteResult> deleteBookmark({
    required String siteUrl,
    required Bookmark bookmark,
  }) => _host.deleteBookmark(
    siteUrl: siteUrl,
    topicId: _topicId,
    bookmark: bookmark,
  );
}

final class _PluginBookmarkUiHost implements _BookmarkUiHost {
  const _PluginBookmarkUiHost(this._host, this.session);

  final PluginBookmarkHost _host;

  @override
  final BookmarkSession session;

  @override
  Future<BookmarkWriteResult> createBookmark({
    required String siteUrl,
    required int targetId,
  }) => _host.createBookmark(siteUrl: siteUrl, targetId: targetId);

  @override
  Future<BookmarkWriteResult> updateBookmark({
    required String siteUrl,
    required Bookmark bookmark,
    String? name,
    DateTime? reminderAt,
    required BookmarkAutoDeletePreference autoDeletePreference,
  }) => _host.updateBookmark(
    siteUrl: siteUrl,
    bookmark: bookmark,
    name: name,
    reminderAt: reminderAt,
    autoDeletePreference: autoDeletePreference,
  );

  @override
  Future<BookmarkWriteResult> clearBookmarkReminder({
    required String siteUrl,
    required Bookmark bookmark,
  }) => _host.clearBookmarkReminder(siteUrl: siteUrl, bookmark: bookmark);

  @override
  Future<BookmarkWriteResult> deleteBookmark({
    required String siteUrl,
    required Bookmark bookmark,
  }) => _host.deleteBookmark(siteUrl: siteUrl, bookmark: bookmark);
}

Future<T?> _showBookmarkSheet<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
}) {
  if (!context.isTouch) {
    return showShellSheet<T>(
      context: context,
      title: title,
      dialogOnDesktop: true,
      builder: builder,
    );
  }
  return showDSheet<T>(
    context: context,
    side: DSheetSide.bottom,
    variant: DSheetVariant.adaptiveMenu,
    initiallyExpanded: true,
    topBottomMaxWidth: 640,
    builder: (context, _) => DSheetContent(
      side: DSheetSide.bottom,
      variant: DSheetVariant.adaptiveMenu,
      semanticLabel: title,
      showCloseButton: false,
      scrollWholeSheet: false,
      children: [
        DSheetHeader(children: [DSheetTitle(child: Text(title))]),
        Flexible(
          child: DSheetBody(
            padding: const EdgeInsets.fromLTRB(
              DSpacing.lg,
              0,
              DSpacing.lg,
              DSpacing.lg,
            ),
            child: builder(context),
          ),
        ),
      ],
    ),
  );
}

Future<void> showPostBookmarkMenu({
  required BuildContext context,
  required BookmarkHost controller,
  required String siteUrl,
  required int topicId,
  required Post post,
  Rect? anchor,
  ValueChanged<BookmarkSaveFeedback>? onSaved,
}) async {
  final actions = controller.bookmarkTarget(BookmarkTargetType.post);
  final session = actions.captureSession(siteUrl);
  final uiActions = _CoreBookmarkUiHost(actions, topicId, session);
  if (context.isTouch && post.bookmark == null) {
    await _saveBookmarkInPlace(
      context,
      uiActions,
      siteUrl,
      post.id,
      cooked: post.cooked,
      onSaved: onSaved,
    );
    return;
  }
  final title = post.bookmark == null
      ? appL10n.bookmarkPost
      : appL10n.postBookmark;
  Widget contents(BuildContext _, {bool menu = false}) => _BookmarkQuickSheet(
    controller: uiActions,
    siteUrl: siteUrl,
    targetId: post.id,
    initialBookmark: post.bookmark,
    menu: menu,
  );
  final result = anchor == null || context.isTouch
      ? await _showBookmarkSheet<_QuickMenuResult>(
          context: context,
          title: title,
          builder: contents,
        )
      : await showDDropdownMenu<_QuickMenuResult>(
          context: context,
          anchorRect: anchor,
          restoreFocus: false,
          builder: (context) => DDropdownMenuContent(
            semanticLabel: title,
            width: 300,
            constraints: const BoxConstraints(maxHeight: 500),
            children: [contents(context, menu: true)],
          ),
        );
  if (result == null || !context.mounted || !_canAct(context, session)) return;
  await _showBookmarkEditor(
    context: context,
    controller: uiActions,
    siteUrl: siteUrl,
    bookmark: result.bookmark,
    cooked: post.cooked,
  );
}

Future<void> showPluginBookmarkMenu({
  required BuildContext context,
  required PluginBookmarkHost controller,
  required String siteUrl,
  required int targetId,
  required Bookmark? bookmark,
  required String cooked,
  required String createTitle,
  required String existingTitle,
}) async {
  final session = controller.captureSession(siteUrl);
  final uiActions = _PluginBookmarkUiHost(controller, session);
  if (context.isTouch && bookmark == null) {
    await _saveBookmarkInPlace(
      context,
      uiActions,
      siteUrl,
      targetId,
      cooked: cooked,
    );
    return;
  }
  final result = await _showBookmarkSheet<_QuickMenuResult>(
    context: context,
    title: bookmark == null ? createTitle : existingTitle,
    builder: (_) => _BookmarkQuickSheet(
      controller: uiActions,
      siteUrl: siteUrl,
      targetId: targetId,
      initialBookmark: bookmark,
    ),
  );
  if (result == null || !context.mounted || !_canAct(context, session)) return;
  await _showBookmarkEditor(
    context: context,
    controller: uiActions,
    siteUrl: siteUrl,
    bookmark: result.bookmark,
    cooked: cooked,
  );
}

Future<void> showTopicBookmarkMenu({
  required BuildContext context,
  required BookmarkHost controller,
  required String siteUrl,
  required TopicDetail topic,
}) async {
  final topicActions = controller.bookmarkTarget(BookmarkTargetType.topic);
  final postActions = controller.bookmarkTarget(BookmarkTargetType.post);
  final session = topicActions.captureSession(siteUrl);
  final topicUiActions = _CoreBookmarkUiHost(topicActions, topic.id, session);
  final postUiActions = _CoreBookmarkUiHost(postActions, topic.id, session);
  if (topic.postBookmarks.isEmpty) {
    if (context.isTouch && topic.topicBookmark == null) {
      await _saveBookmarkInPlace(context, topicUiActions, siteUrl, topic.id);
      return;
    }
    final result = await _showBookmarkSheet<_QuickMenuResult>(
      context: context,
      title: topic.topicBookmark == null
          ? appL10n.bookmarkTopic
          : appL10n.topicBookmark,
      builder: (_) => _BookmarkQuickSheet(
        controller: topicUiActions,
        siteUrl: siteUrl,
        targetId: topic.id,
        initialBookmark: topic.topicBookmark,
      ),
    );
    if (result == null || !context.mounted || !_canAct(context, session)) {
      return;
    }
    await _showBookmarkEditor(
      context: context,
      controller: topicUiActions,
      siteUrl: siteUrl,
      bookmark: result.bookmark,
    );
    return;
  }

  final result = await _showBookmarkSheet<_TopicBookmarksAction>(
    context: context,
    title: appL10n.topicBookmarks,
    builder: (_) => _TopicBookmarksSheet(
      session: session,
      siteUrl: siteUrl,
      topicId: topic.id,
    ),
  );
  if (result == null || !context.mounted || !_canAct(context, session)) return;
  switch (result.kind) {
    case _TopicBookmarksActionKind.jump:
      controller.openTopicPost(
        siteUrl: siteUrl,
        topicId: topic.id,
        postNumber: result.postNumber!,
      );
    case _TopicBookmarksActionKind.topic:
      final current =
          controller.store.read<TopicDetail>(siteUrl, topic.id) ?? topic;
      if (context.isTouch && current.topicBookmark == null) {
        await _saveBookmarkInPlace(context, topicUiActions, siteUrl, topic.id);
        return;
      }
      final quick = await _showBookmarkSheet<_QuickMenuResult>(
        context: context,
        title: current.topicBookmark == null
            ? appL10n.bookmarkTopic
            : appL10n.topicBookmark,
        builder: (_) => _BookmarkQuickSheet(
          controller: topicUiActions,
          siteUrl: siteUrl,
          targetId: topic.id,
          initialBookmark: current.topicBookmark,
        ),
      );
      if (quick != null && context.mounted && _canAct(context, session)) {
        await _showBookmarkEditor(
          context: context,
          controller: topicUiActions,
          siteUrl: siteUrl,
          bookmark: quick.bookmark,
        );
      }
    case _TopicBookmarksActionKind.edit:
      final bookmark = result.bookmark!;
      final targetType = bookmark.coreTargetType;
      if (targetType == null) return;
      final post = bookmark.bookmarkableId == null
          ? null
          : controller.store.read<Post>(siteUrl, bookmark.bookmarkableId!);
      await _showBookmarkEditor(
        context: context,
        controller: targetType == BookmarkTargetType.post
            ? postUiActions
            : topicUiActions,
        siteUrl: siteUrl,
        bookmark: bookmark,
        cooked: post?.cooked,
      );
    case _TopicBookmarksActionKind.delete:
      final bookmark = result.bookmark!;
      final targetType = bookmark.coreTargetType;
      if (targetType == null) return;
      if (!await _confirmBookmarkDeletion(context, bookmark)) return;
      if (!context.mounted || !_canAct(context, session)) return;
      final write =
          await (targetType == BookmarkTargetType.post
                  ? postActions
                  : topicActions)
              .deleteBookmark(
                siteUrl: siteUrl,
                topicId: topic.id,
                bookmark: bookmark,
              );
      if (context.mounted && _canAct(context, session)) {
        _showWriteMessage(context, write, appL10n.bookmarkDeleted);
      }
    case _TopicBookmarksActionKind.clearAll:
      if (!await _confirm(
        context,
        title: appL10n.deleteAllBookmarks,
        message: appL10n.everyTopicAndPostBookmarkInThisTopicWillBeRemoved,
        action: appL10n.deleteAll,
      )) {
        return;
      }
      if (!context.mounted || !_canAct(context, session)) return;
      final write = await controller.deleteAllTopicBookmarks(
        siteUrl: siteUrl,
        topicId: topic.id,
      );
      if (context.mounted && _canAct(context, session)) {
        _showWriteMessage(context, write, appL10n.bookmarksDeleted);
      }
  }
}

Future<void> showBookmarkEditor({
  required BuildContext context,
  required BookmarkTargetHost controller,
  required String siteUrl,
  required int topicId,
  required Bookmark bookmark,
  String? cooked,
  DateTime Function()? now,
}) => _showBookmarkEditor(
  context: context,
  controller: _CoreBookmarkUiHost(
    controller,
    topicId,
    controller.captureSession(siteUrl),
  ),
  siteUrl: siteUrl,
  bookmark: bookmark,
  cooked: cooked,
  now: now,
);

Future<void> _saveBookmarkInPlace(
  BuildContext context,
  _BookmarkUiHost host,
  String siteUrl,
  int targetId, {
  String? cooked,
  ValueChanged<BookmarkSaveFeedback>? onSaved,
}) async {
  final session = host.session;
  if (!session.isCurrent) return;
  final shell = ShellScope.maybeRead(context);
  final openingReader = shell == null
      ? () => _canAct(context, session)
      : capturePostMutationPresentation(context, shell, siteUrl);
  bool current() => openingReader() && session.isCurrent;
  final noticeId = (context, targetId);
  final result = await host.createBookmark(
    siteUrl: siteUrl,
    targetId: targetId,
  );
  if (!context.mounted || !current()) return;
  final bookmark = result.bookmark;
  if (bookmark == null) {
    DToast.show(
      context,
      result.message ?? context.l10n.theBookmarkWasNotSaved,
      id: noticeId,
      type: DToastType.error,
    );
    return;
  }
  final feedback = BookmarkSaveFeedback._(host, siteUrl, bookmark, current);
  final toaster = DToast.maybeOf(context);
  if (onSaved != null) {
    toaster?.close(noticeId);
    onSaved(feedback);
    return;
  }
  if (toaster == null) return;
  toaster.add(
    DToastOptions(
      title: context.l10n.bookmarked,
      duration: const Duration(seconds: 8),
      contentBuilder: (_, entry) => BookmarkSavedNotice._toast(
        feedback: feedback,
        onDismiss: () => toaster.close(entry.id),
        onEdit: () {
          toaster.close(entry.id);
          if (!_canAct(context, session)) return;
          unawaited(
            _showBookmarkEditor(
              context: context,
              controller: host,
              siteUrl: siteUrl,
              bookmark: bookmark,
              cooked: cooked,
            ),
          );
        },
      ),
    ),
    id: noticeId,
  );
}

final class BookmarkSaveFeedback {
  const BookmarkSaveFeedback._(
    this._host,
    this._siteUrl,
    this.bookmark,
    this._canAct,
  );

  final _BookmarkUiHost _host;
  final String _siteUrl;
  final Bookmark bookmark;
  final bool Function() _canAct;

  bool get isCurrent => _host.session.isCurrent;
}

/// A post always shows the current saved details. Only a fresh save has
/// an Undo action, bound to the session that created the bookmark.
class BookmarkSavedNotice extends StatefulWidget {
  const BookmarkSavedNotice.post({
    super.key,
    required Bookmark this.postBookmark,
    required this.timezone,
    required this.feedback,
    required this.onDismiss,
    required this.onEdit,
  });

  const BookmarkSavedNotice._toast({
    required this.feedback,
    required this.onDismiss,
    required this.onEdit,
  }) : postBookmark = null,
       timezone = null;

  final Bookmark? postBookmark;
  final String? timezone;
  final BookmarkSaveFeedback? feedback;
  final VoidCallback onDismiss;
  final VoidCallback onEdit;

  @override
  State<BookmarkSavedNotice> createState() => _BookmarkSavedNoticeState();
}

class _BookmarkSavedNoticeState extends State<BookmarkSavedNotice> {
  bool _busy = false;
  String? _error;

  Future<void> _undo() async {
    final feedback = widget.feedback;
    if (feedback == null || _busy || !feedback._canAct()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await feedback._host.deleteBookmark(
      siteUrl: feedback._siteUrl,
      bookmark: widget.postBookmark ?? feedback.bookmark,
    );
    if (!mounted || !identical(feedback, widget.feedback)) return;
    if (feedback._canAct() && result.saved) {
      widget.onDismiss();
      return;
    }
    setState(() {
      _busy = false;
      _error = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.feedback?.isCurrent == false) return const SizedBox.shrink();
    final strings = context.l10n;
    final bookmark = widget.postBookmark;
    final tokens = DTokens.of(context);
    final accent = tokens.categoryControlSurface(tokens.primary);
    final reminder = bookmark?.reminderAt;
    final actions = Wrap(
      spacing: DSpacing.controlGap,
      runSpacing: DSpacing.controlGap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.feedback != null)
          DButton(
            variant: DButtonVariant.ghost,
            size: DButtonSize.small,
            shape: DButtonShape.pill,
            foregroundColor: tokens.mutedForeground,
            label: Text(strings.undo),
            loading: _busy,
            onPressed: _busy ? null : _undo,
          ),
        DButton(
          variant: bookmark == null
              ? DButtonVariant.secondary
              : DButtonVariant.ghost,
          size: DButtonSize.small,
          shape: DButtonShape.pill,
          backgroundColor: bookmark == null ? null : accent.background,
          foregroundColor: bookmark == null ? null : accent.foreground,
          interactiveBackgroundColor: bookmark == null ? null : accent.hover,
          label: Text(reminder == null ? strings.remindMe : strings.edit),
          onPressed: _busy ? null : widget.onEdit,
        ),
      ],
    );
    // The toast already supplies its own surface.
    if (bookmark == null) {
      return Padding(
        padding: const EdgeInsets.all(DSpacing.md),
        child: Wrap(
          spacing: DSpacing.md,
          runSpacing: DSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [Text(_error ?? strings.bookmarked), actions],
        ),
      );
    }
    final name = bookmark.name;
    final status = Row(
      children: [
        DIcon(DNativeIcons.bookmarkCheck, size: 16, color: accent.foreground),
        const SizedBox(width: DSpacing.controlGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                reminder == null
                    ? strings.postBookmarkSaved
                    : formatBookmarkReminder(
                        context,
                        reminder,
                        TimezoneEnvironment.instance.readerTimezone(
                          widget.timezone,
                        ),
                      ),
                style: const TextStyle(
                  fontSize: DiscourseTypography.control,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (name != null && name.isNotEmpty)
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: DiscourseTypography.preview,
                    color: tokens.mutedForeground,
                  ),
                ),
              if (_error case final error?)
                Text(error, style: TextStyle(color: tokens.destructive)),
            ],
          ),
        ),
      ],
    );
    return Semantics(
      liveRegion: widget.feedback != null,
      child: DCard(
        border: false,
        spacing: DSpacing.controlGap,
        backgroundColor: tokens.selectionTint,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: DSpacing.sm,
            end: DSpacing.controlGap,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(260)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: DSpacing.xs,
                  children: [status, actions],
                );
              }
              return Row(
                spacing: DSpacing.controlGap,
                children: [
                  Expanded(child: status),
                  actions,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

final _bookmarkConfirmation = Object();

Future<bool?> _showBookmarkEditor({
  required BuildContext context,
  required _BookmarkUiHost controller,
  required String siteUrl,
  required Bookmark bookmark,
  String? cooked,
  DateTime Function()? now,
}) {
  // An immediate re-edit can otherwise leave the confirmation over the footer.
  if (context.isTouch) DToast.maybeOf(context)?.close(_bookmarkConfirmation);
  final noteFocus = context.isTouch
      ? FocusNode(debugLabel: 'Bookmark note')
      : null;
  return showShellSheet<bool>(
    context: context,
    title: appL10n.editBookmark,
    dialogOnDesktop: true,
    fillAvailableHeight: context.isTouch,
    initialFocusNode: noteFocus,
    surfaceBuilder: (_, sheet) => _BookmarkEditor(
      controller: controller,
      siteUrl: siteUrl,
      bookmark: bookmark,
      cooked: cooked,
      now: now ?? DateTime.now,
      noteFocus: noteFocus,
      sheet: sheet,
    ),
    builder: (context) =>
        ShellSheetForm.of<_BookmarkEditorState>(context)._body(context),
    footerBuilder: (context) =>
        ShellSheetForm.of<_BookmarkEditorState>(context)._footer(context),
  );
}

class _BookmarkQuickSheet extends StatefulWidget {
  const _BookmarkQuickSheet({
    required this.controller,
    required this.siteUrl,
    required this.targetId,
    required this.initialBookmark,
    this.menu = false,
  });

  final _BookmarkUiHost controller;
  final String siteUrl;
  final int targetId;
  final Bookmark? initialBookmark;
  final bool menu;

  @override
  State<_BookmarkQuickSheet> createState() => _BookmarkQuickSheetState();
}

class _BookmarkQuickSheetState extends State<_BookmarkQuickSheet> {
  bool get _canUseSession =>
      mounted && _canAct(context, widget.controller.session);

  Bookmark? _bookmark;
  String? _error;
  String? _pendingAction;
  bool _createUnconfirmed = false;

  @override
  void initState() {
    super.initState();
    _bookmark = widget.initialBookmark;
    if (_bookmark == null) unawaited(_create());
  }

  Future<void> _create() async {
    if (_pendingAction != null || !widget.controller.session.isCurrent) return;
    setState(() {
      _pendingAction = appL10n.savingBookmark;
      _error = null;
    });
    final result = await widget.controller.createBookmark(
      siteUrl: widget.siteUrl,
      targetId: widget.targetId,
    );
    if (!mounted) return;
    final visible = _canUseSession;
    setState(() {
      _pendingAction = null;
      if (!visible) return;
      _bookmark = result.bookmark;
      _error = result.message;
      _createUnconfirmed = result.reconciled;
    });
  }

  Future<void> _write(
    String action,
    String confirmation,
    Future<BookmarkWriteResult> Function() invoke,
  ) async {
    if (!_canUseSession || _pendingAction != null) return;
    setState(() {
      _pendingAction = action;
      _error = null;
    });
    final result = await invoke();
    if (!mounted) return;
    final visible = _canUseSession;
    if (visible && result.saved) {
      _showWriteMessage(context, result, confirmation);
      DDialogClose.close<void>(context);
      return;
    }
    setState(() {
      _pendingAction = null;
      if (visible) _error = result.message;
    });
  }

  Future<void> _setReminder(
    Bookmark bookmark,
    BookmarkReminderSuggestion suggestion,
  ) {
    return _write(
      suggestion.label,
      appL10n.bookmarkReminderSet,
      () => widget.controller.updateBookmark(
        siteUrl: widget.siteUrl,
        bookmark: bookmark,
        name: bookmark.name,
        reminderAt: suggestion.instant,
        autoDeletePreference: bookmark.autoDeletePreference,
      ),
    );
  }

  Future<void> _clearReminder(Bookmark bookmark) => _write(
    appL10n.clearReminder,
    appL10n.bookmarkReminderCleared,
    () => widget.controller.clearBookmarkReminder(
      siteUrl: widget.siteUrl,
      bookmark: bookmark,
    ),
  );

  Future<void> _delete(Bookmark bookmark) async {
    if (!_canUseSession || !await _confirmBookmarkDeletion(context, bookmark)) {
      return;
    }
    await _write(
      appL10n.deleteBookmarkBookmarkui,
      appL10n.bookmarkDeleted,
      () => widget.controller.deleteBookmark(
        siteUrl: widget.siteUrl,
        bookmark: bookmark,
      ),
    );
  }

  void _edit(Bookmark bookmark) {
    if (!_canUseSession) return;
    DDialogClose.close<_QuickMenuResult>(
      context,
      _QuickMenuResult.edit(bookmark),
    );
  }

  @override
  Widget build(BuildContext context) {
    final siteContext = widget.controller.session.siteContext;
    final environment = TimezoneEnvironment.instance;
    final zoneName = environment.readerTimezone(siteContext.timezone);
    final location = environment.location(zoneName)!;
    final now = DateTime.now();
    final suggestions = BookmarkReminderCalculator.quickSuggestions(
      now: now,
      location: location,
    );
    final bookmark = _bookmark;
    final busy = _pendingAction != null;
    final canRetry = !_createUnconfirmed && widget.controller.session.isCurrent;

    Widget item(
      DIconData icon,
      String label,
      VoidCallback onPressed, {
      String? hint,
      bool destructive = false,
    }) {
      final progress = _pendingAction == label
          ? DSpinner(semanticLabel: context.l10n.savingBookmark)
          : null;
      if (widget.menu) {
        return DDropdownMenuItem(
          closeOnSelect: false,
          leading: DIcon(icon),
          trailing: progress,
          onPressed: busy ? null : onPressed,
          variant: destructive
              ? DDropdownMenuItemVariant.destructive
              : DDropdownMenuItemVariant.standard,
          description: hint,
          child: Text(label),
        );
      }
      return DItem(
        shape: DItemShape.menu,
        enabled: !busy,
        onPressed: busy ? null : onPressed,
        children: [
          DItemMedia(
            variant: DItemMediaVariant.icon,
            child: DIcon(
              icon,
              color: destructive ? Theme.of(context).colorScheme.error : null,
            ),
          ),
          DItemContent(
            children: [
              DItemTitle(
                maxLines: 2,
                child: Text(
                  label,
                  style: destructive
                      ? TextStyle(color: Theme.of(context).colorScheme.error)
                      : null,
                ),
              ),
              if (hint != null) DItemDescription(child: Text(hint)),
            ],
          ),
          if (progress != null) DItemActions(children: [progress]),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bookmark == null) ...[
          if (busy) ...[
            DProgress(semanticsLabel: context.l10n.savingBookmark),
            const SizedBox(height: DSpacing.md),
            Text(context.l10n.savingBookmarkBookmarkui),
          ] else ...[
            _BookmarkError(_error ?? context.l10n.theBookmarkWasNotSaved),
            const SizedBox(height: DSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DButton(
                label: Text(canRetry ? context.l10n.retry : context.l10n.done),
                onPressed: canRetry
                    ? _create
                    : () => DDialogClose.close<void>(context),
              ),
            ),
          ],
        ] else ...[
          if (_error case final error?) _BookmarkError(error),
          if (widget.initialBookmark == null)
            DSheetDescription(child: Text(context.l10n.bookmarkedBookmarkui))
          else ...[
            if (bookmark.reminderAt case final reminder?)
              DSheetDescription(
                child: Text(
                  context.l10n.reminder(
                    formatBookmarkReminder(context, reminder, zoneName),
                  ),
                ),
              ),
            if (bookmark.name case final name? when name.isNotEmpty)
              DSheetDescription(child: Text(name)),
          ],
          DDropdownMenuLabel(
            child: Text(
              bookmark.reminderAt == null
                  ? context.l10n.remindMe
                  : context.l10n.changeBookmarkReminder,
            ),
          ),
          for (final suggestion in suggestions)
            item(
              suggestion.preset == BookmarkReminderPreset.laterToday
                  ? DIcons.farClock
                  : DIcons.calendarDays,
              suggestion.label,
              () => unawaited(_setReminder(bookmark, suggestion)),
              hint: _quickReminderHint(
                context,
                now,
                suggestion.instant,
                location,
              ),
            ),
          item(
            DIcons.pencil,
            context.l10n.moreOptions,
            () => _edit(bookmark),
            hint: context.l10n.bookmarkMoreOptionsHint,
          ),
          const DSeparator(),
          if (bookmark.reminderAt != null)
            item(
              DIcons.discourseBellSlash,
              context.l10n.clearReminder,
              () => unawaited(_clearReminder(bookmark)),
            ),
          item(
            DIcons.trashCan,
            context.l10n.deleteBookmarkBookmarkui,
            () => unawaited(_delete(bookmark)),
            destructive: true,
          ),
        ],
      ],
    );
  }
}

class _BookmarkEditor extends StatefulWidget {
  const _BookmarkEditor({
    required this.controller,
    required this.siteUrl,
    required this.bookmark,
    required this.now,
    required this.noteFocus,
    this.cooked,
    required this.sheet,
  });

  final _BookmarkUiHost controller;
  final String siteUrl;
  final Bookmark bookmark;
  final DateTime Function() now;
  final FocusNode? noteFocus;
  final String? cooked;
  final Widget sheet;

  @override
  State<_BookmarkEditor> createState() => _BookmarkEditorState();
}

class _BookmarkEditorState extends State<_BookmarkEditor> {
  bool get _canUseSession =>
      mounted && _canAct(context, widget.controller.session);

  String? get _nameError => _name.text.trim().runes.length > 100
      ? appL10n.bookmarkNotesMustBe100CharactersOrFewer
      : null;

  late final TextEditingController _name;
  final TextEditingController _relative = TextEditingController(text: '1');
  final _durationFocus = FocusNode(debugLabel: 'Bookmark duration');
  BookmarkAutoDeletePreference _onReminder = BookmarkAutoDeletePreference.never;
  bool _deleteOnReply = false;

  // The server stores one preference. Keep the reminder choice intact when
  // toggling deletion on reply while there is no scheduled reminder.
  BookmarkAutoDeletePreference get _preference =>
      _deleteOnReply ? BookmarkAutoDeletePreference.onOwnerReply : _onReminder;

  set _preference(BookmarkAutoDeletePreference value) {
    _deleteOnReply = value == BookmarkAutoDeletePreference.onOwnerReply;
    if (!_deleteOnReply) _onReminder = value;
  }

  DateTime? _reminder;
  String? _reminderChoice;
  DateTime? _lastCustom;
  DateTime? _postDate;
  String? _error;
  DateTime? _customDraft;
  String? _relativeError;
  bool _durationSelected = false;
  bool _saving = false;
  bool _deleting = false;
  bool get _busy => _saving || _deleting;
  bool get _canSave =>
      !_busy &&
      _nameError == null &&
      (!_durationSelected || _relativeError == null);
  bool _suggestionsLoaded = false;
  _RelativeUnit _relativeUnit = _RelativeUnit.days;
  final BookmarkReminderStore _store = const BookmarkReminderStore();

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.bookmark.name ?? '');
    if (widget.noteFocus != null) {
      _name.selection = TextSelection.collapsed(offset: _name.text.length);
    }
    _preference = widget.bookmark.autoDeletePreference;
    _reminder = widget.bookmark.reminderAt;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_suggestionsLoaded) return;
    _suggestionsLoaded = true;
    unawaited(_loadSuggestions());
  }

  Future<void> _loadSuggestions() async {
    if (!widget.controller.session.isCurrent) return;
    final registry = PluginScope.of(context).registry;
    final siteContext = widget.controller.session.siteContext;
    final username = siteContext.username;
    final last = username == null
        ? null
        : await _store.read(widget.siteUrl, username);
    final postDate = widget.cooked == null
        ? null
        : registry.futureBookmarkReminder(
            widget.cooked!,
            accountTimezone: siteContext.timezone,
          );
    if (!_canUseSession) return;
    setState(() {
      _lastCustom = last?.isAfter(widget.now()) == true ? last : null;
      _postDate = postDate;
    });
  }

  Future<void> _pickCustom() async {
    if (!_canUseSession || _busy) return;
    FocusScope.of(context).unfocus();
    final environment = TimezoneEnvironment.instance;
    final siteContext = widget.controller.session.siteContext;
    final zoneName = environment.readerTimezone(siteContext.timezone);
    final instant = await showBookmarkReminderPicker(
      context: context,
      zoneName: zoneName,
      location: environment.location(zoneName)!,
      initial: _reminder ?? widget.now().add(const Duration(hours: 1)),
      now: widget.now,
    );
    if (instant == null || !_canUseSession) return;
    _customDraft = instant;
    _selectReminder(instant, null);
  }

  void _chooseDuration() {
    _relative.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _relative.text.length,
    );
    _durationFocus.requestFocus();
    _setRelative();
  }

  void _setRelative({_RelativeUnit? unit}) {
    final selectedUnit = unit ?? _relativeUnit;
    final amount = int.tryParse(_relative.text.trim());
    final now = widget.now();
    final instant = amount == null || amount < 1 || amount > 3650
        ? null
        : now.add(selectedUnit.duration(amount)).toUtc();
    final error = switch (instant) {
      null => appL10n.enterAPositiveReminderDuration,
      _
          when instant.isAfter(
            BookmarkReminderCalculator.maximumReminderAt(now: now),
          ) =>
        appL10n.chooseAReminderNoMoreThan10YearsAway,
      _ => null,
    };
    if (!context.isTouch) {
      if (error == null) {
        _selectReminder(instant, null);
      } else {
        setState(() => _relativeError = error);
      }
      return;
    }
    setState(() {
      _durationSelected = true;
      _relativeUnit = selectedUnit;
      _relativeError = error;
      _reminder = error == null ? instant : null;
      _reminderChoice = null;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (!_canUseSession || !_canSave) return;
    FocusScope.of(context).unfocus();
    final now = widget.now().toUtc();
    final reminder = _reminder?.toUtc();
    final originalReminder = widget.bookmark.reminderAt;
    final reminderChanged =
        reminder != null &&
        (originalReminder == null ||
            !reminder.isAtSameMomentAs(originalReminder));
    if (reminderChanged && !reminder.isAfter(now)) {
      setState(() => _error = appL10n.chooseAReminderInTheFuture);
      return;
    }
    final maximum = BookmarkReminderCalculator.maximumReminderAt(now: now);
    if (reminderChanged && reminder.isAfter(maximum)) {
      setState(() => _error = appL10n.chooseAReminderNoMoreThan10YearsAway);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final text = _name.text.trim();
    final controller = widget.controller;
    final siteUrl = widget.siteUrl;
    final customDraft = _customDraft;
    final username = controller.session.siteContext.username;
    final result = await controller.updateBookmark(
      siteUrl: siteUrl,
      bookmark: widget.bookmark,
      name: text.isEmpty ? null : text,
      reminderAt: reminder,
      autoDeletePreference: _preference,
    );
    if (result.saved &&
        reminder != null &&
        reminder == customDraft &&
        controller.session.isCurrent &&
        username != null) {
      unawaited(_store.write(siteUrl, username, reminder));
    }
    _finish(
      result,
      reminderChanged
          ? appL10n.bookmarkReminderSet
          : originalReminder != null && reminder == null
          ? appL10n.bookmarkReminderCleared
          : appL10n.bookmarkSaved,
    );
  }

  Future<void> _delete() async {
    if (!_canUseSession || _busy) return;
    FocusScope.of(context).unfocus();
    final confirmed = await _confirmBookmarkDeletion(
      context,
      widget.bookmark,
      confirmWithoutReminder: true,
    );
    if (!confirmed || !_canUseSession) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    final result = await widget.controller.deleteBookmark(
      siteUrl: widget.siteUrl,
      bookmark: widget.bookmark,
    );
    _finish(result, appL10n.bookmarkDeleted);
  }

  void _finish(BookmarkWriteResult result, String confirmation) {
    if (!mounted) return;
    final visible = _canUseSession;
    if (visible && result.saved) {
      _showWriteMessage(context, result, confirmation);
      DDialogClose.close<bool>(context, true);
      return;
    }
    setState(() {
      _saving = false;
      _deleting = false;
      if (visible) _error = result.message;
    });
  }

  void _selectReminder(DateTime? instant, String? label) {
    FocusScope.of(context).unfocus();
    setState(() {
      _reminder = instant;
      _reminderChoice = label;
      _error = null;
      _relativeError = null;
      _durationSelected = false;
    });
  }

  @override
  Widget build(BuildContext context) =>
      ShellSheetForm(state: this, child: widget.sheet);

  Widget _body(BuildContext context) {
    final siteContext = widget.controller.session.siteContext;
    final environment = TimezoneEnvironment.instance;
    final zoneName = environment.readerTimezone(siteContext.timezone);
    final location = environment.location(zoneName)!;
    final now = widget.now();
    final namedPresets = BookmarkReminderCalculator.fullSuggestions(
      now: now,
      location: location,
      suggestWeekends: siteContext.suggestWeekendsInDatePickers,
    );
    final presets = [
      ...BookmarkReminderCalculator.quickSuggestions(
        now: now,
        location: location,
      ).where(
        (quick) => !namedPresets.any((named) => named.instant == quick.instant),
      ),
      ...namedPresets,
    ];

    final touch = context.isTouch;
    final tokens = DTokens.of(context);
    final strings = context.l10n;
    final reminder = _reminder;
    final choice =
        _reminderChoice ??
        (touch &&
                !_durationSelected &&
                reminder != null &&
                reminder == widget.bookmark.reminderAt
            ? presets
                  .where((preset) => preset.instant == reminder)
                  .firstOrNull
                  ?.label
            : null);
    final density = touch ? DToggleDensity.menuFilter : DToggleDensity.standard;
    final time = reminder == null
        ? null
        : formatBookmarkReminder(context, reminder, zoneName);
    String preferenceLabel(BookmarkAutoDeletePreference value) =>
        touch && value == BookmarkAutoDeletePreference.onOwnerReply
        ? strings.removeBookmarkAfterReply
        : value.label;

    Widget presetToggle(String label, DateTime instant) {
      final selected = choice == label;
      return DToggle(
        pressed: selected,
        enabled: !_busy,
        density: density,
        variant: DToggleVariant.outline,
        onPressedChanged: (_) => _selectReminder(instant, label),
        child: Text(!touch && selected ? '$label · $time' : label),
      );
    }

    return DTouchFields(
      child: Form(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DInput(
              style: Theme.of(context).textTheme.bodyMedium,
              controller: _name,
              focusNode: widget.noteFocus,
              textCapitalization: touch
                  ? TextCapitalization.sentences
                  : TextCapitalization.none,
              textInputAction: touch ? TextInputAction.done : null,
              maxLength: 100,
              enabled: !_busy,
              labelText: context.l10n.noteBookmarkui,
              hintText: context.l10n.whyAreYouSavingThis,
              errorText: _nameError,
              onChanged: (_) => setState(() {}),
            ),
            SizedBox(height: touch ? DSpacing.xl : DSpacing.lg),
            Wrap(
              direction: touch ? Axis.horizontal : Axis.vertical,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: touch
                  ? WrapCrossAlignment.center
                  : WrapCrossAlignment.start,
              spacing: touch ? DSpacing.sm : DSpacing.xs,
              children: [
                Text(
                  strings.remindMe,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  touch ? zoneName : strings.timesUse(zoneName),
                  semanticsLabel: strings.timesUse(zoneName),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: touch ? tokens.mutedForeground : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: DSpacing.sm),
            Wrap(
              spacing: DSpacing.controlGap,
              runSpacing: DSpacing.controlGap,
              children: [
                for (final preset in presets)
                  presetToggle(preset.label, preset.instant),
                if (_postDate case final postDate?)
                  presetToggle(strings.dateInPost, postDate),
                if ((_customDraft ?? _lastCustom) case final last?)
                  presetToggle(strings.lastCustomTime, last),
                DToggle(
                  key: const ValueKey('bookmark-custom-reminder'),
                  semanticLabel: strings.customDateAndTime,
                  pressed:
                      !_durationSelected && reminder != null && choice == null,
                  density: density,
                  icon: touch ? const DIcon(DNativeIcons.calendarDays) : null,
                  enabled: !_busy,
                  variant: DToggleVariant.outline,
                  onPressedChanged: (_) => _pickCustom(),
                  child: Text(
                    touch
                        ? strings.bookmarkDateTime
                        : time != null && choice == null
                        ? time
                        : strings.customDateAndTime,
                  ),
                ),
                if (touch)
                  DToggle(
                    pressed: _durationSelected,
                    density: density,
                    icon: const DIcon(DNativeIcons.clock),
                    enabled: !_busy,
                    variant: DToggleVariant.outline,
                    onPressedChanged: (_) => _chooseDuration(),
                    child: Text(strings.bookmarkRelativeReminder),
                  ),
                DToggle(
                  pressed: !_durationSelected && reminder == null,
                  density: density,
                  icon: touch ? const DIcon(DNativeIcons.bellOff) : null,
                  enabled: !_busy,
                  variant: DToggleVariant.outline,
                  onPressedChanged: (_) => _selectReminder(null, null),
                  child: Text(strings.noReminder),
                ),
              ],
            ),
            if (!touch || _durationSelected) ...[
              SizedBox(height: touch ? DSpacing.md : DSpacing.controlGap),
              _relativeControls(context),
            ],
            if (touch && time != null) ...[
              const SizedBox(height: DSpacing.md),
              Semantics(
                liveRegion: true,
                child: Row(
                  spacing: DSpacing.sm,
                  children: [
                    DIcon(DNativeIcons.bell, size: 16, color: tokens.primary),
                    Expanded(
                      child: Text(
                        time,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            SizedBox(height: touch ? DSpacing.xl : DSpacing.lg),
            if (touch && reminder == null && !_durationSelected)
              DSwitchTile(
                title: Text(strings.removeBookmarkAfterReply),
                size: DSwitchSize.preference,
                value: _deleteOnReply,
                enabled: !_busy,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _deleteOnReply = value),
              )
            else
              DSelect<BookmarkAutoDeletePreference>.controlled(
                isExpanded: true,
                value: _preference,
                label: Text(
                  touch ? strings.afterBookmarkReminder : strings.afterward,
                ),
                entries: [
                  for (final preference in BookmarkAutoDeletePreference.values)
                    DSelectOption(
                      value: preference,
                      label: preferenceLabel(preference),
                      child: Text(preferenceLabel(preference)),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _preference = value!),
                initialValue: _preference,
                enabled: !_busy,
              ),
          ],
        ),
      ),
    );
  }

  Widget _relativeControls(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final touch = context.isTouch;
      final count = int.tryParse(_relative.text.trim()) ?? 0;
      final amount = DInput(
        style: Theme.of(context).textTheme.bodyMedium,
        controller: _relative,
        focusNode: _durationFocus,
        keyboardType: TextInputType.number,
        textInputAction: touch ? TextInputAction.done : null,
        enabled: !_busy,
        labelText: touch ? null : context.l10n.messageIn,
        semanticLabel: touch ? context.l10n.bookmarkRelativeReminder : null,
        prefix: touch
            ? ExcludeSemantics(
                child: Text(
                  context.l10n.messageIn,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: DTokens.of(context).mutedForeground,
                  ),
                ),
              )
            : null,
        invalid: _relativeError != null,
        onChanged: (_) {
          if (touch) {
            _setRelative();
          } else {
            setState(() => _relativeError = null);
          }
        },
      );
      final unit = DSelect<_RelativeUnit>.controlled(
        isExpanded: true,
        value: _relativeUnit,
        entries: [
          for (final unit in _RelativeUnit.values)
            DSelectOption(
              value: unit,
              label: unit.label(count),
              child: Text(unit.label(count)),
            ),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value == null) return;
                if (touch) {
                  _setRelative(unit: value);
                } else {
                  setState(() => _relativeUnit = value);
                }
              },
        initialValue: _relativeUnit,
        enabled: !_busy,
      );
      final set = touch
          ? null
          : DButton(
              label: Text(context.l10n.messageSet),
              onPressed: _busy ? null : _setRelative,
            );
      final stack = touch
          ? constraints.maxWidth <
                220 * MediaQuery.textScalerOf(context).scale(1)
          : constraints.maxWidth < 420;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DSpacing.controlGap,
        children: [
          if (stack) ...[
            amount,
            unit,
            if (set != null)
              Align(alignment: AlignmentDirectional.centerEnd, child: set),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: DSpacing.controlGap,
              children: [
                if (touch)
                  Expanded(flex: 2, child: amount)
                else
                  SizedBox(width: 84, child: amount),
                Expanded(flex: touch ? 3 : 1, child: unit),
                ?set,
              ],
            ),
          if (_relativeError case final error?) DFieldError(child: Text(error)),
        ],
      );
    },
  );

  Widget _footer(BuildContext context) {
    final touch = context.isTouch;
    void dismiss() => DDialogClose.close<void>(context);
    // Keep the actions on one line so the focused field has room above
    // the keyboard even with accessibility text sizes.
    final compact = touch && MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final cancel = compact
        ? DButton.iconOnly(
            icon: const DIcon(DIcons.xmark),
            tooltip: context.l10n.cancel,
            variant: DButtonVariant.ghost,
            onPressed: _busy ? null : dismiss,
          )
        : DButton(
            label: Text(context.l10n.cancel),
            variant: touch ? DButtonVariant.ghost : DButtonVariant.primary,
            onPressed: _busy ? null : dismiss,
          );
    final save = DButton(
      label: Text(context.l10n.save),
      onPressed: _canSave ? _save : null,
      variant: DButtonVariant.primary,
      loading: _saving,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: DSpacing.controlGap,
      children: [
        if (_error case final error?) _BookmarkError(error),
        if (touch)
          Row(
            spacing: DSpacing.controlGap,
            children: [
              DButton.iconOnly(
                icon: const DIcon(DIcons.trashCan),
                tooltip: context.l10n.deleteBookmarkBookmarkui,
                foregroundColor: DTokens.of(context).destructive,
                variant: DButtonVariant.ghost,
                onPressed: _busy ? null : _delete,
                loading: _deleting,
              ),
              if (compact)
                cancel
              else
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: cancel,
                  ),
                ),
              Expanded(child: save),
            ],
          )
        else
          ShellSheetActions(children: [cancel, save]),
      ],
    );
  }

  @override
  void dispose() {
    widget.noteFocus?.dispose();
    _name.dispose();
    _durationFocus.dispose();
    _relative.dispose();
    super.dispose();
  }
}

enum _RelativeUnit {
  hours,
  days,
  weeks;

  String label(int count) => switch (this) {
    hours => appL10n.nounHour(count),
    days => appL10n.nounDay(count),
    weeks => appL10n.nounWeek(count),
  };

  Duration duration(int amount) => switch (this) {
    hours => Duration(hours: amount),
    days => Duration(days: amount),
    weeks => Duration(days: amount * 7),
  };
}

enum _TopicBookmarksActionKind { jump, topic, edit, delete, clearAll }

final class _TopicBookmarksAction {
  const _TopicBookmarksAction(this.kind, {this.bookmark, this.postNumber});
  final _TopicBookmarksActionKind kind;
  final Bookmark? bookmark;
  final int? postNumber;
}

class _TopicBookmarksSheet extends StatelessWidget {
  const _TopicBookmarksSheet({
    required this.session,
    required this.siteUrl,
    required this.topicId,
  });

  final BookmarkSession session;
  final String siteUrl;
  final int topicId;

  void _choose(BuildContext context, _TopicBookmarksAction action) {
    if (!_canAct(context, session)) return;
    DDialogClose.close<_TopicBookmarksAction>(context, action);
  }

  @override
  Widget build(
    BuildContext context,
  ) => ShellSelector<({TopicDetail? topic, String busyTargets})>(
    select: (shell) {
      if (!session.isCurrent) return (topic: null, busyTargets: '');
      final topic = shell.store.read<TopicDetail>(siteUrl, topicId);
      final busy = <String>[];
      if (topic != null) {
        if (shell.bookmarkWriteInFlight(
          siteUrl: siteUrl,
          topicId: topicId,
          targetType: BookmarkTargetType.topic,
          targetId: topicId,
        )) {
          busy.add('topic');
        }
        for (final bookmark in topic.postBookmarks) {
          final targetId = bookmark.bookmarkableId;
          if (targetId != null &&
              shell.bookmarkWriteInFlight(
                siteUrl: siteUrl,
                topicId: topicId,
                targetType: BookmarkTargetType.post,
                targetId: targetId,
              )) {
            busy.add('$targetId');
          }
        }
      }
      return (topic: topic, busyTargets: busy.join(','));
    },
    builder: (context, snapshot, _) {
      final topic = snapshot.topic;
      if (topic == null) {
        return Text(context.l10n.thisTopicIsNoLongerAvailable);
      }
      final siteContext = session.siteContext;
      final zoneName = TimezoneEnvironment.instance.readerTimezone(
        siteContext.timezone,
      );
      final topicBusy = snapshot.busyTargets.split(',').contains('topic');
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DItem(
            onPressed: topicBusy
                ? null
                : () => _choose(
                    context,
                    const _TopicBookmarksAction(
                      _TopicBookmarksActionKind.topic,
                    ),
                  ),
            enabled: !topicBusy,
            padding: EdgeInsets.zero,
            children: [
              DItemMedia(
                child: DIcon(
                  topic.topicBookmark == null
                      ? DIcons.farBookmark
                      : topic.topicBookmark!.reminderAt == null
                      ? DIcons.bookmark
                      : DIcons.discourseBookmarkClock,
                ),
              ),
              DItemContent(
                children: [
                  DItemTitle(
                    child: Text(
                      topic.topicBookmark == null
                          ? context.l10n.bookmarkTopic
                          : context.l10n.topicBookmark,
                    ),
                  ),
                  if (_bookmarkContext(context, topic.topicBookmark, zoneName)
                      case final subtitle?)
                    DItemDescription(child: subtitle),
                ],
              ),
            ],
          ),
          const DSeparator(),
          for (final bookmark in topic.postBookmarks)
            DItem(
              onPressed:
                  bookmark.postNumber == null ||
                      snapshot.busyTargets
                          .split(',')
                          .contains('${bookmark.bookmarkableId}')
                  ? null
                  : () => _choose(
                      context,
                      _TopicBookmarksAction(
                        _TopicBookmarksActionKind.jump,
                        postNumber: bookmark.postNumber,
                      ),
                    ),
              enabled: !snapshot.busyTargets
                  .split(',')
                  .contains('${bookmark.bookmarkableId}'),
              padding: EdgeInsets.zero,
              children: [
                DItemMedia(
                  child: DIcon(
                    bookmark.reminderAt == null
                        ? DIcons.bookmark
                        : DIcons.discourseBookmarkClock,
                  ),
                ),
                DItemContent(
                  children: [
                    DItemTitle(
                      child: Text(
                        context.l10n.postBookmarkui(
                          (bookmark.postNumber ?? '?').toString(),
                        ),
                      ),
                    ),
                    if (_bookmarkContext(context, bookmark, zoneName)
                        case final subtitle?)
                      DItemDescription(child: subtitle),
                  ],
                ),
                DItemActions(
                  children: [
                    Builder(
                      builder: (menuContext) {
                        void onSelect(_TopicBookmarksActionKind kind) =>
                            _choose(
                              context,
                              _TopicBookmarksAction(
                                kind,
                                bookmark: bookmark,
                                postNumber:
                                    kind == _TopicBookmarksActionKind.jump
                                    ? bookmark.postNumber
                                    : null,
                              ),
                            );
                        return Semantics(
                          container: true,
                          explicitChildNodes: true,
                          child: DDropdownMenu(
                            content: DDropdownMenuContent(
                              semanticLabel: context.l10n.postBookmarkActions,
                              width: 280,
                              children: [
                                if (bookmark.postNumber != null)
                                  DDropdownMenuItem(
                                    onPressed: () => onSelect(
                                      _TopicBookmarksActionKind.jump,
                                    ),
                                    child: Text(context.l10n.jump),
                                  ),
                                DDropdownMenuItem(
                                  onPressed: () =>
                                      onSelect(_TopicBookmarksActionKind.edit),
                                  child: Text(context.l10n.edit),
                                ),
                                DDropdownMenuItem(
                                  onPressed: () => onSelect(
                                    _TopicBookmarksActionKind.delete,
                                  ),
                                  variant: DDropdownMenuItemVariant.destructive,
                                  child: Text(context.l10n.delete),
                                ),
                              ],
                            ),
                            child: DDropdownMenuTrigger(
                              builder: (triggerContext, state) =>
                                  DButton.iconOnly(
                                    tooltip: context.l10n.postBookmarkActions,
                                    variant: DButtonVariant.ghost,
                                    icon: const DIcon(DIcons.ellipsis),
                                    focusNode: state.focusNode,
                                    hasPopup: true,
                                    expanded: state.open,
                                    onPressed:
                                        !snapshot.busyTargets
                                            .split(',')
                                            .contains(
                                              '${bookmark.bookmarkableId}',
                                            )
                                        ? state.toggle
                                        : null,
                                  ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          if (topic.bookmarks.length > 1) ...[
            const DSeparator(),
            DButton(
              label: Text(context.l10n.deleteAllBookmarksBookmarkui),
              onPressed: snapshot.busyTargets.isNotEmpty
                  ? null
                  : () => _choose(
                      context,
                      const _TopicBookmarksAction(
                        _TopicBookmarksActionKind.clearAll,
                      ),
                    ),
              icon: const DIcon(DIcons.trashCan),
              variant: DButtonVariant.destructive,
            ),
          ],
        ],
      );
    },
  );
}

Widget? _bookmarkContext(
  BuildContext context,
  Bookmark? bookmark,
  String zoneName,
) {
  if (bookmark == null) return null;
  final lines = <String>[
    if (bookmark.name case final name? when name.isNotEmpty) name,
    if (bookmark.reminderAt case final reminder?)
      context.l10n.reminder(
        formatBookmarkReminder(context, reminder, zoneName),
      ),
  ];
  if (lines.isEmpty) return null;
  return Text(lines.join('\n'), maxLines: 3, overflow: TextOverflow.ellipsis);
}

// Account ownership survives ordinary navigation within the shell, but a
// delayed dialog result must only act while its own route is on top.
bool _canAct(BuildContext context, BookmarkSession session) =>
    context.mounted &&
    session.isCurrent &&
    ModalRoute.of(context)?.isCurrent == true;

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await (context.isTouch
        ? showShellSheet<bool>(
            context: context,
            title: title,
            builder: (_) => DSheetDescription(child: Text(message)),
            footerBuilder: (context) => ShellSheetActions(
              children: [
                DButton(
                  label: Text(appL10n.cancel),
                  variant: DButtonVariant.outline,
                  onPressed: () => DDialogClose.close<bool>(context, false),
                ),
                DButton(
                  label: Text(action),
                  variant: DButtonVariant.destructive,
                  onPressed: () => DDialogClose.close<bool>(context, true),
                ),
              ],
            ),
          )
        : showDiscourseAlertDialog<bool>(
            context: context,
            title: Text(title),
            description: Text(message),
            cancelLabel: Text(appL10n.cancel),
            actionLabel: Text(action),
            cancelResult: false,
            actionResult: true,
            actionVariant: DButtonVariant.destructive,
          )) ??
    false;

Future<bool> _confirmBookmarkDeletion(
  BuildContext context,
  Bookmark bookmark, {
  bool confirmWithoutReminder = false,
}) => bookmark.reminderAt == null && !confirmWithoutReminder
    ? Future.value(true)
    : _confirm(
        context,
        title: appL10n.deleteBookmark,
        message: bookmark.reminderAt == null
            ? appL10n.bookmarkRemovalDescription
            : appL10n.thisAlsoRemovesItsScheduledReminder,
        action: appL10n.delete,
      );

class _BookmarkError extends StatelessWidget {
  const _BookmarkError(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => DAlert(
    variant: DAlertVariant.destructive,
    description: DAlertDescription(child: Text(message)),
  );
}

void _showWriteMessage(
  BuildContext context,
  BookmarkWriteResult result,
  String confirmation,
) => DToast.show(
  context,
  result.message ?? confirmation,
  id: context.isTouch && result.saved && result.message == null
      ? _bookmarkConfirmation
      : null,
  type: result.saved ? DToastType.success : DToastType.error,
);

String formatBookmarkReminder(
  BuildContext context,
  DateTime instant,
  String zoneName,
) {
  final environment = TimezoneEnvironment.instance;
  final wall = tzDate(instant, environment.location(zoneName)!);
  final localizations = MaterialLocalizations.of(context);
  return appL10n.at(
    localizations.formatMediumDate(wall),
    clockTimeLabel(context, wall),
  );
}

String _quickReminderHint(
  BuildContext context,
  DateTime now,
  DateTime instant,
  tz.Location location,
) {
  final wall = tzDate(instant, location);
  final time = clockTimeLabel(context, wall);
  if (DateUtils.isSameDay(tzDate(now, location), wall)) return time;
  final day = DateFormat.E(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(wall);
  return appL10n.at(day, time);
}

tz.TZDateTime tzDate(DateTime instant, tz.Location location) {
  // Kept at this seam so the UI never relies on the device-local DateTime zone.
  return tz.TZDateTime.from(instant, location);
}
