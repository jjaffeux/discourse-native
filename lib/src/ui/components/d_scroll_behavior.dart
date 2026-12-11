import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Native scrolling with transparent fades wherever a vertical list continues.
/// Horizontal fades are opt-in through [DScrollFadeScope.horizontalExtent].
/// The delegate retains its platform physics, gestures, and scrollbar policy.
class DScrollBehavior extends ScrollBehavior {
  const DScrollBehavior({this.delegate = const MaterialScrollBehavior()});

  final ScrollBehavior delegate;

  @override
  TargetPlatform getPlatform(BuildContext context) =>
      delegate.getPlatform(context);

  @override
  Set<PointerDeviceKind> get dragDevices => delegate.dragDevices;

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      delegate.pointerAxisModifiers;

  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) =>
      delegate.getMultitouchDragStrategy(context);

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      delegate.getScrollPhysics(context);

  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(
    BuildContext context,
  ) => delegate.getKeyboardDismissBehavior(context);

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
  ) {
    final decorated = delegate.buildOverscrollIndicator(
      context,
      child,
      details,
    );
    if (decorated is _ScrollEdgeFade) {
      return decorated;
    }
    final scope = DScrollFadeScope._of(context);
    // A nested list has its own edges; a floating page header belongs only to
    // the first viewport below its scope.
    final parent = Scrollable.maybeOf(context);
    final local =
        parent == null ||
            !identical(DScrollFadeScope._of(parent.context), scope)
        ? scope
        : null;
    final axis = axisDirectionToAxis(details.direction);
    final horizontal = axis == Axis.horizontal;
    final horizontalExtent = local?.horizontalExtent ?? 0;
    if (horizontal && horizontalExtent == 0) return decorated;
    return _ScrollEdgeFade(
      controller: details.controller,
      axis: axis,
      topExtent: horizontal ? horizontalExtent : local?.topExtent ?? 14,
      bottomExtent: horizontal ? horizontalExtent : local?.bottomExtent ?? 20,
      keepBottomFade: !horizontal && (local?.keepBottomFade ?? false),
      topInset: horizontal ? null : local?.topInset,
      bottomInset: horizontal ? null : local?.bottomInset,
      repaint: horizontal ? null : local?.repaint,
      // A page that keeps its own room at the foot fades into it instead.
      foot: horizontal || local?.bottomInset != null
          ? null
          : DScrollFootScope.maybeOf(context),
      backdrop: switch (local?.backdrop) {
        final color? when !horizontal && color.a == 1 => color,
        _ => null,
      },
      child: decorated,
    );
  }

  @override
  bool shouldNotify(covariant DScrollBehavior oldDelegate) =>
      delegate.runtimeType != oldDelegate.delegate.runtimeType ||
      delegate.shouldNotify(oldDelegate.delegate);
}

/// Edge geometry for the first viewport in this subtree.
/// Nested lists retain their own default fades. Insets are read during paint,
/// so a floating header can move without rebuilding the list on scroll.
class DScrollFadeScope extends InheritedWidget {
  const DScrollFadeScope({
    super.key,
    this.topExtent = 14,
    this.bottomExtent = 20,
    this.keepBottomFade = false,
    this.horizontalExtent = 0,
    this.topInset,
    this.bottomInset,
    this.repaint,
    this.backdrop,
    required super.child,
  }) : assert(topExtent >= 0 && topExtent < double.infinity),
       assert(bottomExtent >= 0 && bottomExtent < double.infinity),
       assert(horizontalExtent >= 0 && horizontalExtent < double.infinity);

  final double topExtent;
  final double bottomExtent;

  /// Whether the vertical bottom fade stays visible at the end of the scroll.
  final bool keepBottomFade;

  /// Fade width at continuing horizontal edges. Zero leaves them unfaded.
  final double horizontalExtent;
  final ValueGetter<double>? topInset;

  /// Space below the bottom fade, read during paint as overlays resize.
  final ValueGetter<double>? bottomInset;

  /// Repaints changing insets without replacing the scroll position.
  final Listenable? repaint;

  /// The opaque color painted directly behind the first viewport, if known.
  /// Its vertical fades then cover the content's edges with this color
  /// instead of masking them out. That draws what the mask would wherever
  /// this color is what the mask reveals, without rendering the viewport
  /// offscreen, which is most of a phone's raster time while pages move.
  /// A translucent color is ignored.
  final Color? backdrop;

  static DScrollFadeScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DScrollFadeScope>();

  @override
  bool updateShouldNotify(DScrollFadeScope oldWidget) =>
      topExtent != oldWidget.topExtent ||
      bottomExtent != oldWidget.bottomExtent ||
      keepBottomFade != oldWidget.keepBottomFade ||
      horizontalExtent != oldWidget.horizontalExtent ||
      topInset != oldWidget.topInset ||
      bottomInset != oldWidget.bottomInset ||
      repaint != oldWidget.repaint ||
      backdrop != oldWidget.backdrop;
}

