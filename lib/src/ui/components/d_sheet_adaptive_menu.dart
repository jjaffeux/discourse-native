part of 'd_sheet.dart';

class _DSheetKeyboardFrame {
  _DSheetKeyboardFrame(this.inset, this.duration, this.elapsed, this.curve);

  final double inset;
  final Duration duration;
  final Duration elapsed;
  final Curve curve;

  static _DSheetKeyboardFrame? parse(Object? value) {
    if (value is! Map) return null;
    double? number(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    final inset = number(value['bottomInset']);
    final seconds = number(value['duration']);
    if (inset == null || inset < 0 || seconds == null || seconds < 0) {
      return null;
    }
    final duration = Duration(microseconds: (seconds * 1000000).round());
    final elapsed = Duration(
      microseconds:
          ((number(value['elapsed']) ?? 0).clamp(0, seconds) * 1000000).round(),
    );
    Curve curve = switch (value['curve']) {
      1 => Curves.easeIn,
      2 => Curves.easeOut,
      3 => Curves.linear,
      _ => Curves.easeInOut,
    };
    final points = value['controlPoints'];
    if (points is List &&
        points.length == 4 &&
        points.every((p) => number(p) != null)) {
      curve = Cubic(
        number(points[0])!,
        number(points[1])!,
        number(points[2])!,
        number(points[3])!,
      );
    }
    final samples = value['samples'];
    if (samples is List &&
        samples.length >= 2 &&
        samples.every((p) => number(p) != null)) {
      curve = _DSheetKeyboardSampledCurve([
        for (final sample in samples) number(sample)!,
      ]);
    }
    final spring = value['spring'];
    if (spring is Map) {
      final mass = number(spring['mass']);
      final stiffness = number(spring['stiffness']);
      final damping = number(spring['damping']);
      final velocity = number(spring['velocity']);
      if (mass != null &&
          mass > 0 &&
          stiffness != null &&
          stiffness > 0 &&
          damping != null &&
          damping >= 0 &&
          velocity != null &&
          seconds > 0) {
        final simulation = SpringSimulation(
          SpringDescription(mass: mass, stiffness: stiffness, damping: damping),
          0,
          1,
          velocity,
        );
        final progressAtEnd = simulation.x(seconds);
        if (progressAtEnd.isFinite && progressAtEnd > 0) {
          curve = _DSheetKeyboardSpring(simulation, seconds, progressAtEnd);
        }
      }
    }
    return _DSheetKeyboardFrame(inset, duration, elapsed, curve);
  }

  Duration get remaining => duration - elapsed;
  Curve get remainingCurve =>
      elapsed == Duration.zero || duration == Duration.zero
      ? curve
      : _DSheetKeyboardRemainingCurve(
          curve,
          elapsed.inMicroseconds / duration.inMicroseconds,
        );
}

class _DSheetKeyboardRemainingCurve extends Curve {
  const _DSheetKeyboardRemainingCurve(this.curve, this.start);
  final Curve curve;
  final double start;

  @override
  double transformInternal(double t) {
    final from = curve.transform(start);
    return from >= 1
        ? 1
        : ((curve.transform(start + (1 - start) * t) - from) / (1 - from))
              .clamp(0.0, 1.0);
  }
}

// Android exposes its keyboard interpolator only as a function, so the runner
// sends evenly spaced values of it.
class _DSheetKeyboardSampledCurve extends Curve {
  const _DSheetKeyboardSampledCurve(this.samples);
  final List<double> samples;

  @override
  double transformInternal(double t) {
    final position = t * (samples.length - 1);
    final index = math.min(position.floor(), samples.length - 2);
    final from = samples[index];
    return from + (samples[index + 1] - from) * (position - index);
  }
}

class _DSheetKeyboardSpring extends Curve {
  const _DSheetKeyboardSpring(
    this.simulation,
    this.seconds,
    this.progressAtEnd,
  );
  final SpringSimulation simulation;
  final double seconds;
  final double progressAtEnd;

  // The spring may still be moving when the native keyboard deadline arrives.
  // Normalize to its position at that deadline so the last frame cannot jump.
  @override
  double transformInternal(double t) =>
      (simulation.x(t * seconds) / progressAtEnd).clamp(0.0, 1.0);
}

// The iOS and Android 11+ runners supply the keyboard's target and timing
// before it moves. Older bridges and other hosts retain the settled-metrics
// fallback.
abstract final class _DSheetKeyboardTransitions {
  static const _channel = MethodChannel('org.discourse.native/keyboard');
  static final ready = ValueNotifier<bool?>(null);
  static final frame = ValueNotifier<_DSheetKeyboardFrame?>(null);
  static bool _installed = false;
  static int _revision = 0;
  static int _queryRevision = 0;

  static Future<void> refresh() async {
    if (!_installed) {
      _installed = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'keyboardReady' && call.arguments is bool) {
          _revision++;
          ready.value = call.arguments as bool;
        } else if (call.method == 'keyboardTransition') {
          final transition = _DSheetKeyboardFrame.parse(call.arguments);
          if (transition != null) {
            _revision++;
            frame.value = transition;
          }
        }
      });
    }
    final revision = _revision;
    final queryRevision = ++_queryRevision;
    bool? value;
    _DSheetKeyboardFrame? transition;
    try {
      transition = _DSheetKeyboardFrame.parse(
        await _channel.invokeMethod<Object?>('keyboardTransition'),
      );
    } on MissingPluginException {
      transition = null;
    } on PlatformException {
      transition = null;
    }
    try {
      value = await _channel.invokeMethod<bool>('keyboardReady');
    } on MissingPluginException {
      value = null;
    } on PlatformException {
      value = null;
    }
    if (revision == _revision && queryRevision == _queryRevision) {
      frame.value = transition;
      ready.value = value;
    }
  }
}

