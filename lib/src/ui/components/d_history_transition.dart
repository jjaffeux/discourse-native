import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/tokens.dart';
import '../foundation/d_route_scope.dart';

/// A tab among ordered tabs: which one, and where it stands among them.
typedef DHistoryTab = ({Object id, int index});

/// The stationary rounded boundary shared by a set of tab pages.
///
/// Insets locate the page inside the captured area, leaving its gutters clear.
final class DHistoryTabClipper extends CustomClipper<RRect> {
  const DHistoryTabClipper({
    required this.borderRadius,
    this.insets = EdgeInsets.zero,
  });

  final BorderRadius borderRadius;
  final EdgeInsets insets;

  @override
  RRect getClip(Size size) =>
      borderRadius.toRRect(insets.deflateRect(Offset.zero & size));

  @override
  bool shouldReclip(DHistoryTabClipper oldClipper) =>
      borderRadius != oldClipper.borderRadius || insets != oldClipper.insets;
}

/// A navigation action available from the history root. Without a [preview],
/// the page stays still until release and [onOpen] can present a menu sheet.
/// A live [preview] reveals a navigation surface over the whole frame.
/// Keep it supplied while open, with [entry] equal to the transition's entry.
/// The transition retains [preview] as the live navigation surface in both
/// states. Keep the reading page in [DHistoryTransition.child].
final class DHistoryNavigation {
  const DHistoryNavigation({
    required this.entry,
    this.preview,
    required this.onOpen,
  });

  final Object entry;
  final Widget? preview;
  final VoidCallback onOpen;
}

/// An inert destination rebuilt for a swipe. [frameTop] is its resting top
/// inside the transition's frame. Omit it to align with the current page.
final class DHistoryPagePreview {
  const DHistoryPagePreview({required this.child, this.frameTop});

  final Widget child;
  final double? frameTop;
}

/// Interactive edge swipes over a single live history page.
///
/// Give each visit a stable [entry] identity and change [history] when its owner
/// or journey changes. Adjacent identities select visual previews; callbacks
/// change the actual history only after a committed swipe finishes. Short drags
/// spring back without invoking a callback. Null callbacks disable that history
/// direction.
/// The incoming page grows from 94% to full size with the swipe. Shallow
/// parallax separates the pages during a drag. Background
/// pages stay inside the viewport, shrinking as a forward page covers them.
/// A destination that sat higher in the frame than this page, such as a sheet
/// raised over a header, is drawn where it sat: an incoming page covers that
/// band as it arrives, and a revealed page shows there only where this page
/// has left. Paint the page above such chrome while [swipeOf] is non-null.
/// The background page lightens as it is revealed and darkens as it is covered.
/// Tab switches slide directionally, fading the incoming page over the outgoing
/// snapshot so solid page fills do not expose the surrounding canvas.
///
/// History previews are in-memory snapshots of up to eight recently visited
/// pages. [rebuildPreview] can reconstruct a destination from its entry when
/// its snapshot is missing. If no preview is available, the current page
/// stays in place during the swipe and navigation happens on release.
/// A destination replaced in place, with this page and [history] unchanged,
/// carries a swipe toward it on to the replacement: a live Back preview draws
/// it as it is, otherwise [rebuildPreview] draws it, and a swipe that neither
/// can draw is cancelled.
/// Supply [previousPreview] for a live Back preview. It stays mounted offstage
/// and has no focus, semantics or interaction during the swipe.
/// Theme, viewport width and history changes discard snapshots. Memory pressure
/// releases forward previews but retains the bounded chain behind this page,
/// including the underlays needed when dismissing nested reading sheets.
/// App lifecycle changes cancel gestures while retaining page snapshots.
/// Reduced motion keeps the page stationary while preserving the gestures.
/// Departures are still captured for descendant reading-sheet underlays.
/// Keyboard insets do not invalidate those departure snapshots.
class DHistoryTransition extends StatefulWidget {
  const DHistoryTransition({
    super.key,
    required this.history,
    required this.entry,
    required this.child,
    this.previousEntry,
    this.nextEntry,
    this.previousPreview,
    this.rebuildPreview,
    this.navigation,
    this.backSwipeAnywhere = false,

    this.onBack,
    this.onForward,
    this.tab,
    this.tabOwner,
    this.tabClipper,
    this.frameBuilder,
    this.foregroundBuilder,
  }) : assert(tab == null || tabOwner != null);