/// A bar floating over the foot of the lists under this scope, [extent] tall
/// up from the bottom of [ground]. A vertical list that runs on under it to
/// that bottom thins from the bar's top edge to [opacity] at the foot, never
/// quite gone, so it still reads past the bar; that replaces its bottom edge
/// fade. A list stopping short of the foot is not under the bar.
class DScrollFoot {
  const DScrollFoot({required this.extent, required this.ground});

  /// How much of the foot the bar covers now, 0 while there is none.
  final ValueListenable<double> extent;

  /// What the bar floats at the bottom of.
  final ValueGetter<RenderBox?> ground;

  /// What is left of a list at the very foot.
  static const opacity = .3;
}

/// Puts the lists below it under [foot], or under no bar when it is null.
class DScrollFootScope extends InheritedWidget {
  const DScrollFootScope({super.key, required this.foot, required super.child});

  final DScrollFoot? foot;

  static DScrollFoot? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DScrollFootScope>()?.foot;

  @override
  bool updateShouldNotify(DScrollFootScope oldWidget) => foot != oldWidget.foot;
}

class _ScrollEdgeFade extends StatefulWidget {
  const _ScrollEdgeFade({
    required this.controller,
    required this.axis,
    required this.topExtent,
    required this.bottomExtent,
    required this.keepBottomFade,
    required this.topInset,
    required this.bottomInset,
    required this.repaint,
    required this.foot,
    required this.backdrop,
    required this.child,
  });

  final ScrollController? controller;
  final Axis axis;
  final double topExtent;
  final double bottomExtent;
  final bool keepBottomFade;
  final ValueGetter<double>? topInset;
  final ValueGetter<double>? bottomInset;
  final Listenable? repaint;
  final DScrollFoot? foot;
  final Color? backdrop;
  final Widget child;

  @override
  State<_ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<_ScrollEdgeFade> {
  final _maskKey = GlobalKey();

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            _maskKey.currentContext?.findRenderObject()?.markNeedsPaint();
          }
          return false;
        },
        child: _ScrollFadeMask(
          key: _maskKey,
          controller: widget.controller,
          axis: widget.axis,
          topExtent: widget.topExtent,
          bottomExtent: widget.bottomExtent,
          keepBottomFade: widget.keepBottomFade,
          topInset: widget.topInset,
          bottomInset: widget.bottomInset,
          repaint: widget.repaint,
          foot: widget.foot,
          backdrop: widget.backdrop,
          child: widget.child,
        ),
      );
}

class _ScrollFadeMask extends SingleChildRenderObjectWidget {
  const _ScrollFadeMask({
    super.key,
    required this.controller,
    required this.axis,
    required this.topExtent,
    required this.bottomExtent,
    required this.keepBottomFade,
    required this.topInset,
    required this.bottomInset,
    required this.repaint,
    required this.foot,
    required this.backdrop,
    required super.child,
  });

  final ScrollController? controller;
  final Axis axis;
  final double topExtent;
  final double bottomExtent;
  final bool keepBottomFade;
  final ValueGetter<double>? topInset;
  final ValueGetter<double>? bottomInset;
  final Listenable? repaint;
  final DScrollFoot? foot;
  final Color? backdrop;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScrollFadeMask(
        controller,
        axis,
        topExtent,
        bottomExtent,
        keepBottomFade,
        topInset,
        bottomInset,
        repaint,
        foot,
        backdrop,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderScrollFadeMask renderObject,
  ) {
    renderObject.update(
      controller,
      axis,
      topExtent,
      bottomExtent,
      keepBottomFade,
      topInset,
      bottomInset,
      repaint,
      foot,
      backdrop,
    );
  }
}

class _RenderScrollFadeMask extends RenderProxyBox {
  _RenderScrollFadeMask(
    this._controller,
    this._axis,
    this._topExtent,
    this._bottomExtent,
    this._keepBottomFade,
    this._topInset,
    this._bottomInset,
    this._repaint,
    this._foot,
    this._backdrop,
  );

  ScrollController? _controller;
  Axis _axis;
  double _topExtent;
  double _bottomExtent;
  bool _keepBottomFade;
  ValueGetter<double>? _topInset;
  ValueGetter<double>? _bottomInset;
  Listenable? _repaint;
  DScrollFoot? _foot;
  Color? _backdrop;

