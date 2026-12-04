import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../foundation/header_motion.dart';
import '../foundation/sheet_content_gesture_scope.dart';
import 'd_scroll_behavior.dart';

/// Reports whether a scrollable's visual edges are temporary page boundaries.
/// Wrap the primary scroll view and update these values with its feed state.
/// Chrome stays compact at that boundary while more content exists or loads;
/// scrolling back up and explicitly revealing the chrome still work normally.
/// Pulls at a temporary top boundary stay with the content instead of dismissing
/// a surrounding sheet. The sheet's header and handle remain draggable.
class DScrollChromePagination extends StatefulWidget {
  const DScrollChromePagination({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.child,
    this.hasMoreBefore = false,
    this.loadingBefore = false,
    this.revealOnlyAtEnd = false,
  });

  /// Whether more content is available below the currently loaded rows.
  /// For reversed lists this describes newer content at the visual bottom.
  final bool hasMore;
  final bool loading;

  /// Whether the visual top is a temporary boundary, including reversed lists.
  final bool hasMoreBefore;
  final bool loadingBefore;

  /// Keeps chrome folded away from the final visual bottom, in either scroll
  /// direction. Focus and explicit navigation actions can still reveal it.
  final bool revealOnlyAtEnd;
  final Widget child;

  @override
  State<DScrollChromePagination> createState() =>
      _DScrollChromePaginationState();
}

class _DScrollChromePaginationState extends State<DScrollChromePagination> {
  bool _reportScheduled = false;

  void _reportBoundary() {
    if (_reportScheduled) return;
    _reportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reportScheduled = false;
      if (mounted) DScrollChrome.maybeOf(context)?._paginationChanged(this);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reportBoundary();
  }

  @override
  void didUpdateWidget(DScrollChromePagination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.hasMore || oldWidget.loading) !=
            (widget.hasMore || widget.loading) ||
        (oldWidget.hasMoreBefore || oldWidget.loadingBefore) !=
            (widget.hasMoreBefore || widget.loadingBefore) ||
        oldWidget.revealOnlyAtEnd != widget.revealOnlyAtEnd) {
      // Check after layout: a final response may also append more rows, in
      // which case the reader has not reached the new bottom yet.
      _reportBoundary();
    }
  }

  @override
  Widget build(BuildContext context) => _ScrollPaginationScope(
    owner: this,
    hasMore: widget.hasMore,
    loading: widget.loading,
    hasMoreBefore: widget.hasMoreBefore,
    loadingBefore: widget.loadingBefore,
    revealOnlyAtEnd: widget.revealOnlyAtEnd,
    child: SheetContentGestureRegion(
      enabled: widget.hasMoreBefore || widget.loadingBefore,
      child: widget.child,
    ),
  );
}

class _ScrollPaginationScope extends InheritedWidget {
  const _ScrollPaginationScope({
    required this.owner,
    required this.hasMore,
    required this.loading,
    required this.hasMoreBefore,
    required this.loadingBefore,
    required this.revealOnlyAtEnd,
    required super.child,
  });

  final Object owner;
  final bool hasMore;
  final bool loading;
  final bool hasMoreBefore;
  final bool loadingBefore;
  final bool revealOnlyAtEnd;

  @override
  bool updateShouldNotify(_ScrollPaginationScope oldWidget) =>
      hasMore != oldWidget.hasMore ||
      loading != oldWidget.loading ||
      hasMoreBefore != oldWidget.hasMoreBefore ||
      loadingBefore != oldWidget.loadingBefore ||
      revealOnlyAtEnd != oldWidget.revealOnlyAtEnd;
}

/// Coordinates a page's retracting headers and navigation footer. Slow reading
/// moves a continuous target; reversal slack and holds prevent accidental flips.
/// Only direct input in the primary vertical scroll view can hide the chrome.
class DScrollChrome extends StatefulWidget {
  const DScrollChrome({
    super.key,
    required this.identity,
    required this.child,
    required this.footerBuilder,
    this.visible = true,
    this.enabled = true,
    this.keepFooterVisible = false,
    this.floatingFooter = false,
    this.fadeUnderFooter = false,
    this.footerHiddenFraction = 0,
    this.startFolded = false,
  }) : assert(footerHiddenFraction >= 0 && footerHiddenFraction <= 1);

