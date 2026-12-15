import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';

import '../../foundation/icons/d_icon_data.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/d_route_scope.dart';
import '../foundation/surface_depth.dart';
import '../foundation/touch_target.dart';
import 'd_button.dart';
import 'd_mobile_dock_geometry.dart';
import 'd_mobile_dock_growth.dart';
import 'd_mobile_dock_item.dart';
import 'd_mobile_dock_reorder.dart';
import 'd_scroll_area.dart';
import 'd_scroll_behavior.dart';
import 'd_scroll_chrome.dart';
import 'd_separator.dart';
import 'd_swipe_hint.dart';
import 'd_toast.dart';

/// One of a phone's places, as the bar shows it in its row and as the panel
/// the bar grows into shows it as a tile.
@immutable
class DMobileDockPlace {
  const DMobileDockPlace({
    required this.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.badge,
    this.semanticLabel,
    this.selected = false,
    this.canFillRecentSlot = true,
    this.onBecameRecent,
    this.canMove = true,
  });

  DMobileDockPlace.avatar({
    required this.key,
    required Widget face,
    required this.label,
    required this.onPressed,
    Color? ring,
    this.semanticLabel,
  }) : icon = _Face(face: face, ring: ring),
       badge = null,
       selected = false,
       canFillRecentSlot = false,
       onBecameRecent = null,
       canMove = false;

  /// The bar's item carries this key; the panel's tile carries
  /// [DMobileDock.tileKey] of it.
  final Key key;
  final Widget icon;
  final String label;
  final String? semanticLabel;
  final Widget? badge;

  /// Whether this is the page a person is on.
  final bool selected;

  /// Action-only places can be moved by the user but do not follow visits.
  final bool canFillRecentSlot;

  /// Called when a visit makes this the recent place, never for a fallback.
  final VoidCallback? onBecameRecent;
  final bool canMove;
  final VoidCallback onPressed;
}

/// One horizontally scrolling group in the expanded navigation panel.
@immutable
class DMobileDockSection {
  const DMobileDockSection({this.label, required this.places});

  final String? label;
  final List<DMobileDockPlace> places;
}

typedef DMobileDockPanelFooter =
    Widget Function(BuildContext context, VoidCallback close);

const _liftedTile = BorderRadius.all(
  Radius.circular(DMobileDockPanelGeometry.tileRadius),
);

/// How far the bar around a [DMobileDockAction] has grown into its panel,
/// so the action can become one of the places it then stands among, how
/// wide its name may be there, and how the panel closes, so the action
/// pressed puts it away first as the places beside it do.
class DMobileDockGrowthScope extends InheritedWidget {
  const DMobileDockGrowthScope({
    super.key,
    required this.growth,
    required this.nameWidth,
    required this.closePanel,
    required super.child,
  });

  final double growth;

  /// The most a grown action's name may take: its column, less a little.
  final double nameWidth;

  /// Nothing to close while the bar is a bar.
  final VoidCallback closePanel;

  static DMobileDockGrowthScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DMobileDockGrowthScope>();

  @override
  bool updateShouldNotify(DMobileDockGrowthScope oldWidget) =>
      growth != oldWidget.growth ||
      nameWidth != oldWidget.nameWidth ||
      closePanel != oldWidget.closePanel;
}

/// A phone bar's one peek on opening, taken by the first [DMobileDock] given
/// it that has a panel to grow into: [DMobileDock.peekAfter] later, if the
/// bar can still grow and nothing has grown it, it lifts to show there is
/// more under it. Due while another route covers the bar's, a sheet or a
/// dialog, it waits for the bar's to be on top again and as long once more,
/// rather than lift where it is not seen. No dock given it after that peeks,
/// so whoever keeps one for a session has a bar built again, as the sidebar
/// gives it back, stay put.
///
/// The bar holding it also says what has just happened ([say], [sayToast]):
/// lifted as for its peek, the words where its hint goes, for [sayFor],
/// then settled. Whoever keeps it disposes it.
final class DMobileDockPeek {
  /// Creates a peek controller for a phone shell.
  ///
  /// [showHintOnce] can gate the first peek on storage. It receives a function
  /// that returns whether the dock was able to show the hint.
  DMobileDockPeek({this._showHintOnce});

  final Future<void> Function(bool Function() show)? _showHintOnce;
  bool _taken = false;
  bool _disposed = false;

  /// The bar given this peek, while one is in the tree.
  _DMobileDockState? _dock;

  /// What waits to be said, and the wait before it is tried again.
  DMobileDockSaying? _waiting;
  Timer? _retry;

  final _lifted = ValueNotifier(false);

  /// Whether the bar holding this peek stands lifted, to peek or to say
  /// something: what floats just over the bar rises with it as far
  /// ([DMobileDockGeometry.peek]) on its own time, so the bar does not cover
  /// it. False again as the bar starts back down or a pull takes it over.
  ValueListenable<bool> get lifted => _lifted;

  void _setLifted(bool lifted) {
    if (!_disposed) _lifted.value = lifted;
  }

  /// The session's peek over [child], for the bar and for what floats
  /// over it.
  static Widget scope({required DMobileDockPeek peek, required Widget child}) =>
      _PeekScope(peek: peek, child: child);

  /// The session's peek above [context], read once: it lasts the session.
  static DMobileDockPeek? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_PeekScope>()?.peek;

  /// Whether the session's bar stands lifted, never with no session.
  static ValueListenable<bool> liftedOf(BuildContext context) =>
      maybeOf(context)?.lifted ?? _never;
  static final ValueListenable<bool> _never = ValueNotifier(false);

  /// How long a saying stands; while the bar is out, covered, under a sheet
  /// or put away, how often it is tried again and how many times before it
  /// is dropped: what was done under a sheet still open by then is in the
  /// sheet to be seen.
  static const sayFor = Duration(milliseconds: 2400);
  static const sayRetry = Duration(milliseconds: 150);
  static const sayTries = 30;

  /// Has the bar say [saying], once nothing stands in its way, a folded bar
  /// brought back first. A newer saying takes an older one's place. Answers
  /// false when no bar with a panel to grow into holds this peek, and the
  /// saying is then the caller's to show.
  bool say(DMobileDockSaying saying) {
    final dock = _dock;
    if (_disposed || dock == null || !dock._hasPanel) return false;
    _retry?.cancel();
    _waiting = saying;
    _attempt(sayTries);
    return true;
  }

  /// A [DToastTeller]: says a toast's one line beside its type's glyph.
  bool sayToast(DToastOptions options) {
    final text = options.title ?? options.description;
    if (!options.sayable || text == null) return false;
    return say(
      DMobileDockSaying(
        text: text,
        icon: DToastOptions.glyphOf(options.type),
        alert: options.type == DToastType.error,
      ),
    );
  }

  void _attempt(int tries) {
    _retry = null;
    final saying = _waiting;
    if (_disposed || saying == null) return;
    if (_dock?._sayNow(saying) ?? false) {
      _waiting = null;
    } else if (tries > 0) {
      _retry = Timer(sayRetry, () => _attempt(tries - 1));
    } else {
      _waiting = null;
    }
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _retry = null;
    _waiting = null;
    _lifted.dispose();
  }
}

class _PeekScope extends InheritedWidget {
  const _PeekScope({required this.peek, required super.child});

  final DMobileDockPeek peek;

  @override
  bool updateShouldNotify(_PeekScope oldWidget) =>
      !identical(peek, oldWidget.peek);
}

/// Rises [child] with the session's bar as it lifts, as far and on the
/// bar's own settle spring, so what floats just over the bar is not covered
/// by it.
class DMobileDockLift extends StatelessWidget {
  const DMobileDockLift({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lifted = DMobileDockPeek.liftedOf(context);
    final peek = DMobileDockGeometry.of(context).peek;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: lifted,
      builder: (context, up, child) => TweenAnimationBuilder<double>(
        tween: Tween(end: up ? -peek : 0),
        duration: reduced ? Duration.zero : DMobileDock.settleDuration,
        curve: DMobileDock.settleCurve,
        builder: (context, y, child) =>
            Transform.translate(offset: Offset(0, y), child: child),
        child: child,
      ),
      child: child,
    );
  }
}

/// What a bar says as it lifts: [text] on one line beside [icon], in the
/// accent, or the destructive colour for an [alert].
@immutable
class DMobileDockSaying {
  const DMobileDockSaying({required this.text, this.icon, this.alert = false});

  final String text;
  final DIconData? icon;
  final bool alert;
}

/// A phone's bar, cut as its [DMobileDockGeometry] says. Ordered places fill
/// the row's five columns, with space reserved for [DMobileDock.notifications]
/// and the action when present. Closed, each place shows its glyph with a
/// count in the corner. A mark above the glyph indicates the current place.
/// The last regular column keeps the most recently visited unpinned place.
/// Opening the panel restores the saved ordering for drag and drop.
///
/// Pulled up, or asked by a screen reader's "More places" or the keyboard's
/// Arrow Up from any of its places, the bar grows into a panel of the places
/// past its columns, [DMobileDockPanelGeometry] tall, risen from the screen's
/// foot over the whole app and dimming what is under it.
/// The bar rides the panel's top edge up to be its head, its places named
/// again and becoming tiles like the panel's, and the action becoming a place
/// in the accent. It
/// settles open or closed on a spring, and a place in the head, a tile in
/// the panel or the panel's grabber closes it. The panel paints above the
/// app's chrome as a sheet does, and below the sheets and menus opened after
/// it.
///
/// Nothing in the bar itself says it can be pulled up, so given the
/// session's [peek] it says so once: it lifts a little off the panel under
/// it, a hint shining in the room it leaves, and settles back. A pull or a
/// swipe meanwhile carries on from where it has lifted to.
class DMobileDock extends StatefulWidget {
  const DMobileDock({
    super.key,
    required this.geometry,
    required this.places,
    required this.collapsedDestination,
    this.notifications,
    this.action,
    this.companion,
    this.collapsed = false,
    this.destinationsHidden = false,
    this.covered = false,
    this.peek,
    this.restoredRecentPlace,
    this.onPanelChanged,
    this.onFoldNavigation,
    this.onRevealNavigation,
    this.onMoved,
    this.sections = const [],
    this.panelFooter,
    this.companionOverDock = false,
  });

  final DMobileDockGeometry geometry;

  /// Every place in order. The bar shows as many as fit beside the fixed
  /// controls and the panel holds the rest.
  final List<DMobileDockPlace> places;

