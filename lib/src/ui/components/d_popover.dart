import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart'
    show precisionErrorTolerance, ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../foundation/frame_safe_notifier.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/app_text_scaler.dart';
import '../foundation/control_style.dart';
import '../foundation/joined_control.dart';
import '../foundation/overlay_observers.dart';
import '../foundation/surface_depth.dart';
import 'd_sheet.dart';

enum DPopoverSide { top, bottom, left, right, inlineStart, inlineEnd }

enum DPopoverAlign { start, center, end }

enum DPopoverCollision { flip, shift, none }

enum DPopoverInteraction { mouse, touch, pen, keyboard, imperative }

/// Tailwind shadow recipes used by shadcn floating surfaces.

/// Standard uses the host menu tokens; timeline uses the reference panel
/// and border mixes. Both retain Native placement, focus and material effects.
enum DPopoverVariant { standard, timeline }

/// Imperative rich-content links retain the historical starting-corner anchor.
/// Rectangle mode supplies both top and bottom edges for picker placement.
enum DPopoverAnchorMode { corner, rectangle }

enum DPopoverMotion { standard, picker, fade }

enum DPopoverChangeReason {
  triggerPress,
  triggerHover,
  outsidePress,
  escape,
  closePress,
  imperative,
  lifecycle,
}

typedef DPopoverOpenChange =
    void Function(bool open, DPopoverChangeReason reason);

typedef DPopoverTriggerBuilder =
    Widget Function(BuildContext context, DPopoverTriggerState state);

typedef DPopoverCloseBuilder =
    Widget Function(BuildContext context, VoidCallback close);

typedef DPopoverPlacementResolver =
    Offset? Function(DPopoverPlacement placement);

/// Read-only geometry offered to an optional component-specific placement
/// resolver. [defaultOffset] and every non-null returned [Offset] are
/// overlay-local content origins. Returning null selects [defaultOffset]; every
/// returned origin still passes through the configured Popover collision
/// policy and boundary correction.
@immutable
class DPopoverPlacement {
  const DPopoverPlacement({
    required this.target,
    required this.boundary,
    required this.contentSize,
    required this.defaultOffset,
    required this.direction,
  });

  final Rect target;
  final Rect boundary;
  final Size contentSize;
  final Offset defaultOffset;
  final TextDirection direction;
}

@immutable
class DPopoverTriggerState {
  const DPopoverTriggerState({
    required this.open,
    required this.focusNode,
    required this.openPopover,
    required this.closePopover,
    required this.toggle,
  });

  final bool open;
  final FocusNode focusNode;
  final void Function([DPopoverInteraction? interaction]) openPopover;
  final VoidCallback closePopover;
  final void Function([DPopoverInteraction? interaction]) toggle;
}

/// Imperatively controls one mounted [DPopover].
///
/// Calls while detached are intentionally ignored. The owner disposes a
/// borrowed controller; [DPopover] only disposes its internally-created one.
class DPopoverController extends FrameSafeNotifier {
  _DPopoverState? _owner;

  bool get isOpen => _owner?._open ?? false;

  void open([
    DPopoverInteraction interaction = DPopoverInteraction.imperative,
  ]) => _owner?._request(true, DPopoverChangeReason.imperative, interaction);

  void close() => _owner?._request(
    false,
    DPopoverChangeReason.imperative,
    DPopoverInteraction.imperative,
  );

  void _attach(_DPopoverState owner) {
    if (isDisposed) return;
    _owner?._setOpen(false, immediate: true, restoreFocus: false);
    _owner = owner;
  }

  void _detach(_DPopoverState owner) {
    if (_owner == owner) _owner = null;
  }

  // A popover takes this controller over while it is built, closing the one
  // it replaces. A listener elsewhere in the tree, such as a phone bar that
  // marks the menu's place, cannot be marked dirty mid-build, so it hears of
  // that close once the frame is built.
  void _changed() => notifySafely();

  @override
  void dispose() {
    _owner = null;
    super.dispose();
  }
}

/// Opens an existing Popover from an overlay-local anchor rectangle.
/// The bottom starting corner anchors the popup, including when a rich-content
/// caller supplies a rectangle much larger than its visible link.
/// The returned future completes when this popup's hosting route is removed.
Future<void> showDPopover({
  required BuildContext context,
  required DPopoverContent Function(BuildContext context) builder,
  Rect? anchorRect,
  DPopoverController? controller,
  FocusNode? initialFocusNode,
  bool useRootNavigator = false,
  DPopoverAnchorMode anchorMode = DPopoverAnchorMode.corner,
  ValueListenable<bool>? anchorPresence,
  Duration transitionDuration = const Duration(milliseconds: 100),
  Curve transitionCurve = Curves.easeOut,
  Curve reverseTransitionCurve = Curves.easeIn,
}) => showGeneralDialog<void>(
  context: context,
  useRootNavigator: useRootNavigator,
  barrierColor: Colors.transparent,
  transitionDuration: Duration.zero,
  pageBuilder: (context, animation, secondaryAnimation) => _DPopoverHost(
    anchorRect: anchorRect,
    controller: controller,
    initialFocusNode: initialFocusNode,
    builder: builder,
    anchorMode: anchorMode,
    anchorPresence: anchorPresence,
    transitionDuration: transitionDuration,
    transitionCurve: transitionCurve,
    reverseTransitionCurve: reverseTransitionCurve,
  ),
);

/// Opens a popover beneath the open desktop surface containing [context].
/// A new request replaces the previous lower surface. Pressing the exposed
/// lower surface dismisses the menu above it. If there is no open desktop
/// parent, this uses ordinary anchored presentation.
Future<void> showDPopoverBelowParent({
  required BuildContext context,
  required DPopoverContent Function(BuildContext context) builder,
  required Rect? anchorRect,
}) {
  final owner = context.getInheritedWidgetOfExactType<_PopoverScope>()?.owner;
  if (owner != null && owner._open && anchorRect != null) {
    return owner._showBelow(anchorRect, builder);
  }
  return showDPopover(
    context: context,
    builder: builder,
    anchorRect: anchorRect,
  );
}

class _DPopoverHost extends StatelessWidget {
  const _DPopoverHost({
    required this.anchorRect,
    required this.controller,
    required this.initialFocusNode,
    required this.builder,
    required this.anchorMode,
    required this.anchorPresence,
    required this.transitionDuration,
    required this.transitionCurve,
    required this.reverseTransitionCurve,
  });

  final Rect? anchorRect;
  final DPopoverController? controller;
  final FocusNode? initialFocusNode;
  final DPopoverContent Function(BuildContext context) builder;
  final DPopoverAnchorMode anchorMode;
  final ValueListenable<bool>? anchorPresence;
  final Duration transitionDuration;
  final Curve transitionCurve;
  final Curve reverseTransitionCurve;

  @override
  Widget build(BuildContext context) {
    final presence = anchorPresence;
    if (presence == null) return _buildPopover(context, true);
    return ValueListenableBuilder<bool>(
      valueListenable: presence,
      builder: (context, present, _) => _buildPopover(context, present),
    );
  }

