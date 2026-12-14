import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../app_shortcuts.dart';
import '../data/site_lifecycle.dart';
import '../foundation/count_label.dart';
import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../foundation/short_number.dart';
import '../models/discourse_instance.dart';
import '../models/topic.dart';
import '../models/topic_feed.dart';
import '../plugin_api/plugin_registry.dart';
import '../plugin_api/plugin_scope.dart';
import '../theme/discourse_typography.dart';
import '../utils/pagination.dart';
import 'avatar_image.dart';
import 'category_icon.dart';
import 'content_reading_lane.dart';
import 'keyboard_navigation.dart';
import 'list_boundary_shortcuts.dart';
import 'open_link.dart';
import 'platform.dart';
import 'relative_time.dart';
import 'search_words.dart';
import 'shell_controller.dart';
import 'shell_scope.dart';
import 'site_emoji_text.dart';
import 'site_url.dart';
import 'skeleton_fill.dart';
import 'topic_card_taxonomy_layout.dart';
import 'topic_list_cursor_coordinator.dart';
import 'topic_list_indicators.dart';
import 'topic_list_layout.dart';
import 'topic_pointer_predictor.dart';
import 'topic_prefetch_controller.dart';
import 'topic_text_measurements.dart';
import 'topic_title.dart';
import 'user_card_target.dart';

part 'conversation_topic_card.dart';
part 'topic_card_metadata.dart';
part 'topic_list_prefetch.dart';
part 'topic_row_content.dart';

typedef _TopicListIdentity = (
  String?,
  String?,
  String?,
  String,
  Object?,
  Object?,
);

typedef _TopicListExtents = ({
  TopicFeed feed,
  double width,
  TextScaler textScaler,
  ThemeData theme,
  List<double> extents,
});

Widget _restoringRow(BuildContext context) => DSkeletonRegion(
  semanticsLabel: appL10n.loadingTopics,
  color: skeletonFill(context),
  child: const _TopicListSkeletonRow(titleWidth: .72, metadataWidth: .64),
);

class TopicListView extends StatefulWidget {
  const TopicListView({super.key, required this.feed, this.inbox = false});

  final TopicFeed feed;
  final bool inbox;

  @override
  State<TopicListView> createState() => _TopicListViewState();
}

class _TopicListViewState extends State<TopicListView> {
  final _textMeasurements = TopicTextMeasurements();
  _TopicListExtents? _savedExtents;
  double? _extentWidth;
  PageStorageBucket? _pageStorage;
  late TextScaler _textScaler;
  late ThemeData _theme;

  late final _prefetch = _TopicListPrefetch(this);
  ValueListenable<TickerModeData>? _tickerMode;
  bool _touch = true;
  PaginationScrollController? _scroll;
  ListController? _list;
  _TopicListIdentity? _feedIdentity;
  List<int>? _indexedTopicIds;
  List<int>? _indexedTopicRows;
  Map<int, int> _topicSourceRows = const {};
  final ReadingFocusNode _keyboardFocus = ReadingFocusNode(
    debugLabel: 'Topic list cursor',
  );
  TopicListCursorCoordinator? _cursorOwner;
  ValueListenable<TopicListCursor?>? get _cursor => _cursorOwner?.cursor;
  Object? _loadMoreToken;
  Object? _rangeToken;
  int? _rangeFirst;
  int? _rangeLast;
  Object? _incomingRevealToken;
  final Object _viewportOwner = Object();
  VoidCallback? _releaseFeed;
  bool _restored = false;
  int? _readingTopicId;
  // The topic open beside this list. Its rows and separators follow it on
  // their own, so opening a topic does not rebuild the list.
  final _readingTopic = ValueNotifier<int?>(null);
  int _boundaryJumpRevision = 0;

