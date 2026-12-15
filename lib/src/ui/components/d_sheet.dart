import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../theme/discourse_typography.dart';
import '../../theme/frost.dart';
import '../../theme/tokens.dart';
import '../foundation/control_style.dart';
import '../foundation/d_overlay_route.dart';
import '../foundation/phone_sheet.dart';
import '../foundation/sheet_content_gesture_scope.dart';
import '../foundation/sheet_page_band.dart';
import '../foundation/surface_depth.dart';
import '../foundation/touch_target.dart';
import 'd_dialog.dart';
import 'd_history_transition.dart';
import 'd_mobile_dock_geometry.dart';
import 'd_modal_header_action.dart';
import 'd_page_header.dart';
import 'd_page_surface.dart';
import 'd_sheet_scroll_body.dart';
import 'd_swipe_hint.dart';

part 'd_sheet_adaptive_menu.dart';
part 'd_sheet_backdrop.dart';
part 'd_sheet_lifecycle.dart';

const _sheetMenuCorner = Radius.circular(22);

/// Sheet artwork presets. Phone bottom sheets fill the viewport's foot,
/// with a grab handle and bottom corners matching the display.
enum DSheetVariant {
  standard,
  menu,

  /// A navigation page that fills the viewport and recedes the previous page.
  page,

  /// A full-width mobile menu with a lower opening height, pull-to-expand,
  /// and content that stays above a visible keyboard while its surface
  /// continues behind it.
  adaptiveMenu,
}

/// Physical edges, direction-aware conveniences, and a centered reading panel.
enum DSheetSide { top, right, bottom, left, start, end, center }

extension on DSheetSide {
  DSheetSide resolve(TextDirection direction) => switch (this) {
    DSheetSide.start =>
      direction == TextDirection.ltr ? DSheetSide.left : DSheetSide.right,
    DSheetSide.end =>
      direction == TextDirection.ltr ? DSheetSide.right : DSheetSide.left,
    _ => this,
  };

  bool get isHorizontal =>
      this == DSheetSide.left ||
      this == DSheetSide.right ||
      this == DSheetSide.center;
}

typedef DSheetController<T> = DDialogController<T>;

typedef DSheetChangeDetails<T> = DDialogChangeDetails<T>;
typedef DSheetChangeReason = DDialogChangeReason;
typedef DSheetTriggerBuilder =
    Widget Function(BuildContext context, VoidCallback open);

class DSheetTrigger extends StatelessWidget {
  const DSheetTrigger({super.key, required this.builder});

  final DSheetTriggerBuilder builder;

  @override
  Widget build(BuildContext context) => DDialogTrigger(builder: builder);
}

/// Declarative Sheet root using Dialog's route and controller ownership.
class DSheet<T> extends StatelessWidget {
  const DSheet({
    super.key,
    required this.trigger,
    required this.content,
    this.controller,
    this.open,
    this.onOpenChanged,
    this.onOpenChangeComplete,
    this._barrierLabel,
    this.initialFocusNode,
    this.finalFocusNode,
    this.restoreFocus = true,
  });

  final DSheetTrigger trigger;
  final DSheetContent content;
  final DSheetController<T>? controller;
  final bool? open;

  final ValueChanged<DSheetChangeDetails<T>>? onOpenChanged;

  /// Called when the opening or closing transition finishes.
  final ValueChanged<bool>? onOpenChangeComplete;

  final String? _barrierLabel;
  String get barrierLabel => _barrierLabel ?? appL10n.dismissSheet;

  final FocusNode? initialFocusNode;
  final FocusNode? finalFocusNode;

  /// Restores focus to the trigger or previous control after dismissal.
  final bool restoreFocus;

  /// How a page sheet recedes the route beneath it on a touch screen.
  /// A [DDialogBackgroundHost] with this builder avoids rebuilding that route.
  static const DDialogBackgroundBuilder routeBackground = _routeSheetBackground;

  bool get _focusAfterLayout =>
      content.variant == DSheetVariant.adaptiveMenu &&
      content.side == DSheetSide.bottom &&
      content.keepFootInView;

  @override
  Widget build(BuildContext context) => DDialog<T>(
    controller: controller,
    open: open,
    onOpenChanged: onOpenChanged,
    onOpenChangeComplete: onOpenChangeComplete,
    barrierLabel: barrierLabel,
    initialFocusNode: _focusAfterLayout ? null : initialFocusNode,
    finalFocusNode: finalFocusNode,
    restoreFocus: restoreFocus,
    mobileBackgroundBuilder: content.variant == DSheetVariant.page
        ? _routeSheetBackground
        : null,
    transitionDuration: _sheetModalEntranceDuration(context),
    reverseTransitionDuration: _sheetModalTransition,
    presentationBuilder: (context, presentation) => _sheetPresentation(
      context,
      presentation,
      content.side,
      content.sidePanelMaxWidth,
      content.sidePanelWidth,
      content.inset,
      false,
      content.fillAvailableHeight,
      content.extendBehindKeyboard,
      true,
      variant: content.variant,
      sizeToContent: content.sizeToContent,
      keepFootInView: content.keepFootInView,
      holdContentHeight: content.holdContentHeight,
      initiallyExpanded: content.initiallyExpanded,
      contentLoading: content.contentLoading,
      restAt: content.restAt,
      expandUnderStatusBar: content._expandUnderStatusBar,
      adaptiveInitialFocus: _focusAfterLayout ? initialFocusNode : null,
      avoidKeyboard: content.avoidKeyboard,
    ),
    trigger: DDialogTrigger(builder: trigger.builder),
    content: content,
  );
}

/// Sheet presentation for a retained surface whose host owns its visibility.
///
/// Mount in a full viewport outside a resizing [Scaffold]. The host owns back
/// handling and excludes the covered content from focus and semantics. Hide
/// [DSheetContent.showCloseButton] or compose a close action with
/// the host's close action; route-owned [DSheetClose] is unavailable here.
class DSheetViewport extends StatefulWidget {
  /// Keeps a containing page's paint and hit bounds on its reading sheet's edge.
  static Widget clipPage(
    BuildContext context, {
    required bool enabled,
    required Widget child,
  }) => ClipPath(
    clipBehavior: enabled ? Clip.antiAlias : Clip.none,
    // Clip.none only disables painting the clip; a custom clipper still
    // restricts hit testing. An inactive sheet must leave the page tappable.
    clipper: enabled
        ? _DSheetRiseClipper(
            context
                    .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
                    ?.owner
                    ._pageEdge ??
                const AlwaysStoppedAnimation<double>(0),
            pageBorderRadius(context),
          )
        : null,
    child: child,
  );

  /// The reading page's outline, shared by its card and previous-page surface.
  static BorderRadius pageBorderRadius(BuildContext context) =>
      (context
                  .dependOnInheritedWidgetOfExactType<_DSheetPageCornerScope>()
                  ?.corners ??
              _sheetBottomCorners(context))
          .copyWith(
            topLeft: const Radius.circular(DMobileDockGeometry.capsuleRadius),
            topRight: const Radius.circular(DMobileDockGeometry.capsuleRadius),
          );

  const DSheetViewport({
    super.key,
    required this.content,
    this.onDismiss,
    this.dismissOnBackdrop = false,
    this.onSwipeDismissRequested,
    this.underlay,
    this.opaqueUnderlayCard = false,
    this.covering,
    this.readerStart,
  }) : _nestedOverlay = false;

  /// Covers the bounded body of another sheet while its header stays active.
  /// The parent already accounts for system and keyboard insets.
  const DSheetViewport.nestedOverlay({
    super.key,
    required DSheetContent this.content,
    required VoidCallback this.onDismiss,
  }) : dismissOnBackdrop = true,
       onSwipeDismissRequested = null,
       underlay = null,
       opaqueUnderlayCard = false,
       covering = null,
       readerStart = null,
       _nestedOverlay = true;

  final bool _nestedOverlay;

  /// Enables a sheet that follows its reader, starting above or below the bar.
  final DSheetReaderStart? readerStart;

  /// The current reader, or `null` while its source is uncovered.
  ///
  /// Mounting without a reader retains the source slot across subsequent
  /// reader visits. Give each reader entry a distinct key to reset its motion.
  final DSheetContent? content;

  /// The previous page, painted during entrance and while pulled down.
  /// It recedes and darkens as the reading page covers it.
  /// Live surfaces paint their border and rim with [pageBorderRadius].
  /// Focus, semantics and input stay excluded throughout the reveal.
  final Widget? underlay;

  /// The retained source fills its rounded card with opaque paint and has
  /// only black cast shadows outside [pageBorderRadius].
  final bool opaqueUnderlayCard;

  /// Called after a downward swipe finishes moving the sheet off-screen.
  ///
  /// The host can remove the sheet or leave it mounted to return it to its
  /// open position.
  final VoidCallback? onDismiss;

  /// Allows an adaptive menu to invoke [onDismiss] on an outside tap.
  final bool dismissOnBackdrop;

  /// Intercepts a swipe as soon as it reaches the dismissal threshold.
  ///
  /// The sheet immediately returns to its open position and consumes the rest
  /// of the gesture. This callback runs after layout, allowing the host to open
  /// an anchored confirmation or action menu. Takes precedence over [onDismiss].
  final VoidCallback? onSwipeDismissRequested;

  /// True once a page sheet finishes entering or while a full-height sheet's
  /// opaque canvas covers its background. A swipe or unmount clears it.
  /// A host that draws the previous page outside this viewport can skip
  /// painting it while this is true. Read it while painting because it can
  /// change while the sheet builds or unmounts.
  final ValueNotifier<bool>? covering;

  @override
  State<DSheetViewport> createState() => _DSheetViewportState();
}

