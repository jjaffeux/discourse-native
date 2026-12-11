import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../theme/discourse_typography.dart';

/// A filter in a title-bar menu. Counts represent unread items, never total rows.
class DesktopHeaderMenuFilter<T extends Object> {
  const DesktopHeaderMenuFilter(
    this.value,
    this.label, {
    this.unread = 0,
    this.key,
  });
  final T value;
  final String label;
  final int unread;
  final Key? key;
}

/// Shared chat/notification dropdown composition using Native interaction owners.
class DesktopHeaderMenu<T extends Object> extends StatelessWidget {
  const DesktopHeaderMenu({
    super.key,
    required this.title,
    required this.action,
    required this.onAction,
    required this.filters,
    required this.value,
    required this.onChanged,
    required this.child,
    this.busy = false,
    this.controlsKey,
    this.notificationStyle = false,
    this.filtersKey,
  });

  final String title;
  final String action;
  final VoidCallback? onAction;
  final List<DesktopHeaderMenuFilter<T>> filters;
  final T value;
  final ValueChanged<T> onChanged;
  final Widget child;
  final bool busy;
  final bool notificationStyle;
  final Key? filtersKey;

  /// Resets account-bound gestures without replacing the displayed feed.
  final Key? controlsKey;

  static const double width = 400;