  /// A previous session's choice until a visit takes the recent slot.
  /// Ignored while the place is unavailable or pinned.
  final Key? restoredRecentPlace;

  /// The place fixed last before the action, which the person does not
  /// order and which never moves into the panel: what arrives for them.
  /// Its [DMobileDockPlace.selected] says its menu is open, which the bar
  /// marks as it marks the current place; pressing it toggles the menu.
  final DMobileDockPlace? notifications;
  final Widget collapsedDestination;
  final Widget? action;

  /// Page controls shown alongside the closed circle.
  final Widget? companion;

  /// Shows the page controls above the navigation row while it is open.
  final bool companionOverDock;

  /// The expanded panel can group destinations into scrolling rows.
  final List<DMobileDockSection> sections;
  final DMobileDockPanelFooter? panelFooter;

  final bool collapsed;
  final bool destinationsHidden;

  /// Whether something in the app stands over the bar, a composer's sheet,
  /// that the panel must not stand over in turn. The panel is put away
  /// with the bar.
  final bool covered;

  /// The session's one peek, this dock's if it is the first given it with a
  /// panel to grow into. Without it the bar never peeks.
  final DMobileDockPeek? peek;

  /// Told once as the panel comes out and once as it goes, never during a
  /// build. A dock taken out of the tree while the panel is out, as when
  /// the sidebar takes the bar, tells as it is disposed that the panel is
  /// in: a listener that outlives the dock is not left thinking it out.
  final ValueChanged<bool>? onPanelChanged;

  /// Direct swipe or wheel actions on the resting and folded dock.
  final VoidCallback? onFoldNavigation, onRevealNavigation;

  /// Told, as a place let go in the open panel settles into its slot, that
  /// the place at [from] among [places] now stands at [to]; the next build
  /// is expected to bring the places in that order. Without it no place can
  /// be moved.
  final void Function(int from, int to)? onMoved;

  /// Around the folded circle's own button.
  static const circlePadding = 4.0;

  /// While a place is being moved, what cannot be moved, notifications and
  /// the action, steps back to this opacity over [dimDuration].
  static const fixedDimmed = .4;
  static const dimDuration = Duration(milliseconds: 200);

  static const panelKey = ValueKey('mobile-dock-panel');

  /// The panel as it shows under the bar while the bar peeks, and the hint
  /// in it.
  static const peekKey = ValueKey('mobile-dock-peek');
  static const hintKey = ValueKey('mobile-dock-peek-hint');
  static const dimKey = ValueKey('mobile-dock-dim');
  static const grabberKey = ValueKey('mobile-dock-grabber');

  /// The panel's tile for the place keyed [place].
  static Key tileKey(Key place) => ValueKey(('mobile-dock-tile', place));

  /// The place keyed [place] as it is drawn while a place is being moved:
  /// lifted under the finger, or sliding to make room.
  static Key movingKey(Key place) => ValueKey(('mobile-dock-moving', place));

  /// How the bar settles once let go: a touch past where it is going, open
  /// or closed, and back, as a sheet set down is.
  static const settleDuration = Duration(milliseconds: 460);
  static const settleCurve = Cubic(.3, 1.36, .5, 1);

  /// The dim's colour and the grid's opacity ease on their own time.
  static const fadeDuration = Duration(milliseconds: 300);
  static const dimOpacity = .32;

  /// A trackpad swipe settles this long after its last movement, and the
  /// momentum the system sends on after that, for this long, is the same
  /// swipe and must not start another.
  static const swipeRest = Duration(milliseconds: 180);
  static const swipeSpent = Duration(milliseconds: 160);

  /// The peek waits [peekAfter] from the first build that could grow, lifts
  /// by [DMobileDockGeometry.peek] on the settle spring, stays up [peekFor],
  /// two passes of its hint's [peekShine] after [peekShineDelay] and a
  /// moment more, and is over once it is back down on the same spring.
  static const peekAfter = Duration(milliseconds: 900);
  static const peekShineDelay = DSwipeHint.shineDelay;
  static const peekShine = DSwipeHint.shine;
  static const peekFor = DSwipeHint.hold;

  @override
  State<DMobileDock> createState() => _DMobileDockState();
}

/// The bar's peek on opening as it is drawn: not at all, lifted with its
/// hint coming in, or on its way back down with the hint going.
enum _Peek { none, up, down }

/// How far the bar has grown into its panel, and what is moving it.
sealed class _Growth {
  const _Growth();
}

/// The bar alone; the panel is not in the tree.
final class _Closed extends _Growth {
  const _Closed();
}

/// Under a finger, from where it was when the drag began, with how far the
/// finger has pulled and where it has been lately.
final class _Dragging extends _Growth {
  _Dragging({required this.start, required this.finger});
  final double start;

  /// The recognizer whose finger has it, or none for a trackpad swipe. One
  /// drag owns the growth at a time: another finger landing on the bar or
  /// the panel meanwhile moves nothing.
  final _GrowDragRecognizer? finger;

  /// Upward, summed from the finger's moves rather than read from where
  /// the finger is: a second finger on the same bar stands in for the
  /// first from wherever it landed.
  double pulled = 0;
  final trail = DMobileDockDragTrail();
}

/// Pressed or let go, on its way to open or closed.
final class _Settling extends _Growth {
  const _Settling({required this.opening, this.markMorph});
  final bool opening;
  final ({Key place, double startGrowth})? markMorph;
}

final class _Open extends _Growth {
  const _Open();
}

/// A place being moved in the open panel, or none. Holding a place still,
/// with the timer running, is the recognizer's own state.
sealed class _Reorder {
  const _Reorder();
}

final class _Still extends _Reorder {
  const _Still();
}

/// A place on the move: the one keyed [key], from [from] among [keys], the
/// places as they stood at the lift, over the panel's [slots], from its
/// top-start corner and taken once at the lift, bound for the slot [to].
/// The slots are fixed; which place stands in each is what changes.
sealed class _Moving extends _Reorder {
  _Moving({
    required this.key,
    required this.keys,
    required this.from,
    required this.to,
    required this.slots,
  });
  final Key key;
  final List<Key> keys;
  final int from;
  int to;
  final List<Rect> slots;

  /// Which place stands in each slot now.
  List<Key> get order => DMobileDockReorder.moved(keys, from, to);
}

/// Lifted under [finger], grabbed [grab] in from its tile's top-start corner,
/// the finger [at] now.
final class _Lifted extends _Moving {
  _Lifted({
    required this.finger,
    required this.grab,
    required this.at,
    required super.key,
    required super.keys,
    required super.from,
    required super.slots,
  }) : super(to: from);
  final _LiftRecognizer finger;
  final Offset grab;
  Offset at;

  /// Where the tile stands under the finger.
  Rect get rect => (at - grab) & slots[from].size;
}

/// Let go at [letGo], settling into its slot.
final class _Dropped extends _Moving {
  _Dropped(_Lifted lifted)
    : letGo = lifted.rect,
      super(
        key: lifted.key,
        keys: lifted.keys,
        from: lifted.from,
        to: lifted.to,
        slots: lifted.slots,
      );
  final Rect letGo;
}

/// Repaints the moving places as the finger goes, with no build of the dock.
final class _Repaint extends ChangeNotifier {
  void call() => notifyListeners();
}

