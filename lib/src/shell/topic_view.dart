import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../app_shortcuts.dart';
import '../data/post_welcome_store.dart';
import '../data/topic_recommendations_tab_store.dart';
import '../data/topic_sidebar_store.dart';
import '../foundation/calendar_day.dart';
import '../foundation/count_label.dart';
import '../foundation/frame_safe_notifier.dart';
import '../foundation/icons/d_icons.dart';
import '../models/content_route.dart';
import '../models/post.dart';
import '../models/post_flag.dart';
import '../models/site_config.dart';
import '../models/topic.dart';
import '../plugin_api/plugin_registry.dart';
import '../plugin_api/plugin_scope.dart';
import '../plugin_api/site_plugin_api.dart';
import '../plugin_api/topic_reader.dart';
import '../theme/app_theme.dart';
import 'adaptive_dialog_action.dart';
import 'avatar_image.dart';
import 'content_reading_lane.dart';
import 'cooked_html.dart';
import 'forum_tab_scope.dart';
import 'forum_theme_surfaces.dart';
import 'keyboard_navigation.dart';
import 'list_boundary_shortcuts.dart';
import 'message_archive_button.dart';
import 'name_policy_builder.dart';
import 'open_link.dart';
import 'platform.dart';
import 'post_actions.dart';
import 'post_footer.dart';
import 'post_mutation_feedback.dart';
import 'post_news_card.dart';
import 'post_revision_history.dart';
import 'post_text_selection.dart';
import 'progressive_html_mode.dart';
import 'relative_time.dart';
import 'shell_controller.dart';
import 'shell_metrics.dart';
import 'shell_scope.dart';
import 'site_emoji_text.dart';
import 'skeleton_fill.dart';
import 'small_action.dart';
import 'stream_day_separator.dart';
import 'time_gap.dart';
import 'title_bar.dart';
import 'topic_actions.dart';
import 'topic_category_picker.dart';
import 'topic_change_owner.dart';
import 'topic_corner_controls.dart';
import 'topic_inbox_header.dart';
import 'topic_list_view.dart';
import 'topic_more_topics_panel.dart';
import 'topic_move_posts.dart';
import 'topic_post_retention.dart';
import 'topic_post_sliver.dart';
import 'topic_progress.dart';
import 'topic_reader_interaction.dart';
import 'topic_skeleton.dart';
import 'topic_tag_picker.dart';
import 'topic_taxonomy_fields.dart';
import 'topic_title.dart';
import 'topic_viewport_coordinator.dart';
import 'topic_viewport_shell_binding.dart';
import 'user_card.dart';
import 'user_card_target.dart';
import 'user_menu_button.dart';
import 'user_status.dart';

class TopicView extends StatefulWidget {
  const TopicView({
    super.key,
    this.showSidebar = false,
    this.inbox = false,
    this.keepTopicListOpen = false,
    this.canReturnToSidebar = false,
    this.sidebarStore,
    this.recommendationsTabStore = const TopicRecommendationsTabStore(),
    this.route,
    this.canReply = false,
    this.bookmarkBusy = false,
    this.isConnected = false,
    this.registry = PluginRegistry.empty,
    this.now,
  });

  static const double _loadPostsThreshold = 900;

  static const double minimumPostHeight = 96;

  final bool showSidebar;
  final bool inbox;
  final bool keepTopicListOpen;

  final bool canReturnToSidebar;

  final TopicSidebarStore? sidebarStore;

  final TopicRecommendationsTabStore recommendationsTabStore;

  final ContentRoute? route;
  final bool canReply;
  final bool bookmarkBusy;
  final bool isConnected;
  final PluginRegistry registry;
  final DateTime Function()? now;

  @override
  State<TopicView> createState() => _TopicViewState();
}

class TopicPostPresentation extends StatelessWidget {
  const TopicPostPresentation({
    super.key,
    required this.siteUrl,
    required this.topicId,
    required this.postId,
    this.layout = TopicPostLayout.standard,
    this.contentExpanded = true,
    this.enableDoubleTapReaction = true,
    this.authorBadges = const [],
    this.leading,
    this.bodyLeading,
    this.footerLeading,
    this.onBodyPressed,
    this.bodyActionLabel,
  });

  final String siteUrl;
  final int topicId;
  final int postId;
  final TopicPostLayout layout;
  final bool contentExpanded;
  final bool enableDoubleTapReaction;
  final List<Widget> authorBadges;
  final Widget? leading;
  final Widget? bodyLeading;
  final Widget? footerLeading;
  final VoidCallback? onBodyPressed;
  final String? bodyActionLabel;

  @override
  Widget build(BuildContext context) => ShellSelector<int>(
    select: (controller) => controller.siteConfigFor(siteUrl).readTimeWordCount,
    builder: (context, readTimeWordCount, _) =>
        ValueListenableBuilder<TopicDetail?>(
          valueListenable: ShellScope.identityOf(
            context,
          ).store.ref<TopicDetail>(siteUrl, topicId),
          builder: (context, topic, _) => topic == null
              ? const SizedBox.shrink()
              : _StoredPost(
                  siteUrl: siteUrl,
                  topic: topic,
                  postId: postId,
                  layout: layout,
                  contentExpanded: contentExpanded,
                  enableDoubleTapReaction: enableDoubleTapReaction,
                  authorBadges: authorBadges,
                  leading: leading,
                  bodyLeading: bodyLeading,
                  footerLeading: footerLeading,
                  onBodyPressed: onBodyPressed,
                  bodyActionLabel: bodyActionLabel,
                  summary: false,
                  summaryLoading: false,
                  readTimeWordCount: readTimeWordCount,
                  keyboardSelection: const AlwaysStoppedAnimation<int?>(null),
                ),
        ),
  );
}

typedef _TopicDayStart = ({DateTime day, int postIndex});
typedef _TopicDateMarkers = ({
  List<_TopicDayStart> dayStarts,
  Map<int, DateTime> dayByPostIndex,
  Map<int, int> timeGapByPostIndex,
});

/// Returns the web-style horizontal eyeline used to choose the current post.
///
/// The eyeline stays near the top while reading, then travels toward the
/// post-stream boundary over the final viewport of scroll. When trailing
/// topic content is laid out, its height narrows that transition in the same
/// way as Discourse web's document-bottom calculation.
@visibleForTesting
double topicContextEyeline({
  required double viewportExtent,
  required double scrollOffset,
  required double maxScrollExtent,
  required double? postStreamBottom,
  required bool hasMore,
}) {
  if (!viewportExtent.isFinite || viewportExtent <= 0) return 0;

  final maximumEyeline = math.max(0.0, viewportExtent - 0.5);
  final topBoundary = math.min(1.0, maximumEyeline);
  final bottomBoundary = (postStreamBottom ?? viewportExtent)
      .clamp(topBoundary, maximumEyeline)
      .toDouble();
  if (hasMore) return topBoundary;

  final maximumScroll = math.max(0.0, maxScrollExtent);
  final remainingScroll = (maximumScroll - scrollOffset)
      .clamp(0.0, maximumScroll)
      .toDouble();
  var scrollableArea = math.min(viewportExtent, maximumScroll);

  if (postStreamBottom != null) {
    final documentExtent = maximumScroll + viewportExtent;
    final distanceToBottom = math.max(
      0.0,
      documentExtent - (scrollOffset + postStreamBottom),
    );
    // Native topic views do not always have the page footer that gives web a
    // non-zero trailing region. In that case retain the intended one-viewport
    // transition rather than pinning the eyeline to the stream bottom.
    if (distanceToBottom > 0.5) {
      scrollableArea = math.min(scrollableArea, distanceToBottom);
    }
  }

  final progress = scrollableArea > 0
      ? 1 - (remainingScroll / scrollableArea).clamp(0.0, 1.0)
      : 1.0;
  return topBoundary + progress * (bottomBoundary - topBoundary);
}