  final Object identity;
  final Widget child;
  final Widget Function(bool hidden) footerBuilder;
  final bool visible;
  final bool enabled;

  /// Keeps contextual actions visible while the builder hides destinations.
  final bool keepFooterVisible;

  /// Overlays the footer without resizing the page viewport. The builder owns
  /// its compact state; [bottomInsetOf] keeps the last row clear of the open dock.
  final bool floatingFooter;

  /// Slides a floating footer down by this fraction of its full height.
  /// Driven directly by interactive navigation, without an extra animation.
  /// The page viewport and reserved end-of-content clearance stay unchanged.
  final double footerHiddenFraction;

  /// Thins the page's lists as they run on to the foot under what the
  /// floating footer's [DScrollFootCover] covers, the bar they read past.
  final bool fadeUnderFooter;

  /// Begins each [identity] folded, with nothing seen to fold: the page knows
  /// it will open away from its end, where scrolling would have left the chrome.
  final bool startFolded;

  static double bottomInsetOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DockRoom>()
          ?.notifier
          ?.value ??
      0;

  static DScrollChromeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ChromeScope>()?.controller;

  /// Apply the end-only policy at a page's measured opening position before
  /// revealing it. Subsequent scrolls use the normal animated transitions.
  static void settleInitialPosition(ScrollPosition position) {
    final context = position.context.notificationContext;
    if (context == null || !TickerMode.valuesOf(context).enabled) return;
    final chrome = context.findAncestorStateOfType<_DScrollChromeState>();
    final source = Scrollable.maybeOf(context);
    if (chrome == null ||
        source == null ||
        !identical(source.position, position)) {
      return;
    }
    chrome._syncEndVisibility(source, context, position, initial: true);
  }

  /// Whether the footer is put away: hidden by an owner that needs its room,
  /// such as a composer, or not shown at all. What the footer holds that
  /// stands beyond it, a phone bar's grown panel, goes with it.
  static bool footerAwayOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FooterAway>()?.away ?? false;

  @override
  State<DScrollChrome> createState() => _DScrollChromeState();
}

/// Marks controls whose keyboard focus should keep the dock folded.
class DFoldedDockControls extends InheritedWidget {
  const DFoldedDockControls({super.key, required super.child});

  @override
  bool updateShouldNotify(DFoldedDockControls oldWidget) => false;
}