class _DSheetViewportState extends State<DSheetViewport>
    with SingleTickerProviderStateMixin {
  late bool _retainsSource = widget.content == null;
  late final _entrance = AnimationController(vsync: this);
  bool _started = false;
  final _edge = ValueNotifier(0.0);
  late double _readerOffset = widget.readerStart == DSheetReaderStart.scrolled
      ? double.infinity
      : 0;
  _DSheetDragScopeState? _edgeHost;
  void _scrollTo(double offset, double overlap) {
    _readerOffset = offset;
    _edge.value = offset.clamp(0, overlap);
  }

  void _syncEdge() {
    final host = _edgeHost;
    if (widget.readerStart != null && host != null && host.mounted) {
      host._pageEdge.value = _edge.value;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.duration = DControlStyle.isTouch(context)
        ? _sheetTouchEntrance
        : _sheetPageTransition;
    _edge.removeListener(_syncEdge);
    _edgeHost = context
        .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
        ?.owner;
    _edge.addListener(_syncEdge);
    _syncEdge();
    final content = widget.content;
    final retainedBottomSheet =
        content?.side == DSheetSide.bottom &&
        _edgeHost != null &&
        DControlStyle.isTouch(context);
    if (content == null ||
        (content.variant != DSheetVariant.page && !retainedBottomSheet) ||
        MediaQuery.disableAnimationsOf(context) ||
        !DHistoryTransition.shouldAnimatePageEntranceOf(context)) {
      if (_entrance.value != 1) _entrance.value = 1;
    } else if (!_started) {
      unawaited(_entrance.forward());
    }
    _started = true;
  }

  @override
  void didUpdateWidget(DSheetViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    _retainsSource = _retainsSource || widget.content == null;
    final resetsReader =
        _retainsSource ||
        Theme.of(context).platform == TargetPlatform.android &&
            widget.content?.variant == DSheetVariant.page;
    if (!resetsReader ||
        oldWidget.content?.key == widget.content?.key &&
            (oldWidget.content == null) == (widget.content == null)) {
      return;
    }
    _readerOffset = widget.readerStart == DSheetReaderStart.scrolled
        ? double.infinity
        : 0;
    _edge.value = 0;
    _entrance.stop();
    if (widget.content == null ||
        MediaQuery.disableAnimationsOf(context) ||
        !DHistoryTransition.shouldAnimatePageEntranceOf(context)) {
      _entrance.value = 1;
    } else {
      unawaited(_entrance.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _edge.dispose();
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget._nestedOverlay) {
      return LayoutBuilder(
        builder: (context, bounds) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: bounds.biggest,
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
            viewInsets: EdgeInsets.zero,
          ),
          child: Builder(builder: _buildPage),
        ),
      );
    }
    return _retainsSource || widget.content?.variant == DSheetVariant.page
        ? _DSheetPageCorners(
            child: Builder(
              builder: _retainsSource ? _buildRetainedPage : _buildPage,
            ),
          )
        : _buildPage(context);
  }

  Widget _buildRetainedPage(BuildContext context) {
    final content = widget.content;
    assert(content == null || content.variant == DSheetVariant.page);
    assert(content == null || !content.showCloseButton);
    final overlap = content != null && widget.readerStart != null
        ? math.max(0.0, (_edgeHost?._pendingBarExtent ?? 8) - 8 + 6)
        : 0.0;
    _edge.value = _readerOffset.clamp(0, overlap);
    _syncEdge();
    return DSheetRiseScope(
      edge: _edge,
      overlap: overlap,
      readerStart: widget.readerStart,
      scrollTo: (offset) => _scrollTo(offset, overlap),
      child: ClipPath(
        clipBehavior: content != null && widget.readerStart != null
            ? Clip.antiAlias
            : Clip.none,
        clipper: _DSheetRiseClipper(
          _edge,
          DSheetViewport.pageBorderRadius(context),
        ),
        child: _DSheetCurves(
          animation: _entrance,
          opaque: false,
          page: content != null,
          covering: widget.covering,
          readerIdentity: content == null
              ? null
              : content.key ?? const ValueKey('retained-reader'),
          builder: (context, popup, backdrop, progress, swipeKey) {
            final source = _sheetPageBackdrop(
              context,
              popup,
              progress,
              Padding(
                padding: EdgeInsets.only(top: overlap),
                child: widget.underlay,
              ),
              covered: content != null,
              opaqueContentTop: widget.opaqueUnderlayCard ? overlap : null,
              swipeKey: swipeKey,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                source,
                if (content != null)
                  FocusScope(
                    child: _sheetLayout(
                      context,
                      DDialogPresentation(
                        content: content,
                        animation: _entrance,
                        barrierLabel: context.l10n.sheetBackground,
                        dismissOnBarrier: false,
                        onBarrierDismiss: () {},
                      ),
                      popup,
                      backdrop,
                      progress,
                      swipeKey,
                      content.side,
                      content.sidePanelMaxWidth,
                      content.sidePanelWidth,
                      content.inset,
                      false,
                      content.fillAvailableHeight,
                      content.extendBehindKeyboard,
                      widget.onDismiss != null ||
                          widget.onSwipeDismissRequested != null,
                      variant: content.variant,
                      paintPageBackdrop: false,
                      expandUnderStatusBar: content._expandUnderStatusBar,
                      retainKeyboardInsets: true,
                      onRetainedDismiss: widget.onDismiss,
                      onRetainedSwipeDismissRequested:
                          widget.onSwipeDismissRequested,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    final content = widget.content!;
    assert(!content.showCloseButton);
    final overlap = widget.readerStart != null
        ? math.max(
            0.0,
            (context
                        .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
                        ?.owner
                        ._pendingBarExtent ??
                    8) -
                8 +
                6,
          )
        : 0.0;
    _edge.value = _readerOffset.clamp(0, overlap);
    _syncEdge();
    final sheet = DSheetRiseScope(
      edge: _edge,
      overlap: overlap,
      readerStart: widget.readerStart,
      scrollTo: (offset) => _scrollTo(offset, overlap),
      child: FocusScope(
        child: _sheetPresentation(
          context,
          DDialogPresentation(
            content: content,
            animation: _entrance,
            barrierLabel: context.l10n.sheetBackground,
            dismissOnBarrier:
                widget.dismissOnBackdrop && widget.onDismiss != null,
            onBarrierDismiss: widget.onDismiss ?? () {},
          ),
          content.side,
          content.sidePanelMaxWidth,
          content.sidePanelWidth,
          content.inset,
          false,
          content.fillAvailableHeight,
          content.extendBehindKeyboard,
          widget.onDismiss != null || widget.onSwipeDismissRequested != null,
          variant: content.variant,
          sizeToContent: content.sizeToContent,
          keepFootInView: content.keepFootInView,
          holdContentHeight: content.holdContentHeight,
          initiallyExpanded: content.initiallyExpanded,
          contentLoading: content.contentLoading,
          restAt: content.restAt,
          expandUnderStatusBar: content._expandUnderStatusBar,
          avoidKeyboard: content.avoidKeyboard && !widget._nestedOverlay,
          retainKeyboardInsets: true,
          onRetainedDismiss: widget.onDismiss,
          onRetainedSwipeDismissRequested: widget.onSwipeDismissRequested,
          underlay: overlap > 0 && widget.underlay != null
              ? Padding(
                  padding: EdgeInsets.only(top: overlap),
                  child: widget.underlay,
                )
              : widget.underlay,
          covering: widget.covering,
        ),
      ),
    );
    return widget.readerStart != null
        ? ClipPath(
            clipper: _DSheetRiseClipper(
              _edge,
              DSheetViewport.pageBorderRadius(context),
            ),
            child: sheet,
          )
        : sheet;
  }
}

/// The page and its condensed head share one rounded outline. The grabber
/// stays beneath the head while covered; a condensed head has no top rim.
class _DSheetPageCard extends StatefulWidget {
  const _DSheetPageCard({
    required this.color,
    required this.handle,
    required this.children,
  });

  final Color color;
  final Widget? handle;
  final List<Widget> children;

  @override
  State<_DSheetPageCard> createState() => _DSheetPageCardState();
}

class _DSheetPageCardState extends State<_DSheetPageCard>
    implements DSheetPageBand {
  Object? _owner;
  bool _condensed = false;
  bool _coversGrabber = false;

  @override
  DSheetReaderStart? get readerStart =>
      context.getInheritedWidgetOfExactType<DSheetRiseScope>()?.readerStart;

  @override
  void scrollTo(double offset) {
    final rise = context.getInheritedWidgetOfExactType<DSheetRiseScope>();
    if (rise != null) rise.scrollTo(offset);
  }

  // A head's reports can still be waiting for the frame when it withdraws.
  final _withdrawn = Expando<bool>();

  @override
  void report(
    Object owner, {
    required bool condensed,
    required bool coversGrabber,
  }) {
    if (_withdrawn[owner] == true) return;
    _apply(owner, condensed: condensed, coversGrabber: coversGrabber);
  }

  @override
  void withdraw(Object owner) {
    _withdrawn[owner] = true;
    _apply(owner, condensed: false, coversGrabber: false);
  }

  // Reports arrive from scroll ticks, layout and unmounting, so the change
  // waits for the frame's build to be over.
  void _apply(
    Object owner, {
    required bool condensed,
    required bool coversGrabber,
  }) {
    final withdrawing = _withdrawn[owner] == true;
    void commit() {
      if (!mounted) return;
      if (withdrawing ? !identical(owner, _owner) : _withdrawn[owner] == true) {
        return;
      }
      if (identical(owner, _owner) &&
          condensed == _condensed &&
          coversGrabber == _coversGrabber) {
        return;
      }
      setState(() {
        _owner = owner;
        _condensed = condensed;
        _coversGrabber = coversGrabber;
      });
    }

    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle ||
        SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.transientCallbacks) {
      commit();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => commit());
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rise = context.dependOnInheritedWidgetOfExactType<DSheetRiseScope>();
    final depth = _condensed ? null : DSurfaceDepth.panel;
    final card = DSheetPageBandScope(
      band: this,
      child: DPageSurface(
        border: false,
        borderRadius: DSheetViewport.pageBorderRadius(context),
        backgroundColor: widget.color,
        depth: rise == null ? depth : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
            if (widget.handle case final handle?)
              ValueListenableBuilder<double>(
                valueListenable:
                    rise?.edge ?? const AlwaysStoppedAnimation<double>(0),
                builder: (context, edge, child) => Positioned(
                  top: edge,
                  left: 0,
                  right: 0,
                  child: Visibility(
                    visible: !_coversGrabber,
                    maintainState: true,
                    child: child!,
                  ),
                ),
                child: handle,
              ),
          ],
        ),
      ),
    );
    if (rise == null) return card;
    final edges = depth == null ? null : DSurfaceEdges.resolve(context, depth);
    final radius = DSheetViewport.pageBorderRadius(context);
    return CustomPaint(
      painter: _DSheetRisePainter(edges?.castPainter(radius), rise.edge),
      child: ClipPath(
        clipper: _DSheetRiseClipper(rise.edge, radius),
        child: CustomPaint(
          foregroundPainter: _DSheetRisePainter(
            edges?.insetPainter(radius),
            rise.edge,
          ),
          child: card,
        ),
      ),
    );
  }
}

class _DSheetRisePainter extends CustomPainter {
  _DSheetRisePainter(this.painter, this.edge) : super(repaint: edge);
  final CustomPainter? painter;
  final ValueListenable<double> edge;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(0, edge.value);
    painter?.paint(
      canvas,
      Size(size.width, math.max(0, size.height - edge.value)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DSheetRisePainter oldDelegate) =>
      painter != oldDelegate.painter || edge != oldDelegate.edge;
}

class _DSheetRiseClipper extends CustomClipper<Path> {
  _DSheetRiseClipper(this.edge, this.radius) : super(reclip: edge);
  final BorderRadius radius;
  final ValueListenable<double> edge;
  @override
  Path getClip(Size size) => Path()
    ..addRRect(
      radius.toRRect(Rect.fromLTRB(0, edge.value, size.width, size.height)),
    );
  @override
  bool shouldReclip(_DSheetRiseClipper oldClipper) =>
      edge != oldClipper.edge || radius != oldClipper.radius;
}

class _DSheetPageMotionScope extends InheritedWidget {
  const _DSheetPageMotionScope({required this.moving, required super.child});

  final bool moving;

  @override
  bool updateShouldNotify(_DSheetPageMotionScope oldWidget) =>
      moving != oldWidget.moving;
}

// A retained sheet stays visible beneath picker routes. Its keyboard belongs
// to its own editor, so another route's focus handoff must not resize it.
class _DSheetRetainedKeyboardInsets extends StatefulWidget {
  const _DSheetRetainedKeyboardInsets({
    required this.child,
    this.waitForKeyboardRestore = false,
  });

  final Widget child;
  final bool waitForKeyboardRestore;

  @override
  State<_DSheetRetainedKeyboardInsets> createState() =>
      _DSheetRetainedKeyboardInsetsState();
}

class _DSheetRetainedKeyboardInsetsState
    extends State<_DSheetRetainedKeyboardInsets> {
  static const _keyboardRestoreWindow = Duration(milliseconds: 350);

  EdgeInsets? _insets;
  EdgeInsets? _padding;
  bool _covered = false;
  bool _waitingForKeyboardDismissal = false;
  FocusNode? _restoringEditor;
  bool _keyboardInsetDipped = false;
  Timer? _keyboardRestore;

  FocusNode? get _focusedEditor {
    final focus = FocusManager.instance.primaryFocus;
    final editor = focus?.context?.findAncestorStateOfType<EditableTextState>();
    if (editor == null || editor.widget.readOnly) return null;
    final owner = editor.context
        .findAncestorStateOfType<_DSheetRetainedKeyboardInsetsState>();
    return owner == this ? focus : null;
  }

  void _holdKeyboardDismissal(bool hold) {
    if (_waitingForKeyboardDismissal == hold) return;
    _waitingForKeyboardDismissal = hold;
    final focusManager = FocusManager.instance;
    if (hold) {
      focusManager.addListener(_keyboardOwnerChanged);
    } else {
      focusManager.removeListener(_keyboardOwnerChanged);
    }
  }

  void _keyboardOwnerChanged() {
    if (_focusedEditor != null) {
      setState(() => _holdKeyboardDismissal(false));
    }
  }

  void _waitForKeyboard() {
    final focus = _focusedEditor;
    if (focus == null) return;
    _restoringEditor = focus..addListener(_editorFocusChanged);
    _keyboardRestore = Timer(_keyboardRestoreWindow, () {
      setState(_finishKeyboardRestore);
    });
  }

  void _editorFocusChanged() {
    if (_restoringEditor?.hasPrimaryFocus == false) {
      setState(_finishKeyboardRestore);
    }
  }

  void _finishKeyboardRestore() {
    _keyboardRestore?.cancel();
    _keyboardRestore = null;
    _restoringEditor?.removeListener(_editorFocusChanged);
    _restoringEditor = null;
    _keyboardInsetDipped = false;
  }

  @override
  void dispose() {
    _holdKeyboardDismissal(false);
    _finishKeyboardRestore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: DOverlayRoute.modalCoverCountOf(context),
    builder: (context, covers, child) {
      final media = MediaQuery.of(context);
      final covered = covers > 0;
      final inset = media.viewInsets.bottom;
      final heldInset = _insets?.bottom ?? 0;
      // The picker can finish closing before its keyboard finishes hiding.
      _holdKeyboardDismissal(
        !covered &&
            heldInset == 0 &&
            inset > 0 &&
            (_covered || _waitingForKeyboardDismissal) &&
            _focusedEditor == null,
      );
      if (covered) {
        _finishKeyboardRestore();
      } else if (_covered && widget.waitForKeyboardRestore && heldInset > 0) {
        // The inset can still match when the picker closes, then dip as the
        // platform hands the keyboard back to the editor.
        _waitForKeyboard();
      }
      if (_restoringEditor != null) {
        if (inset < heldInset) {
          _keyboardInsetDipped = true;
        } else if (inset > heldInset || _keyboardInsetDipped) {
          _finishKeyboardRestore();
        }
      }
      _covered = covered;
      if (_insets == null ||
          (!covered &&
              !_waitingForKeyboardDismissal &&
              _restoringEditor == null)) {
        _insets = media.viewInsets;
        _padding = media.padding;
      }
      return DOverlayKeyboardMetrics(
        viewInsets: media.viewInsets,
        padding: media.padding,
        child: MediaQuery(
          data: media.copyWith(viewInsets: _insets, padding: _padding),
          child: child!,
        ),
      );
    },
    child: widget.child,
  );
}

BorderRadius _sheetBottomCorners(BuildContext context) {
  final media = MediaQuery.of(context);
  final view = View.of(context);
  final foot = math.max(
    media.viewPadding.bottom,
    view.viewPadding.bottom / view.devicePixelRatio,
  );
  final display = media.displayCornerRadii;
  final fallback = foot > 0 ? DMobileDockGeometry.screenRadius : 0.0;
  Radius corner(Radius? radius) =>
      Radius.elliptical(radius?.x ?? fallback, radius?.y ?? fallback);
  return BorderRadius.only(
    bottomLeft: corner(display?.bottomLeft),
    bottomRight: corner(display?.bottomRight),
  );
}

class _DSheetPageCorners extends StatelessWidget {
  const _DSheetPageCorners({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_DSheetPageCornerScope>() !=
        null) {
      return child;
    }
    final media = MediaQuery.of(context);
    return _DSheetKeyboardInsets(
      child: Builder(
        builder: (metricsContext) => _DSheetKeyboardCorners(
          viewportCorners: _sheetBottomCorners(metricsContext),
          keyboardCorners: BorderRadius.zero,
          overKeyboard: MediaQuery.viewInsetsOf(metricsContext).bottom > 0,
          builder: (corners) => MediaQuery(
            data: media,
            child: _DSheetPageCornerScope(corners: corners, child: child),
          ),
        ),
      ),
    );
  }
}

class _DSheetPageCornerScope extends InheritedWidget {
  const _DSheetPageCornerScope({required this.corners, required super.child});

  final BorderRadius corners;

  @override
  bool updateShouldNotify(_DSheetPageCornerScope oldWidget) =>
      corners != oldWidget.corners;
}

class _DSheetKeyboardCorners extends StatefulWidget {
  const _DSheetKeyboardCorners({
    required this.viewportCorners,
    required this.keyboardCorners,
    required this.overKeyboard,
    required this.builder,
  });

  final BorderRadius viewportCorners;
  final BorderRadius keyboardCorners;
  final bool overKeyboard;
  final Widget Function(BorderRadius corners) builder;

  @override
  State<_DSheetKeyboardCorners> createState() => _DSheetKeyboardCornersState();
}

class _DSheetKeyboardCornersState extends State<_DSheetKeyboardCorners>
    with _DSheetKeyboardCoverRefresh<_DSheetKeyboardCorners> {
  _DSheetKeyboardFrame? _frame;

  @override
  void initState() {
    super.initState();
    _DSheetKeyboardTransitions.frame.addListener(_frameChanged);
    unawaited(_DSheetKeyboardTransitions.refresh());
  }

  void _frameChanged() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent == false ||
        DOverlayRoute.modalCoverCountOf(context).value > 0) {
      return;
    }
    setState(() => _frame = _DSheetKeyboardTransitions.frame.value);
  }

  @override
  void dispose() {
    _DSheetKeyboardTransitions.frame.removeListener(_frameChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    final overKeyboard = frame == null ? widget.overKeyboard : frame.inset > 0;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: overKeyboard ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : frame?.remaining ?? DMotion.change,
      curve: frame?.remainingCurve ?? Curves.easeOutCubic,
      builder: (context, progress, _) => widget.builder(
        BorderRadius.lerp(widget.viewportCorners, BorderRadius.zero, progress)!,
      ),
    );
  }
}

class _DSheetSideScope extends InheritedWidget {
  const _DSheetSideScope({
    required this.side,
    required this.inset,
    required this.fillAvailableHeight,
    required this.extendBehindKeyboard,
    this.menuFootCorners,
    required super.child,
  });

  final DSheetSide side;
  final bool inset;
  final bool fillAvailableHeight;
  final bool extendBehindKeyboard;

  final BorderRadius? menuFootCorners;

  static DSheetSide? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DSheetSideScope>()?.side;

  static bool? insetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DSheetSideScope>()?.inset;

  static bool? fillsAvailableHeightOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_DSheetSideScope>()
      ?.fillAvailableHeight;

  static bool? extendsBehindKeyboardOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_DSheetSideScope>()
      ?.extendBehindKeyboard;

  @override
  bool updateShouldNotify(_DSheetSideScope oldWidget) =>
      side != oldWidget.side ||
      inset != oldWidget.inset ||
      menuFootCorners != oldWidget.menuFootCorners ||
      fillAvailableHeight != oldWidget.fillAvailableHeight ||
      extendBehindKeyboard != oldWidget.extendBehindKeyboard;
}

// A CurvedAnimation holds a status listener on the route animation until it
// is disposed, so the sheet's curves are owned by a State rather than rebuilt
// with every inset or configuration change of the open sheet.
class _DSheetCurves extends StatefulWidget {
  const _DSheetCurves({
    required this.animation,
    required this.opaque,
    this.page = false,
    this.recoversKeyboardOnClose = false,
    this.covering,
    this.readerIdentity,
    this.routePull,
    required this.builder,
  });

  final Object? readerIdentity;
  final Animation<double> animation;
  final ValueNotifier<double>? routePull;

  /// Whether the backdrop is an opaque canvas until a swipe fades it.
  final bool opaque;
  final bool page;
  final bool recoversKeyboardOnClose;
  final ValueNotifier<bool>? covering;
  final Widget Function(
    BuildContext context,
    Animation<double> popupCurve,
    Animation<double> backdropCurve,
    ValueNotifier<double> swipeProgress,
    GlobalKey<_DSheetSwipeDismissState> swipeKey,
  )
  builder;

  @override
  State<_DSheetCurves> createState() => _DSheetCurvesState();
}

class _DSheetCurvesState extends State<_DSheetCurves> {
  late AnimationStatus _status;
  late CurvedAnimation _popup;
  late CurvedAnimation _backdrop;
  final _swipeProgress = ValueNotifier(0.0);
  var _swipeKey = GlobalKey<_DSheetSwipeDismissState>();

  @override
  void initState() {
    super.initState();
    _create();
    _swipeProgress.addListener(_syncCovering);
    _syncCovering();
  }

  void _syncCovering() {
    widget.covering?.value =
        (widget.opaque || widget.page) &&
        widget.animation.isCompleted &&
        _swipeProgress.value == 0;
    widget.routePull?.value = _swipeProgress.value;
  }

  void _create() {
    _status = widget.animation.status;
    widget.animation.addStatusListener(_animationChanged);
    _popup = CurvedAnimation(
      parent: widget.animation,
      curve: _sheetMotionCurve,
    );
    _backdrop = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0, .75, curve: Curves.easeInOut),
      reverseCurve: const Interval(.25, 1, curve: Curves.easeInOut),
    );
  }

  void _animationChanged(AnimationStatus status) {
    final startedClosing =
        _status.isForwardOrCompleted && !status.isForwardOrCompleted;
    _status = status;
    _syncCovering();
    if (startedClosing && widget.recoversKeyboardOnClose) {
      _dismissDisconnectedSheetKeyboard(context);
    }
  }

  void _dispose(Animation<double> animation) {
    animation.removeStatusListener(_animationChanged);
    _popup.dispose();
    _backdrop.dispose();
  }

  @override
  void didUpdateWidget(_DSheetCurves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.readerIdentity != widget.readerIdentity) {
      _swipeKey = GlobalKey<_DSheetSwipeDismissState>();
      _swipeProgress.value = 0;
    }
    if (oldWidget.covering != widget.covering) {
      oldWidget.covering?.value = false;
    }
    _syncCovering();
    if (identical(oldWidget.animation, widget.animation)) return;
    _dispose(oldWidget.animation);
    _create();
  }

  @override
  void dispose() {
    widget.covering?.value = false;
    _dispose(widget.animation);
    _swipeProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _popup, _backdrop, _swipeProgress, _swipeKey);
}