class _TopicViewState extends State<TopicView>
    with WidgetsBindingObserver
    implements TopicReaderCommandGeometry {
  // The mockup starts fading 32 points above the footer's 12-point top padding.
  static const _topicBottomFadeLead = 32.0 + 12.0;

  final Object _visibleTopicContextOwner = Object();
  late final TopicViewportCoordinator _viewport;
  late final TopicReaderGeometry _reader;
  DPageHeaderGeometry? _headerGeometry;

  double get _visibleHeaderExtent => _headerGeometry?.visibleExtent ?? 0;
  double get _readingViewportExtent => math.max(
    0,
    (_scroll?.position.viewportDimension ?? 0) - _visibleHeaderExtent,
  );

  void _bindHeaderGeometry(DPageHeaderGeometry header) {
    if (identical(header, _headerGeometry)) return;
    _headerGeometry?.removeListener(_scheduleLook);
    _headerGeometry = header;
    header.addListener(_scheduleLook);
  }

  int? _visibleContextCurrentPostId;
  late final TopicReaderInteraction _interaction;
  final ReadingFocusNode _entryFocus = ReadingFocusNode(
    debugLabel: 'topic reader',
  );
  final ReadingFocusNode _keyboardFocus = ReadingFocusNode(
    debugLabel: 'Topic post cursor',
  );
  String? _recommendationsSiteUrl;
  bool _sidebarCollapsed = false;
  bool _sidebarRestored = false;
  TopicSidebarStore? _sidebarStoreIdentity;
  bool _sidebarOverlayOpen = false;
  int _sidebarRestoreGeneration = 0;
  TopicRecommendationSourceId _recommendationsSourceId =
      coreSuggestedTopicRecommendationSourceId;
  int _recommendationsTabRestoreGeneration = 0;
  List<_TopicDayStart> _laidOutDayStarts = const [];
  bool _tickerEnabled = true;
  ValueListenable<TickerModeData>? _tickerMode;
  final _postRetention = TopicPostRetention();
  final _animatedPostIds = FrameSafeValueNotifier<Set<int>>(const {});
  bool _retainedGeometryRefreshScheduled = false;
  // Only the scroll view reads this: warming its cache must not rebuild the
  // header, footer and body frame around it.
  final _warmCacheIdentity = ValueNotifier<(String, int, int)?>(null);
  (String, int, int)? _scheduledCacheIdentity;

  final _morePanelKey = GlobalKey();
  final _topicControlsKey = GlobalKey();
  final _topicControlsHeight = ValueNotifier<double?>(null);
  final _topicFootExtent = ValueNotifier(0.0);
  late final _topicFoot = DScrollFoot(
    extent: _topicFootExtent,
    ground: _topicFootGround,
  );
  final _moreTopicsCovered = FrameSafeValueNotifier(false);
  final _topicControlsCovered = FrameSafeValueNotifier(false);
  bool _initialBodyChecked = false;
  int? _openingPostId;
  VoidCallback? _releaseHistoryReveal;
  ({int postId, double viewportOffset})? _openingScrollAnchor;
  int? _visitLastReadPostNumber;

  ScrollController? get _scroll => _viewport.scrollController;
  ListController? get _list => _viewport.listController;
  ShellController? get _controller => _viewport.owner as ShellController?;
  (String, int, int)? get _topicIdentity => switch (_viewport.identity) {
    final identity? => (
      identity.siteUrl,
      identity.topicId,
      identity.navigationRevision,
    ),
    null => null,
  };
  bool get _restored => _viewport.restored;
  bool get _restoring => _viewport.restoring;

  TopicViewportListenable get _viewportState => _viewport;
  DateTime? get _floatingDay => _viewportState.floatingDay;
  double get _floatingDayOffset => _viewportState.floatingDayOffset;
  double get _floatingDayTopInset => context.isTouch ? 6 : 0;

  int? get _progressPosition => _viewportState.progressPosition;
  TopicViewportSnapshot? get _laidOutSnapshot => _viewport.laidOutSnapshot;

  int? _initialProgressPosition(TopicViewportSnapshot snapshot) {
    final initial = _viewport.initialPositionFor(snapshot);
    if (initial == null) return null;
    final index = initial.itemIndex - (snapshot.hasEarlier ? 1 : 0);
    if (index < 0 || index >= snapshot.postIds.length) return null;
    final postId = snapshot.postIds[index];
    if (snapshot.progressByPostNumber) {
      return _viewport.binding?.postNumberFor(postId);
    }
    final streamIndex = snapshot.streamIds.indexOf(postId);
    return streamIndex < 0 ? null : streamIndex + 1;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || DRouteScope.routeOf(context)?.isCurrent == false) return;
      final shell = ShellScope.read(context);
      if (shell.currentContent?.isTopic != true ||
          (widget.route != null &&
              shell.currentContent?.topicId != widget.route?.topicId) ||
          shell.visibleComposer?.focus.hasFocus == true) {
        return;
      }
      // Replacing a topic reuses the sheet route, so its initial focus does
      // not run again. Give the new reader focus instead of retaining search.
      _entryFocus.requestFocus();
    });
    _reader = TopicReaderGeometry(
      scrollController: () => _scroll,
      listController: () => _list,
      topInset: () => _visibleHeaderExtent,
      startsAtBeginning: () => _laidOutSnapshot?.hasEarlier == false,
      postFrame: (callback) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => callback()),
    );
    _viewport = TopicViewportCoordinator(
      postFrame: (callback) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => callback()),
      geometry: _reader,
      inspectViewport: _inspectViewport,
      controllersFactory: () => (
        scroll: TopicPostScrollController(
          () {
            final snapshot = _laidOutSnapshot;
            if (snapshot == null) return null;
            final position = _viewport.initialPositionFor(snapshot);
            return position == null
                ? null
                : _reader.offsetForItem(
                    position.itemIndex,
                    viewportOffset: position.viewportOffset,
                    startsAtBeginning: !snapshot.hasEarlier,
                  );
          },
          anchorOffset: () {
            final postId = _viewport.anchorRestorePostId;
            if (postId == null || _viewport.userDragging) return null;
            return _reader.offsetForPost(
              postId,
              viewportOffset: _viewport.anchorRestoreViewportOffset,
            );
          },
          topInset: () => _visibleHeaderExtent,
        ),
        list: ListController(),
      ),
      listLayoutChanged: _onListLayoutChanged,

      pagingThreshold: TopicView._loadPostsThreshold,
    );
    _interaction = TopicReaderInteraction(
      geometry: this,
      postFrame: (callback) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => callback()),
      scheduleFrame: WidgetsBinding.instance.scheduleFrame,
      focus: _keyboardFocus.requestFocus,
      scheduleLook: _scheduleLook,
    );
    if (WidgetsBinding.instance.lifecycleState case final lifecycle?) {
      _viewport.handleAppLifecycleState(lifecycle);
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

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
    // Muting a retained reader pauses its work without invalidating the post
    // tree. Its rendered content does not depend on whether tickers run.
    final tickerEnabled = _tickerMode!.value.enabled;
    if (_tickerEnabled == tickerEnabled) return;
    _tickerEnabled = tickerEnabled;
    _viewport.setTickerEnabled(tickerEnabled);
    // Showing a retained reader lays nothing out, and another reader may have
    // published what is on screen while this one was hidden.
    if (tickerEnabled) _scheduleLook();
  }

  @override
  void didUpdateWidget(covariant TopicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showSidebar != widget.showSidebar) {
      _sidebarOverlayOpen = false;
    }
  }

  void _syncViewport(
    ShellController controller,
    TopicViewportSnapshot snapshot,
  ) {
    final previousIdentity = _topicIdentity;
    final previousController = _controller;
    final previousTabId = _viewport.binding?.tabId;
    final previousSession = _viewport.binding?.session;
    final previousScroll = _scroll;
    final changed = _viewport.bind(
      topicViewportBindingFromShell(
        controller,
        snapshot,
        tabId: ForumTabScope.idOf(context),
      ),
    );
    if (!changed) return;
    if (previousIdentity?.$1 != snapshot.siteUrl ||
        previousIdentity?.$2 != snapshot.topicId ||
        previousTabId != _viewport.binding?.tabId ||
        !identical(previousController, controller) ||
        !identical(previousSession, _viewport.binding?.session)) {
      _visitLastReadPostNumber = ShellScope.tabOf(
        context,
      ).currentTopicLastReadPostNumber;
    }

    _interaction.bind(_TopicReaderNavigation(controller, _viewport));

    previousController?.clearVisibleTopicContext(_visibleTopicContextOwner);
    controller.updateVisibleTopicContext(
      owner: _visibleTopicContextOwner,
      siteUrl: snapshot.siteUrl!,
      topicId: snapshot.topicId!,
      postIds: const [],
    );

    if (identical(previousScroll, _scroll)) return;
    _moreTopicsCovered.value = false;
    _topicControlsCovered.value = false;
    _initialBodyChecked = false;
    _openingPostId = null;
    _releaseHistoryReveal?.call();
    _releaseHistoryReveal = null;
    _openingScrollAnchor = null;
    _laidOutDayStarts = const [];
    _visibleContextCurrentPostId = null;
    _reader.clear();
    _postRetention.clear();
    _animatedPostIds.value = const {};
    _sidebarOverlayOpen = false;
  }

  @override
  TopicReaderCommandScroll? get commandScroll {
    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients) return null;
    return (
      pixels: scroll.position.pixels,
      minScrollExtent: scroll.position.minScrollExtent,
      maxScrollExtent: scroll.position.maxScrollExtent,
      viewportExtent: _readingViewportExtent,
    );
  }

  @override
  TopicReaderCommandPost? commandPost(int postId) {
    final bounds = _reader.boundsForPost(postId);
    if (bounds == null) return null;
    final bodyComplete = switch (_reader.postContext(postId)) {
      StatefulElement(state: _TopicPostItemState(:final bodyComplete)) =>
        bodyComplete,
      _ => null,
    };
    return (top: bounds.top, bottom: bounds.bottom, bodyComplete: bodyComplete);
  }

  @override
  int get leadingItems => _reader.window.leadingItems;

  @override
  void jumpToPixels(double pixels) => _scroll!.jumpTo(pixels);

  @override
  void jumpToPost(int itemIndex) => _reader.jumpToPost(itemIndex);

  @override
  TopicReaderCommandBoundary? captureBoundary() {
    final list = _list;
    final scroll = _scroll;
    if (list == null || scroll == null || !scroll.hasClients) return null;
    return _TopicReaderBoundary(this, list, scroll);
  }

  bool _replyToSelectedPost(ShellController controller) {
    final siteUrl = controller.currentInstance?.url;
    final id = _interaction.selection.value;
    if (siteUrl == null ||
        id == null ||
        !ShellScope.tabOf(context).canReplyHere) {
      return false;
    }
    final post = controller.store.read<Post>(siteUrl, id);
    if (post == null ||
        ShellScope.tabOf(context).currentTopic?.stream.contains(id) != true) {
      return false;
    }
    final tab = ShellScope.tabOf(context);
    final menu = controller.plugins.registry.postMenu(
      context,
      siteUrl,
      post,
      topic: tab.currentTopic,
      currentUser: controller.currentUserFor(siteUrl),
    );
    if (menu.replacesReply) return false;
    ShellScope.tabOf(context).openReply(
      replyToPostNumber: post.postNumber,
      replyToUsername: post.username,
      replyingToWhisper: post.isWhisper,
    );
    return true;
  }

  @override
  void dispose() {
    _releaseHistoryReveal?.call();
    _tickerMode?.removeListener(_tickerModeChanged);
    _postRetention.dispose();
    _animatedPostIds.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.clearVisibleTopicContext(_visibleTopicContextOwner);
    _sidebarRestoreGeneration++;
    _recommendationsTabRestoreGeneration++;

    _headerGeometry?.removeListener(_scheduleLook);
    _viewport.dispose();
    _warmCacheIdentity.dispose();
    _moreTopicsCovered.dispose();
    _topicControlsCovered.dispose();
    _topicControlsHeight.dispose();
    _topicFootExtent.dispose();
    _interaction.dispose();
    _keyboardFocus.dispose();
    _entryFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _viewport.handleAppLifecycleState(state);
  }

  void _syncRecommendationsSite(String siteUrl) {
    final store = widget.sidebarStore ?? ShellScope.read(context).topicSidebar;
    if (_recommendationsSiteUrl == siteUrl &&
        identical(store, _sidebarStoreIdentity)) {
      return;
    }
    _sidebarStoreIdentity = store;
    _recommendationsSiteUrl = siteUrl;
    final collapsed = store.collapsedFor(siteUrl);
    _sidebarRestored = collapsed != null;
    _sidebarCollapsed = collapsed ?? false;
    _recommendationsSourceId = coreSuggestedTopicRecommendationSourceId;
    final sourceMigrations =
        PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty;
    unawaited(_restoreSidebar(siteUrl, store));
    unawaited(_restoreRecommendationsTab(siteUrl, sourceMigrations));
  }

  Future<void> _restoreSidebar(String siteUrl, TopicSidebarStore store) async {
    final generation = ++_sidebarRestoreGeneration;
    final collapsed = await store.ensure(siteUrl: siteUrl);
    if (!mounted ||
        generation != _sidebarRestoreGeneration ||
        _recommendationsSiteUrl != siteUrl) {
      return;
    }
    if (!_sidebarRestored || collapsed != _sidebarCollapsed) {
      setState(() {
        _sidebarRestored = true;
        _sidebarCollapsed = collapsed;
      });
    }
  }

  Future<void> _restoreRecommendationsTab(
    String siteUrl,
    TopicRecommendationSourceMigrationRegistry sourceMigrations,
  ) async {
    final generation = ++_recommendationsTabRestoreGeneration;
    final sourceId = await widget.recommendationsTabStore.read(
      siteUrl: siteUrl,
      sourceMigrations: sourceMigrations,
    );
    if (!mounted ||
        generation != _recommendationsTabRestoreGeneration ||
        _recommendationsSiteUrl != siteUrl) {
      return;
    }
    if (sourceId != _recommendationsSourceId) {
      setState(() => _recommendationsSourceId = sourceId);
    }
  }

  void _setSidebarCollapsed(bool collapsed) {
    final siteUrl = _recommendationsSiteUrl;
    if (siteUrl == null || collapsed == _sidebarCollapsed) return;
    _sidebarRestoreGeneration++;
    setState(() {
      _sidebarCollapsed = collapsed;
      _sidebarRestored = true;
      _sidebarOverlayOpen = false;
    });
    unawaited(
      _sidebarStoreIdentity!.write(siteUrl: siteUrl, collapsed: collapsed),
    );
  }

  void _setSidebarOverlayOpen(bool open) {
    if (open == _sidebarOverlayOpen) return;
    setState(() => _sidebarOverlayOpen = open);
  }

  void _toggleSidebar({required bool canPinSidebar}) {
    if (canPinSidebar) {
      _setSidebarCollapsed(!_sidebarCollapsed);
    } else {
      _setSidebarOverlayOpen(!_sidebarOverlayOpen);
    }
  }

  double _sidebarOverlayWidth(BuildContext context) => MediaQuery.sizeOf(
    context,
  ).width.clamp(0.0, _TopicSidebarPanel.dockedWidth).toDouble();

  void _setRecommendationsSource(TopicRecommendationSourceId sourceId) {
    final siteUrl = _recommendationsSiteUrl;
    if (siteUrl == null || sourceId == _recommendationsSourceId) return;
    _recommendationsTabRestoreGeneration++;
    setState(() => _recommendationsSourceId = sourceId);
    unawaited(
      widget.recommendationsTabStore.write(
        siteUrl: siteUrl,
        sourceId: sourceId,
      ),
    );
  }

  void _scheduleLook() {
    _viewport.scheduleLook();
  }

  RenderBox? _topicFootGround() {
    final viewport = _scroll
        ?.positions
        .singleOrNull
        ?.context
        .notificationContext
        ?.findRenderObject();
    return viewport is RenderBox && viewport.attached && viewport.hasSize
        ? viewport
        : null;
  }

  double _measureTopicFoot(RenderBox? controls) {
    final viewport = _topicFootGround();
    if (viewport == null || controls == null) {
      return 0;
    }
    final toolbarTop = viewport
        .globalToLocal(controls.localToGlobal(Offset.zero))
        .dy;
    return math.max(
      0,
      viewport.size.height - toolbarTop + _topicBottomFadeLead,
    );
  }

  _PostBodyStaging _bodyStaging(BuildContext item, int postId) {
    // The item's own scrollable: the reader's controller can briefly be
    // attached to a second scroll view while a page moves.
    final position = item.findAncestorStateOfType<ScrollableState>()?.position;
    if (position == null) return _bodyAtOnce;
    return switch (position.userScrollDirection) {
      ScrollDirection.reverse || ScrollDirection.forward => (
        followsFrame: true,
        reservedHeight: _reader.measuredExtentFor(postId),
      ),
      ScrollDirection.idle => _bodyAtOnce,
    };
  }

  void _inspectViewport(
    TopicViewportSnapshot snapshot, {
    required bool saveAnchor,
  }) {
    final controller = _controller;
    if (controller == null) return;
    final controlBox = _topicControlsKey.currentContext?.findRenderObject();
    final controls =
        controlBox is RenderBox && controlBox.attached && controlBox.hasSize
        ? controlBox
        : null;
    if (controls != null) _topicControlsHeight.value = controls.size.height;
    if (controller.mobileNavigationEnabled) {
      _topicFootExtent.value = _measureTopicFoot(controls);
    }
    if (_openingPostId case final postId?) {
      final element = _reader.postContext(postId);
      if (element is! StatefulElement ||
          element.state is! _TopicPostItemState ||
          !(element.state as _TopicPostItemState).initialLayoutReady(
            restoreWithinPost:
                _viewport.initialPositionFor(snapshot)?.viewportOffset != 0,
          )) {
        return;
      }
      setState(() => _openingPostId = null);
      _scheduleLook();
      return;
    }
    if (_interaction.revealPostEnd()) return;

    _syncMoreTopicsCoverage();
    _syncFloatingDay(snapshot);
    _noteWhatIsOnScreen(controller, snapshot, saveAnchor: saveAnchor);
  }

  ({double top, double height})? _morePanelBounds() {
    final render = _morePanelKey.currentContext?.findRenderObject();
    final scroll = _scroll;
    if (render is! RenderBox ||
        !render.attached ||
        !render.hasSize ||
        scroll == null ||
        !scroll.hasClients) {
      return null;
    }
    final viewport = RenderAbstractViewport.maybeOf(render);
    if (viewport == null) return null;
    final revealed = getOffsetToRevealIfLaidOut(viewport, render, 0);
    if (revealed == null) return null;
    return (top: revealed.offset - scroll.offset, height: render.size.height);
  }

  void _syncMoreTopicsCoverage() {
    final bounds = _morePanelBounds();
    final scroll = _scroll;
    _moreTopicsCovered.value =
        bounds != null &&
        scroll != null &&
        scroll.hasClients &&
        scroll.offset > 0 &&
        bounds.top < scroll.position.viewportDimension * .5;
    // Restore actions at the physical bottom while the recommendations keep
    // the topic header and floating date suppressed.
    _topicControlsCovered.value =
        _moreTopicsCovered.value && scroll!.position.extentAfter > .5;
  }

  void _syncFloatingDay(TopicViewportSnapshot snapshot) {
    final list = _list;
    final scroll = _scroll;
    if (list == null || scroll == null) return;
    if (!list.isAttached || !scroll.hasClients) return;
    final range = list.unobstructedVisibleRange;
    if (range == null || _laidOutDayStarts.isEmpty) {
      _setFloatingDay(null, 0);
      return;
    }

    int? firstVisiblePostIndex;
    for (final postIndex in _reader.window.postIndexesInRange(range)) {
      final bounds = _reader.boundsForPost(snapshot.postIds[postIndex]);
      if (bounds != null && bounds.bottom <= 0) continue;
      firstVisiblePostIndex = postIndex;
      break;
    }
    if (firstVisiblePostIndex == null) {
      _setFloatingDay(null, 0);
      return;
    }

    var low = 0;
    var high = _laidOutDayStarts.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (_laidOutDayStarts[middle].postIndex <= firstVisiblePostIndex) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    var candidateIndex = low - 1;
    if (candidateIndex < 0) {
      _setFloatingDay(null, 0);
      return;
    }

    double? topOf(_TopicDayStart start) {
      // Offsets are relative to the visible edge below the floating header.
      return _reader.postViewportOffset(snapshot.postIds[start.postIndex]);
    }

    // The first visible post can itself begin a day while its marker is still
    // below the viewport edge. Until it crosses, the preceding day remains the
    // sticky one.
    final candidateTop = topOf(_laidOutDayStarts[candidateIndex]);
    if (candidateTop != null && candidateTop >= 0) candidateIndex--;
    if (candidateIndex < 0) {
      _setFloatingDay(null, 0);
      return;
    }

    if (context.isTouch && candidateIndex + 1 < _laidOutDayStarts.length) {
      final nextTop = topOf(_laidOutDayStarts[candidateIndex + 1]);
      if (nextTop != null && nextTop < _floatingDayTopInset) candidateIndex++;
    }

    final current = _laidOutDayStarts[candidateIndex];
    final nextIndex = candidateIndex + 1;
    var offset = 0.0;
    if (nextIndex < _laidOutDayStarts.length) {
      final nextTop = topOf(_laidOutDayStarts[nextIndex]);
      final floatingBottom = _floatingDayTopInset + StreamDaySeparator.height;
      if (nextTop != null && nextTop < floatingBottom) {
        offset = nextTop - floatingBottom;
      }
    }
    _setFloatingDay(current.day, offset);
  }

  void _setFloatingDay(DateTime? day, double offset) {
    _viewport.updateFloatingDay(day, offset);
  }

  ({String site, List<int> posts, DateTime today, int gapDays})?
  _dateMarkerInputs;
  late _TopicDateMarkers _cachedDateMarkers;

  _TopicDateMarkers _dateMarkers(
    ShellController controller,
    String siteUrl,
    List<int> postIds,
    DateTime today, {
    required int showAfterDays,
  }) {
    // Creation times stay fixed for held posts. The ordered IDs also let
    // the reader reuse its markers across equivalent snapshots.
    final previous = _dateMarkerInputs;
    if (previous != null &&
        previous.site == siteUrl &&
        previous.today == today &&
        previous.gapDays == showAfterDays &&
        listEquals(previous.posts, postIds)) {
      return _cachedDateMarkers;
    }
    final dayStarts = <_TopicDayStart>[];
    final dayByPostIndex = <int, DateTime>{};
    final timeGapByPostIndex = <int, int>{};
    DateTime? previousDay;
    DateTime? previousCreatedAt;
    for (var index = 0; index < postIds.length; index++) {
      final post = controller.store.read<Post>(siteUrl, postIds[index]);
      final createdAt = post?.createdAt;
      final day = calendarDay(createdAt);
      final isTodaysOpeningPost = post?.postNumber == 1 && day == today;
      if (day != null && day != previousDay && !isTodaysOpeningPost) {
        dayStarts.add((day: day, postIndex: index));
        dayByPostIndex[index] = day;
      }
      previousDay = day;

      final daysSince = timeGapDaysBetween(previousCreatedAt, createdAt);
      if (daysSince != null && daysSince > showAfterDays) {
        timeGapByPostIndex[index] = daysSince;
      }
      previousCreatedAt = createdAt;
    }
    _dateMarkerInputs = (
      site: siteUrl,
      posts: postIds,
      today: today,
      gapDays: showAfterDays,
    );
    return _cachedDateMarkers = (
      dayStarts: dayStarts,
      dayByPostIndex: dayByPostIndex,
      timeGapByPostIndex: timeGapByPostIndex,
    );
  }

  void _noteWhatIsOnScreen(
    ShellController controller,
    TopicViewportSnapshot snapshot, {
    bool saveAnchor = false,
  }) {
    if (!_restored || _restoring || _list?.isAttached != true) return;
    final panel = _morePanelBounds();
    final atTopicEnd =
        !snapshot.hasMore &&
        panel != null &&
        panel.top <= _scroll!.position.viewportDimension;
    final range = _list!.unobstructedVisibleRange;
    if (range == null) {
      controller.clearVisibleTopicContext(_visibleTopicContextOwner);
      _viewport.recordObservation(
        snapshot: snapshot,
        saveAnchor: false,
        atTopicEnd: atTopicEnd,
      );
      return;
    }

    final posts = <int, Post?>{};
    final postBounds = <int, ({double top, double bottom})?>{};
    Post? postFor(int postId) => posts.putIfAbsent(
      postId,
      () => controller.store.read<Post>(snapshot.siteUrl!, postId),
    );
    ({double top, double bottom})? boundsFor(int postId) =>
        postBounds.putIfAbsent(postId, () => _reader.boundsForPost(postId));

    TopicViewportSeenPost? leadingPost;
    for (final postIndex in _reader.window.postIndexesInRange(range)) {
      final post = postFor(snapshot.postIds[postIndex]);
      final bounds = post == null ? null : boundsFor(post.id);
      if (bounds != null && bounds.bottom <= 0) continue;
      if (post != null) {
        leadingPost = (
          postId: post.id,
          postNumber: post.postNumber,
          caughtUp: false,
        );
      }
      break;
    }

    // Track the farthest intersecting post separately from the leading
    // navigation position for read accounting and end-of-topic detection.
    TopicViewportSeenPost? visiblePost;
    for (final postIndex in _reader.window.postIndexesInRange(
      range,
      reverse: true,
    )) {
      final post = postFor(snapshot.postIds[postIndex]);
      if (post == null) continue;
      final bounds = boundsFor(post.id);
      if (bounds != null && bounds.bottom <= 0) continue;
      visiblePost = (
        postId: post.id,
        postNumber: post.postNumber,
        caughtUp: !snapshot.hasMore && postIndex == snapshot.postIds.length - 1,
      );
      break;
    }

    final scrollPosition = _scroll!.position;
    final contextEyeline = topicContextEyeline(
      viewportExtent: _readingViewportExtent,
      scrollOffset: scrollPosition.pixels,
      maxScrollExtent: scrollPosition.maxScrollExtent,
      postStreamBottom: snapshot.hasMore || snapshot.postIds.isEmpty
          ? null
          : boundsFor(snapshot.postIds.last)?.bottom,
      hasMore: snapshot.hasMore,
    );
    TopicViewportSeenPost? contextPost;
    for (final postIndex in _reader.window.postIndexesInRange(range)) {
      final post = postFor(snapshot.postIds[postIndex]);
      if (post == null) continue;
      final bounds = boundsFor(post.id);
      if (bounds == null ||
          contextEyeline < bounds.top - 0.5 ||
          contextEyeline > bounds.bottom + 0.5) {
        continue;
      }
      contextPost = (
        postId: post.id,
        postNumber: post.postNumber,
        caughtUp: false,
      );
      break;
    }

    // Separators can briefly cross the eyeline. Like web, retain the prior
    // current post until another post itself contains the line.
    final previousContextPostId = _visibleContextCurrentPostId;
    if (contextPost == null &&
        previousContextPostId != null &&
        _reader.window[previousContextPostId] != null) {
      final previous = postFor(previousContextPostId);
      if (previous != null) {
        contextPost = (
          postId: previous.id,
          postNumber: previous.postNumber,
          caughtUp: false,
        );
      }
    }
    contextPost ??= leadingPost;
    _visibleContextCurrentPostId = contextPost?.postId;
    if (_reader.postContext(contextPost?.postId) case final context?) {
      // Several async placeholders can initially fit in the viewport. Once
      // they expand, prefer the post being read over later offscreen rows.
      final html = postFor(contextPost!.postId)?.cooked ?? '';
      _postRetention.retain(
        context,
        html.length,
        large: CookedHtml.buildsAsynchronously(html),
      );
      _postRetention.touch(context);
    }

    controller.updateVisibleTopicContext(
      owner: _visibleTopicContextOwner,
      siteUrl: snapshot.siteUrl!,
      topicId: snapshot.topicId!,
      postIds: contextPost == null
          ? const []
          : _visibleContextPostIds(controller, snapshot, contextPost.postId),
    );

    // A one-pixel glimpse of a very tall post is not evidence that it was
    // read. Advance receipts only through a post whose trailing edge reached
    // the viewport; a post taller than the screen qualifies when its end is
    // eventually reached. Every such post on screen was read, not only the
    // farthest, and each needs its own timing.
    final viewportExtent = _readingViewportExtent;
    TopicViewportSeenPost? readablePost;
    final readablePostNumbers = <int>[];
    for (final postIndex in _reader.window.postIndexesInRange(
      range,
      reverse: true,
    )) {
      final post = postFor(snapshot.postIds[postIndex]);
      if (post == null) continue;
      final bounds = boundsFor(post.id);
      if (bounds == null ||
          bounds.bottom <= 0 ||
          bounds.bottom > viewportExtent + 0.5) {
        continue;
      }
      if (readablePost != null) {
        // Trailing small actions are numbered above highest_post_number and
        // only the farthest readable post is mapped back to a real one.
        if (!post.isSmallAction) readablePostNumbers.add(post.postNumber);
        continue;
      }
      final caughtUp =
          !snapshot.hasMore && postIndex == snapshot.postIds.length - 1;
      readablePost = (
        postId: post.id,
        postNumber: caughtUp
            ? _terminalReadPostNumber(controller, snapshot, post, postIndex)
            : post.postNumber,
        caughtUp: caughtUp,
      );
      readablePostNumbers.add(readablePost.postNumber);
      if (readablePost.postNumber > post.postNumber && !post.isSmallAction) {
        readablePostNumbers.add(post.postNumber);
      }
    }

    _viewport.recordObservation(
      snapshot: snapshot,
      saveAnchor: saveAnchor,
      leading: leadingPost,
      visible: visiblePost,
      readable: readablePost,
      readablePostNumbers: readablePostNumbers,
      atTopicEnd: atTopicEnd,
    );
  }

  int _terminalReadPostNumber(
    ShellController controller,
    TopicViewportSnapshot snapshot,
    Post post,
    int postIndex,
  ) {
    // An unfiltered TopicView leaves only ignored users' posts out of the
    // stream, reporting them as a gap, while highest_post_number still counts
    // them. Like web's ScreenTrack, credit through the last of a trailing gap
    // there, or the topic could never be read to its end. A summary skips
    // posts the reader can still open, so it credits only what it showed.
    final ignored = snapshot.summary
        ? 0
        : snapshot.topic?.gapsAfter[post.id]?.length ?? 0;
    if (ignored > 0) return post.postNumber + ignored;
    if (!post.isSmallAction) return post.postNumber;

    // Discourse numbers small actions in the stream but deliberately leaves
    // them above the topic's highest_post_number. Its timings endpoint rejects
    // those numbers, so reading a trailing close/pin/etc. action must advance
    // through the last real post instead.
    for (var index = postIndex - 1; index >= 0; index--) {
      final previous = controller.store.read<Post>(
        snapshot.siteUrl!,
        snapshot.postIds[index],
      );
      if (previous != null && !previous.isSmallAction) {
        return previous.postNumber;
      }
    }

    final tracked = controller.store.read<Topic>(
      snapshot.siteUrl!,
      snapshot.topicId!,
    );
    if (tracked != null &&
        tracked.highestPostNumber > 0 &&
        tracked.highestPostNumber < post.postNumber) {
      return tracked.highestPostNumber;
    }
    return post.postNumber;
  }

  /// Provides visible topic context to consumers: the current intersecting post and the nearest
  /// non-hidden, non-deleted post on either side of it.
  List<int> _visibleContextPostIds(
    ShellController controller,
    TopicViewportSnapshot snapshot,
    int currentPostId,
  ) {
    final currentIndex = _reader.window[currentPostId];
    if (currentIndex == null) return const [];

    int? eligibleNeighbor(int from, int step) {
      for (
        var index = from;
        index >= 0 && index < snapshot.postIds.length;
        index += step
      ) {
        final post = controller.store.read<Post>(
          snapshot.siteUrl!,
          snapshot.postIds[index],
        );
        if (post != null && !post.hidden && !post.isDeleted) return post.id;
      }
      return null;
    }

    return [
      ?eligibleNeighbor(currentIndex - 1, -1),
      currentPostId,
      ?eligibleNeighbor(currentIndex + 1, 1),
    ];
  }

  void _onListLayoutChanged() {
    // Use the laid-out range, including partially visible posts. Retained and
    // cache-area rows keep their state and subscriptions, but not animation.
    final snapshot = _laidOutSnapshot;
    final range = _list?.isAttached == true ? _list!.visibleRange : null;
    final visible = <int>{};
    if (snapshot != null && range != null) {
      for (final postIndex in _reader.window.postIndexesInRange(range)) {
        visible.add(snapshot.postIds[postIndex]);
      }
    }
    if (!setEquals(_animatedPostIds.value, visible)) {
      _animatedPostIds.value = visible;
    }
  }

  void _scheduleRetainedPostGeometryRefresh() {
    if (_retainedGeometryRefreshScheduled) return;
    _retainedGeometryRefreshScheduled = true;
    final generation = _reader.extentGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retainedGeometryRefreshScheduled = false;
      if (!mounted || generation != _reader.extentGeneration) return;
      // Refresh the child delegate once after learning a new offscreen extent.
      // Rebuilding for an unchanged retained extent can recycle the same async
      // row indefinitely as it alternates between loading and settled heights.
      setState(() {});
    });
  }

  void _registerPostContext(int postId, BuildContext context) {
    _reader.attachPost(postId, context);
  }

  void _unregisterPostContext(
    int postId,
    BuildContext context,
    bool bodyComplete,
  ) {
    if (identical(_reader.postContext(postId), context)) {
      final snapshot = _laidOutSnapshot;
      final post = snapshot == null
          ? null
          : _controller?.store.read<Post>(snapshot.siteUrl!, postId);
      final retainedExtentChanged =
          bodyComplete &&
          post != null &&
          snapshot != null &&
          CookedHtml.buildsAsynchronously(post.cooked) &&
          _reader.rememberPostExtent(postId, post: post, snapshot: snapshot);
      _reader.detachPost(postId, context);
      if (retainedExtentChanged) _scheduleRetainedPostGeometryRefresh();
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    // Header clipping and floating reader chrome change during scrolling.
    // Keep their paints inside the reader, clear of the enclosing sheet's
    // material, rounded frame and stationary drag handle.
    child: Focus(
      focusNode: _entryFocus,
      child: ForumTabSelector<TopicViewportSnapshot>(
        select: (shell, tab) => topicViewportSnapshotFrom(shell, tab: tab),
        builder: (context, snapshot, child) => _build(context, snapshot, child),
      ),
    ),
  );

  Widget _build(
    BuildContext context,
    TopicViewportSnapshot snapshot,
    Widget? child,
  ) {
    (bool, EdgeInsets)? previousLayout;
    Widget? viewport;
    var width = 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        width = constraints.maxWidth;
        final canPinSidebar =
            !widget.inbox &&
            widget.showSidebar &&
            width >= _TopicSidebarPanel.minimumPinnedViewportWidth;
        final sidebarInset =
            canPinSidebar && _sidebarRestored && !_sidebarCollapsed
            ? _TopicSidebarPanel.dockedWidth
            : 0.0;
        final lane = ContentReadingLane.geometryFor(
          context,
          availableWidth: math.max(0.0, width - sidebarInset),
          widthLimit: double.infinity,
        );
        if (_reader.postWidth != lane.width) {
          _reader.postWidth = lane.width;
          _scheduleLook();
        }
        final layout = (canPinSidebar, lane.padding);
        // Width changes reflow the mounted posts. Replacing the header and
        // sliver delegate on every drag tick also rebuilds their controls and
        // rows, even when the reader's composition has not changed.
        // This cache resets on state/snapshot updates; Builder independently
        // tracks the reader's inherited theme, settings and plugin inputs.
        if (viewport == null || layout != previousLayout) {
          previousLayout = layout;
          viewport = Builder(
            builder: (context) => _buildForViewport(context, snapshot, width),
          );
        }
        return viewport!;
      },
    );
  }

  Widget _buildFloatingDayOverlay(
    EdgeInsets readingLanePadding,
    DPageHeaderGeometry header,
  ) => Positioned(
    left: readingLanePadding.left,
    right: readingLanePadding.right,
    top: _floatingDayTopInset,
    child: TopicChromeVisibility(
      covered: _moreTopicsCovered,
      child: Builder(
        builder: (context) {
          final page = DPageHeaderScope.maybeOf(context);
          final day = ListenableBuilder(
            listenable: _viewportState.floatingDayListenable,
            builder: (context, _) {
              final floatingDay = _floatingDay;
              if (floatingDay == null) return const SizedBox.shrink();
              if (context.isTouch) {
                return StreamDaySeparator(
                  key: ValueKey(('topic-floating-day', floatingDay)),
                  day: floatingDay,
                  floating: true,
                  onTap: () => _interaction.jumpToDayStart(floatingDay),
                  dateWrapper: (date) => ListenableBuilder(
                    listenable: _viewportState.floatingDayOverlayListenable,
                    builder: (context, child) => ClipRect(
                      child: Transform.translate(
                        offset: Offset(0, _floatingDayOffset),
                        child: child,
                      ),
                    ),
                    child: date,
                  ),
                );
              }
              return ListenableBuilder(
                listenable: _viewportState.floatingDayOverlayListenable,
                builder: (context, child) => ClipRect(
                  // Stack clips layout overflow, but this translation only affects paint.
                  child: Transform.translate(
                    offset: Offset(0, _floatingDayOffset),
                    child: child,
                  ),
                ),
                child: StreamDaySeparator(
                  key: ValueKey(('topic-floating-day', floatingDay)),
                  day: floatingDay,
                  floating: true,
                  onTap: () => _interaction.jumpToDayStart(floatingDay),
                ),
              );
            },
          );
          if (!ShellScope.read(context).mobileNavigationEnabled ||
              page == null) {
            return header.inset(day);
          }
          return DSheetPageBand.followEdge(
            context,
            child: ListenableBuilder(
              listenable: page,
              builder: (context, child) => IgnorePointer(
                ignoring: page.barOpacity < 1,
                child: ExcludeSemantics(
                  excluding: page.barOpacity < 1,
                  child: ExcludeFocus(
                    excluding: page.barOpacity < 1,
                    child: AnimatedOpacity(
                      opacity: page.barOpacity == 1 ? 1 : 0,
                      duration: DMotion.duration(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
              child: day,
            ),
          );
        },
      ),
    ),
  );

  Widget _buildTopicBottomBar(
    ShellController controller,
    int totalPosts,
    TopicViewportSnapshot snapshot, {
    Topic? loadingRow,
    bool loading = false,
  }) {
    // The progress control is resolved after layout. Reserve its footer on
    // the first frame so it cannot shorten an already positioned viewport.
    if (totalPosts <= 1 && !widget.canReply && !widget.inbox) {
      return const SizedBox.shrink();
    }
    return _TopicBottomBar(
      topic: widget.inbox ? snapshot.topic : null,
      loading: widget.inbox && loading,
      privateMessage: loadingRow?.privateMessage ?? false,
      siteUrl: snapshot.siteUrl,
      isConnected: widget.isConnected,
      viewport: _viewportState,
      scrubViewport: _viewport,
      controlsCovered: _topicControlsCovered,
      totalPosts: totalPosts,
      canReply: widget.canReply,
      controller: controller,
      onReplyPressed: controller.openReply,
    );
  }

  /// The body shared by the loading and loaded reader, so arriving posts
  /// replace the skeleton inside an unchanged frame and footer.
  Widget _buildBodyFrame({
    required DPageHeaderGeometry header,
    required Widget? stream,
    required bool skeleton,
    required EdgeInsets lanePadding,
    List<Widget> overlays = const [],
    Widget? footer,
    Widget? overlaySidebar,
  }) {
    if (skeleton) {
      _releaseHistoryReveal ??= DHistoryTransition.deferPageRevealOf(context);
    } else {
      _releaseHistoryReveal?.call();
      _releaseHistoryReveal = null;
    }
    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    if (stream != null)
                      Positioned.fill(
                        key: const ValueKey('topic-post-stream-slot'),
                        child: Offstage(offstage: skeleton, child: stream),
                      ),
                    if (skeleton)
                      Positioned.fill(
                        key: const ValueKey('topic-loading-skeleton-slot'),
                        child: TopicLoadingSkeleton(
                          key: const ValueKey('topic-loading-skeleton'),
                          header: header,
                        ),
                      ),
                    ...overlays,
                  ],
                ),
              ),
              if (footer != null) Padding(padding: lanePadding, child: footer),
            ],
          ),
        ),
        if (overlaySidebar != null)
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            child: header.inset(overlaySidebar),
          ),
      ],
    );
  }

  // The loading and loaded headers of one reader are the same element, so
  // the topic fills it in place. A topic, tab or account change still replaces
  // it, exactly when the viewport retires its controllers.
  Key _headerKey(ShellController controller, String? siteUrl, int? topicId) =>
      ValueKey((
        'topic-inbox-header',
        controller,
        siteUrl,
        topicId,
        ShellScope.tabOf(context).tabId,
        siteUrl == null ? null : controller.lifecycle.capture(siteUrl).session,
      ));

  Widget _buildLoading(
    BuildContext context,
    ShellController controller,
    TopicViewportSnapshot snapshot, {
    required EdgeInsets lanePadding,
    required double pinnedSidebarInset,
    required bool showPinnedSidebar,
    required bool showOverlaySidebar,
    required bool canPinSidebar,
  }) {
    final siteUrl = snapshot.siteUrl;
    final topic = snapshot.topic;
    final topicId =
        topic?.id ??
        widget.route?.topicId ??
        ShellScope.tabOf(context).currentContent?.topicId;
    final row = topic != null || siteUrl == null || topicId == null
        ? null
        : controller.store.read<Topic>(siteUrl, topicId);
    final title =
        topic?.displayTitle ?? widget.route?.title ?? row?.displayTitle;
    Widget buildBody(DPageHeaderGeometry header) => _buildBodyFrame(
      header: header,
      stream: null,
      skeleton: true,
      lanePadding: lanePadding,
      footer: (controller.mobileNavigationEnabled || !context.isTouch)
          ? null
          : _buildTopicBottomBar(
              controller,
              snapshot.progressTotal,
              snapshot,
              loadingRow: row,
              loading: true,
            ),
      overlaySidebar: showOverlaySidebar
          ? _TopicSidebarPanel(
              width: _sidebarOverlayWidth(context),
              siteUrl: siteUrl,
              topic: null,
              recommendations: null,
              loading: true,
              selected: _recommendationsSourceId,
              onSelected: _setRecommendationsSource,
              onCollapsed: () => _setSidebarOverlayOpen(false),
              route: widget.route,
              registry: widget.registry,
            )
          : null,
    );
    final VoidCallback? onToggleSidebar = showOverlaySidebar
        ? null
        : () => _toggleSidebar(canPinSidebar: canPinSidebar);
    return Stack(
      children: [
        Positioned.fill(
          right: pinnedSidebarInset,
          child: widget.inbox
              ? TopicInboxHeader(
                  key: _headerKey(controller, siteUrl, topicId),
                  loading: true,
                  title: title,
                  siteUrl: siteUrl,
                  route: widget.route,
                  topic: topic,
                  preview: row,
                  canReturnToSidebar: widget.canReturnToSidebar,
                  keepTopicListOpen: widget.keepTopicListOpen,
                  registry: widget.registry,
                  bodyBuilder: buildBody,
                )
              : DPageSurface.scrollable(
                  hideHeaderOnScroll: true,
                  framed: false,
                  identity: (siteUrl, topicId, null),
                  header: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TopicViewHeader(
                        inbox: widget.inbox,
                        keepTopicListOpen: widget.keepTopicListOpen,
                        registry: widget.registry,
                        title: title ?? context.l10n.topic,
                        siteUrl: siteUrl,
                        topic: topic,
                        route: widget.route,
                        isConnected: widget.isConnected,
                        bookmarkBusy: widget.bookmarkBusy,
                        canReturnToSidebar: widget.canReturnToSidebar,
                        sidebarVisible: showPinnedSidebar || showOverlaySidebar,
                        onToggleSidebar: onToggleSidebar,
                      ),
                      Padding(
                        padding: lanePadding.add(
                          const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        ),
                        child: topic != null && siteUrl != null
                            ? TopicActivitySummary(
                                siteUrl: siteUrl,
                                topic: topic,
                              )
                            : TopicActivityPlaceholder(row: row),
                      ),
                    ],
                  ),
                  bodyBuilder: (_, header) => buildBody(header),
                ),
        ),
        if (showPinnedSidebar)
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            child: _TopicSidebarPanel(
              siteUrl: siteUrl,
              topic: null,
              recommendations: null,
              loading: true,
              selected: _recommendationsSourceId,
              onSelected: _setRecommendationsSource,
              route: widget.route,
              registry: widget.registry,
            ),
          ),
      ],
    );
  }

  // A panel's reader need not hold the active tab when its retry is pressed,
  // so the press resolves against the reader's own tab, where the anchor that
  // chooses the target post also lives. A press that lands after that tab has
  // moved on answers a failure no longer shown, and asks for nothing.
  void _retryTopicLoad(
    ShellTabContext tab, {
    required String? siteUrl,
    required int topicId,
  }) {
    final route = tab.currentContent;
    if (!tab.isCurrent || tab.siteUrl != siteUrl || route?.topicId != topicId) {
      return;
    }
    unawaited(tab.loadTopic(topicId, route!.slug ?? ''));
  }

  Widget _buildForViewport(
    BuildContext context,
    TopicViewportSnapshot snapshot,
    double viewportWidth,
  ) {
    final theme = Theme.of(context);
    final controller = ShellScope.read(context);

    if (snapshot.siteUrl case final siteUrl?) {
      _syncRecommendationsSite(siteUrl);
    }
    final incomingIdentity = switch ((snapshot.siteUrl, snapshot.topicId)) {
      (final String siteUrl, final int topicId) => (
        siteUrl,
        topicId,
        snapshot.navigationRevision,
      ),
      _ => null,
    };
    if (incomingIdentity != null && incomingIdentity != _topicIdentity) {
      // A transient sidebar must not cover content selected from within it.
      _sidebarOverlayOpen = false;
    }
    final canPinSidebar =
        !widget.inbox &&
        widget.showSidebar &&
        viewportWidth >= _TopicSidebarPanel.minimumPinnedViewportWidth;
    final showPinnedSidebar =
        canPinSidebar && _sidebarRestored && !_sidebarCollapsed;
    final showOverlaySidebar =
        !widget.inbox && !canPinSidebar && _sidebarOverlayOpen;
    final pinnedSidebarInset = showPinnedSidebar
        ? _TopicSidebarPanel.dockedWidth
        : 0.0;
    final topicContentWidth = math.max(0.0, viewportWidth - pinnedSidebarInset);
    final readingLane = ContentReadingLane.geometryFor(
      context,
      availableWidth: topicContentWidth,
      // Posts supply their own 16-pixel padding inside the optional limit.
      widthLimit: double.infinity,
    );

    final restoringSidebar =
        widget.showSidebar && !widget.inbox && !_sidebarRestored;
    if (snapshot.topicId == null || restoringSidebar) {
      if (snapshot.loading || restoringSidebar) {
        return _buildLoading(
          context,
          controller,
          snapshot,
          lanePadding: readingLane.padding,
          pinnedSidebarInset: pinnedSidebarInset,
          showPinnedSidebar: showPinnedSidebar,
          showOverlaySidebar: showOverlaySidebar,
          canPinSidebar: canPinSidebar,
        );
      }
      _releaseHistoryReveal?.call();
      _releaseHistoryReveal = null;
      final tab = ShellScope.tabOf(context);
      return Column(
        children: [
          _TopicViewHeader(
            inbox: widget.inbox,
            keepTopicListOpen: widget.keepTopicListOpen,
            registry: widget.registry,
            title: widget.route?.title ?? context.l10n.topic,
            siteUrl: snapshot.siteUrl,
            route: widget.route,
            canReturnToSidebar: widget.canReturnToSidebar,
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: DEmpty(
                  children: [
                    DEmptyHeader(
                      children: [
                        const DEmptyMedia(
                          variant: DEmptyMediaVariant.icon,
                          child: DIcon(DIcons.triangleExclamation),
                        ),
                        DEmptyTitle(context.l10n.couldnTLoadThisTopic),
                      ],
                    ),
                    if (widget.route?.topicId case final topicId?)
                      DEmptyContent(
                        children: [
                          DButton(
                            key: const ValueKey('topic-load-retry'),
                            label: Text(context.l10n.retry),
                            variant: DButtonVariant.link,
                            onPressed: () => _retryTopicLoad(
                              tab,
                              siteUrl: snapshot.siteUrl,
                              topicId: topicId,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final showFooter = snapshot.loadingMore;
    final showHeader = snapshot.hasEarlier || snapshot.loadingEarlier;
    final hasRecommendations = snapshot.recommendations?.isNotEmpty == true;
    final showRecommendations = !snapshot.hasMore && hasRecommendations;
    final showEndPanel =
        showRecommendations && (!widget.showSidebar || !canPinSidebar);
    // A null payload is unresolved rather than empty: Discourse only sends
    // the recommendation fields with the final post window. Reserve the
    // eventual panel while that window is still outstanding so its arrival
    // fills the fixed sidebar without shifting the reading content.
    final recommendationsPending =
        snapshot.recommendations == null &&
        (snapshot.hasMore || snapshot.loadingMore);
    final postIds = snapshot.postIds;
    final siteUrl = snapshot.siteUrl!;
    _syncViewport(controller, snapshot);
    final cacheIdentity = _topicIdentity;
    if (_warmCacheIdentity.value != cacheIdentity &&
        _scheduledCacheIdentity != cacheIdentity) {
      _scheduledCacheIdentity = cacheIdentity;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scheduledCacheIdentity == cacheIdentity) {
          _scheduledCacheIdentity = null;
        }
        if (!mounted || _topicIdentity != cacheIdentity) return;
        _warmCacheIdentity.value = cacheIdentity;
      });
    }
    _reader.postWidth = readingLane.width;
    _viewport.updateLaidOutSnapshot(snapshot);
    final (:dayStarts, :dayByPostIndex, :timeGapByPostIndex) = _dateMarkers(
      controller,
      siteUrl,
      postIds,
      calendarDay(widget.now?.call() ?? DateTime.now())!,
      showAfterDays: snapshot.showTimeGapDays,
    );
    _laidOutDayStarts = dayStarts;
    // Hold the entry boundary while reading advances in the background. A
    // partial page must not mistake its first loaded row for the first unread.
    final lastRead = _visitLastReadPostNumber;
    int? firstUnreadIndex;
    if (lastRead != null &&
        lastRead > 0 &&
        !snapshot.summary &&
        snapshot.topic!.readingPolicy.showsUnreadBoundary) {
      final currentUser = controller.currentUserFor(siteUrl);
      var readThrough = lastRead;
      for (var index = 0; index < postIds.length; index++) {
        final post = controller.store.read<Post>(siteUrl, postIds[index]);
        if (post == null || post.postNumber <= readThrough) continue;
        final previous = index > 0
            ? controller.store.read<Post>(siteUrl, postIds[index - 1])
            : null;
        if (post.postNumber == readThrough + 1 ||
            (previous != null && previous.postNumber <= readThrough)) {
          final ownPost =
              currentUser != null &&
              (post.userId != null && currentUser.id != null
                  ? post.userId == currentUser.id
                  : post.username.toLowerCase() ==
                        currentUser.username.toLowerCase());
          if (ownPost) {
            readThrough = post.postNumber;
            continue;
          }
          firstUnreadIndex = index;
        }
        break;
      }
    }
    if (!_initialBodyChecked) {
      final position = _viewport.initialPositionFor(snapshot);
      if (position != null) {
        final index = position.itemIndex - (snapshot.hasEarlier ? 1 : 0);
        if (index >= 0 && index < postIds.length) {
          _initialBodyChecked = true;
          final postId = postIds[index];
          final post = controller.store.read<Post>(siteUrl, postId);
          if ((post?.postNumber ?? 1) > 1 || position.viewportOffset != 0) {
            _openingScrollAnchor = (
              postId: postId,
              viewportOffset: position.viewportOffset,
            );
          }
          if ((position.itemIndex > 0 ||
                  position.viewportOffset != 0 ||
                  !DHistoryTransition.shouldAnimatePageEntranceOf(context)) &&
              post != null &&
              (CookedHtml.buildsAsynchronously(post.cooked) ||
                  post.cooked.contains('<img'))) {
            _openingPostId = postId;
          }
        }
      }
    }
    _viewport.restoreInitialPost(snapshot);
    _reader.applyWindowChange(
      _viewport.updateWindow(snapshot, hasHeader: showHeader),
    );

    _scheduleLook();

    final itemCount =
        postIds.length + (showHeader ? 1 : 0) + (showFooter ? 1 : 0);
    final postWindow = _reader.window;
    final postList = TopicPostSliver(
      geometry: _reader,
      delayPopulatingCacheArea: true,
      // Async HTML and live edits can dirty a retained row. Selection
      // geometry must be laid out even while that row is offscreen.
      layoutKeptAliveChildren: true,
      itemCount: itemCount,
      separatorBuilder: (context, index) {
        final nextPostIndex = index + 1 - (showHeader ? 1 : 0);

        return KeyedSubtree(
          key: postWindow.separatorKeyAfterItem(index),
          child:
              dayByPostIndex.containsKey(nextPostIndex) ||
                  nextPostIndex == firstUnreadIndex ||
                  timeGapByPostIndex.containsKey(nextPostIndex) ||
                  [nextPostIndex - 1, nextPostIndex].any((index) {
                    if (index < 0 || index >= postIds.length) return false;
                    final post = controller.store.read<Post>(
                      siteUrl,
                      postIds[index],
                    );
                    return post != null &&
                        (post.isSmallAction ||
                            (PluginScope.maybeOf(context)?.registry ??
                                    PluginRegistry.empty)
                                .isSmallAction(post) ||
                            PostNewsCard.containsNews(
                              post,
                              topicBookmark: snapshot.topic!.topicBookmark,
                            ) ||
                            (PluginScope.maybeOf(context)?.registry ??
                                        PluginRegistry.empty)
                                    .postCardTone(
                                      context,
                                      siteUrl,
                                      snapshot.topic!,
                                      post,
                                    ) !=
                                null);
                  })
              ? const SizedBox.shrink()
              : DSeparator(space: 1, color: theme.shell.divider),
        );
      },
      itemBuilder: (context, index) {
        if (showHeader && index == 0) {
          return _EarlierPostsRow(loading: snapshot.loadingEarlier);
        }

        final postIndex = index - (showHeader ? 1 : 0);
        if (postIndex >= postIds.length) {
          return const _LoadingPostsRow();
        }

        final postId = postIds[postIndex];
        final day = dayByPostIndex[postIndex];
        final post = controller.store.read<Post>(siteUrl, postId);

        return _TopicPostItem(
          key: ValueKey(postId),
          postId: postId,
          topicId: snapshot.topicId!,
          post: controller.postRef(siteUrl, postId),
          retention: _postRetention,
          animatedPostIds: _animatedPostIds,

          viewportState: _viewportState,
          retainedMinimumHeight: _reader.minimumHeightFor(
            postId,
            post: post,
            snapshot: snapshot,
          ),
          day: day,
          showDayDivider: post?.postNumber != 1,
          timeGapDays: timeGapByPostIndex[postIndex],
          firstUnread: postIndex == firstUnreadIndex,
          unreadFromHere: postIndex == firstUnreadIndex
              ? switch (snapshot.topic!.stream.indexOf(postId)) {
                  -1 => null,
                  final at => snapshot.topic!.stream.length - at,
                }
              : null,
          onDayTap: day == null ? null : () => _interaction.jumpToDayStart(day),
          gapBefore: snapshot.topic!.gapsBefore[postId] ?? const [],
          gapAfter: snapshot.topic!.gapsAfter[postId] ?? const [],
          expandGapBefore: () =>
              controller.expandPostGap(anchorPostId: postId, before: true),
          expandGapAfter: () =>
              controller.expandPostGap(anchorPostId: postId, before: false),
          onAttach: _registerPostContext,
          onDetach: _unregisterPostContext,
          onBodyComplete: _scheduleLook,
          bodyStaging: _bodyStaging(context, postId),
          child: _StoredPost(
            keyboardSelection: _interaction.selection,
            siteUrl: siteUrl,
            topic: snapshot.topic!,
            postId: postId,
            summary: snapshot.summary,
            summaryLoading: snapshot.summaryLoading,
            readTimeWordCount: snapshot.readTimeWordCount,
          ),
        );
      },
    );

    Widget buildPostStream(DPageHeaderGeometry header) {
      final physics = SuperRangeMaintainingScrollPhysics(
        parent: snapshot.hasEarlier || snapshot.hasMore
            ? const AlwaysScrollableScrollPhysics()
            : null,
      );
      final slivers = [
        SliverToBoxAdapter(child: header.spacer),
        SliverPadding(
          padding: readingLane.padding,
          sliver: context.isTouch ? postList : DStickySliver(sliver: postList),
        ),
        if (showEndPanel) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                math.max(8, readingLane.padding.left),
                16,
                math.max(8, readingLane.padding.right),
                8,
              ),
              child: TopicMoreTopicsPanel(
                key: _morePanelKey,
                child: _MoreTopics(
                  key: ValueKey((siteUrl, snapshot.topicId, 'more-topics')),
                  inbox: widget.inbox,
                  siteUrl: siteUrl,
                  recommendations: snapshot.recommendations!,
                  selected: _recommendationsSourceId,
                  showTitle: true,
                  topPadding: 0,
                  onSelected: _setRecommendationsSource,
                ),
              ),
            ),
          ),
        ],
        if (controller.mobileNavigationEnabled ||
            (!context.isTouch && snapshot.progressTotal > 1))
          ValueListenableBuilder<double?>(
            valueListenable: _topicControlsHeight,
            builder: (context, controlsHeight, _) => SliverLayoutBuilder(
              builder: (context, constraints) {
                var bottom = TopicCornerControls.bottomClearanceOf(
                  context,
                  controlsHeight ?? TopicCornerControls.heightOf(context),
                );
                if (controller.mobileNavigationEnabled) {
                  bottom += _topicBottomFadeLead;
                }
                final anchor = _openingScrollAnchor;
                if (controller.mobileNavigationEnabled &&
                    anchor != null &&
                    constraints.precedingScrollExtent + bottom <
                        constraints.viewportMainAxisExtent +
                            header.naturalExtent) {
                  final target = _reader.offsetForPost(
                    anchor.postId,
                    viewportOffset: _reader.constrainPostViewportOffset(
                      anchor.postId,
                      anchor.viewportOffset,
                    ),
                  );
                  if (target != null) {
                    bottom = math.max(
                      bottom,
                      constraints.viewportMainAxisExtent +
                          target -
                          constraints.precedingScrollExtent,
                    );
                  }
                }
                return SliverPadding(padding: EdgeInsets.only(bottom: bottom));
              },
            ),
          ),
      ];
      final postStream = NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            _scheduleLook();
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) {
              if (notification is UserScrollNotification &&
                  notification.direction != ScrollDirection.idle) {
                _interaction.clearSelection();
              }

              _viewport.handleScroll(notification, snapshot);
            }
            return false;
          },
          child: ValueListenableBuilder(
            valueListenable: _warmCacheIdentity,
            builder: (context, warmCacheIdentity, _) => CustomScrollView(
              key: ValueKey((
                siteUrl,
                snapshot.topicId,
                _scroll,
                _reader.extentGeneration,
              )),
              controller: _scroll,
              // Lay out visible replies first, then prime the ordinary scroll
              // cache on the next frame without changing visible post geometry.
              scrollCacheExtent: warmCacheIdentity == _topicIdentity
                  ? null
                  : const ScrollCacheExtent.pixels(0),
              // A partial window must accept a pull to fetch or retry a page.
              physics: physics,
              semanticChildCount: itemCount,
              slivers: slivers,
            ),
          ),
        ),
      );
      final postStreamContent = DScrollChromePagination(
        hasMore: snapshot.hasMore,
        loading: snapshot.loadingMore,
        hasMoreBefore: snapshot.hasEarlier,
        loadingBefore: snapshot.loadingEarlier,
        child: controller.mobileNavigationEnabled
            ? DScrollFootScope(
                foot: _topicFoot,
                child: DScrollFadeScope(
                  topInset: () => header.visibleExtent,
                  repaint: header,
                  child: postStream,
                ),
              )
            : postStream,
      );
      // Each mounted reader sees every key, in mount order. While another
      // tab's reader is active, this one declines post commands: answering
      // would move its own cursor and focus its panel, taking the active tab
      // from the reader the user is in.
      final tabId = ForumTabScope.idOf(context);
      bool anotherReaderIsActive() =>
          tabId != null &&
          tabId != controller.activeTabId &&
          controller.currentContent?.isTopic == true;
      return ReadingShortcuts(
        commands: {
          ReadingCommand.nextPost: () =>
              !anotherReaderIsActive() &&
              _interaction.navigatePost(
                snapshot: _commandSnapshot(snapshot),
                direction: 1,
                visiblePostId: _visibleContextCurrentPostId,
                selectVisiblePost: (id) => _visibleContextCurrentPostId = id,
              ),
          ReadingCommand.previousPost: () =>
              !anotherReaderIsActive() &&
              _interaction.navigatePost(
                snapshot: _commandSnapshot(snapshot),
                direction: -1,
                visiblePostId: _visibleContextCurrentPostId,
                selectVisiblePost: (id) => _visibleContextCurrentPostId = id,
              ),
          ReadingCommand.replyToPost: () =>
              !anotherReaderIsActive() && _replyToSelectedPost(controller),
        },
        child: ListBoundaryShortcuts(
          key: ValueKey(('topic-post-boundary', siteUrl, snapshot.topicId)),
          debugLabel: 'topic post stream',
          initiallyActive: true,
          focusNode: _keyboardFocus,
          scrollController: _scroll!,
          onStart: () => _interaction.jumpToBoundary(end: false),
          onEnd: () => _interaction.jumpToBoundary(end: true),
          child: DScrollBar(
            controller: _scroll,
            thumbVisibility: false,
            child: postStreamContent,
          ),
        ),
      );
    }

    final selectionToolbar = _TopicPostSelectionToolbar(
      siteUrl: siteUrl,
      topic: snapshot.topic!,
    );
    final mobileNavigation = controller.mobileNavigationEnabled;
    final progress = TopicChromeVisibility(
      covered: _topicControlsCovered,
      child: ListenableBuilder(
        listenable: _viewportState.progressPositionListenable,
        builder: (context, _) {
          // The saved anchor positions the controls before the first viewport
          // observation, including a history return.
          final position =
              _progressPosition ?? _initialProgressPosition(snapshot);
          if (position == null || snapshot.progressTotal <= 1) {
            return const SizedBox.shrink();
          }
          return TopicProgressPopover(
            controller: controller,
            position: position,
            total: snapshot.progressTotal,
            floating: true,
            viewport: _viewport,
          );
        },
      ),
    );
    final tools = mobileNavigation
        ? TopicChromeVisibility(
            covered: _topicControlsCovered,
            child: TopicHeaderTools(
              siteUrl: siteUrl,
              topic: snapshot.topic!,
              registry: widget.registry,
              keepTopicListOpen: widget.keepTopicListOpen,
            ),
          )
        : null;
    Widget buildControls(BuildContext context) {
      final hasProgress = snapshot.progressTotal > 1;
      final canReply = widget.canReply;
      return NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _scheduleLook();
          return false;
        },
        child: SizeChangedLayoutNotifier(
          key: _topicControlsKey,
          child: RepaintBoundary(
            child: tools == null
                ? progress
                : !hasProgress && !canReply
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: tools,
                  )
                : DControlWrap(
                    children: [
                      tools,
                      DControlWrapItem(
                        remaining: true,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final available =
                                (constraints as DControlWrapConstraints)
                                    .availableMain;
                            final controlWidth = TopicCornerControls.heightOf(
                              context,
                            );
                            final minimum = hasProgress && canReply
                                ? 2 * controlWidth + DSpacing.sm
                                : controlWidth;
                            // Let the count scale down beside the measured
                            // tools. Wrap only when the trailing controls
                            // need a row of their own to stay usable.
                            return SizedBox(
                              width: available >= minimum
                                  ? available
                                  : constraints.maxWidth,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                spacing: DSpacing.sm,
                                children: [
                                  if (hasProgress) Flexible(child: progress),
                                  if (canReply)
                                    TopicCornerControls.replyButton(
                                      context,
                                      controller.openReply,
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      );
    }

    Widget buildBody(DPageHeaderGeometry header) {
      _bindHeaderGeometry(header);
      final waitingForPosition = snapshot.loading && !_restored;
      return _buildBodyFrame(
        header: header,
        stream: waitingForPosition ? null : buildPostStream(header),
        skeleton: waitingForPosition || _openingPostId != null,
        lanePadding: readingLane.padding,
        overlays: [
          _buildFloatingDayOverlay(readingLane.padding, header),
          if (mobileNavigation || !context.isTouch)
            TopicCornerControls(builder: buildControls),
        ],
        footer: (controller.mobileNavigationEnabled || !context.isTouch)
            ? null
            : _buildTopicBottomBar(
                controller,
                snapshot.progressTotal,
                snapshot,
              ),
        overlaySidebar: showOverlaySidebar
            ? _TopicSidebarPanel(
                width: _sidebarOverlayWidth(context),
                siteUrl: siteUrl,
                topic: snapshot.topic!,
                recommendations: snapshot.recommendations,
                loading: recommendationsPending || snapshot.loadingMore,
                selected: _recommendationsSourceId,
                onSelected: _setRecommendationsSource,
                onCollapsed: () => _setSidebarOverlayOpen(false),
                route: widget.route,
                registry: widget.registry,
              )
            : null,
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          right: pinnedSidebarInset,
          child: widget.inbox
              ? TopicInboxHeader(
                  key: _headerKey(controller, siteUrl, snapshot.topicId),
                  title: snapshot.topic!.displayTitle,
                  siteUrl: siteUrl,
                  route: widget.route,
                  topic: snapshot.topic!,
                  canReturnToSidebar: widget.canReturnToSidebar,
                  keepTopicListOpen: widget.keepTopicListOpen,
                  registry: widget.registry,
                  headerSuppressed: _moreTopicsCovered,
                  headerControls: selectionToolbar,
                  bodyBuilder: buildBody,
                )
              : DPageSurface.scrollable(
                  hideHeaderOnScroll: true,
                  headerSuppressed: _moreTopicsCovered,
                  framed: false,
                  identity: (siteUrl, snapshot.topicId, _scroll),
                  header: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TopicViewHeader(
                        inbox: widget.inbox,
                        keepTopicListOpen: widget.keepTopicListOpen,
                        registry: widget.registry,
                        title: snapshot.topic!.displayTitle,
                        siteUrl: siteUrl,
                        route: widget.route,
                        topic: snapshot.topic!,
                        isConnected: widget.isConnected,
                        bookmarkBusy: widget.bookmarkBusy,
                        canReturnToSidebar: widget.canReturnToSidebar,
                        sidebarVisible: showPinnedSidebar || showOverlaySidebar,
                        onToggleSidebar: showOverlaySidebar
                            ? null
                            : () =>
                                  _toggleSidebar(canPinSidebar: canPinSidebar),
                      ),
                      Padding(
                        padding: readingLane.padding.add(
                          const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        ),
                        child: TopicActivitySummary(
                          siteUrl: siteUrl,
                          topic: snapshot.topic!,
                        ),
                      ),
                    ],
                  ),
                  headerControls: selectionToolbar,
                  bodyBuilder: (_, header) => buildBody(header),
                ),
        ),
        if (showPinnedSidebar)
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            child: _TopicSidebarPanel(
              siteUrl: siteUrl,
              topic: snapshot.topic!,
              recommendations: snapshot.recommendations,
              loading: recommendationsPending || snapshot.loadingMore,
              selected: _recommendationsSourceId,
              onSelected: _setRecommendationsSource,
              route: widget.route,
              registry: widget.registry,
            ),
          ),
      ],
    );
  }
}

