import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../../theme/tokens.dart';
import 'd_scroll_behavior.dart';

/// Publishes a sheet's opaque fill to [DSheetFooterSurface.groundOf].
class DSheetGround extends InheritedWidget {
  const DSheetGround({super.key, required this.color, required super.child});

  final Color color;

  @override
  bool updateShouldNotify(DSheetGround oldWidget) => color != oldWidget.color;
}

/// Gives sheet controls a solid surface, with a fade where they cover a list.
class DSheetFooterSurface extends StatelessWidget {
  const DSheetFooterSurface({
    super.key,
    required this.child,
    this.overlaid = false,
  });

  static const fadeExtent = 72.0;

  /// The opaque fill of the sheet around [context]. Anything that covers a
  /// sheet's scrolling content paints it, so the cover cannot show as a band
  /// of another colour; outside a sheet it is the surface token.
  static Color groundOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DSheetGround>()?.color ??
      DTokens.of(context).surface;

  final Widget child;
  final bool overlaid;

  @override
  Widget build(BuildContext context) {
    final ground = groundOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (overlaid)
          IgnorePointer(
            child: Container(
              height: fadeExtent,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [ground.withValues(alpha: 0), ground],
                ),
              ),
            ),
          ),
        ColoredBox(color: ground, child: child),
      ],
    );
  }
}

/// A sheet body with a chip footer that moves out of the way while reading.
class DSheetScrollBody extends StatefulWidget {
  const DSheetScrollBody({
    super.key,
    required this.child,
    this.footer,
    this.fill = false,
  }) : _overlaid = false;

  /// Draws a retracting footer over a bounded scroll view.
  const DSheetScrollBody.overlaid({super.key, required this.child, this.footer})
    : fill = false,
      _overlaid = true;

  final Widget child;
  final Widget? footer;
  final bool fill;
  final bool _overlaid;

  @override
  State<DSheetScrollBody> createState() => _DSheetScrollBodyState();
}

class _DSheetScrollBodyState extends State<DSheetScrollBody> {
  static const _motion = Duration(milliseconds: 220);
  static const _hold = Duration(milliseconds: 250);
  static const _slack = 10.0;

  bool _hidden = false;
  bool _reading = false;
  double _travel = 0;
  Timer? _holdTimer;
  ({ScrollPosition position, double contentExtent})? _listEnd;

  double _contentExtent(ScrollMetrics metrics) =>
      metrics.maxScrollExtent -
      metrics.minScrollExtent +
      metrics.viewportDimension;

  bool _showAtEdge(ScrollMetrics metrics, BuildContext? origin) {
    if (metrics.extentBefore > 1 && metrics.extentAfter > 1) return false;
    if (_hidden &&
        metrics.extentAfter <= 1 &&
        metrics.extentBefore > 1 &&
        origin != null) {
      final position = Scrollable.maybeOf(origin)?.position;
      if (position != null) {
        _listEnd = (position: position, contentExtent: _contentExtent(metrics));
      }
    }
    _travel = 0;
    _setHidden(false);
    return true;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (widget.footer == null ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final metrics = notification.metrics;
    final origin = notification.context;
    if (_listEnd case final end?) {
      final position = Scrollable.maybeOf(origin)?.position;
      if (!identical(position, end.position) ||
          (_contentExtent(metrics) - end.contentExtent).abs() > 1) {
        _listEnd = null;
      } else if (metrics.extentAfter > 1) {
        end.position.jumpTo(end.position.maxScrollExtent);
      }
    }
    _showAtEdge(metrics, origin);
    return false;
  }

  bool _onScroll(ScrollNotification notification) {
    if (widget.footer == null ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is UserScrollNotification) {
      _reading = notification.direction != ScrollDirection.idle;
    }
    if (notification is! ScrollUpdateNotification) return false;
    final metrics = notification.metrics;
    final delta = notification.scrollDelta ?? 0;
    // A bounce can move back to the end while the footer is reappearing.
    // Release the end anchor only once the list actually moves away from it.
    if (delta < 0 && metrics.extentAfter > 1) _listEnd = null;
    if (_showAtEdge(metrics, notification.context) ||
        metrics.outOfRange ||
        delta == 0 ||
        !_reading && notification.dragDetails == null) {
      return false;
    }
    _travel = _travel.sign == delta.sign ? _travel + delta : delta;
    if (_holdTimer?.isActive != true) {
      if (_travel > _slack) _setHidden(true);
      if (_travel < -_slack) _setHidden(false);
    }
    return false;
  }

  void _setHidden(bool hidden) {
    if (_hidden == hidden) return;
    setState(() => _hidden = hidden);
    _holdTimer?.cancel();
    _holdTimer = Timer(_hold, () => _holdTimer = null);
  }

  @override
  void didUpdateWidget(DSheetScrollBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.footer == null) != (oldWidget.footer == null)) {
      _hidden = false;
      _reading = false;
      _travel = 0;
      _listEnd = null;
      _holdTimer?.cancel();
      _holdTimer = null;
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: DScrollFadeScope(
          bottomExtent: widget.footer == null
              ? 20
              : widget._overlaid && !_hidden
              ? 0
              : DSheetFooterSurface.fadeExtent,
          child: widget.child,
        ),
      ),
    );
    final footer = widget.footer;
    final slidingFooter = footer == null
        ? null
        : ClipRect(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _hidden ? 0 : 1),
              duration: DMotion.duration(context, _motion),
              curve: _hidden
                  ? const Cubic(.4, 0, 1, 1)
                  : const Cubic(.32, .72, 0, 1),
              builder: (context, factor, child) => Align(
                alignment: Alignment.topCenter,
                heightFactor: factor,
                child: child,
              ),
              child: IgnorePointer(
                ignoring: _hidden,
                child: ExcludeFocus(
                  excluding: _hidden,
                  child: ExcludeSemantics(
                    excluding: _hidden,
                    child: DSheetFooterSurface(
                      overlaid: widget._overlaid,
                      child: footer,
                    ),
                  ),
                ),
              ),
            ),
          );
    if (widget._overlaid) {
      return Stack(
        fit: StackFit.passthrough,
        children: [
          body,
          if (slidingFooter != null)
            Positioned(bottom: 0, left: 0, right: 0, child: slidingFooter),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(fit: widget.fill ? FlexFit.tight : FlexFit.loose, child: body),
        ?slidingFooter,
      ],
    );
  }
}
