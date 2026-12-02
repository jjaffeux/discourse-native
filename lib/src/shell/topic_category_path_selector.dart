import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../models/site_config.dart';
import '../models/topic.dart';
import '../theme/app_theme.dart';
import 'category_icon.dart';
import 'topic_category_path.dart';
import 'topic_category_selector.dart';

/// A joined category path with a searchable sibling menu at every level.
class TopicCategoryPathSelector extends StatelessWidget {
  static const _maxSegmentWidth = 180.0;
  // A separator's rotated stroke and its insets between two levels.
  static const _separatorWidth = 11.5;

  const TopicCategoryPathSelector({
    super.key,
    required this.siteUrl,
    required this.categories,
    required this.selectedCategoryId,
    required this.onSelected,
    this.keyPrefix = 'category-path',
    this.maxCategoryNesting = SiteConfig.defaultMaxCategoryNesting,
    this.segmentBuilder,
    this.exact = false,
    this.iconOnly = false,
    this.single = false,
  }) : assert(maxCategoryNesting > 0);

  final String siteUrl;
  final List<TopicCategory> categories;
  final int? selectedCategoryId;
  final ValueChanged<TopicCategory?>? onSelected;
  final String keyPrefix;
  final bool exact;

  /// The single visible category opens its children or, for a leaf, its siblings.
  final bool single;

  /// Shows every level as its mark alone, named in its tooltip and aloud.
  final bool iconOnly;

  /// The site's maximum depth, counting the root as level one.
  /// An existing deeper selection remains visible if cached settings change.
  final int maxCategoryNesting;

  /// Page filters can keep their existing editor behind the shared path artwork.
  final Widget Function(BuildContext, int, TopicCategory?, String, bool)?
  segmentBuilder;

  @override
  Widget build(BuildContext context) {
    final resolved = _resolvePath();
    final deeper = resolved.children[resolved.selectedId] ?? const [];
    final levels = single
        ? 1
        : resolved.path.length +
              (resolved.path.isEmpty ||
                      resolved.path.length < maxCategoryNesting &&
                          deeper.isNotEmpty
                  ? 1
                  : 0);
    return DLayoutSelector<_PathFit>(
      select: (context, constraints) {
        final labelledRoom = levels * _maxSegmentWidth;
        DFitRow.reportRoomBreakpoint(context, labelledRoom);
        final room = constraints.constrainWidth(_maximumWidth(context));
        if (DControlStyle.isTouch(context)) {
          return DFitRow.tightOf(context) ? _PathFit.marks : _PathFit.labels;
        }
        final squareRoom = _squareRoom(context, levels);
        DFitRow.reportRoomBreakpoint(context, squareRoom);
        if (room < squareRoom) return _PathFit.scrolled;
        return DFitRow.tightOf(context) || room < labelledRoom
            ? _PathFit.marks
            : _PathFit.labels;
      },
      builder: (context, fit) =>
          _buildPath(context, resolved: resolved, levels: levels, fit: fit),
    );
  }

  /// The least a desktop path can be shrunk to: every level's square control
  /// and the separators between them. Below it nothing can shrink further, so
  /// the path scrolls rather than overflowing its row.
  double _squareRoom(BuildContext context, int levels) =>
      levels *
          DControlStyle.scaledHeight(
            DControlSize.filter,
            MediaQuery.textScalerOf(context),
            context: context,
          ) +
      (levels - 1) * _separatorWidth;