  Widget _buildPopover(BuildContext context, bool present) {
    final route = ModalRoute.of(context)!;
    final target = present ? anchorRect : null;
    return DPopover(
      defaultOpen: true,
      controller: controller,
      initialFocusNode: initialFocusNode,
      transitionDuration: transitionDuration,
      reverseTransitionDuration: transitionDuration,
      transitionCurve: transitionCurve,
      reverseTransitionCurve: reverseTransitionCurve,
      onOpenChangeComplete: (open) {
        if (!open && route.isActive) route.navigator?.removeRoute(route);
      },
      content: builder(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final point =
              switch (Directionality.of(context)) {
                TextDirection.ltr => target?.bottomLeft,
                TextDirection.rtl => target?.bottomRight,
              } ??
              constraints.biggest.center(Offset.zero);
          final padding = MediaQuery.paddingOf(context);
          final useRectangle =
              anchorMode == DPopoverAnchorMode.rectangle && target != null;
          return Stack(
            children: [
              Positioned(
                left: (useRectangle ? target.left : point.dx).clamp(
                  padding.left,
                  math.max(
                    padding.left,
                    constraints.maxWidth - padding.right - 1,
                  ),
                ),
                top: (useRectangle ? target.top : point.dy - 1).clamp(
                  padding.top,
                  math.max(
                    padding.top,
                    constraints.maxHeight - padding.bottom - 1,
                  ),
                ),
                width: useRectangle ? math.max(1, target.width) : 1,
                height: useRectangle ? math.max(1, target.height) : 1,
                child: const DPopoverAnchor(child: SizedBox.expand()),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A shadcn/Base UI-style rich floating surface.
///
/// [open] selects controlled mode. Otherwise [defaultOpen] seeds local state.
/// The [child] normally contains one [DPopoverTrigger]; add [DPopoverAnchor]
/// around any other descendant to position against it instead. Trigger and
/// close builders let their nested control remain the single semantic button.
class DPopover extends StatefulWidget {
  const DPopover({
    super.key,
    required this.child,
    required this.content,
    this.open,
    this.defaultOpen = false,
    this.controller,
    this.onOpenChange,
    this.onOpenChangeComplete,
    this.onEscape,
    this.restoreFocus = true,
    this.hoverPreview = false,
    this.sheetOnMobile = false,
    this.mobileSheetVariant = DSheetVariant.standard,
    this.mobileSheetShowTitle,
    this.mobileSheetShowCloseButton = true,
    this.mobileSheetSizeToContent = true,
    this.mobileSheetKeepFootInView = false,
    this.mobileSheetInitiallyExpanded = false,
    this.mobileSheetContentLoading = false,
    this.mobileSheetAvoidKeyboard = true,
    this.fullScreenOnMobile = false,
    this.initialFocusNode,
    this.focusContentOnOpen = true,
    this.transitionDuration = const Duration(milliseconds: 100),
    this.reverseTransitionDuration = const Duration(milliseconds: 100),
    this.transitionCurve = Curves.easeOut,
    this.reverseTransitionCurve = Curves.easeIn,
  }) : assert(!hoverPreview || open == null);

  final Widget child;
  final DPopoverContent content;
  final bool? open;
  final bool defaultOpen;
  final DPopoverController? controller;
  final DPopoverOpenChange? onOpenChange;
  final ValueChanged<bool>? onOpenChangeComplete;

  /// Lets an editor consume Escape before the popover dismisses.
  /// Return true after clearing a draft; false allows ordinary dismissal.
  /// Applies to both anchored popovers and their mobile sheets.
  final bool Function()? onEscape;
  final bool restoreFocus;

  /// A desktop mouse opens a preview without entering its focus scope.
  /// A press on the trigger or surface keeps it open after the mouse leaves.
  final bool hoverPreview;

  static bool isHoverPreviewOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PopoverScope>()?.preview ??
      false;

  /// Presents a modal bottom sheet on iOS, Android and Fuchsia.
  /// Desktop platforms retain the anchored popup.
  final bool sheetOnMobile;

  /// The shared sheet presentation used by [sheetOnMobile].
  final DSheetVariant mobileSheetVariant;

  /// Shows the mobile sheet's title without changing its semantic label.
  /// Defaults to hiding the title on adaptive menu sheets.
  final bool? mobileSheetShowTitle;

  /// Shows the close button on non-adaptive mobile sheets.
  final bool mobileSheetShowCloseButton;

  /// Whether an adaptive mobile sheet follows its content's height.
  ///
  /// False reserves a stable 55% opening viewport for asynchronous content.
  /// Desktop popovers retain their normal content sizing.
  final bool mobileSheetSizeToContent;

  /// Keeps the footer visible at a content-sized adaptive sheet's lower detent.
  final bool mobileSheetKeepFootInView;

  /// Starts an adaptive mobile sheet expanded, without its lower detent.
  /// Desktop popovers retain their normal content sizing.
  final bool mobileSheetInitiallyExpanded;

  /// Defers short-content margins while an adaptive mobile sheet is loading.
  /// Existing margins remain until dismissal; desktop popovers are unchanged.
  final bool mobileSheetContentLoading;

  /// Set to false when an adaptive mobile sheet holds no text field, so the
  /// only keyboard it can meet is the one it hides by taking focus.
  final bool mobileSheetAvoidKeyboard;

  /// Fills the available mobile viewport with an inset, keyboard-aware sheet.
  /// Desktop retains the anchored popup.
  final bool fullScreenOnMobile;

  /// Preferred initial focus for the popup or mobile sheet. The caller owns it.
  final FocusNode? initialFocusNode;

  /// Whether opening moves focus into the floating surface.
  ///
  /// Editable composite controls such as Combobox keep focus in their anchor
  /// input while the popup is open. Ordinary Popovers retain the default
  /// focus-entry behavior.
  final bool focusContentOnOpen;
  final Duration transitionDuration;
  final Duration reverseTransitionDuration;
  final Curve transitionCurve;
  final Curve reverseTransitionCurve;

  @override
  State<DPopover> createState() => _DPopoverState();
}

class _DPopoverLayers {
  static final List<_DPopoverState> _open = <_DPopoverState>[];

  static void activate(_DPopoverState state) {
    _open
      ..remove(state)
      ..add(state);
  }

  static void deactivate(_DPopoverState state) => _open.remove(state);

  static bool isTopmost(_DPopoverState state) =>
      _open.isNotEmpty && identical(_open.last, state);
}

typedef _PopoverBelow = ({
  Rect anchor,
  DPopoverContent Function(BuildContext) builder,
  FocusNode? previousFocus,
  Completer<void> dismissed,
  GlobalKey surfaceKey,
});

class _DPopoverState extends State<DPopover>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _portal = OverlayPortalController();
  final _surfaceKey = GlobalKey();
  _PopoverBelow? _below;
  FocusScopeNode? _allocatedSurfaceFocus;
  FocusScopeNode get _surfaceFocus =>
      _allocatedSurfaceFocus ??= FocusScopeNode(debugLabel: 'DPopover content');
  DPopoverController? _allocatedController;
  DPopoverController get _ownedController =>
      _allocatedController ??= DPopoverController();
  AnimationController? _allocatedAnimation;
  CurvedAnimation? _allocatedCurve;
  AnimationController get _animation =>
      _allocatedAnimation ??= (AnimationController(
        vsync: this,
        duration: widget.transitionDuration,
        reverseDuration: widget.reverseTransitionDuration,
      )..addStatusListener(_animationStatus));
  CurvedAnimation get _curve => _allocatedCurve ??= CurvedAnimation(
    parent: _animation,
    curve: widget.transitionCurve,
    reverseCurve: widget.reverseTransitionCurve,
  );
  BuildContext? _triggerContext;
  BuildContext? _anchorContext;
  FocusNode? _triggerFocus;
  FocusNode? _previousFocus;
  bool _open = false;
  bool get _hasOpenLayer => _open || _below != null;
  bool _sheet = false;
  FocusNode? _allocatedMenuFocus;
  FocusNode get _menuFocus =>
      _allocatedMenuFocus ??= FocusNode(skipTraversal: true);
  bool _initialized = false;
  bool _syncScheduled = false;
  bool _suspended = false;
  ValueListenable<TickerModeData>? _tickerMode;
  bool get _tickersEnabled => _tickerMode!.value.enabled;
  bool _restoreFocusForNextClose = true;
  bool _listening = false;
  bool _hoverPreview = false;
  bool _triggerHovered = false;
  bool _surfaceHovered = false;
  Timer? _hoverClose;
  DPopoverInteraction _interaction = DPopoverInteraction.imperative;

  DPopoverController get _controller => widget.controller ?? _ownedController;
  bool get _canPreview =>
      widget.hoverPreview && !DControlStyle.isTouch(context);

  @override
  void initState() {
    super.initState();
    DOverlayObservers.add(this);
    _controller._attach(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPresentation();
    // Inherited dependencies bring this back after a move to a new parent.
    final mode = TickerMode.getValuesNotifier(context);
    if (!identical(mode, _tickerMode)) {
      _tickerMode?.removeListener(_tickerModeChanged);
      _tickerMode = mode..addListener(_tickerModeChanged);
    }
    _scheduleSync();
  }

  void _tickerModeChanged() {
    // A showing popup goes with its hidden page, in this frame.
    if (_portal.isShowing) setState(() {});
    _scheduleSync();
  }

  void _syncPresentation() {
    final sheet =
        (widget.sheetOnMobile || widget.fullScreenOnMobile) &&
        switch (Theme.of(context).platform) {
          TargetPlatform.iOS ||
          TargetPlatform.android ||
          TargetPlatform.fuchsia => true,
          _ => false,
        };
    if (sheet == _sheet) return;
    if (!_hasOpenLayer) {
      _sheet = sheet;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dismissForLifecycle();
      setState(() => _sheet = sheet);
      _syncGlobalListeners();
    });
  }

  @override
  void didUpdateWidget(DPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPresentation();
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownedController)._detach(this);
      _controller._attach(this);
    }
    _allocatedAnimation
      ?..duration = widget.transitionDuration
      ..reverseDuration = widget.reverseTransitionDuration;
    _allocatedCurve
      ?..curve = widget.transitionCurve
      ..reverseCurve = widget.reverseTransitionCurve;
    _scheduleSync();
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      if (_suspended || !_tickersEnabled) {
        _dismissForLifecycle();
      } else if (widget.open != null) {
        _setOpen(widget.open!, restoreFocus: _restoreFocusForNextClose);
      } else if (!_initialized) {
        _setOpen(widget.defaultOpen);
      }
      _initialized = true;
      final animation = _allocatedAnimation;
      if (MediaQuery.disableAnimationsOf(context) &&
          animation != null &&
          animation.isAnimating) {
        animation.value = _open ? 1 : 0;
        if (!_open && _portal.isShowing) _hidePortal();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _request(
    bool value,
    DPopoverChangeReason reason,
    DPopoverInteraction interaction,
  ) {
    if (!mounted || (value && (_suspended || !_tickersEnabled))) return;
    if (!value && reason == DPopoverChangeReason.lifecycle) {
      _closeBelow(restoreFocus: false);
    }
    if (!value && reason == DPopoverChangeReason.escape && _below != null) {
      _closeBelow();
      return;
    }
    if (value == _open) return;
    if (!value &&
        reason == DPopoverChangeReason.escape &&
        (widget.onEscape?.call() ?? false)) {
      return;
    }
    _interaction = interaction;
    if (!value) {
      _restoreFocusForNextClose = reason != DPopoverChangeReason.outsidePress;
    }
    if (widget.open == null) _setOpen(value);
    widget.onOpenChange?.call(value, reason);
  }

  void _enterTrigger(PointerEnterEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    _triggerHovered = true;
    _hoverClose?.cancel();
    if (_open || _suspended || !_tickersEnabled) return;
    _hoverPreview = true;
    _request(
      true,
      DPopoverChangeReason.triggerHover,
      DPopoverInteraction.mouse,
    );
  }

  void _scheduleHoverClose() {
    if (!_hoverPreview || _triggerHovered || _surfaceHovered) return;
    _hoverClose?.cancel();
    // Let the pointer cross the visible gap between the trigger and menu.
    _hoverClose = Timer(const Duration(milliseconds: 150), () {
      _request(
        false,
        DPopoverChangeReason.triggerHover,
        DPopoverInteraction.mouse,
      );
    });
  }

  void _pinPreview(DPopoverInteraction interaction) {
    _hoverClose?.cancel();
    _interaction = interaction;
    setState(() => _hoverPreview = false);
    _focusOpenContent();
  }

  void _toggleTrigger(DPopoverInteraction interaction) {
    if (_hoverPreview) {
      _pinPreview(interaction);
      return;
    }
    _request(!_open, DPopoverChangeReason.triggerPress, interaction);
  }

  void _focusOpenContent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_open ||
          _hoverPreview ||
          _sheet ||
          !widget.focusContentOnOpen) {
        return;
      }
      final initial = widget.initialFocusNode;
      if (initial?.canRequestFocus ?? false) {
        initial!.requestFocus();
      } else if (_surfaceFocus.focusedChild != null ||
          _interaction == DPopoverInteraction.touch) {
        _surfaceFocus.requestFocus();
      } else {
        _surfaceFocus.requestFocus();
        _surfaceFocus.nextFocus();
      }
    });
  }

  void _setOpen(
    bool value, {
    bool immediate = false,
    bool restoreFocus = true,
  }) {
    if (!mounted) return;
    if (!value && immediate) _closeBelow(restoreFocus: false);
    if (value == _open) {
      // A closing portal can outlive its logical open state. Finish it when
      // its screen is hidden instead of waiting for a muted animation ticker.
      if (!value && immediate && _portal.isShowing) {
        _animation.value = 0;
        if (_portal.isShowing) _hidePortal();
      }
      return;
    }
    _open = value;
    _allocatedSurfaceFocus?.canRequestFocus = value;
    final noMotion = immediate || MediaQuery.disableAnimationsOf(context);
    if (value) {
      _DPopoverLayers.activate(this);
      _previousFocus = FocusManager.instance.primaryFocus;
      if (!_sheet) _portal.show();
      if (noMotion) {
        _animation.value = 1;
      } else {
        _animation.forward();
      }
      if (!_hoverPreview) _focusOpenContent();
    } else {
      final wasPreview = _hoverPreview;
      _hoverPreview = false;
      _surfaceHovered = false;
      _hoverClose?.cancel();
      if (_below == null) _DPopoverLayers.deactivate(this);
      if (noMotion) {
        _animation.value = 0;
        if (_portal.isShowing) _hidePortal();
      } else {
        _animation.reverse();
      }
      if (!_sheet &&
          !wasPreview &&
          _below == null &&
          restoreFocus &&
          _restoreFocusForNextClose &&
          widget.restoreFocus) {
        final target = _triggerFocus?.canRequestFocus == true
            ? _triggerFocus
            : _previousFocus;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_open && target?.canRequestFocus == true) {
            target!.requestFocus();
          }
        });
      }
      _restoreFocusForNextClose = true;
    }
    _syncGlobalListeners();
    if (mounted) setState(() {});
    _controller._changed();
  }

  Future<void> _showBelow(
    Rect anchor,
    DPopoverContent Function(BuildContext) builder,
  ) {
    final previousFocus = _below == null || _surfaceFocus.hasFocus
        ? FocusManager.instance.primaryFocus
        : _below?.previousFocus;
    _completeBelow();
    final dismissed = Completer<void>();
    setState(() {
      _below = (
        anchor: anchor,
        builder: builder,
        previousFocus: previousFocus,
        dismissed: dismissed,
        surfaceKey: GlobalKey(),
      );
    });
    return dismissed.future;
  }

  void _completeBelow() {
    _below?.dismissed.complete();
    _below = null;
  }

  void _closeBelow({bool restoreFocus = true}) {
    if (_below == null) return;
    final previousFocus = _open ? _below!.previousFocus : _triggerFocus;
    setState(_completeBelow);
    if (!_open) {
      _DPopoverLayers.deactivate(this);
      _syncGlobalListeners();
      if (_animation.isDismissed) _hidePortal();
    }
    if (!restoreFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _below == null && previousFocus?.canRequestFocus == true) {
        previousFocus!.requestFocus();
      }
    });
  }

  // Outside presses and Escape are observed globally only while an anchored
  // popup is open, so the closed menus of a message list cost nothing per
  // event. A sheet owns its own dismissal.
  void _syncGlobalListeners() {
    final needed = mounted && _hasOpenLayer && !_sheet;
    if (needed == _listening) return;
    _listening = needed;
    if (needed) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_globalPointer);
      FocusManager.instance.addEarlyKeyEventHandler(_observeGlobalKey);
    } else {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_globalPointer);
      FocusManager.instance.removeEarlyKeyEventHandler(_observeGlobalKey);
    }
  }

  void _hidePortal() {
    if (_hasOpenLayer || !_portal.isShowing) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_hasOpenLayer && _portal.isShowing) _portal.hide();
      });
    } else {
      _portal.hide();
    }
  }

  void _animationStatus(AnimationStatus status) {
    if (!mounted || _sheet) return;
    if (status == AnimationStatus.dismissed) {
      if (_below == null) {
        _hidePortal();
      } else {
        setState(() {});
      }
      widget.onOpenChangeComplete?.call(false);
    } else if (status == AnimationStatus.completed) {
      widget.onOpenChangeComplete?.call(true);
    }
  }

  void _dismissForLifecycle() {
    final wasOpen = _open;
    _setOpen(false, immediate: true, restoreFocus: false);
    if (wasOpen) {
      widget.onOpenChange?.call(false, DPopoverChangeReason.lifecycle);
    }
  }

  Rect? _globalRect(BuildContext? target) {
    final box = target?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  void _globalPointer(PointerEvent event) {
    if (_sheet ||
        !_hasOpenLayer ||
        !_DPopoverLayers.isTopmost(this) ||
        event is! PointerDownEvent) {
      return;
    }
    final point = event.position;
    if (_open &&
        (_globalRect(_surfaceKey.currentContext)?.contains(point) ?? false)) {
      if (_hoverPreview) _pinPreview(_interactionFor(event.kind));
      return;
    }
    if (_globalRect(_below?.surfaceKey.currentContext)?.contains(point) ??
        false) {
      if (_open && _openDescendantMenus().isEmpty) {
        _request(
          false,
          DPopoverChangeReason.outsidePress,
          _interactionFor(event.kind),
        );
      }
      return;
    }
    if (_openDescendantMenus().isNotEmpty) return;
    _closeBelow(restoreFocus: false);
    if (_globalRect(_triggerContext)?.contains(point) ?? false) return;
    if (_globalRect(_anchorContext)?.contains(point) ?? false) return;
    _request(
      false,
      DPopoverChangeReason.outsidePress,
      _interactionFor(event.kind),
    );
  }

  List<MenuController> _openDescendantMenus() {
    final surfaceContext = _surfaceKey.currentContext;
    final surroundingMenu = surfaceContext == null
        ? null
        : MenuController.maybeOf(surfaceContext);
    final found = <MenuController>[];
    void visit(Element element) {
      final menu = MenuController.maybeOf(element);
      if (menu != null &&
          !identical(menu, surroundingMenu) &&
          menu.isOpen &&
          !found.contains(menu)) {
        found.add(menu);
      }
      element.visitChildElements(visit);
    }

    if (_open && surfaceContext is Element) {
      surfaceContext.visitChildElements(visit);
    }
    _below?.surfaceKey.currentContext?.visitChildElements(visit);
    return found;
  }

  KeyEventResult _observeGlobalKey(KeyEvent event) {
    if (!_sheet &&
        _hasOpenLayer &&
        _DPopoverLayers.isTopmost(this) &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      if (_focusedEditorIsComposing) return KeyEventResult.ignored;
      final menus = _openDescendantMenus();
      if (menus.isNotEmpty) {
        menus.last.close();
        return KeyEventResult.handled;
      }
      _request(
        false,
        DPopoverChangeReason.escape,
        DPopoverInteraction.keyboard,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool get _focusedEditorIsComposing {
    final editor = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final value = editor?.widget.controller.value;
    return value != null &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed;
  }

  KeyEventResult _guardComposingEscape(FocusNode node, KeyEvent event) {
    if (_hasOpenLayer &&
        !_sheet &&
        _DPopoverLayers.isTopmost(this) &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _focusedEditorIsComposing) {
      return KeyEventResult.skipRemainingHandlers;
    }
    return KeyEventResult.ignored;
  }

  DPopoverInteraction _interactionFor(PointerDeviceKind kind) => switch (kind) {
    PointerDeviceKind.touch => DPopoverInteraction.touch,
    PointerDeviceKind.stylus ||
    PointerDeviceKind.invertedStylus => DPopoverInteraction.pen,
    _ => DPopoverInteraction.mouse,
  };

  Widget _overlay(BuildContext overlayContext, OverlayChildLayoutInfo info) {
    final anchorContext = _anchorContext ?? _triggerContext;
    if (_suspended || !_tickersEnabled || anchorContext == null) {
      return const SizedBox.shrink();
    }
    final anchorBox = anchorContext.findRenderObject();
    final overlayBox = Overlay.of(context).context.findRenderObject();
    if (anchorBox is! RenderBox ||
        overlayBox is! RenderBox ||
        !anchorBox.attached ||
        !anchorBox.hasSize ||
        !overlayBox.attached) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasOpenLayer) {
          _request(
            false,
            DPopoverChangeReason.lifecycle,
            DPopoverInteraction.imperative,
          );
        }
      });
      return const SizedBox.shrink();
    }
    final target = MatrixUtils.transformRect(
      anchorBox.getTransformTo(overlayBox),
      Offset.zero & anchorBox.size,
    );
    final padding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final viewport = Offset.zero & info.overlaySize;
    final safeBoundary = Rect.fromLTRB(
      padding.left,
      padding.top,
      info.overlaySize.width - math.max(padding.right, viewInsets.right),
      info.overlaySize.height - math.max(padding.bottom, viewInsets.bottom),
    );
    var boundary =
        widget.content.collisionBoundary?.intersect(viewport) ?? safeBoundary;
    final view = View.of(context);
    final keyboardInsets = EdgeInsets.fromViewPadding(
      view.viewInsets,
      view.devicePixelRatio,
    );
    if (keyboardInsets != EdgeInsets.zero) {
      // Scaffold can consume MediaQuery insets while the overlay still spans
      // the keyboard. Convert the view's unobscured rect into overlay space so
      // nested/resized overlays do not subtract the keyboard height twice.
      final viewSize = view.physicalSize / view.devicePixelRatio;
      final unobscured = Rect.fromLTRB(
        keyboardInsets.left,
        keyboardInsets.top,
        viewSize.width - keyboardInsets.right,
        viewSize.height - keyboardInsets.bottom,
      );
      boundary = boundary.intersect(
        MatrixUtils.transformRect(
          Matrix4.inverted(overlayBox.getTransformTo(null)),
          unobscured,
        ),
      );
    }
    if (target.intersect(boundary).isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasOpenLayer) {
          _request(
            false,
            DPopoverChangeReason.lifecycle,
            DPopoverInteraction.imperative,
          );
        }
      });
      return const SizedBox.shrink();
    }
    Widget surface = widget.content;
    if (_canPreview) {
      surface = MouseRegion(
        onEnter: (_) {
          _surfaceHovered = true;
          _hoverClose?.cancel();
        },
        onExit: (_) {
          _surfaceHovered = false;
          _scheduleHoverClose();
        },
        child: surface,
      );
    }
    final below = _below;
    return Positioned.fill(
      child: DJoinedControlScope.boundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (below != null) _belowSurface(below, boundary),
            if (_open || !_animation.isDismissed)
              _PopoverScope(
                key: const ValueKey('foreground'),
                owner: this,
                preview: _hoverPreview,
                close: () => _request(
                  false,
                  DPopoverChangeReason.closePress,
                  DPopoverInteraction.keyboard,
                ),
                child: _PopoverPositioner(
                  target: target,
                  boundary: boundary,
                  content: widget.content,
                  direction: Directionality.of(context),
                  animation: _curve,
                  child: Actions(
                    actions: {DismissIntent: _PopoverDismissAction(this)},
                    child: FocusScope(
                      node: _surfaceFocus,
                      canRequestFocus: _open,
                      descendantsAreFocusable: _open,
                      child: KeyedSubtree(key: _surfaceKey, child: surface),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _belowSurface(_PopoverBelow below, Rect boundary) => _PopoverScope(
    key: ObjectKey(below.dismissed),
    close: () {
      if (identical(_below?.dismissed, below.dismissed)) _closeBelow();
    },
    child: Builder(
      builder: (context) {
        final content = below.builder(context);
        return _PopoverPositioner(
          target: below.anchor,
          boundary: boundary,
          content: content,
          direction: Directionality.of(context),
          animation: kAlwaysCompleteAnimation,
          child: FocusScope(
            autofocus: true,
            child: KeyedSubtree(key: below.surfaceKey, child: content),
          ),
        );
      },
    ),
  );

  void _registerTrigger(BuildContext context, FocusNode focusNode) {
    _triggerContext = context;
    _triggerFocus = focusNode;
  }

  void _unregisterTrigger(BuildContext context) {
    if (_triggerContext != context) return;
    _triggerContext = null;
    _triggerFocus = null;
    if (_hasOpenLayer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasOpenLayer && _triggerContext == null) {
          _setOpen(false, immediate: true, restoreFocus: false);
        }
      });
    }
  }

  void _registerAnchor(BuildContext context) => _anchorContext = context;

  void _anchorMoved() {
    // A sheet rises from the screen's foot wherever its trigger is, as the
    // page beneath it recedes and the trigger's press settles.
    if (!_open || _sheet || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _open) setState(() {});
    });
  }

  void _unregisterAnchor(BuildContext context) {
    if (_anchorContext != context) return;
    _anchorContext = null;
    if (_hasOpenLayer && _triggerContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _hasOpenLayer &&
            _anchorContext == null &&
            _triggerContext == null) {
          _setOpen(false, immediate: true, restoreFocus: false);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _suspended = state != AppLifecycleState.resumed;
    if (_suspended) {
      _dismissForLifecycle();
    } else {
      _scheduleSync();
    }
  }

  @override
  void didChangeMetrics() {
    // Scaffold may consume keyboard insets before they reach the trigger.
    if ((_sheet || _hasOpenLayer) && mounted) setState(() {});
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.viewId != View.of(context).viewId) return;
    _suspended = event.state == ViewFocusState.unfocused;
    if (_suspended) {
      _dismissForLifecycle();
    } else {
      _scheduleSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    final trigger = _PopoverRootScope(
      state: this,
      open: _open,
      child: widget.child,
    );
    if (_sheet) {
      final sheetOpen = _syncScheduled && !_suspended && _tickersEnabled
          ? widget.open ?? _open
          : _open;
      final adaptiveMenu =
          widget.mobileSheetVariant == DSheetVariant.adaptiveMenu &&
          !widget.fullScreenOnMobile;
      final media = MediaQuery.of(context);
      final view = View.of(context);
      return MediaQuery(
        data: media.copyWith(
          // The sheet reads like every other sheet, even when reference-sized
          // chrome opens it. The trigger below keeps its own scale.
          textScaler:
              DReferenceTextScale.readingScalerOf(context) ?? media.textScaler,
          viewInsets: media.viewInsets.copyWith(
            bottom: math.max(
              media.viewInsets.bottom,
              view.viewInsets.bottom / view.devicePixelRatio,
            ),
          ),
        ),
        child: DSheet<void>(
          initialFocusNode:
              widget.initialFocusNode ?? (adaptiveMenu ? _menuFocus : null),
          open: sheetOpen,
          onOpenChangeComplete: widget.onOpenChangeComplete,
          restoreFocus: widget.restoreFocus,
          // A controlled sheet can open before this popover captures focus.
          // In that frame the dialog captures the active editor itself.
          finalFocusNode: sheetOpen && !_open
              ? null
              : _previousFocus ?? _triggerFocus,
          onOpenChanged: (details) {
            if (details.open) return;
            _request(false, switch (details.reason) {
              DSheetChangeReason.barrier => DPopoverChangeReason.outsidePress,
              DSheetChangeReason.escape => DPopoverChangeReason.escape,
              DSheetChangeReason.routeRemoved => DPopoverChangeReason.lifecycle,
              _ => DPopoverChangeReason.closePress,
            }, DPopoverInteraction.imperative);
          },
          // The real keyboard inset is for the sheet. The trigger keeps the
          // environment it was placed in, as it does when the popover floats,
          // since a trigger can be a whole surface whose ancestors decided
          // how it should see the keyboard.
          trigger: DSheetTrigger(
            builder: (_, _) => MediaQuery(data: media, child: trigger),
          ),
          content: DSheetContent(
            side: DSheetSide.bottom,
            variant: widget.fullScreenOnMobile
                ? DSheetVariant.standard
                : widget.mobileSheetVariant,
            showCloseButton: !adaptiveMenu && widget.mobileSheetShowCloseButton,
            sizeToContent: widget.mobileSheetSizeToContent,
            keepFootInView: adaptiveMenu && widget.mobileSheetKeepFootInView,
            avoidKeyboard: !adaptiveMenu || widget.mobileSheetAvoidKeyboard,
            initiallyExpanded: widget.mobileSheetInitiallyExpanded,
            contentLoading: widget.mobileSheetContentLoading,
            semanticLabel: widget.content.semanticLabel,
            topBottomMaxHeightFactor: adaptiveMenu
                ? null
                : widget.fullScreenOnMobile
                ? 1
                : .8,
            inset: widget.fullScreenOnMobile,
            fillAvailableHeight: widget.fullScreenOnMobile,
            scrollWholeSheet: false,
            children: [
              DSheetHeader(
                children: [
                  if (widget.mobileSheetShowTitle ?? !adaptiveMenu)
                    DSheetTitle(
                      child: Text(
                        widget.content.semanticLabel ?? context.l10n.options,
                      ),
                    ),
                ],
              ),
              Flexible(
                child: DJoinedControlScope.boundary(
                  child: _PopoverScope(
                    close: () => _request(
                      false,
                      DPopoverChangeReason.closePress,
                      DPopoverInteraction.imperative,
                    ),
                    child: adaptiveMenu
                        ? Focus(
                            focusNode: _menuFocus,
                            child: Padding(
                              padding: widget.content.padding,
                              child: widget.content.child,
                            ),
                          )
                        : widget.fullScreenOnMobile
                        ? SizedBox.expand(child: widget.content.child)
                        : widget.content.child,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _PopoverRootScope(
      state: this,
      open: _open,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: _guardComposingEscape,
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: (context, info) =>
              Theme(data: Theme.of(context), child: _overlay(context, info)),
          child: widget.child,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _completeBelow();
    _hoverClose?.cancel();
    _tickerMode?.removeListener(_tickerModeChanged);
    _DPopoverLayers.deactivate(this);
    _controller._detach(this);
    _open = false;
    _syncGlobalListeners();
    DOverlayObservers.remove(this);
    _allocatedCurve?.dispose();
    _allocatedAnimation?.dispose();
    _allocatedSurfaceFocus?.dispose();
    _allocatedMenuFocus?.dispose();
    _allocatedController?.dispose();
    super.dispose();
  }
}

class _PopoverDismissAction extends Action<DismissIntent> {
  _PopoverDismissAction(this.owner);

  final _DPopoverState owner;

  @override
  bool isEnabled(DismissIntent intent) => !owner._focusedEditorIsComposing;

  @override
  Object? invoke(DismissIntent intent) {
    owner._request(
      false,
      DPopoverChangeReason.escape,
      DPopoverInteraction.keyboard,
    );
    return null;
  }
}

class _PopoverRootScope extends InheritedWidget {
  const _PopoverRootScope({
    required this.state,
    required this.open,
    required super.child,
  });

  final _DPopoverState state;
  final bool open;

  static _DPopoverState of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_PopoverRootScope>();
    assert(
      scope != null,
      'DPopoverTrigger and DPopoverAnchor require DPopover.',
    );
    return scope!.state;
  }

  @override
  bool updateShouldNotify(_PopoverRootScope oldWidget) =>
      open != oldWidget.open;
}

/// Composes an existing action widget with popover state and activation.
class DPopoverTrigger extends StatefulWidget {
  const DPopoverTrigger({super.key, required this.builder, this.focusNode});

  final DPopoverTriggerBuilder builder;
  final FocusNode? focusNode;

  @override
  State<DPopoverTrigger> createState() => _DPopoverTriggerWidgetState();
}

class _DPopoverTriggerWidgetState extends State<DPopoverTrigger> {
  late FocusNode _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? _ownedFocus;
  _DPopoverState? _root;
  DPopoverInteraction? _pointerInteraction;

  DPopoverInteraction _resolveInteraction(DPopoverInteraction? supplied) {
    if (supplied != null) return supplied;
    final pointer = _pointerInteraction;
    _pointerInteraction = null;
    if (pointer != null) return pointer;
    return FocusManager.instance.highlightMode == FocusHighlightMode.traditional
        ? DPopoverInteraction.keyboard
        : DPopoverInteraction.mouse;
  }

  @override
  void initState() {
    super.initState();
    _ownedFocus = FocusNode(debugLabel: 'DPopover trigger');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _root = _PopoverRootScope.of(context).._registerTrigger(context, _focus);
  }

  @override
  void didUpdateWidget(DPopoverTrigger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _root?._registerTrigger(context, _focus);
    }
  }

  @override
  Widget build(BuildContext context) {
    final root = _PopoverRootScope.of(context);
    final trigger = _PopoverAnchorTracker(
      onTransformChanged: root._open ? root._anchorMoved : null,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) =>
            _pointerInteraction = root._interactionFor(event.kind),
        child: widget.builder(
          context,
          DPopoverTriggerState(
            open: root._open,
            focusNode: _focus,
            openPopover: ([interaction]) => root._request(
              true,
              DPopoverChangeReason.triggerPress,
              _resolveInteraction(interaction),
            ),
            closePopover: () => root._request(
              false,
              DPopoverChangeReason.triggerPress,
              _resolveInteraction(null),
            ),
            toggle: ([interaction]) =>
                root._toggleTrigger(_resolveInteraction(interaction)),
          ),
        ),
      ),
    );
    if (!root._canPreview) return trigger;
    return MouseRegion(
      onEnter: root._enterTrigger,
      onExit: (event) {
        if (event.kind != PointerDeviceKind.mouse) return;
        root._triggerHovered = false;
        root._scheduleHoverClose();
      },
      child: trigger,
    );
  }

  @override
  void dispose() {
    _root?._unregisterTrigger(context);
    _ownedFocus.dispose();
    super.dispose();
  }
}

/// Marks a descendant as the popup's positioning anchor.
class DPopoverAnchor extends StatefulWidget {
  const DPopoverAnchor({super.key, required this.child});

  final Widget child;

  @override
  State<DPopoverAnchor> createState() => _DPopoverAnchorState();
}

class _DPopoverAnchorState extends State<DPopoverAnchor> {
  _DPopoverState? _root;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _root = _PopoverRootScope.of(context).._registerAnchor(context);
  }

  @override
  Widget build(BuildContext context) => _PopoverAnchorTracker(
    onTransformChanged: _root!._open ? _root!._anchorMoved : null,
    child: widget.child,
  );

  @override
  void deactivate() {
    _root?._unregisterAnchor(context);
    super.deactivate();
  }

  @override
  void dispose() {
    _root?._unregisterAnchor(context);
    super.dispose();
  }
}

/// The styled popup and its positioning policy.
class DPopoverContent extends StatelessWidget {
  const DPopoverContent({
    super.key,
    required this.child,
    this.semanticLabel,
    this.side = DPopoverSide.bottom,
    this.align = DPopoverAlign.center,
    this.sideOffset = DSpacing.controlGap,
    this.alignOffset = 0,
    this.sideCollision = DPopoverCollision.flip,
    this.alignCollision = DPopoverCollision.shift,
    this.collisionPadding = 5,
    this.collisionBoundary,
    this.width = 288,
    this.constraints = const BoxConstraints(),
    this.padding = const EdgeInsets.all(10),
    this.scrollable = true,
    this.variant = DPopoverVariant.standard,
    this.motion = DPopoverMotion.standard,
    this.centered = false,
    this.cornerRadius,
    this.placementResolver,
    this.sizeAnimationDuration,
    this.sizeAnimationCurve = Curves.easeOut,
  }) : assert(width == null || width > 0),
       assert(cornerRadius == null || cornerRadius >= 0),
       assert(sideOffset >= 0),
       assert(collisionPadding >= 0);

  final Widget child;
  final String? semanticLabel;
  final DPopoverSide side;
  final DPopoverAlign align;
  final double sideOffset;
  final double alignOffset;
  final DPopoverCollision sideCollision;
  final DPopoverCollision alignCollision;
  final double collisionPadding;
  final Rect? collisionBoundary;

  /// A fixed popup width. Null sizes the popup to its intrinsic content width,
  /// clamped by [constraints] and the available collision boundary.
  final double? width;
  final BoxConstraints constraints;
  final EdgeInsetsGeometry padding;
  final DPopoverVariant variant;
  final DPopoverMotion motion;

  /// Centers an unanchored picker within the safe collision boundary.
  final bool centered;

  /// Uniform popup corner radius. Null keeps the Native popover default.
  final double? cornerRadius;

  /// Smoothly interpolates the popup surface when its content size changes.
  ///
  /// This remains opt-in because ordinary popovers do not swap between
  /// differently sized views. Composite owners such as Navigation Menu use it
  /// to keep their shared viewport continuous while switching content.
  final Duration? sizeAnimationDuration;
  final Curve sizeAnimationCurve;

  /// Optional component-specific positioning. It receives only resolved
  /// geometry and returns an overlay-local content origin. Returning null uses
  /// [DPopoverPlacement.defaultOffset]; Popover remains the collision,
  /// lifecycle and overlay owner.
  final DPopoverPlacementResolver? placementResolver;

  /// Whether the styled surface supplies its own [SingleChildScrollView].
  /// Set false when the caller owns a bounded lazy or independently controlled
  /// viewport and therefore accepts responsibility for overflow. The popover
  /// never owns or disposes that viewport's controller.
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: tokens.foreground,
      fontSize: DControlStyle.menuFontSizeOf(context),
      height: DiscourseTypography.lineHeightSmall,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      decoration: TextDecoration.none,
    );
    final radius = cornerRadius ?? DRadius.popover;
    final fill = variant == DPopoverVariant.timeline
        ? Color.lerp(tokens.background, tokens.foreground, .03)!
        : tokens.surface;
    final edge = variant == DPopoverVariant.timeline
        ? Color.lerp(tokens.background, tokens.foreground, .22)!
        : DControlStyle.outlineBorder(
            tokens,
            dark: Theme.of(context).brightness == Brightness.dark,
          );
    final content = scrollable
        ? SingleChildScrollView(primary: false, padding: padding, child: child)
        : Padding(padding: padding, child: child);
    final shape = BorderRadius.circular(radius);
    final edges = DSurfaceEdges.resolve(context, DSurfaceDepth.menu);
    Widget decorate(Widget content) => CustomPaint(
      painter: edges.castPainter(shape),
      foregroundPainter: _PopoverRingPainter(color: edge, radius: radius),
      child: DecoratedBox(
        decoration: BoxDecoration(color: fill, borderRadius: shape),
        child: CustomPaint(
          painter: edges.insetPainter(shape),
          child: Material(
            type: MaterialType.transparency,
            textStyle: style,
            child: content,
          ),
        ),
      ),
    );

    late final Widget surface;
    final animationDuration = sizeAnimationDuration;
    if (animationDuration == null) {
      Widget decorated = decorate(content);
      if (width == null) decorated = IntrinsicWidth(child: decorated);
      surface = ConstrainedBox(
        constraints: width == null
            ? constraints
            : constraints.copyWith(minWidth: width, maxWidth: width),
        child: decorated,
      );
    } else {
      Widget target = ConstrainedBox(
        constraints: width == null
            ? constraints
            : constraints.copyWith(minWidth: width, maxWidth: width),
        child: content,
      );
      if (width == null) target = IntrinsicWidth(child: target);
      final duration = DMotion.duration(context, animationDuration);
      surface = decorate(
        duration == Duration.zero
            ? target
            : AnimatedSize(
                alignment: switch (align) {
                  DPopoverAlign.start => AlignmentDirectional.topStart,
                  DPopoverAlign.center => Alignment.topCenter,
                  DPopoverAlign.end => AlignmentDirectional.topEnd,
                },
                duration: duration,
                curve: sizeAnimationCurve,
                clipBehavior: Clip.hardEdge,
                child: target,
              ),
      );
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: semanticLabel,
      child: DefaultTextStyle(
        style: style,
        child: IconTheme.merge(
          data: IconThemeData(color: tokens.foreground, size: 16),
          child: surface,
        ),
      ),
    );
  }
}

/// CSS rings sit outside an element and therefore do not consume popup width.
/// Inflating the stroke center by half its width reproduces that geometry.
class _PopoverRingPainter extends CustomPainter {
  const _PopoverRingPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = .5;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(0.25),
        Radius.circular(radius + 0.25),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_PopoverRingPainter oldDelegate) =>
      color != oldDelegate.color || radius != oldDelegate.radius;
}

class DPopoverHeader extends StatelessWidget {
  const DPopoverHeader({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 2,
    children: children,
  );
}

class DPopoverTitle extends StatelessWidget {
  const DPopoverTitle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontWeight: FontWeight.w500),
      child: child,
    ),
  );
}