class _TopicBottomBar extends StatelessWidget {
  const _TopicBottomBar({
    required this.viewport,
    required this.scrubViewport,
    required this.controlsCovered,
    required this.totalPosts,
    required this.canReply,
    required this.controller,
    required this.onReplyPressed,
    this.topic,
    this.loading = false,
    this.privateMessage = false,
    this.siteUrl,
    this.isConnected = false,
  });

  /// Only the progress control listens: the reading position changes with
  /// every post scrolled past, and the other controls never depend on it.
  final TopicViewportListenable viewport;
  final TopicScrubViewport scrubViewport;
  final ValueListenable<bool> controlsCovered;
  final int totalPosts;
  final bool canReply;
  final ShellController controller;
  final VoidCallback onReplyPressed;
  final TopicDetail? topic;

  /// Shows the topic's controls disabled, in place, until [topic] arrives.
  final bool loading;

  /// Whether the cached list row is a message, which adds its archive control.
  final bool privateMessage;
  final String? siteUrl;
  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasTopic = topic != null && siteUrl != null;
    final placeholders = loading && !hasTopic;
    final user = siteUrl == null
        ? null
        : controller.instanceFor(siteUrl!)?.user;
    final showReply = canReply || (placeholders && user != null);
    final showArchive =
        isConnected &&
        (hasTopic ? topic!.privateMessage : placeholders && privateMessage) &&
        user?.canSendPrivateMessages == true;
    return DCardFooter(
      key: const ValueKey('topic-bottom-bar'),
      backgroundColor: context.isTouch
          ? (topic == null && !loading
                ? theme.shell.panel
                : theme.shell.content)
          : ForumWindowBackground.footerColor(
              context,
              DTokens.of(context).footerBackground,
            ),
      borderColor: context.isTouch ? null : DTokens.of(context).footerBorder,
      rounded: !context.isTouch,
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) => ConstrainedBox(
          constraints: BoxConstraints(minHeight: topicBottomBarHeight(context)),
          child: Padding(
            padding: topicBottomBarPadding,
            child: Row(
              children: [
                if (showReply || showArchive)
                  // Actions keep their natural width, up to three fifths of the
                  // bar, and progress takes the rest: at large text sizes its
                  // label scales down instead of Reply sliding underneath it.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth:
                          (constraints.maxWidth -
                              topicBottomBarPadding.horizontal) *
                          3 /
                          5,
                    ),
                    child: Wrap(
                      key: const ValueKey('topic-footer-actions'),
                      spacing: DSpacing.controlGap,
                      runSpacing: DSpacing.controlGap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (showReply)
                          DButtonGroup(
                            children: [
                              DButton(
                                key: ValueKey(
                                  canReply
                                      ? 'topic-reply-button'
                                      : 'topic-reply-placeholder',
                                ),
                                onPressed: canReply ? onReplyPressed : null,
                                icon: const DIcon(DIcons.reply),
                                label: Text(context.l10n.reply),
                                tooltip: context.l10n.replyToThisTopic,
                                shortcut: const DShortcut(topicReplyShortcut),
                                variant: DButtonVariant.primary,
                                size: DButtonSize.action,
                              ),
                            ],
                          ),
                        if (showArchive)
                          hasTopic
                              ? MessageArchiveButton(
                                  key: ValueKey(
                                    'message-archive-$siteUrl-${topic!.id}',
                                  ),
                                  siteUrl: siteUrl!,
                                  topic: topic!,
                                )
                              : const MessageArchiveButtonPlaceholder(),
                      ],
                    ),
                  ),
                Expanded(
                  child: TopicChromeVisibility(
                    covered: controlsCovered,
                    child: ListenableBuilder(
                      listenable: viewport.progressPositionListenable,
                      builder: (context, _) {
                        final position = viewport.progressPosition;
                        if (position == null || totalPosts <= 1) {
                          return const SizedBox.shrink();
                        }
                        return Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(start: 8),
                            child: TopicProgressPopover(
                              controller: controller,
                              position: position,
                              total: totalPosts,
                              viewport: scrubViewport,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopicPostSelectionToolbar extends StatelessWidget {
  const _TopicPostSelectionToolbar({
    required this.siteUrl,
    required this.topic,
  });

  final String siteUrl;
  final TopicDetail topic;

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String action,
    bool destructive = false,
  }) async =>
      await showDiscourseAlertDialog<bool>(
        context: context,
        title: Text(title),
        description: Text(message),
        cancelLabel: Text(appL10n.cancel),
        actionLabel: Text(action),
        cancelResult: false,
        actionResult: true,
        actionKey: ValueKey('topic-selected-${action.toLowerCase()}-confirm'),
        actionVariant: destructive
            ? DButtonVariant.destructive
            : DButtonVariant.primary,
      ) ??
      false;

  Future<void> _delete(
    BuildContext context,
    ShellController controller,
    int count,
  ) async {
    final lease = controller.lifecycle.capture(siteUrl);
    final confirmed = await _confirm(
      context,
      title: appL10n.deleteSelectedPosts,
      message: appL10n.deleteSelected(count),
      action: appL10n.delete,
      destructive: true,
    );
    if (!confirmed || !context.mounted || !lease.isCurrent) return;
    final tab = ShellScope.tabOf(context);
    final destination = tab.currentContent?.destination.identity;
    final outcome = await controller.deleteSelectedTopicPosts(
      siteUrl,
      topic.id,
    );
    if (context.mounted) {
      showPostMutationFeedback(
        context,
        outcome,
        isCurrent: () =>
            lease.isCurrent &&
            tab.isCurrent &&
            tab.siteUrl == siteUrl &&
            tab.currentContent?.destination.identity == destination &&
            ShellScope.tabOf(context).tabId == tab.tabId,
      );
    }
  }

  Future<void> _merge(
    BuildContext context,
    ShellController controller,
    int count,
  ) async {
    final lease = controller.lifecycle.capture(siteUrl);
    final confirmed = await _confirm(
      context,
      title: appL10n.mergeSelectedPosts,
      message: appL10n.mergePostsByTheSameAuthorIntoOnePost((count).toString()),
      action: appL10n.merge,
    );
    if (!confirmed || !context.mounted || !lease.isCurrent) return;
    final tab = ShellScope.tabOf(context);
    final destination = tab.currentContent?.destination.identity;
    final outcome = await controller.mergeSelectedTopicPosts(siteUrl, topic.id);
    if (context.mounted) {
      showPostMutationFeedback(
        context,
        outcome,
        isCurrent: () =>
            lease.isCurrent &&
            tab.isCurrent &&
            tab.siteUrl == siteUrl &&
            tab.currentContent?.destination.identity == destination &&
            ShellScope.tabOf(context).tabId == tab.tabId,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ShellSelector<
      ({bool enabled, bool busy, List<Post> selected, bool anyLoaded})
    >(
      // This selector runs on every shell notification for every open
      // topic. Selection is off almost always, so nothing that walks the
      // post stream may run before that check, and the walk itself stops at
      // the first loaded post rather than counting them all.
      select: (controller) {
        final enabled = controller.topicPostSelectionEnabled(siteUrl, topic.id);
        if (!enabled) {
          return (
            enabled: false,
            busy: false,
            selected: const <Post>[],
            anyLoaded: false,
          );
        }
        return (
          enabled: true,
          busy: controller.topicPostSelectionWriteInFlight(siteUrl, topic.id),
          selected: controller.selectedTopicPosts(siteUrl, topic.id),
          anyLoaded: topic.stream.any(
            (id) => controller.store.read<Post>(siteUrl, id) != null,
          ),
        );
      },
      builder: (context, state, _) {
        if (!state.enabled) return const SizedBox.shrink();
        final controller = ShellScope.read(context);
        final selected = state.selected;
        final canDelete =
            selected.isNotEmpty && selected.every((post) => post.canDelete);
        final canMerge =
            selected.length > 1 &&
            canDelete &&
            selected.map((post) => post.username).toSet().length == 1;
        final canChangeOwner = controller.canChangeSelectedTopicPostOwner(
          siteUrl,
          topic.id,
        );
        final count = selected.length;
        final theme = Theme.of(context);
        return Material(
          key: const ValueKey('topic-selected-posts-toolbar'),
          color: theme.colorScheme.surfaceContainer,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: theme.shell.divider)),
            ),
            child: SizedBox(
              height: 52,
              child: _TopicPostSelectionViewport(
                child: Row(
                  children: [
                    if (state.busy) ...[
                      const SizedBox.square(dimension: 18, child: DSpinner()),
                      const SizedBox(width: 10),
                    ],
                    Text(
                      context.l10n.selectedTopicview(count),
                      key: const ValueKey('topic-selected-posts-count'),
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(width: 8),
                    DButton(
                      key: const ValueKey('topic-selected-posts-all'),
                      onPressed: state.busy || !state.anyLoaded
                          ? null
                          : () => controller.selectAllLoadedTopicPosts(
                              siteUrl,
                              topic.id,
                            ),
                      variant: DButtonVariant.ghost,
                      label: Text(context.l10n.selectAllLoaded),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-clear'),
                      onPressed: state.busy || selected.isEmpty
                          ? null
                          : () => controller.clearSelectedTopicPosts(
                              siteUrl,
                              topic.id,
                            ),
                      variant: DButtonVariant.ghost,
                      label: Text(context.l10n.clear),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-move'),
                      onPressed:
                          state.busy || selected.isEmpty || !topic.canMovePosts
                          ? null
                          : () => unawaited(
                              showTopicMovePosts(
                                context: context,
                                controller: controller,
                                siteUrl: siteUrl,
                                topic: topic,
                                selectedPosts: selected,
                              ),
                            ),
                      variant: DButtonVariant.ghost,
                      icon: const DIcon(DIcons.rightFromBracket),
                      label: Text(context.l10n.move),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-change-owner'),
                      onPressed: state.busy || !canChangeOwner
                          ? null
                          : () => unawaited(
                              showTopicChangeOwner(
                                context: context,
                                controller: controller,
                                siteUrl: siteUrl,
                                topicId: topic.id,
                                selectedPosts: selected,
                              ),
                            ),
                      variant: DButtonVariant.ghost,
                      icon: const DIcon(DIcons.user),
                      label: Text(context.l10n.changeOwner),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-merge'),
                      onPressed: state.busy || !canMerge
                          ? null
                          : () => unawaited(
                              _merge(context, controller, selected.length),
                            ),
                      variant: DButtonVariant.ghost,
                      icon: const DIcon(DIcons.layerGroup),
                      label: Text(context.l10n.merge),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-delete'),
                      onPressed: state.busy || !canDelete
                          ? null
                          : () => unawaited(
                              _delete(context, controller, selected.length),
                            ),
                      variant: DButtonVariant.ghost,
                      icon: const DIcon(DIcons.trashCan),
                      label: Text(context.l10n.delete),
                    ),
                    DButton(
                      key: const ValueKey('topic-selected-posts-cancel'),
                      onPressed: state.busy
                          ? null
                          : () => controller.setTopicPostSelectionEnabled(
                              siteUrl,
                              topic.id,
                              false,
                            ),
                      variant: DButtonVariant.ghost,
                      label: Text(context.l10n.cancel),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TopicPostSelectionViewport extends StatefulWidget {
  const _TopicPostSelectionViewport({required this.child});

  final Widget child;

  @override
  State<_TopicPostSelectionViewport> createState() =>
      _TopicPostSelectionViewportState();
}

class _TopicPostSelectionViewportState
    extends State<_TopicPostSelectionViewport> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DScrollViewport(
    controller: _scrollController,
    axis: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: widget.child,
  );
}

class TopicLoadingSkeleton extends StatelessWidget {
  const TopicLoadingSkeleton({super.key, required this.header});

  final DPageHeaderGeometry header;

  static const _patternHeight = 404.0;

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).shell.divider;

    final placeholders = TopicSkeletonReveal(
      child: DSkeletonRegion(
        expand: true,
        semanticsLabel: context.l10n.loadingTopic,
        color: skeletonFill(context),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final patternCount = constraints.hasBoundedHeight
                ? (constraints.maxHeight / _patternHeight).ceil()
                : 1;

            return ClipRect(
              child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: double.infinity,
                child: Column(
                  key: const ValueKey('topic-loading-skeleton-content'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < patternCount; index++) ...[
                      const _TopicPostSkeleton(
                        nameWidthFactor: 0.3,
                        lineWidths: [0.92, 0.72, 0.48],
                      ),
                      DSeparator(space: 1, color: divider),
                      const _TopicPostSkeleton(
                        nameWidthFactor: 0.22,
                        lineWidths: [0.72, 0.92, 0.3],
                      ),
                      DSeparator(space: 1, color: divider),
                      const Opacity(
                        opacity: 0.72,
                        child: _TopicPostSkeleton(
                          nameWidthFactor: 0.3,
                          lineWidths: [0.92, 0.48],
                          showFooter: false,
                        ),
                      ),
                      DSeparator(space: 1, color: divider),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    return ContentReadingLaneBox(
      child:
          DSheetPageBand.maybeOf(context)?.readerStart ==
              DSheetReaderStart.scrolled
          ? DSheetPageBand.followEdge(context, child: placeholders)
          : header.inset(placeholders, fullExtent: true),
    );
  }
}

class _TopicPostSkeleton extends StatelessWidget {
  const _TopicPostSkeleton({
    required this.nameWidthFactor,
    required this.lineWidths,
    this.showFooter = true,
  });

  final double nameWidthFactor;
  final List<double> lineWidths;
  final bool showFooter;

  @override
  Widget build(BuildContext context) {
    final post = Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const DSkeleton.circle(diameter: 32),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: nameWidthFactor,
                    child: const DSkeleton(height: 10),
                  ),
                ),
              ),
              const DSkeleton(width: 36, height: 7),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 13, bottom: 12),
            child: Column(
              children: [
                for (var index = 0; index < lineWidths.length; index++) ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: lineWidths[index],
                      child: const DSkeleton(height: 9),
                    ),
                  ),
                  if (index < lineWidths.length - 1) const SizedBox(height: 8),
                ],
              ],
            ),
          ),
          if (showFooter)
            const Row(
              children: [
                DSkeleton.circle(diameter: 14),
                SizedBox(width: 12),
                DSkeleton.circle(diameter: 14),
                SizedBox(width: 12),
                DSkeleton(width: 42, height: 7),
              ],
            ),
        ],
      ),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: TopicView.minimumPostHeight),
      child: post,
    );
  }
}

class _TopicViewHeader extends StatelessWidget {
  const _TopicViewHeader({
    required this.title,
    required this.siteUrl,
    required this.canReturnToSidebar,
    this.route,
    this.topic,
    this.isConnected = false,
    this.bookmarkBusy = false,
    this.sidebarVisible = false,
    this.onToggleSidebar,
    this.inbox = false,
    this.keepTopicListOpen = false,
    this.registry = PluginRegistry.empty,
  });

  final bool inbox;
  final bool keepTopicListOpen;
  final PluginRegistry registry;
  final String title;
  final String? siteUrl;
  final bool canReturnToSidebar;
  final ContentRoute? route;
  final TopicDetail? topic;
  final bool isConnected;
  final bool bookmarkBusy;
  final bool sidebarVisible;
  final VoidCallback? onToggleSidebar;

  @override
  Widget build(BuildContext context) {
    if (inbox) {
      return TopicInboxHeader(
        title: this.topic?.displayTitle ?? title,
        siteUrl: this.siteUrl,
        topic: this.topic,
        route: route,
        canReturnToSidebar: canReturnToSidebar,
        keepTopicListOpen: keepTopicListOpen,
        registry: registry,
      );
    }
    final theme = Theme.of(context);
    final controller = ShellScope.read(context);
    final titleStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final topic = this.topic;
    final siteUrl = this.siteUrl;
    final topicFlags = topic == null || siteUrl == null
        ? const <PostFlagType>[]
        : controller.availableTopicFlagTypes(siteUrl, topic);
    return Container(
      key: const ValueKey('topic-content-header'),
      height: shellHeaderHeight,
      padding: const EdgeInsets.only(left: 8, right: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.shell.divider)),
      ),
      child: Row(
        children: [
          DButton.iconOnly(
            onPressed: () =>
                controller.handleBack(canReturnToSidebar: canReturnToSidebar),
            icon: const DIcon(DIcons.arrowLeft),
            tooltip: context.l10n.back,
            variant: DButtonVariant.ghost,
            size: DButtonSize.small,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: topic?.canEdit == true && siteUrl != null
                      ? InlineTopicTitleEditor(
                          key: const ValueKey('topic-header-title'),
                          title: topic!.title,
                          localizedTitle: topic.localizedTitle,
                          siteUrl: siteUrl,
                          style: titleStyle,
                          onSave: (title, {required originalTitle}) =>
                              controller.saveTopicTitle(
                                siteUrl: siteUrl,
                                topicId: topic.id,
                                title: title,
                                originalTitle: originalTitle,
                              ),
                        )
                      : DTooltip(
                          message: title,
                          child: siteUrl == null
                              ? Text(
                                  title,
                                  key: const ValueKey('topic-header-title'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle,
                                )
                              : TopicTitle(
                                  title,
                                  key: const ValueKey('topic-header-title'),
                                  siteUrl: siteUrl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle,
                                ),
                        ),
                ),
                if (topic != null && siteUrl != null) ...[
                  const SizedBox(width: 4),
                  TopicStatusButton(
                    siteUrl: siteUrl,
                    topic: topic,
                    topicFlags: topicFlags,
                  ),
                ],
              ],
            ),
          ),
          if (topic != null &&
              siteUrl != null &&
              controller.currentInstance?.user != null) ...[
            const SizedBox(width: 8),
            TopicBookmarkButton(
              siteUrl: siteUrl,
              topic: topic,
              busy: bookmarkBusy,
            ),
          ],
          if (topic != null && siteUrl != null && isConnected) ...[
            SizedBox(width: controller.currentInstance?.user != null ? 4 : 8),
            TopicNotificationLevelButton(siteUrl: siteUrl, topic: topic),
          ],
          if (onToggleSidebar case final onPressed?) ...[
            const SizedBox(width: 4),
            _TopicSidebarToggle(
              sidebarVisible: sidebarVisible,
              onPressed: onPressed,
            ),
          ],
        ],
      ),
    );
  }
}

class _TopicSidebarPanel extends StatelessWidget {
  const _TopicSidebarPanel({
    required this.siteUrl,
    required this.topic,
    required this.recommendations,
    required this.loading,
    required this.selected,
    required this.onSelected,
    this.onCollapsed,
    required this.route,
    required this.registry,
    this.width = dockedWidth,
  }) : assert(recommendations == null || siteUrl != null);

