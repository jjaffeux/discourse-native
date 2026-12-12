import 'package:flutter/widgets.dart';

import 'control_style.dart';

/// Internal bridge between an input-group surface and its native editor.
///
/// DInput and DTextarea keep ownership of editing, Form state, focus, IME and
/// selection. The group only consumes their visual state and suppresses their
/// standalone surface so there is exactly one border and focus ring.
class DInputGroupControlScope extends InheritedWidget {
  const DInputGroupControlScope({
    super.key,
    required this.report,
    required this.remove,
    required this.requestControlFocus,
    required this.inputPadding,
    required this.enabled,
    this.size = DControlSize.regular,
    this.search = false,
    this.quiet = false,
    this.composer = false,
    this.sheetComposer = false,
    this.editorStyle,
    required super.child,
  }) : _boundary = false;

  /// An adapted editor owns its descendants after consuming the group insets.
  DInputGroupControlScope.boundary({
    super.key,
    required DInputGroupControlScope parent,
    required super.child,
  }) : report = parent.report,
       remove = parent.remove,
       requestControlFocus = parent.requestControlFocus,
       inputPadding = parent.inputPadding,
       enabled = parent.enabled,
       size = parent.size,
       search = parent.search,
       quiet = parent.quiet,
       composer = parent.composer,
       sheetComposer = parent.sheetComposer,
       editorStyle = parent.editorStyle,
       _boundary = true;

  final void Function(FocusNode focusNode, bool enabled, bool invalid) report;
  final ValueChanged<FocusNode> remove;
  final VoidCallback requestControlFocus;
  final EdgeInsetsGeometry inputPadding;
  final bool enabled;
  final DControlSize size;
  final bool search;
  final bool quiet;
  final bool composer;
  final bool sheetComposer;
  final TextStyle? editorStyle;
  final bool _boundary;

  static DInputGroupControlScope? maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DInputGroupControlScope>();
    return scope?._boundary == true ? null : scope;
  }

  @override
  bool updateShouldNotify(DInputGroupControlScope oldWidget) =>
      report != oldWidget.report ||
      remove != oldWidget.remove ||
      requestControlFocus != oldWidget.requestControlFocus ||
      inputPadding != oldWidget.inputPadding ||
      enabled != oldWidget.enabled ||
      size != oldWidget.size ||
      search != oldWidget.search ||
      quiet != oldWidget.quiet ||
      composer != oldWidget.composer ||
      sheetComposer != oldWidget.sheetComposer ||
      editorStyle != oldWidget.editorStyle ||
      _boundary != oldWidget._boundary;
}

/// A standalone input reserves the border width. A group handles its own insets.
class DInputSurfaceDecoration extends Decoration {
  const DInputSurfaceDecoration({
    required this.padding,
    required this.backgroundColor,
    required this.borderColor,
    required this.borderRadius,
    required this.joinedAxis,
    required this.omitLeadingBorder,
  });

  final Color backgroundColor;
  final Color borderColor;
  final BorderRadius borderRadius;
  final Axis? joinedAxis;
  final bool omitLeadingBorder;

  @override
  final EdgeInsets padding;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _InputSurfacePainter(this);

  @override
  Decoration? lerpFrom(Decoration? a, double t) => a is DInputSurfaceDecoration
      ? DInputSurfaceDecoration(
          padding: padding,
          backgroundColor: Color.lerp(a.backgroundColor, backgroundColor, t)!,
          borderColor: Color.lerp(a.borderColor, borderColor, t)!,
          borderRadius: BorderRadius.lerp(a.borderRadius, borderRadius, t)!,
          joinedAxis: t < .5 ? a.joinedAxis : joinedAxis,
          omitLeadingBorder: t < .5 ? a.omitLeadingBorder : omitLeadingBorder,
        )
      : super.lerpFrom(a, t);

  @override
  Decoration? lerpTo(Decoration? b, double t) =>
      b is DInputSurfaceDecoration ? b.lerpFrom(this, t) : super.lerpTo(b, t);
}

class _InputSurfacePainter extends BoxPainter {
  const _InputSurfacePainter(this.decoration);
  final DInputSurfaceDecoration decoration;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final rrect = decoration.borderRadius.toRRect(rect);
    canvas.drawRRect(rrect, Paint()..color = decoration.backgroundColor);
    final outline = rrect.deflate(.5);
    final borderPaint = Paint()
      ..color = decoration.borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (!decoration.omitLeadingBorder || decoration.joinedAxis == null) {
      canvas.drawRRect(outline, borderPaint);
      return;
    }
    final direction = configuration.textDirection ?? TextDirection.ltr;
    final clip = switch (decoration.joinedAxis!) {
      Axis.vertical => Rect.fromLTRB(
        rect.left - 1,
        rect.top + 1.01,
        rect.right + 1,
        rect.bottom + 1,
      ),
      Axis.horizontal when direction == TextDirection.rtl => Rect.fromLTRB(
        rect.left - 1,
        rect.top - 1,
        rect.right - 1.01,
        rect.bottom + 1,
      ),
      Axis.horizontal => Rect.fromLTRB(
        rect.left + 1.01,
        rect.top - 1,
        rect.right + 1,
        rect.bottom + 1,
      ),
    };
    canvas
      ..save()
      ..clipRect(clip)
      ..drawRRect(outline, borderPaint)
      ..restore();
  }
}