Widget _sheetPresentation(
  BuildContext context,
  DDialogPresentation presentation,
  DSheetSide requestedSide,
  double maxWidth,
  double? width,
  bool inset,
  bool animateSize,
  bool fillAvailableHeight,
  bool extendBehindKeyboard,
  bool dismissOnSwipe, {
  DSheetVariant variant = DSheetVariant.standard,
  bool sizeToContent = true,
  bool keepFootInView = false,
  bool holdContentHeight = false,
  bool initiallyExpanded = false,
  bool contentLoading = false,
  GlobalKey? restAt,
  bool expandUnderStatusBar = false,
  FocusNode? adaptiveInitialFocus,
  double? topBottomMaxWidth,
  bool avoidKeyboard = true,
  bool retainKeyboardInsets = false,
  VoidCallback? onRetainedDismiss,
  VoidCallback? onRetainedSwipeDismissRequested,
  Widget? underlay,
  ValueNotifier<bool>? covering,
}) {
  final routePull =
      variant == DSheetVariant.page &&
          !retainKeyboardInsets &&
          DControlStyle.isTouch(context)
      ? _routeBackdropPull(presentation.animation)
      : null;
  if (variant == DSheetVariant.adaptiveMenu &&
      requestedSide == DSheetSide.bottom) {
    Widget menu(VoidCallback? close) => _DSheetAdaptiveMenu(
      presentation: presentation,
      onDismiss: dismissOnSwipe ? close : null,
      retained: retainKeyboardInsets,
      onDismissRequested: onRetainedSwipeDismissRequested,
      sizeToContent: sizeToContent,
      keepFootInView: keepFootInView,
      holdContentHeight: holdContentHeight,
      initiallyExpanded: initiallyExpanded,
      contentLoading: contentLoading,
      avoidKeyboard: avoidKeyboard,
      expandUnderStatusBar: expandUnderStatusBar,
      restAt: restAt,
      initialFocusNode: adaptiveInitialFocus,
    );
    return _DSheetKeyboardInsets(
      avoidKeyboard: avoidKeyboard,
      child: retainKeyboardInsets
          ? _DSheetRetainedKeyboardInsets(child: menu(onRetainedDismiss))
          : DSheetClose<void>(builder: (context, close) => menu(close)),
    );
  }
  return _DSheetCurves(
    animation: presentation.animation,
    // Matches the backdrop _sheetLayout draws for full-height sheets.
    opaque:
        presentation.modal &&
        fillAvailableHeight &&
        variant != DSheetVariant.page,
    page: variant == DSheetVariant.page,
    recoversKeyboardOnClose:
        presentation.modal &&
        requestedSide == DSheetSide.bottom &&
        !retainKeyboardInsets,
    covering: covering,
    routePull: routePull,
    readerIdentity:
        retainKeyboardInsets &&
            variant == DSheetVariant.page &&
            Theme.of(context).platform == TargetPlatform.android
        ? presentation.content.key
        : null,
    builder: (context, popupCurve, backdropCurve, swipeProgress, swipeKey) =>
        _sheetLayout(
          context,
          presentation,
          popupCurve,
          backdropCurve,
          swipeProgress,
          swipeKey,
          requestedSide,
          maxWidth,
          width,
          inset,
          animateSize,
          fillAvailableHeight,
          extendBehindKeyboard,
          dismissOnSwipe,
          variant: variant,
          topBottomMaxWidth: topBottomMaxWidth,
          expandUnderStatusBar: expandUnderStatusBar,
          avoidKeyboard: avoidKeyboard,
          retainKeyboardInsets: retainKeyboardInsets,
          onRetainedDismiss: onRetainedDismiss,
          onRetainedSwipeDismissRequested: onRetainedSwipeDismissRequested,
          underlay: underlay,
        ),
  );
}

Widget _sheetPageBackdrop(
  BuildContext context,
  Animation<double> popupCurve,
  ValueNotifier<double> swipeProgress,
  Widget? underlay, {
  bool covered = true,
  double? opaqueContentTop,
  GlobalKey<_DSheetSwipeDismissState>? swipeKey,
}) {
  final animate = !MediaQuery.disableAnimationsOf(context);
  final android = Theme.of(context).platform == TargetPlatform.android;
  final rise = context.dependOnInheritedWidgetOfExactType<DSheetRiseScope>();
  final radius = DSheetViewport.pageBorderRadius(context);
  final topCorner = math.max(radius.topLeft.y, radius.topRight.y);
  final bottomCorner = math.max(radius.bottomLeft.y, radius.bottomRight.y);
  return AnimatedBuilder(
    animation: Listenable.merge([popupCurve, swipeProgress]),
    child: ExcludeFocus(
      excluding: covered,
      child: ExcludeSemantics(
        excluding: covered,
        child: DPageHeaderHost.exclude(
          excluding: covered,
          child: IgnorePointer(
            ignoring: covered,
            child: ClipRect(child: underlay ?? const SizedBox.expand()),
          ),
        ),
      ),
    ),
    builder: (context, child) {
      final visible =
          !covered || popupCurve.value < 1 || swipeProgress.value > 0;
      final depth = covered && animate
          ? popupCurve.value * (1 - swipeProgress.value)
          : 0.0;
      final offset = swipeKey?.currentState?._offset ?? 0;
      // The moving page paints opaque. Once its bottom corners are offscreen,
      // its top edge and corners bound the backdrop that can still be seen.
      final visibleHeight =
          android &&
              depth > 0 &&
              popupCurve.value == 1 &&
              offset > bottomCorner + 1
          ? offset + (rise?.overlap ?? 0) + topCorner + 1
          : null;
      return Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: !covered,
          child: _DSheetBackgroundMotion(
            depth: depth,
            rounded: covered,
            visibleHeight: visibleHeight,
            opaqueContentTop: opaqueContentTop,
            child: child!,
          ),
        ),
      );
    },
  );
}