  static const double dockedWidth = 344;
  static const double minimumPostWidth = 640;
  static const double minimumPinnedViewportWidth =
      dockedWidth + minimumPostWidth;

  final String? siteUrl;
  final TopicDetail? topic;
  final TopicRecommendations? recommendations;
  final bool loading;
  final TopicRecommendationSourceId selected;
  final ValueChanged<TopicRecommendationSourceId> onSelected;
  final VoidCallback? onCollapsed;
  final ContentRoute? route;
  final PluginRegistry registry;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      key: const ValueKey('topic-sidebar-panel'),
      width: width,
      child: DecoratedBox(
        key: const ValueKey('topic-sidebar-surface'),
        decoration: BoxDecoration(
          color: ForumWindowBackground.surfaceColor(context, theme.shell.panel),
          border: Border(left: BorderSide(color: theme.shell.divider)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('topic-sidebar-scroll-view'),
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _TopicSidebarActions(
                      siteUrl: siteUrl,
                      topic: topic,
                      registry: registry,
                      onCollapsed: onCollapsed,
                    ),
                    if (topic case final topic? when siteUrl != null)
                      _TopicPropertiesCard(
                        siteUrl: siteUrl!,
                        topic: topic,
                        route: route,
                        registry: registry,
                      ),
                    if (recommendations?.isNotEmpty == true || loading) ...[
                      _TopicSidebarCard(
                        key: const ValueKey('topic-more-topics-card'),
                        showBottomDivider: false,
                        child: switch (recommendations) {
                          final recommendations? => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  13,
                                  14,
                                  8,
                                ),
                                child: Text(
                                  context.l10n.moreTopics,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              _MoreTopics(
                                key: const ValueKey(
                                  'topic-sidebar-more-topics-list',
                                ),
                                siteUrl: siteUrl!,
                                recommendations: recommendations,
                                selected: selected,
                                onSelected: onSelected,
                                topPadding: 0,
                              ),
                            ],
                          ),
                          null => const _MoreTopicsLoadingSkeleton(),
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicSidebarActions extends StatelessWidget {
  const _TopicSidebarActions({
    required this.siteUrl,
    required this.topic,
    required this.registry,
    this.onCollapsed,
  });

  final String? siteUrl;
  final TopicDetail? topic;
  final PluginRegistry registry;
  final VoidCallback? onCollapsed;

  @override
  Widget build(BuildContext context) {
    final topic = this.topic;
    final siteUrl = this.siteUrl;
    final theme = Theme.of(context);
    final secondaryActions = topic == null || siteUrl == null
        ? const <Widget>[]
        : <Widget>[
            if (ShellTitleBar.columnsCarryUserMenu) ...[
              ...registry.shellHeaderActions(
                context,
                surface: PluginHeaderSurface.content,
                compact: MediaQuery.sizeOf(context).width < 768,
                ringColor: theme.shell.panel,
              ),
              UserMenuButton(
                ringColor: theme.shell.panel,
                presentation: UserMenuPresentation.notifications,
              ),
            ],
          ];
    if (onCollapsed == null && secondaryActions.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onCollapsed != null)
            Row(
              children: [
                const Spacer(),
                if (onCollapsed case final onPressed?) ...[
                  const SizedBox(width: 4),
                  _TopicSidebarToggle(
                    sidebarVisible: true,
                    onPressed: onPressed,
                  ),
                ],
              ],
            ),
          if (secondaryActions.isNotEmpty) ...[
            if (onCollapsed != null) const SizedBox(height: 8),
            Row(children: secondaryActions),
          ],
        ],
      ),
    );
  }
}

class _TopicSidebarToggle extends StatelessWidget {
  const _TopicSidebarToggle({
    required this.sidebarVisible,
    required this.onPressed,
  });

  final bool sidebarVisible;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => DButton.iconOnly(
    key: const ValueKey('topic-sidebar-toggle'),
    onPressed: onPressed,
    icon: _TopicSidebarIcon(sidebarVisible: sidebarVisible),
    tooltip: sidebarVisible
        ? context.l10n.hideTopicSidebar
        : context.l10n.showTopicSidebar,
    variant: DButtonVariant.ghost,
    size: DButtonSize.small,
  );
}

class _TopicSidebarIcon extends StatelessWidget {
  const _TopicSidebarIcon({required this.sidebarVisible});

  final bool sidebarVisible;

  @override
  Widget build(BuildContext context) {
    final color = sidebarVisible
        ? Theme.of(context).colorScheme.onSurface
        : IconTheme.of(context).color ?? const Color(0xFF000000);
    return SizedBox(
      key: const ValueKey('topic-sidebar-icon'),
      width: 16,
      height: 14,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: color, width: 1.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          Positioned(
            key: ValueKey(
              sidebarVisible
                  ? 'topic-sidebar-icon-open'
                  : 'topic-sidebar-icon-closed',
            ),
            top: sidebarVisible ? 1.5 : 3,
            right: sidebarVisible ? 4 : 3,
            bottom: sidebarVisible ? 1.5 : 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1),
              ),
              child: SizedBox(width: sidebarVisible ? 1.5 : 3),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicPropertiesCard extends StatelessWidget {
  const _TopicPropertiesCard({
    required this.siteUrl,
    required this.topic,
    required this.route,
    required this.registry,
  });

  final String siteUrl;
  final TopicDetail topic;
  final ContentRoute? route;
  final PluginRegistry registry;

  @override
  Widget build(BuildContext context) =>
      ShellSelector<({TopicCategory? category, TopicCategory? parent})>(
        select: (controller) {
          final category = controller.categoryFor(
            topic.categoryId,
            siteUrl: siteUrl,
          );
          return (
            category: category,
            parent: controller.categoryFor(
              category?.parentCategoryId,
              siteUrl: siteUrl,
            ),
          );
        },
        builder: (context, taxonomy, _) =>
            _build(context, taxonomy.category, taxonomy.parent),
      );

  Widget _build(
    BuildContext context,
    TopicCategory? category,
    TopicCategory? parentCategory,
  ) {
    final controller = ShellScope.read(context);
    final propertiesRebuildOn = registry.topicPropertiesRebuildOn(
      context,
      siteUrl,
      topic,
    );

    Widget properties() {
      final pluginSections = registry.topicProperties(context, siteUrl, topic);
      final inlineSections = pluginSections
          .where(
            (section) => section.layout == TopicPropertySectionLayout.inline,
          )
          .toList(growable: false);
      final standaloneSections = pluginSections
          .where(
            (section) =>
                section.layout == TopicPropertySectionLayout.standalone,
          )
          .toList(growable: false);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TopicSidebarCard(
            key: const ValueKey('topic-properties-card'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(
                children: [
                  TopicCategoryMenuAnchor(
                    siteUrl: siteUrl,
                    topicId: topic.id,
                    categoryId: topic.categoryId,
                    enabled: topic.canEdit,
                    builder: (context, open, saving, _) => TopicPropertyRow(
                      key: const ValueKey('topic-sidebar-category-property'),
                      label: context.l10n.category,
                      alignLabelToControl: true,
                      child: TopicCategoryValue(
                        valueKey: const ValueKey('topic-sidebar-category'),
                        label: category == null
                            ? route?.subtitle ?? context.l10n.uncategorized
                            : controller.topicCategoryPathLabel(
                                category,
                                siteUrl: siteUrl,
                              ),
                        category: category,
                        parentCategory: parentCategory,
                        siteUrl: siteUrl,
                        color: category == null
                            ? route?.color
                            : Color(category.colorValue),
                        colorKey: const ValueKey(
                          'topic-sidebar-category-color',
                        ),
                        actionKey: const ValueKey(
                          'topic-sidebar-category-action',
                        ),
                        parentActionKey: const ValueKey(
                          'topic-sidebar-parent-category-action',
                        ),
                        editActionKey: const ValueKey(
                          'topic-sidebar-category-edit-action',
                        ),
                        editIconKey: const ValueKey(
                          'topic-sidebar-category-edit-indicator',
                        ),
                        saving: saving,
                        onNavigate: category == null
                            ? null
                            : () => controller.openCategory(
                                category,
                                siteUrl: siteUrl,
                              ),
                        onParentNavigate: parentCategory == null
                            ? null
                            : () => controller.openCategory(
                                parentCategory,
                                siteUrl: siteUrl,
                              ),
                        onEdit: open,
                      ),
                    ),
                  ),
                  TopicTagMenuAnchor(
                    siteUrl: siteUrl,
                    topicId: topic.id,
                    categoryId: topic.categoryId,
                    tags: topic.tags,
                    enabled: topic.canEditTags,
                    onTagNavigate: (tag, {newTab = false, panel}) =>
                        controller.openTopicTag(
                          tag,
                          siteUrl: siteUrl,
                          privateMessage: topic.privateMessage,
                          newTab: newTab,
                          panel: panel,
                        ),
                    builder: (context, openMenu, saving) => TopicPropertyRow(
                      key: const ValueKey('topic-sidebar-tags-property'),
                      label: context.l10n.tags,
                      child: TopicTagsValue(
                        tags: topic.tags,
                        saving: saving,
                        onTagNavigate: (tag, {newTab = false, panel}) =>
                            controller.openTopicTag(
                              tag,
                              siteUrl: siteUrl,
                              privateMessage: topic.privateMessage,
                              newTab: newTab,
                              panel: panel,
                            ),
                        onEdit: openMenu,
                        tagKey: (tag) =>
                            ValueKey(('topic-sidebar-tag', tag.name)),
                        addKey: const ValueKey('topic-sidebar-add-tag'),
                        addIconKey: const ValueKey(
                          'topic-sidebar-tags-edit-indicator',
                        ),
                      ),
                    ),
                  ),
                  for (final section in inlineSections)
                    TopicPropertyRow(
                      label: section.label,
                      child: section.values.isEmpty
                          ? _EmptyTopicProperty(context.l10n.none)
                          : Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: section.values,
                            ),
                    ),
                ],
              ),
            ),
          ),
          for (final section in standaloneSections)
            _TopicStandalonePropertyCard(section: section),
        ],
      );
    }

    return propertiesRebuildOn == null
        ? properties()
        : ListenableBuilder(
            listenable: propertiesRebuildOn,
            builder: (context, _) => properties(),
          );
  }
}

class _TopicStandalonePropertyCard extends StatelessWidget {
  const _TopicStandalonePropertyCard({required this.section});