class DPopoverDescription extends StatelessWidget {
  const DPopoverDescription({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: TextStyle(color: DTokens.of(context).mutedForeground),
    child: child,
  );
}

/// Composes a nested action with the nearest popover's close operation.
class DPopoverClose extends StatelessWidget {
  const DPopoverClose({super.key, required this.builder});

  final DPopoverCloseBuilder builder;

  /// The nearest popover's close operation, or null for content that is also
  /// shown outside one.
  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PopoverScope>()?.close;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_PopoverScope>();
    assert(scope != null, 'DPopoverClose must be inside DPopoverContent.');
    return builder(context, scope!.close);
  }
}

class _PopoverScope extends InheritedWidget {
  const _PopoverScope({
    super.key,
    this.owner,
    required this.close,
    required super.child,
    this.preview = false,
  });

  final VoidCallback close;
  final bool preview;
  final _DPopoverState? owner;

  @override
  bool updateShouldNotify(_PopoverScope oldWidget) =>
      close != oldWidget.close ||
      preview != oldWidget.preview ||
      owner != oldWidget.owner;
}

class _PopoverAnchorTracker extends SingleChildRenderObjectWidget {
  const _PopoverAnchorTracker({
    required this.onTransformChanged,
    required super.child,
  });

  final VoidCallback? onTransformChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPopoverAnchorTracker(onTransformChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderPopoverAnchorTracker renderObject,
  ) => renderObject.onTransformChanged = onTransformChanged;
}

