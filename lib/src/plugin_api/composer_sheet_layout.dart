import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'composer_sheet_header.dart';

/// Opens a composer tool at the full phone sheet height, even for short forms.
Future<T?> showExpandedComposerSheet<T>({
  required BuildContext context,
  required String title,
  required DSheetContentBuilder<T> builder,
}) => showDSheet<T>(
  context: context,
  side: DSheetSide.bottom,
  variant: DSheetVariant.adaptiveMenu,
  sizeToContent: false,
  initiallyExpanded: true,
  builder: (context, sheet) => DSheetContent(
    side: DSheetSide.bottom,
    variant: DSheetVariant.adaptiveMenu,
    semanticLabel: title,
    showCloseButton: false,
    scrollWholeSheet: false,
    children: [
      DSheetHeader(
        children: [
          DSheetTitle(
            child: DText(title, variant: DTextVariant.h4, headingLevel: 1),
          ),
        ],
      ),
      Expanded(child: DPhoneSheet.page(child: builder(context, sheet))),
    ],
  ),
);

/// Mobile composer form composition with independently scrolling fields.
class ComposerSheetLayout extends StatefulWidget {
  const ComposerSheetLayout({
    super.key,
    this.title,
    required this.child,
    required this.onApply,
    this.onRemove,
    this.removeLabel,
    this.error,
  }) : assert(onRemove == null || removeLabel != null);

  /// Omit when the surrounding sheet already supplies a header.
  final String? title;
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
      if (widget.title case final title?) ComposerSheetHeader(title: title),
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