  final TopicPropertySection section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = _TopicSidebarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (section.showHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 8),
              child: Text(
                section.label,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(14, section.showHeader ? 0 : 8, 14, 8),
            child: section.values.isEmpty
                ? _EmptyTopicProperty(context.l10n.none)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (
                        var index = 0;
                        index < section.values.length;
                        index++
                      ) ...[
                        if (index > 0) const SizedBox(height: 6),
                        section.values[index],
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
    if (section.showHeader) return card;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: section.label,
      child: card,
    );
  }
}

class _TopicSidebarCard extends StatelessWidget {
  const _TopicSidebarCard({
    super.key,
    required this.child,
    this.showBottomDivider = true,
  });

  final Widget child;
  final bool showBottomDivider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: showBottomDivider
            ? Border(bottom: BorderSide(color: theme.shell.divider))
            : null,
      ),
      child: child,
    );
  }
}

class _EmptyTopicProperty extends StatelessWidget {
  const _EmptyTopicProperty(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: Theme.of(context).textTheme.labelMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _MoreTopicsLoadingSkeleton extends StatelessWidget {
  const _MoreTopicsLoadingSkeleton();

  static const double _headingHeight = 48;
  static const int _rowCount = 4;

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).shell.divider;

    return DSkeletonRegion(
      expand: true,
      key: const ValueKey('topic-recommendations-loading-skeleton'),
      semanticsLabel: context.l10n.loadingMoreTopics,
      color: skeletonFill(context, on: SkeletonSurface.panel),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(
            height: _headingHeight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: DSkeleton(width: 72, height: 10),
              ),
            ),
          ),
          for (var index = 0; index < _rowCount; index++) ...[
            if (index > 0) DSeparator(space: 1, color: divider),
            _MoreTopicsSkeletonRow(index: index),
          ],
        ],
      ),
    );
  }
}