  double _maximumWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width - 32).clamp(0.0, double.infinity);

  _ResolvedPath _resolvePath() {
    final byId = {for (final category in categories) category.id: category};
    final selected = byId[selectedCategoryId];
    final path = selected == null
        ? const <TopicCategory>[]
        : topicCategoryPath(selected, categoryFor: (id) => byId[id]);
    final children = <int?, List<TopicCategory>>{};
    for (final category in byId.values) {
      final parentId = byId.containsKey(category.parentCategoryId)
          ? category.parentCategoryId
          : null;
      (children[parentId] ??= []).add(category);
    }
    for (final siblings in children.values) {
      siblings.sort(_compareCategories);
    }
    return (
      byId: byId,
      path: path,
      children: children,
      selectedId: selected?.id,
    );
  }

  Widget _buildPath(
    BuildContext context, {
    required _ResolvedPath resolved,
    required int levels,
    required _PathFit fit,
  }) {
    final (:byId, :path, :children, selectedId: _) = resolved;
    final short = fit != _PathFit.labels;
    final shrinks = !DControlStyle.isTouch(context) && fit != _PathFit.scrolled;
    final maximumWidth = _maximumWidth(context);

    Widget segment(int level) {
      final category = single ? path.lastOrNull : path.elementAtOrNull(level);
      final menuLevel = !single || category == null
          ? level
          : path.length -
                1 +
                (path.length < maxCategoryNesting &&
                        (children[category.id]?.isNotEmpty ?? false)
                    ? 1
                    : 0);
      final parent = menuLevel == 0 ? null : path[menuLevel - 1];
      final prefix = switch (level) {
        0 => '$keyPrefix-category',
        1 => '$keyPrefix-subcategory',
        _ => '$keyPrefix-subcategory-$level',
      };
      final label =
          category?.name ??
          (level == 0
              ? context.l10n.categories
              : exact
              ? context.l10n.filterNoSubcategories
              : context.l10n.subcategoryTopiccategoryselector);
      final iconOnly =
          this.iconOnly ||
          (single
              ? category == null && (DFitRow.compactOf(context) || short)
              : DFitRow.compactOf(context) ||
                    short &&
                        (path.isEmpty && DControlStyle.isTouch(context) ||
                            path.isNotEmpty && level != path.length - 1));
      final icon = category != null
          ? CategoryIcon(
              key: ValueKey(('$prefix-selected-icon', category.id)),
              category: category,
              siteUrl: siteUrl,
              size: 14,
              squareSize: 10,
            )
          : level == 0
          ? const CategorySquare(color: null, size: 10)
          : exact
          ? const DIcon(noSubcategoriesIcon)
          : const DIcon(DIcons.plus);
      if (segmentBuilder case final builder?) {
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxSegmentWidth),
          child: builder(context, menuLevel, category, label, iconOnly),
        );
      }
      final semanticLabel = category != null
          ? context.l10n.categoryPathSegment(
              topicCategoryPathLabel(category, categoryFor: (id) => byId[id]),
            )
          : parent == null
          ? context.l10n.filterByCategory
          : exact
          ? context.l10n.filterNoSubcategories
          : context.l10n.filterBySubcategoryOf(parent.name);
      return KeyedSubtree(
        key: ValueKey((siteUrl, maxCategoryNesting, level, parent?.id)),
        child: TopicCategorySelector(
          key: ValueKey('$prefix-filter'),
          keyPrefix: prefix,
          siteUrl: siteUrl,
          categories: children[parent?.id] ?? const [],
          selected: path.elementAtOrNull(menuLevel),
          parent: parent,
          includeAll: menuLevel == 0,
          clearSelectionLabel: parent != null && category != null
              ? context.l10n.allOfCategory(parent.name)
              : null,
          hasChildren: (item) =>
              menuLevel + 1 < maxCategoryNesting &&
              (children[item.id]?.isNotEmpty ?? false),
          onSelected: onSelected == null
              ? null
              : (value) => onSelected!(value ?? parent),
          triggerBuilder: (context, trigger) => Focus(
            canRequestFocus: false,
            skipTraversal: true,
            includeSemantics: false,
            onFocusChange: (focused) {
              if (!focused) return;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted && trigger.focusNode.hasFocus) {
                  Scrollable.ensureVisible(context, alignment: .5);
                }
              });
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxSegmentWidth),
              child: iconOnly
                  ? DButton.iconOnly(
                      size: DButtonSize.filter,
                      variant: DButtonVariant.quiet,
                      icon: icon,
                      tooltip: label,
                      semanticLabel: semanticLabel,
                      onPressed: onSelected == null ? null : trigger.toggle,
                      focusNode: trigger.focusNode,
                      expanded: trigger.open,
                      hasPopup: true,
                    )
                  : DButton(
                      size: DButtonSize.filter,
                      variant: DButtonVariant.quiet,
                      alignment: AlignmentDirectional.centerStart,
                      label: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: category == null && level > 0
                            ? TextStyle(
                                color: Theme.of(context).discourse.whisper,
                              )
                            : null,
                      ),
                      icon: category != null || level == 0 ? icon : null,
                      semanticLabel: semanticLabel,
                      onPressed: onSelected == null ? null : trigger.toggle,
                      focusNode: trigger.focusNode,
                      expanded: trigger.open,
                      hasPopup: true,
                    ),
            ),
          ),
        ),
      );
    }

    final group = DButtonGroup.quiet(
      selected: path.isNotEmpty,
      semanticLabel: context.l10n.filterByCategory,
      children: [
        for (var level = 0; level < levels; level++) ...[
          if (level > 0)
            DButtonGroupText(
              padding: EdgeInsets.symmetric(
                horizontal:
                    DControlStyle.isTouch(context) && DFitRow.compactOf(context)
                    ? 2
                    : 5,
              ),
              child: Transform.rotate(
                angle: .3141592653589793,
                child: DSeparator(
                  orientation: Axis.vertical,
                  length: 14,
                  thickness: 1.5,
                  radius: BorderRadius.circular(1),
                  color: DTokens.of(
                    context,
                  ).mutedForeground.withValues(alpha: .45),
                ),
              ),
            ),
          if (shrinks && level == (path.isEmpty ? 0 : path.length - 1))
            DButtonGroupExpanded(child: segment(level))
          else
            segment(level),
        ],
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maximumWidth),
      child: shrinks
          ? IntrinsicWidth(child: group)
          : _CategoryPathViewport(child: group),
    );
  }
}