  /// The previous visit's inert snapshot for a descendant reading sheet.
  ///
  /// The image stays aligned with this transition's captured page, including
  /// any padding between the capture boundary and the sheet. It retains its
  /// aspect ratio when the available height changes. Native owns the image
  /// lifetime.
  ///
  /// A visit that was never painted here has no image: one restored at launch
  /// and covered before its first frame, or one whose image a theme or width
  /// change discarded. [rebuild] then reconstructs it from its entry, as
  /// [rebuildPreview] does for a swipe, and it is drawn inert where its image
  /// would sit. Returns `null` when there is neither.
  static Widget? previousPageUnderlayOf(
    BuildContext context, {
    DHistoryPagePreview? Function(Object entry)? rebuild,
  }) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_HistoryPageScope>();
    if (scope == null) return null;
    final image = scope.previousImage;
    final entry = scope.previousEntry;
    final rebuilt = image == null && entry != null
        ? rebuild?.call(entry)
        : null;
    final Widget underlay;
    if (image != null) {
      underlay = _HistorySnapshotUnderlay(
        image: image,
        imageOffset: scope.previousPageOffset,
      );
    } else if (rebuilt != null) {
      underlay = TickerMode(
        enabled: false,
        child: _HistoryRebuiltUnderlay(
          frameTop: rebuilt.frameTop,
          geometry: scope.pageGeometry,
          child: rebuilt.child,
        ),
      );
    } else {
      return null;
    }
    return ExcludeSemantics(
      child: ExcludeFocus(child: IgnorePointer(child: underlay)),
    );
  }

  /// Whether a descendant page should play its own entrance.
  /// Returning to an earlier visit, switching tabs, and committing an edge
  /// swipe already reveal that page without another entrance transition.
  static bool shouldAnimatePageEntranceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_HistoryPageScope>()
          ?.animatePageEntrance ??
      true;

  /// Keeps a returning page's retained image visible until the page is ready.
  ///
  /// A committed swipe always hands its image off. Any other return to the
  /// previous visit, such as a dismissed sheet or Back, shows the image only
  /// once its page calls this.
  ///
  /// Call while building the page's initial loading frame. Release the returned
  /// callback when its reading position and content have finished layout, or
  /// when the page is disposed. All holders must release before the image fades
  /// away. Returns `null` outside a handoff. Navigation and owner changes
  /// cancel the handoff and make old release callbacks inert.
  static VoidCallback? deferPageRevealOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_HistoryPageScope>()
      ?.deferReveal();

  /// The destination and progress of an edge swipe, including its settle.
  ///
  /// Descendants of [frameBuilder] can use this to move navigation chrome with
  /// the page. Returns null at rest, during tab switches, and in reduced motion.
  static ({Object entry, double progress})? swipeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HistorySwipeScope>()?.swipe;

  /// The navigation reveal, from zero on the page to one on navigation.
  ///
  /// Includes button transitions, interactive swipes, and their reversals.
  static double navigationProgressOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_HistoryNavigationScope>()
          ?.progress ??
      0;

  final Object history;
  final Object entry;
  final Object? previousEntry;
  final Object? nextEntry;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final Widget child;

  /// The top leading 80 by 56 logical pixels of this gesture surface open
  /// navigation when it has a live preview. Mount below the system safe area.
  /// The touch-down position selects the destination for the whole gesture.
  /// RTL mirrors the corner and swipe direction. This takes priority over Back.
  /// When Back is unavailable, its gesture region also opens navigation.
  final DHistoryNavigation? navigation;

  /// Accept Back swipes across the surface, including retained page sheets.
  /// Descendant horizontal controls keep their gestures. Forward stays on the
  /// trailing edge. When Back is unavailable, supplied [navigation] opens across
  /// the surface instead.
  final bool backSwipeAnywhere;

  /// Places the animated page within stationary navigation chrome.
  ///
  /// The whole returned frame accepts edge swipes, including its padding and
  /// chrome. Page history moves and captures only the supplied page. Navigation
  /// previews cover the frame; chrome stays outside their horizontal movement.
  /// Use [navigationProgressOf] for vertical chrome motion and opacity.
  /// Insert it once with bounded width and height. Without a builder it fills the
  /// gesture surface.
  final Widget Function(BuildContext context, Widget page)? frameBuilder;

  /// Wraps the complete transition in chrome that stays above moving pages.
  ///
  /// Floating navigation footers belong here so page snapshots cannot cover
  /// them. This chrome is excluded from snapshots and can follow [swipeOf].
  final Widget Function(BuildContext context, Widget frame)? foregroundBuilder;

  /// A live previous navigation surface, kept ready before the first swipe.
  ///
  /// Do not supply a second renderer for a history page; its snapshot is used
  /// automatically. A [GlobalKey] can preserve it when it becomes [child].
  final Widget? previousPreview;

  /// Resolves an adjacent entry once, when an animated swipe lacks artwork.
  /// The returned page is mounted only for that swipe, without focus, input,
  /// semantics or tickers. It must leave the active visit untouched.
  final DHistoryPagePreview? Function(Object entry)? rebuildPreview;

  /// The selected tab and its visual order. Another tab slides and fades the
  /// pages towards its index, mirrored in RTL, even when [history] resets for
  /// it. Only the destination is live; the outgoing page uses a bounded
  /// snapshot. The same tab at another index, as when tabs are reordered,
  /// moves nothing.
  final DHistoryTab? tab;

  /// Account/site identity for tab transitions. Changing owners clears images
  /// immediately and never animates the previous owner's content.
  final Object? tabOwner;

  /// Clips both moving layers to a fixed page outline during tab changes.
  ///
  /// Applied only when both tabs supply a clipper. Leave null on navigation
  /// surfaces with another outline. Edge swipes retain their moving outlines.
  final DHistoryTabClipper? tabClipper;

  @override
  State<DHistoryTransition> createState() => _DHistoryTransitionState();
}

enum _HistoryDirection {
  back,
  forward,
  openNavigation;

  bool get isBack => this != forward;
}

class _HistorySwipe {
  _HistorySwipe({
    required this.direction,
    required this.entry,
    required this.animated,
    this.rebuiltPreview,
  });

  final _HistoryDirection direction;
  final Object entry;
  final bool animated;
  final DHistoryPagePreview? rebuiltPreview;
  double distance = 0;
  bool settling = false;
}

