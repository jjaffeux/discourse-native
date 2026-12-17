part of 'd_sheet.dart';

const _sheetTouchEntrance = Duration(milliseconds: 320);
const _sheetModalTransition = Duration(milliseconds: 200);
const _sheetPageTransition = Duration(milliseconds: 280);
const _sheetMotionCurve = Curves.easeInOut;
const _sheetScaleReduction = .06;

RouteSettings? _sheetRouteSettings(
  BuildContext context,
  DSheetSide side,
  DSheetVariant variant,
) =>
    side == DSheetSide.bottom &&
        variant != DSheetVariant.page &&
        DControlStyle.isTouch(context)
    ? const DBottomSheetRouteSettings()
    : null;

Duration _sheetModalEntranceDuration(BuildContext context) =>
    DControlStyle.isTouch(context)
    ? _sheetTouchEntrance
    : _sheetModalTransition;

final _routeBackdropPulls = Expando<ValueNotifier<double>>();

ValueNotifier<double> _routeBackdropPull(Animation<double> animation) =>
    _routeBackdropPulls[animation] ??= ValueNotifier(0);

/// Only the sheet surface recedes. Its backdrop still fills the viewport,
/// and the next sheet's own barrier supplies the dimming.
class _DSheetStackMotion extends StatelessWidget {
  const _DSheetStackMotion({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: DOverlayRoute.modalCoverOf(context),
    child: RepaintBoundary(child: child),
    builder: (context, cover, surface) => _routeSheetMotion(
      context,
      cover?.settings is DBottomSheetRouteSettings
          ? cover!.animation!
          : kAlwaysDismissedAnimation,
      surface!,
      (depth, child) => Transform.scale(
        alignment: Alignment.topCenter,
        scale: 1 - _sheetScaleReduction * depth,
        child: child,
      ),
    ),
  );
}

Widget _routeSheetBackground(
  BuildContext context,
  Animation<double> animation,
  Widget child,
) => _routeSheetMotion(
  context,
  animation,
  child,
  (depth, child) => _DSheetBackgroundMotion(
    depth: depth,
    surroundingColor: DTokens.of(context).wellFill,
    child: child,
  ),
);

Widget _routeSheetMotion(
  BuildContext context,
  Animation<double> animation,
  Widget child,
  Widget Function(double depth, Widget child) builder,
) {
  final pull = _routeBackdropPull(animation);
  final animate = !MediaQuery.disableAnimationsOf(context);
  return ListenableBuilder(
    listenable: Listenable.merge([animation, pull]),
    child: child,
    builder: (context, child) => builder(
      animate
          ? _sheetMotionCurve.transform(animation.value) * (1 - pull.value)
          : 0,
      child!,
    ),
  );
}

/// Applies the reading sheet's depth to a live surface behind a retained sheet.
/// Place both surfaces inside the same [DSheetDragScope]. The host owns focus,
/// semantics, and pointer exclusion while the sheet covers the surface.
class DSheetBackdrop extends StatefulWidget {
  const DSheetBackdrop({
    super.key,
    required this.covered,
    this.surfaceIdentity,
    required this.child,
  });

  final bool covered;

  /// A replacement surface is already uncovered when the host changes pages.
  final Object? surfaceIdentity;
  final Widget child;

  @override
  State<DSheetBackdrop> createState() => _DSheetBackdropState();
}

class _DSheetBackdropState extends State<DSheetBackdrop>
    with SingleTickerProviderStateMixin {
  late final _cover = AnimationController(
    vsync: this,
    duration: _sheetTouchEntrance,
    reverseDuration: _sheetPageTransition,
    value: widget.covered ? 1 : 0,
  );
  ValueListenable<double>? _pull;
  double _exitPull = 0;
  bool _animate = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pull = context
        .dependOnInheritedWidgetOfExactType<_DSheetDragHost>()
        ?.owner
        ._backdropPull;
    _animate =
        _pull != null &&
        DControlStyle.isTouch(context) &&
        !MediaQuery.disableAnimationsOf(context);
    if (!_animate) _cover.value = widget.covered ? 1 : 0;
  }

  @override
  void didUpdateWidget(DSheetBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.covered) {
      if (oldWidget.covered) return;
      if (_animate && DHistoryTransition.shouldAnimatePageEntranceOf(context)) {
        unawaited(_cover.forward());
      } else {
        _cover.value = 1;
      }
    } else if (widget.surfaceIdentity != oldWidget.surfaceIdentity) {
      _cover.value = 0;
    } else if (oldWidget.covered) {
      _exitPull = _pull?.value ?? 0;
      if (_animate && _exitPull < 1) {
        unawaited(_cover.reverse());
      } else {
        _cover.value = 0;
      }
    }
  }

  @override
  void dispose() {
    _cover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_cover, _pull]),
    child: widget.child,
    builder: (context, child) {
      final pull = widget.covered ? _pull?.value ?? 0 : _exitPull;
      return _DSheetBackgroundMotion(
        depth: _animate
            ? _sheetMotionCurve.transform(_cover.value) * (1 - pull)
            : 0,
        child: child!,
      );
    },
  );
}