/// Shared animation and header geometry for [DScrollChrome] participants.
class DScrollChromeController extends ChangeNotifier
    implements ValueListenable<double> {
  DScrollChromeController._(
    this._animation,
    this._paginationChanged,
    this._footerVisibilityChanged,
    this._stopPageScroll,
  );

  final HeaderMotion _animation;
  final void Function(Object owner) _paginationChanged;
  final VoidCallback _footerVisibilityChanged;
  final VoidCallback _stopPageScroll;
  final _footerHiders = <Object>{};

  /// Hides the floating navigation footer while an owner needs its space.
  /// Clear the owner's request when it loses focus or leaves the page. This
  /// preserves the scroll policy so navigation resumes in its prior state.
  void setFooterHidden(Object owner, {required bool hidden}) {
    final wasHidden = _footerHiders.isNotEmpty;
    if (hidden) {
      _footerHiders.add(owner);
    } else {
      _footerHiders.remove(owner);
    }
    if (wasHidden != _footerHiders.isNotEmpty) _footerVisibilityChanged();
  }

  final _headers =
      <
        Object,
        ({
          FocusNode focus,
          double Function() reduction,
          double Function() extent,
          double Function() motionExtent,
          double? minimumScrollExtent,
        })
      >{};

  double get hiddenFraction => _animation.value;
  @override
  double get value => hiddenFraction;

  /// Opens coupled page headers and the dock without changing the destination.
  void reveal() => _animation.reveal(fresh: true);

  /// Stops the scroll driving the chrome and opens navigation. Keeps it open
  /// until the reader scrolls again, even if revealing it resizes an end-only page.
  void revealNavigation() {
    _stopPageScroll();
    _revealHeld = true;
    reveal();
  }

  /// Folds the dock on a direct navigation gesture.
  void foldNavigation() {
    _stopPageScroll();
    _revealHeld = false;
    _animation.hide();
  }

  bool _revealHeld = false;
  final _composerHolds = <Object>{};

  bool holdsComposer(Object owner) => _composerHolds.contains(owner);

  void holdComposerUntilScroll(Object owner) => _composerHolds.add(owner);

  void releaseComposer(Object owner) => _composerHolds.remove(owner);

  void _releaseComposers() {
    if (_composerHolds.isEmpty) return;
    _composerHolds.clear();
    _changed();
  }

  /// The reduction is space released from the viewport's surrounding layout;
  /// floating headers report zero because their viewport does not change size.
  void registerHeader(
    Object owner, {
    required FocusNode focus,
    required double Function() layoutReduction,
    required double Function() layoutExtent,
    required double Function() motionExtent,
    double? minimumScrollExtent,
  }) {
    unregisterHeader(owner);
    focus.addListener(_focusChanged);
    _headers[owner] = (
      focus: focus,
      reduction: layoutReduction,
      extent: layoutExtent,
      motionExtent: motionExtent,
      minimumScrollExtent: minimumScrollExtent,
    );
  }

  void unregisterHeader(Object owner) {
    _headers.remove(owner)?.focus.removeListener(_focusChanged);
  }

  void _focusChanged() {
    if (_hasFocus) {
      _animation.reveal(fresh: true);
    }
  }

  bool get _hasFocus => _headers.values.any((header) => header.focus.hasFocus);
  double get _layoutReduction =>
      _headers.values.fold(0.0, (sum, header) => sum + header.reduction());
  double get _layoutExtent =>
      _headers.values.fold(0.0, (sum, header) => sum + header.extent());

  double? get _minimumScrollExtent {
    final extents = _headers.values
        .map((header) => header.minimumScrollExtent)
        .whereType<double>();
    return extents.isEmpty ? null : extents.reduce(math.max);
  }

  double get _motionExtent {
    final span = _headers.values.fold(
      0.0,
      (span, header) => math.max(span, header.motionExtent()),
    );
    return span > 0 ? span : 64;
  }

  void _changed() => notifyListeners();
  @override
  void dispose() {
    for (final header in _headers.values) {
      header.focus.removeListener(_focusChanged);
    }
    _headers.clear();
    _footerHiders.clear();
    _composerHolds.clear();
    super.dispose();
  }
}