class _DSheetAdaptiveMenuScope extends InheritedWidget {
  const _DSheetAdaptiveMenuScope({
    required this.menu,
    required this.expanded,
    required this.canCollapse,
    required super.child,
  });

  final _DSheetAdaptiveMenuState menu;
  final bool expanded;
  final bool canCollapse;

  @override
  bool updateShouldNotify(_DSheetAdaptiveMenuScope oldWidget) =>
      menu != oldWidget.menu ||
      expanded != oldWidget.expanded ||
      canCollapse != oldWidget.canCollapse;
}

class _DSheetAdaptiveMenu extends StatefulWidget {
  const _DSheetAdaptiveMenu({
    required this.presentation,
    required this.onDismiss,
    required this.retained,
    required this.sizeToContent,
    required this.keepFootInView,
    required this.holdContentHeight,
    required this.initiallyExpanded,
    required this.contentLoading,
    required this.avoidKeyboard,
    required this.expandUnderStatusBar,
    this.restAt,
    this.initialFocusNode,
    this.onDismissRequested,
  });

  final DDialogPresentation presentation;
  final VoidCallback? onDismiss;
  final bool retained;
  final bool sizeToContent;
  final bool keepFootInView;
  final bool holdContentHeight;
  final bool initiallyExpanded;
  final bool contentLoading;
  final bool avoidKeyboard;
  final bool expandUnderStatusBar;
  final GlobalKey? restAt;
  final FocusNode? initialFocusNode;
  final VoidCallback? onDismissRequested;

  @override
  State<_DSheetAdaptiveMenu> createState() => _DSheetAdaptiveMenuState();
}

class _DSheetAdaptiveCloseSimulation extends Simulation {
  _DSheetAdaptiveCloseSimulation(this.initialValue);

  static const _duration = .24;
  final double initialValue;

  @override
  double x(double time) {
    final t = (time / _duration).clamp(0.0, 1.0);
    return initialValue * (1 - t * t * (3 - 2 * t));
  }

  @override
  double dx(double time) {
    final t = (time / _duration).clamp(0.0, 1.0);
    return -6 * initialValue * t * (1 - t) / _duration;
  }

  @override
  bool isDone(double time) => time >= _duration;
}