Widget _sheetLayout(
  BuildContext context,
  DDialogPresentation presentation,
  Animation<double> popupCurve,
  Animation<double> backdropCurve,
  ValueNotifier<double> swipeProgress,
  GlobalKey<_DSheetSwipeDismissState> swipeKey,
  DSheetSide requestedSide,
  double maxWidth,
  double? width,
  bool inset,
  bool animateSize,
  bool fillAvailableHeight,
  bool extendBehindKeyboard,
  bool dismissOnSwipe, {
  DSheetVariant variant = DSheetVariant.standard,
  double? topBottomMaxWidth,
  bool avoidKeyboard = true,
  bool expandUnderStatusBar = false,
  bool retainKeyboardInsets = false,
  VoidCallback? onRetainedDismiss,
  VoidCallback? onRetainedSwipeDismissRequested,
  Widget? underlay,
  bool paintPageBackdrop = true,
}) {
  final page = variant == DSheetVariant.page;
  final animate = !MediaQuery.disableAnimationsOf(context);
  final side = requestedSide.resolve(Directionality.of(context));
  final mobile = DControlStyle.isTouch(context);
  final slideFromBottom = page || (mobile && side == DSheetSide.bottom);
  final opaqueBackdrop =
      fillAvailableHeight && (!mobile || retainKeyboardInsets);
  final background = DTokens.of(context).background.withValues(alpha: 1);
  // An opaque canvas separates the settled full-height sheet from its host.
  final backdropColor = Color.lerp(
    background,
    Colors.black,
    Theme.of(context).brightness == Brightness.dark ? .32 : .12,
  )!;
  Widget backdrop = page
      ? const SizedBox.expand()
      : opaqueBackdrop
      ? presentation.buildBackdrop(color: backdropColor)
      : presentation.buildBackdrop();
  if (animate && !page && (!opaqueBackdrop || retainKeyboardInsets)) {
    backdrop = FadeTransition(
      opacity: fillAvailableHeight ? popupCurve : backdropCurve,
      child: backdrop,
    );
  }
  if (page) {
    if (paintPageBackdrop) {
      backdrop = _sheetPageBackdrop(
        context,
        popupCurve,
        swipeProgress,
        underlay,
        swipeKey: retainKeyboardInsets ? swipeKey : null,
      );
    }
  } else {
    backdrop = ValueListenableBuilder<double>(
      valueListenable: swipeProgress,
      builder: (context, progress, child) =>
          Opacity(opacity: 1 - progress, child: child),
      child: backdrop,
    );
  }

  final beginOffset = switch (side) {
    DSheetSide.center => const Offset(0, 40),
    DSheetSide.top => const Offset(0, -40),
    DSheetSide.right => const Offset(40, 0),
    DSheetSide.bottom => const Offset(0, 40),
    DSheetSide.left => const Offset(-40, 0),
    _ => throw StateError('Sheet side was not resolved.'),
  };
  final viewportBottom =
      !extendBehindKeyboard &&
      side == DSheetSide.bottom &&
      (mobile || inset && variant == DSheetVariant.menu);
  final followsViewport =
      viewportBottom || (mobile && side == DSheetSide.bottom);
  final view = View.of(context);
  final end = DMobileDockGeometry(
    foot: viewportBottom
        ? math.max(
            MediaQuery.viewPaddingOf(context).bottom,
            retainKeyboardInsets
                ? 0
                : view.viewPadding.bottom / view.devicePixelRatio,
          )
        : 0,
  );
  Widget popup = Builder(
    builder: (context) {
      final overKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      final content = viewportBottom
          ? Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: MediaQuery.paddingOf(
                    context,
                  ).copyWith(bottom: overKeyboard ? 0 : end.foot),
                ),
                child: presentation.content,
              ),
            )
          : inset && !extendBehindKeyboard
          ? Builder(
              builder: (context) => MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: presentation.content,
              ),
            )
          : presentation.content;
      Widget withCorners(BorderRadius? corners) => _DSheetSideScope(
        side: side,
        inset: inset,
        menuFootCorners: corners,
        fillAvailableHeight: fillAvailableHeight,
        extendBehindKeyboard: extendBehindKeyboard,
        child: extendBehindKeyboard
            ? Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  removeTop: !expandUnderStatusBar,
                  child: content,
                ),
              )
            : fillAvailableHeight && !viewportBottom
            ? MediaQuery.removeViewInsets(
                context: context,
                removeBottom: true,
                child: Builder(
                  builder: (context) => MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: content,
                  ),
                ),
              )
            : content,
      );
      return withCorners(followsViewport ? _sheetBottomCorners(context) : null);
    },
  );
  if (page) {
    popup = AnimatedBuilder(
      animation: Listenable.merge([popupCurve, swipeProgress]),
      builder: (context, child) => _DSheetPageMotionScope(
        moving: popupCurve.value < 1 || swipeProgress.value > 0,
        child: child!,
      ),
      child: popup,
    );
  }
  if (dismissOnSwipe && (mobile || page) && side == DSheetSide.bottom) {
    if (presentation.modal) {
      // The backdrop owns outside gestures; the sheet keeps its own bounds.
      // Forward to the same motion owner so threshold, cancellation and exit
      // velocity agree with a drag begun on the sheet itself. Pointer cancel
      // restores the sheet before an accepted drag emits its end callback.
      backdrop = Listener(
        onPointerDown: (event) => swipeKey.currentState?._onPointerDown(event),
        onPointerMove: (event) => swipeKey.currentState?._onPointerMove(event),
        onPointerUp: (event) => swipeKey.currentState?._onPointerUp(event),
        onPointerCancel: (event) =>
            swipeKey.currentState?._onPointerCancel(event),
        child: GestureDetector(
          excludeFromSemantics: true,
          supportedDevices: const {PointerDeviceKind.touch},
          onVerticalDragStart: (_) => swipeKey.currentState?._start(),
          onVerticalDragUpdate: (details) =>
              swipeKey.currentState?._update(details.delta.dy),
          onVerticalDragEnd: (details) =>
              swipeKey.currentState?._finish(details.primaryVelocity ?? 0),
          onVerticalDragCancel: () =>
              swipeKey.currentState?._finish(0, cancelled: true),
          child: backdrop,
        ),
      );
    }
    final content = popup;
    Widget swipe(VoidCallback? close, {bool retained = false}) =>
        _DSheetSwipeDismiss(
          key: swipeKey,
          onDismiss: close,
          onDismissRequested: retained ? onRetainedSwipeDismissRequested : null,
          retained: retained,
          routeAnimation: presentation.animation,
          popupCurve: popupCurve,
          swipeProgress: swipeProgress,
          page: page,
          child: content,
        );
    popup = onRetainedDismiss != null || onRetainedSwipeDismissRequested != null
        ? swipe(onRetainedDismiss, retained: true)
        : DSheetClose<void>(builder: (context, close) => swipe(close));
  } else {
    popup = _DSheetMotion(
      curve: popupCurve,
      beginOffset: beginOffset,
      scale: fillAvailableHeight,
      slideFromBottom: slideFromBottom,
      child: popup,
    );
  }

  final layout = LayoutBuilder(
    builder: (context, bounds) {
      if (page) {
        return Stack(fit: StackFit.expand, children: [backdrop, popup]);
      }
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final margin = viewportBottom
          ? 0.0
          : inset
          ? variant == DSheetVariant.menu
                ? 6.0
                : DSpacing.md
          : 0.0;
      // A trigger inside SafeArea can capture a MediaQuery with its top padding
      // consumed, even though the overlay route covers the whole screen.
      final safeTop = math.max(
        MediaQuery.paddingOf(context).top,
        view.viewPadding.top / view.devicePixelRatio,
      );
      // Inset surfaces float above the device's bottom corners. The opening
      // control may already have consumed this padding inside a SafeArea.
      final safeBottom = viewportBottom
          ? 0.0
          : inset && !extendBehindKeyboard
          ? math.max(
              MediaQuery.viewPaddingOf(context).bottom,
              view.viewPadding.bottom / view.devicePixelRatio,
            )
          : 0.0;
      final pickerTop = math.max(safeTop + DSpacing.xl, bounds.maxHeight * .11);
      final availableWidth = (bounds.maxWidth - margin * 2).clamp(
        0.0,
        double.infinity,
      );
      final panelWidth = width == null
          ? availableWidth < 640
                ? availableWidth * .75
                : (availableWidth * .75).clamp(0, maxWidth).toDouble()
          : width.clamp(0, maxWidth).clamp(0, availableWidth).toDouble();
      final horizontal = side.isHorizontal;
      final topBottomWidth = !horizontal && topBottomMaxWidth != null
          ? topBottomMaxWidth.clamp(0.0, availableWidth).toDouble()
          : null;
      final positioned = AnimatedPositioned(
        duration: Duration.zero,
        curve: Curves.easeOutCubic,
        left: topBottomWidth != null
            ? (bounds.maxWidth - topBottomWidth) / 2
            : side == DSheetSide.center
            ? (bounds.maxWidth - panelWidth) / 2
            : side == DSheetSide.right
            ? null
            : margin,
        right:
            topBottomWidth != null ||
                side == DSheetSide.left ||
                side == DSheetSide.center
            ? null
            : margin,
        top: extendBehindKeyboard
            ? (expandUnderStatusBar ? 0 : safeTop + DSpacing.sm)
            : fillAvailableHeight
            ? pickerTop
            : side == DSheetSide.bottom
            ? null
            : margin,
        bottom: viewportBottom
            ? 0.0
            : fillAvailableHeight
            ? (extendBehindKeyboard ? 0.0 : math.max(keyboard, safeBottom)) +
                  margin
            : side == DSheetSide.top
            ? null
            : margin + safeBottom,
        width: horizontal ? panelWidth : topBottomWidth,
        child:
            viewportBottom ||
                variant == DSheetVariant.menu && side == DSheetSide.bottom
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    0,
                    bounds.maxHeight -
                        (extendBehindKeyboard && expandUnderStatusBar
                            ? 0
                            : safeTop + DSpacing.sm) -
                        safeBottom -
                        margin,
                  ),
                ),
                child: popup,
              )
            : popup,
      );
      return Stack(
        children: [
          Positioned.fill(child: backdrop),
          positioned,
        ],
      );
    },
  );
  final retainedLayout = retainKeyboardInsets
      ? _DSheetRetainedKeyboardInsets(
          waitForKeyboardRestore: page || extendBehindKeyboard,
          child: layout,
        )
      : layout;
  // Reading pages use their host's remaining inset. Restoring the raw view
  // inset after a Scaffold has resized would reserve the keyboard twice.
  return !page && (fillAvailableHeight || viewportBottom || !avoidKeyboard)
      ? _DSheetKeyboardInsets(
          avoidKeyboard: avoidKeyboard,
          child: retainedLayout,
        )
      : retainedLayout;
}

class _DSheetMotion extends StatelessWidget {
  const _DSheetMotion({
    required this.curve,
    required this.beginOffset,
    required this.scale,
    this.slideFromBottom = false,
    required this.child,
  });

  final Animation<double> curve;
  final Offset beginOffset;
  final bool scale;
  final bool slideFromBottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    if (slideFromBottom) {
      return AnimatedBuilder(
        animation: curve,
        child: child,
        builder: (context, child) => FractionalTranslation(
          translation: Offset(0, 1 - curve.value),
          child: child,
        ),
      );
    }
    final motion = AnimatedBuilder(
      animation: curve,
      child: scale
          ? ScaleTransition(
              scale: Tween<double>(begin: .97, end: 1).animate(curve),
              child: child,
            )
          : child,
      builder: (context, child) => Transform.translate(
        offset: Offset.lerp(beginOffset, Offset.zero, curve.value)!,
        child: child,
      ),
    );
    return FadeTransition(opacity: curve, child: motion);
  }
}

const _sheetDismissFraction = .3;

double _sheetSwipeExitDuration(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.android ? .2 : .32;

// Start the exit at the release velocity and accelerate slow swipes to finish
// within the requested duration; faster swipes retain their speed.
class _DSheetDismissSimulation extends Simulation {
  _DSheetDismissSimulation(
    this.distance,
    this.velocity,
    this.initialValue, {
    this.endValue = 0,
    required double duration,
  }) : acceleration = math.max(
         0,
         2 * (distance - velocity * duration) / (duration * duration),
       );

  final double distance;
  final double velocity;
  final double initialValue;
  final double endValue;
  final double acceleration;

  double _progress(double time) =>
      (velocity * time + acceleration * time * time / 2) / distance;

  @override
  double x(double time) =>
      initialValue + (endValue - initialValue) * _progress(time).clamp(0, 1);

  @override
  double dx(double time) =>
      (endValue - initialValue) * (velocity + acceleration * time) / distance;

  @override
  bool isDone(double time) => _progress(time) >= 1;
}

/// Connects a stationary [DSheetDragRegion] to the active reading page.
///
/// Wrap the frame containing both the header and its [DSheetViewport]. Only
/// visible viewport sheets can report dismissal progress. Page sheets also
/// let a stationary header drive the drag.
class DSheetDragScope extends StatefulWidget {
  const DSheetDragScope({super.key, required this.child});

  final Widget child;

  static void reportTopBar(BuildContext context, double extent) => context
      .getInheritedWidgetOfExactType<_DSheetDragHost>()
      ?.owner
      ._reportTopBar(extent);

  static double topBarExtentOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
          ?.barExtent ??
      0;

  static ValueListenable<double>? dismissProgressOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
          ?.owner
          ._pullProgress;

  @override
  State<DSheetDragScope> createState() => _DSheetDragScopeState();
}

abstract interface class _DSheetDismissMotion {
  Listenable get _dismissProgressChanges;
  double get _dismissProgress;
}

class _DSheetDragScopeState extends State<DSheetDragScope> {
  double _barExtent = 0;
  double _pendingBarExtent = 0;
  bool _barScheduled = false;
  void _reportTopBar(double extent) {
    _pendingBarExtent = extent;
    if (_barScheduled || _barExtent == extent) return;
    _barScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _barScheduled = false;
      if (mounted && _barExtent != _pendingBarExtent) {
        setState(() => _barExtent = _pendingBarExtent);
      }
    });
  }

  final _pullProgress = ValueNotifier(0.0);
  final _backdropPull = ValueNotifier(0.0);
  final _pageEdge = ValueNotifier(0.0);

  @override
  void dispose() {
    _pageEdge.dispose();
    _pullProgress.dispose();
    _backdropPull.dispose();
    super.dispose();
  }

  _DSheetDismissMotion? _sheet;
  bool _scheduled = false;

  void _attach(_DSheetDismissMotion sheet) {
    if (identical(_sheet, sheet)) return;
    _sheet = sheet;
    _publish();
  }

  void _detach(_DSheetDismissMotion sheet) {
    if (!identical(_sheet, sheet)) return;
    _sheet = null;
    _publish();
  }

  void _reportProgress(_DSheetDismissMotion sheet) {
    if (!identical(_sheet, sheet)) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _publish();
      return;
    }
    _syncProgress();
  }

  void _syncProgress() {
    final pull = _sheet?._dismissProgress ?? 0.0;
    _pullProgress.value = (pull / .4).clamp(0, 1);
    _backdropPull.value = pull;
  }

  void _publish() {
    if (_scheduled) return;
    _scheduled = true;
    // Sheets attach during build and detach during unmounting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) {
        _syncProgress();
        setState(() {});
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => _DSheetPageCorners(
    child: _DSheetDragHost(
      owner: this,
      swipe: switch (_sheet) {
        _DSheetSwipeDismissState swipe when swipe.widget.page => swipe,
        _ => null,
      },
      barExtent: _barExtent,
      child: widget.child,
    ),
  );
}

class _DSheetDragHost extends InheritedWidget {
  const _DSheetDragHost({
    required this.owner,
    required this.swipe,
    required this.barExtent,
    required super.child,
  });

  final double barExtent;
  final _DSheetDragScopeState owner;
  final _DSheetSwipeDismissState? swipe;

  @override
  bool updateShouldNotify(_DSheetDragHost oldWidget) =>
      owner != oldWidget.owner ||
      swipe != oldWidget.swipe ||
      barExtent != oldWidget.barExtent;
}

/// A visible sheet region that drags the sheet independently of body scrolling.
///
/// Wrap a pinned header to allow dismissal even when its scrollable ancestor
/// is away from the top. In sheets without swipe dismissal this is inert.
class DSheetDragRegion extends StatelessWidget {
  const DSheetDragRegion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menuScope = context
        .dependOnInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>();
    if (menuScope != null) {
      final menu = menuScope.menu;
      return Semantics(
        button: menuScope.canCollapse,
        label: menuScope.canCollapse
            ? (menuScope.expanded ? context.l10n.collapse : context.l10n.expand)
            : null,
        onTap: menuScope.canCollapse ? menu._toggle : null,
        child: GestureDetector(
          onTap: menuScope.canCollapse ? menu._toggle : null,
          supportedDevices: const {PointerDeviceKind.touch},
          onVerticalDragStart: (_) => menu._start(),
          onVerticalDragUpdate: (details) => menu._update(details.delta.dy),
          onVerticalDragEnd: (details) =>
              menu._finish(details.primaryVelocity ?? 0),
          onVerticalDragCancel: () => menu._finish(0, cancelled: true),
          child: child,
        ),
      );
    }
    final localSwipe = context
        .dependOnInheritedWidgetOfExactType<_DSheetSwipeScope>()
        ?.swipe;
    final host = context.dependOnInheritedWidgetOfExactType<_DSheetDragHost>();
    final swipe = localSwipe ?? host?.swipe;
    if (swipe == null && host == null) return child;
    return _DSheetDragHandle(
      swipe: swipe,
      external: localSwipe == null,
      child: child,
    );
  }
}

class _DSheetDragHandle extends StatefulWidget {
  const _DSheetDragHandle({
    required this.swipe,
    required this.external,
    required this.child,
  });

  final _DSheetSwipeDismissState? swipe;
  final bool external;
  final Widget child;

  @override
  State<_DSheetDragHandle> createState() => _DSheetDragHandleState();
}

class _DSheetDragHandleState extends State<_DSheetDragHandle> {
  _DSheetSwipeDismissState? _target;
  int? _pointer;
  bool _finished = false;

  void _dispatch(void Function(_DSheetSwipeDismissState) action) {
    final target = _target;
    if (target != null && target.mounted) action(target);
  }