class _CategoryPathViewport extends StatefulWidget {
  const _CategoryPathViewport({required this.child});

  final Widget child;

  @override
  State<_CategoryPathViewport> createState() => _CategoryPathViewportState();
}

class _CategoryPathViewportState extends State<_CategoryPathViewport> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DScrollViewport(
    controller: _controller,
    axis: Axis.horizontal,
    child: widget.child,
  );
}

/// How a path spends the room its row gives it.
enum _PathFit {
  labels,
  marks,

  /// Narrower than the path's own square controls.
  scrolled,
}

typedef _ResolvedPath = ({
  Map<int, TopicCategory> byId,
  List<TopicCategory> path,
  Map<int?, List<TopicCategory>> children,
  int? selectedId,
});

const noSubcategoriesIcon = DIconData(
  'no-subcategories',
  '<svg viewBox="0 0 16 16" fill="none" xmlns="http://www.w3.org/2000/svg">'
      '<circle cx="8" cy="8" r="6" stroke="currentColor" stroke-width="1.5"/>'
      '<path d="m4 4 8 8" stroke="currentColor" stroke-width="1.5"/>'
      '</svg>',
);

int _compareCategories(TopicCategory left, TopicCategory right) {
  final leftPosition = left.position;
  final rightPosition = right.position;
  if (leftPosition != null || rightPosition != null) {
    if (leftPosition == null) return 1;
    if (rightPosition == null) return -1;
    final positioned = leftPosition.compareTo(rightPosition);
    if (positioned != 0) return positioned;
  }
  final folded = left.name.toLowerCase().compareTo(right.name.toLowerCase());
  return folded != 0 ? folded : left.id.compareTo(right.id);
}