class _RenderPopoverAnchorTracker extends RenderProxyBox {
  _RenderPopoverAnchorTracker(this.onTransformChanged);

  VoidCallback? onTransformChanged;
  Offset? _lastOrigin;
  Size? _lastSize;

  @override
  void paint(PaintingContext context, Offset offset) {
    // Closed popovers cannot reposition content. Avoid walking the render
    // ancestors for every trigger on every paint while they are closed.
    final onChanged = onTransformChanged;
    if (onChanged == null) {
      _lastOrigin = null;
      _lastSize = null;
      super.paint(context, offset);
      return;
    }
    // The overlay can be laid out before an anchor that moved in the frame
    // that opened it, as a context menu's anchor does when it jumps to the
    // pointer, and a closed tracker keeps no baseline to detect that move.
    // The first paint after opening therefore always reports a change.
    final origin = localToGlobal(Offset.zero);
    if (_lastOrigin != origin || _lastSize != size) onChanged();
    _lastOrigin = origin;
    _lastSize = size;
    super.paint(context, offset);
  }
}

class _PopoverPositioner extends SingleChildRenderObjectWidget {
  const _PopoverPositioner({
    required this.target,
    required this.boundary,
    required this.content,
    required this.direction,
    required this.animation,
    required super.child,
  });