class _DHistoryTransitionState extends State<DHistoryTransition>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _edgeWidth = 48.0;
  static const _navigationCorner = Size(80, 56);
  static const _commitDistance = 64.0;
  static const _previewScale = .94;
  // Match the horizontal inset from centered scaling, so the background's
  // leading edge stays visible instead of sliding outside the viewport.
  static const _parallax = (1 - _previewScale) / 2;
  static const _tabTravel = 24.0;
  static const _tabDuration = Duration(milliseconds: 300);

  final _boundary = GlobalKey();
  final _frameBoundary = GlobalKey();
  final _previews =
      <
        Object,
        ({
          ui.Image image,
          _HistoryFrameSnapshot? frame,
          Object? previousEntry,
          Offset origin,
        })
      >{};
  final _pointers = <int>{};
  final _revealHolds = <Object>{};
  bool _handingOff = false;
  bool _handoffCovers = false;
  bool _revealScheduled = false;
  late final _progress = AnimationController(vsync: this);
  ui.Image? _preview;
  double _previewPageTop = 0;
  _HistoryFrameSnapshot? _navigationDeparture;
  Offset? _previewOrigin;
  Object? _environment;
  Object? _committedEntry;
  Size _size = Size.zero;
  Size _frameSize = Size.zero;
  double _gestureWidth = 0;
  _HistorySwipe? _swipe;
  bool _switchingTab = false;
  bool _switchingNavigation = false;
  bool _clipTab = false;
  bool _animatePageEntrance = true;
  bool _pageHadKeyboard = false;
  double _tabSign = 1;
  int _generation = 0;

  ModalRoute<Object?>? _route;
  Listenable? _routeStatus;

  bool get _routeIsCurrent => _route?.isCurrent ?? true;
  bool get _coveringPage => _handingOff && _handoffCovers;
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  bool get _back => _swipe?.direction.isBack ?? false;
  bool get _openingNavigation =>
      _swipe?.direction == _HistoryDirection.openNavigation;
  bool get _openingMenu =>
      _openingNavigation && widget.navigation?.preview == null;
  double get _sign => _back != _rtl ? 1 : -1;
  bool get _navigationOpen => widget.navigation?.entry == widget.entry;
  bool get _navigationTransition =>
      _openingNavigation || _navigationOpen || _switchingNavigation;
  double get _navigationProgress {
    if (MediaQuery.disableAnimationsOf(context)) return _navigationOpen ? 1 : 0;
    if (_switchingNavigation) {
      return _navigationOpen ? _progress.value : 1 - _progress.value;
    }
    if (_openingNavigation) return _progress.value;
    if (_navigationOpen && _swipe != null) return 1 - _progress.value;
    return _navigationOpen ? 1 : 0;
  }

  ({Object entry, VoidCallback navigate})? _destination(
    _HistoryDirection direction,
  ) {
    final (entry, navigate) = switch (direction) {
      _HistoryDirection.back => (widget.previousEntry, widget.onBack),
      _HistoryDirection.forward => (widget.nextEntry, widget.onForward),
      _HistoryDirection.openNavigation => (
        widget.navigation?.entry,
        widget.navigation?.onOpen,
      ),
    };
    return entry == null || navigate == null
        ? null
        : (entry: entry, navigate: navigate);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    final environment = (
      Theme.of(context),
      media.copyWith(
        viewInsets: EdgeInsets.zero,
        padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
      ),
      Directionality.of(context),
    );
    if (_environment != environment) {
      _environment = environment;
      _clear();
    }
    _route = DRouteScope.routeOf(context);
    final status = DRouteScope.statusOf(context);
    if (!identical(status, _routeStatus)) {
      _routeStatus?.removeListener(_routeStatusChanged);
      _routeStatus = status?..addListener(_routeStatusChanged);
    }
    _routeStatusChanged();
  }

  void _routeStatusChanged() {
    if (!_routeIsCurrent) _resetGesture();
  }

  @override
  void didUpdateWidget(DHistoryTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final committed = _committedEntry == widget.entry;
    final wasNavigation = oldWidget.navigation?.entry == oldWidget.entry;
    final navigationChanged = wasNavigation || _navigationOpen;
    _committedEntry = null;
    if (oldWidget.entry != widget.entry ||
        oldWidget.history != widget.history) {
      _animatePageEntrance =
          !committed &&
          widget.entry != oldWidget.previousEntry &&
          oldWidget.history == widget.history &&
          oldWidget.tab?.id == widget.tab?.id;
    }
    if (oldWidget.tabOwner != widget.tabOwner) {
      _clear();
    } else if ((oldWidget.tab, widget.tab) case (final was?, final now?)
        when was.id != now.id &&
            !committed &&
            !MediaQuery.disableAnimationsOf(context) &&
            _routeIsCurrent) {
      final keepDeparture = oldWidget.history == widget.history;
      final boundary = _boundary.currentContext?.findRenderObject();
      // The page boundary is offstage while the live sidebar is open. Only
      // the frame contains the outgoing sidebar artwork.
      final image = wasNavigation || (_navigationOpen && !keepDeparture)
          ? null
          : _coveringPage
          ? _preview?.clone()
          : boundary is _HistoryRepaintBoundary
          ? boundary.snapshot(MediaQuery.devicePixelRatioOf(context))
          : null;
      final frameImage = navigationChanged
          ? _navigationDeparture?.clone() ?? _snapshotFrame()
          : null;
      if (keepDeparture) {
        _resetGesture();
        if (image != null) {
          _remember(
            oldWidget.entry,
            oldWidget.previousEntry,
            image.clone(),
            frame: frameImage?.clone(),
          );
        }
      } else {
        _clear();
      }
      _preview = navigationChanged ? frameImage?.image : image;
      _previewPageTop = frameImage?.pageTop ?? 0;
      if (navigationChanged) image?.dispose();
      _tabSign = (now.index > was.index ? 1 : -1) * (_rtl ? -1.0 : 1.0);
      _switchingTab = true;
      _switchingNavigation = navigationChanged;
      _clipTab = oldWidget.tabClipper != null && widget.tabClipper != null;
      unawaited(_animateTab());
    } else if (oldWidget.history != widget.history) {
      _clear();
    } else if (oldWidget.entry != widget.entry) {
      // The descendant still contains the outgoing page's last painted frame.
      // Reuse earlier artwork if the outgoing frame was laid out for a
      // keyboard. Its composer would sit above a gap on the return swipe.
      final boundary = _boundary.currentContext?.findRenderObject();
      if (!wasNavigation &&
          (!_pageHadKeyboard || _navigationOpen) &&
          !_coveringPage &&
          boundary is _HistoryRepaintBoundary) {
        final image = boundary.snapshot(MediaQuery.devicePixelRatioOf(context));
        if (image != null) {
          _remember(
            oldWidget.entry,
            oldWidget.previousEntry,
            image,
            frame: _navigationOpen
                ? _navigationDeparture?.clone() ?? _snapshotFrame()
                : null,
          );
        }
      }
      _resetGesture();
      // A committed swipe already shows its destination's image. Any other
      // return to the previous visit shows it only over a page that defers
      // its reveal, so a page that is ready never shows a stale image.
      if ((committed || widget.entry == oldWidget.previousEntry) &&
          !navigationChanged) {
        final destination = _previews[widget.entry];
        if (destination != null) {
          _preview = destination.image.clone();
          _previewOrigin = destination.origin;
          _handingOff = true;
          _handoffCovers = committed;
          _queuePageReveal();
        }
      }
    } else if (_retargetSwipe(oldWidget)) {
      // The swipe goes on toward the visit now in its destination's place.
    } else if (_swipe case final swipe?
        when _destination(swipe.direction)?.entry != swipe.entry ||
            (swipe.rebuiltPreview != null && widget.rebuildPreview == null) ||
            (swipe.animated &&
                swipe.direction == _HistoryDirection.back &&
                _preview == null &&
                swipe.rebuiltPreview == null &&
                widget.previousPreview == null)) {
      _resetGesture();
    }
  }

  /// A destination replaced in place, with the current visit and history
  /// unchanged, is the same step in the journey drawn anew, such as a
  /// placeholder page that became the page it stood for. A swipe toward it,
  /// settling or not, goes on toward the replacement, drawn from a rebuilt
  /// preview since no image of it exists. Answers whether it did.
  bool _retargetSwipe(DHistoryTransition oldWidget) {
    final swipe = _swipe;
    if (swipe == null || _navigationOpen) return false;
    final was = switch (swipe.direction) {
      _HistoryDirection.back => oldWidget.previousEntry,
      _HistoryDirection.forward => oldWidget.nextEntry,
      _HistoryDirection.openNavigation => null,
    };
    final entry = _destination(swipe.direction)?.entry;
    if (was != swipe.entry || entry == null || entry == swipe.entry) {
      return false;
    }
    // A live Back preview draws the replacement itself, as when the swipe
    // started.
    final live =
        swipe.direction == _HistoryDirection.back &&
        widget.previousPreview != null;
    final rebuilt = swipe.animated && !live
        ? widget.rebuildPreview?.call(entry)
        : null;
    if (swipe.animated && !live && rebuilt == null) return false;
    _swipe =
        _HistorySwipe(
            direction: swipe.direction,
            entry: entry,
            animated: swipe.animated,
            rebuiltPreview: rebuilt,
          )
          ..distance = swipe.distance
          ..settling = swipe.settling;
    final image = _preview;
    _preview = null;
    if (image != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
    }
    _previewOrigin = switch (rebuilt?.frameTop) {
      final top? => Offset(_pageOrigin().dx, top),
      null => null,
    };
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      setState(() {
        _committedEntry = null;
        _resetGesture();
        _pointers.clear();
      });
    }
  }

  @override
  // iOS sends memory pressure on ordinary backgrounding. Back pages still
  // supply the visible underlays when the current sheet is pulled down.
  void didHaveMemoryPressure() =>
      setState(() => _clear(retainBackHistory: true));

  void _resetGesture() {
    _generation++;
    _handingOff = false;
    _handoffCovers = false;
    _revealHolds.clear();
    _revealScheduled = false;
    _swipe = null;
    _switchingTab = false;
    _switchingNavigation = false;
    _clipTab = false;
    _progress.stop();
    if (_progress.value != 0) _progress.value = 0;
    final preview = _preview;
    _preview = null;
    _previewPageTop = 0;
    _navigationDeparture?.dispose();
    _navigationDeparture = null;
    _previewOrigin = null;
    // A RawImage from this frame may still own the old handle until rebuild.
    if (preview != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => preview.dispose());
    }
  }

  void _clear({bool retainBackHistory = false}) {
    _committedEntry = null;
    _resetGesture();
    _pointers.clear();
    final retained = <Object>{};
    if (retainBackHistory) {
      var entry = widget.previousEntry;
      while (entry != null && retained.add(entry)) {
        entry = _previews[entry]?.previousEntry;
      }
    }
    _previews.removeWhere((entry, preview) {
      if (retained.contains(entry)) return false;
      preview.image.dispose();
      preview.frame?.dispose();
      return true;
    });
  }

  _HistoryFrameSnapshot? _snapshotFrame() {
    final boundary = _frameBoundary.currentContext?.findRenderObject();
    final image = boundary is _HistoryRepaintBoundary
        ? boundary.snapshot(MediaQuery.devicePixelRatioOf(context))
        : null;
    return image == null
        ? null
        : _HistoryFrameSnapshot(image, _pageOrigin().dy);
  }

  void _remember(
    Object entry,
    Object? previousEntry,
    ui.Image image, {
    _HistoryFrameSnapshot? frame,
  }) {
    final previous = _previews.remove(entry);
    previous?.image.dispose();
    previous?.frame?.dispose();
    _previews[entry] = (
      image: image,
      frame: frame,
      previousEntry: previousEntry,
      origin: _pageOrigin(),
    );
    while (_previews.length > 8) {
      final evicted = _previews.remove(_previews.keys.first)!;
      evicted.image.dispose();
      evicted.frame?.dispose();
    }
  }

  _HistoryPageGeometry _pageGeometry() =>
      (page: _size, frameHeight: _frameSize.height, origin: _pageOrigin());

  Offset _pageOrigin() {
    final frame = context.findRenderObject();
    RenderObject? page = _boundary.currentContext?.findRenderObject();
    var origin = Offset.zero;
    // Use layout offsets: the outgoing page may still carry its swipe transform
    // when it is captured, but that transform is not part of its resting frame.
    while (page != null && page != frame) {
      final data = page.parentData;
      if (data is BoxParentData) origin += data.offset;
      page = page.parent;
    }
    return origin;
  }

  bool _allowsPointer(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch ||
        _pointers.length > 1 ||
        _swipe != null ||
        _switchingTab ||
        !_routeIsCurrent ||
        _size.isEmpty ||
        _gestureWidth <= _edgeWidth * 2) {
      return false;
    }
    return _allowsDirection(event.localPosition, _rtl ? -1 : 1) ||
        _allowsDirection(event.localPosition, _rtl ? 1 : -1);
  }

  bool _navigationOrigin(Offset position) {
    final navigation = widget.navigation;
    if (navigation == null || _navigationOpen) return false;
    final leading = _rtl ? _gestureWidth - position.dx : position.dx;
    final inBackRegion = widget.backSwipeAnywhere || leading <= _edgeWidth;
    if (navigation.preview == null) {
      return widget.previousEntry == null && inBackRegion;
    }
    return (position.dy >= 0 &&
            position.dy < _navigationCorner.height &&
            leading < _navigationCorner.width) ||
        ((widget.previousEntry == null || widget.onBack == null) &&
            inBackRegion);
  }

  _HistoryDirection? _directionAt(Offset origin, double distance) {
    final leading = _rtl ? _gestureWidth - origin.dx : origin.dx;
    final back = _rtl ? distance < 0 : distance > 0;
    if (!back) {
      return leading >= _gestureWidth - _edgeWidth
          ? _HistoryDirection.forward
          : null;
    }
    if (_navigationOrigin(origin)) return _HistoryDirection.openNavigation;
    return widget.backSwipeAnywhere || leading <= _edgeWidth
        ? _HistoryDirection.back
        : null;
  }

  bool _allowsDirection(Offset origin, double distance) {
    final direction = _directionAt(origin, distance);
    return direction != null && _destination(direction) != null;
  }

  void _start(DragStartDetails details, double distance) {
    if (_pointers.length != 1 || !_routeIsCurrent) return;
    final direction = _directionAt(details.localPosition, distance);
    if (direction == null) return;
    final entry = _destination(direction)?.entry;
    if (entry == null) return;
    setState(() {
      if (_handingOff) _resetGesture();
      if (direction == _HistoryDirection.openNavigation &&
          widget.navigation!.preview == null) {
        _swipe = _HistorySwipe(
          direction: direction,
          entry: entry,
          animated: false,
        );
        return;
      }
      final preview = _previews[entry];
      final image = _navigationOpen ? preview?.frame?.image : preview?.image;
      final motion = !MediaQuery.disableAnimationsOf(context);
      final live =
          direction == _HistoryDirection.openNavigation ||
          (direction == _HistoryDirection.back &&
              widget.previousPreview != null);
      final rebuilt = motion && !live && image == null && !_navigationOpen
          ? widget.rebuildPreview?.call(entry)
          : null;
      final animated = motion && (image != null || live || rebuilt != null);
      _swipe = _HistorySwipe(
        direction: direction,
        entry: entry,
        animated: animated,
        rebuiltPreview: rebuilt,
      );
      if (_openingNavigation) _navigationDeparture = _snapshotFrame();
      _preview = animated ? image?.clone() : null;
      _previewPageTop = _navigationOpen ? preview?.frame?.pageTop ?? 0 : 0;
      _previewOrigin = switch (rebuilt?.frameTop) {
        final top? => Offset(_pageOrigin().dx, top),
        null => animated && !_navigationTransition ? preview?.origin : null,
      };
    });
  }

  void _update(DragUpdateDetails details) {
    final swipe = _swipe;
    if (swipe == null || swipe.settling) return;
    if (!_routeIsCurrent || _pointers.length > 1) {
      unawaited(_settle(false));
      return;
    }
    final width = _navigationTransition ? _gestureWidth : _size.width;
    swipe.distance = (swipe.distance + details.primaryDelta! * _sign).clamp(
      0,
      width,
    );
    if (swipe.animated) _progress.value = swipe.distance / width;
  }

  void _end(DragEndDetails details) {
    final swipe = _swipe;
    if (swipe == null || swipe.settling) return;
    final velocity = (details.primaryVelocity ?? 0) * _sign;
    if (_openingMenu) {
      unawaited(_settle(swipe.distance > 90 || velocity > 500));
      return;
    }
    final commit = velocity.abs() >= 650
        ? velocity > 0 && swipe.distance > 0
        : swipe.distance >= _commitDistance;
    unawaited(_settle(commit, velocity: velocity));
  }

  Future<void> _settle(bool commit, {double velocity = 0}) async {
    final swipe = _swipe;
    if (swipe == null || swipe.settling) return;
    swipe.settling = true;
    final generation = ++_generation;
    if (swipe.animated) {
      final remaining = commit ? 1 - _progress.value : _progress.value;
      final milliseconds = velocity > 0 && commit
          ? (remaining * _size.width / velocity * 1000).clamp(
              DMotion.close.inMilliseconds,
              DMotion.change.inMilliseconds,
            )
          : (DMotion.change.inMilliseconds * math.sqrt(remaining)).clamp(
              DMotion.close.inMilliseconds,
              DMotion.change.inMilliseconds,
            );
      try {
        await _progress
            .animateTo(
              commit ? 1 : 0,
              duration: DMotion.duration(
                context,
                Duration(milliseconds: milliseconds.round()),
              ),
              curve: Curves.easeOutCubic,
            )
            .orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted || generation != _generation) return;
    // The swipe may have gone on toward a destination replaced in place.
    final target = _swipe?.entry ?? swipe.entry;
    final destination = commit && _routeIsCurrent
        ? _destination(swipe.direction)
        : null;
    final navigate = destination?.entry == target
        ? destination?.navigate
        : null;
    // A sidebar changes tabIndex as well as entry. The drag has already carried
    // it into place, so its committed update must not start another animation.
    _committedEntry = navigate != null && !_openingMenu ? target : null;
    final departure = navigate == null ? null : _navigationDeparture;
    if (departure != null) _navigationDeparture = null;
    setState(_resetGesture);
    _navigationDeparture = departure;
    navigate?.call();
  }

  VoidCallback? _deferPageReveal() {
    if (!_handingOff || _progress.isAnimating) return null;
    _handoffCovers = true;
    final hold = Object();
    _revealHolds.add(hold);
    return () {
      if (!mounted || !_revealHolds.remove(hold)) return;
      _queuePageReveal();
    };
  }

  void _queuePageReveal() {
    if (!_handingOff || _revealScheduled) return;
    _revealScheduled = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      _revealScheduled = false;
      if (!_handoffCovers) {
        setState(_resetGesture);
      } else if (_revealHolds.isEmpty) {
        unawaited(_revealPage());
      } else {
        // A page that deferred while laying out was built without the
        // exclusions below. Apply them from the next frame.
        setState(() {});
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _revealPage() async {
    final generation = _generation;
    try {
      await _progress
          .animateTo(
            1,
            duration: DMotion.duration(context, DMotion.close),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted && generation == _generation) setState(_resetGesture);
  }

  Future<void> _animateTab() async {
    final generation = _generation;
    try {
      await _progress
          .animateTo(
            1,
            duration: DMotion.duration(
              context,
              _switchingNavigation ? DMotion.change : _tabDuration,
            ),
            curve: _switchingNavigation
                ? Curves.easeOutCubic
                : Curves.easeInOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted && generation == _generation) setState(_resetGesture);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routeStatus?.removeListener(_routeStatusChanged);
    _clear();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _pageHadKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      _gestureWidth = constraints.maxWidth;
      if (_frameSize != constraints.biggest) {
        final widthChanged = _frameSize.width != constraints.maxWidth;
        _frameSize = constraints.biggest;
        if (widthChanged) {
          _clear();
        } else if (_swipe != null) {
          _resetGesture();
        }
      }
      final page = _buildPage(context);
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          _pointers.add(event.pointer);
          if (_pointers.length > 1) unawaited(_settle(false));
        },
        onPointerUp: (event) => _pointers.remove(event.pointer),
        onPointerCancel: (event) {
          _pointers.remove(event.pointer);
          unawaited(_settle(false));
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: {
            _HistoryEdgeRecognizer:
                GestureRecognizerFactoryWithHandlers<_HistoryEdgeRecognizer>(
                  _HistoryEdgeRecognizer.new,
                  (recognizer) => recognizer
                    ..allowsPointer = _allowsPointer
                    ..allowsDirection = _allowsDirection
                    ..onlyAcceptDragOnThreshold = true
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onStart = (details) {
                      _start(details, recognizer.globalDistanceMoved);
                    }
                    ..onUpdate = _update
                    ..onEnd = _end
                    ..onCancel = () => unawaited(_settle(false)),
                ),
          },
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, child) => _HistoryNavigationScope(
              progress: _navigationProgress,
              child: _HistorySwipeScope(
                swipe: switch (_swipe) {
                  final swipe? when swipe.animated => (
                    entry: swipe.entry,
                    progress: _progress.value,
                  ),
                  _ => null,
                },
                child: child!,
              ),
            ),
            child: Builder(
              builder: (context) {
                final frame = _buildNavigationFrame(context, page);
                return widget.foregroundBuilder?.call(context, frame) ?? frame;
              },
            ),
          ),
        ),
      );
    },
  );

  Widget _navigationMotion(
    BuildContext context,
    Widget child, {
    required double width,
    bool navigation = false,
  }) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final p = _navigationTransition && !reduced ? _progress.value : 0.0;
    final switching = _switchingNavigation && !reduced;
    final returning = !switching && _navigationOpen && p > 0;
    final revealing = navigation && !_navigationOpen;
    final scale = revealing
        ? _previewScale + (1 - _previewScale) * p
        : switching || !_navigationTransition || _back
        ? 1.0
        : 1 - (1 - _previewScale) * p;
    final translation = revealing
        ? -_sign * width * _parallax * (1 - p)
        : switching
        ? _tabSign * width * (1 - p)
        : _sign * width * p * (_back ? 1 : _parallax);
    final dimming = revealing
        ? .40 * (1 - p)
        : returning
        ? .40 * p
        : 0.0;
    return Transform.translate(
      key: navigation
          ? const ValueKey('history-live-navigation-frame')
          : const ValueKey('history-navigation-frame'),
      offset: Offset(translation, 0),
      child: Transform.scale(
        scale: scale,
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(
            DTokens.of(context).colors.scrim.withValues(alpha: dimming),
            BlendMode.srcATop,
          ),
          child: ExcludeSemantics(
            excluding: revealing,
            child: IgnorePointer(
              ignoring:
                  revealing ||
                  _navigationTransition && (_swipe != null || switching),
              child: ExcludeFocus(
                excluding: revealing,
                child: Opacity(
                  key: navigation
                      ? const ValueKey('history-live-sidebar-opacity')
                      : const ValueKey('history-sidebar-opacity'),
                  opacity: navigation || _navigationOpen
                      ? math.pow(_navigationProgress, 2).toDouble()
                      : 1,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavigationFrame(
    BuildContext context,
    Widget page,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final navigationSurface = switch (widget.navigation) {
        DHistoryNavigation(preview: final preview?) => RepaintBoundary(
          child: preview,
        ),
        _ => null,
      };
      final movingPage = AnimatedBuilder(
        animation: _progress,
        child: ExcludeFocus(
          excluding: _navigationOpen,
          child: Offstage(offstage: _navigationOpen, child: page),
        ),
        builder: (context, child) =>
            _navigationMotion(context, child!, width: width),
      );
      return _HistoryBoundary(
        key: _frameBoundary,
        child: AnimatedBuilder(
          animation: _progress,
          child: widget.frameBuilder == null
              ? movingPage
              : Builder(
                  builder: (context) =>
                      widget.frameBuilder!(context, movingPage),
                ),
          builder: (context, child) {
            final reduced = MediaQuery.disableAnimationsOf(context);
            final p = _navigationTransition && !reduced ? _progress.value : 0.0;
            final switching = _switchingNavigation && !reduced;
            final active = !switching && p > 0;
            final tokens = DTokens.of(context);
            final tint = active && _navigationOpen
                ? tokens.colors.scrim.withValues(alpha: .40 * (1 - p))
                : null;
            Widget preview(Widget content) => Transform.translate(
              offset: Offset(-_sign * width * (1 - p), 0),
              child: Transform.scale(
                scale: _previewScale + (1 - _previewScale) * p,
                child: ExcludeSemantics(
                  child: IgnorePointer(child: ExcludeFocus(child: content)),
                ),
              ),
            );
            final snapshot = _preview == null
                ? ColoredBox(color: _historyTintedFill(tokens.background, tint))
                : CustomPaint(
                    key: const ValueKey('history-frame-preview'),
                    painter: _HistoryFramePainter(
                      _preview!,
                      _previewPageTop,
                      _navigationProgress,
                      tint,
                    ),
                    child: const SizedBox.expand(),
                  );
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (switching)
                    Transform.translate(
                      key: const ValueKey('history-outgoing-navigation'),
                      offset: Offset(-_tabSign * width * p, 0),
                      child: ExcludeSemantics(
                        child: IgnorePointer(
                          child: Opacity(
                            key: const ValueKey(
                              'history-outgoing-sidebar-opacity',
                            ),
                            opacity: !_navigationOpen
                                ? math.pow(1 - p, 2).toDouble()
                                : 1,
                            child: snapshot,
                          ),
                        ),
                      ),
                    ),
                  if (navigationSurface != null)
                    Offstage(
                      key: const ValueKey('history-live-navigation'),
                      offstage: !_navigationOpen && !_openingNavigation,
                      // Kept for the swipe that reveals it; out of sight it
                      // neither animates nor follows what it listens to.
                      child: TickerMode(
                        enabled: _navigationOpen || _openingNavigation,
                        child: _navigationMotion(
                          context,
                          navigationSurface,
                          width: width,
                          navigation: true,
                        ),
                      ),
                    ),
                  if (active && _navigationOpen) preview(snapshot),
                  child!,
                ],
              ),
            );
          },
        ),
      );
    },
  );

  Widget _buildPage(BuildContext context) {
    final tokens = DTokens.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        final previous = _previews[widget.previousEntry];
        // A live previous preview is laid out in this page's box, unaligned.
        final destinationOrigin =
            _swipe?.animated != true || _back && widget.previousPreview != null
            ? null
            : _previewOrigin;
        return ClipRect(
          clipper: _HistoryPageClipper(destinationOrigin, _pageOrigin),
          child: AnimatedBuilder(
            animation: _progress,
            child: _HistoryPageScope(
              previousImage: previous?.image,
              previousEntry: widget.previousEntry,
              previousPageOffset: () =>
                  (previous?.origin ?? Offset.zero) - _pageOrigin(),
              pageGeometry: _pageGeometry,
              animatePageEntrance: _animatePageEntrance,
              handingOff: _handingOff,
              deferReveal: _deferPageReveal,
              child: _HistoryBoundary(key: _boundary, child: widget.child),
            ),
            builder: (context, child) {
              final switching =
                  _switchingTab && !_switchingNavigation && !reducedMotion;
              final p = reducedMotion || _navigationTransition || _handingOff
                  ? 0.0
                  : _progress.value;
              final active = !switching && p > 0;
              // Tint only painted pixels. A rectangular scrim would also
              // darken transparent page gutters and rounded corners.
              final dimColor = tokens.colors.scrim.withValues(
                alpha: active ? .40 * (_back ? 1 - p : p) : 0,
              );
              final dim = ColorFilter.mode(dimColor, BlendMode.srcATop);
              const clear = ColorFilter.mode(
                Colors.transparent,
                BlendMode.srcATop,
              );
              const elevation = BoxDecoration(boxShadow: []);
              Widget preview(ui.Image image, {Color? tint}) => ExcludeSemantics(
                child: IgnorePointer(
                  child: Flow(
                    clipBehavior: Clip.none,
                    delegate: _HistoryImageAlignment(
                      () => _previewOrigin == null
                          ? Offset.zero
                          : _previewOrigin! - _pageOrigin(),
                    ),
                    children: [
                      RawImage(
                        image: image,
                        color: tint,
                        colorBlendMode: BlendMode.srcATop,
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                      ),
                    ],
                  ),
                ),
              );
              final rebuilt = _swipe?.rebuiltPreview;
              final rebuiltPage = rebuilt == null
                  ? null
                  : rebuilt.frameTop == null
                  ? rebuilt.child
                  : Flow(
                      clipBehavior: Clip.none,
                      delegate: _HistoryImageAlignment(
                        () => _previewOrigin! - _pageOrigin(),
                      ),
                      children: [
                        SizedBox(
                          height: math.max(
                            0,
                            _frameSize.height - rebuilt.frameTop!,
                          ),
                          child: rebuilt.child,
                        ),
                      ],
                    );
              final image = _preview;
              Widget previewLayer(
                Widget preview, {
                required bool back,
              }) => Offstage(
                key: ValueKey(
                  back ? 'history-previous-preview' : 'history-next-preview',
                ),
                offstage: !active || _back != back,
                child: Transform.translate(
                  offset: Offset(
                    back
                        ? -_sign * _size.width * _parallax * (1 - p)
                        : -_sign * _size.width * (1 - p),
                    0,
                  ),
                  child: Transform.scale(
                    scale: reducedMotion
                        ? 1
                        : _previewScale + (1 - _previewScale) * p,
                    child: DecoratedBox(
                      decoration: back ? const BoxDecoration() : elevation,
                      child: ExcludeSemantics(
                        child: IgnorePointer(
                          child: ExcludeFocus(
                            child: TickerMode(
                              enabled:
                                  rebuilt == null && active && _back == back,
                              child: preview,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              final pages = Stack(
                fit: StackFit.expand,
                children: [
                  if (!_openingNavigation && widget.previousPreview != null)
                    previewLayer(
                      ColorFiltered(
                        colorFilter: dim,
                        child: widget.previousPreview!,
                      ),
                      back: true,
                    )
                  else if (active &&
                      _back &&
                      (image != null || rebuiltPage != null))
                    ClipPath(
                      clipBehavior: Clip.hardEdge,
                      clipper: _HistoryRevealClipper(
                        destinationOrigin,
                        _pageOrigin,
                        _sign * _size.width * p,
                      ),
                      child: previewLayer(
                        rebuiltPage == null
                            ? preview(image!, tint: dimColor)
                            : ColorFiltered(
                                colorFilter: dim,
                                child: rebuiltPage,
                              ),
                        back: true,
                      ),
                    ),
                  if (switching)
                    Transform.translate(
                      key: const ValueKey('history-outgoing-tab'),
                      offset: Offset(-_tabSign * _tabTravel * p, 0),
                      child: ExcludeSemantics(
                        // Fading both layers exposes the canvas between them.
                        // Keep the departure behind the incoming fade.
                        child: RawImage(
                          image: _preview,
                          fit: BoxFit.fitWidth,
                          alignment: Alignment.topCenter,
                        ),
                      ),
                    ),
                  // The raised boundary admits the destination alone. This
                  // page's shadow stays inside its own box.
                  ClipRect(
                    clipBehavior: destinationOrigin == null
                        ? Clip.none
                        : Clip.hardEdge,
                    child: Transform.translate(
                      key: ValueKey(
                        switching
                            ? 'history-incoming-tab'
                            : 'history-live-page',
                      ),
                      offset: Offset(
                        switching
                            ? _tabSign * _tabTravel * (1 - p)
                            : _sign * _size.width * p * (_back ? 1 : _parallax),
                        0,
                      ),
                      child: Transform.scale(
                        scale: switching || _back
                            ? 1
                            : 1 - (1 - _previewScale) * p,
                        child: ColorFiltered(
                          colorFilter: _back ? clear : dim,
                          child: IgnorePointer(
                            ignoring: _swipe != null || switching,
                            child: ExcludeFocus(
                              excluding: _coveringPage,
                              child: ExcludeSemantics(
                                excluding: _coveringPage,
                                child: Opacity(
                                  opacity: switching ? p : 1,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (active &&
                      !_back &&
                      (image != null || rebuiltPage != null))
                    previewLayer(rebuiltPage ?? preview(image!), back: false),
                  if (_handingOff)
                    _HistoryHandoffCover(
                      covering: () => _coveringPage,
                      child: Opacity(
                        key: const ValueKey('history-page-handoff'),
                        opacity: 1 - _progress.value,
                        child: preview(_preview!),
                      ),
                    ),
                ],
              );
              final clipper = switching && _clipTab ? widget.tabClipper : null;
              return ClipRRect(
                clipBehavior: clipper == null ? Clip.none : Clip.antiAlias,
                clipper: clipper,
                child: pages,
              );
            },
          ),
        );
      },
    );
  }
}

/// How far above the live page a destination sat when it was captured.
double _historyLift(Offset? destination, ValueGetter<Offset> pageOrigin) =>
    destination == null ? 0 : math.max(0, pageOrigin().dy - destination.dy);

/// The page's own box, raised to admit a destination that sat higher.
///
/// The frame positions its page after laying it out, so the page's origin is
/// read when the clip is resolved for painting.
class _HistoryPageClipper extends CustomClipper<Rect> {
  const _HistoryPageClipper(this.destination, this.pageOrigin);
  final Offset? destination;
  final ValueGetter<Offset> pageOrigin;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    -_historyLift(destination, pageOrigin),
    size.width,
    size.height,
  );

  @override
  Rect getApproximateClipRect(Size size) => getClip(size);

  @override
  bool shouldReclip(_HistoryPageClipper oldClipper) =>
      destination != oldClipper.destination;
}

/// Bounds a revealed page to the live page's box, and above that box to the
/// band the live page has already left.
class _HistoryRevealClipper extends CustomClipper<Path> {
  const _HistoryRevealClipper(this.destination, this.pageOrigin, this.travel);
  final Offset? destination;
  final ValueGetter<Offset> pageOrigin;

  /// The live page's signed horizontal offset.
  final double travel;

  @override
  Path getClip(Size size) {
    final lift = _historyLift(destination, pageOrigin);
    final path = Path()..addRect(Offset.zero & size);
    if (lift > 0) {
      path.addRect(
        travel > 0
            ? Rect.fromLTRB(0, -lift, travel, 0)
            : Rect.fromLTRB(size.width + travel, -lift, size.width, 0),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(_HistoryRevealClipper oldClipper) =>
      destination != oldClipper.destination || travel != oldClipper.travel;
}

class _HistoryImageAlignment extends FlowDelegate {
  _HistoryImageAlignment(this.offset);
  final ValueGetter<Offset> offset;

  // A destination can be taller than the live page. Its image keeps its own
  // height instead of being cropped to this page's box.
  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth);

  @override
  void paintChildren(FlowPaintingContext context) {
    // The surrounding frame positions its page after laying it out. Resolve
    // the capture origin at paint, when the destination's position is final.
    final position = offset();
    context.paintChild(
      0,
      transform: Matrix4.translationValues(position.dx, position.dy, 0),
    );
  }

  @override
  bool shouldRepaint(_HistoryImageAlignment oldDelegate) =>
      offset != oldDelegate.offset;
}

class _HistorySwipeScope extends InheritedWidget {
  const _HistorySwipeScope({required this.swipe, required super.child});

  final ({Object entry, double progress})? swipe;

  @override
  bool updateShouldNotify(_HistorySwipeScope oldWidget) =>
      swipe != oldWidget.swipe;
}

class _HistoryNavigationScope extends InheritedWidget {
  const _HistoryNavigationScope({required this.progress, required super.child});

  final double progress;

  @override
  bool updateShouldNotify(_HistoryNavigationScope oldWidget) =>
      progress != oldWidget.progress;
}

class _HistoryFrameSnapshot {
  const _HistoryFrameSnapshot(this.image, this.pageTop);
  final ui.Image image;
  final double pageTop;

  _HistoryFrameSnapshot clone() =>
      _HistoryFrameSnapshot(image.clone(), pageTop);
  void dispose() => image.dispose();
}

class _HistoryFramePainter extends CustomPainter {
  const _HistoryFramePainter(this.image, this.pageTop, this.reveal, this.tint);
  final ui.Image image;
  final double pageTop, reveal;
  final Color? tint;

  @override
  void paint(Canvas canvas, Size size) {
    final ratio = image.width / size.width;
    final sourceTop = (pageTop * ratio).clamp(0.0, image.height.toDouble());
    final top = pageTop * (1 - reveal);
    final paint = Paint()..filterQuality = FilterQuality.low;
    if (tint case final color?) {
      paint.colorFilter = ColorFilter.mode(color, BlendMode.srcATop);
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTRB(
        0,
        sourceTop,
        image.width.toDouble(),
        image.height.toDouble(),
      ),
      Rect.fromLTWH(0, top, size.width, math.max(0, size.height - top)),
      paint,
    );
  }

  @override
  bool shouldRepaint(_HistoryFramePainter old) =>
      image != old.image ||
      pageTop != old.pageTop ||
      reveal != old.reveal ||
      tint != old.tint;
}

// Match srcATop on the solid fallback, including a translucent background.
Color _historyTintedFill(Color background, Color? tint) => tint == null
    ? background
    : Color.lerp(background, tint.withValues(alpha: background.a), tint.a)!;

class _HistoryEdgeRecognizer extends HorizontalDragGestureRecognizer {
  bool Function(PointerDownEvent)? allowsPointer;
  bool Function(Offset origin, double distance)? allowsDirection;
  Offset _origin = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _origin = event.localPosition;
    super.addAllowedPointer(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (!super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    )) {
      return false;
    }
    if (!(allowsDirection?.call(_origin, globalDistanceMoved) ?? true)) {
      resolve(GestureDisposition.rejected);
      return false;
    }
    return true;
  }

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event is PointerDownEvent &&
      (allowsPointer?.call(event) ?? false) &&
      super.isPointerAllowed(event);
}

class _HistoryBoundary extends SingleChildRenderObjectWidget {
  const _HistoryBoundary({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _HistoryRepaintBoundary();
}

class _HistoryRepaintBoundary extends RenderRepaintBoundary {
  Size? _paintedSize;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _paintedSize = size;
  }

  // Read the last composited frame even if this boundary is already dirty.
  // The outgoing subtree has not been rebuilt yet. Rasterization is deferred
  // by toImageSync, so navigation does not wait for a GPU readback.
  ui.Image? snapshot(double devicePixelRatio) {
    final painted = _paintedSize;
    final paintedLayer = layer;
    if (painted == null || painted.isEmpty || paintedLayer is! OffsetLayer) {
      return null;
    }
    final ratio = math.min(
      devicePixelRatio,
      math.sqrt(4000000 / (painted.width * painted.height)),
    );
    return paintedLayer.toImageSync(Offset.zero & painted, pixelRatio: ratio);
  }
}

/// Paints a handoff image and absorbs pointers only once a page has asked to
/// be covered. Pages ask while they lay out, after this layer is built.
class _HistoryHandoffCover extends SingleChildRenderObjectWidget {
  const _HistoryHandoffCover({required this.covering, required super.child});

  final ValueGetter<bool> covering;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _HistoryHandoffCoverRenderer(covering);

  @override
  void updateRenderObject(
    BuildContext context,
    _HistoryHandoffCoverRenderer renderObject,
  ) => renderObject.covering = covering;
}

class _HistoryHandoffCoverRenderer extends RenderProxyBox {
  _HistoryHandoffCoverRenderer(this._covering);

  ValueGetter<bool> _covering;
  set covering(ValueGetter<bool> value) {
    _covering = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_covering()) super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_covering() || !size.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

class _HistoryPageScope extends InheritedWidget {
  const _HistoryPageScope({
    required this.previousImage,
    required this.previousEntry,
    required this.previousPageOffset,
    required this.pageGeometry,
    required this.animatePageEntrance,
    required this.handingOff,
    required this.deferReveal,
    required super.child,
  });

  final ui.Image? previousImage;
  final Object? previousEntry;
  final ValueGetter<Offset> previousPageOffset;
  final ValueGetter<_HistoryPageGeometry> pageGeometry;
  final bool animatePageEntrance;
  final bool handingOff;
  final VoidCallback? Function() deferReveal;

  @override
  bool updateShouldNotify(_HistoryPageScope oldWidget) =>
      previousImage != oldWidget.previousImage ||
      previousEntry != oldWidget.previousEntry ||
      previousPageOffset != oldWidget.previousPageOffset ||
      animatePageEntrance != oldWidget.animatePageEntrance ||
      handingOff != oldWidget.handingOff;
}

/// The page's size and its origin in the frame, which a rebuilt previous page
/// takes on so that it sits where a captured image of it would.
typedef _HistoryPageGeometry = ({Size page, double frameHeight, Offset origin});

/// A rebuilt previous page, laid out at the size that page had in the frame
/// and painted where its captured image would be: aligned to the capture
/// boundary rather than to this box, the way [_HistorySnapshotRenderer] is.
class _HistoryRebuiltUnderlay extends SingleChildRenderObjectWidget {
  const _HistoryRebuiltUnderlay({
    required this.frameTop,
    required this.geometry,
    required super.child,
  });

  final double? frameTop;
  final ValueGetter<_HistoryPageGeometry> geometry;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _HistoryRebuiltRenderer(frameTop, geometry);

  @override
  void updateRenderObject(
    BuildContext context,
    _HistoryRebuiltRenderer renderObject,
  ) {
    renderObject
      ..frameTop = frameTop
      ..geometry = geometry
      ..markNeedsLayout();
  }
}

class _HistoryRebuiltRenderer extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _HistoryRebuiltRenderer(this.frameTop, this.geometry);

  double? frameTop;
  ValueGetter<_HistoryPageGeometry> geometry;
  Offset _childOffset = Offset.zero;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
    final page = geometry();
    final top = frameTop;
    child?.layout(
      BoxConstraints.tight(
        top == null
            ? page.page
            : Size(page.page.width, math.max(0, page.frameHeight - top)),
      ),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(_childOffset.dx, _childOffset.dy, 0, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    RenderObject? ancestor = this;
    var origin = Offset.zero;
    while (ancestor != null && ancestor is! _HistoryRepaintBoundary) {
      final data = ancestor.parentData;
      if (data is BoxParentData) origin += data.offset;
      ancestor = ancestor.parent;
    }
    if (ancestor is! _HistoryRepaintBoundary) return;
    final top = frameTop;
    // A swipe draws a rebuilt page at its own resting top in the frame.
    final departure = top == null
        ? Offset.zero
        : Offset(0, top - geometry().origin.dy);
    _childOffset = departure - origin;
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(child, offset + _childOffset),
    );
  }
}

class _HistorySnapshotUnderlay extends LeafRenderObjectWidget {
  const _HistorySnapshotUnderlay({
    required this.image,
    required this.imageOffset,
  });

  final ui.Image image;
  final ValueGetter<Offset> imageOffset;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _HistorySnapshotRenderer(image, imageOffset);

  @override
  void updateRenderObject(
    BuildContext context,
    _HistorySnapshotRenderer renderObject,
  ) {
    renderObject
      ..image = image
      ..imageOffset = imageOffset
      ..markNeedsPaint();
  }
}

class _HistorySnapshotRenderer extends RenderBox {
  _HistorySnapshotRenderer(ui.Image image, this.imageOffset)
    : _source = image,
      _image = image.clone();

  ui.Image _source;
  ui.Image _image;
  ValueGetter<Offset> imageOffset;

  set image(ui.Image image) {
    if (image == _source) return;
    final previous = _image;
    _source = image;
    _image = image.clone();
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    markNeedsPaint();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performResize() => size = computeDryLayout(constraints);

  @override
  void paint(PaintingContext context, Offset offset) {
    RenderObject? ancestor = this;
    var origin = Offset.zero;
    while (ancestor != null && ancestor is! _HistoryRepaintBoundary) {
      final data = ancestor.parentData;
      if (data is BoxParentData) origin += data.offset;
      ancestor = ancestor.parent;
    }
    if (ancestor is! _HistoryRepaintBoundary || ancestor.size.isEmpty) return;
    // Align the image using layout offsets. The canvas already carries the
    // sheet's scale and translation; including them again crops its content.
    // The captured page may have sat higher or lower in the stationary frame.
    final departureOffset = imageOffset();
    final target = Rect.fromLTWH(
      offset.dx - origin.dx + departureOffset.dx,
      offset.dy - origin.dy + departureOffset.dy,
      ancestor.size.width,
      ancestor.size.width * _image.height / _image.width,
    );
    context.canvas
      ..save()
      ..clipRect(offset & size)
      ..drawImageRect(
        _image,
        Rect.fromLTWH(0, 0, _image.width.toDouble(), _image.height.toDouble()),
        target,
        Paint()..filterQuality = FilterQuality.low,
      )
      ..restore();
  }

  @override
  void dispose() {
    final image = _image;
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
    super.dispose();
  }
}