class _DSheetBackgroundMotion extends StatelessWidget {
  const _DSheetBackgroundMotion({
    required this.depth,
    this.rounded = false,
    this.surroundingColor,
    this.visibleHeight,
    this.opaqueContentTop,
    required this.child,
  });

  final double depth;
  final bool rounded;
  final Color? surroundingColor;
  final double? visibleHeight;
  final double? opaqueContentTop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tint = depth == 0
        ? null
        : DTokens.of(context).colors.scrim.withValues(alpha: .24 * depth);
    final scale = 1 - _sheetScaleReduction * depth;
    final height = visibleHeight;
    final radius = DSheetViewport.pageBorderRadius(context);
    final top = opaqueContentTop;
    // Over opaque paint, black SrcATop equals a black overlay. Black shadows
    // outside the card already have the right color and keep their alpha.
    final overlay = top != null && tint?.withValues(alpha: 1) == Colors.black
        ? tint
        : null;
    final scaled = Transform.scale(
      scale: scale,
      child: _DSheetBackgroundTint(
        // A transparent SrcATop filter keeps Flutter's layer pixel alignment
        // without applying a filter or allocating an offscreen target.
        tint: overlay == null ? tint : Colors.transparent,
        child: ClipRect(
          clipBehavior: height == null ? Clip.none : Clip.hardEdge,
          clipper: height == null
              ? null
              : _DSheetBackgroundClipper(height, scale),
          child: ClipRRect(
            clipBehavior: rounded || depth > 0 ? Clip.antiAlias : Clip.none,
            borderRadius: radius,
            child: CustomPaint(
              foregroundPainter: overlay == null
                  ? null
                  : _DSheetCardScrim(overlay, radius, top!),
              child: child,
            ),
          ),
        ),
      ),
    );
    final surround = surroundingColor;
    if (surround == null) return scaled;
    return _DSheetSurroundFill(
      color: tint == null ? null : Color.alphaBlend(tint, surround),
      child: scaled,
    );
  }
}

class _DSheetCardScrim extends CustomPainter {
  const _DSheetCardScrim(this.color, this.radius, this.top);

  final Color color;
  final BorderRadius radius;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Rect.fromLTRB(0, top, size.width, size.height);
    canvas.save();
    canvas.clipRRect(radius.toRRect(bounds));
    canvas.drawRect(bounds, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DSheetCardScrim oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.top != top;
}

// Fills the edges a receding page uncovers. It never takes a hit itself, so a
// host left in place between sheets passes on every tap its page leaves.
class _DSheetSurroundFill extends SingleChildRenderObjectWidget {
  const _DSheetSurroundFill({required this.color, required super.child});

  final Color? color;

  @override
  _RenderSheetSurroundFill createRenderObject(BuildContext context) =>
      _RenderSheetSurroundFill(color);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSheetSurroundFill renderObject,
  ) => renderObject.color = color;
}

class _RenderSheetSurroundFill extends RenderProxyBox {
  _RenderSheetSurroundFill(this._color);

  Color? _color;
  set color(Color? value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_color case final color?) {
      context.canvas.drawRect(offset & size, Paint()..color = color);
    }
    super.paint(context, offset);
  }
}

class _DSheetBackgroundClipper extends CustomClipper<Rect> {
  const _DSheetBackgroundClipper(this.visibleHeight, this.scale);

  final double visibleHeight;
  final double scale;

  @override
  Rect getClip(Size size) {
    final scaledTop = size.height * (1 - scale) / 2;
    final bottom = (visibleHeight - scaledTop) / scale;
    // Keep the original antialiasing on the other three sides. Skip bottom
    // clipping when the backdrop is close enough to show through a side edge.
    if (bottom >= size.height || size.width * (1 - scale) / 2 < 1) {
      return Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1);
    }
    return Rect.fromLTRB(-1, -1, size.width + 1, math.max(-1, bottom));
  }

  @override
  bool shouldReclip(_DSheetBackgroundClipper oldClipper) =>
      oldClipper.visibleHeight != visibleHeight || oldClipper.scale != scale;
}

class _DSheetBackgroundTint extends SingleChildRenderObjectWidget {
  const _DSheetBackgroundTint({required this.tint, required super.child});

  final Color? tint;

  @override
  _RenderSheetBackgroundTint createRenderObject(BuildContext context) =>
      _RenderSheetBackgroundTint(tint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSheetBackgroundTint renderObject,
  ) => renderObject.tint = tint;
}

class _RenderSheetBackgroundTint extends RenderProxyBox {
  _RenderSheetBackgroundTint(this._tint);

  Color? _tint;
  set tint(Color? value) {
    if (value == _tint) return;
    if ((value == null) != (_tint == null)) markNeedsCompositingBitsUpdate();
    _tint = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _tint != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    final tint = _tint;
    if (tint == null) {
      layer = null;
      super.paint(context, offset);
    } else if (child != null) {
      layer = context.pushColorFilter(
        offset,
        ColorFilter.mode(tint, BlendMode.srcATop),
        super.paint,
        oldLayer: layer as ColorFilterLayer?,
      );
    }
  }
}