  final Rect target;
  final Rect boundary;
  final DPopoverContent content;
  final TextDirection direction;
  final Animation<double> animation;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPopover(this);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderPopover renderObject,
  ) => renderObject.configuration = this;
}

class _RenderPopover extends RenderShiftedBox {
  _RenderPopover(this._configuration) : super(null);

  _PopoverPositioner _configuration;
  DPopoverSide _side = DPopoverSide.bottom;
  Offset _transformOrigin = Offset.zero;

  set configuration(_PopoverPositioner value) {
    if (_configuration.animation != value.animation && attached) {
      _configuration.animation.removeListener(_animationChanged);
      value.animation.addListener(_animationChanged);
    }
    _configuration = value;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _configuration.animation.addListener(_animationChanged);
  }

  @override
  void detach() {
    _configuration.animation.removeListener(_animationChanged);
    super.detach();
  }

  void _animationChanged() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  DPopoverSide _physical(DPopoverSide side) => switch (side) {
    DPopoverSide.inlineStart =>
      _configuration.direction == TextDirection.ltr
          ? DPopoverSide.left
          : DPopoverSide.right,
    DPopoverSide.inlineEnd =>
      _configuration.direction == TextDirection.ltr
          ? DPopoverSide.right
          : DPopoverSide.left,
    _ => side,
  };