  void _claim(PointerEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _target = widget.swipe;
    _finished = false;
    _dispatch((target) => target._claimHandlePointer(event));
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (widget.external) {
      _dispatch((target) {
        if (event is PointerCancelEvent) {
          target._onPointerCancel(event);
        } else if (event is PointerUpEvent) {
          target._onPointerUp(event);
        } else if (event is PointerPanZoomEndEvent) {
          target._onPanZoomEnd(event);
        }
      });
    }
    _pointer = null;
    // The recognizer can deliver its end after this pointer-up listener.
    // Keep the original target until both pointer and recognizer have ended.
    if (_finished) _target = null;
  }

  void _finish(double velocity, {bool cancelled = false}) {
    _dispatch((target) => target._finish(velocity, cancelled: cancelled));
    _finished = true;
    if (_pointer == null) _target = null;
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.swipe?.widget.page ?? true;
    final enabled = widget.swipe != null;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _claim,
      onPointerPanZoomStart: page ? _claim : null,
      onPointerMove: widget.external
          ? (event) => _dispatch((target) => target._onPointerMove(event))
          : null,
      onPointerUp: _release,
      onPointerCancel: _release,
      onPointerPanZoomUpdate: widget.external
          ? (event) => _dispatch((target) => target._onPanZoomUpdate(event))
          : null,
      onPointerPanZoomEnd: _release,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // Dragging the header is a pointer shortcut for the sheet's own back
        // action. As semantics it would add scroll actions to whatever the
        // header shows, such as the forum's logo.
        excludeFromSemantics: true,
        supportedDevices: page
            ? const {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
              }
            : const {PointerDeviceKind.touch},
        onVerticalDragStart: !enabled
            ? null
            : (_) => _dispatch((target) => target._start()),
        onVerticalDragUpdate: !enabled
            ? null
            : (details) =>
                  _dispatch((target) => target._update(details.delta.dy)),
        onVerticalDragEnd: !enabled
            ? null
            : (details) => _finish(details.primaryVelocity ?? 0),
        onVerticalDragCancel: !enabled
            ? null
            : () => _finish(0, cancelled: true),
        child: widget.child,
      ),
    );
  }
}

class _DSheetSwipeScope extends InheritedWidget {
  const _DSheetSwipeScope({required this.swipe, required super.child});

  final _DSheetSwipeDismissState swipe;

  @override
  bool updateShouldNotify(_DSheetSwipeScope oldWidget) =>
      swipe != oldWidget.swipe;
}

class _DSheetDragPhysics extends ScrollPhysics {
  const _DSheetDragPhysics({
    required this.consume,
    required this.stopMomentum,
    super.parent,
  });

  final double Function(ScrollMetrics, double) consume;
  final bool Function() stopMomentum;

  @override
  _DSheetDragPhysics applyTo(ScrollPhysics? ancestor) => _DSheetDragPhysics(
    consume: consume,
    stopMomentum: stopMomentum,
    parent: buildParent(ancestor),
  );

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final remaining = consume(position, offset);
    // BouncingScrollPhysics expects a nonzero offset. A drag fully consumed
    // by the sheet has nothing left to send to the content viewport.
    return remaining == 0
        ? 0
        : super.applyPhysicsToUserOffset(position, remaining);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => super.createBallisticSimulation(
    position,
    position.axis == Axis.vertical && stopMomentum() ? 0 : velocity,
  );
}

class _DSheetDragScrollBehavior extends ScrollBehavior {
  const _DSheetDragScrollBehavior(
    this.delegate,
    this.consume,
    this.stopMomentum,
  );

  final ScrollBehavior delegate;
  final double Function(ScrollMetrics, double) consume;
  final bool Function() stopMomentum;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => _DSheetDragPhysics(
    consume: consume,
    stopMomentum: stopMomentum,
    parent: delegate.getScrollPhysics(context),
  );

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => delegate.buildScrollbar(context, child, details);

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => delegate.buildOverscrollIndicator(context, child, details);

  @override
  Set<PointerDeviceKind> get dragDevices => delegate.dragDevices;

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      delegate.pointerAxisModifiers;

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) =>
      delegate.velocityTrackerBuilder(context);

  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) =>
      delegate.getMultitouchDragStrategy(context);

  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(
    BuildContext context,
  ) => delegate.getKeyboardDismissBehavior(context);

  @override
  TargetPlatform getPlatform(BuildContext context) =>
      delegate.getPlatform(context);

  @override
  bool shouldNotify(_DSheetDragScrollBehavior oldDelegate) =>
      delegate != oldDelegate.delegate ||
      consume != oldDelegate.consume ||
      stopMomentum != oldDelegate.stopMomentum;
}

class _DSheetSwipeDismiss extends StatefulWidget {
  const _DSheetSwipeDismiss({
    super.key,
    required this.onDismiss,
    this.onDismissRequested,
    required this.retained,
    required this.routeAnimation,
    required this.popupCurve,
    required this.swipeProgress,
    this.page = false,
    required this.child,
  });

  final VoidCallback? onDismiss;
  final VoidCallback? onDismissRequested;
  final bool retained;
  final Animation<double> routeAnimation;
  final Animation<double> popupCurve;
  final ValueNotifier<double> swipeProgress;
  final bool page;
  final Widget child;

  @override
  State<_DSheetSwipeDismiss> createState() => _DSheetSwipeDismissState();
}

enum _DSheetPointerOwner { sheet, content, handle }

