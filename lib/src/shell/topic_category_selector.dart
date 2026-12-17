import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../foundation/latest_wins_queued_lookup_controller.dart';
import '../models/topic.dart';
import 'category_icon.dart';
import 'platform.dart';
import 'topic_category_path.dart';
import 'topic_scope_picker.dart';
import 'topic_taxonomy_button.dart';

/// The category button and searchable dropdown shared by filters and editors.
///
/// [categories] supplies eligible local choices. An asynchronous [search]
/// enriches those choices; obsolete results are ignored on close/disposal.
/// [includeAll] exposes a null selection for list filtering.
/// [clearSelectionLabel] exposes the same null selection with authoring copy,
/// such as "No subcategory" when the caller restores the parent category.
class TopicCategorySelector extends StatefulWidget {
  const TopicCategorySelector({
    super.key,
    required this.siteUrl,
    required this.categories,
    required this.selected,
    required this.onSelected,
    this.search,
    this.labelFor,
    this.categoryFor,
    this.parent,
    this.includeAll = false,
    this.clearSelectionLabel,
    this._placeholder,
    this.keyPrefix = 'category-selector',
    this.size = DButtonSize.regular,
    this.valueKey,
    this.inline = false,
    this.expandedSheetOnMobile = false,
    this.triggerBuilder,
    this.hasChildren,
    this.browseSubcategories = false,
  });

  final String siteUrl;
  final List<TopicCategory> categories;
  final TopicCategory? selected;
  final ValueChanged<TopicCategory?>? onSelected;
  final Future<List<TopicCategory>> Function(String query)? search;
  final String Function(TopicCategory category)? labelFor;
  final TopicCategory? Function(int id)? categoryFor;
  final TopicCategory? parent;
  final bool includeAll;
  final String? clearSelectionLabel;
  final String? _placeholder;
  String get placeholder => _placeholder ?? appL10n.categories;
  final String keyPrefix;
  final DButtonSize size;
  final Key? valueKey;
  final bool inline;
  final bool expandedSheetOnMobile;

  /// Reuses the selector popup with a caller's Native trigger composition.
  final DComboboxTriggerBuilder<int>? triggerBuilder;

  /// Marks categories that offer another level in a category path.
  final bool Function(TopicCategory category)? hasChildren;
  final bool browseSubcategories;

  @override
  State<TopicCategorySelector> createState() => _TopicCategorySelectorState();
}

class _TopicCategorySelectorState extends State<TopicCategorySelector> {
  final _combobox = DComboboxController<int>();
  late final _lookup =
      LatestWinsQueuedLookupController<String, List<TopicCategory>>(
        lookup: (query) => widget.search!(query.trim()),
        onResult: _received,
        onError: (_, _) {
          setState(() {
            _results = const [];
            _loading = false;
            _error = appL10n.couldnTLoadCategories;
          });
        },
      );
  Timer? _debounce;
  String _query = '';
  List<TopicCategory> _results = const [];
  bool _loading = false;
  bool _open = false;
  String? _error;
  int? _highlighted;
  TopicCategory? _browsingParent;

  String _label(TopicCategory category) =>
      widget.labelFor?.call(category) ?? category.name;

  bool get _canClear => widget.includeAll || widget.clearSelectionLabel != null;

  bool _hasBrowseChildren(TopicCategory category) =>
      widget.browseSubcategories &&
      widget.categories.any((child) => child.parentCategoryId == category.id);

  List<TopicCategory> get _matches {
    final query = _query.trim().toLowerCase();
    final matches = {
      for (final category in widget.categories)
        if (_label(category).toLowerCase().contains(query) ||
            category.slug.toLowerCase().contains(query))
          category.id: category,
      for (final category in _results) category.id: category,
    };
    if (!widget.browseSubcategories) {
      return matches.values.toList(growable: false);
    }
    if (query.isNotEmpty) return matches.values.toList(growable: false);
    final parent = _browsingParent;
    if (parent != null) {
      return matches.values
          .where((category) => category.parentCategoryId == parent.id)
          .toList(growable: false);
    }
    return matches.values
        .where((category) => !matches.containsKey(category.parentCategoryId))
        .toList(growable: false);
  }

  TopicCategory? _parentOf(TopicCategory category) => widget.categories
      .where((item) => item.id == category.parentCategoryId)
      .firstOrNull;

  void _browse(TopicCategory? parent) {
    _debounce?.cancel();
    _lookup.invalidate();
    _combobox.highlight(null);
    setState(() {
      _browsingParent = parent;
      _query = '';
      _results = const [];
      _loading = false;
      _error = null;
    });
    _highlight();
  }

