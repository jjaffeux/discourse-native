import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'composer_sheet_header.dart';

/// Mobile composer form composition with independently scrolling fields.
class ComposerSheetLayout extends StatefulWidget {
  const ComposerSheetLayout({
    super.key,
    required this.title,
    required this.child,
    required this.onApply,
    this.onRemove,
    this.removeLabel,
    this.error,
  }) : assert(onRemove == null || removeLabel != null);

  final String title;
  final Widget child;
  final VoidCallback onApply;
  final VoidCallback? onRemove;
  final String? removeLabel;
  final Widget? error;

  @override
  State<ComposerSheetLayout> createState() => _ComposerSheetLayoutState();
}

class _ComposerSheetLayoutState extends State<ComposerSheetLayout> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildViewport(BuildContext context) {
    final primary =
        PrimaryScrollController.shouldInherit(context, Axis.vertical)
        ? PrimaryScrollController.maybeOf(context)
        : null;
    final viewport = DScrollViewport(
      controller: primary ?? _scrollController,
      child: widget.child,
    );
    return primary == null
        ? viewport
        : PrimaryScrollController.none(child: viewport);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ComposerSheetHeader(title: widget.title),
      Expanded(child: _buildViewport(context)),
      const DSeparator(),
      DSheetFooter(
        children: [
          ?widget.error,
          Row(
            children: [
              if (widget.onRemove case final remove?) ...[
                Expanded(
                  child: DButton(
                    label: Text(widget.removeLabel!),
                    onPressed: remove,
                    variant: DButtonVariant.destructive,
                    expanded: true,
                  ),
                ),
                const SizedBox(width: DSpacing.controlGap),
              ],
              Expanded(
                child: DButton(
                  label: Text(context.l10n.apply),
                  onPressed: widget.onApply,
                  variant: DButtonVariant.primary,
                  expanded: true,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