class _DSheetAdaptiveMenuState extends State<_DSheetAdaptiveMenu>
    with
        TickerProviderStateMixin,
        _DSheetKeyboardCoverRefresh<_DSheetAdaptiveMenu>
    implements _DSheetDismissMotion {
  static const _duration = Duration(milliseconds: 280);
  static const _curve = Cubic(.32, .72, 0, 1);
  final _surface = GlobalKey();
  late final _travel = AnimationController.unbounded(vsync: this);
  late final _keyboardPlacement = AnimationController(
    vsync: this,
    duration: _duration,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _keyboardInsetAnimation = AnimationController.unbounded(
    vsync: this,
  );
  _DSheetKeyboardFrame? _nativeKeyboardFrame;
  double _viewKeyboardInset = 0;
  ({double inset, double offset})? _keyboardRise;

  // A held sheet reaches its keyboard height in step with the keyboard,
  // starting from its height when the keyboard began to move.
  ({double from, double to, double height})? _heldRise;
  // The sheet opens still at its rest line; only a light passes over its
  // swipe hint once it has settled.
  late final _shineClock = AnimationController(
    vsync: this,
    duration: DSwipeHint.hold,
  );
  Timer? _shineNext;
  bool _shineTaken = false;

  void _cancelShine() {
    _shineTaken = true;
    _shineNext?.cancel();
    _shineClock.value = 0;
  }

  void _scheduleShine() {
    if (widget.restAt == null || _shineTaken || _contentLoading || !_animate) {
      return;
    }
    _shineTaken = true;
    _shineNext = Timer(const Duration(milliseconds: 700), () {
      if (mounted && !_interacted) _shineClock.forward(from: 0);
    });
  }

  double _low = 0;
  double _fixedLow = 0;

  // The keyboard removes the lower stop before the sheet reaches full height.
  // Keep its height limit so the foot stays anchored through the rise.
  double _footDetent = 0;

  // A sheet that keeps its foot in view is laid out no taller than what is in
  // view. Its full height is read whenever a layout was not cut short of it.
  double _fullHeight = 0;
  double _measuredHeight = 0;
  double _laidHeightOffset = 0;
  double _laidCap = double.infinity;
  double _room = 0;
  double _viewportHeight = 0;
  double _keyboard = 0;
  bool _measured = false;
  bool _interacted = false;
  bool _dragging = false;
  bool _scrollDrag = false;
  bool _expansionGesture = false;
  bool _scheduled = false;
  bool _contentLayoutPending = false;
  // A sheet opened with showDSheet fixes contentLoading when it opens, so the
  // DSheetContent inside reports its own loading here.
  bool _contentReportsLoading = false;
  bool get _contentLoading => widget.contentLoading || _contentReportsLoading;

  void _reportContentLoading(bool loading) {
    if (loading == _contentReportsLoading) return;
    _contentReportsLoading = loading;
    if (loading) return;
    _contentLayoutPending = true;
    // The loaded content may rest on the placeholder's line, which measures
    // no change; it still owes the shine the placeholder was refused.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleShine();
    });
  }

  bool _raiseForKeyboard = false;
  bool _expanded = true;
  bool _fullyExpanded = false;
  bool _keyboardSettled = false;
  bool _keyboardMinimumElapsed = false;
  bool _keyboardMetricsStable = false;
  Timer? _keyboardMinimum;
  Timer? _keyboardStability;
  Timer? _wheelEnd;

  late final _restScroll = _DSheetRestScrollController(this);

  // Where the expanded chrome wants the whole-sheet scroll when the sheet
  // reaches full height; null without expanded chrome.
  double? Function()? _expansionScrollTarget;

  /// Scrolls the content to where expansion leaves it in step with the
  /// sheet's own rise, so rising and scrolling read as one motion.
  void _scrollIntoExpansion({bool again = true}) {
    if (_expansionScrollTarget == null || !_restScroll.hasClients) return;
    final target = _expansionScrollTarget!();
    if (target == null) {
      // The compact header is built once the sheet starts to rise; it can be
      // measured a frame into an expansion that began at rest.
      if (again) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pointer == null) _scrollIntoExpansion(again: false);
        });
      }
      return;
    }
    final position = _restScroll.position;
    if (position.pixels >= target - .5) return;
    if (!_animate) {
      position.jumpTo(target);
      return;
    }
    unawaited(
      position.animateTo(target, duration: _duration, curve: _curve).then((_) {
        // Content too short for the target grows once the footer is in.
        if (again &&
            mounted &&
            _pointer == null &&
            _travel.value <= 1 &&
            _restScroll.hasClients &&
            !_restScroll.position.isScrollingNotifier.value) {
          _scrollIntoExpansion(again: false);
        }
      }),
    );
  }

  double _wheelDelta(double delta) {
    if (widget.restAt == null || _exit.geometry != null) return delta;
    _cancelShine();
    _interacted = true;
    if (_travel.value <= 0 && (delta >= 0 || _restScroll.position.pixels > 0)) {
      return delta;
    }
    if (!_dragging) _start();
    final before = _travel.value;
    _update(-delta);
    _wheelEnd?.cancel();
    _wheelEnd = Timer(const Duration(milliseconds: 140), () {
      if (delta > 0 && _travel.value <= _low) {
        _dragging = false;
        _settle(0);
      } else {
        _finish(0);
      }
    });
    return delta + _travel.value - before;
  }

  int? _pointer;
  VelocityTracker? _velocity;
  double _startOffset = 0;
  double _swipeExtent = 1;
  final _exit = _DSheetExitLifecycle<_DSheetMenuExitGeometry>();
  double? _exitVelocity;
  double? _retainedExitHeightOffset;
  double _safeBottom = 0;
  _DSheetDragScopeState? _dragOwner;
  bool _draggedPastDetent = false;

  bool get _animate => !MediaQuery.disableAnimationsOf(context);
  Curve get _presentationCurve =>
      DControlStyle.isTouch(context) ? _sheetMotionCurve : _curve;

  bool get _tracksViewKeyboard =>
      _nativeKeyboardFrame != null &&
      (widget.keepFootInView ||
          (widget.initiallyExpanded && !widget.sizeToContent));

  double get _keyboardInset =>
      _tracksViewKeyboard ? _viewKeyboardInset : _keyboardInsetAnimation.value;

  double get _offset {
    final geometry = _exit.geometry;
    if (geometry == null) {
      final rise = _keyboardRise;
      if (rise == null) return _travel.value;
      final remaining =
          (_nativeKeyboardFrame!.inset - _keyboardInset) /
          (_nativeKeyboardFrame!.inset - rise.inset);
      return rise.offset * remaining.clamp(0.0, 1.0);
    }
    final progress =
        1 - widget.presentation.animation.value / geometry.initialValue;
    return geometry.origin + geometry.distance * progress.clamp(0.0, 1.0);
  }

  double get _heightOffset => _heightOffsetAt(_offset);

  @override
  Listenable get _dismissProgressChanges =>
      Listenable.merge([_travel, widget.presentation.animation]);

  @override
  double get _dismissProgress {
    if (!_draggedPastDetent && _retainedExitHeightOffset == null) return 0;
    return ((_offset - _low) / _swipeExtent).clamp(0, 1);
  }

  double _heightOffsetAt(double offset) => _fullyExpanded
      ? 0
      : math.min(offset, widget.keepFootInView ? _footDetent : _fixedLow);

  @override
  void initState() {
    super.initState();
    _fullyExpanded = widget.initiallyExpanded;
    _travel.addListener(_travelChanged);
    _travel.addStatusListener(_travelStatus);
    _keyboardPlacement.addListener(_changed);
    _keyboardPlacement.addStatusListener(_travelStatus);
    _keyboardInsetAnimation.addListener(_changed);
    _DSheetKeyboardTransitions.ready.addListener(_keyboardTransition);
    _DSheetKeyboardTransitions.frame.addListener(_keyboardFrameChanged);
    unawaited(_DSheetKeyboardTransitions.refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncDragHost();
    final route = ModalRoute.of(context);
    if (identical(route, _exit.route)) return;
    _exit.attach(
      !widget.retained && route is DOverlayRoute<dynamic, Object>
          ? route
          : null,
      _beginExit,
    );
  }

  Simulation? _beginExit() {
    _dismissDisconnectedSheetKeyboard(context);
    if (!_animate) return null;
    _interacted = true;
    final origin = _offset;
    _travel.stop();
    _keyboardPlacement.stop();
    _keyboardInsetAnimation.stop();
    final animationValue = widget.presentation.animation.value;
    final viewport = context.findRenderObject();
    final surface = _surface.currentContext?.findRenderObject();
    final distance = math.max(
      1.0,
      viewport is RenderBox &&
              viewport.hasSize &&
              surface is RenderBox &&
              surface.hasSize
          ? viewport.size.height -
                surface.localToGlobal(Offset.zero, ancestor: viewport).dy
          : _viewportHeight - origin,
    );
    final initialValue = math.max(.001, animationValue);
    _exit.geometry = (
      origin: origin,
      curve: _presentationCurve.transform(animationValue),
      distance: distance,
      initialValue: initialValue,
      keyboard: _keyboardInset,
      safeBottom: _safeBottom,
      heightOffset: _heightOffsetAt(origin),
    );
    if (_exitVelocity == null && _keyboardInset > 0) {
      return _DSheetAdaptiveCloseSimulation(initialValue);
    }
    final velocity = math.max(0.0, _exitVelocity ?? 0);
    return _DSheetDismissSimulation(
      distance,
      velocity,
      initialValue,
      duration: velocity > 0 ? .24 : .18,
    );
  }

  @override
  void didUpdateWidget(_DSheetAdaptiveMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDragHost();
    if (!oldWidget.initiallyExpanded && widget.initiallyExpanded) {
      _interacted = true;
      _settle(0);
    }
    if (oldWidget.contentLoading && !widget.contentLoading) {
      _contentLayoutPending = true;
    }
  }

  void _syncDragHost() {
    final owner =
        widget.retained &&
            (widget.onDismiss != null || widget.onDismissRequested != null) &&
            TickerMode.valuesOf(context).enabled &&
            (ModalRoute.isCurrentOf(context) ?? true)
        ? context.dependOnInheritedWidgetOfExactType<_DSheetDragHost>()?.owner
        : null;
    if (identical(_dragOwner, owner)) return;
    _dragOwner?._detach(this);
    _dragOwner = owner;
    owner?._attach(this);
  }

  void _holdRise(double from, double to) {
    final box = _surface.currentContext?.findRenderObject();
    _heldRise =
        widget.holdContentHeight && to > from && box is RenderBox && box.hasSize
        ? (from: from, to: to, height: box.size.height)
        : null;
  }

  double _heldHeight(double cap) {
    final rise = _heldRise;
    if (rise == null) return cap;
    final progress = ((_keyboardInset - rise.from) / (rise.to - rise.from))
        .clamp(0.0, 1.0);
    return math.min(cap, rise.height + (cap - rise.height) * progress);
  }

  void _keyboardTransition() {
    if (_nativeKeyboardFrame != null) return;
    if (_keyboard <= 0 || _keyboardSettled) return;
    final native = _DSheetKeyboardTransitions.ready.value;
    if (native == true ||
        (native == null && _keyboardMinimumElapsed && _keyboardMetricsStable)) {
      _keyboardSettled = true;
      _raiseForKeyboard = true;
      _holdRise(_keyboardInset, _keyboard);
      _scheduleMeasure();
      if (mounted) setState(() {});
    }
  }

  void _keyboardFrameChanged() {
    final frame = _DSheetKeyboardTransitions.frame.value;
    if (!mounted ||
        !widget.avoidKeyboard ||
        frame == null ||
        _exit.geometry != null ||
        _retainedExitHeightOffset != null ||
        ModalRoute.of(context)?.isCurrent == false ||
        DOverlayRoute.modalCoverCountOf(context).value > 0) {
      return;
    }
    final current = _keyboardInset;
    if (current == 0 && frame.inset == 0 && _nativeKeyboardFrame == null) {
      return;
    }
    if (_tracksViewKeyboard && _nativeKeyboardFrame!.inset == frame.inset) {
      return;
    }
    final origin = _offset;
    _nativeKeyboardFrame = frame;
    _keyboardMinimum?.cancel();
    _keyboardStability?.cancel();
    _raiseForKeyboard = false;
    _keyboardSettled = frame.inset > 0;
    _holdRise(current, frame.inset);
    _interacted = true;
    if (_tracksViewKeyboard) {
      // The view publishes iOS's animated inset on each frame. Use it for both
      // the footer and the rise so they cannot get ahead of the keyboard.
      _keyboard = frame.inset;
      _travel.value = origin;
      _keyboardRise = frame.inset > current && origin > 0 && !_dragging
          ? (inset: current, offset: origin)
          : null;
      if (_keyboardRise == null && frame.inset > 0 && !_dragging) {
        _travel.value = 0;
        _completeExpansion();
      }
      _changed();
      return;
    }
    _keyboard = math.max(current, frame.inset);
    _keyboardInsetAnimation.value = current;
    if (frame.inset == 0) _travel.stop();
    final duration = frame.remaining;
    final curve = frame.remainingCurve;
    if (_animate && duration > Duration.zero) {
      unawaited(
        _keyboardInsetAnimation
            .animateTo(frame.inset, duration: duration, curve: curve)
            .then((_) {
              if (!mounted || !identical(_nativeKeyboardFrame, frame)) return;
              _keyboard = frame.inset;
              _changed();
            }),
      );
      unawaited(
        _keyboardPlacement.animateTo(
          frame.inset > 0 ? 1 : 0,
          duration: duration,
          curve: curve,
        ),
      );
      if (frame.inset > 0) {
        unawaited(_travel.animateTo(0, duration: duration, curve: curve));
      }
    } else {
      _keyboard = frame.inset;
      _keyboardInsetAnimation.value = frame.inset;
      _keyboardPlacement.value = frame.inset > 0 ? 1 : 0;
      if (frame.inset > 0) _travel.value = 0;
    }
    _changed();
  }

  void _keyboardChanged(double keyboard) {
    final opening = _keyboard == 0 && keyboard > 0;
    _keyboard = keyboard;
    _keyboardStability?.cancel();
    if (keyboard == 0) {
      _keyboardMinimum?.cancel();
      _keyboardSettled = false;
      _raiseForKeyboard = false;
      _heldRise = null;
      if (_animate) {
        unawaited(
          _keyboardInsetAnimation.animateTo(
            0,
            duration: _duration,
            curve: _curve,
          ),
        );
        unawaited(_keyboardPlacement.animateTo(0, curve: _curve));
      } else {
        _keyboardInsetAnimation.value = 0;
        _keyboardPlacement.value = 0;
      }
      _keyboardMinimumElapsed = false;
      _keyboardMetricsStable = false;
    } else {
      if (!opening && _keyboardSettled) {
        if (_animate) {
          unawaited(
            _keyboardInsetAnimation.animateTo(
              keyboard,
              duration: _duration,
              curve: _curve,
            ),
          );
        } else {
          _keyboardInsetAnimation.value = keyboard;
        }
      }
      if (opening) {
        _keyboardSettled = _DSheetKeyboardTransitions.ready.value == true;
        _raiseForKeyboard = _keyboardSettled;
        if (_keyboardSettled) _holdRise(_keyboardInset, keyboard);
        _keyboardMinimumElapsed = false;
        _keyboardMinimum = Timer(const Duration(milliseconds: 300), () {
          _keyboardMinimumElapsed = true;
          _keyboardTransition();
        });
      }
      _keyboardMetricsStable = false;
      _keyboardStability = Timer(const Duration(milliseconds: 80), () {
        _keyboardMetricsStable = true;
        _keyboardTransition();
      });
      _interacted = true;
    }
    _scheduleMeasure();
  }

  void _travelChanged() {
    if (_travel.value <= _low) _draggedPastDetent = false;
    _dragOwner?._reportProgress(this);
    // Translation and backdrop dimming listen directly to travel. Rebuild the
    // content's inherited state only when the handle changes Expand/Collapse.
    final expanded = _travel.value <= 1;
    if (expanded == _expanded || !mounted) return;
    _expanded = expanded;
    setState(() {});
    _scheduleMeasure();
  }

  void _travelStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (_travel.value == 0 && _interacted) _completeExpansion();
      _scheduleMeasure();
    }
  }

  void _completeExpansion() {
    if (_fullyExpanded || widget.restAt != null) return;
    setState(() {
      _fullyExpanded = true;
      _low = 0;
    });
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _measure();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _measure() {
    if (_exit.geometry != null || _retainedExitHeightOffset != null) return;
    final box = _surface.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    if (_keyboardRise != null && _offset == 0) {
      _keyboardRise = null;
      _travel.value = 0;
      _completeExpansion();
    }
    if (_heldRise case final rise? when _keyboardInset >= rise.to) {
      _heldRise = null;
    }
    final tall = box.size.height;
    _measuredHeight = tall;
    if (widget.holdContentHeight) {
      if (!widget.contentLoading &&
          _keyboard == 0 &&
          _keyboardInset == 0 &&
          _laidHeightOffset == 0) {
        _fullHeight = math.max(_fullHeight, tall);
      }
    } else if (_laidHeightOffset <= 0 || tall < _laidCap - .5) {
      _fullHeight = tall;
    }
    final full = widget.keepFootInView ? _fullHeight : tall;
    final half = widget.holdContentHeight
        ? (_viewportHeight * .55).roundToDouble()
        : _room * .55;
    var low = _fullyExpanded || _keyboard > 0
        ? 0.0
        : !widget.sizeToContent
        ? _fixedLow
        : full > half + 60
        ? full - half
        : 0.0;
    final rest = widget.restAt?.currentContext;
    final restBox = rest?.findRenderObject();
    final restLow = _restLowIn(
      box,
      scrolled: rest == null
          ? 0
          : Scrollable.maybeOf(rest)?.position.pixels ?? 0,
    );
    if (restLow != null) low = restLow;
    final wasLow = _low;
    _low = low;
    if (_keyboard == 0 && _keyboardInset == 0) _footDetent = low;
    final settledAtRest =
        wasLow > 0 &&
        (_travel.value - wasLow).abs() < 1 &&
        !_dragging &&
        !_travel.isAnimating;
    final followsLow = widget.holdContentHeight
        ? _keyboard == 0 && settledAtRest
        : !_interacted ||
              (!widget.sizeToContent && _keyboard == 0 && settledAtRest);
    final firstLayout = !_measured;
    if (firstLayout || (followsLow && (wasLow - low).abs() > 1)) {
      _measured = true;
      _travel.value = low;
      if (restBox is RenderBox) _scheduleShine();
      setState(() {});
      if (firstLayout && widget.initialFocusNode != null) {
        if (View.of(context).viewInsets.bottom > 0) {
          _focusInitialInput();
        } else {
          // Let the measured sheet paint before starting a new system keyboard.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _focusInitialInput(),
          );
        }
      }
      // The first offstage layout establishes the detent. Let the visible
      // viewport and its scroll metrics settle before deciding it is short.
      return;
    }
    if (_raiseForKeyboard) {
      _raiseForKeyboard = false;
      _settle(0);
      if (_animate) {
        unawaited(
          _keyboardInsetAnimation.animateTo(
            _keyboard,
            duration: _duration,
            curve: _curve,
          ),
        );
        unawaited(_keyboardPlacement.animateTo(1, curve: _curve));
      } else {
        _keyboardInsetAnimation.value = _keyboard;
        _keyboardPlacement.value = 1;
      }
    }
    // Native timing already owns all geometry until hiding completes. Metrics
    // notifications must not restart those animations with the menu duration.
    if (_nativeKeyboardFrame != null &&
        (_nativeKeyboardFrame!.inset > 0 ||
            _keyboardInsetAnimation.isAnimating)) {
      return;
    }
    if (_contentLayoutPending) {
      // Descendants may publish their loaded rows after this frame. Measure
      // those rows on the next layout instead of retaining the placeholder height.
      _contentLayoutPending = false;
      _scheduleMeasure();
    }
  }

  /// The lower detent that leaves [box]'s rest content just clear of the
  /// foot, or null when the sheet has no laid-out rest content to stop at.
  double? _restLowIn(RenderBox box, {required double scrolled}) {
    final restBox = widget.restAt?.currentContext?.findRenderObject();
    if (restBox is! RenderBox ||
        !restBox.hasSize ||
        _keyboard != 0 ||
        _fullyExpanded) {
      return null;
    }
    final bottom = restBox
        .localToGlobal(Offset(0, restBox.size.height), ancestor: box)
        .dy;
    return math.max(
      0.0,
      (box.size.height - bottom - scrolled - _safeBottom - 6).floorToDouble(),
    );
  }

  /// Where the resting content ends, down from the sheet's top.
  double get _restLine => _measuredHeight - _low - _safeBottom - 6;

  /// The rest detent the sheet was last placed at by its rest content's own
  /// layout, while it follows that layout.
  double? _followedLow;
  double get _placedOffset => _followedLow ?? _offset;

  /// How much of the sheet's foot lies below the screen at [offset]: the cut
  /// holds on the rest line above the home indicator, and the last stretch
  /// of the rise opens it onto the screen's foot.
  double _hiddenAt(double offset) => offset + math.min(offset, _safeBottom + 6);

  /// Untouched, the sheet stops at its rest content wherever the content's
  /// layout puts it; any other placement is the travel's.
  bool get _followsRestLayout =>
      widget.restAt != null &&
      _measured &&
      !_interacted &&
      !_dragging &&
      !_travel.isAnimating &&
      _exit.geometry == null &&
      _retainedExitHeightOffset == null &&
      _keyboardRise == null &&
      _keyboard == 0 &&
      !_fullyExpanded &&
      (!_restScroll.hasClients || _restScroll.position.pixels == 0);

  void _focusInitialInput() {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final node = widget.initialFocusNode;
    if (node != null && node.canRequestFocus) node.requestFocus();
  }

  bool _metrics(ScrollMetricsNotification notification) {
    _remember(notification.context, notification.metrics);
    return false;
  }

  bool _scroll(ScrollNotification notification) {
    _remember(notification.context, notification.metrics);
    return false;
  }

  void _remember(BuildContext? origin, ScrollMetrics metrics) {
    if (origin == null || metrics.axis != Axis.vertical) return;
    _scheduleMeasure();
  }

  void _start() {
    if (_exit.geometry != null) return;
    _cancelShine();
    _interacted = true;
    _dragging = true;
    _stopKeyboardRise();
    _startOffset = _travel.value;
    final box = _surface.currentContext?.findRenderObject();
    _swipeExtent = math.max(
      1,
      MediaQuery.sizeOf(context).height -
          (box is RenderBox ? box.localToGlobal(Offset.zero).dy : 0),
    );
    _travel.stop();
  }

  void _update(double delta, {bool allowExpand = true}) {
    if (_exit.geometry != null) return;
    final next = math.max(
      allowExpand ? 0.0 : _startOffset,
      _travel.value + delta,
    );
    if (delta > 0 && next > _low) _draggedPastDetent = true;
    _travel.value = next;
  }

  double _consume(ScrollMetrics metrics, double delta) {
    if (_pointer == null ||
        metrics.axis != Axis.vertical ||
        _exit.geometry != null) {
      return delta;
    }
    if (_expansionGesture) {
      final before = _travel.value;
      _update(delta);
      return widget.restAt == null ? 0 : delta - (_travel.value - before);
    }
    if (_offset <= 0 &&
        !(delta > 0 && metrics.pixels <= metrics.minScrollExtent)) {
      return delta;
    }
    if (!_dragging) _start();
    _scrollDrag = true;
    _expansionGesture = delta < 0 && _startOffset > 1;
    final before = _travel.value;
    _update(delta);
    return _expansionGesture && widget.restAt == null
        ? 0
        : delta - (_travel.value - before);
  }

  bool _stopScrollMomentum() => _expansionGesture && widget.restAt == null;

  void _stopKeyboardRise() {
    if (_keyboardRise == null) return;
    final origin = _offset;
    _keyboardRise = null;
    _travel.value = origin;
  }

  void _settle(double to) {
    _stopKeyboardRise();
    if (to == 0 && widget.restAt != null) _scrollIntoExpansion();
    if (_animate) {
      unawaited(_travel.animateTo(to, duration: _duration, curve: _curve));
    } else {
      _travel.value = to;
      if (to == 0) _completeExpansion();
    }
  }

  void _toggle() {
    _cancelShine();
    _interacted = true;
    _settle(_offset > 1 ? 0 : _low);
  }

  void _finish(double velocity, {bool cancelled = false}) {
    if (!_dragging || _exit.geometry != null) return;
    _dragging = false;
    _scrollDrag = false;
    if (cancelled) {
      _settle(_startOffset > _low / 2 ? _low : 0);
      return;
    }
    final pulled = _travel.value - _startOffset;
    if (widget.restAt != null) {
      final ahead = _travel.value + velocity * .18;
      final fromLow = _low <= 0 || _startOffset > _low / 2;
      if (fromLow && pulled > 60 && (velocity > 500 || ahead > _low + 60)) {
        _dismiss(velocity);
      } else if (fromLow) {
        _settle(pulled < -60 || velocity < -500 ? 0 : _low);
      } else {
        _settle(pulled > 60 || velocity > 500 ? _low : 0);
      }
      return;
    }
    if (_expansionGesture && pulled < 0) {
      _settle(0);
      return;
    }
    if (pulled >= 0) {
      // Match standard sheets: velocity shapes an accepted exit, but never
      // turns a short pull into a dismissal.
      final threshold = _swipeExtent * _sheetDismissFraction;
      if (pulled < threshold) {
        _settle(_startOffset > _low / 2 ? _low : 0);
      } else {
        _dismiss(velocity);
      }
    } else {
      final ahead = _travel.value + velocity * .18;
      final to = velocity < -500
          ? 0.0
          : velocity > 500 && _low > 0
          ? _low
          : ahead > _low / 2
          ? _low
          : 0.0;
      _settle(to);
    }
  }

  void _dismiss(double velocity) {
    _travel.stop();
    if (widget.onDismissRequested != null) {
      _settle(_low);
      widget.onDismissRequested!();
      return;
    }
    final dismiss = widget.onDismiss;
    if (dismiss == null) {
      _settle(_low);
      return;
    }
    if (widget.retained) {
      final scope = FocusScope.of(context);
      if (!_animate) {
        scope.unfocus();
        dismiss();
        return;
      }
      final destination = MediaQuery.sizeOf(context).height;
      // The native hide can arrive while travel is still animating out.
      _retainedExitHeightOffset = _heightOffset;
      scope.unfocus();
      unawaited(
        _travel
            .animateWith(
              _DSheetDismissSimulation(
                math.max(1, destination - _travel.value),
                math.max(0, velocity),
                _travel.value,
                endValue: destination,
                duration: _sheetSwipeExitDuration(context),
              ),
            )
            .then<void>((_) {
              if (!mounted) return;
              dismiss();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _retainedExitHeightOffset = null;
                  _settle(_low);
                }
              });
            }),
      );
      return;
    }
    _exitVelocity = velocity;
    dismiss();
    // A controlled sheet can authorize its pop in a later post-frame callback.
    unawaited(
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (mounted &&
            widget.presentation.animation.status == AnimationStatus.completed) {
          _exit.geometry = null;
          _retainedExitHeightOffset = null;
          _exitVelocity = null;
          _settle(_low);
        }
      }),
    );
  }

  void _down(PointerDownEvent event) {
    _cancelShine();
    _interacted = true;
    if (_pointer != null || event.kind != PointerDeviceKind.touch) return;
    _pointer = event.pointer;
    // A gesture that raises the sheet owns all of its motion, including the
    // release velocity. Only a new touch may start scrolling the content.
    _expansionGesture = false;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _move(PointerMoveEvent event) {
    if (_pointer == event.pointer) {
      _velocity?.addPosition(event.timeStamp, event.position);
    }
  }

  void _up(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _velocity?.addPosition(event.timeStamp, event.position);
    if (_scrollDrag) _finish(_velocity?.getVelocity().pixelsPerSecond.dy ?? 0);
    _pointer = null;
    _velocity = null;
  }

  void _cancel(PointerCancelEvent event) {
    if (_pointer != event.pointer) return;
    _finish(0, cancelled: true);
    _pointer = null;
    _velocity = null;
  }

  @override
  void dispose() {
    _dragOwner?._detach(this);
    _wheelEnd?.cancel();
    _restScroll.dispose();
    _shineNext?.cancel();
    _shineClock.dispose();
    _exit.detach();
    _travel.dispose();
    _keyboardPlacement.dispose();
    _keyboardInsetAnimation.dispose();
    _keyboardMinimum?.cancel();
    _keyboardStability?.cancel();
    _DSheetKeyboardTransitions.ready.removeListener(_keyboardTransition);
    _DSheetKeyboardTransitions.frame.removeListener(_keyboardFrameChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final view = View.of(context);
    if (_tracksViewKeyboard &&
        DOverlayRoute.modalCoverCountOf(context).value == 0) {
      _viewKeyboardInset = view.viewInsets.bottom / view.devicePixelRatio;
    }
    final systemKeyboard = media.viewInsets.bottom;
    if (_exit.geometry == null &&
        _nativeKeyboardFrame == null &&
        _keyboard != systemKeyboard) {
      _keyboardChanged(systemKeyboard);
    }
    final keyboard = _exit.geometry?.keyboard ?? _keyboardInset;

    final safeTop = widget.retained
        ? media.padding.top
        : math.max(
            media.padding.top,
            view.viewPadding.top / view.devicePixelRatio,
          );
    final screenFoot = math.max(
      media.viewPadding.bottom,
      view.viewPadding.bottom / view.devicePixelRatio,
    );
    final safeBottom =
        _exit.geometry?.safeBottom ??
        (widget.keepFootInView
            ? screenFoot
            : screenFoot * (1 - _keyboardPlacement.value));
    _safeBottom = safeBottom;
    _scheduleMeasure();
    final content = _DSheetAdaptiveMenuScope(
      menu: this,
      expanded: _expanded,
      canCollapse: _low > 0,
      child: _DSheetSideScope(
        side: DSheetSide.bottom,
        inset: false,
        menuFootCorners: _sheetBottomCorners(context),
        fillAvailableHeight: false,
        extendBehindKeyboard: false,
        child: MediaQuery(
          data: media.copyWith(
            padding: EdgeInsets.only(bottom: safeBottom),
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: widget.presentation.content,
        ),
      ),
    );
    Widget backdrop(double progress) {
      const color = Color(0x52000000);
      Widget result = widget.presentation.buildBackdrop(
        color: color.withValues(alpha: color.a * progress),
      );
      if (widget.presentation.modal &&
          (widget.onDismiss != null || widget.onDismissRequested != null)) {
        result = Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: GestureDetector(
            excludeFromSemantics: true,
            supportedDevices: const {PointerDeviceKind.touch},
            onVerticalDragStart: (_) => _start(),
            onVerticalDragUpdate: (details) =>
                _update(details.delta.dy, allowExpand: false),
            onVerticalDragEnd: (details) =>
                _finish(details.primaryVelocity ?? 0),
            onVerticalDragCancel: () => _finish(0, cancelled: true),
            child: result,
          ),
        );
      }
      return result;
    }

    final presentationCurve = _presentationCurve;
    final slideFromBottom = DControlStyle.isTouch(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        _viewportHeight = widget.retained
            ? media.size.height
            : bounds.maxHeight;
        _room = math.max(0, bounds.maxHeight - keyboard);
        final topGap = widget.expandUnderStatusBar ? 0.0 : safeTop + 8;
        final maximum = math.max(0.0, _room - topGap);
        _fixedLow = math.max(
          0,
          bounds.maxHeight - safeTop - 8 - _viewportHeight * .55,
        );
        return AnimatedBuilder(
          animation: Listenable.merge([widget.presentation.animation, _travel]),
          builder: (context, child) {
            final curve = _animate
                ? presentationCurve.transform(
                    widget.presentation.animation.value,
                  )
                : 1.0;
            final remaining = 1 - (_exit.geometry?.curve ?? curve);
            final dim =
                (1 - math.max(0, _offset - _low) / math.max(1, _room - _low))
                    .clamp(0.0, 1.0);
            // Fixed menus lay out their actual visible viewport, so arriving
            // results cannot resize the surface, and a sheet that keeps its foot
            // in view lays out no more than is in view. Below the lower detent,
            // keep that height and translate the whole sheet with the finger.
            final heightOffset = widget.sizeToContent && !widget.keepFootInView
                ? 0.0
                : _exit.geometry?.heightOffset ??
                      _retainedExitHeightOffset ??
                      _heightOffset;
            _laidHeightOffset = heightOffset;
            final visibleHeight = heightOffset > 0 && widget.keepFootInView
                ? math.min(
                    maximum,
                    math.max(0.0, _fullHeight - heightOffset - keyboard),
                  )
                : maximum;
            final loadingHeight =
                widget.holdContentHeight &&
                    widget.contentLoading &&
                    _keyboard == 0 &&
                    _fullHeight > 0
                ? math.min(visibleHeight, _fullHeight)
                : visibleHeight;
            _laidCap = loadingHeight + keyboard;
            final heldMinimum = !widget.holdContentHeight
                ? 0.0
                : _keyboardSettled
                ? _heldHeight(_laidCap)
                : math.min(_fullHeight, _laidCap);
            if (heightOffset != 0 || !_followsRestLayout) _followedLow = null;
            final offset = _offset;
            final position = offset - heightOffset;
            final fixedHeight =
                math.max(0.0, maximum - heightOffset) + keyboard;
            final height = widget.sizeToContent
                ? _measuredHeight.clamp(heldMinimum, _laidCap)
                : fixedHeight;
            // Start at the viewport edge even when the detent clips the foot.
            final openingOffset = slideFromBottom
                ? (height -
                          ((_exit.geometry?.origin ?? offset) - heightOffset)) *
                      remaining
                : 40 * remaining;
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                backdrop(curve * dim),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _DSheetRestPlacement(
                    offset: position + openingOffset,
                    follow: heightOffset == 0 && _followsRestLayout
                        ? (surface) {
                            final low = _followedLow = _restLowIn(
                              surface,
                              scrolled: 0,
                            );
                            if (low == null) return null;
                            return low +
                                (slideFromBottom
                                    ? (surface.size.height - low) * remaining
                                    : 40 * remaining);
                          }
                        : null,
                    child: Offstage(
                      offstage: !_measured,
                      child:
                          NotificationListener<SizeChangedLayoutNotification>(
                            onNotification: (_) {
                              _scheduleMeasure();
                              return false;
                            },
                            child: SizeChangedLayoutNotifier(
                              child: ConstrainedBox(
                                key: _surface,
                                constraints: widget.sizeToContent
                                    ? BoxConstraints(
                                        minHeight: heldMinimum,
                                        maxHeight: _laidCap,
                                      )
                                    : BoxConstraints.tightFor(
                                        height: fixedHeight,
                                      ),
                                child: child,
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
              ],
            );
          },
          child: Listener(
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _cancel,
            child: GestureDetector(
              supportedDevices: const {PointerDeviceKind.touch},
              onVerticalDragStart: (_) => _start(),
              onVerticalDragUpdate: (details) => _update(details.delta.dy),
              onVerticalDragEnd: (details) =>
                  _finish(details.primaryVelocity ?? 0),
              onVerticalDragCancel: () => _finish(0, cancelled: true),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _metrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _scroll,
                  child: ScrollConfiguration(
                    behavior: _DSheetDragScrollBehavior(
                      ScrollConfiguration.of(context),
                      _consume,
                      _stopScrollMomentum,
                    ),
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DSheetRestScrollController extends ScrollController {
  _DSheetRestScrollController(this.menu);
  final _DSheetAdaptiveMenuState menu;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _DSheetRestScrollPosition(
    menu,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _DSheetRestScrollPosition extends ScrollPositionWithSingleContext {
  _DSheetRestScrollPosition(
    this.menu, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });
  final _DSheetAdaptiveMenuState menu;

  @override
  void pointerScroll(double delta) =>
      super.pointerScroll(menu._wheelDelta(delta));
}

/// Translates the sheet by [offset], or, while [follow] is given, by what it
/// answers for the sheet as laid out in this frame: content that changes height
/// moves the rest detent in the same frame instead of one frame late.
class _DSheetRestPlacement extends SingleChildRenderObjectWidget {
  const _DSheetRestPlacement({
    required this.offset,
    required this.follow,
    super.child,
  });

  final double offset;
  final double? Function(RenderBox surface)? follow;

  @override
  _RenderDSheetRestPlacement createRenderObject(BuildContext context) =>
      _RenderDSheetRestPlacement(offset, follow);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDSheetRestPlacement renderObject,
  ) => renderObject
    ..offset = offset
    ..follow = follow;
}

class _RenderDSheetRestPlacement extends RenderProxyBox {
  _RenderDSheetRestPlacement(this._offset, this._follow);

  double _offset;
  set offset(double value) {
    if (value == _offset) return;
    _offset = value;
    if (_follow == null) markNeedsPaint();
  }

  double? Function(RenderBox surface)? _follow;
  set follow(double? Function(RenderBox surface)? value) {
    if (value == null && _follow == null) return;
    _follow = value;
    markNeedsPaint();
  }

  // Read outside layout, where a descendant's size may not be read; every
  // relayout repaints, so paint sees the frame's own layout.
  double get _shift {
    final child = this.child;
    return (child == null ? null : _follow?.call(child)) ?? _offset;
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset.translate(0, _shift));

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, _shift),
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _shift, 0, 1);
}