class _DSheetSwipeDismissState extends State<_DSheetSwipeDismiss>
    with SingleTickerProviderStateMixin
    implements _DSheetDismissMotion {
  late final _travel = AnimationController.unbounded(vsync: this);
  int? _pointer;
  _DSheetPointerOwner _pointerOwner = _DSheetPointerOwner.sheet;
  PointerEvent? _contentSignal;
  VelocityTracker? _velocity;
  BuildContext? _scrollOrigin;
  bool _readerPull = false;
  bool _dragging = false;
  bool _exiting = false;
  bool _swipeIntercepted = false;
  final _exit = _DSheetExitLifecycle<_DSheetSwipeExitGeometry>();
  double _swipeExtent = 1;
  final _scrollPositions = <ScrollPosition, BuildContext>{};
  Timer? _wheelEnd;
  bool _wheeling = false;
  DateTime? _wheelSpentUntil;
  Timer? _wheelPause;
  bool _wheelFromTop = false;
  _DSheetDragScopeState? _dragOwner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner =
        widget.retained &&
            TickerMode.valuesOf(context).enabled &&
            (ModalRoute.isCurrentOf(context) ?? true)
        ? context.dependOnInheritedWidgetOfExactType<_DSheetDragHost>()?.owner
        : null;
    if (owner == _dragOwner) return;
    _dragOwner?._detach(this);
    _dragOwner = owner;
    owner?._attach(this);
  }

  void _rememberScroll(BuildContext? origin) {
    if (!widget.page || origin == null) return;
    final scrollable = Scrollable.maybeOf(origin, axis: Axis.vertical);
    if (scrollable != null) _scrollPositions[scrollable.position] = origin;
  }

  bool _atTop(Offset point) {
    _scrollPositions.removeWhere((_, origin) => !origin.mounted);
    for (final entry in _scrollPositions.entries) {
      final box = entry.value.findRenderObject();
      if (box is RenderBox &&
          box.hasSize &&
          box.size.contains(box.globalToLocal(point)) &&
          entry.key.hasPixels &&
          entry.key.pixels > entry.key.minScrollExtent) {
        return false;
      }
    }
    return true;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!widget.page ||
        event is! PointerScrollEvent ||
        event.scrollDelta.dy.abs() < event.scrollDelta.dx.abs() ||
        _exiting ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final now = DateTime.now();
    if (_wheelPause == null) _wheelFromTop = _atTop(event.position);
    _wheelPause?.cancel();
    _wheelPause = Timer(const Duration(milliseconds: 200), () {
      _wheelPause = null;
    });
    if (identical(event.original ?? event, _contentSignal)) {
      _contentSignal = null;
      return;
    }
    final spent = _wheelSpentUntil;
    if (spent != null && now.isBefore(spent)) return;
    if (!_wheeling && (event.scrollDelta.dy >= 0 || !_wheelFromTop)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_wheeling) _start();
      _wheeling = true;
      _update(-event.scrollDelta.dy);
      _wheelEnd?.cancel();
      _wheelEnd = Timer(const Duration(milliseconds: 140), () {
        _wheeling = false;
        _wheelSpentUntil = DateTime.now().add(
          const Duration(milliseconds: 300),
        );
        _finish(0);
      });
    });
  }

  void _onPanZoomStart(PointerPanZoomStartEvent event) {
    if (_exiting || _pointer != null) return;
    _pointer = event.pointer;
    _readerPull = false;
    _pointerOwner = _DSheetPointerOwner.sheet;
    _velocity = VelocityTracker.withKind(PointerDeviceKind.trackpad)
      ..addPosition(event.timeStamp, Offset.zero);
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (event.pointer == _pointer) {
      _velocity?.addPosition(event.timeStamp, event.pan);
    }
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent event) {
    if (event.pointer != _pointer) return;
    if (_readerPull) {
      _finish(_velocity?.getVelocity().pixelsPerSecond.dy ?? 0);
    }
    _pointer = null;
    _pointerOwner = _DSheetPointerOwner.sheet;
    _velocity = null;
  }

  double get _offset {
    final geometry = _exit.geometry;
    return geometry == null
        ? _travel.value
        : geometry.origin +
              geometry.simulation.distance *
                  (1 -
                      widget.routeAnimation.value /
                          geometry.simulation.initialValue);
  }

  @override
  Listenable get _dismissProgressChanges => widget.swipeProgress;

  @override
  double get _dismissProgress => widget.swipeProgress.value;

  void _syncBackdrop() {
    widget.swipeProgress.value = (_offset / _swipeExtent).clamp(0, 1);
    _dragOwner?._reportProgress(this);
  }

  Simulation _beginDismissal(double velocity) {
    _travel.stop();
    final origin = _travel.value;
    final box = context.findRenderObject()! as RenderBox;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final top = box.localToGlobal(Offset.zero).dy + origin;
    _swipeExtent = math.max(1, viewportHeight - top + origin);
    final simulation = _DSheetDismissSimulation(
      math.max(1, viewportHeight - top),
      math.max(0, velocity),
      widget.routeAnimation.value,
      duration: _sheetSwipeExitDuration(context),
    );
    _exit.geometry = (
      origin: origin,
      curve: widget.popupCurve.value,
      simulation: simulation,
    );
    return simulation;
  }

  @override
  void initState() {
    super.initState();
    _travel.addListener(_syncBackdrop);
    widget.routeAnimation.addListener(_syncBackdrop);
    widget.routeAnimation.addStatusListener(_onRouteStatus);
  }

  @override
  void didUpdateWidget(_DSheetSwipeDismiss oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeAnimation == widget.routeAnimation) return;
    oldWidget.routeAnimation.removeListener(_syncBackdrop);
    oldWidget.routeAnimation.removeStatusListener(_onRouteStatus);
    widget.routeAnimation.addListener(_syncBackdrop);
    widget.routeAnimation.addStatusListener(_onRouteStatus);
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed) {
      // Controlled picker owners can forward a close over several frames.
      // Keep the drag offset when their route starts closing, even if the
      // fallback return animation has already been scheduled.
      _travel.stop();
    }
  }

  void _start() {
    if (_exiting ||
        _swipeIntercepted ||
        _pointerOwner == _DSheetPointerOwner.content) {
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    _swipeExtent = math.max(
      1,
      MediaQuery.sizeOf(context).height - box.localToGlobal(Offset.zero).dy,
    );
    _exit.detach();
    _travel.stop();
    _dragging = true;
  }

  void _update(double delta) {
    if (_exiting ||
        _swipeIntercepted ||
        _pointerOwner == _DSheetPointerOwner.content) {
      return;
    }
    _travel.value = math.max(0, _travel.value + delta);
    if (widget.onDismissRequested != null &&
        _travel.value >= _swipeExtent * _sheetDismissFraction) {
      _swipeIntercepted = true;
      _dragging = false;
      _scrollOrigin = null;
      _travel
        ..stop()
        ..value = 0;
      // Let the restored header lay out before its host opens an anchored menu.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDismissRequested?.call();
      });
    }
  }

  void _restore() {
    if (!mounted) return;
    _exit.releaseAfterRestore(
      _travel.animateTo(
        0,
        duration: DMotion.duration(
          context,
          widget.page ? const Duration(milliseconds: 280) : DMotion.change,
        ),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _dismissRetained(double velocity) {
    _exiting = true;
    void complete() {
      if (!mounted) return;
      widget.onDismiss?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _exiting = false;
        _restore();
      });
    }

    if (MediaQuery.disableAnimationsOf(context)) {
      complete();
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    final distance = math.max(
      1.0,
      MediaQuery.sizeOf(context).height -
          box.localToGlobal(Offset.zero).dy -
          _travel.value,
    );
    unawaited(
      _travel
          .animateWith(
            _DSheetDismissSimulation(
              distance,
              math.max(0, velocity),
              _travel.value,
              endValue: _travel.value + distance,
              duration: widget.page ? .2 : _sheetSwipeExitDuration(context),
            ),
          )
          .then<void>((_) => complete()),
    );
  }

  void _finish(double velocity, {bool cancelled = false}) {
    if (_swipeIntercepted) {
      _swipeIntercepted = false;
      return;
    }
    if (!_dragging) return;
    _dragging = false;
    _scrollOrigin = null;
    // Require a deliberate pull regardless of release speed. Measure against
    // the distance off-screen so opening the keyboard does not make the sheet
    // easier to dismiss; velocity only determines how an accepted exit moves.
    if (!cancelled &&
        (widget.page
            ? _travel.value > 120
            : _travel.value >= _swipeExtent * _sheetDismissFraction)) {
      if (widget.retained && widget.onDismiss != null) {
        _dismissRetained(velocity);
        return;
      }
      if (widget.retained) {
        _restore();
        return;
      }
      final route = ModalRoute.of(context);
      if (!MediaQuery.disableAnimationsOf(context) &&
          route is DOverlayRoute<dynamic, Object>) {
        _exit.attach(route, () => _beginDismissal(velocity));
      }
      widget.onDismiss?.call();
      // Controlled owners can decline the close request. Let their route
      // update before deciding whether the sheet needs to settle back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.routeAnimation.status != AnimationStatus.reverse &&
            widget.routeAnimation.status != AnimationStatus.dismissed) {
          _restore();
        }
      });
    } else {
      _restore();
    }
  }

  void _claimContentPointer(PointerEvent event) =>
      _claimPointer(event, _DSheetPointerOwner.content);

  void _claimHandlePointer(PointerEvent event) =>
      _claimPointer(event, _DSheetPointerOwner.handle);

  void _claimPointer(PointerEvent event, _DSheetPointerOwner owner) {
    if (_exiting ||
        _dragging ||
        (event is PointerPanZoomStartEvent && !widget.page) ||
        (_pointer != null && _pointer != event.pointer) ||
        (_pointer == event.pointer &&
            _pointerOwner == _DSheetPointerOwner.handle)) {
      return;
    }
    _pointer = event.pointer;
    _pointerOwner = owner;
    _readerPull = false;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(
        event.timeStamp,
        event is PointerPanZoomStartEvent ? Offset.zero : event.position,
      );
  }

  void _claimContentSignal(PointerSignalEvent event) {
    if (widget.page && !_wheeling && event is PointerScrollEvent) {
      _contentSignal = event.original ?? event;
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_exiting || _pointer != null || event.kind != PointerDeviceKind.touch) {
      return;
    }
    _pointer = event.pointer;
    _readerPull = false;
    _pointerOwner = _DSheetPointerOwner.sheet;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer == _pointer) {
      _velocity?.addPosition(event.timeStamp, event.position);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    if (_readerPull || _scrollOrigin != null || _swipeIntercepted) {
      _finish(_velocity?.getVelocity().pixelsPerSecond.dy ?? 0);
    }
    _pointer = null;
    _pointerOwner = _DSheetPointerOwner.sheet;
    _velocity = null;
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _finish(0, cancelled: true);
    _pointer = null;
    _pointerOwner = _DSheetPointerOwner.sheet;
    _velocity = null;
  }

  double _consumePageDrag(ScrollMetrics metrics, double delta) {
    if (_pointer == null ||
        _pointerOwner != _DSheetPointerOwner.sheet ||
        metrics.axisDirection != AxisDirection.down ||
        _exiting) {
      return delta;
    }
    if (!_readerPull) {
      // Only a fresh downward drag at the top belongs to the page sheet.
      if (metrics.pixels > metrics.minScrollExtent || delta < 0) {
        _pointerOwner = _DSheetPointerOwner.content;
        return delta;
      }
      if (delta == 0) return delta;
      _start();
      _readerPull = true;
    }
    _update(delta);
    return 0;
  }

  bool _stopReaderMomentum() => _readerPull;

  bool _onScroll(ScrollNotification notification) {
    _rememberScroll(notification.context);
    if (widget.page ||
        _exiting ||
        _swipeIntercepted ||
        _pointer == null ||
        _pointerOwner == _DSheetPointerOwner.content ||
        notification.metrics.axisDirection != AxisDirection.down ||
        (_scrollOrigin != null && _scrollOrigin != notification.context)) {
      return false;
    }
    final details = switch (notification) {
      OverscrollNotification(:final dragDetails) => dragDetails,
      ScrollUpdateNotification(:final dragDetails) => dragDetails,
      _ => null,
    };
    if (details == null) return false;
    if (_scrollOrigin != null) {
      // Once scrolling reaches an edge, track the finger like a header drag.
      // Applying bouncing-scroll resistance here would swallow the handoff.
      _update(details.delta.dy);
      return false;
    }

    double delta = 0;
    if (notification is OverscrollNotification) {
      delta = notification.overscroll;
    } else if (notification is ScrollUpdateNotification) {
      // Bouncing physics move outside the range instead of reporting an
      // OverscrollNotification. Transfer only movement beyond the edge.
      final pixels = notification.metrics.pixels;
      final minimum = notification.metrics.minScrollExtent;
      final previous = pixels - (notification.scrollDelta ?? 0);
      delta = math.max(0, minimum - previous) - math.max(0, minimum - pixels);
    }
    final atTop =
        notification.metrics.pixels <= notification.metrics.minScrollExtent;
    if (atTop && delta < 0 && details.delta.dy > 0) {
      if (!_dragging) _start();
      _scrollOrigin = notification.context;
      _update(delta.abs());
    }
    return false;
  }

  @override
  void dispose() {
    _dragOwner?._detach(this);
    _wheelEnd?.cancel();
    _wheelPause?.cancel();
    _exit.detach();
    widget.routeAnimation.removeListener(_syncBackdrop);
    widget.routeAnimation.removeStatusListener(_onRouteStatus);
    _travel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_travel, widget.routeAnimation]),
    builder: (context, child) {
      final geometry = _exit.geometry;
      return Transform.translate(
        offset: Offset(0, _offset),
        child: _DSheetMotion(
          curve: geometry == null
              ? widget.popupCurve
              : AlwaysStoppedAnimation(geometry.curve),
          beginOffset: const Offset(0, 40),
          scale: false,
          slideFromBottom: true,
          child: child!,
        ),
      );
    },
    child: Listener(
      onPointerSignal: widget.page ? _onPointerSignal : null,
      onPointerPanZoomStart: widget.page ? _onPanZoomStart : null,
      onPointerPanZoomUpdate: widget.page ? _onPanZoomUpdate : null,
      onPointerPanZoomEnd: widget.page ? _onPanZoomEnd : null,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: GestureDetector(
        supportedDevices: const {PointerDeviceKind.touch},
        onVerticalDragStart: (_) => _start(),
        onVerticalDragUpdate: (details) => _update(details.delta.dy),
        onVerticalDragEnd: (details) => _finish(details.primaryVelocity ?? 0),
        onVerticalDragCancel: () => _finish(0, cancelled: true),
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            _rememberScroll(notification.context);
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: _DSheetSwipeScope(
              swipe: this,
              child: SheetContentGestureScope(
                onPointer: _claimContentPointer,
                onSignal: _claimContentSignal,
                child: widget.page
                    ? ScrollConfiguration(
                        behavior: _DSheetDragScrollBehavior(
                          ScrollConfiguration.of(context),
                          _consumePageDrag,
                          _stopReaderMomentum,
                        ),
                        child: widget.child,
                      )
                    : widget.child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// Scaffold can consume the opening control's keyboard inset. Observe the view
// so a bottom sheet still resizes as the keyboard opens and closes, while
// preserving the caller's other MediaQuery overrides.
class _DSheetKeyboardInsets extends StatelessWidget {
  const _DSheetKeyboardInsets({required this.child, this.avoidKeyboard = true});

  final Widget child;
  final bool avoidKeyboard;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // The focused editor stays mounted when the sheet starts following the
    // keyboard. Replacing the ancestor structure would clear its text client.
    return MediaQuery.fromView(
      view: View.of(context),
      child: Builder(
        builder: (viewContext) => MediaQuery(
          data: media.copyWith(
            viewInsets: media.viewInsets.copyWith(
              bottom: avoidKeyboard
                  ? math.max(
                      media.viewInsets.bottom,
                      MediaQuery.viewInsetsOf(viewContext).bottom,
                    )
                  : 0,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Chrome revealed after an identity sheet expands beyond its resting card.
class DSheetExpandedChrome {
  const DSheetExpandedChrome({
    required this.start,
    required this.header,
    required this.footer,
  });

  /// The first point in the scroll view shown below the expanded header.
  final GlobalKey start;

  final Widget Function(BuildContext context, VoidCallback collapse) header;
  final Widget Function(BuildContext context, VoidCallback collapse) footer;

  static bool inHeader(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DSheetExpandedHeaderScope>() !=
      null;
}

class _DSheetExpandedHeaderScope extends InheritedWidget {
  const _DSheetExpandedHeaderScope({required super.child});

  @override
  bool updateShouldNotify(_DSheetExpandedHeaderScope oldWidget) => false;
}

/// The base-nova fixed-edge sheet surface.
class DSheetContent extends StatelessWidget {
  const DSheetContent({
    super.key,
    required this.children,
    this.side = DSheetSide.right,
    this.variant = DSheetVariant.standard,
    this.sizeToContent = true,
    this.keepFootInView = false,
    this.holdContentHeight = false,
    this.initiallyExpanded = false,
    this.contentLoading = false,
    this.restAt,
    this.expandedChrome,
    this.swipeHint,
    this.showCloseButton = true,
    this.card = false,
    this.semanticLabel,
    this.backgroundColor,
    this.headerImage,
    this.sidePanelMaxWidth = 384,
    this.sidePanelWidth,
    this.inset = false,
    this.scrollWholeSheet,
    this.slivers,
    this.topBottomMaxHeightFactor,
    this.fillAvailableHeight = false,
    this.extendBehindKeyboard = false,
    this.avoidKeyboard = true,
  }) : assert(!extendBehindKeyboard || fillAvailableHeight),
       assert(
         avoidKeyboard ||
             (side == DSheetSide.bottom &&
                 (variant == DSheetVariant.menu ||
                     variant == DSheetVariant.adaptiveMenu) &&
                 !fillAvailableHeight),
       ),
       assert(!keepFootInView || (sizeToContent && restAt == null)),
       assert(!holdContentHeight || keepFootInView),
       assert(slivers == null || scrollWholeSheet == true),
       assert(expandedChrome == null || (restAt != null && slivers != null)),
       assert(
         swipeHint == null || (restAt != null && scrollWholeSheet == true),
       ),
       assert(sidePanelMaxWidth > 0),
       assert(sidePanelWidth == null || sidePanelWidth > 0),
       assert(
         topBottomMaxHeightFactor == null ||
             (topBottomMaxHeightFactor > 0 && topBottomMaxHeightFactor <= 1),
       );

  final List<Widget> children;
  final DSheetVariant variant;

  /// Whether an adaptive menu follows the height of its content.
  ///
  /// False reserves a 55% opening viewport, including safe-area clearance,
  /// across loading and result changes. Pulling upward expands it; a visible
  /// keyboard uses the available viewport. Other sheet variants are unchanged.
  final bool sizeToContent;

  /// Keeps a footer in view at the lower detent of a content-sized menu.
  final bool keepFootInView;

  /// Holds the tallest content size reached during this adaptive menu visit.
  /// A keyboard or a smaller viewport can still constrain it.
  final bool holdContentHeight;

  /// Opens an adaptive menu fully or expands an open menu when requested.
  ///
  /// Content-sized menus fit their content up to the available viewport.
  /// Fixed-size menus fill that viewport. The lower detent stays removed until
  /// dismissal. Other sheet variants are unchanged.
  final bool initiallyExpanded;

  /// Remeasures an adaptive menu after asynchronous content finishes loading.
  ///
  /// This does not render a loading indicator or affect other sheet variants.
  final bool contentLoading;

  /// The content whose bottom defines an adaptive menu's lower detent.
  /// It remains clear of the bottom safe area; following content is revealed
  /// by raising the sheet and reaches the screen's foot once it is raised.
  /// The key must identify a laid-out descendant.
  final GlobalKey? restAt;
  final DSheetExpandedChrome? expandedChrome;

  /// What a pill floating over the foot of the resting sheet says is above.
  /// It fades as the sheet leaves its [restAt] line.
  final String? swipeHint;

  bool get _expandUnderStatusBar =>
      headerImage != null && (expandedChrome != null || extendBehindKeyboard);
  final DSheetSide side;
  final bool showCloseButton;

  /// Identity cards retain their own sizing inside menu-shaped sheets.
  final bool card;

  String get closeSemanticLabel => appL10n.close;
  final String? semanticLabel;

  /// The surface fill override.
  ///
  /// Defaults to [DTokens.panelBackground] for pages and menus, thinned by
  /// [DFrost.menu] for a menu that does not extend behind the keyboard;
  /// opaque [DTokens.background] for other full-height sheets; and
  /// [DTokens.surface] otherwise.
  final Color? backgroundColor;

  /// A menu banner behind its identity row and overlaid grab handle.
  /// The Native wash preserves legibility over light and dark artwork.
  final ImageProvider<Object>? headerImage;

  final double sidePanelMaxWidth;

  /// An exact side-panel width, clamped to [sidePanelMaxWidth] and the viewport.
  ///
  /// Null preserves Sheet's responsive 75% width and 384px desktop cap.
  final double? sidePanelWidth;

  /// Floats side and desktop surfaces inside the viewport with shared spacing.
  /// Phone bottom sheets fill the viewport's foot and keep safe-area padding
  /// inside their surface.
  final bool inset;

  /// Overrides automatic whole-surface scrolling at large text sizes.
  ///
  /// Null preserves the default. Set false only when a composed child owns a
  /// bounded scroll region while its surrounding header and footer stay fixed.
  final bool? scrollWholeSheet;

  /// Lazily built content that follows [children] in the whole-sheet scroll.
  ///
  /// Requires [scrollWholeSheet]. The sheet stays sized to its content. Pass an
  /// empty list until the content exists: the scroll view cannot change kind
  /// without losing [children]'s state. The lazy rows own their sizing.
  final List<Widget>? slivers;

  /// Optional cap used by long top and bottom compositions.
  final double? topBottomMaxHeightFactor;

  /// Whether the content fills the viewport above the keyboard.
  ///
  /// Phone bottom-sheet surfaces continue behind the keyboard.
  /// The top gap is at least 11% of the viewport and 24px below the safe area.
  /// [extendBehindKeyboard] instead lets the content own its keyboard avoidance
  /// and uses an 8px gap below the top safe area.
  final bool fillAvailableHeight;

  /// Whether a full-height sheet leaves keyboard avoidance to its content.
  ///
  /// The live bottom view inset remains available to the content, which must
  /// keep controls and scroll reveal bounds above it. Bottom safe-area padding
  /// is also content-owned. An edge-to-edge sheet has rounded top corners.
  final bool extendBehindKeyboard;

  /// Set to false for a compact bottom menu that takes focus from an editor
  /// and should slide in at the height it will have once the keyboard hides.
  final bool avoidKeyboard;

  @override
  Widget build(BuildContext context) {
    context
        .getInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>()
        ?.menu
        ._reportContentLoading(contentLoading);
    final tokens = DTokens.of(context);
    final inset = _DSheetSideScope.insetOf(context) ?? this.inset;
    final fillAvailableHeight =
        _DSheetSideScope.fillsAvailableHeightOf(context) ??
        this.fillAvailableHeight;
    final extendBehindKeyboard =
        _DSheetSideScope.extendsBehindKeyboardOf(context) ??
        this.extendBehindKeyboard;
    final resolved =
        _DSheetSideScope.maybeOf(context) ??
        side.resolve(Directionality.of(context));
    final fillsHeight = resolved.isHorizontal;
    final hasBody = children.any((child) => child is DSheetBody);
    final scrollWholeSheet =
        this.scrollWholeSheet ??
        ((fillsHeight || topBottomMaxHeightFactor != null) &&
            (MediaQuery.textScalerOf(context).scale(1) > 1.5 ||
                (topBottomMaxHeightFactor != null && !hasBody)));
    // Content raised from a rest detent scrolls under the home indicator; the
    // safe area becomes the end of the scroll instead of the end of the view.
    final scrollsThroughFoot = scrollWholeSheet && restAt != null;
    final overArtwork = headerImage != null;
    final page = variant == DSheetVariant.page;
    final menu =
        variant == DSheetVariant.menu || variant == DSheetVariant.adaptiveMenu;
    final phoneChoices =
        DControlStyle.isTouch(context) &&
        (menu || resolved == DSheetSide.bottom) &&
        !card &&
        !fillAvailableHeight;
    const handlePadding = EdgeInsets.only(top: 8, bottom: 10);
    const handleHeight = DSheetGrabMark.height;
    final swipe = context
        .dependOnInheritedWidgetOfExactType<_DSheetSwipeScope>()
        ?.swipe;
    final adaptive = context
        .dependOnInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>();
    final _DSheetDismissMotion? motion = adaptive?.menu ?? swipe;
    final mark = DSheetGrabMark(
      key: const ValueKey('sheet-drag-handle'),
      color: overArtwork
          ? Colors.white.withValues(alpha: .9)
          : variant == DSheetVariant.adaptiveMenu
          ? tokens.menuGrabMark.withValues(alpha: .5)
          : null,
    );
    final paddedMark = Padding(
      padding: handlePadding,
      child: motion == null
          ? mark
          : AnimatedBuilder(
              animation: motion._dismissProgressChanges,
              builder: (context, child) =>
                  Opacity(opacity: 1 - motion._dismissProgress, child: child),
              child: mark,
            ),
    );
    final dragOnly = swipe != null && adaptive == null;
    final handle = Center(
      child: DTouchTarget(
        child: DSheetDragRegion(
          // Keep the phone target inside the sheet. The translucent drag
          // listener still lets taps reach controls under the handle.
          child: dragOnly && DControlStyle.isTouch(context)
              ? SizedBox.square(
                  dimension: kDTouchTargetExtent,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: paddedMark,
                  ),
                )
              : paddedMark,
        ),
      ),
    );
    if (page) {
      final moving =
          context
              .dependOnInheritedWidgetOfExactType<_DSheetPageMotionScope>()
              ?.moving ??
          false;
      final color = backgroundColor ?? tokens.panelBackground;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        scopesRoute: true,
        label: semanticLabel,
        child: _DSheetPageCard(
          color: moving ? color.withValues(alpha: 1) : color,
          handle: swipe == null ? null : handle,
          children: children,
        ),
      );
    }
    final parts = <Widget>[];
    final first = children.firstOrNull;
    if (menu &&
        resolved == DSheetSide.bottom &&
        !showCloseButton &&
        first is DSheetHeader &&
        first.children.isEmpty &&
        first.leading == null &&
        first.trailing == null) {
      parts.add(SizedBox(height: handlePadding.vertical + handleHeight));
    }
    for (var index = 0; index < children.length; index++) {
      final original = children[index];
      final child = !phoneChoices || original is Spacer
          ? original
          : original is Flexible
          ? Flexible(
              flex: original.flex,
              fit: original.fit,
              child: DPhoneSheet(child: original.child),
            )
          : DPhoneSheet(child: original);
      if (index > 0 && children[index - 1] is! DSheetHeader) {
        parts.add(const SizedBox(height: DSpacing.lg));
      }
      if (original is DSheetBody && fillsHeight && !scrollWholeSheet) {
        parts.add(Expanded(child: child));
      } else if (original is DSheetBody &&
          topBottomMaxHeightFactor != null &&
          !scrollWholeSheet) {
        parts.add(Flexible(child: child));
      } else if (fillsHeight && original is DSheetFooter) {
        if (!hasBody && !scrollWholeSheet) parts.add(const Spacer());
        parts.add(child);
      } else {
        parts.add(child);
      }
    }

    // A sheet to write on runs to the screen's foot with no edge drawn round
    // it; its round and the shadow it casts up are enough.
    final writing = menu && extendBehindKeyboard;
    final edgeBorder = BorderSide(color: tokens.border);
    final sideScope = context
        .dependOnInheritedWidgetOfExactType<_DSheetSideScope>();
    final hasExpandedChrome =
        expandedChrome != null &&
        adaptive?.expanded == true &&
        adaptive?.menu._interacted == true;
    final border = writing || hasExpandedChrome
        ? null
        : inset
        ? Border.all(color: tokens.border)
        : switch (resolved) {
            DSheetSide.center => Border.all(color: tokens.border),
            DSheetSide.top => Border(bottom: edgeBorder),
            DSheetSide.right => Border(left: edgeBorder),
            DSheetSide.bottom when menu => Border(
              top: edgeBorder,
              left: edgeBorder,
              right: edgeBorder,
            ),
            DSheetSide.bottom => Border(top: edgeBorder),
            DSheetSide.left => Border(right: edgeBorder),
            _ => throw StateError('Sheet side was not resolved.'),
          };
    final menuFootCorners = sideScope?.menuFootCorners;
    final baseRadius = menu || (inset && menuFootCorners != null)
        ? (menuFootCorners ??
                  const BorderRadius.vertical(bottom: Radius.circular(24)))
              .copyWith(topLeft: _sheetMenuCorner, topRight: _sheetMenuCorner)
        : inset
        ? BorderRadius.circular(DRadius.panel)
        : extendBehindKeyboard
        ? const BorderRadius.vertical(top: Radius.circular(DRadius.panel * 2))
        : BorderRadius.zero;
    final radius = baseRadius.copyWith(
      topLeft: hasExpandedChrome ? Radius.zero : null,
      topRight: hasExpandedChrome ? Radius.zero : null,
      bottomLeft: menuFootCorners?.bottomLeft,
      bottomRight: menuFootCorners?.bottomRight,
    );
    // A sheet to write on is solid; any other menu thins with the palette and
    // frosts what it covers.
    final frost = DFrost.of(context);
    final frosted = menu && !writing && backgroundColor == null;
    final surfaceColor =
        backgroundColor ??
        (menu
            ? (writing
                  ? tokens.panelBackground
                  : frost.menu(tokens.panelBackground))
            : fillAvailableHeight
            ? tokens.background.withValues(alpha: 1)
            : tokens.surface);
    final edges = menu
        ? DSurfaceEdges.resolve(
            context,
            writing ? DSurfaceDepth.fullSheet : DSurfaceDepth.menu,
          )
        : null;
    final artworkTopInset = extendBehindKeyboard && _expandUnderStatusBar
        ? math.max(
                MediaQuery.paddingOf(context).top,
                View.of(context).viewPadding.top /
                    View.of(context).devicePixelRatio,
              ) +
              DSpacing.sm
        : 0.0;
    final headerArtwork = headerImage == null
        ? null
        : Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 132 + artworkTopInset,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image(
                      image: headerImage!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            surfaceColor.withValues(alpha: .45),
                            surfaceColor.withValues(alpha: .84),
                            surfaceColor,
                          ],
                          stops: const [0, .55, 1],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    Widget surface = CustomPaint(
      painter: edges?.castPainter(radius),
      // Over the content, as the border is: what is at a sheet's top edge is
      // its handle, on the sheet's own fill. A banner would cover it.
      foregroundPainter: overArtwork
          ? null
          : edges?.insetPainter(
              radius,
              border: border?.dimensions as EdgeInsets? ?? EdgeInsets.zero,
            ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: border, borderRadius: radius),
        child: DFrost.backdrop(
          context,
          enabled: frosted,
          borderRadius: radius,
          child: Material(
            animationDuration: Duration.zero,
            borderRadius: radius,
            clipBehavior:
                inset || extendBehindKeyboard || menu || menuFootCorners != null
                ? Clip.antiAlias
                : Clip.none,
            color: surfaceColor,
            textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontSize: DiscourseTypography.sm,
              height: 20 / 14,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
              color: tokens.foreground,
            ),
            child: DSheetGround(
              color: surfaceColor.withValues(alpha: 1),
              child: SafeArea(
                top: resolved != DSheetSide.bottom,
                bottom: !extendBehindKeyboard && !scrollsThroughFoot,
                minimum: EdgeInsets.only(
                  bottom: extendBehindKeyboard
                      ? 0
                      : MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Builder(
                  builder: (context) => MediaQuery.removeViewInsets(
                    context: context,
                    removeBottom: !extendBehindKeyboard,
                    child: Stack(
                      fit: holdContentHeight
                          ? StackFit.passthrough
                          : StackFit.loose,
                      children: [
                        if (headerArtwork != null && restAt == null)
                          headerArtwork,
                        if (scrollWholeSheet)
                          _DSheetExpandedChromeLayer(
                            chrome: expandedChrome,
                            swipeHint: swipeHint,
                            artwork: headerArtwork,
                            scroll: (footerInset) => _DSheetRestContentClip(
                              enabled: restAt != null,
                              throughFoot: swipeHint != null,
                              child: _DSheetWholeScroll(
                                controller: restAt == null
                                    ? null
                                    : context
                                          .dependOnInheritedWidgetOfExactType<
                                            _DSheetAdaptiveMenuScope
                                          >()
                                          ?.menu
                                          ._restScroll,
                                artwork: restAt != null ? headerArtwork : null,
                                throughFoot: scrollsThroughFoot,
                                footerInset: footerInset,
                                canRevealActivityTop: expandedChrome != null,
                                slivers: slivers,
                                children: parts,
                              ),
                            ),
                          )
                        else if (holdContentHeight)
                          LayoutBuilder(
                            builder: (context, constraints) => Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final part in parts)
                                  if (part is Flexible)
                                    Flexible(
                                      flex: part.flex,
                                      fit: part.fit,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: math.max(
                                            0,
                                            constraints.minHeight -
                                                handlePadding.vertical -
                                                handleHeight,
                                          ),
                                        ),
                                        child: part.child,
                                      ),
                                    )
                                  else
                                    part,
                              ],
                            ),
                          )
                        else
                          Column(
                            mainAxisSize: fillsHeight
                                ? MainAxisSize.max
                                : MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (artworkTopInset > 0)
                                SizedBox(height: artworkTopInset),
                              ...parts,
                            ],
                          ),
                        if (resolved == DSheetSide.bottom)
                          Positioned(
                            top: artworkTopInset,
                            left: 0,
                            right: 0,
                            child: handle,
                          ),
                        if (showCloseButton)
                          Positioned(
                            top: DSpacing.md,
                            right: DSpacing.md,
                            child: DSheetClose<void>(
                              builder: (context, close) =>
                                  DModalHeaderAction.close(
                                    onPressed: close,
                                    tooltip: closeSemanticLabel,
                                  ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final maxHeightFactor = topBottomMaxHeightFactor;
    if (!fillsHeight && maxHeightFactor != null) {
      surface = ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * maxHeightFactor,
        ),
        child: surface,
      );
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      scopesRoute: true,
      label: semanticLabel,
      child: _DSheetHeaderScope(
        showCloseButton: showCloseButton,
        child: surface,
      ),
    );
  }
}

/// The sheet's visible grabber. The containing surface owns its gestures.
class DSheetGrabMark extends StatelessWidget {
  const DSheetGrabMark({super.key, this.color});

  static const height = 5.0;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color:
                color ??
                Color.lerp(
                  tokens.background,
                  tokens.foreground,
                  .35,
                )!.withValues(alpha: .5),
            borderRadius: BorderRadius.circular(3),
          ),
          child: const SizedBox(width: 36, height: height),
        ),
      ),
    );
  }
}

class DSheetHeader extends StatelessWidget {
  const DSheetHeader({
    super.key,
    required this.children,
    this.leading,
    this.trailing,
  });

  final List<Widget> children;
  final Widget? leading;
  final Widget? trailing;

  /// The height of a pinned header containing one row of corner actions.
  static double actionRowHeightOf(BuildContext context) =>
      2 * DSpacing.md + DModalHeaderAction.extentOf(context);

  @override
  Widget build(BuildContext context) =>
      DPhoneSheet.page(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final reserveClose =
        trailing == null &&
        (_DSheetHeaderScope.maybeOf(context)?.showCloseButton ?? false);
    final hasActions = leading != null || trailing != null || reserveClose;
    if (children.isEmpty && !hasActions) return const SizedBox.shrink();
    final actionExtent = actionRowHeightOf(context) - 2 * DSpacing.md;
    return Padding(
      padding: const EdgeInsets.all(DSpacing.md),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: hasActions ? actionExtent : 0),
        child: Row(
          textDirection: TextDirection.ltr,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: DSpacing.md),
            ],
            Expanded(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: hasActions ? actionExtent : 0,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = 0; index < children.length; index++) ...[
                      if (index > 0) const SizedBox(height: 2),
                      children[index],
                    ],
                  ],
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: DSpacing.md),
              trailing!,
            ] else if (reserveClose)
              SizedBox(width: actionExtent + DSpacing.md),
          ],
        ),
      ),
    );
  }
}