class _MoreTopicsSkeletonRow extends StatelessWidget {
  const _MoreTopicsSkeletonRow({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final (titleWidth, metadataWidth) = switch (index % 4) {
      0 => (0.78, 0.54),
      1 => (0.62, 0.42),
      2 => (0.88, 0.64),
      _ => (0.7, 0.48),
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: TopicListRow.minimumHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FractionallySizedBox(
              widthFactor: titleWidth,
              child: const DSkeleton(height: 11),
            ),
            const SizedBox(height: 8),
            FractionallySizedBox(
              widthFactor: metadataWidth,
              child: const DSkeleton(height: 8),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreTopics extends StatelessWidget {
  const _MoreTopics({
    super.key,
    required this.siteUrl,
    required this.recommendations,
    required this.selected,
    required this.onSelected,
    this.topPadding = 20,
    this.inbox = false,
    this.showTitle = false,
  });

  final String siteUrl;
  final TopicRecommendations recommendations;
  final TopicRecommendationSourceId selected;
  final ValueChanged<TopicRecommendationSourceId> onSelected;
  final double topPadding;
  final bool inbox;
  final bool showTitle;

  TopicRecommendationSource _effectiveSelection(
    List<TopicRecommendationSource> available,
  ) {
    for (final source in available) {
      if (source.id == selected) return source;
    }
    return available.first;
  }

  @override
  Widget build(BuildContext context) {
    final available = [
      for (final source in recommendations.sources)
        if (source.topics.isNotEmpty) source,
    ];
    if (available.isEmpty) return const SizedBox.shrink();
    final selection = _effectiveSelection(available);

    return Padding(
      padding: EdgeInsets.only(top: topPadding, bottom: showTitle ? 8 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTitle || available.length > 1)
            TopicMoreTopicsHeading(
              showTitle: showTitle,
              tabs: available.length <= 1
                  ? null
                  : DReferenceTextScale(
                      child: DToggleGroup<TopicRecommendationSourceId>(
                        key: const ValueKey('topic-recommendations-switch'),
                        values: [selection.id],
                        onChanged: (values) => onSelected(values.single),
                        allowEmptySelection: false,
                        inset: true,
                        size: DToggleSize.segment,
                        semanticLabel: context.l10n.moreTopics,
                        items: [
                          for (final source in available)
                            DToggleGroupItem(
                              value: source.id,
                              child: Text(
                                source.label,
                                key: ValueKey(
                                  'topic-recommendations-tab-${source.id.value}',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          // Switching to a shorter source must not shrink the scroll extent
          // under a reader parked at the end, which would pull the content.
          _GrowOnlyHeight(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (
                  var index = 0;
                  index < selection.topics.length;
                  index++
                ) ...[
                  TopicListRow(
                    topic: selection.topics[index],
                    nextTopic: index + 1 < selection.topics.length
                        ? selection.topics[index + 1]
                        : null,
                    closedRuleAbove: index > 0,
                    closedRuleBelow: index + 1 < selection.topics.length,
                    siteUrl: siteUrl,
                    onTap: inbox
                        ? () => ShellScope.read(
                            context,
                          ).openTopicFromList(selection.topics[index])
                        : null,
                  ),
                  if (index < selection.topics.length - 1)
                    TopicListSeparator(
                      topic: selection.topics[index],
                      nextTopic: selection.topics[index + 1],
                      siteUrl: siteUrl,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether a reply's HTML builds after the frame that first builds the reply,
/// and the height the reply holds until then. See `_bodyStaging`.
typedef _PostBodyStaging = ({bool followsFrame, double? reservedHeight});

const _PostBodyStaging _bodyAtOnce = (
  followsFrame: false,
  reservedHeight: null,
);

class _TopicPostItem extends StatefulWidget {
  const _TopicPostItem({
    super.key,
    required this.postId,
    required this.topicId,
    required this.post,
    required this.retention,
    required this.animatedPostIds,

    required this.viewportState,
    required this.retainedMinimumHeight,
    required this.day,
    required this.showDayDivider,
    required this.timeGapDays,
    required this.firstUnread,
    required this.unreadFromHere,
    required this.onDayTap,
    required this.gapBefore,
    required this.gapAfter,
    required this.expandGapBefore,
    required this.expandGapAfter,
    required this.onAttach,
    required this.onDetach,
    required this.onBodyComplete,
    required this.bodyStaging,
    required this.child,
  });

  final int postId;
  final int topicId;
  final ValueListenable<Post?> post;
  final TopicPostRetention retention;
  final ValueListenable<Set<int>> animatedPostIds;

  final TopicViewportListenable viewportState;
  final double? retainedMinimumHeight;
  final DateTime? day;
  final bool showDayDivider;
  final int? timeGapDays;
  final bool firstUnread;

  /// The posts from the last-visit marker to the topic's end.
  final int? unreadFromHere;
  final VoidCallback? onDayTap;
  final List<int> gapBefore;
  final List<int> gapAfter;
  final Future<void> Function() expandGapBefore;
  final Future<void> Function() expandGapAfter;
  final void Function(int postId, BuildContext context) onAttach;
  final void Function(int postId, BuildContext context, bool bodyComplete)
  onDetach;
  final VoidCallback onBodyComplete;

  /// Read once, when the reply is first built.
  final _PostBodyStaging bodyStaging;
  final Widget child;

  @override
  State<_TopicPostItem> createState() => _TopicPostItemState();
}

class _TopicPostItemState extends State<_TopicPostItem>
    with AutomaticKeepAliveClientMixin {
  double? _retainedMinimumHeight;
  bool _releaseScheduled = false;
  bool _keepAliveUpdateScheduled = false;
  final _mountingBodies = <Future<void>>{};
  final _mountingLayouts = <Future<void>>{};
  late final bool _bodyFollowsFrame;
  bool _releaseHeightWithBody = false;

  bool get bodyComplete => _mountingBodies.isEmpty;

  bool initialLayoutReady({required bool restoreWithinPost}) =>
      restoreWithinPost ? bodyComplete : _mountingLayouts.isEmpty;

  @override
  bool get wantKeepAlive => widget.retention.contains(context);

  void _scheduleKeepAliveUpdate() {
    if (_keepAliveUpdateScheduled) return;
    _keepAliveUpdateScheduled = true;
    // AutomaticKeepAlive applies a newly mounted child's parent data at the
    // end of the frame. Do not release its handle before that callback runs.
    scheduleMicrotask(() {
      _keepAliveUpdateScheduled = false;
      if (mounted) updateKeepAlive();
    });
  }

  void _updateRetention() {
    final html = widget.post.value?.cooked ?? '';
    widget.retention.retain(
      context,
      html.length,
      large: CookedHtml.buildsAsynchronously(html),
    );
  }

  @override
  void initState() {
    super.initState();
    _updateRetention();
    widget.retention.addListener(_scheduleKeepAliveUpdate);
    widget.post.addListener(_updateRetention);
    _retainedMinimumHeight = widget.retainedMinimumHeight;
    _bodyFollowsFrame = widget.bodyStaging.followsFrame;
    if (widget.bodyStaging.reservedHeight case final height?) {
      _retainedMinimumHeight = math.max(_retainedMinimumHeight ?? 0, height);
      _releaseHeightWithBody = true;
    }
    widget.onAttach(widget.postId, context);
  }

  @override
  void didUpdateWidget(_TopicPostItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.retention != widget.retention ||
        oldWidget.post != widget.post) {
      oldWidget.retention.removeListener(_scheduleKeepAliveUpdate);
      oldWidget.retention.release(context);
      oldWidget.post.removeListener(_updateRetention);
      _updateRetention();
      widget.retention.addListener(_scheduleKeepAliveUpdate);
      widget.post.addListener(_updateRetention);
      _scheduleKeepAliveUpdate();
    }
    if (oldWidget.postId == widget.postId) {
      if (oldWidget.retainedMinimumHeight != widget.retainedMinimumHeight) {
        _retainedMinimumHeight = widget.retainedMinimumHeight;
        _releaseScheduled = false;
      }
      return;
    }
    oldWidget.onDetach(oldWidget.postId, context, _mountingBodies.isEmpty);
    _retainedMinimumHeight = widget.retainedMinimumHeight;
    _releaseScheduled = false;
    widget.onAttach(widget.postId, context);
  }

  @override
  void dispose() {
    widget.retention.removeListener(_scheduleKeepAliveUpdate);
    widget.retention.release(context);
    widget.post.removeListener(_updateRetention);
    widget.onDetach(widget.postId, context, _mountingBodies.isEmpty);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final day = widget.day;
    final child = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.gapBefore.isNotEmpty)
          _PostGap(
            key: const ValueKey('post-gap-before'),
            count: widget.gapBefore.length,
            onExpand: widget.expandGapBefore,
          ),
        if (day != null &&
            (widget.showDayDivider ||
                !ShellScope.read(context).mobileNavigationEnabled))
          ListenableBuilder(
            listenable: widget.viewportState.floatingDayListenable,
            child: StreamDaySeparator(
              key: ValueKey(('topic-day', day)),
              day: day,
              showDivider: widget.showDayDivider,
              onTap: widget.onDayTap!,
            ),
            builder: (context, child) {
              final hidden = widget.viewportState.floatingDay == day;
              return IgnorePointer(
                ignoring: hidden,
                child: Opacity(opacity: hidden ? 0 : 1, child: child),
              );
            },
          ),
        if (widget.firstUnread)
          LastVisitNotice(
            key: ValueKey('topic-last-visit-${widget.postId}'),
            count: widget.unreadFromHere,
          ),
        if (widget.timeGapDays case final daysSince?)
          TimeGapNotice(
            key: ValueKey(('topic-time-gap', widget.postId)),
            daysSince: daysSince,
          ),
        ValueListenableBuilder<Set<int>>(
          valueListenable: widget.animatedPostIds,
          child: HtmlBodyTiming(
            followsFrame: _bodyFollowsFrame,
            child: widget.child,
          ),
          builder: (context, visible, child) => TickerMode(
            enabled: visible.contains(widget.postId),
            child: child!,
          ),
        ),
        if (widget.gapAfter.isNotEmpty)
          _PostGap(
            key: const ValueKey('post-gap-after'),
            count: widget.gapAfter.length,
            onExpand: widget.expandGapAfter,
          ),
      ],
    );
    final retainedMinimumHeight = _retainedMinimumHeight;
    return NotificationListener<HtmlBodyMountingNotification>(
      onNotification: (notification) {
        final completion = notification.completion;
        _mountingBodies.add(completion);
        if (notification.layoutPending) _mountingLayouts.add(completion);
        unawaited(
          completion.whenComplete(() {
            _mountingBodies.remove(completion);
            _mountingLayouts.remove(completion);
            if (!mounted || !bodyComplete) return;
            widget.onBodyComplete();
            // A remeasured body may differ from the height it held, as after
            // an edit; it takes its own height once it has landed.
            if (_releaseHeightWithBody) {
              _releaseHeightWithBody = false;
              _releaseRetainedMinimumHeight();
            }
          }),
        );
        return true;
      },
      child: _RetainedMinimumHeight(
        minimumHeight: retainedMinimumHeight ?? 0,

        onNaturalHeightRestored: retainedMinimumHeight == null
            ? null
            : _releaseRetainedMinimumHeight,
        child: child,
      ),
    );
  }

  void _releaseRetainedMinimumHeight() {
    if (_releaseScheduled || _mountingBodies.isNotEmpty) return;
    _releaseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mountingBodies.isNotEmpty) {
        _releaseScheduled = false;
        return;
      }
      setState(() {
        _retainedMinimumHeight = null;
        _releaseScheduled = false;
      });
    });
  }
}

class _PostGap extends StatefulWidget {
  const _PostGap({super.key, required this.count, required this.onExpand});

  final int count;
  final Future<void> Function() onExpand;

  @override
  State<_PostGap> createState() => _PostGapState();
}

class _PostGapState extends State<_PostGap> {
  bool _loading = false;

  String get _label => widget.count == 1
      ? appL10n.view1HiddenReply
      : appL10n.viewHiddenReplies((widget.count).toString());

  Future<void> _expand() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      await widget.onExpand();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return DSkeletonRegion(
        semanticsLabel: context.l10n.loadingMorePosts,
        color: skeletonFill(context),
        child: const DItem(
          size: DItemSize.sm,
          children: [
            DItemContent(children: [DSkeleton(width: 160, height: 12)]),
          ],
        ),
      );
    }
    final label = _label;

    return DItem(
      size: DItemSize.sm,
      semanticLabel: label,
      onPressed: _loading ? null : _expand,
      children: [
        DItemContent(
          children: [
            ExcludeSemantics(
              child: Text(
                label.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EarlierPostsRow extends StatelessWidget {
  const _EarlierPostsRow({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) => loading
      ? _TopicPaginationSkeleton(
          key: const ValueKey('topic-loading-earlier-skeleton'),
          semanticsLabel: context.l10n.loadingEarlierPosts,
          nameWidthFactor: 0.22,
          lineWidthFactor: 0.72,
        )
      : const SizedBox(height: 68);
}

class _StoredPost extends StatefulWidget {
  const _StoredPost({
    required this.siteUrl,
    required this.topic,
    required this.postId,
    required this.summary,
    required this.summaryLoading,
    required this.readTimeWordCount,
    required this.keyboardSelection,
    this.layout = TopicPostLayout.standard,
    this.contentExpanded = true,
    this.enableDoubleTapReaction = true,
    this.authorBadges = const [],
    this.leading,
    this.bodyLeading,
    this.footerLeading,
    this.onBodyPressed,
    this.bodyActionLabel,
  });

  final String siteUrl;
  final TopicDetail topic;
  final int postId;
  final TopicPostLayout layout;
  final bool contentExpanded;
  final bool enableDoubleTapReaction;
  final List<Widget> authorBadges;
  final Widget? leading;
  final Widget? bodyLeading;
  final Widget? footerLeading;
  final VoidCallback? onBodyPressed;
  final String? bodyActionLabel;
  final bool summary;
  final bool summaryLoading;
  final int readTimeWordCount;
  final ValueListenable<int?> keyboardSelection;

  @override
  State<_StoredPost> createState() => _StoredPostState();

  Object get contentKey => (
    siteUrl,
    _PostFacingTopic(topic),
    postId,
    summary,
    summaryLoading,
    readTimeWordCount,
    keyboardSelection,
    layout,
    contentExpanded,
    enableDoubleTapReaction,
    authorBadges,
    leading,
    bodyLeading,
    footerLeading,
    onBodyPressed,
    bodyActionLabel,
  );
}

/// A topic as its post tiles compare it. Upstream publishes `stats` after each
/// like and reply, and only the topic map shows those figures, so they do not
/// rebuild a tile and the map listens to the stored topic itself.
final class _PostFacingTopic {
  const _PostFacingTopic(this.topic);

  final TopicDetail topic;

  @override
  bool operator ==(Object other) =>
      other is _PostFacingTopic && topic.hasSamePostFacingFields(other.topic);

  @override
  int get hashCode => topic.id.hashCode;
}

class _StoredPostState extends State<_StoredPost> {
  Widget? _content;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _content = null;
  }

  @override
  void didUpdateWidget(_StoredPost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentKey != widget.contentKey) _content = null;
  }

  @override
  Widget build(BuildContext context) => _content ??= _buildContent(context);

  // Paging replaces the sliver delegate to expose new rows. The existing
  // replies keep their content widgets, including HTML, selection and actions.
  // Entity listeners and inherited theme/plugin dependencies still update them.
  Widget _buildContent(BuildContext context) {
    final siteUrl = widget.siteUrl;
    final topic = widget.topic;
    final postId = widget.postId;
    final summary = widget.summary;
    final summaryLoading = widget.summaryLoading;
    final readTimeWordCount = widget.readTimeWordCount;
    final keyboardSelection = widget.keyboardSelection;
    return ValueListenableBuilder<Post?>(
      valueListenable: ShellScope.identityOf(context).postRef(siteUrl, postId),
      builder: (context, post, _) {
        // Gone for good — deleted outright rather than soft-deleted — in the
        // frame before the stream that named it is rewritten without it.
        if (post == null) return const SizedBox.shrink();
        final registry =
            PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty;
        final isSmallAction =
            post.isSmallAction || registry.isSmallAction(post);
        final standaloneSmallAction =
            isSmallAction && widget.layout == TopicPostLayout.standard;
        final content = standaloneSmallAction
            ? PostActions(
                siteUrl: siteUrl,
                post: post,
                child: SmallActionTile(post: post, siteUrl: siteUrl),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListenableBuilder(
                    listenable: registry.postAuthorDecorationsListenable(
                      context,
                      siteUrl,
                      post,
                    ),
                    builder: (context, _) => _PostTile(
                      siteUrl: siteUrl,
                      topic: topic,
                      post: post,
                      layout: widget.layout,
                      contentExpanded: widget.contentExpanded,
                      enableDoubleTapReaction: widget.enableDoubleTapReaction,
                      authorBadges: [
                        ...widget.authorBadges,
                        ...registry.postAuthorDecorations(
                          context,
                          siteUrl,
                          post,
                        ),
                      ],
                      beforeAuthorName: registry.postAuthorDecorations(
                        context,
                        siteUrl,
                        post,
                        placement: PostAuthorDecorationPlacement.beforeName,
                      ),
                      afterAvatar: registry.postAuthorDecorations(
                        context,
                        siteUrl,
                        post,
                        placement: PostAuthorDecorationPlacement.afterAvatar,
                      ),
                      leading: widget.leading,
                      bodyLeading: widget.bodyLeading,
                      footerLeading: widget.footerLeading,
                      onBodyPressed: widget.onBodyPressed,
                      bodyActionLabel: widget.bodyActionLabel,
                    ),
                  ),
                  if (post.postNumber == 1 &&
                      widget.layout == TopicPostLayout.standard)
                    ValueListenableBuilder<TopicDetail?>(
                      valueListenable: ShellScope.identityOf(
                        context,
                      ).store.ref<TopicDetail>(siteUrl, topic.id),
                      builder: (context, held, _) => _TopicMap(
                        siteUrl: siteUrl,
                        topic: held ?? topic,
                        summary: summary,
                        summaryLoading: summaryLoading,
                        readTimeWordCount: readTimeWordCount,
                      ),
                    ),
                ],
              );
        return ValueListenableBuilder<int?>(
          valueListenable: keyboardSelection,
          builder: (context, selectedId, child) => KeyboardSelection(
            key: ValueKey('topic-post-keyboard-${post.id}'),
            selected: selectedId == post.id,
            child: child!,
          ),
          child: KeyedSubtree(
            key: ValueKey('topic-post-highlight-${post.id}'),
            child:
                standaloneSmallAction ||
                    widget.layout == TopicPostLayout.headerOnly
                ? ShellSelector<bool>(
                    select: (controller) => controller.isTopicPostHighlighted(
                      siteUrl,
                      topic.id,
                      post.postNumber,
                    ),
                    builder: (context, highlighted, _) => DCard(
                      duration: DMotion.duration(context, DMotion.change),
                      spacing: 0,
                      borderColor: highlighted
                          ? DTokens.of(context).primary.withValues(alpha: .65)
                          : Colors.transparent,
                      backgroundColor: Colors.transparent,
                      child: content,
                    ),
                  )
                : content,
          ),
        );
      },
    );
  }
}

class _PostTile extends StatefulWidget {
  const _PostTile({
    required this.siteUrl,
    required this.topic,
    required this.post,
    this.layout = TopicPostLayout.standard,
    this.contentExpanded = true,
    this.enableDoubleTapReaction = true,
    this.authorBadges = const [],
    this.beforeAuthorName = const [],
    this.afterAvatar = const [],
    this.leading,
    this.bodyLeading,
    this.footerLeading,
    this.onBodyPressed,
    this.bodyActionLabel,
  });

  final String siteUrl;
  final TopicDetail topic;
  final Post post;
  final TopicPostLayout layout;
  final bool contentExpanded;
  final bool enableDoubleTapReaction;
  final List<Widget> authorBadges;
  final List<Widget> beforeAuthorName, afterAvatar;
  final Widget? leading;
  final Widget? bodyLeading;
  final Widget? footerLeading;
  final VoidCallback? onBodyPressed;
  final String? bodyActionLabel;

  @override
  State<_PostTile> createState() => _PostTileState();
}

class _PostTileState extends State<_PostTile> {
  bool _linksExpanded = false;

  late final bool _bodyFollowsFrame;

  @override
  void initState() {
    super.initState();
    _bodyFollowsFrame = HtmlBodyTiming.followsFrameOf(context);
  }

  @override
  Widget build(BuildContext context) =>
      ShellSelector<({bool enabled, bool selected, bool busy})>(
        select: (controller) {
          // Runs for every mounted post on every shell notification, so it
          // must stay a few map lookups and copy nothing.
          final enabled = controller.topicPostSelectionEnabled(
            widget.siteUrl,
            widget.topic.id,
          );
          return (
            enabled: enabled,
            selected:
                enabled &&
                controller.isTopicPostSelected(
                  widget.siteUrl,
                  widget.topic.id,
                  widget.post.id,
                ),
            busy: controller.topicPostSelectionWriteInFlight(
              widget.siteUrl,
              widget.topic.id,
            ),
          );
        },
        builder: (context, selection, _) => _build(context, selection),
      );

  Widget _bodyAction(Widget child) {
    if (widget.onBodyPressed == null) return child;
    return DItem(
      size: DItemSize.artwork,
      shape: DItemShape.fullWidth,
      highlightOnInteraction: false,
      onPressed: widget.onBodyPressed,
      semanticLabel: widget.bodyActionLabel,
      children: [child],
    );
  }

  Widget _build(
    BuildContext context,
    ({bool enabled, bool selected, bool busy}) selection,
  ) {
    final theme = Theme.of(context);
    final post = widget.post;
    final compact = widget.layout != TopicPostLayout.standard;
    final avatarSize = compact ? 28.0 : 32.0;
    final avatarWidth =
        widget.layout == TopicPostLayout.stacked || (compact && context.isTouch)
        ? avatarSize
        : 32.0;
    Widget headerTag({required String label, required Color color}) => compact
        ? DBadge.inline(
            baseStyle: theme.textTheme.labelSmall,
            backgroundColor: color.withValues(alpha: 0.18),
            foregroundColor: color,
            child: Text(label),
          )
        : _Tag(label: label, color: color);
    final avatar = UserCardTarget(
      username: post.username,
      siteUrl: widget.siteUrl,
      child: DAvatar.frame(
        child: SizedBox(
          width: avatarSize,
          height: avatarSize,
          child: AvatarImage(
            url: post.avatarUrl,
            size: avatarSize,
            fallback: ColoredBox(
              color: theme.shell.floating,
              child: Center(
                child: Text(
                  post.username.isEmpty
                      ? '?'
                      : post.username.characters.first.toUpperCase(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final avatarWithDecorations = widget.afterAvatar.isEmpty
        ? widget.leading ?? avatar
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.leading ?? avatar,
              for (final decoration in widget.afterAvatar) ...[
                const SizedBox(height: 4),
                decoration,
              ],
            ],
          );
    final header = Row(
      children: [
        if (widget.layout == TopicPostLayout.standard && !context.isTouch) ...[
          // The avatar lives in the full-height gutter. Keep selection
          // controls beside the author so they cannot occupy that gutter.
          const SizedBox.square(dimension: 32),
          const SizedBox(width: 10),
        ],
        if (widget.layout != TopicPostLayout.standard) ...[
          SizedBox(
            width: avatarWidth,
            height: widget.afterAvatar.isEmpty ? 32 : null,
            child: Center(child: avatarWithDecorations),
          ),
          const SizedBox(width: 8),
        ],
        if (selection.enabled) ...[
          NamePolicyBuilder(
            siteUrl: widget.siteUrl,
            builder: (context, policy) => DCheckbox(
              key: ValueKey('topic-post-select-${post.id}'),
              semanticLabel: context.l10n.selectPostBy(
                policy.author(username: post.username, name: post.name),
              ),
              value: selection.selected,
              onChanged: selection.busy
                  ? null
                  : (_) => ShellScope.read(context).toggleTopicPostSelected(
                      widget.siteUrl,
                      widget.topic.id,
                      post.id,
                    ),
            ),
          ),
          const SizedBox(width: 4),
        ],
        if (widget.layout == TopicPostLayout.standard && context.isTouch) ...[
          avatarWithDecorations,
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Row(
            children: [
              for (final decoration in widget.beforeAuthorName) ...[
                decoration,
                const SizedBox(width: 6),
              ],
              Flexible(
                child: UserCardTarget(
                  username: post.username,
                  siteUrl: widget.siteUrl,
                  child: NamePolicyBuilder(
                    siteUrl: widget.siteUrl,
                    builder: (context, policy) => Text(
                      policy.author(username: post.username, name: post.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (compact
                                  ? theme.textTheme.bodySmall
                                  : theme.textTheme.bodyMedium)
                              ?.copyWith(
                                fontWeight: compact
                                    ? FontWeight.w400
                                    : FontWeight.w700,
                              ),
                    ),
                  ),
                ),
              ),
              for (final badge in widget.authorBadges) ...[
                const SizedBox(width: 6),
                badge,
              ],
              UserStatusMessage(
                siteUrl: widget.siteUrl,
                userId: post.userId,
                status: post.userStatus,
                profileUsername: post.username,
                size: 15,
                leadingGap: 6,
              ),
              if (post.isStaff) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.staffChatmessagetile,
                  color: theme.colorScheme.primary,
                ),
              ] else if (post.userTitle case final title?) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (post.isDeleted) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.deletedTopicview,
                  color: theme.colorScheme.error,
                ),
              ],
              if (post.wiki) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.wikiTopicview,
                  color: theme.colorScheme.primary,
                ),
              ],
              if (post.locked) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.locked,
                  color: theme.colorScheme.secondary,
                ),
              ],
              if (post.hidden) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.hiddenTopicview,
                  color: theme.colorScheme.error,
                ),
              ],
              if (post.isModeratorAction) ...[
                const SizedBox(width: 6),
                headerTag(
                  label: context.l10n.moderatorTopicview,
                  color: theme.colorScheme.primary,
                ),
              ],
            ],
          ),
        ),
        if (post.editCount > 0) ...[
          PostRevisionIndicator(post: post),
          if (post.createdAt != null) const SizedBox(width: 4),
        ],
        if (post.createdAt case final createdAt?)
          PostDateShare(post: post, createdAt: createdAt),
      ],
    );
    final body = <Widget>[
      ShellSelector<int?>(
        select: (controller) => controller.currentUserFor(widget.siteUrl)?.id,
        builder: (context, _, _) =>
            (PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty)
                .transformPostBody(
                  context,
                  widget.siteUrl,
                  post,
                  topic: PluginContainingTopic(
                    id: widget.topic.id,
                    slug:
                        ShellScope.tabOf(context).currentContent?.slug ??
                        'topic',
                    archived: widget.topic.archived,
                  ),
                  builder: (context, displayedCooked) => PostTextSelection(
                    siteUrl: widget.siteUrl,
                    post: post,
                    topicId: widget.topic.id,
                    displayedCooked: displayedCooked,
                    child: _bodyAction(
                      PostActions.reactOnDoubleTap(
                        context,
                        AnimatedOpacity(
                          opacity: post.hidden || post.isDeleted ? .5 : 1,
                          duration: DMotion.duration(context, DMotion.change),
                          child: CookedHtml(
                            html: displayedCooked,
                            renderMode: const ProgressiveHtmlMode(),
                            buildAsync:
                                _bodyFollowsFrame ||
                                CookedHtml.buildsAsynchronously(post.cooked),
                            textStyle: theme.textTheme.bodyLarge?.copyWith(
                              height: DiscourseTypography.lineHeightCooked,
                            ),
                            siteUrl: widget.siteUrl,
                            post: post,
                            containingTopic: PluginContainingTopic(
                              id: widget.topic.id,
                              slug:
                                  ShellScope.tabOf(
                                    context,
                                  ).currentContent?.slug ??
                                  'topic',
                              archived: widget.topic.archived,
                            ),
                            mentionedUserStatuses: post.mentionedUserStatuses,
                          ),
                        ),
                        enabled: widget.enableDoubleTapReaction,
                      ),
                    ),
                  ),
                ),
      ),
      ...(PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty)
          .postDecorations(context, widget.siteUrl, widget.topic, post),
    ];
    final bodyIndent = widget.layout == TopicPostLayout.stacked ? 0.0 : 40.0;
    if (widget.layout == TopicPostLayout.headerOnly) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: header,
      );
    }
    final standardContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        Padding(
          padding: EdgeInsetsDirectional.only(start: context.isTouch ? 0 : 39),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              ...body,
              PostFooter(siteUrl: widget.siteUrl, post: post),
              if (post.inboundLinks.isNotEmpty)
                _PostInboundLinks(
                  siteUrl: widget.siteUrl,
                  links: post.inboundLinks,
                  expanded: _linksExpanded,
                  onExpand: () => setState(() => _linksExpanded = true),
                ),
            ],
          ),
        ),
      ],
    );

    final content = compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  Padding(
                    padding: EdgeInsetsDirectional.only(start: bodyIndent),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [const SizedBox(height: 8), ...body],
                    ),
                  ),
                  if (widget.bodyLeading case final leading?)
                    PositionedDirectional(
                      start: 0,
                      top: 0,
                      bottom: 0,
                      width: 32,
                      child: leading,
                    ),
                ],
              ),
              PostFooter(
                siteUrl: widget.siteUrl,
                post: post,
                leading: widget.footerLeading,
                contentIndent: bodyIndent,
              ),
              if (post.inboundLinks.isNotEmpty)
                Padding(
                  padding: EdgeInsetsDirectional.only(start: bodyIndent),
                  child: _PostInboundLinks(
                    siteUrl: widget.siteUrl,
                    links: post.inboundLinks,
                    expanded: _linksExpanded,
                    onExpand: () => setState(() => _linksExpanded = true),
                  ),
                ),
            ],
          )
        : standardContent;

    final headers =
        (PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty)
            .postHeaders(context, widget.siteUrl, widget.topic, post);
    final notice = switch (post.notice) {
      final notice? => _PostNoticeBanner(
        siteUrl: widget.siteUrl,
        post: post,
        notice: notice,
      ),
      null => null,
    };
    final ruled = PostNewsCard.saysNews(
      post,
      topicBookmark: widget.topic.topicBookmark,
      notice: notice != null,
      headers: headers.isNotEmpty,
    );
    final postContent = Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(16, 0, 16, 0)
          : EdgeInsets.fromLTRB(16, ruled ? PostNewsCard.ruledGap : 14, 16, 16),
      child: compact || context.isTouch
          ? content
          : Stack(
              children: [
                content,
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: 32,
                  child: DSticky(
                    key: ValueKey('topic-sticky-avatar-${post.id}'),
                    topOffset: 14,
                    child: avatarWithDecorations,
                  ),
                ),
              ],
            ),
    );

