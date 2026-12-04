import 'package:flutter/widgets.dart';

import '../foundation/frame_safe_notifier.dart';
import '../foundation/icons/d_icon_data.dart';

/// An action supplied by the visible page for the persistent mobile bar.
@immutable
class MobileFooterAction {
  const MobileFooterAction({
    this.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.loading = false,
  });

  final Key? key;
  final String label;
  final DIconData icon;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  bool operator ==(Object other) =>
      other is MobileFooterAction &&
      other.key == key &&
      other.label == label &&
      other.icon == icon &&
      other.onPressed == onPressed &&
      other.loading == loading;

  @override
  int get hashCode => Object.hash(key, label, icon, onPressed, loading);
}

class MobileFooterActionController extends FrameSafeNotifier {
  Object? _owner;
  MobileFooterAction? _action;
  Object? _companionOwner;
  Widget? _companion;

  MobileFooterAction? get action => _action;

  /// Controls beside the dock's folded circle, owned by the active page.
  Widget? get companion => _companion;

  void publishCompanion(Object owner, Widget companion) {
    if (isDisposed || identical(_companion, companion)) return;
    _companionOwner = owner;
    _companion = companion;
    notifySafely();
  }

  void clearCompanion(Object owner) {
    if (isDisposed || !identical(_companionOwner, owner)) return;
    _companionOwner = null;
    _companion = null;
    notifySafely();
  }

  void publish(Object owner, MobileFooterAction action) {
    if (isDisposed) return;
    if (identical(_owner, owner) && _action == action) return;
    _owner = owner;
    _action = action;
    notifyListeners();
  }

  void clear(Object owner) {
    if (isDisposed) return;
    if (!identical(_owner, owner)) return;
    _owner = null;
    _action = null;
    notifyListeners();
  }
}

class MobileFooterActionScope extends InheritedWidget {
  const MobileFooterActionScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final MobileFooterActionController controller;

  static MobileFooterActionController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MobileFooterActionScope>()
      ?.controller;

  @override
  bool updateShouldNotify(MobileFooterActionScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}