class _DSheetHeaderScope extends InheritedWidget {
  const _DSheetHeaderScope({
    required this.showCloseButton,
    required super.child,
  });

  final bool showCloseButton;

  static _DSheetHeaderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DSheetHeaderScope>();

  @override
  bool updateShouldNotify(_DSheetHeaderScope oldWidget) =>
      showCloseButton != oldWidget.showCloseButton;
}

class DSheetTitle extends StatelessWidget {
  const DSheetTitle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    return Semantics(
      header: true,
      namesRoute: true,
      child: DefaultTextStyle(
        style: Theme.of(context).textTheme.titleMedium!.copyWith(
          fontSize: DiscourseTypography.base,
          height: 24 / 16,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          color: tokens.foreground,
        ),
        child: child,
      ),
    );
  }
}

class DSheetDescription extends StatelessWidget {
  const DSheetDescription({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: Theme.of(context).textTheme.bodyMedium!.copyWith(
      fontSize: DiscourseTypography.sm,
      height: 20 / 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: DTokens.of(context).mutedForeground,
    ),
    child: child,
  );
}

/// Scrollable body with the reference's 16px horizontal inset.
class DSheetBody extends StatelessWidget {
  const DSheetBody({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: DSpacing.lg),
  });

  final Widget child;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(primary: false, padding: padding, child: child);
}

class DSheetFooter extends StatelessWidget {
  const DSheetFooter({super.key, required this.children, this.padding});

  final List<Widget> children;