class _DScrollChromeState extends State<DScrollChrome>
    with SingleTickerProviderStateMixin {
  late final _animation = HeaderMotion(this)..addListener(_update);
  late final _controller = DScrollChromeController._(
    _animation,
    _paginationChanged,
    _requestRebuild,
    _stopPageScroll,
  );
  final _footerFocus = FocusNode(canRequestFocus: false);
  final _footerKey = GlobalKey();
  final _footerContentKey = GlobalKey();
  Expando<_ScrollIntent> _intents = Expando();
  final _anchors = Expando<_ChromeAnchor>();
  ScrollableState? _activeSource;
  bool _hidden = false;
  bool _updateScheduled = false;
  double _shownFooterHeight = 0;
  Widget? _footerContent;
  final _dockRoom = ValueNotifier<double>(0);
  final _groundKey = GlobalKey();
  final _footCovered = ValueNotifier<double>(0);
  late final _foot = DScrollFoot(
    extent: _footCovered,
    ground: () => _groundKey.currentContext?.findRenderObject() as RenderBox?,
  );
  double _covered = 0;
  bool _footerAway = true;

  void _cover(double extent) {
    _covered = extent;
    _publishFoot();
  }

  void _publishFoot() => _footCovered.value =
      widget.fadeUnderFooter && widget.visible && !_footerAway
      ? _covered * (1 - widget.footerHiddenFraction)
      : 0;

  void _measureDock() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.floatingFooter) return;
      // An empty footer is measured too: a page without a dock must not keep
      // the room of the dock it replaced.
      final height = _footerContentKey.currentContext?.size?.height;
      if (height != null &&
          widget.visible &&
          (_dockRoom.value - height).abs() > .5) {
        _dockRoom.value = height;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _footerFocus.addListener(_revealFocusedFooter);
    if (_startsFolded) _animation.reset(hidden: true);
  }

  bool get _startsFolded =>
      widget.startFolded && widget.visible && widget.enabled;

  void _revealFocusedFooter() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (_footerFocus.hasFocus &&
        focused?.getInheritedWidgetOfExactType<DFoldedDockControls>() == null) {
      _animation.reveal(fresh: true);
    }
  }

  @override
  void didUpdateWidget(DScrollChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _footerContent = null;
    if (oldWidget.identity != widget.identity ||
        oldWidget.visible != widget.visible ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.keepFooterVisible != widget.keepFooterVisible) {
      final folded = _startsFolded;
      _hidden = folded;
      _controller._revealHeld = false;
      _intents = Expando();
      _activeSource = null;
      _shownFooterHeight = 0;
      _animation.reset(hidden: folded);
      _controller._releaseComposers();
    }
  }

  _ChromeAnchor _anchorFor(
    ScrollableState source,
  ) => _anchors[source] ??= _ChromeAnchor(_animation.value, (
    previous,
    old,
    next,
  ) {
    final fraction = _animation.value;
    if (!identical(source, _activeSource) ||
        old.axis != Axis.vertical ||
        old.atEdge ||
        old.outOfRange) {
      return (fraction, 0.0);
    }
    final header = _controller._layoutExtent;
    final footer = widget.keepFooterVisible || widget.floatingFooter
        ? 0.0
        : _shownFooterHeight;
    final change = fraction - previous;
    // Only compensate layout released by our own bars. Keyboard, window,
    // content and unrelated viewport changes retain their platform behavior.
    final growth = next.viewportDimension - old.viewportDimension;
    if ((growth - change * (header + footer)).abs() > .5) {
      return (fraction, 0.0);
    }
    final extent = old.axisDirection == AxisDirection.up ? footer : header;
    return (fraction, -change * extent);
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animation.configure(
      DHeaderMotionSettings.of(context),
      disableAnimations: MediaQuery.disableAnimationsOf(context),
    );
  }

  void _update() {
    _controller._changed();
    final hidden = _animation.value >= .5;
    final gone = _animation.value == 1;
    if (_hidden == hidden && _gone == gone) return;
    _hidden = hidden;
    _gone = gone;
    _footerContent = null;
    _requestRebuild();
  }

  void _requestRebuild() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_updateScheduled) return;
      _updateScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateScheduled = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  bool _gone = false;

  void _setHidden(bool hidden, {bool immediate = false}) {
    if (hidden &&
        (_footerFocus.hasFocus ||
            _controller._hasFocus ||
            _controller._revealHeld)) {
      return;
    }
    if (immediate) {
      _animation.reset(hidden: hidden);
    } else if (hidden) {
      _animation.hide();
    } else {
      _animation.reveal(fresh: true);
    }
  }

  ScrollableState? _pageScroll(BuildContext? context, Axis axis) {
    if (axis != Axis.vertical || context == null) return null;
    final source = Scrollable.maybeOf(context);
    if (source == null) return null;
    var nested = false;
    context.visitAncestorElements((element) {
      if (identical(element.widget, widget)) return false;
      if (element case StatefulElement(
        state: final ScrollableState scrollable,
      )) {
        if (!identical(scrollable, source) &&
            scrollable.widget.axis == Axis.vertical &&
            scrollable.position.hasContentDimensions &&
            scrollable.position.maxScrollExtent >
                scrollable.position.minScrollExtent) {
          nested = true;
          return false;
        }
      }
      return true;
    });
    return nested ? null : source;
  }

  void _stopPageScroll() {
    final source = _activeSource;
    if (source == null || !source.mounted) return;
    final position = source.position;
    if (position.isScrollingNotifier.value &&
        position.userScrollDirection != ScrollDirection.idle) {
      position.jumpTo(position.pixels);
    }
  }

  bool _shortContent(ScrollMetrics metrics) {
    // Ballistic updates can arrive before a rebuilt dock has been laid out.
    // Use its last completed measurement, as we do for registered headers.
    final natural =
        (_footerContentKey.currentContext?.findRenderObject()
                as _RenderChromeExtent?)
            ?.extent ??
        0;
    if (!_hidden && _animation.value == 0) _shownFooterHeight = natural;
    final footerHeight =
        (_footerKey.currentContext?.findRenderObject() as _RenderChromeExtent?)
            ?.extent ??
        0;
    final reduction =
        (widget.floatingFooter
            ? 0.0
            : math.max(0.0, _shownFooterHeight - footerHeight)) +
        _controller._layoutReduction;
    final minimum = _controller._minimumScrollExtent;
    if (minimum != null) {
      return metrics.maxScrollExtent - metrics.minScrollExtent + reduction <
          minimum;
    }
    final shownViewport = metrics.viewportDimension - reduction;
    final content =
        metrics.maxScrollExtent -
        metrics.minScrollExtent +
        metrics.viewportDimension;
    return shownViewport > 0 && content < 2 * shownViewport;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    final source = _pageScroll(notification.context, notification.metrics.axis);
    if (source != null) {
      final active = _activeSource;
      if (_revealOnlyAtEnd(notification.context) &&
          active != null &&
          active.mounted &&
          !identical(source, active)) {
        return false;
      }
      _releaseEndHold(source, notification.context, notification.metrics);
      if (_syncEndVisibility(
        source,
        notification.context,
        notification.metrics,
      )) {
        return false;
      }
    }
    if (source != null &&
        identical(source, _activeSource) &&
        _shortContent(notification.metrics) &&
        !_canContinue(notification.context) &&
        !_canContinue(notification.context, before: true)) {
      _setHidden(false);
    }
    return false;
  }

  bool _canContinue(BuildContext? context, {bool before = false}) {
    final pagination = context
        ?.getInheritedWidgetOfExactType<_ScrollPaginationScope>();
    return pagination != null &&
        (before
            ? pagination.hasMoreBefore || pagination.loadingBefore
            : pagination.hasMore || pagination.loading);
  }

  bool _revealOnlyAtEnd(BuildContext? context) =>
      context
          ?.getInheritedWidgetOfExactType<_ScrollPaginationScope>()
          ?.revealOnlyAtEnd ??
      false;

  bool _syncEndVisibility(
    ScrollableState source,
    BuildContext? context,
    ScrollMetrics metrics, {
    bool initial = false,
  }) {
    if (!_revealOnlyAtEnd(context)) return false;
    if (!widget.visible || !widget.enabled) return true;
    _activeSource = source;
    final intent = _intents[source] ??= _ScrollIntent();
    if (initial) intent.endContentExtent = null;
    final bottom = metrics.axisDirection == AxisDirection.up
        ? metrics.extentBefore
        : metrics.extentAfter;
    if (bottom <= 4 && !_canContinue(context)) {
      intent.endContentExtent = _contentExtent(metrics);
    }
    _setHidden(!intent.holdAtEnd, immediate: initial);
    return true;
  }

  void _paginationChanged(Object owner) {
    final source = _activeSource;
    if (!widget.visible ||
        !widget.enabled ||
        source == null ||
        !source.mounted ||
        !source.position.hasContentDimensions) {
      return;
    }
    final context = source.position.context.notificationContext;
    final pagination = context
        ?.getInheritedWidgetOfExactType<_ScrollPaginationScope>();
    if (pagination?.owner != owner) return;
    final metrics = source.position;
    _releaseEndHold(source, context, metrics);
    if (_syncEndVisibility(source, context, metrics)) return;
    final bottom = metrics.axisDirection == AxisDirection.up
        ? metrics.extentBefore
        : metrics.extentAfter;
    final top = metrics.axisDirection == AxisDirection.up
        ? metrics.extentAfter
        : metrics.extentBefore;
    if (!_canContinue(context, before: true) && top <= 48) {
      _setHidden(false);
    }
    if (!_canContinue(context) && bottom <= 4) {
      _intents[source]!.endContentExtent = _contentExtent(metrics);
      _setHidden(false);
    }
  }

  double _contentExtent(ScrollMetrics metrics) =>
      metrics.maxScrollExtent -
      metrics.minScrollExtent +
      metrics.viewportDimension;

  void _releaseEndHold(
    ScrollableState source,
    BuildContext? context,
    ScrollMetrics metrics,
  ) {
    final intent = _intents[source];
    final heldExtent = intent?.endContentExtent;
    if (heldExtent != null &&
        (_canContinue(context) || _contentExtent(metrics) > heldExtent + .5)) {
      // Content growth releases the hold; revealing our bars only changes
      // viewport/travel and must not create a hide/reveal feedback loop.
      intent!.endContentExtent = null;
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (!widget.visible || !widget.enabled) return false;
    final metrics = notification.metrics;
    final source = _pageScroll(notification.context, metrics.axis);
    if (source == null) {
      return false;
    }
    // Dismissing a footer panel restores its trigger's focus. A page drag
    // returns control to the reader; keyboard and wheel input retain focus.
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null &&
        _footerFocus.hasFocus) {
      _footerFocus.unfocus();
    }
    final intent = _intents[source] ??= _ScrollIntent();
    _releaseEndHold(source, notification.context, metrics);
    if (notification is ScrollStartNotification &&
        notification.dragDetails == null &&
        !intent.userScrolling) {
      intent.endContentExtent = null;
    }
    if (notification is UserScrollNotification) {
      intent.userScrolling = notification.direction != ScrollDirection.idle;
      if (intent.userScrolling) _controller._revealHeld = false;
      if (intent.userScrolling && intent.direction != notification.direction) {
        intent.direction = notification.direction;
      }
    }
    if (notification is! ScrollUpdateNotification) return false;
    if (_revealOnlyAtEnd(notification.context)) {
      final delta = notification.scrollDelta ?? 0;
      if (intent.userScrolling && delta != 0 && !metrics.outOfRange) {
        _controller._releaseComposers();
      }
      final awayFromEnd = metrics.axisDirection == AxisDirection.up
          ? delta > 0 && intent.direction == ScrollDirection.reverse
          : delta < 0 && intent.direction == ScrollDirection.forward;
      if (intent.userScrolling && awayFromEnd) {
        intent.endContentExtent = null;
      }
      _syncEndVisibility(source, notification.context, metrics);
      return false;
    }
    if (!intent.userScrolling) return false;
    _activeSource = source;
    final delta = notification.scrollDelta ?? 0;
    // Layout corrections and elastic rebound are not a change of intent.
    if ((intent.direction == ScrollDirection.reverse && delta <= 0) ||
        (intent.direction == ScrollDirection.forward && delta >= 0)) {
      return false;
    }
    final reversed = metrics.axisDirection == AxisDirection.up;
    final top = reversed
        ? metrics.maxScrollExtent - metrics.pixels
        : metrics.pixels - metrics.minScrollExtent;
    final travel = metrics.maxScrollExtent - metrics.minScrollExtent;
    final down = reversed ? delta < 0 : delta > 0;

    if ((_shortContent(metrics) &&
            !_canContinue(notification.context) &&
            !_canContinue(notification.context, before: true)) ||
        (top <= 48 && !_canContinue(notification.context, before: true))) {
      intent.endContentExtent = null;
      _setHidden(false);
    } else if (travel - top <= 4 && !_canContinue(notification.context)) {
      intent.endContentExtent = _contentExtent(metrics);
      _setHidden(false);
    } else if (!metrics.outOfRange) {
      if (_footerFocus.hasFocus || _controller._hasFocus) {
        _animation.reveal(fresh: true);
      } else if (!down || !intent.holdAtEnd) {
        if (!down) intent.endContentExtent = null;
        _animation.scroll(
          down &&
                  !_canContinue(notification.context, before: true) &&
                  top - delta.abs() < 48
              ? top - 48
              : (reversed ? -delta : delta),
          span: _controller._motionExtent,
        );
      }
    }
    return false;
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller.dispose();
    _footerFocus.dispose();
    _dockRoom.dispose();
    _footCovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.floatingFooter) {
      final footerHidden = _controller._footerHiders.isNotEmpty;
      final footerAway = footerHidden || widget.footerHiddenFraction == 1;
      _footerAway = footerAway;
      _publishFoot();
      _measureDock();
      final body = NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: ScrollConfiguration(
            behavior: _ChromeScrollBehavior(
              delegate: ScrollConfiguration.of(context),
              anchorFor: _anchorFor,
            ),
            child: widget.child,
          ),
        ),
      );
      return _ChromeScope(
        controller: _controller,
        child: Stack(
          key: _groundKey,
          fit: StackFit.expand,
          children: [
            _DockRoom(
              notifier: _dockRoom,
              // A footer that is not a bar leaves the lists under the one
              // around it, such as a chat's composer over the phone's bar.
              child: DScrollFootScope(
                foot: widget.fadeUnderFooter
                    ? _foot
                    : DScrollFootScope.maybeOf(context),
                child: body,
              ),
            ),
            if (widget.visible)
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: 0,
                child: FractionalTranslation(
                  translation: Offset(0, widget.footerHiddenFraction),
                  child: ExcludeSemantics(
                    excluding: footerAway,
                    child: ExcludeFocus(
                      excluding: footerAway,
                      child: IgnorePointer(
                        ignoring: footerAway,
                        child: AnimatedSlide(
                          offset: footerHidden
                              ? const Offset(0, 1)
                              : Offset.zero,
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 420),
                          curve: const Cubic(.32, .72, 0, 1),
                          child:
                              NotificationListener<
                                SizeChangedLayoutNotification
                              >(
                                onNotification: (_) {
                                  _measureDock();
                                  return false;
                                },
                                child: SizeChangedLayoutNotifier(
                                  child: Focus(
                                    focusNode: _footerFocus,
                                    child: _FooterAway(
                                      away: footerAway,
                                      child: _ChromeExtent(
                                        key: _footerContentKey,
                                        child: _FooterCover(
                                          report: _cover,
                                          child: _footerContent ??= widget
                                              .footerBuilder(_hidden),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
    return _ChromeScope(
      controller: _controller,
      child: Column(
        children: [
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onMetrics,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: ScrollConfiguration(
                  behavior: _ChromeScrollBehavior(
                    delegate: ScrollConfiguration.of(context),
                    anchorFor: _anchorFor,
                  ),
                  child: widget.child,
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _animation,
            builder: (context, _) {
              final fraction = widget.keepFooterVisible
                  ? 0.0
                  : _animation.value;
              final gone = !widget.visible || fraction == 1;
              return _ChromeExtent(
                key: _footerKey,
                child: Offstage(
                  offstage: gone,
                  child: ExcludeSemantics(
                    excluding: gone,
                    child: ExcludeFocus(
                      excluding: gone,
                      child: TickerMode(
                        enabled: !gone,
                        child: ClipRect(
                          child: Align(
                            heightFactor: 1 - fraction,
                            alignment: Alignment.topCenter,
                            child: Focus(
                              focusNode: _footerFocus,
                              child: _FooterAway(
                                away: gone,
                                child: _ChromeExtent(
                                  key: _footerContentKey,
                                  child: _footerContent ??= widget
                                      .footerBuilder(_hidden),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DockRoom extends InheritedNotifier<ValueNotifier<double>> {
  const _DockRoom({required super.notifier, required super.child});
}

class _FooterAway extends InheritedWidget {
  const _FooterAway({required this.away, required super.child});
  final bool away;

  @override
  bool updateShouldNotify(_FooterAway oldWidget) => away != oldWidget.away;
}

class _ChromeExtent extends SingleChildRenderObjectWidget {
  const _ChromeExtent({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderChromeExtent();
}

class _RenderChromeExtent extends RenderProxyBox {
  double extent = 0;

  @override
  void performLayout() {
    super.performLayout();
    extent = size.height;
  }
}

class _FooterCover extends InheritedWidget {
  const _FooterCover({required this.report, required super.child});

  final ValueSetter<double> report;

  @override
  bool updateShouldNotify(_FooterCover oldWidget) => report != oldWidget.report;
}

/// Tells the [DScrollChrome] whose floating footer holds it how much of the
/// foot it covers: its own height as laid out, as it folds and unfolds, and
/// [margin] more for the room kept around it. The chrome thins its lists
/// under that much; a footer holding none covers nothing.
class DScrollFootCover extends SingleChildRenderObjectWidget {
  const DScrollFootCover({super.key, required this.margin, super.child});

  final double margin;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFootCover(
    context.dependOnInheritedWidgetOfExactType<_FooterCover>()?.report,
    margin,
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderFootCover)
        ..report = context
            .dependOnInheritedWidgetOfExactType<_FooterCover>()
            ?.report
        ..margin = margin;
}

class _RenderFootCover extends RenderProxyBox {
  _RenderFootCover(this._report, this._margin);

  ValueSetter<double>? _report;
  set report(ValueSetter<double>? value) {
    if (value == _report) return;
    _report?.call(0);
    _report = value;
    markNeedsLayout();
  }

  double _margin;
  set margin(double value) {
    if (value == _margin) return;
    _margin = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    _report?.call(size.height + _margin);
  }

  @override
  void detach() {
    _report?.call(0);
    super.detach();
  }
}

// Correct inside viewport layout, before paint, so retracting a column header
// or expanding a reversed list does not move the content under the reader.
class _ChromeAnchor {
  _ChromeAnchor(this.fraction, this.adjust);
  double fraction;
  final (double, double) Function(double, ScrollMetrics, ScrollMetrics) adjust;
}

class _ChromeScrollBehavior extends DScrollBehavior {
  const _ChromeScrollBehavior({
    required super.delegate,
    required this.anchorFor,
  });
  final _ChromeAnchor Function(ScrollableState) anchorFor;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final parent = super.getScrollPhysics(context);
    if (context case StatefulElement(state: final ScrollableState source)) {
      return _ChromeScrollPhysics(anchorFor(source), parent: parent);
    }
    return parent;
  }
}

class _ChromeScrollPhysics extends ScrollPhysics {
  const _ChromeScrollPhysics(this.anchor, {super.parent});
  final _ChromeAnchor anchor;

  @override
  _ChromeScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _ChromeScrollPhysics(anchor, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final (fraction, correction) = anchor.adjust(
      anchor.fraction,
      oldPosition,
      newPosition,
    );
    anchor.fraction = fraction;
    if (correction != 0) {
      return (newPosition.pixels + correction).clamp(
        newPosition.minScrollExtent,
        newPosition.maxScrollExtent,
      );
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

class _ChromeScope extends InheritedWidget {
  const _ChromeScope({required this.controller, required super.child});
  final DScrollChromeController controller;

  @override
  bool updateShouldNotify(_ChromeScope oldWidget) =>
      controller != oldWidget.controller;
}

class _ScrollIntent {
  bool userScrolling = false;
  ScrollDirection direction = ScrollDirection.idle;
  double? endContentExtent;
  bool get holdAtEnd => endContentExtent != null;
}