class _DMobileDockState extends State<DMobileDock>
    with TickerProviderStateMixin {
  // Unbounded, so the spring can settle a touch past open or closed and back.
  late final _growth = AnimationController.unbounded(vsync: this);
  late final _fade = AnimationController(vsync: this);

  // A place let go, on its way into its slot.
  late final _land = AnimationController(vsync: this);
  final _repaint = _Repaint();
  _Reorder _reorder = const _Still();

  // A landing that was interrupted must not end a later move.
  int _landing = 0;
  final _portal = OverlayPortalController();
  final _portalKey = GlobalKey(debugLabel: 'mobile-dock-portal');
  final _barKey = GlobalKey(debugLabel: 'mobile-dock-bar');
  final _sectionPanelKey = GlobalKey(debugLabel: 'mobile-dock-sections');
  final _sectionTileKeys = <Key, GlobalKey>{};
  // The surface drops its decoration while the panel is out, which changes
  // the tree above its content; the key carries the content's state across.
  final _surfaceContentKey = GlobalKey(debugLabel: 'mobile-dock-surface');
  final _headFocus = FocusNode(debugLabel: 'mobile-dock-head');
  final _panelFocus = FocusScopeNode(debugLabel: 'mobile-dock-panel');
  final _firstTile = FocusNode(debugLabel: 'mobile-dock-first-tile');

  /// The place [_firstTile] is on: the grid's first as the panel took the
  /// focus, and that place still wherever the moves take it.
  Key? _firstTileKey;

  /// What had the focus as the panel took it, to have it back as the panel
  /// closes.
  FocusNode? _focusBefore;
  _Growth _phase = const _Closed();

  // A settle that was interrupted must not report its end as the panel's.
  int _settle = 0;
  bool _reportedOut = false;

  // A trackpad swipe under way: how far it has pushed, upward positive,
  // the rest that settles it, and until when its momentum is ignored.
  double _swipePushed = 0;
  double _compactPull = 0;
  Timer? _swipeRest;
  Duration? _swipeSpentUntil;

  // The peek: what is drawn, the wait for its next step, how far up it has
  // lifted the bar as a share of [DMobileDockGeometry.peek], and the time
  // since it went up, which its hint's light runs on. The hint keeps its
  // own easing across a pull taking the peek over. A lowering cut short
  // must not end the peek that took its place.
  _Peek _peek = _Peek.none;
  Timer? _peekNext;
  int _peekStep = 0;
  late final _peekLift = AnimationController.unbounded(vsync: this);
  late final _peekClock = AnimationController(
    vsync: this,
    duration: DMobileDock.peekFor,
  );
  final _hintKey = GlobalKey(debugLabel: 'mobile-dock-peek-hint');

  // The peek due while another route covered the bar's, kept until the
  // bar's is on top again, and what says that route's status has changed
  // where a [DRouteScope] keeps the bar from being rebuilt for it.
  DMobileDockPeek? _peekHeld;
  Listenable? _routeStatus;

  // What the bar says in place of its hint while it is lifted to say it.
  DMobileDockSaying? _saying;

  bool get _out => _phase is! _Closed;

  /// The bar stands in the overlay while the panel is out or it peeks.
  bool get _layered => _out || _peek != _Peek.none;

  int get _placeColumns => DMobileDockGeometry.placeColumns(
    fixed: widget.notifications != null,
    action: widget.action != null,
  );

  Key? _recentPlace;

  void _rememberSelectedPlace() {
    final firstRecent = _placeColumns - 1;
    final selected = widget.places
        .skip(firstRecent)
        .where((place) => place.selected && place.canFillRecentSlot)
        .firstOrNull;
    if (selected == null || selected.key == _recentPlace) return;
    _recentPlace = selected.key;
    if (selected.onBecameRecent case final remember?) {
      scheduleMicrotask(() {
        if (mounted && _recentPlace == selected.key) remember();
      });
    }
  }

  List<DMobileDockPlace> get _displayedPlaces {
    final places = widget.places;
    if (places.length <= _placeColumns) return places;
    final pinned = _placeColumns - 1;
    final available = places
        .skip(pinned)
        .where((place) => place.canFillRecentSlot);
    final key = _recentPlace ?? widget.restoredRecentPlace;
    final recent =
        available.where((place) => place.key == key).firstOrNull ??
        available.firstOrNull;
    if (recent == null || recent.key == places[pinned].key) return places;
    return [
      ...places.take(pinned),
      recent,
      for (final place in places.skip(pinned))
        if (place.key != recent.key) place,
    ];
  }

  bool get _hasPanel => _tiles > 0;

  /// With nothing past the bar's columns, or the bar put away, there is
  /// nothing to grow into.
  bool get _grows =>
      _hasPanel &&
      !widget.collapsed &&
      !widget.destinationsHidden &&
      !widget.covered;

  /// A closed bar that can grow, which a screen reader's action and the
  /// keyboard open for whoever cannot pull it.
  bool get _opens => _grows && !_out;

  bool get _compact => widget.collapsed || widget.destinationsHidden;

  Iterable<DMobileDockPlace> get _rest => _displayedPlaces.skip(_placeColumns);

  bool get _hasSections => widget.sections.isNotEmpty;

  int get _tiles => _hasSections
      ? widget.sections.fold(0, (total, group) => total + group.places.length)
      : math.max(0, widget.places.length - _placeColumns);

  static const _sectionSpacing = 20.0;
  static const _untitledSectionSpacing = DSpacing.sm;
  static const _sectionInset = 10.0;

  double get _sectionTileHeight =>
      math.max(64 + widget.geometry.growth, widget.geometry.tileHeight);

  double get _panelFooterHeight => 64 + 3 * widget.geometry.growth;

  double get _sectionHeadingHeight =>
      MediaQuery.textScalerOf(context).scale(13) * 16 / 13;

  DMobileDockPanelGeometry get _panelGeometry {
    final geometry = widget.geometry;
    if (!_hasSections) return geometry.panel(tiles: _tiles);
    final media = MediaQuery.of(context);
    final sections = widget.sections.where(
      (section) => section.places.isNotEmpty,
    );
    final height =
        DMobileDockPanelGeometry.grabberRoom +
        DSpacing.sm +
        sections.fold<double>(
          0,
          (height, section) =>
              height +
              _sectionTileHeight +
              _sectionSpacing +
              (section.label == null
                  ? _untitledSectionSpacing
                  : _sectionHeadingHeight + DSpacing.sm),
        ) -
        _sectionSpacing +
        (widget.panelFooter == null
            ? 0
            : _sectionSpacing * 2 + _panelFooterHeight + 1) +
        geometry.foot +
        DMobileDockPanelGeometry.footPadding;
    return geometry.panel(
      tiles: _tiles,
      height: height.clamp(
        geometry.barHeight + geometry.margin.bottom,
        math.max(
          geometry.barHeight + geometry.margin.bottom,
          media.size.height - media.padding.top - DSpacing.sm,
        ),
      ),
    );
  }

  // A tap can open a menu or be ignored by the caller. The handle only
  // becomes a mark once the tapped place actually has one.
  ({Key place, double startGrowth})? get _markMorph {
    if (_phase case _Settling(:final markMorph?)) {
      final fixed = widget.notifications;
      if ((fixed != null && fixed.key == markMorph.place && fixed.selected) ||
          widget.places.where((place) => place.selected).firstOrNull?.key ==
              markMorph.place) {
        return markMorph;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _rememberSelectedPlace();
    widget.peek?._dock = this;
    _takePeek();
  }

  @override
  void didUpdateWidget(DMobileDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rememberSelectedPlace();
    final keysInSections = {
      for (final section in widget.sections)
        for (final place in section.places) place.key,
    };
    _sectionTileKeys.removeWhere((key, _) => !keysInSections.contains(key));
    if (!identical(oldWidget.peek, widget.peek)) {
      _leave(oldWidget.peek);
      _peekHeld = null;
      widget.peek?._dock = this;
    }
    _takePeek();
    if (!_grows) {
      _dropPeek();
      if (_out) _putAway();
    }
    // A move uses the order and slots captured at lift. End it if the
    // order changes independently or a fixed control changes the slots.
    if (_reorder case final _Moving moving) {
      final keys = [for (final place in widget.places) place.key];
      final stands = switch (moving) {
        _Lifted() => [moving.keys],
        _Dropped() => [moving.keys, moving.order],
      };
      final fixedControlsChanged =
          (oldWidget.notifications != null) != (widget.notifications != null) ||
          (oldWidget.action != null) != (widget.action != null);
      if (fixedControlsChanged ||
          !stands.any((order) => listEquals(order, keys))) {
        _cancelMove();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Read first, so the chrome's change is a dependency from the start.
    final away = DScrollChrome.footerAwayOf(context);
    if (away) {
      _dropPeek();
      if (_out) _putAway();
    }
    final status = DRouteScope.statusOf(context);
    if (!identical(status, _routeStatus)) {
      _routeStatus?.removeListener(_resumePeek);
      _routeStatus = status?..addListener(_resumePeek);
    }
    _resumePeek();
  }

  @override
  void dispose() {
    // Gone while out, the panel is in. Said now rather than from a
    // microtask, before whoever listens can be disposed after the dock.
    if (_reportedOut) {
      _reportedOut = false;
      widget.onPanelChanged?.call(false);
    }
    _leave(widget.peek);
    _routeStatus?.removeListener(_resumePeek);
    _swipeRest?.cancel();
    _peekNext?.cancel();
    _peekLift.dispose();
    _peekClock.dispose();
    _growth.dispose();
    _fade.dispose();
    _land.dispose();
    _repaint.dispose();
    _headFocus.dispose();
    _panelFocus.dispose();
    _firstTile.dispose();
    super.dispose();
  }

  void _showLayer() {
    if (!_portal.isShowing) _portal.show();
  }

  /// The session's peek is this dock's once it has a panel to grow into,
  /// and taken then, whatever stands in its way when it is due. A dock
  /// already peeking, or waiting to, leaves another session's to the next.
  void _takePeek() {
    final peek = widget.peek;
    if (peek == null || peek._taken || !_hasPanel) return;
    if (_peekNext != null || _peek != _Peek.none) return;
    peek._taken = true;
    _peekNext = Timer(DMobileDock.peekAfter, () => _peekUp(peek));
  }

  /// A dock given another session's peek, or taken out of the tree, leaves
  /// [peek] to whichever bar holds it next.
  void _leave(DMobileDockPeek? peek) {
    if (peek != null && identical(peek._dock, this)) {
      peek._dock = null;
      // Told after the tree is built: what follows the lift rebuilds on it.
      scheduleMicrotask(() {
        if (peek._dock == null) peek._setLifted(false);
      });
    }
  }

  void _peekUp(DMobileDockPeek peek) {
    _peekNext = null;
    final showHintOnce = peek._showHintOnce;
    if (showHintOnce == null) {
      _showPeek(peek);
    } else {
      unawaited(showHintOnce(() => _showPeek(peek)));
    }
  }

  /// Lifts the bar to peek, answering whether it did. Under another route
  /// the peek is held instead, so it is neither spent nor recorded as shown
  /// where nobody saw it.
  bool _showPeek(DMobileDockPeek peek) {
    if (!mounted || !identical(peek._dock, this)) return false;
    if (DRouteScope.routeOf(context)?.isCurrent == false) {
      _peekHeld = peek;
      return false;
    }
    if (!_grows ||
        DScrollChrome.footerAwayOf(context) ||
        _out ||
        _peek != _Peek.none) {
      return false;
    }
    _raise(DMobileDock.peekFor);
    if (!MediaQuery.disableAnimationsOf(context)) _peekClock.forward(from: 0);
    return true;
  }

  /// A held peek is due [DMobileDock.peekAfter] after the bar's route is on
  /// top again, by when what covered it has gone. A bar lifted or waiting by
  /// then keeps what it has, and the peek is left to another session.
  void _resumePeek() {
    final peek = _peekHeld;
    if (peek == null || DRouteScope.routeOf(context)?.isCurrent == false) {
      return;
    }
    _peekHeld = null;
    if (!identical(peek._dock, this) ||
        _peekNext != null ||
        _peek != _Peek.none) {
      return;
    }
    _peekNext = Timer(DMobileDock.peekAfter, () => _peekUp(peek));
  }

  /// Lifts the bar off its panel, or keeps it up, for [hold], then lowers it.
  /// A lowering under way is cut short and the bar goes back up from where
  /// it is.
  void _raise(Duration hold) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    _peekNext?.cancel();
    _peekStep++;
    setState(() => _peek = _Peek.up);
    _showLayer();
    widget.peek?._setLifted(true);
    _peekLift.animateTo(
      1,
      duration: reduced ? Duration.zero : DMobileDock.settleDuration,
      curve: DMobileDock.settleCurve,
    );
    _peekNext = Timer(hold, _peekDown);
  }

  /// Says [saying] now, lifted as for the peek, unless something stands in
  /// its way: the bar folded, which is brought back for the next try, out,
  /// covered, put away, under a sheet, or a place being moved.
  bool _sayNow(DMobileDockSaying saying) {
    if (!mounted) return false;
    if (widget.collapsed || widget.destinationsHidden) {
      DScrollChrome.maybeOf(context)?.reveal();
      return false;
    }
    if (!_hasPanel ||
        _out ||
        widget.covered ||
        _reorder is! _Still ||
        DScrollChrome.footerAwayOf(context) ||
        DRouteScope.routeOf(context)?.isCurrent == false) {
      return false;
    }
    _saying = saying;
    _peekClock.value = 0;
    _raise(DMobileDockPeek.sayFor);
    return true;
  }

  /// Down, the peek is over once the bar is back: the hint, quicker, has
  /// gone by then.
  void _peekDown() {
    _peekNext = null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    setState(() => _peek = _Peek.down);
    widget.peek?._setLifted(false);
    _peekClock.value = 0;
    final step = ++_peekStep;
    _peekLift
        .animateTo(
          0,
          duration: reduced ? Duration.zero : DMobileDock.settleDuration,
          curve: DMobileDock.settleCurve,
        )
        .whenCompleteOrCancel(() {
          if (mounted && step == _peekStep) _peekOver();
        });
  }

  void _peekOver() {
    _peekNext = null;
    setState(() {
      _peek = _Peek.none;
      _saying = null;
    });
    if (!_layered) _portal.hide();
  }

  /// A pull, a swipe or a press growing the bar takes the peek over: the
  /// growth that stands the bar as high as the peek had lifted it, or none
  /// with no peek under way. The hint goes as the peek's would.
  double? _takeOverPeek() {
    if (_peek == _Peek.none || _out) return null;
    final lift = widget.geometry.peek * _peekLift.value;
    final travel = _panelGeometry.travel;
    final reduced = MediaQuery.disableAnimationsOf(context);
    _peekNext?.cancel();
    _peekStep++;
    _peekLift.value = 0;
    _peekClock.value = 0;
    setState(() => _peek = _Peek.down);
    widget.peek?._setLifted(false);
    _peekNext = Timer(
      reduced ? Duration.zero : DSwipeHint.goneAfter,
      _peekOver,
    );
    return lift / math.max(1.0, travel);
  }

  /// The bar unable to grow, or put away, takes its peek with it at once.
  /// Called where a build follows, so the overlay leaves once it is drawn.
  void _dropPeek() {
    if (_peek == _Peek.none) return;
    _peekNext?.cancel();
    _peekNext = null;
    _peekStep++;
    _peekLift.value = 0;
    _peekClock.value = 0;
    _peek = _Peek.none;
    _saying = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _peek == _Peek.none) widget.peek?._setLifted(false);
      if (mounted && !_layered) _portal.hide();
    });
  }

  /// A finger takes the growth over from a trackpad swipe or the peek, and
  /// never from another finger. A place lifted to be moved has the drag
  /// suspended.
  void _dragStart(_GrowDragRecognizer finger) {
    if (_compact || !_grows) {
      _compactPull = 0;
      return;
    }
    if (_reorder is! _Still) return;
    if (_phase case _Dragging(finger: _?)) return;
    _settle++;
    _swipeRest?.cancel();
    _swipeRest = null;
    _swipePushed = 0;
    _growth.stop();
    _fade.stop();
    if (_takeOverPeek() case final lifted?) {
      _growth.value = lifted;
      _fade.value = lifted;
    }
    final start = _growth.value.clamp(0.0, 1.0);
    setState(() => _phase = _Dragging(start: start, finger: finger));
    _showLayer();
    _reportOut();
  }

  void _dragUpdate(_GrowDragRecognizer finger, DragUpdateDetails details) {
    if (_compact || !_grows) {
      _compactPull += details.delta.dy;
      return;
    }
    if (_phase case final _Dragging drag when drag.finger == finger) {
      final panel = _panelGeometry;
      final travel = math.max(1.0, panel.reveal);
      drag.pulled -= details.delta.dy;
      final growth = (drag.start + drag.pulled / travel).clamp(0.0, 1.0);
      _growth.value = growth;
      _fade.value = growth;
      // Where a finger that had pulled this far would be, down the screen.
      drag.trail.add(-drag.pulled, details.sourceTimeStamp ?? Duration.zero);
    }
  }

  void _dragEnd(_GrowDragRecognizer finger, {bool cancelled = false}) {
    if ((_compact || !_grows) && !cancelled) {
      final pull = _compactPull;
      _compactPull = 0;
      if (_compact && pull < -38) widget.onRevealNavigation?.call();
      if (!_compact && pull > 38) widget.onFoldNavigation?.call();
    }
    if (_phase case final _Dragging drag when drag.finger == finger) {
      if (!cancelled &&
          drag.start == 0 &&
          drag.pulled < -38 &&
          widget.onFoldNavigation != null) {
        _putAway();
        widget.onFoldNavigation!();
        return;
      }
      _grow(
        DMobileDockDrag.settlesOpen(
          start: drag.start,
          at: _growth.value,
          velocity: drag.trail.velocity,
        ),
      );
    }
  }

  /// Takes a vertical drag on [child] while the bar is open, and none once
  /// it is folded to its circle. The detector stays in the tree either way,
  /// so folding does not rebuild what it wraps.
  Widget _draggable(BuildContext context, Widget child) {
    final view = View.of(context);
    final screenBottom = view.physicalSize.height / view.devicePixelRatio;
    return _swipeable(
      RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: _compact && widget.onRevealNavigation == null
            ? const {}
            : {
                _GrowDragRecognizer:
                    GestureRecognizerFactoryWithHandlers<_GrowDragRecognizer>(
                      _GrowDragRecognizer.new,
                      (recognizer) {
                        recognizer.homeBandTop =
                            screenBottom - DMobileDockDrag.homeBand;
                        recognizer.dragStartBehavior = DragStartBehavior.down;
                        recognizer.onStart = (_) => _dragStart(recognizer);
                        recognizer.onUpdate = (details) =>
                            _dragUpdate(recognizer, details);
                        recognizer.onEnd = (_) => _dragEnd(recognizer);
                        recognizer.onCancel = () =>
                            _dragEnd(recognizer, cancelled: true);
                      },
                    ),
              },
        child: child,
      ),
    );
  }

  /// A trackpad swipe over the bar, the panel or the dim grows and shrinks
  /// the bar as a sheet's does: [push] upward positive, at the event's
  /// [at]. Settled once it rests, by the way the whole swipe went.
  void _swipe(double push, Duration at) {
    if (push == 0 || _reorder is! _Still) return;
    if (_swipeSpentUntil case final until? when at < until) {
      _swipeSpentUntil = at + DMobileDock.swipeSpent;
      return;
    }
    if (!_out) {
      final direct = _compact && push > 0
          ? widget.onRevealNavigation
          : !_compact && push < 0
          ? widget.onFoldNavigation
          : null;
      if (direct != null) {
        _swipeSpentUntil = at + DMobileDock.swipeSpent;
        direct();
        return;
      }
    }
    if (!_grows) return;
    switch (_phase) {
      case _Dragging(finger: _?):
        return;
      case _Settling():
        _settle++;
        _growth.stop();
        _fade.stop();
      case _Closed() || _Open() || _Dragging():
        break;
    }
    final panel = _panelGeometry;
    final travel = math.max(1.0, panel.reveal);
    final start = _takeOverPeek() ?? _growth.value.clamp(0.0, 1.0);
    final growth = (start + push / travel).clamp(0.0, 1.0);
    if (!_out && growth == 0) return;
    if (_phase is! _Dragging) {
      setState(() => _phase = _Dragging(start: start, finger: null));
    }
    _swipePushed += push;
    _growth.value = growth;
    _fade.value = growth;
    _showLayer();
    _reportOut();
    _swipeRest?.cancel();
    _swipeRest = Timer(DMobileDock.swipeRest, () {
      _swipeRest = null;
      if (!mounted || _phase is! _Dragging) return;
      final opens = DMobileDockDrag.swipeSettlesOpen(
        pushed: _swipePushed,
        at: _growth.value,
      );
      _swipePushed = 0;
      _swipeSpentUntil = at + DMobileDock.swipeRest + DMobileDock.swipeSpent;
      _grow(opens);
    });
  }

  /// Takes trackpad swipes and wheel turns over [child]. Fingers moving up
  /// the trackpad, as a wheel turned down, push the bar up.
  Widget _swipeable(Widget child) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerPanZoomUpdate: (event) =>
        _swipe(-event.localPanDelta.dy, event.timeStamp),
    onPointerSignal: (event) {
      if (event is PointerScrollEvent) {
        _swipe(event.scrollDelta.dy, event.timeStamp);
      }
    },
    child: child,
  );

  /// Settles the bar open or closed. [afterFrame] starts the settle once
  /// the frame under way is drawn rather than at once.
  void _grow(bool opening, {Key? markPlace, bool afterFrame = false}) {
    if (opening ? !_grows : !_out) return;
    _swipeRest?.cancel();
    _swipeRest = null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_takeOverPeek() case final lifted?) {
      _growth.value = lifted;
      _fade.value = lifted;
    }
    final startGrowth = _growth.value;
    final markMorph = !reduced && markPlace != null && startGrowth > 0
        ? (place: markPlace, startGrowth: startGrowth)
        : null;
    final token = ++_settle;
    setState(() {
      _cancelMove();
      _phase = _Settling(opening: opening, markMorph: markMorph);
    });
    _showLayer();
    _reportOut();
    if (opening) _takeFocus();
    void settle() {
      _fade.animateTo(
        opening ? 1 : 0,
        duration: reduced ? Duration.zero : DMobileDock.fadeDuration,
        curve: Curves.ease,
      );
      _growth
          .animateTo(
            opening ? 1 : 0,
            duration: reduced ? Duration.zero : DMobileDock.settleDuration,
            curve: markMorph == null
                ? DMobileDock.settleCurve
                : const Cubic(.25, .6, .35, 1),
          )
          .whenCompleteOrCancel(() {
            if (!mounted || token != _settle) return;
            _settled(opening);
          });
    }

    if (!afterFrame || reduced) {
      settle();
      return;
    }
    // Whatever settle was under way stops where it is for the frame.
    _growth.stop();
    _fade.stop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && token == _settle) settle();
    });
  }

  void _close() => _grow(false);

  /// Puts the panel away for a press on one of its places or its action,
  /// which then does what it does: a page, a menu, a composer. That is built
  /// in the frame the press lands in, however long the frame takes, so the
  /// settle starts once it is drawn. Started with the press, the settle's
  /// clock runs through that frame, and the next one draws the panel already
  /// part of the way down.
  void _closeForPress({Key? markPlace}) =>
      _grow(false, markPlace: markPlace, afterFrame: true);

  /// The focus moves into the panel, to its first tile, once the panel is
  /// meant to be open: pressed open, or let go to settle open. Not under a
  /// finger that may yet set it back down, which would take the focus, and
  /// the keyboard, from what a person is typing in.
  void _takeFocus() {
    if (_panelFocus.hasFocus) return;
    _focusBefore = FocusManager.instance.primaryFocus;
    _firstTileKey = _hasSections
        ? widget.sections.expand((section) => section.places).first.key
        : _rest.first.key;
    _firstTile.requestFocus();
  }

  /// What had the focus takes it back. Nothing in particular had it, or it
  /// has gone since, and the bar's first place takes it.
  void _giveFocusBack() {
    final before = _focusBefore;
    _focusBefore = null;
    final target =
        before != null &&
            before is! FocusScopeNode &&
            before.enclosingScope != null &&
            before.canRequestFocus
        ? before
        : _headFocus;
    target.requestFocus();
  }

  void _settled(bool opening) {
    if (opening) {
      setState(() => _phase = const _Open());
      return;
    }
    final hadFocus = _panelFocus.hasFocus;
    setState(() => _phase = const _Closed());
    if (!_layered) _portal.hide();
    _reportOut();
    if (hadFocus) _giveFocusBack();
  }

  /// Put away with the bar, as by the composer it opened, it comes back as
  /// a bar, not as the panel it was. The bar is told during a build, so
  /// the overlay empties now and leaves once the frame is drawn.
  void _putAway() {
    _settle++;
    _swipeRest?.cancel();
    _swipeRest = null;
    _swipePushed = 0;
    _growth
      ..stop()
      ..value = 0;
    _fade
      ..stop()
      ..value = 0;
    _cancelMove();
    _phase = const _Closed();
    // Whatever took the bar away has the focus to give.
    _focusBefore = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_layered) _portal.hide();
    });
    _reportOut();
  }

  /// The open panel's visible slots in saved order, from its top-start corner.
  /// This lets the recent tile keep its drawn position during a reorder.
  List<Rect> _slots(double width) {
    if (_hasSections) {
      final panel = _sectionPanelKey.currentContext?.findRenderObject();
      final rtl = Directionality.of(context) == TextDirection.rtl;
      Rect slotOf(Key key) {
        final tile = _sectionTileKeys[key]?.currentContext?.findRenderObject();
        if (panel is! RenderBox || tile is! RenderBox || !tile.hasSize) {
          return Rect.zero;
        }
        final offset = tile.localToGlobal(Offset.zero, ancestor: panel);
        final rect = offset & tile.size;
        if (rect.left < 0 ||
            rect.right > width ||
            rect.top < 0 ||
            rect.bottom > panel.size.height) {
          return Rect.zero;
        }
        return rtl
            ? rect.shift(Offset(width - rect.right - rect.left, 0))
            : rect;
      }

      return [for (final place in widget.places) slotOf(place.key)];
    }
    final displayed = _displayedPlaces;
    final slots = widget.geometry
        .panel(tiles: _tiles)
        .placeRects(
          places: displayed.length,
          width: width,
          fixed: widget.notifications != null,
          action: widget.action != null,
        );
    final byKey = {
      for (final (index, place) in displayed.indexed) place.key: slots[index],
    };
    return [for (final place in widget.places) byKey[place.key]!];
  }

  bool _canMoveBetween(int from, int to) {
    final span = widget.places.getRange(
      math.min(from, to),
      math.max(from, to) + 1,
    );
    if (!span.every((place) => place.canMove)) return false;
    return !_hasSections ||
        widget.sections.any((section) => span.every(section.places.contains));
  }

  /// A place can be lifted when it stands in a movable slot of the open panel.
  bool _canLift(Offset at, double width) {
    if (_phase is! _Open || _reorder is! _Still || widget.onMoved == null) {
      return false;
    }
    final slot = _slots(width).indexWhere((slot) => slot.contains(at));
    return slot >= 0 && widget.places[slot].canMove;
  }

  void _lift(_LiftRecognizer finger, Offset at, double width) {
    if (!_canLift(at, width)) return;
    final slots = _slots(width);
    final from = slots.indexWhere((slot) => slot.contains(at));
    unawaited(HapticFeedback.lightImpact());
    setState(
      () => _reorder = _Lifted(
        finger: finger,
        grab: at - slots[from].topLeft,
        at: at,
        key: widget.places[from].key,
        keys: [for (final place in widget.places) place.key],
        from: from,
        slots: slots,
      ),
    );
  }

  /// The tile follows the finger, and the slot the finger is well inside,
  /// if any, is where the place is bound.
  void _follow(_LiftRecognizer finger, Offset at) {
    if (_reorder case final _Lifted lifted when lifted.finger == finger) {
      lifted.at = at;
      final to = DMobileDockReorder.slotAt(lifted.slots, at);
      if (to != null && _canMoveBetween(lifted.from, to)) lifted.to = to;
      _repaint();
    }
  }

  /// Let go, the place settles into its slot from where it is, and the move
  /// is told so the next build brings the places in their new order; the
  /// hidden places show again, so ordered, once it has landed.
  void _drop(_LiftRecognizer finger) {
    if (_reorder case final _Lifted lifted when lifted.finger == finger) {
      final reduced = MediaQuery.disableAnimationsOf(context);
      final token = ++_landing;
      setState(() => _reorder = _Dropped(lifted));
      _land.value = 0;
      _land
          .animateTo(
            1,
            duration: reduced ? Duration.zero : DMobileDockReorder.settle,
            curve: DMobileDockReorder.curve,
          )
          .whenCompleteOrCancel(() {
            if (!mounted || token != _landing) return;
            setState(() => _reorder = const _Still());
          });
      if (lifted.to != lifted.from) {
        widget.onMoved?.call(lifted.from, lifted.to);
      }
    }
  }

  /// What a screen reader, which can neither pull nor press and hold, does
  /// with a place besides pressing it. Any place of a closed bar that can
  /// grow grows it. Out, the place at [index] among [DMobileDock.places]
  /// moves a slot earlier or later, told at once; notifications, given
  /// none, never move.
  Map<CustomSemanticsAction, VoidCallback>? _readerActions(
    BuildContext context, {
    int? index,
  }) {
    final l10n = context.l10n;
    if (_opens) {
      return {CustomSemanticsAction(label: l10n.morePlaces): () => _grow(true)};
    }
    final onMoved = widget.onMoved;
    if (!_out || index == null || onMoved == null) return null;
    final actions = <CustomSemanticsAction, VoidCallback>{
      if (index > 0 && _canMoveBetween(index, index - 1))
        CustomSemanticsAction(label: l10n.moveEarlier): () =>
            onMoved(index, index - 1),
      if (index < widget.places.length - 1 && _canMoveBetween(index, index + 1))
        CustomSemanticsAction(label: l10n.moveLater): () =>
            onMoved(index, index + 1),
    };
    return actions.isEmpty ? null : actions;
  }

  /// A move ends with nothing told when the panel closes or its places or
  /// slots change. Called where a build follows.
  void _cancelMove() {
    if (_reorder is _Still) return;
    _landing++;
    _land.stop();
    _reorder = const _Still();
  }

  // Whoever listens may rebuild on the news, so it waits for the build that
  // may be under way, and says only what is still true by then.
  void _reportOut() {
    scheduleMicrotask(() {
      if (!mounted || _reportedOut == _out) return;
      _reportedOut = _out;
      widget.onPanelChanged?.call(_out);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bar = KeyedSubtree(
      key: _barKey,
      child: AnimatedBuilder(
        animation: _growth,
        builder: (context, _) => _bar(context),
      ),
    );
    final companion = widget.companion;
    final aboveDock =
        companion != null &&
        widget.companionOverDock &&
        !widget.collapsed &&
        !widget.destinationsHidden;
    final slotBody = _peek == _Peek.none
        ? bar
        : SizedBox(height: widget.geometry.barHeight);
    // The slot keeps the bar's room while the bar is away in the overlay,
    // so the page under it does not move.
    final dock = OverlayPortal.overlayChildLayoutBuilder(
      key: _portalKey,
      controller: _portal,
      overlayChildBuilder: _grown,
      child: SizedBox(
        width: double.infinity,
        height: widget.geometry.barHeight,
        child: _out
            ? null
            : Align(
                alignment: AlignmentDirectional.bottomStart,
                // The page's lists thin under the bar from its top margin's
                // edge to the foot, as far as it reaches open or folded,
                // and under its room while it peeks.
                child: aboveDock
                    ? slotBody
                    : DScrollFootCover(
                        margin: widget.geometry.margin.vertical,
                        child: slotBody,
                      ),
              ),
      ),
    );
    if (companion == null) return dock;
    if (!widget.collapsed) {
      if (!aboveDock) return dock;
      return DScrollFootCover(
        margin: widget.geometry.margin.vertical,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            companion,
            const SizedBox(height: DSpacing.xs),
            dock,
          ],
        ),
      );
    }
    final geometry = widget.geometry;
    final corner = geometry.cornerAt(geometry.circle) - geometry.reach;
    return Stack(
      children: [
        dock,
        PositionedDirectional(
          start: geometry.circle + corner + DSpacing.sm,
          end: DSpacing.sm,
          bottom: corner,
          child: DFoldedDockControls(child: companion),
        ),
      ],
    );
  }

  /// The layer over the whole app while the panel is out: the dim, the
  /// panel risen from the screen's foot, and the bar over both, in the
  /// slot's own place and lifted as far as it has grown. While the bar
  /// peeks, the panel and the bar alone.
  Widget _grown(BuildContext context, OverlayChildLayoutInfo info) {
    if (!_layered) return const SizedBox.shrink();
    final slot = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    if (!_out) return _peeking(context, slot);
    final panel = _panelGeometry;
    // Built here, once for each build of the dock, and handed to every frame
    // of the growth: the grid and the grabber are the same however far the
    // bar has grown, and only where they stand and how much of them shows
    // moves.
    final grid = _hasSections
        ? _sectionPanel(context)
        : _grid(context, panel, slot.width + widget.geometry.margin.horizontal);
    final grabber = _Grabber(key: DMobileDock.grabberKey, onPressed: _close);
    return PopScope(
      // The system back closes the panel, as Escape does.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _grow(false);
      },
      child: AnimatedBuilder(
        animation: Listenable.merge([_growth, _fade]),
        builder: (context, _) => _layer(context, slot, panel, grid, grabber),
      ),
    );
  }

  /// The panel's tiles, [width] across, each a place pressed as the bar's
  /// own are. Each is painted on its own layer: the panel moving over them
  /// and their fading in draw every one again from what is kept, and one
  /// tile lighting under a finger paints itself alone.
  Widget _grid(
    BuildContext context,
    DMobileDockPanelGeometry panel,
    double width,
  ) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (final (index, place) in _rest.indexed)
        _tile(
          panel.tileRect(index, width),
          RepaintBoundary(
            child: _whileStill(
              DMobileDockItem(
                key: DMobileDock.tileKey(place.key),
                growth: 1,
                focusNode: place.key == _firstTileKey ? _firstTile : null,
                icon: place.icon,
                label: place.label,
                semanticLabel: place.semanticLabel,
                badge: place.badge,
                selected: place.selected,
                customSemanticsActions: _readerActions(
                  context,
                  index: widget.places.indexOf(place),
                ),
                onPressed: () {
                  _closeForPress(markPlace: place.key);
                  place.onPressed();
                },
              ),
            ),
          ),
          key: _slotKey(place.key),
        ),
    ],
  );

  Widget _sectionPanel(BuildContext context) => Padding(
    key: _sectionPanelKey,
    padding: EdgeInsets.only(
      top: DMobileDockPanelGeometry.grabberRoom + DSpacing.sm,
      bottom: widget.geometry.foot + DMobileDockPanelGeometry.footPadding,
    ),
    child: DScrollArea(
      showScrollbar: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _sectionSpacing,
        children: [
          for (final section in widget.sections)
            if (section.places.isNotEmpty)
              Semantics(
                container: true,
                explicitChildNodes: true,
                label: section.label,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (section.label case final label?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          _sectionInset,
                          0,
                          _sectionInset,
                          DSpacing.sm,
                        ),
                        child: SizedBox(
                          height: _sectionHeadingHeight,
                          child: ExcludeSemantics(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 16 / 13,
                                fontWeight: FontWeight.w600,
                                color: DTokens.of(context).mutedForeground,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox(height: _untitledSectionSpacing),
                    DScrollFadeScope(
                      horizontalExtent: 30,
                      child: DScrollArea(
                        axes: DScrollAxes.horizontal,
                        showScrollbar: false,
                        padding: const EdgeInsets.symmetric(
                          horizontal: _sectionInset,
                        ),
                        child: Row(
                          spacing: DSpacing.sm,
                          children: [
                            for (final place in section.places)
                              SizedBox(
                                key: _sectionTileKeys.putIfAbsent(
                                  place.key,
                                  GlobalKey.new,
                                ),
                                width: 100,
                                height: _sectionTileHeight,
                                child: _whileStill(
                                  DMobileDockItem(
                                    key: DMobileDock.tileKey(place.key),
                                    growth: 1,
                                    panelSection: true,
                                    icon: place.icon,
                                    label: place.label,
                                    badge: place.badge,
                                    semanticLabel: place.semanticLabel,
                                    selected: place.selected,
                                    focusNode: place.key == _firstTileKey
                                        ? _firstTile
                                        : null,
                                    customSemanticsActions:
                                        widget.places.contains(place)
                                        ? _readerActions(
                                            context,
                                            index: widget.places.indexOf(place),
                                          )
                                        : null,
                                    onPressed: () {
                                      _closeForPress();
                                      place.onPressed();
                                    },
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
          if (widget.panelFooter case final footer?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _sectionInset),
              child: Column(
                spacing: _sectionSpacing,
                children: [
                  const DSeparator(),
                  SizedBox(
                    height: _panelFooterHeight,
                    child: footer(context, _closeForPress),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  /// The bar lifted off the panel under it as it peeks, with nothing over
  /// the page but the two: the panel shown from the screen's foot to the
  /// bar's top edge, the hint in it, and the bar, its fill left to the
  /// panel's. Neither stands in the page's way beyond itself, and a pull on
  /// either takes the peek over.
  Widget _peeking(BuildContext context, Rect slot) {
    final geometry = widget.geometry;
    final margin = geometry.margin;
    final foot = slot.bottom + margin.bottom;
    final bar = KeyedSubtree(
      key: _barKey,
      child: AnimatedBuilder(
        animation: _growth,
        builder: (context, _) => _bar(context),
      ),
    );
    final panel = ClipRRect(
      key: DMobileDock.peekKey,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(geometry.topRadius),
      ),
      child: _draggable(
        context,
        DecoratedBox(
          decoration: BoxDecoration(color: DTokens.of(context).wellFill),
          child: Stack(children: [_hint(context)]),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _peekLift,
      builder: (context, _) {
        final lift = geometry.peek * _peekLift.value;
        return Stack(
          children: [
            Positioned(
              left: slot.left - margin.start,
              width: slot.width + margin.horizontal,
              top: slot.top - lift,
              height: foot - (slot.top - lift),
              child: panel,
            ),
            Positioned(
              left: slot.left,
              top: slot.top - lift,
              width: slot.width,
              height: slot.height,
              child: bar,
            ),
          ],
        );
      },
    );
  }

  /// The hint the bar shows as it peeks, in the panel's foot: between where
  /// the peek lifts the bar's glyphs to and half the screen's foot, full
  /// width. It keeps its easing out across a pull taking the peek over.
  Widget _hint(BuildContext context) {
    final geometry = widget.geometry;
    return Positioned(
      key: DMobileDock.hintKey,
      left: 0,
      right: 0,
      bottom: geometry.foot / 2,
      height: geometry.peekUnder + geometry.peek - geometry.foot / 2,
      child: switch (_saying) {
        final saying? => DSwipeHint.saying(
          key: _hintKey,
          label: saying.text,
          icon: saying.icon,
          alert: saying.alert,
          up: _peek == _Peek.up,
        ),
        null => DSwipeHint(
          key: _hintKey,
          label: context.l10n.swipeUpForMore,
          up: _peek == _Peek.up,
          clock: _peekClock,
        ),
      },
    );
  }

  /// The layer as it stands at this growth.
  Widget _layer(
    BuildContext context,
    Rect slot,
    DMobileDockPanelGeometry panel,
    Widget grid,
    Widget grabber,
  ) {
    final geometry = widget.geometry;
    // The screen's edges, which the bar's margins keep it from: the
    // panel runs between them, up from the foot.
    final margin = geometry.margin;
    final left = slot.left - margin.start;
    final width = slot.width + margin.horizontal;
    final foot = slot.bottom + margin.bottom;
    final tokens = DTokens.of(context);
    final topRadius = BorderRadius.vertical(
      top: Radius.circular(geometry.topRadius),
    );
    final bar = KeyedSubtree(
      key: _barKey,
      child: AnimatedBuilder(
        animation: _growth,
        builder: (context, _) => _bar(context),
      ),
    );
    final growth = _growth.value;
    final fade = _fade.value;
    // The panel's box, where a lifted place and the places it displaces are
    // drawn, over the bar.
    final box = Rect.fromLTWH(left, foot - panel.height, width, panel.height);
    final body = DecoratedBox(
      key: DMobileDock.panelKey,
      decoration: BoxDecoration(
        color: tokens.wellFill,
        borderRadius: topRadius,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (_markMorph == null)
            PositionedDirectional(
              top: panel.grabberTop(growth),
              start: 0,
              end: 0,
              child: Center(child: grabber),
            ),
          // A peek taken over by a pull: its hint going.
          if (_peek != _Peek.none) _hint(context),
          Positioned.fill(
            child: Opacity(
              opacity: DMobileDockPanelGeometry.gridOpacity(fade),
              child: grid,
            ),
          ),
        ],
      ),
    );
    // The head is the panel's too: the keyboard goes round its places, the
    // action, the grid and you, and Escape closes it from any of them.
    return BlockSemantics(
      child: Semantics(
        container: true,
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: context.l10n.places,
        onDismiss: () => _grow(false),
        child: FocusScope(
          node: _panelFocus,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  _grow(false),
            },
            child: _liftable(
              context,
              box,
              Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) => _grow(false),
                      onPointerPanZoomUpdate: (event) =>
                          _swipe(-event.localPanDelta.dy, event.timeStamp),
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent) {
                          _swipe(event.scrollDelta.dy, event.timeStamp);
                        }
                      },
                      child: ExcludeSemantics(
                        child: ColoredBox(
                          key: DMobileDock.dimKey,
                          color: Colors.black.withValues(
                            alpha: DMobileDock.dimOpacity * fade,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: left,
                    width: width,
                    top: foot - (panel.height - panel.clipInset(growth)),
                    height: panel.height - panel.clipInset(growth),
                    child: ClipRRect(
                      borderRadius: topRadius,
                      child: OverflowBox(
                        alignment: Alignment.bottomCenter,
                        minHeight: panel.height,
                        maxHeight: panel.height,
                        child: _draggable(context, body),
                      ),
                    ),
                  ),
                  Positioned(
                    left: slot.left,
                    top: slot.top - panel.barRise(growth),
                    width: slot.width,
                    height: slot.height,
                    child: _hasSections
                        ? ExcludeFocus(
                            child: ExcludeSemantics(
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: (1 - growth * 2).clamp(0, 1),
                                  child: bar,
                                ),
                              ),
                            ),
                          )
                        : bar,
                  ),
                  if (_reorder case final _Moving moving)
                    _movingPlaces(context, moving, box),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // A tile keeps its own height, as the bar's places do: larger text grows
  // it past its row.
  Widget _tile(Rect rect, Widget child, {Key? key}) => PositionedDirectional(
    key: key,
    start: rect.left,
    top: rect.top,
    width: rect.width,
    child: child,
  );

  /// The slot a place's tile stands in, in the grid or in the head.
  static Key _slotKey(Key place) => ValueKey(('mobile-dock-slot', place));

  /// A place's own tile keeps its room, its keys, its semantics and the
  /// focus, and shows nothing, while a place is on the move: the moving
  /// places are drawn in its stead. The focus stays so Escape, bound inside
  /// the panel's scope, still closes it from the tile that had it.
  Widget _whileStill(Widget child) => Visibility(
    visible: _reorder is _Still,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    maintainSemantics: true,
    maintainFocusability: true,
    child: child,
  );

  /// Takes a hold on a place of the open panel, within [box], the panel's
  /// own box in [child]'s coordinates, and hands the dock the finger in the
  /// panel's own, from its top-start corner.
  Widget _liftable(BuildContext context, Rect box, Widget child) {
    final ltr = Directionality.of(context) == TextDirection.ltr;
    Offset inPanel(Offset local) {
      final at = local - box.topLeft;
      return Offset(ltr ? at.dx : box.width - at.dx, at.dy);
    }

    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _LiftRecognizer: GestureRecognizerFactoryWithHandlers<_LiftRecognizer>(
          _LiftRecognizer.new,
          (recognizer) {
            recognizer.canLift = (local) => _canLift(inPanel(local), box.width);
            recognizer.onLift = (finger, local) =>
                _lift(finger, inPanel(local), box.width);
            recognizer.onFollow = (finger, local) =>
                _follow(finger, inPanel(local));
            recognizer.onDrop = _drop;
          },
        ),
      },
      child: child,
    );
  }

  /// The places as they stand while one is moved, drawn in the panel's
  /// [box] over the bar: the displaced sliding to their slots, and the
  /// lifted one under the finger, grown and raised, then settling into its
  /// slot once let go. They are drawn only; the places' own tiles, hidden
  /// under them, keep the keys and the focus.
  Widget _movingPlaces(BuildContext context, _Moving moving, Rect box) {
    final tokens = DTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final byKey = {for (final place in widget.places) place.key: place};
    Widget copy(DMobileDockPlace place) => DMobileDockItem(
      growth: 1,
      panelSection: _hasSections,
      icon: place.icon,
      label: place.label,
      semanticLabel: place.semanticLabel,
      badge: place.badge,
      selected: place.selected,
      onPressed: () {},
    );
    return Positioned.fromRect(
      rect: box,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: AnimatedBuilder(
            animation: Listenable.merge([_repaint, _land]),
            builder: (context, _) {
              final landed = _land.value;
              final rect = switch (moving) {
                _Lifted() => moving.rect,
                _Dropped(:final letGo) => Rect.lerp(
                  letGo,
                  moving.slots[moving.to],
                  landed,
                )!,
              };
              final scale = switch (moving) {
                _Lifted() => DMobileDockReorder.scale,
                _Dropped() => lerpDouble(DMobileDockReorder.scale, 1, landed)!,
              };
              final lifted = byKey[moving.key];
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final (index, key) in moving.order.indexed)
                    if (key != moving.key && !moving.slots[index].isEmpty)
                      if (byKey[key] case final place?)
                        AnimatedPositionedDirectional(
                          key: DMobileDock.movingKey(key),
                          start: moving.slots[index].left,
                          top: moving.slots[index].top,
                          width: moving.slots[index].width,
                          height: moving.slots[index].height,
                          duration: reduced
                              ? Duration.zero
                              : DMobileDockReorder.slide,
                          curve: DMobileDockReorder.curve,
                          child: copy(place),
                        ),
                  if (lifted != null)
                    PositionedDirectional(
                      key: DMobileDock.movingKey(moving.key),
                      start: rect.left,
                      top: rect.top,
                      width: rect.width,
                      height: rect.height,
                      child: Transform.scale(
                        scale: scale,
                        child: switch (moving) {
                          _Lifted() => CustomPaint(
                            painter: const DSurfaceEdges(
                              shadows: [DMobileDockReorder.shadow],
                            ).castPainter(_liftedTile),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: tokens.raisedBackground,
                                borderRadius: _liftedTile,
                              ),
                              child: copy(lifted),
                            ),
                          ),
                          _Dropped() => copy(lifted),
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// The bar: its row of places, notifications, and the action at the end,
  /// on the surface that folds to a circle. Grown, the row is the panel's
  /// head.
  Widget _bar(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final geometry = widget.geometry;
      final reduced = MediaQuery.disableAnimationsOf(context);
      final collapsed = widget.collapsed;
      final hidden = widget.destinationsHidden;
      final round = geometry.circle;
      final navOpacity = collapsed ? 0.0 : 1.0;
      final revealOpacity = collapsed ? 1.0 : 0.0;
      final radius = BorderRadius.circular(999);
      final tokens = DTokens.of(context);
      final out = _out;
      final growth = _growth.value;
      final grown = growth.clamp(0.0, 1.0);
      // Grown, the head's tiles stand past the row's edges; the row is then
      // as tall as they are, centred where it was, so the whole of each can
      // be pressed.
      final rowHeight = geometry.rowHeight + 2 * geometry.headOverflow * grown;
      final overflow = geometry.headOverflow * grown;
      final padding = geometry.padding;
      final rowPadding = EdgeInsetsDirectional.fromSTEB(
        padding.start,
        padding.top - overflow,
        padding.end,
        padding.bottom - overflow,
      );

      final well = tokens.wellFill;
      final shown = _displayedPlaces.take(_placeColumns).toList();
      final fixed = widget.notifications;
      final slots = geometry.rowSlots(
        constraints.maxWidth,
        places: shown.length,
        fixed: fixed != null,
        action: widget.action != null,
      );
      final placeSlots = slots.places;
      final fixedSlot = slots.fixed;
      final actionSlot = slots.action;
      // What cannot be moved steps back while a place is being moved, so
      // what can stands out from it.
      final fixedOpacity = _reorder is _Still ? 1.0 : DMobileDock.fixedDimmed;
      final dimDuration = reduced ? Duration.zero : DMobileDock.dimDuration;
      // Arrow Up from a place or the action grows a closed bar that can
      // grow, as a pull does; otherwise it moves the focus up, as anywhere.
      final shortcuts = <ShortcutActivator, VoidCallback>{
        if (_opens)
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _grow(true),
      };

      Widget destination(Widget child) => ExcludeSemantics(
        excluding: hidden,
        child: IgnorePointer(
          ignoring: hidden,
          child: Opacity(opacity: hidden ? 0 : 1, child: child),
        ),
      );
      // Only a bar that becomes the panel's first row grows labelled tiles.
      final headGrowth = out && !_hasSections ? grown : 0.0;
      Widget place(int index, DMobileDockPlace place) => DMobileDockItem(
        key: place.key,
        growth: headGrowth,
        bare: headGrowth == 0,
        // The panel's focus follows its place into the head.
        focusNode: out && !_hasSections && place.key == _firstTileKey
            ? _firstTile
            : index == 0
            ? _headFocus
            : null,
        icon: place.icon,
        label: place.label,
        semanticLabel: place.semanticLabel,
        badge: place.badge,
        selected: place.selected,
        customSemanticsActions: _readerActions(
          context,
          index: widget.places.indexOf(place),
        ),
        onPressed: () {
          if (_out) _closeForPress(markPlace: place.key);
          place.onPressed();
        },
      );
      // Notifications: pressed in the head, the panel closes first, as it
      // does for the places beside it.
      final fixedItem = fixed == null
          ? null
          : AnimatedOpacity(
              opacity: fixedOpacity,
              duration: dimDuration,
              curve: Curves.ease,
              child: DMobileDockItem(
                key: fixed.key,
                growth: headGrowth,
                bare: headGrowth == 0,
                icon: fixed.icon,
                label: fixed.label,
                semanticLabel: fixed.semanticLabel,
                badge: fixed.badge,
                selected: fixed.selected,
                hasPopup: true,
                expanded: fixed.selected,
                customSemanticsActions: _readerActions(context),
                onPressed: () {
                  if (_out) _closeForPress(markPlace: fixed.key);
                  fixed.onPressed();
                },
              ),
            );
      Widget at(DMobileDockSlot slot, Widget child, {Key? key}) =>
          PositionedDirectional(
            key: key,
            start: slot.start,
            width: slot.width,
            child: child,
          );
      // The row keeps its open size while the surface folds around it, and
      // fades before the fold reaches it.
      final navigation = OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        minWidth: constraints.maxWidth - padding.horizontal,
        maxWidth: constraints.maxWidth - padding.horizontal,
        maxHeight: rowHeight,
        child: SizedBox(
          height: rowHeight,
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            clipBehavior: Clip.none,
            children: [
              for (final (index, entry) in shown.indexed)
                at(
                  placeSlots[index],
                  destination(_whileStill(place(index, entry))),
                  key: _slotKey(entry.key),
                ),
              if (fixedSlot case final slot?)
                at(slot, destination(fixedItem!), key: _slotKey(fixed!.key)),
              if (actionSlot case final slot?)
                PositionedDirectional(
                  key: const ValueKey('mobile-dock-action-slot'),
                  start: slot.start,
                  width: slot.width,
                  height: rowHeight,
                  child: _ActionTile(
                    grown: out && !_hasSections,
                    color: DMobileDockItem.hoverFill(tokens),
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: fixedOpacity,
                        duration: dimDuration,
                        curve: Curves.ease,
                        child: DMobileDockGrowthScope(
                          growth: headGrowth,
                          nameWidth: geometry.actionNameWidth(
                            constraints.maxWidth,
                          ),
                          closePanel: _closeForPress,
                          child: widget.action!,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      // Every column carries its own mark, grown in from nothing when its
      // place becomes current and gone the same way, so a move from one
      // place to another is one mark shrinking as the other grows: over
      // the current place, and over notifications while its menu is open.
      // Grown, the lit tile says it instead.
      final markSlots = [...placeSlots, ?fixedSlot];
      final marked = {
        for (final (index, entry) in shown.indexed)
          if (entry.selected) index,
        if (fixed != null && fixed.selected) markSlots.length - 1,
      };
      Widget? movingMark;
      if (_markMorph case (:final place, :final startGrowth)) {
        final landing = widget.places.indexWhere((item) => item.key == place);
        final target = fixed?.key == place
            ? fixedSlot
            : landing < 0 || placeSlots.isEmpty
            ? null
            : placeSlots[math.min(landing, placeSlots.length - 1)];
        if (target != null) {
          final panel = _panelGeometry;
          final progress = (1 - growth / startGrowth).clamp(0.0, 1.0);
          final slide = Curves.easeInOutCubic.transform(progress);
          const grabber = DMobileDockPanelGeometry.grabberSize;
          final markWidth = math.min(
            DMobileDockGeometry.markWidth,
            target.width,
          );
          final width =
              lerpDouble(grabber.width, markWidth, slide)! +
              6 * math.sin(math.pi * slide);
          final center = lerpDouble(
            constraints.maxWidth / 2,
            padding.start + target.start + target.width / 2,
            slide,
          )!;
          final grabberTop =
              panel.barRise(growth) - panel.reveal + panel.grabberTop(growth);
          movingMark = PositionedDirectional(
            start: center - width / 2,
            top: lerpDouble(grabberTop, 0, slide),
            width: width,
            height: lerpDouble(
              grabber.height,
              DMobileDockGeometry.markHeight,
              slide,
            ),
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey('mobile-dock-mark-morph'),
                decoration: BoxDecoration(
                  color: Color.lerp(
                    tokens.subtleMark,
                    tokens.foreground,
                    slide,
                  ),
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(
                      DMobileDockPanelGeometry.grabberRadius * (1 - slide),
                    ),
                    bottom: const Radius.circular(
                      DMobileDockGeometry.markRadius,
                    ),
                  ),
                ),
              ),
            ),
          );
        }
      }
      final gone = (1 - 2 * grown).clamp(0.0, 1.0);
      final marks = IgnorePointer(
        child: ExcludeSemantics(
          child: AnimatedOpacity(
            opacity: hidden ? 0 : navOpacity * gone,
            duration: reduced
                ? Duration.zero
                : const Duration(milliseconds: 100),
            child: Stack(
              children: [
                for (final (index, slot) in markSlots.indexed)
                  PositionedDirectional(
                    top: 0,
                    start: padding.start + slot.start,
                    width: slot.width,
                    height: DMobileDockGeometry.markHeight,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: AnimatedContainer(
                        key: ValueKey('mobile-dock-mark-$index'),
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        curve: Curves.ease,
                        width: marked.contains(index)
                            ? DMobileDockGeometry.markWidth
                            : 0,
                        height: DMobileDockGeometry.markHeight,
                        decoration: BoxDecoration(
                          color: tokens.foreground,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(
                              DMobileDockGeometry.markRadius,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // The circle's corner is measured from the screen's edges; the bar's
      // own margin already keeps part of that distance.
      final corner = geometry.cornerAt(round) - geometry.reach;
      return _draggable(
        context,
        AnimatedPadding(
          padding: collapsed
              ? EdgeInsetsDirectional.only(start: corner, bottom: corner)
              : EdgeInsetsDirectional.zero,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 420),
          curve: const Cubic(.32, .72, 0, 1),
          child: AnimatedContainer(
            key: const ValueKey('mobile-dock-surface'),
            duration: reduced
                ? Duration.zero
                : const Duration(milliseconds: 420),
            curve: const Cubic(.32, .72, 0, 1),
            width: collapsed ? round : constraints.maxWidth,
            height: collapsed ? round : geometry.barHeight,
            // The panel owns the head's fill while out or peeking. Remove
            // the decoration so returning to the bar restores its fill
            // immediately, without tweening from transparent.
            decoration: out || _peek != _Peek.none
                ? null
                : BoxDecoration(
                    color: well,
                    borderRadius: collapsed
                        ? BorderRadius.circular(round / 2)
                        : geometry.borderRadius,
                  ),
            child: Stack(
              key: _surfaceContentKey,
              clipBehavior: movingMark == null ? Clip.hardEdge : Clip.none,
              children: [
                AnimatedPadding(
                  key: const ValueKey('mobile-dock-controls'),
                  padding: collapsed
                      ? const EdgeInsets.all(DMobileDock.circlePadding)
                      : rowPadding,
                  duration: reduced || out
                      ? Duration.zero
                      : const Duration(milliseconds: 420),
                  curve: const Cubic(.32, .72, 0, 1),
                  child: ClipRRect(
                    borderRadius: radius,
                    clipBehavior: out ? Clip.none : Clip.hardEdge,
                    child: Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: [
                        ExcludeSemantics(
                          excluding: collapsed || navOpacity < 1,
                          child: IgnorePointer(
                            ignoring: collapsed || navOpacity < 1,
                            child: AnimatedOpacity(
                              opacity: navOpacity,
                              duration: reduced
                                  ? Duration.zero
                                  : const Duration(milliseconds: 100),
                              child: CallbackShortcuts(
                                bindings: shortcuts,
                                child: navigation,
                              ),
                            ),
                          ),
                        ),
                        if (collapsed || revealOpacity > 0)
                          ExcludeSemantics(
                            excluding: !collapsed || revealOpacity < 1,
                            child: IgnorePointer(
                              ignoring: !collapsed || revealOpacity < 1,
                              child: Opacity(
                                opacity: revealOpacity,
                                child: SizedBox(
                                  width: round - 2 * DMobileDock.circlePadding,
                                  height: round - 2 * DMobileDock.circlePadding,
                                  child: widget.collapsedDestination,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // The marks stay in the bar's full-width slots as the
                // folding surface clips them.
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  width: constraints.maxWidth,
                  height: DMobileDockGeometry.markHeight,
                  child: Opacity(
                    opacity: movingMark == null ? 1 : 0,
                    child: marks,
                  ),
                ),
                ?movingMark,
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A drag up or down the bar or its panel: accepted past the bar's own slop
/// rather than the platform's, and never a touch that starts in the screen's
/// home band, which is the system's. A trackpad's swipe is not a drag; the
/// bar takes it as a sheet does, settling once it rests.
class _GrowDragRecognizer extends VerticalDragGestureRecognizer {
  _GrowDragRecognizer();

  double homeBandTop = double.infinity;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      super.isPointerAllowed(event) &&
      !(event.kind == PointerDeviceKind.touch &&
          event.position.dy >= homeBandTop);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved.abs() > DMobileDockDrag.slop;
}

/// A hold on a place of the open panel: still for [DMobileDockReorder.hold]
/// it lifts the place to be moved, and the finger is followed until it lets
/// go. Moved past the bar's slop before then, it is the panel's drag, which
/// wins the arena and ends the hold. Won early in the arena, it still waits
/// for the hold: a tap it would otherwise take is the place's own.
class _LiftRecognizer extends PrimaryPointerGestureRecognizer {
  _LiftRecognizer()
    : super(
        deadline: DMobileDockReorder.hold,
        preAcceptSlopTolerance: DMobileDockDrag.slop,
        postAcceptSlopTolerance: null,
        allowedButtonsFilter: _primaryButton,
      );

  static bool _primaryButton(int buttons) => buttons == kPrimaryButton;
  static bool _never(Offset _) => false;

  @override
  String get debugDescription => 'lift a place';

  /// Whether a touch down at [local] is on a place that can be lifted now.
  bool Function(Offset local) canLift = _never;
  void Function(_LiftRecognizer finger, Offset local)? onLift;
  void Function(_LiftRecognizer finger, Offset local)? onFollow;
  void Function(_LiftRecognizer finger)? onDrop;
  bool _lifted = false;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      super.isPointerAllowed(event) && canLift(event.localPosition);

  @override
  void didExceedDeadline() {
    resolve(GestureDisposition.accepted);
    _lifted = true;
    super.acceptGesture(primaryPointer!);
    onLift?.call(this, initialPosition!.local);
  }

  @override
  void acceptGesture(int pointer) {}

  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (!_lifted) return;
    if (event is PointerMoveEvent) {
      onFollow?.call(this, event.localPosition);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _lifted = false;
      onDrop?.call(this);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _lifted = false;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// Your face as the places' marks are, with your presence ringed round it as
/// it is in the rail: a ring 1.5 thick set 1.5 outside the 22 face, standing
/// past the 18 the marks beside it take so your name stays level with theirs.
class _Face extends StatelessWidget {
  const _Face({required this.face, required this.ring});

  final Widget face;
  final Color? ring;

  static const dimension = 22.0;
  static const ringWidth = 1.5;
  static const ringGap = 1.5;

  @override
  Widget build(BuildContext context) {
    const outer = dimension + 2 * (ringWidth + ringGap);
    return SizedBox(
      width: outer,
      height: outer,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: ring == null
              ? null
              : Border.all(color: ring!, width: ringWidth),
        ),
        // The ring is drawn over the box's edge, so the face is set in from
        // it by the ring and its gap whether or not there is a ring.
        child: Padding(
          padding: const EdgeInsets.all(ringWidth + ringGap),
          child: ClipOval(child: face),
        ),
      ),
    );
  }
}

/// The grabber every sheet has, over the panel's head: drawn as a short
/// bar, and a button that puts the panel away, named for what it does.
class _Grabber extends StatelessWidget {
  const _Grabber({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    return DTouchTarget(
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onPressed();
              return null;
            },
          ),
        },
        child: Semantics(
          button: true,
          expanded: true,
          label: context.l10n.fewerPlaces,
          onTap: onPressed,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onPressed,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.subtleMark,
                borderRadius: BorderRadius.circular(
                  DMobileDockPanelGeometry.grabberRadius,
                ),
              ),
              child: SizedBox.fromSize(
                size: DMobileDockPanelGeometry.grabberSize,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The place's tile the action takes under the pointer once it stands among
/// the places, the size of the others'. Only the action itself is pressed.
class _ActionTile extends StatefulWidget {
  const _ActionTile({
    required this.grown,
    required this.color,
    required this.child,
  });

  final bool grown;
  final Color color;
  final Widget child;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: widget.grown && _hovered ? widget.color : Colors.transparent,
        borderRadius: BorderRadius.circular(
          DMobileDockPanelGeometry.tileRadius,
        ),
      ),
      child: widget.child,
    ),
  );
}

/// The dock action fills the last column with an icon-only pill in the
/// primary button colours. Its label is its tooltip.
///
/// As the bar around it grows into its panel, it becomes one of the places
/// it then stands among, kept in the accent: its pill fades as far as the
/// bar has grown, its icon rises to where the places' are and its name comes
/// in under it, where theirs are. Pressed there, it closes the panel as the
/// places do, then does what it does.
class DMobileDockAction extends StatelessWidget {
  const DMobileDockAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.buttonKey,
  });
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final Key? buttonKey;

  /// Where the icon rises to, and where the name's middle sits below the
  /// action's top, once grown. The name takes its column at most, cut short
  /// as the panel's names are, rather than running into the place beside
  /// it.
  static const iconRise = 8.0;
  static const labelCentre = 39.0;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final colors = tokens.buttonTheme.primary;
    final scope = DMobileDockGrowthScope.maybeOf(context);
    final growth = (scope?.growth ?? 0).clamp(0.0, 1.0);
    final pressed = onPressed;
    final button = DButton.iconOnly(
      key: buttonKey,
      icon: growth == 0
          ? icon
          : Transform.translate(
              offset: Offset(0, -iconRise * growth),
              child: icon,
            ),
      tooltip: label,
      loading: loading,
      shape: DButtonShape.pill,
      density: DButtonDensity.mobileDockAction,
      foregroundColor: Color.lerp(colors.foreground, tokens.primary, growth),
      backgroundColor: colors.background.withValues(
        alpha: colors.background.a * (1 - growth),
      ),
      interactiveBackgroundColor: colors.hover.withValues(
        alpha: colors.hover.a * (1 - growth),
      ),
      onPressed: pressed == null
          ? null
          : () {
              scope?.closePanel();
              pressed();
            },
    );
    // One structure grown or not, so the bar growing keeps the button and
    // its focus, which the panel gives back as it closes.
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        SizedBox(width: double.infinity, child: button),
        if (growth > 0)
          Positioned(
            top: labelCentre,
            child: FractionalTranslation(
              translation: const Offset(0, -.5),
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: growth,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: scope?.nameWidth ?? double.infinity,
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: DiscourseTypography.metadata,
                          fontWeight: FontWeight.w400,
                          color: tokens.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