  static bool isActiveOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesktopHeaderMenuScope>() !=
      null;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final phoneSheet = DPhoneSheet.contains(context);
      final fillSheet =
          notificationStyle &&
          constraints.hasBoundedHeight &&
          context.findAncestorWidgetOfExactType<DSheetContent>() != null;
      final footer = fillSheet && phoneSheet;
      final feed = _DesktopHeaderMenuScope(child: child);
      return ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: fillSheet
              ? constraints.maxHeight
              : notificationStyle
              ? 0
              : math.min(
                  460,
                  constraints.hasBoundedHeight
                      ? constraints.maxHeight
                      : math.max(120, MediaQuery.sizeOf(context).height - 130),
                ),
          maxHeight: fillSheet
              ? constraints.maxHeight
              : math.min(
                  notificationStyle ? 640 : 460,
                  constraints.hasBoundedHeight
                      ? constraints.maxHeight
                      : math.max(120, MediaQuery.sizeOf(context).height - 130),
                ),
        ),
        child: Column(
          mainAxisSize: notificationStyle && !fillSheet
              ? MainAxisSize.min
              : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: notificationStyle && phoneSheet
                  ? const EdgeInsetsDirectional.fromSTEB(16, 5, 8, 2.5)
                  : notificationStyle
                  ? const EdgeInsetsDirectional.fromSTEB(15, 10, 10, 0)
                  : const EdgeInsets.fromLTRB(11, 6, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: notificationStyle
                          ? Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontSize: phoneSheet ? 17 : null,
                              fontWeight: FontWeight.w600,
                            )
                          : Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Flexible(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: DButton(
                        key: controlsKey,
                        label: Text(action, softWrap: true),
                        variant: DButtonVariant.ghost,
                        size: DButtonSize.small,
                        density: notificationStyle
                            ? DButtonDensity.menuAction
                            : DButtonDensity.standard,
                        loading: busy,
                        onPressed: onAction,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!footer)
              Padding(
                key: filtersKey,
                padding: notificationStyle
                    ? EdgeInsets.zero
                    : const EdgeInsets.fromLTRB(8, 8, 8, 10),
                child: DToggleGroup<T>(
                  key: controlsKey,
                  values: [value],
                  onChanged: (values) => onChanged(values.single),
                  onItemActivated: (activated) {
                    if (activated == value) onChanged(activated);
                  },
                  allowEmptySelection: false,
                  scrollable: true,
                  size: DToggleSize.small,
                  density: notificationStyle
                      ? DToggleDensity.menuFilter
                      : DToggleDensity.standard,
                  variant: DToggleVariant.outline,
                  spacing: 1.5,
                  semanticLabel: title,
                  items: [
                    for (final filter in filters)
                      DToggleGroupItem(
                        value: filter.value,
                        semanticLabel: filter.unread > 0
                            ? context.l10n.unreadUsermenu(
                                filter.label,
                                '${filter.unread}',
                              )
                            : filter.label,
                        visualStyle: const DToggleVisualStyle(
                          borderRadius: BorderRadius.all(Radius.circular(999)),
                        ),
                        child: KeyedSubtree(
                          key: filter.key,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              Text(filter.label),
                              if (filter.unread > 0)
                                Text(
                                  filter.unread > 99
                                      ? '99+'
                                      : '${filter.unread}',
                                  style: notificationStyle
                                      ? TextStyle(
                                          fontSize: DiscourseTypography.micro,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color:
                                              (filter.value == value
                                                      ? DTokens.of(context)
                                                            .buttonTheme
                                                            .primary
                                                            .foreground
                                                      : Color.lerp(
                                                          DTokens.of(
                                                            context,
                                                          ).colors.surface,
                                                          DTokens.of(
                                                            context,
                                                          ).foreground,
                                                          .62,
                                                        )!)
                                                  .withValues(
                                                    alpha: filter.value == value
                                                        ? .85
                                                        : .7,
                                                  ),
                                        )
                                      : null,
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            // A sheet's head has no rule under it; a dropdown's has.
            if (!fillSheet)
              DSeparator(
                space: 1,
                color: notificationStyle
                    ? Color.lerp(
                        DTokens.of(context).background,
                        DTokens.of(context).foreground,
                        .12,
                      )
                    : null,
              ),
            Flexible(
              fit: notificationStyle && !fillSheet
                  ? FlexFit.loose
                  : FlexFit.tight,
              child: footer
                  ? DSheetScrollBody(
                      fill: true,
                      footer: DSheetFooter(
                        key: filtersKey,
                        padding: const EdgeInsets.fromLTRB(11, 13, 11, 8),
                        children: [
                          DScrollFadeScope(
                            horizontalExtent: 28,
                            child: _PhoneFilters<T>(
                              key: controlsKey,
                              menu: this,
                            ),
                          ),
                        ],
                      ),
                      child: feed,
                    )
                  : feed,
            ),
          ],
        ),
      );
    },
  );
}

// Keep the switch, its focus nodes and its sliding indicator out of live count
// updates. Only the labels need to observe the new totals.
class _PhoneFilters<T extends Object> extends StatefulWidget {
  const _PhoneFilters({super.key, required this.menu});

  final DesktopHeaderMenu<T> menu;

  @override
  State<_PhoneFilters<T>> createState() => _PhoneFiltersState<T>();
}

class _PhoneFiltersState<T extends Object> extends State<_PhoneFilters<T>> {
  late final _filters = ValueNotifier(widget.menu.filters);
  final _filterMenu = DDropdownMenuController();
  Widget? _switch;

  @override
  void didUpdateWidget(_PhoneFilters<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.menu;
    final menu = widget.menu;
    if (old.title != menu.title ||
        old.value != menu.value ||
        !listEquals(
          [for (final filter in old.filters) filter.value],
          [for (final filter in menu.filters) filter.value],
        )) {
      _switch = null;
    }
    _filters.value = menu.filters;
  }

  @override
  void dispose() {
    _filterMenu.dispose();
    _filters.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _switch ??= widget.menu.filters.length > 4 ? _dropdown() : _segments();

  Widget _segments() => DToggleGroup<T>(
    values: [widget.menu.value],
    semanticLabel: widget.menu.title,
    onChanged: (values) => widget.menu.onChanged(values.single),
    onItemActivated: (value) {
      if (value == widget.menu.value) widget.menu.onChanged(value);
    },
    allowEmptySelection: false,
    size: DToggleSize.segment,
    inset: true,
    items: [
      for (final (index, filter) in widget.menu.filters.indexed)
        DToggleGroupItem(
          value: filter.value,
          child: ValueListenableBuilder(
            valueListenable: _filters,
            builder: (context, filters, _) {
              final item = filters[index];
              return Semantics(
                key: item.key,
                excludeSemantics: true,
                label: _spokenLabel(context, item),
                child: _label(context, item),
              );
            },
          ),
        ),
    ],
  );

  Widget _dropdown() => ValueListenableBuilder(
    valueListenable: _filters,
    builder: (context, filters, _) {
      final menu = widget.menu;
      final selected = filters.firstWhere(
        (filter) => filter.value == menu.value,
        orElse: () => filters.first,
      );
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: DDropdownMenu(
          controller: _filterMenu,
          sheetOnMobile: true,
          mobileSheetVariant: DSheetVariant.adaptiveMenu,
          mobileSheetShowCloseButton: false,
          content: DDropdownMenuContent(
            align: DPopoverAlign.start,
            semanticLabel: menu.title,
            children: [
              DDropdownMenuRadioGroup<T>(
                value: menu.value,
                onChanged: (value) {
                  _filterMenu.close();
                  menu.onChanged(value);
                },
                children: [
                  for (final filter in filters)
                    DDropdownMenuRadioItem<T>(
                      key: filter.key,
                      value: filter.value,
                      semanticLabel: _spokenLabel(context, filter),
                      child: _label(context, filter),
                    ),
                ],
              ),
            ],
          ),
          child: DDropdownMenuTrigger(
            builder: (context, trigger) => DButton(
              key: const ValueKey('user-menu-filter-select'),
              label: _label(context, selected),
              semanticLabel: _spokenLabel(context, selected),
              variant: DButtonVariant.secondary,
              shape: DButtonShape.pill,
              size: DControlSize.segment,
              focusNode: trigger.focusNode,
              hasPopup: true,
              expanded: trigger.open,
              onPressed: trigger.toggle,
            ),
          ),
        ),
      );
    },
  );

  String _spokenLabel(BuildContext context, DesktopHeaderMenuFilter<T> item) =>
      item.unread > 0
      ? context.l10n.unreadUsermenu(item.label, '${item.unread}')
      : item.label;

  Widget _label(BuildContext context, DesktopHeaderMenuFilter<T> item) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: DSpacing.sm,
    children: [
      Flexible(
        child: Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      if (item.unread > 0)
        DBadge(
          size: DBadgeSize.count,
          backgroundColor: DTokens.of(context).selectionTint,
          child: Text(item.unread > 99 ? '99+' : '${item.unread}'),
        ),
    ],
  );
}

/// One shared row geometry for title-bar chat and notification feeds.
class DesktopHeaderMenuRow extends StatelessWidget {
  const DesktopHeaderMenuRow({
    super.key,
    required this.title,
    required this.onPressed,
    required this.unread,
    this.description,
    this.leading,
    this.time,
    this.count = 0,
    this.semanticLabel,
    this.notificationStyle = false,
  });
  final Widget title;
  final Widget? description;
  final Widget? leading;
  final String? time;
  final int count;
  final bool unread;
  final VoidCallback onPressed;
  final String? semanticLabel;
  final bool notificationStyle;

  @override
  Widget build(BuildContext context) => notificationStyle
      ? DMenuFeedRow(
          title: title,
          description: description,
          leading: leading,
          time: time,
          count: count,
          unread: unread,
          semanticLabel: semanticLabel,
          onPressed: onPressed,
        )
      : DItem(
          size: DItemSize.sm,
          shape: DItemShape.menu,
          padding: const EdgeInsets.all(7),
          onPressed: onPressed,
          semanticLabel: semanticLabel,
          children: [
            if (leading != null) DItemMedia(child: leading!),
            DItemContent(
              children: [
                DItemTitle(
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            fontWeight: unread
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                          child: title,
                        ),
                      ),
                      if (time != null)
                        Text(
                          time!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: DTokens.of(context).mutedForeground,
                              ),
                        ),
                    ],
                  ),
                ),
                if (description != null) DItemDescription(child: description!),
              ],
            ),
            if (unread)
              DItemActions(
                children: [
                  if (count > 0)
                    DBadge(child: Text(count > 99 ? '99+' : '$count'))
                  else
                    DNotificationDot(color: DTokens.of(context).primary),
                ],
              ),
          ],
        );
}

class _DesktopHeaderMenuScope extends InheritedWidget {
  const _DesktopHeaderMenuScope({required super.child});
  @override
  bool updateShouldNotify(_DesktopHeaderMenuScope oldWidget) => false;
}
