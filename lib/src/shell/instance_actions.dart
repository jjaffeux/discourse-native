import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../foundation/icons/d_icons.dart';
import '../models/discourse_instance.dart';
import 'adaptive_dialog_action.dart';
import 'platform.dart';
import 'shell_scope.dart';

Future<void> confirmInstanceRemoval(
  BuildContext context,
  DiscourseInstance instance,
) async {
  final controller = ShellScope.read(context);

  final confirmed = await showDiscourseAlertDialog<bool>(
    context: context,
    title: Text(appL10n.removeInstanceactions((instance.title).toString())),
    description: Text(
      appL10n.thisSignsOutOfAndTakesItOutOfTheRail((instance.host).toString()),
    ),
    cancelLabel: Text(appL10n.cancel),
    actionLabel: Text(appL10n.removeLocaldatecomposersheet),
    cancelResult: false,
    actionResult: true,
    actionVariant: DButtonVariant.destructive,
  );

  if (confirmed != true || !context.mounted) return;
  if (!identical(ShellScope.read(context), controller)) return;
  final removed = await controller.removeInstance(instance);
  if (removed ||
      !context.mounted ||
      !identical(ShellScope.read(context), controller)) {
    return;
  }
  DToast.show(
    context,
    appL10n.couldnTRemoveTryAgain((instance.title).toString()),
    type: DToastType.error,
  );
}

typedef InstanceTouchGestureBuilder =
    Widget Function(Widget child, ValueChanged<Offset> openActions);

class InstanceActions extends StatefulWidget {
  const InstanceActions({
    super.key,
    required this.instance,
    required this.child,
    this.onMoveUp,
    this.onMoveDown,
    this.touchGestureBuilder,
  });

  final DiscourseInstance instance;
  final Widget child;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  final InstanceTouchGestureBuilder? touchGestureBuilder;

  @override
  State<InstanceActions> createState() => _InstanceActionsState();
}

class _InstanceActionsState extends State<InstanceActions> {
  static CustomSemanticsAction get _showActions =>
      CustomSemanticsAction(label: appL10n.showForumActions);

  final DContextMenuController _menu = DContextMenuController();
  final DContextMenuTriggerController _trigger =
      DContextMenuTriggerController();

  // A phone shows the same actions as every phone menu, from a long press.
  final DDropdownMenuController _sheet = DDropdownMenuController();

  void _openFromKeyboard() {
    if (!_menu.isOpen) _trigger.openFromKeyboard();
  }

  Future<void> _confirmRemoval() async {
    await confirmInstanceRemoval(context, widget.instance);
  }

  @override
  void dispose() {
    _menu.dispose();
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final moves = widget.onMoveUp != null || widget.onMoveDown != null;
    if (context.isTouch) {
      final open = _sheet.open;
      final touchGestureBuilder = widget.touchGestureBuilder;
      return DDropdownMenu(
        controller: _sheet,
        sheetOnMobile: true,
        mobileSheetVariant: DSheetVariant.adaptiveMenu,
        content: DDropdownMenuContent(
          semanticLabel: context.l10n.forumActions,
          children: [
            if (widget.onMoveUp != null)
              DDropdownMenuItem(
                leading: const DIcon(DIcons.arrowUp, size: 16),
                onPressed: widget.onMoveUp,
                child: Text(appL10n.moveUp),
              ),
            if (widget.onMoveDown != null)
              DDropdownMenuItem(
                leading: const RotatedBox(
                  quarterTurns: 2,
                  child: DIcon(DIcons.arrowUp, size: 16),
                ),
                onPressed: widget.onMoveDown,
                child: Text(appL10n.moveDown),
              ),
            if (moves) const DDropdownMenuSeparator(),
            DDropdownMenuItem(
              leading: const DIcon(DIcons.trashCan, size: 16),
              variant: DDropdownMenuItemVariant.destructive,
              onPressed: _confirmRemoval,
              child: Text(appL10n.removeForum),
            ),
          ],
        ),
        child: MergeSemantics(
          child: Semantics(
            customSemanticsActions: {_showActions: open},
            child: touchGestureBuilder == null
                ? GestureDetector(onLongPress: open, child: widget.child)
                : touchGestureBuilder(widget.child, (_) => open()),
          ),
        ),
      );
    }

    return DContextMenu(
      controller: _menu,
      content: DContextMenuContent(
        width: 176,
        semanticLabel: context.l10n.forumActions,
        children: [
          if (widget.onMoveUp != null)
            DContextMenuItem(
              leading: const DIcon(DIcons.arrowUp, size: 16),
              onPressed: widget.onMoveUp,
              child: Text(appL10n.moveUp),
            ),
          if (widget.onMoveDown != null)
            DContextMenuItem(
              leading: const RotatedBox(
                quarterTurns: 2,
                child: DIcon(DIcons.arrowUp, size: 16),
              ),
              onPressed: widget.onMoveDown,
              child: Text(appL10n.moveDown),
            ),
          if (moves) const DContextMenuSeparator(),
          DContextMenuItem(
            leading: const DIcon(DIcons.trashCan, size: 16),
            variant: DContextMenuItemVariant.destructive,
            onPressed: _confirmRemoval,
            child: Text(appL10n.removeForum),
          ),
        ],
      ),
      child: MergeSemantics(
        child: Semantics(
          customSemanticsActions: {_showActions: _openFromKeyboard},
          child: DContextMenuTrigger(
            controller: _trigger,
            focusable: false,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