  void update(
    ScrollController? controller,
    Axis axis,
    double topExtent,
    double bottomExtent,
    bool keepBottomFade,
    ValueGetter<double>? topInset,
    ValueGetter<double>? bottomInset,
    Listenable? repaint,
    DScrollFoot? foot,
    Color? backdrop,
  ) {
    if ((backdrop == null) != (_backdrop == null)) {
      markNeedsCompositingBitsUpdate();
    }
    _backdrop = backdrop;
    if (controller != _controller) {
      if (attached) _controller?.removeListener(markNeedsPaint);
      _controller = controller;
      if (attached) _controller?.addListener(markNeedsPaint);
    }
    if (repaint != _repaint) {
      if (attached) _repaint?.removeListener(markNeedsPaint);
      _repaint = repaint;
      if (attached) _repaint?.addListener(markNeedsPaint);
    }
    if (attached && foot?.extent != _foot?.extent) {
      _foot?.extent.removeListener(markNeedsPaint);
      foot?.extent.addListener(markNeedsPaint);
    }
    _foot = foot;
    _topExtent = topExtent;
    _axis = axis;
    _bottomExtent = bottomExtent;
    _keepBottomFade = keepBottomFade;
    _topInset = topInset;
    _bottomInset = bottomInset;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller?.addListener(markNeedsPaint);
    _repaint?.addListener(markNeedsPaint);
    _foot?.extent.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _controller?.removeListener(markNeedsPaint);
    _repaint?.removeListener(markNeedsPaint);
    _foot?.extent.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _backdrop == null;

  @override
  ShaderMaskLayer? get layer => super.layer as ShaderMaskLayer?;

  /// How much of this list the foot's bar covers: all of the bar when the
  /// list runs on to the bottom it floats at, none when it stops short.
  double _underFoot(double extent) {
    final foot = _foot;
    final covered = foot?.extent.value ?? 0;
    final ground = foot?.ground();
    if (covered <= 0 || ground == null || !ground.attached || !ground.hasSize) {
      return 0;
    }
    final reach = localToGlobal(Offset(0, size.height)).dy;
    final floor = ground.localToGlobal(Offset(0, ground.size.height)).dy;
    return (reach - floor).abs() > .5 ? 0 : math.min(covered, extent);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final positions = _controller?.positions;
    final position = positions?.length == 1 ? positions!.single : null;
    final horizontal = _axis == Axis.horizontal;
    final extent = horizontal ? size.width : size.height;
    if (child == null ||
        extent == 0 ||
        position == null ||
        !position.hasContentDimensions) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final reversed =
        position.axisDirection == AxisDirection.up ||
        position.axisDirection == AxisDirection.left;
    // Match the mockup's 2px tolerance, including elastic overscroll.
    final before = position.pixels - position.minScrollExtent > 2;
    final after = position.maxScrollExtent - position.pixels > 2;
    final foot = horizontal ? 0.0 : _underFoot(extent);
    final top = (reversed ? after : before) && _topExtent > 0;
    final bottom =
        (_keepBottomFade || (reversed ? before : after)) &&
        _bottomExtent > 0 &&
        foot == 0;
    if (!top && !bottom && foot == 0) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final inset = (_topInset?.call() ?? 0).clamp(0.0, extent);
    final bottomInset = (_bottomInset?.call() ?? 0).clamp(0.0, extent - inset);
    final end = extent - bottomInset;
    final room = end - inset;
    final topFade = top ? math.min(_topExtent, room / 2) : 0.0;
    final bottomFade = bottom ? math.min(_bottomExtent, room / 2) : 0.0;
    final footStart = math.max(inset + topFade, extent - foot);
    final colors = [
      if (top) ...[Colors.transparent, Colors.transparent],
      Colors.white,
      Colors.white,
      if (bottom) ...[Colors.transparent, Colors.transparent],
      if (foot > 0) Colors.white.withValues(alpha: DScrollFoot.opacity),
    ];
    final stops = <double>[
      if (top) ...[0, inset / extent],
      top ? (inset + topFade) / extent : 0,
      foot > 0
          ? footStart / extent
          : bottom
          ? (end - bottomFade) / extent
          : 1,
      if (bottom) ...[end / extent, 1],
      if (foot > 0) 1,
    ];
    final backdrop = _backdrop;
    if (backdrop != null) {
      // Masking the content leaves the opaque backdrop showing through by the
      // mask's complement, so covering the content with the backdrop by that
      // complement draws the same pixels.
      layer = null;
      super.paint(context, offset);
      final cover = [
        for (final color in colors) backdrop.withValues(alpha: 1 - color.a),
      ];
      context.canvas.drawRect(
        offset & size,
        Paint()..shader = _gradient(horizontal, cover, stops, offset),
      );
      return;
    }
    final shader = _gradient(horizontal, colors, stops, Offset.zero);
    layer ??= ShaderMaskLayer();
    layer!
      ..shader = shader
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(layer!, super.paint, offset);
  }

  // A scrolling list repaints its fades every frame with the same gradient;
  // building the gradient's shader each time showed up in frame profiles.
  Shader _gradient(
    bool horizontal,
    List<Color> colors,
    List<double> stops,
    Offset origin,
  ) {
    final cached = _shader;
    if (cached != null &&
        cached.size == size &&
        cached.origin == origin &&
        cached.horizontal == horizontal &&
        listEquals(cached.colors, colors) &&
        listEquals(cached.stops, stops)) {
      return cached.shader;
    }
    return (_shader = (
      size: size,
      origin: origin,
      horizontal: horizontal,
      colors: colors,
      stops: stops,
      shader: LinearGradient(
        begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
        end: horizontal ? Alignment.centerRight : Alignment.bottomCenter,
        colors: colors,
        stops: stops,
      ).createShader(origin & size),
    )).shader;
  }

  ({
    Size size,
    Offset origin,
    bool horizontal,
    List<Color> colors,
    List<double> stops,
    Shader shader,
  })?
  _shader;
}