  DPopoverSide _opposite(DPopoverSide side) => switch (side) {
    DPopoverSide.top => DPopoverSide.bottom,
    DPopoverSide.bottom => DPopoverSide.top,
    DPopoverSide.left => DPopoverSide.right,
    _ => DPopoverSide.left,
  };

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = _configuration;
    final config = c.content;
    final boundary = c.boundary.deflate(config.collisionPadding);
    _side = _physical(config.side);
    final customPlacement = config.placementResolver != null || config.centered;
    final boundaryConstraints = BoxConstraints(
      maxWidth: math.max(0, boundary.width),
      maxHeight: math.max(0, boundary.height),
    );
    final singleLayout = config.sizeAnimationDuration != null;
    var childSize = singleLayout
        ? child!.getDryLayout(boundaryConstraints)
        : (child!..layout(boundaryConstraints, parentUsesSize: true)).size;
    final vertical = _side == DPopoverSide.top || _side == DPopoverSide.bottom;
    double room(DPopoverSide side) => switch (side) {
      DPopoverSide.top => c.target.top - boundary.top - config.sideOffset,
      DPopoverSide.bottom =>
        boundary.bottom - c.target.bottom - config.sideOffset,
      DPopoverSide.left => c.target.left - boundary.left - config.sideOffset,
      _ => boundary.right - c.target.right - config.sideOffset,
    };
    if (config.sideCollision == DPopoverCollision.flip) {
      final opposite = _opposite(_side);
      final extent = vertical ? childSize.height : childSize.width;
      // A centred trigger leaves equal room on both sides up to rounding
      // noise; only genuinely more room justifies leaving the requested side.
      if (extent > room(_side) &&
          room(opposite) - room(_side) > precisionErrorTolerance) {
        _side = opposite;
      }
    }
    final placedVertical =
        _side == DPopoverSide.top || _side == DPopoverSide.bottom;
    if (config.sideCollision == DPopoverCollision.flip) {
      child!.layout(
        BoxConstraints(
          maxWidth: math.max(
            0,
            placedVertical || customPlacement ? boundary.width : room(_side),
          ),
          maxHeight: math.max(
            0,
            customPlacement
                ? boundary.height
                : placedVertical
                ? room(_side)
                : boundary.height,
          ),
        ),
        parentUsesSize: true,
      );
      childSize = child!.size;
    } else if (singleLayout) {
      child!.layout(boundaryConstraints, parentUsesSize: true);
      childSize = child!.size;
    }
    var align = config.align;
    if (placedVertical && c.direction == TextDirection.rtl) {
      align = switch (align) {
        DPopoverAlign.start => DPopoverAlign.end,
        DPopoverAlign.end => DPopoverAlign.start,
        _ => align,
      };
    }
    double aligned(
      DPopoverAlign placement,
      double start,
      double center,
      double end,
      double extent,
    ) => switch (placement) {
      DPopoverAlign.start => start,
      DPopoverAlign.center => center - extent / 2,
      DPopoverAlign.end => end - extent,
    };
    final logicalOffset =
        config.alignOffset *
        (placedVertical && c.direction == TextDirection.rtl ? -1 : 1);
    Offset place(DPopoverAlign placement) => switch (_side) {
      DPopoverSide.top => Offset(
        aligned(
              placement,
              c.target.left,
              c.target.center.dx,
              c.target.right,
              childSize.width,
            ) +
            logicalOffset,
        c.target.top - config.sideOffset - childSize.height,
      ),
      DPopoverSide.bottom => Offset(
        aligned(
              placement,
              c.target.left,
              c.target.center.dx,
              c.target.right,
              childSize.width,
            ) +
            logicalOffset,
        c.target.bottom + config.sideOffset,
      ),
      DPopoverSide.left => Offset(
        c.target.left - config.sideOffset - childSize.width,
        aligned(
              placement,
              c.target.top,
              c.target.center.dy,
              c.target.bottom,
              childSize.height,
            ) +
            config.alignOffset,
      ),
      _ => Offset(
        c.target.right + config.sideOffset,
        aligned(
              placement,
              c.target.top,
              c.target.center.dy,
              c.target.bottom,
              childSize.height,
            ) +
            config.alignOffset,
      ),
    };
    var offset = place(align);
    offset =
        config.placementResolver?.call(
          DPopoverPlacement(
            target: c.target,
            boundary: boundary,
            contentSize: childSize,
            defaultOffset: offset,
            direction: c.direction,
          ),
        ) ??
        offset;
    if (config.alignCollision == DPopoverCollision.flip &&
        align != DPopoverAlign.center) {
      final overflows = placedVertical
          ? offset.dx < boundary.left ||
                offset.dx + childSize.width > boundary.right
          : offset.dy < boundary.top ||
                offset.dy + childSize.height > boundary.bottom;
      if (overflows) {
        align = align == DPopoverAlign.start
            ? DPopoverAlign.end
            : DPopoverAlign.start;
        final realigned = place(align);
        offset = Offset(realigned.dx, offset.dy);
      }
    }
    var dx = offset.dx;
    var dy = offset.dy;
    if (config.sideCollision == DPopoverCollision.shift ||
        (customPlacement && config.sideCollision != DPopoverCollision.none)) {
      if (placedVertical) {
        dy = dy.clamp(
          boundary.top,
          math.max(boundary.top, boundary.bottom - childSize.height),
        );
      } else {
        dx = dx.clamp(
          boundary.left,
          math.max(boundary.left, boundary.right - childSize.width),
        );
      }
    }
    if (config.alignCollision == DPopoverCollision.shift) {
      if (placedVertical) {
        dx = dx.clamp(
          boundary.left,
          math.max(boundary.left, boundary.right - childSize.width),
        );
      } else {
        dy = dy.clamp(
          boundary.top,
          math.max(boundary.top, boundary.bottom - childSize.height),
        );
      }
    }
    offset = config.centered
        ? boundary.center - Offset(childSize.width / 2, childSize.height / 2)
        : Offset(dx, dy);
    (child!.parentData! as BoxParentData).offset = offset;
    final anchor = c.target.center - offset;
    _transformOrigin = switch (_side) {
      DPopoverSide.top => Offset(
        anchor.dx,
        childSize.height + config.sideOffset,
      ),
      DPopoverSide.bottom => Offset(anchor.dx, -config.sideOffset),
      DPopoverSide.left => Offset(
        childSize.width + config.sideOffset,
        anchor.dy,
      ),
      _ => Offset(-config.sideOffset, anchor.dy),
    };
  }

  Matrix4 get _contentTransform {
    final value = _configuration.animation.value;
    final origin = (child!.parentData! as BoxParentData).offset;
    final motion = _configuration.content.motion;
    if (motion == DPopoverMotion.fade) {
      return Matrix4.translationValues(origin.dx, origin.dy, 0);
    }
    final picker = motion == DPopoverMotion.picker;
    final slide = picker ? 0.0 : (1 - value) * 8;
    final delta = switch (_side) {
      DPopoverSide.top => Offset(0, slide),
      DPopoverSide.bottom => Offset(0, -slide),
      DPopoverSide.left => Offset(slide, 0),
      _ => Offset(-slide, 0),
    };
    final scale = picker ? .97 + value * .03 : .95 + value * .05;
    final transformOrigin = picker
        ? Offset(0, child!.size.height)
        : _transformOrigin;
    final pivot = origin + transformOrigin;
    return Matrix4.identity()
      ..translateByDouble(pivot.dx + delta.dx, pivot.dy + delta.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-transformOrigin.dx, -transformOrigin.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final value = _configuration.animation.value;
    if (value <= 0 || child!.size.isEmpty) {
      layer = null;
      return;
    }
    void paintSurface(PaintingContext context, Offset offset) {
      context.pushTransform(needsCompositing, offset, _contentTransform, (
        context,
        offset,
      ) {
        context.paintChild(child!, offset);
      });
    }

    {
      layer = context.pushOpacity(
        offset,
        (255 * value).round(),
        paintSurface,
        oldLayer: layer as OpacityLayer?,
      );
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    assert(child == this.child);
    transform.multiply(_contentTransform);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_configuration.animation.value <= 0) return false;
    return result.addWithPaintTransform(
      transform: _contentTransform,
      position: position,
      hitTest: (result, transformed) =>
          child!.hitTest(result, position: transformed),
    );
  }
}