  /// Visual content insets inside the sheet's safe area.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => DPhoneSheet.actions(
    child: Padding(
      padding:
          padding ??
          (DPhoneSheet.contains(context)
              ? const EdgeInsets.fromLTRB(21, 15.5, 21, 21)
              : const EdgeInsets.all(DSpacing.lg)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) const SizedBox(height: DSpacing.sm),
            children[index],
          ],
        ],
      ),
    ),
  );
}

typedef DSheetCloseBuilder =
    Widget Function(BuildContext context, VoidCallback close);

class DSheetClose<T> extends StatelessWidget {
  const DSheetClose({super.key, required this.builder});

  final DSheetCloseBuilder builder;

  @override
  Widget build(BuildContext context) => DDialogClose<T>(builder: builder);
}

typedef DSheetContentBuilder<T> =
    Widget Function(BuildContext context, DSheetController<T> controller);

/// Opens a route-owned Sheet and returns its typed result.
Future<T?> showDSheet<T>({
  required BuildContext context,
  required DSheetContentBuilder<T> builder,
  DSheetSide side = DSheetSide.right,
  bool inset = false,
  DSheetVariant variant = DSheetVariant.standard,
  bool sizeToContent = true,

  /// While an adaptive menu sized to its content rests below its full height,
  /// lays out only what is in view, so what is at its foot, such as a footer,
  /// stays in view rather than below the screen.
  bool keepFootInView = false,
  bool initiallyExpanded = false,
  bool contentLoading = false,
  GlobalKey? restAt,

  /// Lets an adaptive identity sheet paint behind the status bar when raised.
  bool expandUnderStatusBar = false,

  bool fillAvailableHeight = false,

  /// Set to false for a compact bottom menu that takes focus from an editor
  /// and should slide in at the height it will have once the keyboard hides.
  bool avoidKeyboard = true,

  bool useRootNavigator = false,
  bool dismissOnSwipe = true,
  bool Function()? canDismiss,

  /// Caps and centers fixed-edge top and bottom surfaces.
  double? topBottomMaxWidth,
  String? barrierLabel,
  FocusNode? initialFocusNode,
  FocusNode? finalFocusNode,
}) {
  assert(topBottomMaxWidth == null || topBottomMaxWidth > 0);
  assert(!keepFootInView || (sizeToContent && restAt == null));
  assert(
    avoidKeyboard ||
        (side == DSheetSide.bottom &&
            (variant == DSheetVariant.menu ||
                variant == DSheetVariant.adaptiveMenu) &&
            !fillAvailableHeight),
  );
  return showDDialog<T>(
    context: context,
    builder: builder,
    mobileBackgroundBuilder: variant == DSheetVariant.page
        ? _routeSheetBackground
        : null,
    useRootNavigator: useRootNavigator,
    canDismiss: canDismiss,
    barrierLabel: barrierLabel ?? appL10n.dismissSheet,
    initialFocusNode: initialFocusNode,
    finalFocusNode: finalFocusNode,
    presentationBuilder: (context, presentation) => _sheetPresentation(
      context,
      presentation,
      side,
      384,
      null,
      inset,
      false,
      fillAvailableHeight,
      false,
      dismissOnSwipe,
      variant: variant,
      sizeToContent: sizeToContent,
      keepFootInView: keepFootInView,
      initiallyExpanded: initiallyExpanded,
      contentLoading: contentLoading,
      restAt: restAt,
      expandUnderStatusBar: expandUnderStatusBar,
      topBottomMaxWidth: topBottomMaxWidth,
      avoidKeyboard: avoidKeyboard,
    ),
    transitionDuration: _sheetModalEntranceDuration(context),
    reverseTransitionDuration: _sheetModalTransition,
  );
}

/// The pill floating over the foot of an adaptive sheet's resting content,
/// drawn for [DSheetContent.swipeHint].
class DSheetSwipeHint extends StatelessWidget {
  const DSheetSwipeHint({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final menu = context
        .dependOnInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>()
        ?.menu;
    if (menu == null) return const SizedBox.shrink();
    final tokens = DTokens.of(context);
    return AnimatedBuilder(
      animation: menu._travel,
      builder: (context, child) {
        final rise = math.max(0.0, menu._low - menu._travel.value);
        return Opacity(
          opacity: ((140 - rise) / 80).clamp(0.0, 1.0),
          child: child,
        );
      },
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              tokens.foreground.withValues(alpha: .10),
              DSheetFooterSurface.groundOf(context).withValues(alpha: 1),
            ),
            borderRadius: BorderRadius.circular(DRadius.pill),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 12,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              height: MediaQuery.textScalerOf(context).scale(16) + 16,
              child: IntrinsicWidth(
                child: DSwipeHint(label: label, clock: menu._shineClock),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DSheetExpandedChromeLayer extends StatefulWidget {
  const _DSheetExpandedChromeLayer({
    required this.chrome,
    required this.swipeHint,
    required this.artwork,
    required this.scroll,
  });

  final DSheetExpandedChrome? chrome;
  final String? swipeHint;
  final Widget? artwork;
  final Widget Function(double footerInset) scroll;

  @override
  State<_DSheetExpandedChromeLayer> createState() =>
      _DSheetExpandedChromeLayerState();
}

class _DSheetExpandedChromeLayerState
    extends State<_DSheetExpandedChromeLayer> {
  final _header = GlobalKey();
  final _footer = GlobalKey();
  bool _expanded = false;
  double _footerInset = 0;
  _DSheetAdaptiveMenuState? _menu;
  // The scroll offset that puts the chrome's start just under the compact
  // header. The card hands its identity to the header over the scroll up to
  // it, so the handoff follows the content wherever the reader takes it.
  double? _beginning;

  double _handoffProgress(ScrollController scroll) {
    final beginning = _beginning;
    if (beginning == null || beginning <= 0 || !scroll.hasClients) {
      return _expanded ? 1 : 0;
    }
    return (scroll.position.pixels / beginning).clamp(0.0, 1.0);
  }

  void _measureFooter() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_expanded) return;
    final size = _footer.currentContext?.size;
    if (size != null && size.height != _footerInset) {
      final firstMeasurement = _footerInset == 0;
      setState(() => _footerInset = size.height);
      final menu = _menu;
      if (firstMeasurement && menu != null) {
        // Content too short for the start reaches it once the footer's room
        // is added; a scroll already under way finishes on its own.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _expanded &&
              menu._pointer == null &&
              menu._restScroll.hasClients &&
              !menu._restScroll.position.isScrollingNotifier.value) {
            menu._scrollIntoExpansion();
          }
        });
      }
    }
  });

  double? _measureBeginning() {
    final chrome = widget.chrome;
    if (!mounted || chrome == null) return null;
    final start = chrome.start.currentContext;
    final header = _header.currentContext?.findRenderObject();
    final anchor = start?.findRenderObject();
    final position = start == null ? null : Scrollable.maybeOf(start)?.position;
    final viewport = anchor == null
        ? null
        : RenderAbstractViewport.maybeOf(anchor);
    if (header is! RenderBox ||
        !header.hasSize ||
        header.size.height == 0 ||
        viewport == null ||
        position == null) {
      return _beginning = null;
    }
    final offset = viewport.getOffsetToReveal(anchor!, 0).offset;
    return _beginning = math.max(
      position.minScrollExtent,
      offset - header.size.height,
    );
  }

  void _remeasure() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final was = _beginning;
    if (_measureBeginning() != was) setState(() {});
  });

  @override
  void dispose() {
    if (_menu?._expansionScrollTarget == _measureBeginning) {
      _menu?._expansionScrollTarget = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chrome = widget.chrome;
    final scope = context
        .dependOnInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>();
    final menu = scope?.menu;
    final view = View.of(context);
    final statusBarInset = menu?.widget.expandUnderStatusBar == true
        ? view.viewPadding.top / view.devicePixelRatio
        : 0.0;
    _menu = menu;
    menu?._expansionScrollTarget = chrome == null ? null : _measureBeginning;
    final expanded =
        chrome != null && scope?.expanded == true && menu?._interacted == true;
    if (_expanded != expanded) {
      _expanded = expanded;
      if (expanded) _measureFooter();
    }
    if (chrome != null) _remeasure();
    void collapse() {
      final scroll = menu!._restScroll;
      if (scroll.hasClients) scroll.jumpTo(scroll.position.minScrollExtent);
      menu._toggle();
    }

    return DSheetScrollBody.overlaid(
      footer: expanded
          ? SafeArea(
              top: false,
              child: NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  _measureFooter();
                  return false;
                },
                child: SizeChangedLayoutNotifier(
                  key: _footer,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    builder: (context, shown, child) => Opacity(
                      opacity: shown,
                      child: Transform.translate(
                        offset: Offset(0, 12 * (1 - shown)),
                        child: child,
                      ),
                    ),
                    child: Builder(
                      builder: (context) => chrome.footer(context, collapse),
                    ),
                  ),
                ),
              ),
            )
          : null,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.scroll(chrome == null ? 0 : _footerInset),
          if (widget.swipeHint case final hint? when menu != null)
            AnimatedBuilder(
              animation: menu._travel,
              // Placed from the top, where the rest line does not move as the
              // content below it loads and changes the sheet's height.
              builder: (context, pill) => Positioned(
                left: 16,
                right: 16,
                top: 0,
                height: math.max(0, menu._restLine - 8),
                child: pill!,
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: DSheetSwipeHint(label: hint),
              ),
            ),
          if (chrome != null && menu != null)
            Positioned(
              key: _header,
              top: 0,
              left: 0,
              right: 0,
              child: ListenableBuilder(
                listenable: Listenable.merge([menu._travel, menu._restScroll]),
                builder: (context, content) {
                  // The header is there from the moment the sheet leaves its
                  // rest line, so it can be measured before the content
                  // starts scrolling under it.
                  if (!expanded && menu._travel.value >= menu._low - .5) {
                    return const SizedBox.shrink();
                  }
                  // The ground covers the card as it slides beneath, and the
                  // compact identity appears only once the card's own has
                  // gone, so the two never draw over each other.
                  final progress = _handoffProgress(menu._restScroll);
                  final ground = (progress / .6).clamp(0.0, 1.0);
                  final identity = ((progress - .6) / .4).clamp(0.0, 1.0);
                  return IgnorePointer(
                    ignoring: identity < .5,
                    child: Opacity(
                      opacity: ground,
                      child: ClipRect(
                        child: ColoredBox(
                          color: DSheetFooterSurface.groundOf(context),
                          child: Stack(
                            children: [
                              ?widget.artwork,
                              Opacity(opacity: identity, child: content),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: _DSheetExpandedHeaderScope(
                  child: Padding(
                    padding: EdgeInsets.only(top: statusBarInset),
                    child: Builder(
                      builder: (context) => chrome.header(context, collapse),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DSheetWholeScroll extends StatelessWidget {
  const _DSheetWholeScroll({
    required this.controller,
    required this.artwork,
    required this.throughFoot,
    required this.footerInset,
    required this.canRevealActivityTop,
    required this.slivers,
    required this.children,
  });
  final ScrollController? controller;
  final Widget? artwork;
  final bool throughFoot;
  final double footerInset;
  final bool canRevealActivityTop;
  final List<Widget>? slivers;
  final List<Widget> children;

  Widget _content({required bool foot}) => Stack(
    children: [
      ?artwork,
      SafeArea(
        top: false,
        left: false,
        right: false,
        bottom: foot,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final slivers = this.slivers;
    if (slivers == null) {
      return SingleChildScrollView(
        controller: controller,
        primary: false,
        child: _content(foot: throughFoot),
      );
    }
    // A shrink-wrapping viewport, unlike a plain one, is no repaint boundary.
    return RepaintBoundary(
      child: CustomScrollView(
        controller: controller,
        primary: false,
        shrinkWrap: true,
        slivers: [
          SliverToBoxAdapter(child: _content(foot: false)),
          if (canRevealActivityTop)
            SliverLayoutBuilder(
              builder: (context, region) => SliverMainAxisGroup(
                slivers: [
                  ...slivers,
                  if (footerInset > 0)
                    SliverLayoutBuilder(
                      builder: (context, after) => SliverToBoxAdapter(
                        child: SizedBox(
                          height: math.max(
                            footerInset,
                            after.viewportMainAxisExtent -
                                (after.precedingScrollExtent -
                                    region.precedingScrollExtent),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )
          else
            ...slivers,
          if (throughFoot)
            const SliverToBoxAdapter(
              child: SafeArea(
                top: false,
                left: false,
                right: false,
                child: SizedBox.shrink(),
              ),
            ),
        ],
      ),
    );
  }
}

class _DSheetRestContentClip extends StatelessWidget {
  const _DSheetRestContentClip({
    required this.enabled,
    required this.throughFoot,
    required this.child,
  });
  final bool enabled;

  /// Whether content visibly runs on past the rest line to the screen's edge,
  /// as it does under a floating hint.
  final bool throughFoot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menu = context
        .dependOnInheritedWidgetOfExactType<_DSheetAdaptiveMenuScope>()
        ?.menu;
    if (!enabled || menu == null) return child;
    return AnimatedBuilder(
      animation: Listenable.merge([menu._travel, menu._restScroll]),
      builder: (context, child) {
        final hidden = throughFoot
            ? menu._offset
            : menu._hiddenAt(menu._offset);
        return ClipRect(
          clipper: _DSheetRestClipper(menu, hidden, throughFoot),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              final position = menu._restScroll.hasClients
                  ? menu._restScroll.position
                  : null;
              final topFade = position != null && position.pixels > 1
                  ? math.min(
                      24.0,
                      (bounds.height - hidden).clamp(0.0, bounds.height),
                    )
                  : 0.0;
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [Colors.transparent, Colors.black],
                stops: [0, topFade / math.max(1.0, bounds.height)],
              ).createShader(bounds);
            },
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _DSheetRestClipper extends CustomClipper<Rect> {
  const _DSheetRestClipper(this.menu, this.hidden, this.throughFoot);
  final _DSheetAdaptiveMenuState menu;
  final double hidden;
  final bool throughFoot;
  // Clipped as the sheet is placed when it paints, which can be ahead of the
  // travel while the sheet follows its rest content; a resize reclips.
  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    0,
    0,
    size.width,
    math.max(
      0,
      size.height -
          (throughFoot
              ? menu._placedOffset
              : menu._hiddenAt(menu._placedOffset)),
    ),
  );
  @override
  bool shouldReclip(_DSheetRestClipper oldClipper) =>
      hidden != oldClipper.hidden || throughFoot != oldClipper.throughFoot;
}