  void _highlight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_combobox.isOpen) return;
      if (widget.browseSubcategories && context.isTouch) return;
      final matches = _matches;
      if (_highlighted != null &&
          matches.any((item) => item.id == _highlighted)) {
        return;
      }
      final selected = widget.selected?.id;
      _combobox.highlight(
        _query.trim().isEmpty &&
                (selected == null && _canClear ||
                    matches.any((category) => category.id == selected))
            ? selected ?? 0
            : matches.firstOrNull?.id,
      );
    });
  }

  void _received(List<TopicCategory> categories) {
    setState(() {
      _results = categories;
      _loading = false;
    });
    _highlight();
  }

  @override
  void initState() {
    super.initState();
    if (widget.inline) _openChanged(true, DComboboxChangeReason.imperative);
  }

  void _openChanged(bool open, DComboboxChangeReason _) {
    _debounce?.cancel();
    _lookup.invalidate();
    // The content keeps painting through its exit animation, so closing must
    // leave the last results on screen. Opening starts from a clean search.
    if (!open) {
      if (_open) setState(() => _open = false);
      return;
    }
    setState(() {
      _open = true;
      final selected = widget.selected;
      _browsingParent = selected == null
          ? null
          : _hasBrowseChildren(selected)
          ? selected
          : widget.browseSubcategories
          ? _parentOf(selected)
          : null;
      _query = '';
      _highlighted = null;
      _results = const [];
      _error = null;
      _loading = widget.search != null;
    });
    if (widget.search != null) {
      _lookup.request('');
    }
    _highlight();
  }

  void _queryChanged(String query, DComboboxChangeReason reason) {
    if (reason != DComboboxChangeReason.input) return;
    _debounce?.cancel();
    _lookup.invalidate();
    _combobox.highlight(null);
    setState(() {
      _query = query;
      _results = const [];
      _error = null;
      _loading = widget.search != null;
    });
    if (widget.search != null) {
      _debounce = Timer(
        const Duration(milliseconds: 250),
        () => _lookup.request(query),
      );
    }
    _highlight();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _lookup.dispose();
    _combobox.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final parent = widget.parent ?? _browsingParent;
    final toolbarChip =
        widget.browseSubcategories || widget.size == DButtonSize.toolbar;
    final noun = parent == null ? 'categories' : 'subcategories';
    final label = selected == null ? widget.placeholder : _label(selected);
    final matches = _matches;
    final matchesById = {for (final category in matches) category.id: category};
    final phoneBrowse = widget.browseSubcategories && context.isTouch;
    final standaloneBrowse = phoneBrowse && !widget.inline;
    final searching = phoneBrowse && _query.trim().isNotEmpty;
    final knownCategories = {
      for (final category in widget.categories) category.id: category,
      ...matchesById,
    };
    TopicCategory? knownCategory(int id) =>
        knownCategories[id] ?? widget.categoryFor?.call(id);
    final parentId = _browsingParent?.id;
    // Only offer the parent if it is still an eligible authoring choice.
    final keepParent = phoneBrowse && !searching
        ? knownCategories[parentId]
        : null;
    final searchCount = !standaloneBrowse || parentId == null || searching
        ? knownCategories.length
        : knownCategories.values
              .where(
                (category) =>
                    category.id != parentId &&
                    topicCategoryPath(
                      category,
                      categoryFor: knownCategory,
                    ).any((ancestor) => ancestor.id == parentId),
              )
              .length;
    final searchPaths = <int, String>{};
    if (searching) {
      for (final category in matches) {
        final path = topicCategoryPath(category, categoryFor: knownCategory);
        if (path.length > 1) {
          final ancestors = path
              .take(path.length - 1)
              .map((ancestor) => ancestor.name)
              .join(topicCategoryPathSeparator);
          searchPaths[category.id] = context.l10n.filterCategoryIn(ancestors);
        }
      }
    }
    final prefix = widget.keyPrefix;
    final contentKey = ValueKey('$prefix-popover');
    final sheetTitle = parent == null
        ? context.l10n.categories
        : context.l10n.subcategoriesOf(parent.name);
    final hint = phoneBrowse
        ? context.l10n.filterSearchCategories
        : context.l10n.filterTopiccategoryselector(noun);
    String? status = _error;
    if (!_loading && matches.isEmpty) {
      status ??= searching
          ? context.l10n.nothingMatchesTerm(_query.trim())
          : context.l10n.noMatching(noun);
    }

    void closePhonePicker() {
      _openChanged(false, DComboboxChangeReason.imperative);
      if (widget.inline) DPopoverClose.maybeOf(context)?.call();
    }

    void select(int? id) {
      if (id == null) return;
      if (id == 0 && _canClear) {
        widget.onSelected?.call(null);
      } else if (keepParent?.id == id && _query.trim().isEmpty) {
        widget.onSelected?.call(keepParent);
      } else {
        final category = _matches.where((item) => item.id == id).firstOrNull;
        if (category == null) return;
        // Browsing alone must not change the draft or remove its tags.
        if (phoneBrowse && _hasBrowseChildren(category)) {
          _browse(category);
          return;
        }
        widget.onSelected?.call(category);
      }
      if (phoneBrowse) closePhonePicker();
    }

    final input = DComboboxInput<int>(
      size: context.isTouch ? DControlSize.filter : DControlSize.regular,
      variant: phoneBrowse
          ? DInputGroupVariant.quiet
          : DInputGroupVariant.standard,
      key: ValueKey('$prefix-query'),
      placeholder: hint,
      semanticLabel: hint,
      registerAsAnchor: false,
      autofocus: context.isTouch,
      showTrigger: false,
      onSubmitted: !phoneBrowse
          ? null
          : (text) {
              if (text.trim().isEmpty) {
                closePhonePicker();
              } else {
                select(_highlighted ?? _matches.firstOrNull?.id);
              }
            },
      addons: [
        if (phoneBrowse)
          const DInputGroupAddon(
            child: DIcon(DIcons.magnifyingGlass, size: 14),
          ),
      ],
    );
    final children = <Widget>[
      if (widget.inline && !searching && _browsingParent != null)
        TopicCategoryLevelHeader(
          current: _browsingParent!,
          categories: widget.categories,
          onBack: () => _browse(_parentOf(_browsingParent!)),
        ),
      if (widget.inline ||
          !phoneBrowse ||
          DPhoneSheet.showsSearchFor(searchCount, hasQuery: searching))
        Padding(
          // Keep the focused editor mounted when the level header appears.
          key: ValueKey('$prefix-search-field'),
          padding: phoneBrowse
              ? const EdgeInsets.fromLTRB(15, 4, 15, 10)
              : DInsets.menu,
          child: phoneBrowse
              ? DPhoneSheet.page(child: DReferenceTextScale(child: input))
              : input,
        ),
      if (_browsingParent case final current? when !widget.inline && !searching)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DButton(
            key: ValueKey('$prefix-parent-back'),
            variant: DButtonVariant.quiet,
            icon: const DIcon(DIcons.chevronLeft),
            label: Text(context.l10n.categories),
            onPressed: () => _browse(_parentOf(current)),
          ),
        ),
      DComboboxList<int>(
        key: phoneBrowse ? ValueKey((parentId, searching)) : null,
        trailingBuilder: (context, option) {
          final category = matchesById[option.value];
          if (category == null || !_hasBrowseChildren(category)) return null;
          if (widget.inline) return const DBreadcrumbSeparator();
          return DComboboxItemAction(
            key: ValueKey(('$prefix-browse', category.id)),
            icon: DIcons.chevronRight,
            tooltip: context.l10n.subcategoriesOf(category.name),
            onPressed: () => _browse(category),
          );
        },
        itemBuilder: (context, option) {
          final category = matchesById[option.value];
          final searchPath = searchPaths[option.value];
          final sheet = DPhoneSheet.contains(context);
          final mark = category == null
              ? DIcon(
                  widget.clearSelectionLabel == null && keepParent == null
                      ? DIcons.layerGroup
                      : DIcons.xmark,
                  size: 16,
                )
              : CategoryIcon(
                  key: ValueKey(('category-selector-icon', option.value)),
                  category: category,
                  siteUrl: widget.siteUrl,
                  size: 16,
                  squareSize: sheet ? 12 : 10,
                  showLock: !sheet,
                );
          return Row(
            children: [
              // A phone sheet gives every mark one slot, so names line up.
              if (sheet)
                SizedBox(width: 18.5, child: Center(child: mark))
              else
                mark,
              SizedBox(width: sheet ? 13 : 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: searchPath == null
                          ? Text(
                              option.label,
                              maxLines: sheet ? 1 : null,
                              overflow: sheet ? TextOverflow.ellipsis : null,
                            )
                          : Text.rich(
                              TextSpan(
                                text: _label(category!),
                                children: [
                                  TextSpan(
                                    text: '  $searchPath',
                                    style: TextStyle(
                                      color: DTokens.of(
                                        context,
                                      ).mutedForeground,
                                      fontSize:
                                          DControlStyle.menuFontSizeOf(
                                            context,
                                          ) *
                                          15 /
                                          17,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                    if (sheet && category?.readRestricted == true) ...[
                      const SizedBox(width: 6),
                      DIcon(
                        DIcons.lock,
                        size: 13,
                        color: DTokens.of(context).mutedForeground,
                        semanticLabel: context.l10n.privateCategory,
                      ),
                    ],
                    if (category != null &&
                        widget.hasChildren?.call(category) == true) ...[
                      const SizedBox(width: 6),
                      const DBreadcrumbSeparator(),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
      if (status != null && phoneBrowse)
        Flexible(
          child: DScrollArea(
            padding: const EdgeInsets.fromLTRB(15, 16.5, 15, 10.5),
            child: DComboboxStatus(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 16.5,
                    height: 1.5,
                    color: DTokens.of(context).mutedForeground,
                  ),
                ),
              ),
            ),
          ),
        )
      else if (status != null)
        DComboboxStatus(
          child: Padding(padding: const EdgeInsets.all(8), child: Text(status)),
        ),
    ];
    return DCombobox<int>.controlled(
      controller: _combobox,
      open: standaloneBrowse ? _open : null,
      closeOnSelect: !standaloneBrowse,
      value: selected?.id ?? (_canClear ? 0 : null),
      enabled: widget.onSelected != null,
      query: _query,
      filterLocally: false,
      onQueryChanged: _queryChanged,
      onOpenChanged: _openChanged,
      onHighlightChanged: (value, _) => _highlighted = value,
      options: [
        if (keepParent != null)
          DComboboxOption(
            value: keepParent.id,
            label: context.l10n.noSubcategory,
            itemKey: ValueKey(('$prefix-option', keepParent.id)),
          ),
        if (_canClear)
          DComboboxOption(
            value: 0,
            label:
                widget.clearSelectionLabel ??
                context.l10n.allTopiccategoryselector(noun),
            itemKey: ValueKey(('$prefix-option', 0)),
          ),
        for (final category in matches)
          DComboboxOption(
            value: category.id,
            label: [_label(category), ?searchPaths[category.id]].join(' '),
            itemKey: ValueKey(('$prefix-option', category.id)),
          ),
      ],
      onChanged: (id, _) => select(id),
      anchor: widget.inline
          ? const SizedBox.shrink()
          : DComboboxTrigger<int>(
              builder:
                  widget.triggerBuilder ??
                  (context, trigger) => TopicTaxonomyButton(
                    buttonKey: widget.valueKey,
                    size: widget.size,
                    quietSelected: toolbarChip && selected != null,
                    showChevron: !toolbarChip,
                    label: label,
                    categoryColor: selected == null
                        ? null
                        : Color(selected.colorValue),
                    icon: selected == null
                        ? (widget.size == DButtonSize.filter ||
                                  toolbarChip && parent == null)
                              ? const CategorySquare(color: null, size: 10)
                              : null
                        : CategoryIcon(
                            key: ValueKey((
                              '$prefix-selected-icon',
                              selected.id,
                            )),
                            category: selected,
                            siteUrl: widget.siteUrl,
                            size: 14,
                            squareSize: 10,
                          ),
                    semanticLabel: selected == null
                        ? parent == null
                              ? widget.includeAll
                                    ? context.l10n.filterByCategory
                                    : context.l10n.chooseCategory
                              : widget.includeAll
                              ? context.l10n.filterBySubcategoryOf(parent.name)
                              : context.l10n.chooseSubcategoryOf(parent.name)
                        : context.l10n.messageTopiccategoryselector(
                            (parent == null).toString(),
                            (parent == null) ? context.l10n.category : '',
                            label,
                            !(parent == null)
                                ? context.l10n.subcategoryTopiccategoryselector
                                : '',
                          ),
                    onPressed: widget.onSelected == null
                        ? null
                        : trigger.toggle,
                    focusNode: trigger.focusNode,
                    expanded: trigger.open,
                    maximumWidth: parent == null ? 260 : 230,
                  ),
            ),
      content: widget.inline
          ? DComboboxContent.inline(key: contentKey, children: children)
          : widget.expandedSheetOnMobile
          ? DComboboxContent.expandedSheet(
              key: contentKey,
              semanticLabel: sheetTitle,
              width: 320,
              children: children,
            )
          : DComboboxContent(
              key: contentKey,
              semanticLabel: sheetTitle,
              width: 320,
              fullScreenOnMobile: true,
              children: children,
            ),
    );
  }
}