    final tile = PostNewsCard(
      margin: compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 1, vertical: 18),
      contentExpanded: compact ? widget.contentExpanded : null,
      heading: compact
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: header,
            )
          : null,
      siteUrl: widget.siteUrl,
      topicId: widget.topic.id,
      post: post,
      topicBookmark: widget.topic.topicBookmark,
      decorationTone:
          (PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty)
              .postCardTone(context, widget.siteUrl, widget.topic, post),
      notice: notice,
      headers: headers,
      child: compact
          ? postContent
          : PostActions(
              siteUrl: widget.siteUrl,
              post: post,
              persistent: true,
              child: postContent,
            ),
    );

    return compact
        ? Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PostActions(
              siteUrl: widget.siteUrl,
              post: post,
              persistent: true,
              child: tile,
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TopicView.minimumPostHeight,
            ),
            child: tile,
          );
  }
}

const _postWelcomes = PostWelcomeStore();

class _PostNoticeBanner extends StatelessWidget {
  const _PostNoticeBanner({
    required this.siteUrl,
    required this.post,
    required this.notice,
  });

  final String siteUrl;
  final Post post;
  final PostNotice notice;

  @override
  Widget build(BuildContext context) {
    final controller = ShellScope.read(context);
    final cooked = notice.cooked;
    final label = switch (notice.type) {
      'new_user' => context.l10n.thisIsTheFirstTimeHasPostedLetSWelcomeThem(
        (post.username).toString(),
      ),
      'returning_user' =>
        notice.lastPostedAt == null
            ? context.l10n.itSBeenAWhileSinceWeVeSeenWelcomeBack(post.username)
            : context.l10n.returningUserLastPost(
                post.username,
                durationLabel(
                  DateTime.now().difference(notice.lastPostedAt!).inSeconds,
                ).long,
              ),
      _ => notice.raw ?? context.l10n.staffNotice,
    };
    if (notice.type == 'new_user' || notice.type == 'returning_user') {
      final viewerId = controller.currentUserFor(siteUrl)?.id;
      return DAlert.postNotice(
        key: ValueKey('post-notice-${post.id}'),
        icon: SizedBox.square(
          dimension: 16,
          child: DConfetti(
            enabled:
                notice.type == 'new_user' && !post.hidden && !post.isDeleted,
            claimCelebration: () => _postWelcomes.claim(
              siteUrl,
              viewerId,
              post.id,
              createdAt: post.createdAt,
            ),
            child: SvgPicture.asset(
              'packages/discourse_native/src/ui/assets/post_notice/'
              '${notice.type == 'new_user' ? 'celebration' : 'wave'}.svg',
            ),
          ),
        ),
        message: Text(label),
      );
    }
    return DAlert.postNotice(
      key: ValueKey('post-notice-${post.id}'),
      icon: const DIcon(DIcons.user),
      tone: DTokens.of(context).primary,
      message: Text(context.l10n.staffNotice),
      body: cooked == null || cooked.isEmpty
          ? switch (notice.raw) {
              final raw? => Text(raw),
              null => null,
            }
          : Builder(
              builder: (context) => CookedHtml(
                html: cooked,
                siteUrl: siteUrl,
                post: post,
                textStyle: DefaultTextStyle.of(context).style,
              ),
            ),
    );
  }
}

