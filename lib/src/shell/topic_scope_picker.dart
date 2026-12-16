import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../models/topic.dart';
import 'category_icon.dart';

enum TopicScope { category, tag }

/// Both halves open the same sheet. The sheet owns the active tab until closed.
class TopicScopePicker extends StatefulWidget {
  const TopicScopePicker({
    super.key,
    required this.category,
    required this.tagLabel,
    required this.builder,
    this.controller,
    this.onOpenChanged,
    this.onEscape,
    this.loading = false,
    this.composer = false,
    this.enabled = true,
  });

  final TopicCategory? category;
  final String? tagLabel;
  final Widget Function(TopicScope scope) builder;
  final DPopoverController? controller;
  final ValueChanged<bool>? onOpenChanged;
  final bool Function()? onEscape;
  final bool loading;
  final bool composer;
  final bool enabled;

  @override
  State<TopicScopePicker> createState() => _TopicScopePickerState();
}

class _TopicScopePickerState extends State<TopicScopePicker> {
  TopicScope _scope = TopicScope.category;
  bool _ignoreComposerKeyboard = false;
  DPopoverController? _controller;
  FocusNode? _composerField;

  FocusNode? get _focusedField {
    final focus = FocusManager.instance.primaryFocus;
    final editor = focus?.context?.findAncestorStateOfType<EditableTextState>();
    return editor?.widget.focusNode;
  }