  ShellController? _controller;
  ShellTabContext? _tab;
  StreamSubscription<int>? _topicListRevealSubscription;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_textMeasurements.clear);
  }

  @override
  void didUpdateWidget(TopicListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = _controller;
    final identity = _feedIdentity;
    final list = _list;
    final scroll = _scroll;
    if (controller != null &&
        identity != null &&
        _isCurrent(controller, identity)) {
      _cursorOwner!.updateFeed(widget.feed);
    }
    if (controller == null ||
        identity == null ||
        !_isCurrent(controller, identity) ||
        _incomingRevealToken != null ||
        list?.isAttached != true ||
        scroll?.hasClients != true) {
      return;
    }
    final previous = oldWidget.feed;
    final next = widget.feed;
    if (identical(previous.topicIds, next.topicIds) &&
        identical(previous.topicRows, next.topicRows)) {
      return;
    }
    final sourceRows = _sourceRowsFor(next);
    if (next.rowCount == 0) return;
    final range = list!.visibleRange;
    if (range == null) return;
    final visible = [
      for (
        var i = range.$1 ~/ 2;
        i <= range.$2 ~/ 2 && i < previous.rowCount;
        i++
      )
        if (previous.topicIdAt(i) case final id?
            when sourceRows.containsKey(id))
          (topicId: id, index: i),
    ];
    final selected = _tab!.readingTopicId;
    final anchor =
        visible.where((row) => row.topicId == selected).firstOrNull ??
        visible.firstOrNull;
    if (anchor == null) return;
    if (anchor.index == next.visibleRowForSource(sourceRows[anchor.topicId]!)) {
      return;
    }
    final anchorBox = _renderedRow(anchor.index);
    if (anchorBox == null) return;
    final top = anchorBox.localToGlobal(Offset.zero).dy;
    final readingTopicId = _tab!.readingTopicId;
    void restore({bool correct = true}) {
      if (!_isCurrent(controller, identity) ||
          !identical(widget.feed.topicIds, next.topicIds) ||
          !identical(widget.feed.topicRows, next.topicRows) ||
          _tab!.readingTopicId != readingTopicId ||
          !identical(_list, list) ||
          !list.isAttached ||
          !scroll!.hasClients) {
        return;
      }
      final current = widget.feed;
      final index = _visibleIndexFor(current, anchor.topicId);
      if (index < 0 || index >= current.rowCount) return;
      final box = _renderedRow(index);
      if (box == null) {
        list.jumpToItem(
          index: index * 2,
          scrollController: scroll,
          alignment: 0,
        );
      } else {
        final target = scroll.offset + box.localToGlobal(Offset.zero).dy - top;
        if (!target.isFinite) return;
        scroll.jumpTo(
          target.clamp(
            scroll.position.minScrollExtent,
            scroll.position.maxScrollExtent,
          ),
        );
      }
      if (correct) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => restore(correct: false),
        );
        WidgetsBinding.instance.scheduleFrame();
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => restore());
  }

  Map<int, int> _sourceRowsFor(TopicFeed feed) {
    if (!identical(_indexedTopicIds, feed.topicIds) ||
        !identical(_indexedTopicRows, feed.topicRows)) {
      final rows = <int, int>{};
      for (var index = 0; index < feed.topicIds.length; index++) {
        rows.putIfAbsent(
          feed.topicIds[index],
          () => feed.topicRows.isEmpty ? index : feed.topicRows[index],
        );
      }
      _indexedTopicIds = feed.topicIds;
      _indexedTopicRows = feed.topicRows;
      _topicSourceRows = rows;
    }
    return _topicSourceRows;
  }

  int _visibleIndexFor(TopicFeed feed, int topicId) {
    final source = _sourceRowsFor(feed)[topicId];
    return source == null ? -1 : feed.visibleRowForSource(source);
  }

  RenderBox? _renderedRow(int topicIndex) {
    RenderBox? result;
    void visit(RenderObject object) {
      if (result != null) return;
      if (object is RenderSliverMultiBoxAdaptor) {
        var child = object.firstChild;
        while (child != null) {
          if (object.indexOf(child) == topicIndex * 2 && child.hasSize) {
            result = child;
            return;
          }
          child = object.childAfter(child);
        }
        return;
      }
      object.visitChildren(visit);
    }

    final root = context.findRenderObject();
    if (root != null) visit(root);
    return result;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageStorage = PageStorage.maybeOf(context);
    _textScaler = MediaQuery.textScalerOf(context);
    _theme = Theme.of(context);

    _prefetch.geometryChanged();
    _touch = context.isTouch;
    _bindTickerMode();
  }

  @override
  void activate() {
    super.activate();
    _bindTickerMode();
  }

  void _bindTickerMode() {
    final mode = TickerMode.getValuesNotifier(context);
    if (!identical(mode, _tickerMode)) {
      _tickerMode?.removeListener(_tickerModeChanged);
      _tickerMode = mode..addListener(_tickerModeChanged);
    }
    _tickerModeChanged();
  }

  void _tickerModeChanged() {
    // Availability gates prefetching, not the rows' appearance. Do not rebuild
    // the whole list whenever its retained tab is hidden or shown.
    _prefetch.setEnabled(!_touch && _tickerMode!.value.enabled);
    if (!_tickerMode!.value.enabled) _cursorOwner?.cancelSelectionRestore();
  }

  void _revealCursor() {
    if (_cursor?.value == null) return;
    final controller = _controller!;
    final identity = _feedIdentity!;
    final cursor = _cursor!.value!;
    final topicId = _tab!.readingTopicId;
    void reveal({bool correct = true}) {
      if (!_isCurrent(controller, identity) ||
          _tab!.readingTopicId != topicId ||
          _cursor?.value != cursor ||
          !(_tickerMode?.value.enabled ?? true)) {
        return;
      }
      final index = widget.feed.indexOfTopic(cursor.topicId);
      if (index < 0) return;
      _jumpTo(index * 2);
      if (correct) {
        // Inbox rows have different heights. Correct once they are measured.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => reveal(correct: false),
        );
        WidgetsBinding.instance.scheduleFrame();
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => reveal());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _revealTopic(int topicId) {
    final controller = _controller;
    final identity = _feedIdentity;
    if (!widget.inbox ||
        controller == null ||
        identity == null ||
        _tab!.readingTopicId != topicId ||
        !_isCurrent(controller, identity)) {
      return;
    }
    _cursorOwner!.remember(topicId);
    _revealCursor();
  }

  void _syncControllers(_TopicListIdentity feedIdentity) {
    if (_feedIdentity == feedIdentity) return;

    _textMeasurements.clear();
    _prefetch.reset();
    _disposeControllers();
    _releaseFeed?.call();
    _releaseFeed = feedIdentity.$1 == null
        ? null
        : _controller!.topicFeeds.retainFeed(
            feedIdentity.$1!,
            feedIdentity.$4,
            owner: _viewportOwner,
          );
    _feedIdentity = feedIdentity;
    _extentWidth = null;
    _savedExtents =
        PageStorage.maybeOf(context)?.readState(
              context,
              identifier: ('topic-list-extents', feedIdentity),
            )
            as _TopicListExtents?;
    _loadMoreToken = null;
    _rangeToken = null;
    _rangeFirst = null;
    _rangeLast = null;
    _incomingRevealToken = null;
    _restored = false;
    _readingTopicId = null;
    _scroll = PaginationScrollController();
    _list = ListController();
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: ('topic-list-keyboard', feedIdentity));
    _cursorOwner = TopicListCursorCoordinator(
      tab: _tab!,
      feed: widget.feed,
      savedCursor: saved is TopicListCursor ? saved : null,
      keyboardAvailable: () => mounted && navigationShortcutsAllowed(context),
      afterFrame: (callback) {
        WidgetsBinding.instance.addPostFrameCallback((_) => callback());
        WidgetsBinding.instance.scheduleFrame();
      },
      onCursorChanged: (cursor) => PageStorage.maybeOf(context)?.writeState(
        context,
        cursor,
        identifier: ('topic-list-keyboard', feedIdentity),
      ),
      onKeyboardSelection: (topic) {
        _keyboardFocus.requestFocus();
        if (topic != null) _prefetch.keyboard(topic);
      },
      revealRow: (row) => _jumpTo(row * 2),
      openTopic: (topic) => _openRow(topic, keyboard: true),
    );
  }

  void _restore(
    ShellController controller,
    String destination,
    _TopicListIdentity feedIdentity,
  ) {
    if (_restored) return;
    _restored = true;

    final row = controller.feedScrollRow(destination, tabId: feedIdentity.$3);
    if (row <= 0) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(controller, feedIdentity)) return;
      // PageStorage restores the exact in-session offset before the first paint.
      // Keep the persisted row as the fallback for a fresh page session.
      if (_scroll?.hasClients == true && _scroll!.offset > 0) return;
      _jumpTo(row);
      // The first jump was measured against estimated heights for rows that
      // had never been built. Now that the real ones are laid out, land on the
      // same row again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_isCurrent(controller, feedIdentity)) return;
        _jumpTo(row);
      });
    });
  }

  void _jumpTo(int row) {
    final list = _list;
    final scroll = _scroll;
    if (list == null || scroll == null) return;
    if (!list.isAttached || !scroll.hasClients) return;

    // The remembered row may belong to pages that have not been loaded yet,
    // or to a loading/error footer that is no longer present. Bound it by
    // both the extent table and the real topic rows in this frame.
    final renderedItemCount = list.numberOfItems;
    if (renderedItemCount == 0 || widget.feed.rowCount == 0) return;
    // The separated list gives the controller interleaved topic/separator
    // indices, so topic N is extent index N * 2.
    final lastTopicIndex = (widget.feed.rowCount - 1) * 2;
    final lastRenderedTopicIndex = lastTopicIndex < renderedItemCount
        ? lastTopicIndex
        : renderedItemCount - 1;
    final target = row.clamp(0, lastRenderedTopicIndex);

    list.jumpToItem(index: target, scrollController: scroll, alignment: 0);
  }

  void _jumpToBoundary({required bool end}) {
    final revision = ++_boundaryJumpRevision;
    final list = _list;
    final scroll = _scroll;
    if (list == null || scroll == null || !scroll.hasClients) return;

    if (!end || !list.isAttached || list.numberOfItems == 0) {
      scroll.jumpTo(
        end ? scroll.position.maxScrollExtent : scroll.position.minScrollExtent,
      );
      return;
    }

    // SuperListView estimates unbuilt variable-height rows. Address the
    // terminal row first so it is measured, then correct to maxScrollExtent
    // after layout so trailing list padding is included too.
    final target = list.numberOfItems - 1;
    bool isCurrent() {
      if (!mounted || !identical(_list, list) || !identical(_scroll, scroll)) {
        return false;
      }
      return revision == _boundaryJumpRevision &&
          list.isAttached &&
          scroll.hasClients;
    }

    void correctToEnd({bool repeat = true}) {
      if (!isCurrent()) return;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      if (!repeat) return;

      WidgetsBinding.instance.addPostFrameCallback(
        (_) => correctToEnd(repeat: false),
      );
      WidgetsBinding.instance.scheduleFrame();
    }

    list.jumpToItem(index: target, scrollController: scroll, alignment: 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => correctToEnd());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _disposeControllers() {
    _indexedTopicIds = null;
    _indexedTopicRows = null;
    _topicSourceRows = const {};
    // The outgoing controllers are still attached to the scrollable being
    // replaced this frame; disposing them before that detach happens would
    // leave the scrollable holding a dead position.
    final scroll = _scroll;
    final list = _list;
    final cursor = _cursorOwner;
    cursor?.retire();
    if (scroll == null && list == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      scroll?.dispose();
      list?.dispose();
      cursor?.dispose();
    });
  }

  // Pixel offsets depend on the sliver measurements that produced them.
  void _saveExtents() {
    final list = _list;
    final identity = _feedIdentity;
    final width = _extentWidth;
    if (identity != null && width != null && list?.isAttached == true) {
      _pageStorage?.writeState(
        context,
        (
          feed: widget.feed,
          width: width,
          textScaler: _textScaler,
          theme: _theme,
          extents: [
            for (var index = 0; index < list!.numberOfItems; index++)
              list.extentForIndex(index).$1,
          ],
        ),
        identifier: ('topic-list-extents', identity),
      );
    }
  }

  @override
  void deactivate() {
    _saveExtents();
    _prefetch.setEnabled(false);
    _cursorOwner?.cancelSelectionRestore();
    super.deactivate();
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(
      _textMeasurements.clear,
    );
    _textMeasurements.clear();
    _tickerMode?.removeListener(_tickerModeChanged);
    unawaited(_topicListRevealSubscription?.cancel());
    // Rows are handed to the shell as they change, but the latest may still
    // be waiting out its debounce window. The torn-down list cannot move it
    // any more, so it is written now.
    _controller?.flushAnchorPersist();
    _releaseFeed?.call();
    _readingTopic.dispose();
    _disposeControllers();
    _prefetch.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  Future<void> _showIncoming(
    ShellController controller,
    String destination,
    _TopicListIdentity feedIdentity,
  ) async {
    final token = Object();
    _incomingRevealToken = token;
    await controller.showIncoming(destination);
    if (!_isCurrent(controller, feedIdentity) ||
        !identical(_incomingRevealToken, token)) {
      return;
    }

    // The rows only exist after the frame that draws them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(controller, feedIdentity) ||
          !identical(_incomingRevealToken, token)) {
        return;
      }
      final scroll = _scroll;
      if (scroll != null && scroll.hasClients) scroll.jumpTo(0);
      _incomingRevealToken = null;
    });
  }

  void _scheduleLoadMore(
    ShellController controller,
    String destination,
    _TopicListIdentity feedIdentity,
    TopicFeed feed,
  ) {
    final paging = ScrollPagingGate(
      hasMore: feed.hasMore,
      busy: feed.loading || feed.loadingMore || _loadMoreToken != null,
      lastPageFailed: feed.error != null,
    );
    if (!paging.admits) return;

    final token = Object();
    _loadMoreToken = token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_loadMoreToken, token)) _loadMoreToken = null;
      if (!_isCurrent(controller, feedIdentity)) return;
      if (!identical(widget.feed, feed)) return;
      unawaited(_tab!.loadMoreFeed(destination));
    });
  }

  void _publishViewport({
    bool retry = false,
    int? firstBuiltRow,
    int? lastBuiltRow,
  }) {
    final identity = _feedIdentity;
    final controller = _controller;
    final range = _list?.isAttached == true ? _list!.visibleRange : null;
    if (identity == null ||
        controller == null ||
        identity.$1 == null ||
        range == null ||
        !_isCurrent(controller, identity) ||
        widget.feed.rowCount == 0) {
      return;
    }
    final feed = widget.feed;
    controller.topicFeeds.restoreViewport(
      instance: controller.currentInstance!,
      destinationId: identity.$4,
      retry: retry,
      firstBuiltRow: firstBuiltRow == null
          ? null
          : feed.sourceRowFor(firstBuiltRow),
      lastBuiltRow: lastBuiltRow == null
          ? null
          : feed.sourceRowFor(lastBuiltRow),
      owner: _viewportOwner,
      firstRow: feed.sourceRowFor(range.$1 ~/ 2),
      lastRow: feed.sourceRowFor((range.$2 ~/ 2).clamp(0, feed.rowCount - 1)),
    );
  }

  void _scheduleRange(int index, {bool retry = false}) {
    if (widget.feed.loading || widget.feed.error != null && !retry) return;
    _rangeFirst = _rangeFirst == null || index < _rangeFirst!
        ? index
        : _rangeFirst;
    _rangeLast = _rangeLast == null || index > _rangeLast! ? index : _rangeLast;
    if (_rangeToken != null) return;
    final token = Object();
    final identity = _feedIdentity!;
    _rangeToken = token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_rangeToken, token)) return;
      _rangeToken = null;
      final first = _rangeFirst;
      final last = _rangeLast;
      _rangeFirst = null;
      _rangeLast = null;
      final controller = _controller;
      if (controller == null || !_isCurrent(controller, identity)) return;
      _publishViewport(retry: retry, firstBuiltRow: first, lastBuiltRow: last);
    });
  }

  bool _isCurrent(
    ShellController controller,
    _TopicListIdentity feedIdentity,
  ) =>
      mounted &&
      _feedIdentity == feedIdentity &&
      identical(controller, _controller) &&
      _tab?.isCurrent == true &&
      _currentFeedIdentity(controller, _tab!) == feedIdentity;

  static _TopicListIdentity _currentFeedIdentity(
    ShellController controller,
    ShellTabContext tab,
  ) {
    final siteUrl = controller.currentInstance?.url;
    final destination = tab.currentFeedId ?? 'latest';
    return (
      siteUrl,
      controller.currentAccountIdentity,
      tab.tabId,
      destination,
      controller.lifecycle.capture(siteUrl ?? '').session,
      controller.topicListScrollReset(tab, destination),
    );
  }

  bool _moveSelection(int direction) => _cursorOwner!.move(
    direction,
    firstVisibleRow: (_list?.visibleRange?.$1 ?? 0) ~/ 2,
  );

  void _openRow(Topic topic, {bool keyboard = false}) {
    _cursorOwner!.opened(topic.id, keyboard: keyboard);
    if (keyboard && _tab!.readingTopicId == topic.id) return;
    handleTabOpenResult(
      context,
      widget.inbox
          ? _tab!.openTopicFromList(topic, revealInList: keyboard)
          : _tab!.openTopicFromList(topic),
    );
    // Navigation adopts the request before loss of keyboard focus releases it.
    if (keyboard) FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return ForumTabSelector<_TopicListSnapshot>(
      select: _topicListSnapshot,
      builder: (context, state, _) => _build(context, state),
    );
  }

  Widget _build(BuildContext context, _TopicListSnapshot state) {
    final controller = ShellScope.read(context);
    _tab = ShellScope.tabOf(context);
    if (!identical(_controller, controller)) {
      _prefetch.reset();
      _releaseFeed?.call();
      _releaseFeed = null;
      _feedIdentity = null;
      _cursorOwner?.retire();
      // A replaced shell keeps its own pending anchor window; this list no
      // longer feeds it, so the window is written rather than left behind.
      _controller?.flushAnchorPersist();
      unawaited(_topicListRevealSubscription?.cancel());
      _topicListRevealSubscription = controller.topicListRevealRequests.listen(
        _revealTopic,
      );
    }
    _controller = controller;
    final destination = state.destination;
    final feedIdentity = state.feedIdentity;

    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DPullToRefresh(
                key: ValueKey(('topic-list-refresh', controller, feedIdentity)),
                onRefresh: () async {
                  if (!identical(_controller, controller) ||
                      !_isCurrent(controller, feedIdentity)) {
                    return;
                  }
                  await _tab!.loadFeed(destination, force: true);
                },
                child: _body(controller, destination, feedIdentity),
              ),
              // A live arrival changes only this count. Selecting it alongside
              // the list would hand the sliver a new delegate per message.
              ForumTabSelector<int>(
                select: (shell, _) => shell.incomingCount(destination),
                // Arrivals have no list to join before its first page.
                builder: (context, incoming, _) =>
                    incoming > 0 &&
                        !widget.feed.loadingIncoming &&
                        !(widget.feed.loading && widget.feed.rowCount == 0)
                    ? Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: _IncomingBanner(
                          count: incoming,
                          newTopicsOnly: state.newTopicsOnly,
                          onTap: () => _showIncoming(
                            controller,
                            destination,
                            feedIdentity,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _body(
    ShellController controller,
    String destination,
    _TopicListIdentity feedIdentity,
  ) {
    final feed = widget.feed;
    _syncControllers(feedIdentity);

    if (feed.loading && feed.rowCount == 0) {
      return _loadingSkeleton(destination);
    }
    if (feed.error case final error? when feed.rowCount == 0) {
      return _Message(
        icon: DIcons.triangleExclamation,
        text: error,
        actionLabel: appL10n.retry,
        onAction: () => unawaited(
          feed.pageError
              ? _tab!.loadMoreFeed(destination)
              : _tab!.loadFeed(destination),
        ),
      );
    }
    if (feed.error case final error?
        when !feed.pageError &&
            !feed.topicIds.any(
              (id) =>
                  feedIdentity.$1 != null &&
                  controller.store.containsRecord<Topic>(feedIdentity.$1!, id),
            )) {
      return ContentReadingLaneBox(
        widthLimit: topicListContentWidth,
        padding: const EdgeInsets.all(16),
        child: _FeedErrorBanner(
          key: const ValueKey('topic-feed-refresh-error'),
          message: error,
          onRetry: () => unawaited(_tab!.loadFeed(destination)),
        ),
      );
    }
    if (feed.isEmpty && feed.hasMore) {
      _scheduleLoadMore(controller, destination, feedIdentity, feed);
      // A filtered page can be empty while later pages still contain replies.
      return _loadingSkeleton(destination);
    }
    if (feed.isEmpty) {
      return _Message(
        icon: DIcons.inbox,
        text: _tab!.topicListContent?.topicListSearch.isNotEmpty == true
            ? appL10n.noTopicsFoundTryAnotherSearchOrChangeTheFilters
            : _tab!.currentFeedIsUnread
            ? appL10n.youReAllCaughtUp
            : appL10n.nothingHereYet,
      );
    }

    _restore(controller, destination, feedIdentity);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _feedIdentity == feedIdentity) _publishViewport();
    });

    final hiddenCategoryId = _tab!.topicListContent?.categoryId;
    _followReadingTopic(controller, _tab!.readingTopicId);
    final rowSelection = Listenable.merge([_cursor, _readingTopic]);

    final sourceRows = _sourceRowsFor(feed);
    final content = Column(
      children: [
        if (feed.error case final error? when !feed.pageError)
          _FeedErrorBanner(
            key: const ValueKey('topic-feed-refresh-error'),
            message: error,
            onRetry: () => unawaited(_tab!.loadFeed(destination)),
          ),
        Expanded(
          child: ContentReadingLane(
            widthLimit: topicListContentWidth,
            basePadding: EdgeInsets.zero,
            builder: (context, lane) => NotificationListener<ScrollNotification>(
              // Fetching on a scroll notification rather than from
              // itemBuilder keeps the request off the hot path of building
              // rows. Both paths coalesce through a post-frame callback
              // because a viewport can emit a scroll notification while
              // applying new content dimensions during layout.
              onNotification: (notification) {
                if (notification.depth != 0) return false;
                _prefetch.scroll(notification);
                _publishViewport();

                // Opening a topic tears this list down, so the position has
                // to be handed to the controller as it changes rather than
                // on dispose.
                if (_isCurrent(controller, feedIdentity) &&
                    _list?.isAttached == true) {
                  if (_list!.visibleRange case final range?) {
                    controller.saveFeedScrollRow(
                      destination,
                      range.$1,
                      tabId: feedIdentity.$3,
                    );
                  }
                }
                if (notification.metrics.extentAfter <
                    paginationPrefetchDistance(
                      notification.metrics,
                      velocity: _scroll?.velocity ?? 0,
                    )) {
                  _scheduleLoadMore(
                    controller,
                    destination,
                    feedIdentity,
                    feed,
                  );
                }

                return false;
              },
              // SuperListView preserves measured heights for variably sized
              // rows.
              child: ReadingShortcuts(
                commands: {
                  ReadingCommand.nextTopic: () => _moveSelection(1),
                  ReadingCommand.previousTopic: () => _moveSelection(-1),
                  // Unshifted J/K fall back to the list only while no reader
                  // owns keyboard input. A reader beside the list belongs to
                  // the focused tab, not to this list's tab.
                  ReadingCommand.nextPost: () =>
                      controller.currentContent?.isTopic != true &&
                      _moveSelection(1),
                  ReadingCommand.previousPost: () =>
                      controller.currentContent?.isTopic != true &&
                      _moveSelection(-1),
                  ReadingCommand.openTopic: _cursorOwner!.openSelection,
                },
                child: ListBoundaryShortcuts(
                  key: ValueKey(('topic-list-boundary', feedIdentity)),
                  debugLabel: 'topic list',
                  initiallyActive: _tab!.currentContent?.isTopic != true,
                  scrollController: _scroll!,
                  focusNode: _keyboardFocus,
                  onStart: () => _jumpToBoundary(end: false),
                  onEnd: () => _jumpToBoundary(end: true),
                  child: DPageScrollInsets(
                    builder: (context, insets) => SuperListView.separated(
                      // Switching destinations swaps the controller, so the
                      // scrollable has to be a new one rather than re-attached
                      // to a different controller.
                      key: PageStorageKey(feedIdentity),
                      physics: const AlwaysScrollableScrollPhysics(),
                      controller: _scroll,
                      listController: _list,
                      // During a fast fling, build the visible rows first. The
                      // sliver fills its cache once scrolling slows down.
                      delayPopulatingCacheArea: true,
                      extentEstimation: _estimateExtent,
                      padding: lane.padding.add(insets),
                      itemCount:
                          feed.rowCount +
                          (feed.loadingMore || feed.pageError ? 1 : 0),
                      findChildIndexCallback: (key) {
                        if (key is! ValueKey<int>) return null;
                        final source = sourceRows[key.value];
                        // The separated delegate addresses topics and gaps.
                        return source == null
                            ? null
                            : feed.visibleRowForSource(source) * 2;
                      },
                      separatorBuilder: (context, index) => ListenableBuilder(
                        listenable: rowSelection,
                        builder: (context, _) {
                          final cursor = _cursor!.value;
                          final readingTopicId = _readingTopic.value;
                          final current = feed.topicIdAt(index);
                          final next = feed.topicIdAt(index + 1);
                          final keyboardId =
                              cursor != null &&
                                  (cursor.keyboard ||
                                      readingTopicId == cursor.topicId)
                              ? cursor.topicId
                              : null;
                          final selectedId = widget.inbox
                              ? readingTopicId
                              : null;
                          return _StoredTopicListSeparator(
                            siteUrl: feedIdentity.$1,
                            topicId: current,
                            nextTopicId: next,
                            besideSelection:
                                current == keyboardId ||
                                next != null && next == keyboardId ||
                                current == selectedId ||
                                next != null && next == selectedId,
                          );
                        },
                      ),
                      itemBuilder: (context, index) {
                        if (index >= feed.rowCount) {
                          if (feed.loadingMore) {
                            return const _LoadingMoreRow();
                          }
                          return _LoadMoreErrorRow(
                            message: feed.error!,
                            onRetry: () =>
                                unawaited(_tab!.loadMoreFeed(destination)),
                          );
                        }

                        if (index == feed.rowCount - 1 && feed.hasMore) {
                          _scheduleLoadMore(
                            controller,
                            destination,
                            feedIdentity,
                            feed,
                          );
                        }

                        final topicId = feed.topicIdAt(index);
                        final unbacked =
                            topicId == null ||
                            feedIdentity.$1 != null &&
                                !controller.store.containsRecord<Topic>(
                                  feedIdentity.$1!,
                                  topicId,
                                );
                        if (unbacked) {
                          _scheduleRange(index);
                          return KeyedSubtree(
                            key: ValueKey(('topic-list-gap', index)),
                            child: feed.error != null
                                ? _LoadMoreErrorRow(
                                    message: feed.error!,
                                    onRetry: () => feed.pageError
                                        ? _scheduleRange(index, retry: true)
                                        : unawaited(
                                            _tab!.loadFeed(destination),
                                          ),
                                  )
                                : _restoringRow(context),
                          );
                        }
                        return ListenableBuilder(
                          key: ValueKey(topicId),
                          listenable: rowSelection,
                          builder: (context, child) {
                            final cursor = _cursor!.value;
                            return KeyboardSelection.scope(
                              key: ValueKey('topic-list-keyboard-$topicId'),
                              selected:
                                  cursor?.topicId == topicId &&
                                  (cursor!.keyboard ||
                                      _readingTopic.value == topicId),
                              child: child!,
                            );
                          },
                          child: _TopicRow(
                            topicId: topicId,
                            previousTopicId: index > 0
                                ? feed.topicIdAt(index - 1)
                                : null,
                            nextTopicId: feed.topicIdAt(index + 1),
                            hasRowAbove: index > 0,
                            hasRowBelow: index < feed.rowCount - 1,
                            compact: lane.width < 600,
                            inbox: widget.inbox,
                            onOpen: _openRow,
                            hiddenCategoryId: hiddenCategoryId,
                            cursor: _cursor,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return DScrollChromePagination(
      hasMore: feed.hasMore,
      loading: feed.loadingMore,
      child: ForumTabSelector<int?>(
        select: (_, tab) => tab.readingTopicId,
        builder: (context, readingTopicId, child) {
          _followReadingTopic(controller, readingTopicId);
          return child!;
        },
        child: content,
      ),
    );
  }

  void _followReadingTopic(ShellController controller, int? tabTopicId) {
    final readingTopicId = widget.inbox ? tabTopicId : null;
    if (_readingTopicId != readingTopicId) {
      _readingTopicId = readingTopicId;
      if (readingTopicId == null) {
        if (context.isTouch && !controller.mobileNavigationEnabled) {
          _revealCursor();
        }
      } else if (widget.feed.topicIds.contains(readingTopicId)) {
        _cursorOwner!.remember(readingTopicId);
      }
    }
    _readingTopic.value = readingTopicId;
  }

  Widget _loadingSkeleton(String destination) => ContentReadingLaneBox(
    widthLimit: topicListContentWidth,
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TopicListLoadingSkeleton(
      key: const ValueKey('topic-list-loading-skeleton'),
      destination: destination,
    ),
  );

  // Separators occupy half of the sliver indices. Estimating them at the
  // library's default 100px forces large corrections as they are measured.
  double _estimateExtent(int? index, double crossAxisExtent) {
    if (index == null) return 0;
    _extentWidth = crossAxisExtent;
    final saved = _savedExtents;
    if (saved != null &&
        identical(saved.feed, widget.feed) &&
        saved.width == crossAxisExtent &&
        saved.textScaler == _textScaler &&
        saved.theme == _theme &&
        index < saved.extents.length) {
      return saved.extents[index];
    }
    // Most rows include an excerpt and metadata. The minimum is a lower
    // bound for sparse cards, not a useful estimate for those richer rows.
    return index.isOdd ? 1 : 110;
  }
}

/// Native topic rows filling the visible viewport while a feed loads.
class TopicListLoadingSkeleton extends StatelessWidget {
  const TopicListLoadingSkeleton({super.key, required this.destination});

  static const _patternLength = 5;

  final String destination;

  String get _semanticsLabel {
    if (destination == 'messages' ||
        destination.startsWith('messages-group-')) {
      return appL10n.loadingMessages;
    }
    return destination == 'filter'
        ? appL10n.loadingFilteredTopics
        : appL10n.loadingTopics;
  }

  @override
  Widget build(BuildContext context) {
    return DSkeletonRegion(
      expand: true,
      semanticsLabel: _semanticsLabel,
      color: skeletonFill(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final visibleRowCount = constraints.hasBoundedHeight
              ? (constraints.maxHeight / TopicListRow.minimumHeight).ceil()
              : _patternLength;
          final rowCount = visibleRowCount < 1 ? 1 : visibleRowCount;

          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: Column(
                key: const ValueKey('topic-list-loading-skeleton-content'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < rowCount; index++) ...[
                    if (index > 0) const SizedBox(height: 1),
                    _rowAt(index),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _rowAt(int index) => switch (index % _patternLength) {
    0 => const _TopicListSkeletonRow(titleWidth: 0.72, metadataWidth: 0.64),
    1 => const _TopicListSkeletonRow(titleWidth: 0.88, metadataWidth: 0.52),
    2 => const _TopicListSkeletonRow(titleWidth: 0.56, metadataWidth: 0.72),
    3 => const _TopicListSkeletonRow(titleWidth: 0.82, metadataWidth: 0.48),
    _ => const Opacity(
      opacity: 0.72,
      child: _TopicListSkeletonRow(titleWidth: 0.66, metadataWidth: 0.58),
    ),
  };
}

class _TopicListSkeletonRow extends StatelessWidget {
  const _TopicListSkeletonRow({
    required this.titleWidth,
    required this.metadataWidth,
  });

  final double titleWidth;
  final double metadataWidth;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: DItem(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          DItemContent(
            spacing: 7,
            alignment: CrossAxisAlignment.stretch,
            children: [
              _SkeletonLine(widthFactor: titleWidth, height: 14),
              const _SkeletonLine(widthFactor: .94, height: 12),
              Row(
                spacing: 14,
                children: [
                  const DAvatarGroup(
                    overlap: 7,
                    ringWidth: 1.5,
                    children: [
                      DAvatar(
                        dimension: 20,
                        border: false,
                        decorative: true,
                        child: DSkeleton(width: 20, height: 20),
                      ),
                      DAvatar(
                        dimension: 20,
                        border: false,
                        decorative: true,
                        child: DSkeleton(width: 20, height: 20),
                      ),
                      DAvatar(
                        dimension: 20,
                        border: false,
                        decorative: true,
                        child: DSkeleton(width: 20, height: 20),
                      ),
                    ],
                  ),
                  Expanded(
                    child: _SkeletonLine(
                      widthFactor: metadataWidth,
                      height: 12,
                    ),
                  ),
                  const DSkeleton(width: 22, height: 12),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkeletonLine extends StatelessWidget {
  const _SkeletonLine({required this.widthFactor, required this.height});

  final double widthFactor;
  final double height;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: FractionallySizedBox(
      widthFactor: widthFactor,
      child: DSkeleton(height: height),
    ),
  );
}

class _IncomingBanner extends StatelessWidget {
  const _IncomingBanner({
    required this.count,
    required this.newTopicsOnly,
    required this.onTap,
  });

  final int count;

  /// Core words New's banner `topic_count_new`, and Latest's, Unseen's and a
  /// category or tag list's `topic_count_latest` or `topic_count_unseen`.
  final bool newTopicsOnly;
  final VoidCallback onTap;

  String get _label {
    final noun = newTopicsOnly
        ? appL10n.newTopicTopiclistview
        : appL10n.newOrUpdatedTopic;
    return appL10n.see(count, (noun).toString());
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      _label,
      softWrap: true,
      maxLines: 4,
      textAlign: TextAlign.center,
    );

    return ContentReadingLaneBox(
      widthLimit: topicListContentWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Align(
          alignment: Alignment.center,
          child: Semantics(
            liveRegion: true,
            child: DButton(
              key: const ValueKey('incoming-topics-button'),
              variant: DButtonVariant.primary,
              size: DButtonSize.small,
              icon: const DIcon(DIcons.arrowUp),
              label: label,
              onPressed: onTap,
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingMoreRow extends StatelessWidget {
  const _LoadingMoreRow();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _LoadMoreErrorRow extends StatelessWidget {
  const _LoadMoreErrorRow({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('topic-feed-load-more-error'),
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
    child: _FeedErrorBanner(message: message, onRetry: onRetry),
  );
}

class _FeedErrorBanner extends StatelessWidget {
  const _FeedErrorBanner({
    super.key,
    required this.message,
    required this.onRetry,
  });
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => DAlert(
    variant: DAlertVariant.destructive,
    icon: const DIcon(DIcons.triangleExclamation),
    description: DAlertDescription(child: Text(message)),
    action: DAlertAction(
      child: DButton(
        key: const ValueKey('topic-feed-error-retry'),
        label: Text(context.l10n.retry),
        onPressed: onRetry,
        variant: DButtonVariant.link,
      ),
    ),
  );
}

class _TopicRow extends StatefulWidget {
  const _TopicRow({
    required this.topicId,
    required this.previousTopicId,
    required this.nextTopicId,
    required this.hasRowAbove,
    required this.hasRowBelow,
    required this.compact,
    required this.hiddenCategoryId,
    required this.onOpen,
    required this.cursor,
    this.inbox = false,
  });

  final int topicId;
  final int? previousTopicId;
  final int? nextTopicId;
  final bool hasRowAbove;
  final bool hasRowBelow;
  final bool compact;
  final int? hiddenCategoryId;
  final bool inbox;
  final ValueChanged<Topic> onOpen;

  /// The list's keyboard cursor, handed down rather than found by walking
  /// up from every row as it builds.
  final ValueListenable<TopicListCursor?>? cursor;

  @override
  State<_TopicRow> createState() => _TopicRowState();
}

class _TopicRowState extends State<_TopicRow> {
  Widget? _content;

  @override
  void didUpdateWidget(_TopicRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topicId != widget.topicId ||
        oldWidget.previousTopicId != widget.previousTopicId ||
        oldWidget.nextTopicId != widget.nextTopicId ||
        oldWidget.hasRowAbove != widget.hasRowAbove ||
        oldWidget.hasRowBelow != widget.hasRowBelow ||
        oldWidget.compact != widget.compact ||
        oldWidget.hiddenCategoryId != widget.hiddenCategoryId ||
        oldWidget.onOpen != widget.onOpen ||
        oldWidget.cursor != widget.cursor ||
        oldWidget.inbox != widget.inbox) {
      _content = null;
    }
  }

  // Pagination rebuilds the sliver delegate. Keep the mounted row's selectors
  // and content stable; topic, category, selection and inherited dependencies
  // still update independently. The cache dies when the row leaves the sliver.
  @override
  Widget build(BuildContext context) => _content ??= _buildContent();

  Widget _buildContent() {
    return ForumTabSelector<
      ({
        String? siteUrl,
        bool selected,
        bool previousSelected,
        bool nextSelected,
      })
    >(
      select: (controller, tab) => (
        siteUrl: controller.currentInstance?.url,
        selected: widget.inbox && tab.readingTopicId == widget.topicId,
        previousSelected:
            widget.inbox &&
            widget.previousTopicId != null &&
            tab.readingTopicId == widget.previousTopicId,
        nextSelected:
            widget.inbox &&
            widget.nextTopicId != null &&
            tab.readingTopicId == widget.nextTopicId,
      ),
      builder: (context, state, _) {
        final siteUrl = state.siteUrl;
        if (siteUrl == null) return const SizedBox.shrink();
        final controller = ShellScope.read(context);
        final nextTopic = widget.nextTopicId == null
            ? null
            : controller.topicRef(siteUrl, widget.nextTopicId!);
        final cursor = widget.cursor;

        return ValueListenableBuilder<Topic?>(
          valueListenable: controller.topicRef(siteUrl, widget.topicId),
          builder: (context, topic, _) {
            if (topic == null) return _restoringRow(context);
            Widget content(BuildContext context, Widget? _) {
              final position = cursor?.value;
              final keyboardId = position != null && position.keyboard
                  ? position.topicId
                  : null;
              return ShellSelector<_TopicCategoryPresentation>(
                select: (controller) => _topicCategoryPresentation(
                  controller,
                  topic.categoryId,
                  siteUrl,
                  hiddenCategoryId: widget.hiddenCategoryId,
                ),
                builder: (context, categoryPresentation, _) => _TopicRowBody(
                  topic: topic,
                  compact: widget.compact,
                  category: categoryPresentation.category,
                  categoryAncestors: categoryPresentation.ancestors,
                  showCategoryBreadcrumb: true,
                  categoryPending: categoryPresentation.pending,
                  siteUrl: siteUrl,
                  selected: state.selected,
                  closedRuleAbove:
                      widget.hasRowAbove &&
                      !state.previousSelected &&
                      (keyboardId == null ||
                          widget.previousTopicId != keyboardId),
                  closedRuleBelow:
                      widget.hasRowBelow &&
                      !state.nextSelected &&
                      (keyboardId == null ||
                          widget.nextTopicId != keyboardId) &&
                      nextTopic?.value?.closed != true,
                  onTap: () => widget.onOpen(topic),
                ),
              );
            }

            return topic.closed
                ? ListenableBuilder(
                    listenable: Listenable.merge([?nextTopic, ?cursor]),
                    builder: content,
                  )
                : content(context, null);
          },
        );
      },
    );
  }
}

class _StoredTopicListSeparator extends StatelessWidget {
  const _StoredTopicListSeparator({
    required this.siteUrl,
    required this.topicId,
    required this.nextTopicId,
    required this.besideSelection,
  });
  final String? siteUrl;
  final int? topicId;
  final int? nextTopicId;
  final bool besideSelection;

  @override
  Widget build(BuildContext context) {
    final controller = ShellScope.read(context);
    final site = siteUrl;
    if (site == null) {
      return TopicListSeparator._line(context, besideSelection, null, null);
    }
    final current = topicId == null
        ? null
        : controller.topicRef(site, topicId!);
    final next = nextTopicId == null
        ? null
        : controller.topicRef(site, nextTopicId!);
    return ListenableBuilder(
      listenable: Listenable.merge([?current, ?next]),
      builder: (context, _) => TopicListSeparator._line(
        context,
        besideSelection,
        current?.value,
        next?.value,
      ),
    );
  }
}

/// Inset row dividers keep their height beside a selection. Closed rows own
/// the shared rule instead; no extra gap interrupts their hatch.
class TopicListSeparator extends StatelessWidget {
  const TopicListSeparator({
    super.key,
    this.besideSelection = false,
    this.topic,
    this.nextTopic,
    this.siteUrl,
  });

  final bool besideSelection;
  final Topic? topic;
  final Topic? nextTopic;
  final String? siteUrl;

  static Widget _line(
    BuildContext context,
    bool besideSelection,
    Topic? current,
    Topic? next,
  ) => current?.closed == true || next?.closed == true
      ? const SizedBox.shrink()
      : DSeparator(
          indent: 16,
          endIndent: 16,
          color: besideSelection
              ? Colors.transparent
              : DTokens.of(context).footerBorder,
        );

  @override
  Widget build(BuildContext context) {
    if (topic == null && nextTopic == null) {
      return _line(context, besideSelection, null, null);
    }
    final controller = ShellScope.maybeRead(context);
    final site = siteUrl ?? controller?.currentInstance?.url;
    if (controller == null || site == null) {
      return _line(context, besideSelection, topic, nextTopic);
    }
    final currentRef = topic == null
        ? null
        : controller.topicRef(site, topic!.id);
    final nextRef = nextTopic == null
        ? null
        : controller.topicRef(site, nextTopic!.id);
    return ListenableBuilder(
      listenable: Listenable.merge([?currentRef, ?nextRef]),
      builder: (context, _) => _line(
        context,
        besideSelection,
        currentRef?.value ?? topic,
        nextRef?.value ?? nextTopic,
      ),
    );
  }
}

typedef TopicRowMatch = ({
  String query,
  String title,
  String excerpt,
  String href,
  bool showExcerpt,
});

class TopicListRow extends StatelessWidget {
  const TopicListRow({
    super.key,
    required this.topic,
    this.forum,
    this.siteUrl,
    this.onTap,
    this.titleStyle,
    this.nextTopic,
    this.closedRuleAbove = false,
    this.closedRuleBelow = false,
    this.showViews = false,
    this.onSort,
    this.order,
    this.ascending = false,
    this.showCategoryBreadcrumb = true,
    this.itemVariant = DItemVariant.outline,
    this.contentPadding,
    this.outerPadding,
    this.match,
  }) : assert(forum == null || siteUrl == null);

  static const double minimumHeight = 67;

  final Topic topic;
  final bool showViews;
  final ValueChanged<String>? onSort;
  final String? order;
  final bool ascending;
  final DiscourseInstance? forum;

  final String? siteUrl;
  final VoidCallback? onTap;

  final TextStyle? titleStyle;

  /// Boundary ownership for closed rows in a list composed outside TopicListView.
  /// Omit the ordinary separator beside a closed row, and leave the shared
  /// rule to the lower row when both neighbors are closed.
  final Topic? nextTopic;
  final bool closedRuleAbove;
  final bool closedRuleBelow;
  final bool showCategoryBreadcrumb;
  final DItemVariant itemVariant;
  final EdgeInsetsGeometry? contentPadding;
  final EdgeInsetsGeometry? outerPadding;
  final TopicRowMatch? match;

  @override
  Widget build(BuildContext context) => _build(context);

  Widget _build(BuildContext context) {
    final owningForum = forum;
    if (owningForum != null) {
      return _buildRow(context, owningForum.url, owningForum);
    }
    if (siteUrl case final siteUrl?) {
      return _buildRow(context, siteUrl, null);
    }
    return ShellSelector<String?>(
      select: (controller) => controller.currentInstance?.url,
      builder: (context, siteUrl, _) {
        if (siteUrl == null) return const SizedBox.shrink();
        return _buildRow(context, siteUrl, null);
      },
    );
  }

  Widget _buildRow(
    BuildContext context,
    String siteUrl,
    DiscourseInstance? owningForum,
  ) {
    final controller = ShellScope.maybeRead(context);
    if (controller == null) {
      assert(onTap != null, 'TopicListRow needs an onTap outside ShellScope.');
      return _TopicRowBody(
        topic: topic,
        category: null,
        categoryAncestors: const [],
        showCategoryBreadcrumb: false,
        siteUrl: siteUrl,
        forum: owningForum,
        onTap: onTap ?? () {},
        titleStyle: titleStyle,
        closedRuleAbove: closedRuleAbove,
        closedRuleBelow: closedRuleBelow && nextTopic?.closed != true,
        showViews: showViews,
        onSort: onSort,
        order: order,
        ascending: ascending,
        contentPadding: contentPadding,
        outerPadding: outerPadding,
        match: match,
      );
    }
    final currentRef = controller.topicRef(siteUrl, topic.id);
    final nextRef = nextTopic == null
        ? null
        : controller.topicRef(siteUrl, nextTopic!.id);
    return ListenableBuilder(
      listenable: Listenable.merge([currentRef, ?nextRef]),
      builder: (context, _) {
        final stored = currentRef.value;
        final current = stored == null
            ? topic
            : match != null &&
                  stored.posters.isEmpty &&
                  topic.posters.isNotEmpty
            ? stored.copyWith(posters: topic.posters)
            : stored;
        final next = nextRef?.value ?? nextTopic;
        return ShellSelector<_TopicCategoryPresentation>(
          select: (controller) => _topicCategoryPresentation(
            controller,
            current.categoryId,
            siteUrl,
          ),
          builder: (context, categoryPresentation, _) => _TopicRowBody(
            topic: current,
            category: categoryPresentation.category,
            categoryAncestors: categoryPresentation.ancestors,
            categoryPending: categoryPresentation.pending,
            showCategoryBreadcrumb: showCategoryBreadcrumb,
            siteUrl: siteUrl,
            forum: owningForum,
            onTap:
                onTap ??
                () =>
                    handleTabOpenResult(context, controller.openTopic(current)),
            titleStyle: titleStyle,
            closedRuleAbove: closedRuleAbove,
            closedRuleBelow: closedRuleBelow && next?.closed != true,
            showViews: showViews,
            onSort: onSort,
            order: order,
            ascending: ascending,
            contentPadding: contentPadding,
            outerPadding: outerPadding,
            match: match,
          ),
        );
      },
    );
  }
}

/// The topic list's participant, taxonomy and count strip without topic loading
/// or prefetch. [timeLabel] belongs to the displayed action, not the topic bump.
class TopicListMetadata extends StatelessWidget {
  const TopicListMetadata({
    super.key,
    required this.topic,
    required this.siteUrl,
    required this.timeLabel,
    this.category,
  });

  final Topic topic;
  final String siteUrl;
  final String timeLabel;
  final TopicCategory? category;

  @override
  Widget build(BuildContext context) {
    if (ShellScope.maybeRead(context) == null) {
      return _metadata(category, const []);
    }
    return ShellSelector<_TopicCategoryPresentation>(
      select: (controller) =>
          _topicCategoryPresentation(controller, topic.categoryId, siteUrl),
      builder: (context, presentation, _) =>
          _metadata(presentation.category ?? category, presentation.ancestors),
    );
  }

  Widget _metadata(TopicCategory? category, List<TopicCategory> ancestors) =>
      _TopicCardFooter(
        allowSort: false,
        timeLabel: timeLabel,
        row: _TopicRowBody(
          topic: topic,
          siteUrl: siteUrl,
          category: category,
          categoryAncestors: ancestors,
          showCategoryBreadcrumb: true,
          onTap: () {},
        ),
      );
}

@immutable
class _TopicCategoryPresentation {
  const _TopicCategoryPresentation(
    this.category,
    this.ancestors, {
    this.pending = false,
  });
  final TopicCategory? category;
  final List<TopicCategory> ancestors;
  final bool pending;

  @override
  bool operator ==(Object other) =>
      other is _TopicCategoryPresentation &&
      other.pending == pending &&
      other.category == category &&
      listEquals(other.ancestors, ancestors);
  @override
  int get hashCode => Object.hash(category, Object.hashAll(ancestors), pending);
}

_TopicCategoryPresentation _topicCategoryPresentation(
  ShellController controller,
  int? categoryId,
  String siteUrl, {
  int? hiddenCategoryId,
}) {
  if (categoryId == null || categoryId == hiddenCategoryId) {
    return const _TopicCategoryPresentation(null, []);
  }
  final category = controller.categoryFor(categoryId, siteUrl: siteUrl);
  if (category == null) {
    return _TopicCategoryPresentation(
      null,
      const [],
      pending: controller.isCategoryPending(siteUrl, categoryId),
    );
  }
  final ancestors = <TopicCategory>[];
  final seen = <int>{category.id};
  var parentId = category.parentCategoryId;
  while (parentId != null &&
      parentId != hiddenCategoryId &&
      ancestors.length < 4 &&
      seen.add(parentId)) {
    final parent = controller.categoryFor(parentId, siteUrl: siteUrl);
    if (parent == null) break;
    ancestors.add(parent);
    parentId = parent.parentCategoryId;
  }
  return _TopicCategoryPresentation(
    category,
    List.unmodifiable(ancestors.reversed),
  );
}

typedef _TopicListSnapshot = ({
  _TopicListIdentity feedIdentity,
  String destination,
  bool newTopicsOnly,
});

_TopicListSnapshot _topicListSnapshot(
  ShellController controller,
  ShellTabContext tab,
) {
  // Not `destinationId`: a category or tag list opened from a hashtag is a
  // feed of its own, sitting over whichever sidebar entry is still selected.
  final destination = tab.currentFeedId ?? 'latest';
  return (
    feedIdentity: _TopicListViewState._currentFeedIdentity(controller, tab),
    destination: destination,
    newTopicsOnly: tab.currentTopicListMode?.isNew ?? false,
  );
}

class _TopicRowBody extends StatelessWidget {
  const _TopicRowBody({
    required this.topic,
    required this.category,
    required this.categoryAncestors,
    required this.showCategoryBreadcrumb,
    required this.siteUrl,
    required this.onTap,
    this.compact,
    this.categoryPending = false,
    this.forum,
    this.titleStyle,
    this.selected = false,
    this.closedRuleAbove = false,
    this.closedRuleBelow = false,
    this.contentPadding,
    this.outerPadding,
    this.match,
    this.showViews = false,
    this.onSort,
    this.order,
    this.ascending = false,
  });

  final bool showViews;
  // Lists already know the row width. Standalone rows measure it themselves.
  final bool? compact;
  final ValueChanged<String>? onSort;
  final String? order;
  final bool ascending;
  final Topic topic;
  final TopicCategory? category;
  final List<TopicCategory> categoryAncestors;
  final bool showCategoryBreadcrumb;
  final bool categoryPending;
  final String siteUrl;
  final VoidCallback onTap;
  final DiscourseInstance? forum;
  final TextStyle? titleStyle;
  final bool selected;
  final bool closedRuleAbove;
  final bool closedRuleBelow;
  final EdgeInsetsGeometry? contentPadding;
  final EdgeInsetsGeometry? outerPadding;
  final TopicRowMatch? match;

  bool get hasCategoryLabel => topic.privateMessage || category != null;
  bool get hasTaxonomy =>
      hasCategoryLabel || categoryPending || topic.tags.isNotEmpty;

  @override
  Widget build(BuildContext context) => _buildBody(context);

  Widget _buildBody(BuildContext context) => TickerMode(
    // Keep row animations on a local notifier: disposing a row must not scan
    // and compact the ticker listeners belonging to every other visible row.
    enabled: true,
    child: _ConversationTopicCard(row: this),
  );
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final DIconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Center(
          child: DEmpty(
            children: [
              DEmptyHeader(
                children: [
                  DEmptyMedia(
                    variant: DEmptyMediaVariant.icon,
                    child: DIcon(icon),
                  ),
                  DEmptyTitle(text),
                ],
              ),
              if (actionLabel case final label?)
                DEmptyContent(
                  children: [
                    DButton(
                      key: const ValueKey('topic-feed-initial-retry'),
                      label: Text(label),
                      onPressed: onAction,
                      variant: DButtonVariant.link,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

// Measure synchronous subtree construction, including descendants, rather than
// just allocating the widget returned by _TopicRowBody.build.