class _PostInboundLinks extends StatelessWidget {
  const _PostInboundLinks({
    required this.siteUrl,
    required this.links,
    required this.expanded,
    required this.onExpand,
  });

  static const int _collapsedLimit = 5;

  final String siteUrl;
  final List<PostInboundLink> links;
  final bool expanded;
  final VoidCallback onExpand;

  List<PostInboundLink> get _uniqueLinks {
    final titles = <String>{};
    return [
      for (final link in links)
        if (titles.add(link.title)) link,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unique = _uniqueLinks;
    final displayed = expanded ? unique : unique.take(_collapsedLimit).toList();
    final remaining = unique.length - displayed.length;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DSeparator(space: 1, color: theme.shell.divider),
          const SizedBox(height: 10),
          for (final link in displayed)
            LinkTarget(
              url: link.url,
              title: link.title,
              siteUrl: siteUrl,
              child: DItem(
                fitContent: true,
                size: DItemSize.artwork,
                highlightOnInteraction: false,
                link: true,
                onPressed: () => unawaited(
                  openLink(
                    context,
                    link.url,
                    title: link.title,
                    siteUrl: siteUrl,
                  ),
                ),
                semanticLabel: link.title,
                children: [
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          DIcon(
                            DIcons.link,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SiteEmojiText.plain(
                              link.title,
                              siteUrl: siteUrl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (remaining > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: DButton(
                onPressed: onExpand,
                variant: DButtonVariant.ghost,
                size: DButtonSize.post,
                label: Text(context.l10n.moreTopicview(remaining)),
              ),
            ),
        ],
      ),
    );
  }
}

class _TopicMap extends StatelessWidget {
  const _TopicMap({
    required this.siteUrl,
    required this.topic,
    required this.summary,
    required this.summaryLoading,
    required this.readTimeWordCount,
  });

  final String siteUrl;
  final TopicDetail topic;
  final bool summary;
  final bool summaryLoading;
  final int readTimeWordCount;

  int? get _readTimeMinutes {
    final wordMinutes = topic.wordCount / readTimeWordCount;
    final postMinutes = topic.postsCount * 4 / 60;
    final minutes = (wordMinutes > postMinutes ? wordMinutes : postMinutes)
        .ceil();
    return minutes > 0 ? minutes : null;
  }

  Future<void> _toggleSummary(BuildContext context) async {
    final error = await ShellScope.read(context).toggleTopicSummary();
    if (!context.mounted || error == null) return;
    DToast.show(context, error, type: DToastType.error);
  }

  List<Widget> _stats(BuildContext context) => [
    _TopicMapStat(
      key: const ValueKey('topic-map-views'),
      value: topic.views < 1 ? 1 : topic.views,
      label: topic.views <= 1 ? context.l10n.view : context.l10n.viewsTopicview,
      tooltip: context.l10n.topicViews,
    ),
    if (topic.replyCount > 0)
      _TopicMapStat(
        key: const ValueKey('topic-map-replies'),
        value: topic.replyCount,
        label: topic.replyCount == 1
            ? context.l10n.replyTopicview
            : context.l10n.repliesTopicview,
        tooltip: context.l10n.replies,
      ),
    if (topic.likeCount > 0)
      _TopicMapStat(
        key: const ValueKey('topic-map-likes'),
        value: topic.likeCount,
        label: topic.likeCount == 1
            ? context.l10n.likeTopicview
            : context.l10n.likesTopicview,
        tooltip: context.l10n.likesInThisTopic,
      ),
    if (topic.links.isNotEmpty)
      _TopicMapStat(
        key: const ValueKey('topic-map-links'),
        value: topic.links.length,
        label: topic.links.length == 1
            ? context.l10n.linkTopicview
            : context.l10n.links,
        tooltip: context.l10n.linksInThisTopic,
        menuChildren: [
          for (final link in topic.links)
            LinkTarget(
              url: link.url,
              title: link.title,
              siteUrl: siteUrl,
              child: DDropdownMenuItem(
                onPressed: () => unawaited(
                  openLink(
                    context,
                    link.url,
                    title: link.title,
                    siteUrl: siteUrl,
                  ),
                ),
                leading: const DIcon(DIcons.link, size: 14),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    link.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ],
      ),
    if (topic.participantCount > 0)
      _TopicMapStat(
        key: const ValueKey('topic-map-users'),
        value: topic.participantCount,
        label: topic.participantCount == 1
            ? context.l10n.userTopicview
            : context.l10n.usersTopicview,
        tooltip: context.l10n.participants,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final readTime = _readTimeMinutes;
    final pluginActions =
        (PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty)
            .topicMapActions(context, siteUrl, topic);

    final details = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ..._stats(context),
        if (topic.postsCount >= 3 && topic.participants.length >= 2)
          _TopicParticipantsMenu(
            siteUrl: siteUrl,
            participants: topic.participants,
          ),
      ],
    );
    final actions = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (readTime != null) _TopicReadTime(minutes: readTime),
        if (topic.hasSummary && !pluginActions.replacesSummary)
          DButton(
            key: const ValueKey('topic-summary-button'),
            label: Text(
              summary ? context.l10n.showAllTopicview : context.l10n.summarize,
            ),
            onPressed: () => unawaited(_toggleSummary(context)),
            icon: DIcon(summary ? DIcons.list : DIcons.layerGroup),
            loading: summaryLoading,
          ),
        ...pluginActions.actions,
      ],
    );

    return Container(
      key: const ValueKey('topic-map'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final breakpointWidth = ContentReadingLane.breakpointWidthOf(
            context,
            constraints.maxWidth,
          );
          if (breakpointWidth < 560) {
            return Wrap(
              spacing: 16,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [details, actions],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              if (actions.children.isNotEmpty) ...[
                const SizedBox(width: 16),
                actions,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _TopicMapStat extends StatelessWidget {
  const _TopicMapStat({
    super.key,
    required this.value,
    required this.label,
    required this.tooltip,
    this.menuChildren = const [],
  });

  final int value;
  final String label;
  final String tooltip;
  final List<Widget> menuChildren;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );

    if (menuChildren.isEmpty) {
      return DTooltip(message: tooltip, child: content);
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          semanticLabel: tooltip,
          width: 380,
          constraints: const BoxConstraints(maxHeight: 440),
          children: menuChildren,
        ),
        child: DDropdownMenuTrigger(
          builder: (triggerContext, state) => DButton(
            label: content,
            tooltip: tooltip,
            variant: DButtonVariant.ghost,
            onPressed: state.toggle,
            focusNode: state.focusNode,
            hasPopup: true,
            expanded: state.open,
          ),
        ),
      ),
    );
  }
}

class _TopicParticipantsMenu extends StatelessWidget {
  const _TopicParticipantsMenu({
    required this.siteUrl,
    required this.participants,
  });

  final String siteUrl;
  final List<TopicParticipant> participants;

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.viewParticipants;
    final touch = context.isTouch;
    Widget participantRow(
      BuildContext rowContext,
      TopicParticipant participant,
      NamePolicy policy,
    ) {
      final name = policy.person(
        username: participant.username,
        name: participant.name,
      );
      final count = participant.postCount > 0
          ? countLabel(participant.postCount, CountNoun.post)
          : null;
      return DDropdownMenuItem(
        closeOnSelect: false,
        semanticLabel: count == null ? name : '$name, $count',
        onPressed: () => unawaited(
          showUserCard(
            context: rowContext,
            username: participant.username,
            siteUrl: siteUrl,
            sideOffset: 6,
            belowParent: true,
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: touch ? 9 : 7,
          vertical: touch ? 6.5 : 5,
        ),
        leadingGap: touch ? 12 : 9,
        leading: _TopicParticipantAvatar(
          participant: participant,
          size: touch ? 31.5 : 24,
        ),
        trailing: count == null
            ? null
            : Builder(
                builder: (context) => Text(
                  count,
                  style: TextStyle(
                    color: DTokens.of(context).mutedForeground,
                    fontSize: DControlStyle.menuMetadataSizeOf(context),
                  ),
                ),
              ),
        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }

    return DDropdownMenu(
      hoverPreview: true,
      sheetOnMobile: true,
      mobileSheetVariant: DSheetVariant.adaptiveMenu,
      content: DDropdownMenuContent(
        semanticLabel: label,
        side: DPopoverSide.top,
        sideOffset: 6,
        width: touch ? 240 : null,
        cornerRadius: 12,
        padding: const EdgeInsets.all(6),
        highlightInitialFocus: false,
        constraints: touch
            ? const BoxConstraints(maxHeight: 274)
            : const BoxConstraints(
                minWidth: 220,
                maxWidth: 340,
                maxHeight: 274,
              ),
        children: [
          // The topic serializer returns these in descending post count.
          for (final participant in participants)
            NamePolicyBuilder(
              siteUrl: siteUrl,
              builder: (context, policy) =>
                  participantRow(context, participant, policy),
            ),
        ],
      ),
      child: DDropdownMenuTrigger(
        builder: (context, state) => DButton(
          variant: DButtonVariant.inline,
          density: DButtonDensity.inlineMetadata,
          tooltip: label,
          semanticLabel: label,
          focusNode: state.focusNode,
          hasPopup: true,
          expanded: state.open,
          onPressed: state.toggle,
          label: DAvatarGroup(
            dimension: 24,
            overlap: 6,
            children: [
              for (final participant in participants.take(5))
                _TopicParticipantAvatar(participant: participant, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopicParticipantAvatar extends StatelessWidget {
  const _TopicParticipantAvatar({
    required this.participant,
    required this.size,
  });

  final TopicParticipant participant;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DAvatar.frame(
      child: SizedBox.square(
        dimension: size,
        child: AvatarImage(
          url: participant.avatarUrl,
          size: size,
          fallback: ColoredBox(
            color: theme.shell.floating,
            child: Center(
              child: Text(
                participant.username.characters.firstOrNull?.toUpperCase() ??
                    '?',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopicReadTime extends StatelessWidget {
  const _TopicReadTime({required this.minutes});

  final int minutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          context.l10n.min((minutes).toString()),
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          context.l10n.readTopicview,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Never lays out shorter than the tallest child seen at the current width.
class _GrowOnlyHeight extends SingleChildRenderObjectWidget {
  const _GrowOnlyHeight({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGrowOnlyHeight();
}

class _RenderGrowOnlyHeight extends RenderProxyBox {
  double _width = double.nan;
  double _height = 0;

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    final childSize = child.size;
    if (childSize.width != _width) {
      _width = childSize.width;
      _height = 0;
    }
    _height = math.max(_height, childSize.height);
    size = constraints.constrain(Size(childSize.width, _height));
  }
}

class _RetainedMinimumHeight extends SingleChildRenderObjectWidget {
  const _RetainedMinimumHeight({
    required this.minimumHeight,
    required this.onNaturalHeightRestored,

    required super.child,
  });

  final double minimumHeight;
  final VoidCallback? onNaturalHeightRestored;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRetainedMinimumHeight(
        minimumHeight: minimumHeight,
        onNaturalHeightRestored: onNaturalHeightRestored,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRetainedMinimumHeight renderObject,
  ) {
    renderObject
      ..minimumHeight = minimumHeight
      ..onNaturalHeightRestored = onNaturalHeightRestored;
  }
}

class _RenderRetainedMinimumHeight extends RenderProxyBox {
  _RenderRetainedMinimumHeight({
    required this._minimumHeight,
    required this._onNaturalHeightRestored,
  });

  double _minimumHeight;
  VoidCallback? _onNaturalHeightRestored;

  set minimumHeight(double value) {
    if (value == _minimumHeight) return;
    _minimumHeight = value;
    markNeedsLayout();
  }

  set onNaturalHeightRestored(VoidCallback? value) {
    _onNaturalHeightRestored = value;
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.constrain(Size(0, _minimumHeight));
      return;
    }
    child.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    final childSize = child.size;
    size = constraints.constrain(
      Size(childSize.width, math.max(childSize.height, _minimumHeight)),
    );
    if (_onNaturalHeightRestored case final callback?
        when childSize.height >= _minimumHeight - 0.5) {
      callback();
    }
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

class _LoadingPostsRow extends StatelessWidget {
  const _LoadingPostsRow();

  @override
  Widget build(BuildContext context) => _TopicPaginationSkeleton(
    key: const ValueKey('topic-loading-more-skeleton'),
    semanticsLabel: context.l10n.loadingMorePosts,
    nameWidthFactor: 0.3,
    lineWidthFactor: 0.92,
  );
}

class _TopicPaginationSkeleton extends StatelessWidget {
  const _TopicPaginationSkeleton({
    super.key,
    required this.semanticsLabel,
    required this.nameWidthFactor,
    required this.lineWidthFactor,
  });

  final String semanticsLabel;
  final double nameWidthFactor;
  final double lineWidthFactor;

  @override
  Widget build(BuildContext context) => DSkeletonRegion(
    expand: true,
    semanticsLabel: semanticsLabel,
    color: skeletonFill(context),
    child: _TopicPostSkeleton(
      nameWidthFactor: nameWidthFactor,
      lineWidths: [lineWidthFactor],
      showFooter: false,
    ),
  );
}

TopicReaderCommandSnapshot _commandSnapshot(TopicViewportSnapshot snapshot) => (
  postIds: snapshot.postIds,
  streamIds: snapshot.streamIds,
  progressByPostNumber: snapshot.progressByPostNumber,
  hasEarlier: snapshot.hasEarlier,
);

final class _TopicReaderNavigation implements TopicReaderNavigation {
  _TopicReaderNavigation(this.controller, this.viewport)
    : binding = viewport.binding!;

  final ShellController controller;
  final TopicViewportCoordinator viewport;
  final TopicViewportBinding binding;

  @override
  TopicReaderCommandIdentity get identity => (
    owner: binding.owner,
    session: binding.session,
    siteUrl: binding.identity.siteUrl,
    topicId: binding.identity.topicId,
    tabId: binding.tabId,
    navigationRevision: binding.identity.navigationRevision,
  );

  @override
  bool get isCurrent => viewport.isCurrent(binding);
  @override
  TopicReaderCommandSnapshot get snapshot =>
      _commandSnapshot(binding.currentSnapshot());
  @override
  int? get progressPosition => viewport.progressPosition;
  @override
  bool get restored => viewport.restored;
  @override
  bool get restoring => viewport.restoring;
  @override
  Future<bool> hydrateIndex(int index) =>
      controller.jumpToCurrentTopicIndex(index);
  @override
  Future<void> loadEarlier() => binding.loadEarlier();
  @override
  DateTime? dayForPost(int postId) => calendarDay(
    controller.store.read<Post>(binding.identity.siteUrl, postId)?.createdAt,
  );
  @override
  void beginDayJump() => viewport.beginRestoration();
  @override
  void finishDayJump() {
    viewport.finishRestoration(saveAnchor: true);
    viewport.scheduleLoadEarlier(binding.currentSnapshot());
  }
}

final class _TopicReaderBoundary implements TopicReaderCommandBoundary {
  _TopicReaderBoundary(this.view, this.list, this.scroll);

  final _TopicViewState view;
  final ListController list;
  final ScrollController scroll;

  @override
  bool get isCurrent =>
      view.mounted &&
      identical(view._list, list) &&
      identical(view._scroll, scroll) &&
      list.isAttached &&
      scroll.hasClients;
  @override
  bool get hasItems => list.isAttached && list.numberOfItems != 0;
  @override
  void revealLastItem() => list.jumpToItem(
    index: list.numberOfItems - 1,
    scrollController: scroll,
    alignment: 1,
  );
  @override
  void jumpToEdge({required bool end}) => scroll.jumpTo(
    end ? scroll.position.maxScrollExtent : scroll.position.minScrollExtent,
  );
}
