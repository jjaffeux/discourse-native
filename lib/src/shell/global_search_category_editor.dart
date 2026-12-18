part of 'global_search_panel.dart';

class _GlobalSearchCategoryEditor extends StatefulWidget {
  const _GlobalSearchCategoryEditor({
    super.key,
    required this.controller,
    required this.onApply,
    required this.onCancel,
    this.initial,
    this.onBack,
  });

  final GlobalSearchController controller;
  final GlobalSearchCondition? initial;
  final ValueChanged<GlobalSearchCondition> onApply;
  final VoidCallback onCancel;
  final VoidCallback? onBack;

  @override
  State<_GlobalSearchCategoryEditor> createState() =>
      _GlobalSearchCategoryEditorState();
}

class _GlobalSearchCategoryEditorState
    extends State<_GlobalSearchCategoryEditor> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late final _selected = <String>{...?widget.initial?.value};
  late bool _includeChildren = widget.initial?.operator != 'exactCategory';
  final _known = <String, GlobalSearchFilterChoice>{};
  List<GlobalSearchFilterChoice> _choices = const [];
  int _generation = 0, _page = 0;
  int? _total;
  bool _loading = false, _hasMore = false;
  String? _loadError, _validationError;

  @override
  void initState() {
    super.initState();
    for (final id in _selected) {
      final choice = widget.controller.choice('category', id);
      if (choice != null) _known[id] = choice;
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _generation++;
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false, bool debounce = false}) async {
    if (append && (_loading || !_hasMore)) return;
    final generation = ++_generation;
    final term = _query.text;
    final page = append ? _page + 1 : 1;
    setState(() {
      _loading = true;
      _loadError = null;
      if (!append) {
        _choices = widget.controller.cachedCategoryChoices(term);
        for (final choice in _choices) {
          _known[choice.value] = choice;
        }
        _total = null;
        _hasMore = false;
        _page = 0;
      }
    });
    if (!append && _scroll.hasClients) _scroll.jumpTo(0);
    try {
      if (debounce) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      if (!mounted || generation != _generation) return;
      final result = await widget.controller.lookupCategoryChoices(
        term,
        page: page,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final values = {
          if (append)
            for (final choice in _choices) choice.value: choice,
        };
        final previousCount = values.length;
        for (final choice in result.choices) {
          values[choice.value] = choice;
          _known[choice.value] = choice;
        }
        _choices = values.values.toList();
        _hasMore = result.hasMore;
        if (append && result.hasMore && values.length == previousCount) {
          _loadError = appL10n.moreCategoriesCouldnTLoad;
        }
        _total = result.total;
        if (_loadError == null) _page = page;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _loadError = GlobalSearchApi.failureMessage(
          error,
          fallback: appL10n.categoriesCouldnTLoad,
        );
      });
    }
  }

  void _toggle(String value) => setState(() {
    _validationError = null;
    if (!_selected.remove(value)) _selected.add(value);
  });

  String _label(String value) =>
      _known[value]?.label ??
      _searchChoiceLabel(
        context,
        widget.controller,
        globalSearchFilter('category')!,
        value,
      );

  void _apply() {
    final condition = GlobalSearchCondition(
      filterId: 'category',
      operator: _includeChildren ? 'any' : 'exactCategory',
      value: _selected.toList(),
    );
    final error = validateGlobalSearchCondition(
      condition,
      widget.controller.capabilities,
    );
    if (error != null) {
      setState(() => _validationError = error);
      return;
    }
    try {
      widget.controller.rememberCategorySelection([
        for (final value in _selected) ?_known[value],
      ]);
      widget.onApply(condition);
    } on FormatException catch (error) {
      setState(() => _validationError = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final muted = TextStyle(
      fontSize: DiscourseTypography.xs,
      color: tokens.mutedForeground,
    );
    final count = _loadError != null && _choices.isEmpty
        ? context.l10n.categoriesUnavailable
        : _loading || _loadError != null
        ? context.l10n.loaded(countLabel(_choices.length, CountNoun.category))
        : _hasMore
        ? _total == null
              ? context.l10n.loaded(
                  countLabel(_choices.length, CountNoun.category),
                )
              : context.l10n.ofCategories(
                  _choices.length.toString(),
                  _total.toString(),
                )
        : _query.text.trim().isEmpty
        ? context.l10n.allCategories(_choices.length.toString())
        : context.l10n.found(countLabel(_choices.length, CountNoun.category));
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (widget.onBack != null) ...[
                  DButton.iconOnly(
                    icon: const DIcon(DIcons.chevronLeft),
                    tooltip: context.l10n.backToFilters,
                    variant: DButtonVariant.ghost,
                    onPressed: widget.onBack,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: DLabel(child: Text(context.l10n.filterByCategory)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DInputGroup(
              variant: DInputGroupVariant.quiet,
              size: DControlSize.filter,
              children: [
                DInput(
                  key: const ValueKey('global-search-filter-value'),
                  controller: _query,
                  focusNode: _focus,
                  autofocus: true,
                  semanticLabel: context.l10n.searchAllCategories,
                  hintText: context
                      .l10n
                      .searchAllCategoriesGlobalsearchcategoryeditor,
                  onChanged: (_) => unawaited(_load(debounce: true)),
                ),
                const DInputGroupAddon(child: DIcon(DIcons.magnifyingGlass)),
                if (_query.text.isNotEmpty)
                  DInputGroupAddon(
                    alignment: DInputGroupAddonAlignment.inlineEnd,
                    child: DInputGroupButton.icon(
                      icon: const DIcon(DIcons.xmark),
                      tooltip: context.l10n.clearCategorySearch,
                      onPressed: () {
                        _query.clear();
                        unawaited(_load());
                        _focus.requestFocus();
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_loading || _choices.isNotEmpty)
              Semantics(liveRegion: true, child: Text(count, style: muted))
            else
              const SizedBox(height: 12),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: DScrollBar(
                key: const ValueKey('global-search-category-list'),
                controller: _scroll,
                child: CustomScrollView(
                  controller: _scroll,
                  primary: false,
                  shrinkWrap: true,
                  slivers: [
                    SliverList.builder(
                      itemCount: _choices.length,
                      itemBuilder: (context, index) {
                        final choice = _choices[index];
                        return DCheckbox(
                          key: ValueKey(
                            'global-search-category-${choice.value}',
                          ),
                          value: _selected.contains(choice.value),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                          onChanged: (_) => _toggle(choice.value),
                          title: Row(
                            children: [
                              if (choice.category case final category?) ...[
                                CategoryIcon(
                                  category: category,
                                  size: 12,
                                  siteUrl: widget.controller.siteUrl,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  choice.category?.name ?? choice.label,
                                ),
                              ),
                            ],
                          ),
                          subtitle: choice.parentLabel == null
                              ? null
                              : Text(choice.parentLabel!),
                        );
                      },
                    ),
                    SliverList.list(
                      children: [
                        if (_loading)
                          DSkeletonRegion(
                            semanticsLabel: context.l10n.loadingCategories,
                            color: skeletonFill(
                              context,
                              on: SkeletonSurface.floating,
                            ),
                            child: Column(
                              children: [
                                for (
                                  var index = 0;
                                  index < (_choices.isEmpty ? 5 : 1);
                                  index++
                                )
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Row(
                                      spacing: 8,
                                      children: [
                                        DSkeleton(width: 16, height: 16),
                                        Expanded(child: DSkeleton(height: 16)),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (_loadError != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              children: [
                                Semantics(
                                  liveRegion: true,
                                  child: Text(_loadError!, style: muted),
                                ),
                                const SizedBox(height: 8),
                                DButton(
                                  label: Text(context.l10n.tryAgain),
                                  variant: DButtonVariant.outline,
                                  onPressed: () =>
                                      unawaited(_load(append: _page > 0)),
                                ),
                              ],
                            ),
                          ),
                        if (!_loading &&
                            !_hasMore &&
                            _loadError == null &&
                            _choices.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Column(
                              children: [
                                Text(
                                  _query.text.trim().isEmpty
                                      ? context.l10n.noCategoriesAvailable
                                      : context.l10n.noMatchingCategories,
                                  style: muted,
                                ),
                                if (_query.text.trim().isNotEmpty)
                                  DButton(
                                    label: Text(context.l10n.showAllCategories),
                                    variant: DButtonVariant.ghost,
                                    onPressed: () {
                                      _query.clear();
                                      unawaited(_load());
                                      _focus.requestFocus();
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ScrollPageTrigger(
                          enabled: _hasMore && !_loading && _loadError == null,
                          onLoad: () => unawaited(_load(append: true)),
                          child: const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const DSeparator(),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      context.l10n.selectedGlobalsearchcategoryeditor(
                        _selected.length.toString(),
                      ),
                      style: muted,
                    ),
                  ),
                ),
                if (_selected.isNotEmpty)
                  DButton(
                    key: const ValueKey('global-search-category-clear'),
                    label: Text(context.l10n.clear),
                    variant: DButtonVariant.ghost,
                    onPressed: () => setState(() {
                      _selected.clear();
                      _validationError = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (_selected.isEmpty)
              Text(context.l10n.chooseOneOrMoreCategories, style: muted),
            if (_selected.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 100),
                child: DScrollArea(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final value in _selected)
                        DBadge.action(
                          variant: DBadgeVariant.secondary,
                          semanticLabel: context.l10n
                              .removeGlobalsearchcategoryeditor(_label(value)),
                          leading: switch (_known[value]?.category) {
                            final category? => CategoryIcon(
                              category: category,
                              size: 12,
                              siteUrl: widget.controller.siteUrl,
                            ),
                            null => null,
                          },
                          trailing: const DIcon(DIcons.xmark, size: 10),
                          onPressed: () {
                            _toggle(value);
                            _focus.requestFocus();
                          },
                          child: Text(_label(value)),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            const DSeparator(),
            const SizedBox(height: 12),
            DSwitchTile(
              value: _includeChildren,
              onChanged: (value) => setState(() => _includeChildren = value),
              title: Text(
                context.l10n.includeSubcategoriesGlobalsearchcategoryeditor,
              ),
            ),
            const SizedBox(height: 12),
            const DSeparator(),
            if (_validationError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _validationError!,
                    style: muted.copyWith(color: tokens.destructive),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              runSpacing: 4,
              children: [
                DButton(
                  label: Text(context.l10n.cancel),
                  variant: DButtonVariant.ghost,
                  onPressed: widget.onCancel,
                ),
                DButton(
                  key: const ValueKey('global-search-filter-apply'),
                  label: Text(context.l10n.apply),
                  size: DButtonSize.small,
                  onPressed: _selected.isEmpty ? null : _apply,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