  void _restoreComposerField() {
    final field = _composerField;
    _composerField = null;
    if (field != null &&
        field.context?.mounted == true &&
        field.canRequestFocus) {
      field.requestFocus();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final tag = widget.tagLabel;
    final selected = category != null || tag != null;
    final controller =
        widget.controller ?? (_controller ??= DPopoverController());
    final size = widget.composer ? DButtonSize.large : DButtonSize.filter;
    final title = context.l10n.categoriesAndTags;
    return DPopover(
      controller: controller,
      onEscape: widget.onEscape,
      sheetOnMobile: true,
      mobileSheetVariant: DSheetVariant.adaptiveMenu,
      mobileSheetSizeToContent: false,
      mobileSheetAvoidKeyboard: !_ignoreComposerKeyboard,
      mobileSheetContentLoading: widget.loading,
      restoreFocus: _composerField == null,
      onOpenChange: (open, reason) {
        if (reason == DPopoverChangeReason.lifecycle) {
          _composerField = null;
        } else if (!open &&
            _composerField != null &&
            View.of(context).viewInsets.bottom > 0 &&
            _focusedField != null) {
          // Search already owns the visible keyboard. Hand it directly to the
          // composer so the platform doesn't hide it between text clients.
          _restoreComposerField();
        }
        widget.onOpenChanged?.call(open);
      },
      onOpenChangeComplete: (open) {
        if (open || controller.isOpen || _composerField == null) return;
        if (ModalRoute.isCurrentOf(context) == true) {
          _restoreComposerField();
        } else {
          _composerField = null;
        }
      },
      content: DPopoverContent(
        semanticLabel: title,
        scrollable: false,
        padding: const EdgeInsets.symmetric(vertical: DSpacing.sm),
        child: Column(
          children: [
            Expanded(
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (focused) {
                  if (focused && _ignoreComposerKeyboard) {
                    setState(() => _ignoreComposerKeyboard = false);
                  }
                },
                child: widget.builder(_scope),
              ),
            ),
            DReferenceTextScale(
              child: DToggleGroup<TopicScope>(
                values: [_scope],
                allowEmptySelection: false,
                inset: true,
                size: DToggleSize.segment,
                semanticLabel: title,
                onChanged: (values) => setState(() => _scope = values.single),
                items: [
                  DToggleGroupItem(
                    value: TopicScope.category,
                    child: Text(context.l10n.categories),
                  ),
                  DToggleGroupItem(
                    value: TopicScope.tag,
                    child: Text(context.l10n.tags),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      child: DPopoverTrigger(
        builder: (context, trigger) {
          Widget side(
            TopicScope scope,
            Widget icon,
            String name,
            bool showLabel,
          ) {
            final isCategory = scope == TopicScope.category;
            final key = ValueKey(
              widget.composer
                  ? (isCategory ? 'composer-category' : 'composer-tags')
                  : (isCategory
                        ? 'topic-list-category-filter'
                        : 'topic-list-tag-filter'),
            );
            void open() {
              if (widget.composer && !trigger.open) {
                // Navigator otherwise refocuses the editor as soon as the
                // route pops, while the sheet is still sliding offscreen.
                final field = _composerField = _focusedField;
                // The composer holds its keyboard insets only once the
                // picker's route covers it, and that route is pushed after
                // the next frame. Releasing the keyboard any earlier lets the
                // first step of its dismissal resize the composer.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (identical(_composerField, field)) field?.unfocus();
                });
              }
              setState(() {
                // The editor's keyboard dismisses as the picker takes focus.
                // Lay out for a keyboard again when focus enters the picker.
                _ignoreComposerKeyboard =
                    widget.composer && View.of(context).viewInsets.bottom > 0;
                _scope = category == null && tag != null
                    ? TopicScope.tag
                    : scope;
              });
              trigger.toggle();
            }

            final variant = selected
                ? DButtonVariant.quietSelected
                : DButtonVariant.quiet;
            final button = showLabel
                ? DButton(
                    key: key,
                    icon: icon,
                    variant: variant,
                    size: size,
                    label: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    semanticLabel: name,
                    hasPopup: true,
                    expanded: trigger.open,
                    onPressed: widget.enabled ? open : null,
                  )
                : DButton.iconOnly(
                    key: key,
                    icon: icon,
                    tooltip: name,
                    semanticLabel: name,
                    variant: variant,
                    size: size,
                    hasPopup: true,
                    expanded: trigger.open,
                    onPressed: widget.enabled ? open : null,
                  );
            return ConstrainedBox(
              key: widget.composer
                  ? ValueKey(
                      isCategory
                          ? 'composer-category-action'
                          : 'composer-add-tag',
                    )
                  : null,
              constraints: BoxConstraints(maxWidth: isCategory ? 200 : 120),
              child: button,
            );
          }

          return IntrinsicWidth(
            child: DButtonGroup.quiet(
              semanticLabel: title,
              selected: selected,
              children: [
                DButtonGroupExpanded(
                  child: side(
                    TopicScope.category,
                    CategorySquare(
                      color: category == null
                          ? null
                          : Color(category.colorValue),
                      size: 10,
                    ),
                    category?.name ?? context.l10n.category,
                    category != null || !DFitRow.tightOf(context),
                  ),
                ),
                Stack(
                  children: [
                    side(
                      TopicScope.tag,
                      const DIcon(DIcons.tag),
                      tag ?? context.l10n.tags,
                      tag != null,
                    ),
                    PositionedDirectional(
                      start: 0,
                      top: 0,
                      bottom: 0,
                      child: FractionallySizedBox(
                        heightFactor: .4,
                        child: DSeparator(
                          orientation: Axis.vertical,
                          color: DTokens.of(context)
                              .quietControlSurface(selected: selected)
                              .foreground
                              .withValues(alpha: .25),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class TopicCategoryLevelHeader extends StatelessWidget {
  const TopicCategoryLevelHeader({
    super.key,
    required this.current,
    required this.categories,
    required this.onBack,
  });

  final TopicCategory current;
  final List<TopicCategory> categories;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final back =
        categories
            .where((c) => c.id == current.parentCategoryId)
            .firstOrNull
            ?.name ??
        context.l10n.categories;
    return DSheetHeader(
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: DButton(
                  key: const ValueKey('category-selector-parent-back'),
                  variant: DButtonVariant.inline,
                  foregroundColor: DTokens.of(context).primary,
                  icon: const DIcon(DIcons.chevronLeft),
                  label: Text(
                    back,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: onBack,
                ),
              ),
            ),
            Expanded(
              child: DSheetTitle(
                child: Text(
                  current.name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const Spacer(),
          ],
        ),
      ],
    );
  }
}
