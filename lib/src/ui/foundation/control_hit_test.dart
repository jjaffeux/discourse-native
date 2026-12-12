import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' show BuildContext;

bool isControlRenderObject(RenderObject hit) => switch (hit) {
  RenderEditable() => true,
  RenderSemanticsGestureHandler(:final onTap, :final onLongPress) =>
    onTap != null || onLongPress != null,
  RenderSemanticsAnnotations(:final properties) =>
    properties.button == true ||
        properties.link == true ||
        properties.textField == true ||
        properties.slider == true ||
        properties.toggled != null ||
        properties.checked != null ||
        properties.onTap != null,
  _ => false,
};

Rect? globalControlRect(BuildContext? target) {
  final box = target?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

/// Keeps the overlay open while the pointer crosses from its trigger.
bool inHoverBridge(Offset point, Rect? anchor, Rect? popup) {
  if (anchor == null || popup == null) return false;
  if (anchor.contains(point) || popup.contains(point)) return true;
  final a = anchor.inflate(2);
  final b = popup.inflate(2);
  final List<Offset> corners;
  if (b.bottom <= a.top) {
    corners = [a.topLeft, a.topRight, b.bottomRight, b.bottomLeft];
  } else if (b.top >= a.bottom) {
    corners = [a.bottomLeft, a.bottomRight, b.topRight, b.topLeft];
  } else if (b.right <= a.left) {
    corners = [a.topLeft, a.bottomLeft, b.bottomRight, b.topRight];
  } else if (b.left >= a.right) {
    corners = [a.topRight, a.bottomRight, b.bottomLeft, b.topLeft];
  } else {
    return false;
  }
  return (Path()..addPolygon(corners, true)).contains(point);
}
