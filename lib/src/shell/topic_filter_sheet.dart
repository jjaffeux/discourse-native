part of 'topic_filter_input.dart';

/// The list sheet keeps its editor and results in one Native command surface.
/// Its vocabulary and comparison operators still come from the forum.
extension _TopicFilterSheet on _TopicFilterInputState {
  int _categoryCount(TopicCategory category, {bool exact = false}) {
    if (exact) return category.topicCount;
    final visited = <int>{};
    int count(TopicCategory item) {
      if (!visited.add(item.id)) return 0;
      return item.topicCount +
          widget.categories
              .where((child) => child.parentCategoryId == item.id)
              .fold<int>(0, (total, child) => total + count(child));
    }

    return count(category);
  }

  bool get _canFinishTags =>
      _sheetTags.isNotEmpty ||
      _tokens.any(_isTagScopeToken) ||
      splitTopicFilterQuery(widget.initialQuery).any(_isTagScopeToken);
  List<({List<int> indices, List<String> tokens, String? label})>
  _displayTokens() {
    final result =
        <({List<int> indices, List<String> tokens, String? label})>[];
    final consumed = <int>{};
    final fields = topicFilterMenuFields(filter.engine.options);
    for (var i = 0; i < _tokens.length; i++) {
      if (consumed.contains(i)) continue;
      final raw = _tokens[i];
      final key = topicFilterClauseKey(
        raw,
      )?.replaceFirst(RegExp(r'^[-=]+'), '');
      final field = fields
          .where(
            (f) =>
                f.keys.contains(key) &&
                (key != 'in:' || f.options.any((o) => o.name == raw)),
          )
          .firstOrNull;
      var value = _topicFilterTokenLabel(raw, widget.categories);
      value = value.contains(':')
          ? value.substring(value.indexOf(':') + 1).trim()
          : value;
      final indices = [i];
      final tokens = [raw];
      if (widget.embedded && field != null) {
        final n = int.tryParse(raw.substring(raw.indexOf(':') + 1));
        if (field.number && n != null && n >= 0) {
          final number = field.id == 'replies' ? (n - 1).clamp(0, n) : n;
          value =
              '${key!.endsWith('-max:') ? _sentenceCaseTopicFilterValue(appL10n.atMost) : _sentenceCaseTopicFilterValue(appL10n.atLeast)} $number';
          final counterpart =
              '${key.replaceFirst(key.endsWith('-max:') ? '-max:' : '-min:', key.endsWith('-max:') ? '-min:' : '-max:')}$n';
          final pair = _tokens.indexOf(counterpart);
          if (pair >= 0 && pair != i && !consumed.contains(pair)) {
            indices.add(pair);
            tokens.add(_tokens[pair]);
            value = '${appL10n.filterExactly} $number';
          }
        } else if (field.id == 'tags' && RegExp(r'^-?tags?:').hasMatch(raw)) {
          final all = raw.contains('+');
          final negative = raw.startsWith('-');
          value = value.replaceAll(RegExp('[,+]'), ', ');
          if (all || negative || value.contains(', ')) {
            value =
                '${negative ? (all ? appL10n.filterNotAll : appL10n.none) : (all ? appL10n.filterAll : appL10n.filterAny)} $value';
          }
        } else if (field.date) {
          value =
              '${key!.contains('-before:') ? appL10n.filterBefore : appL10n.filterAfter} $value';
        }
      }
      consumed.addAll(indices);
      result.add((
        indices: indices,
        tokens: tokens,
        label: widget.embedded && field != null
            ? '${field.label}: $value'
            : null,
      ));
    }
    return result;
  }

  void _editDisplayToken(
    ({List<int> indices, List<String> tokens, String? label}) group,
  ) {
    if (!widget.embedded || group.indices.length == 1) {
      _editToken(group.indices.first);
      return;
    }
    _changeSheet(
      () => _tokens = [
        for (var i = 0; i < _tokens.length; i++)
          if (!group.indices.contains(i)) _tokens[i],
      ],
    );
    final key = topicFilterClauseKey(group.tokens.first)!;
    _activeMenuField = topicFilterMenuFields(
      widget.options,
    ).where((f) => f.keys.contains(key)).firstOrNull?.id;
    _setTokenDraft(key);
    filter.updateEngine(_engine(_shell!));
    widget.onScopeChanged?.call(_tokens.join(' '));
    _focus.requestFocus();
    unawaited(filter.openSuggestions());
  }

  Future<bool> _sheetAction(String? value) async {
    if (value == '@apply' || value == '@clear') {
      await widget.onSubmitted(value == '@clear' ? '' : _composeTokenQuery());
      return true;
    }
    if (value == '@done-tags') {
      if (!_canFinishTags) return true;
      if (widget.onlyKey == 'tag') {
        await widget.onSubmitted(_tokens.join(' '));
      } else {
        _setTokenDraft('');
        _focus.requestFocus();
        unawaited(filter.openSuggestions());
      }
      return true;
    }
    return value == '@tag-mode';
  }

  String _commandValue(TopicFilterSuggestion item) =>
      item.menuField == null ? item.name : '${item.menuField}|${item.name}';
  bool get _isTagStage => RegExp(r'^-?tags?:').hasMatch(filter.text.text);

  List<String> get _sheetTags {
    final token = _tokens
        .where((value) => RegExp(r'^-?tags?:').hasMatch(value))
        .lastOrNull;
    if (token == null) return [];
    return _unquoteTopicFilterValue(
      token.substring(token.indexOf(':') + 1),
    ).split(RegExp('[,+]'));
  }

  void _setSheetTags(List<String> tags) {
    _changeSheet(() {
      _tokens = [
        for (final token in _tokens)
          if (!_isTagScopeToken(token)) token,
        if (tags.isNotEmpty)
          '${_tagMode == 'none' || _tagMode == 'notAll' ? '-' : ''}tag:${topicFilterScopeValue(tags.join(_tagMode == 'all' || _tagMode == 'notAll' ? '+' : ','))}',
      ];
    });
    widget.onScopeChanged?.call(_tokens.join(' '));
  }

  Future<void> _toggleSheetTag(String tag) async {
    final tags = _sheetTags;
    if (!tags.remove(tag)) tags.add(tag);
    _setSheetTags(tags);
    _setTokenDraft('tag:');
    if (!_phoneTagPicker) _focus.requestFocus();
    await filter.openSuggestions();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selected = filter.suggestions
          .where(
            (item) =>
                item.term != null &&
                _unquoteTopicFilterValue(item.term!) == tag,
          )
          .firstOrNull;
      if (selected != null && widget.returnToSearch == null) {
        _sheetCommand.highlight(_commandValue(selected));
      }
    });
  }

  void _stepBackScope() {
    if (widget.onlyKey == 'tag') {
      final tags = _sheetTags;
      _setSheetTags(tags.isEmpty ? [] : (tags..removeLast()));
      return;
    }
    final index = _tokens.lastIndexWhere(
      (token) => RegExp(r'^=?category:').hasMatch(token),
    );
    if (index < 0) return;
    final token = _tokens[index];
    final id = parseTopicFilterScope(
      token.replaceFirst(RegExp(r'^='), ''),
      widget.categories,
    ).categoryId;
    final category = widget.categories
        .where((item) => item.id == id)
        .firstOrNull;
    _changeSheet(() {
      final next = _tokens.toList();
      if (token.startsWith('=')) {
        next[index] = token.substring(1);
      } else if (category?.parentCategoryId case final parent?) {
        next[index] = 'category:$parent';
      } else {
        next.removeAt(index);
      }
      _tokens = next;
    });
    widget.onScopeChanged?.call(_tokens.join(' '));
  }

  String _sheetGroup(TopicFilterSuggestion item) {
    if (item.menuGroup != null) return item.menuGroup!;
    final name = item.name.replaceAll(RegExp(r'^[-=]+'), '');
    final type = widget.options
        .where((option) => name.startsWith(option.name))
        .firstOrNull
        ?.type;
    if (type == 'date' || type == 'number') return appL10n.datesCounts;
    if (const {'username', 'username_group_list', 'group'}.contains(type)) {
      return appL10n.people;
    }
    if (name.startsWith('category:') ||
        name.startsWith('tag:') ||
        name.startsWith('topic:')) {
      return appL10n.where;
    }
    return appL10n.content;
  }

  bool _isPickedTag(TopicFilterSuggestion suggestion, List<String> tags) =>
      suggestion.term != null &&
      RegExp(r'^tags?:').hasMatch(suggestion.name) &&
      tags.contains(_unquoteTopicFilterValue(suggestion.term!));

  Future<void> _submitPhoneScopeSearch() async {
    // Done closes a category sheet as it is; only tags are picked by it.
    if (widget.onlyKey != 'tag' || _scopeSearchText.text.trim().isEmpty) {
      widget.onDismiss?.call();
      return;
    }
    final controller = filter;
    final fresh = await controller.ensureFreshSuggestions();
    if (!mounted ||
        !identical(_filter, controller) ||
        !fresh ||
        !_focus.hasFocus ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final tags = _sheetTags;
    final match = controller.suggestions
        .where((suggestion) => !_isPickedTag(suggestion, tags))
        .firstOrNull;
    if (match != null) await _acceptSuggestion(match);
  }

  Widget _phoneScopeSearchField(BuildContext context) => DReferenceTextScale(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11),
      child: DInputGroup(
        size: DControlSize.floating,
        variant: DInputGroupVariant.quiet,
        children: [
          DInput(
            key: widget.inputKey,
            controller: _scopeSearchText,
            focusNode: _focus,
            hintText: widget.hintText,
            semanticLabel: context.l10n.topicFilterQuery,
            autofocus: widget.focusOnOpen,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onEmptyBackspace: _stepBackScope,
            onChanged: (text) {
              _setTokenDraft('${widget.onlyKey}:$text');
              filter.inputChanged(filter.text.text);
            },
            onEditingComplete: _focus.requestFocus,
            onSubmitted: (_) => unawaited(_submitPhoneScopeSearch()),
          ),
          DInputGroupAddon(
            child: DIcon(
              DIcons.magnifyingGlass,
              size: 16,
              color: DTokens.of(context).mutedForeground,
            ),
          ),
        ],
      ),
    ),
  );

  void _publishScope(List<String> next) {
    _changeSheet(() => _tokens = next);
    widget.onScopeChanged?.call(next.join(' '));
  }

  int? get _pickedCategoryId => parseTopicFilterScope(
    _tokens.join(' ').replaceAll('=category:', 'category:'),
    widget.categories,
  ).categoryId;

  void _pickPhoneCategory(TopicFilterSuggestion item) {
    final category = item.category!;
    final remove = category.id == _pickedCategoryId;
    final drill = !remove && item.hasChildren && _scopeSearchText.text.isEmpty;
    _publishScope([if (!remove) 'category:${category.id}']);
    _setTokenDraft('category:');
    if (drill) {
      _browseCategory(category);
    } else if (!remove && !widget.combined) {
      widget.onDismiss?.call();
    } else {
      unawaited(filter.openSuggestions());
    }
  }

  Widget _matchMenu({
    required String title,
    required String current,
    required List<(String, String, String)> choices,
    required ValueChanged<String> onPick,
  }) {
    final label = choices
        .firstWhere(
          (choice) => choice.$1 == current,
          orElse: () => choices.first,
        )
        .$2;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DDropdownMenu(
        sheetOnMobile: true,
        mobileSheetVariant: DSheetVariant.adaptiveMenu,
        content: DDropdownMenuContent(
          semanticLabel: title,
          highlightInitialFocus: false,
          children: [
            for (final (value, name, hint) in choices)
              DDropdownMenuItem(
                key: ValueKey(('scope-mode', value)),
                description: hint,
                trailing: value == current ? const DIcon(DIcons.check) : null,
                onPressed: () => onPick(value),
                child: Text(name),
              ),
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, trigger) => DButton(
            key: const ValueKey('scope-mode'),
            variant: DButtonVariant.ghost,
            size: DButtonSize.regular,
            foregroundColor: DTokens.of(context).mutedForeground,
            icon: const DIcon(DIcons.chevronDown),
            iconPosition: DButtonIconPosition.end,
            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            semanticLabel: '$title, $label',
            focusNode: trigger.focusNode,
            hasPopup: true,
            expanded: trigger.open,
            onPressed: trigger.toggle,
          ),
        ),
      ),
    );
  }

  Widget _tagHeading(BuildContext context) {
    final l = context.l10n;
    final special = _tokens
        .where((token) => token == 'in:tagged' || token == 'in:untagged')
        .firstOrNull;
    return _matchMenu(
      title: l.searchFilterMatch,
      current: special ?? _tagMode,
      choices: [
        ('any', l.filterAnyOfThese, l.filterAnyHint),
        ('all', l.filterAllOfThese, l.filterAllHint),
        ('none', l.filterNoneOfThese, l.filterNoneHint),
        ('notAll', l.filterNotAllTogether, l.filterNotAllHint),
        if (widget.options.any((o) => o.name == 'in:tagged'))
          ('in:tagged', l.filterTagged, l.filterTaggedHint),
        if (widget.options.any((o) => o.name == 'in:untagged'))
          ('in:untagged', l.filterUntagged, l.filterUntaggedHint),
      ],
      onPick: (mode) {
        if (mode.startsWith('in:')) {
          _publishScope([mode]);
        } else {
          _changeSheet(() => _tagMode = mode);
          if (special != null || _sheetTags.isNotEmpty) {
            _setSheetTags(_sheetTags);
          }
        }
      },
    );
  }

  Widget _categoryHeading(BuildContext context, TopicCategory parent) {
    final l = context.l10n;
    return _matchMenu(
      title: l.subcategories,
      current: _tokens.any((t) => t.startsWith('=category:')) ? 'only' : 'with',
      choices: [
        ('with', l.filterWithChildren, l.filterWithChildrenHint(parent.name)),
        ('only', l.filterOnlyHere(parent.name), l.filterOnlyHereHint),
      ],
      onPick: (mode) =>
          _publishScope(["${mode == 'only' ? '=' : ''}category:${parent.id}"]),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final taxonomyScope = const {'tag', 'category'}.contains(widget.onlyKey);
    final searchPicker = widget.returnToSearch != null;
    final phoneScopePicker = _phoneScopePicker;
    final phoneTags = _phoneTagPicker;
    final loadingTags =
        phoneTags &&
        _scopeSearchText.text.isEmpty &&
        (widget.optionsLoading || !filter.hasReceivedSuggestions);
    final tagsInFooter = searchPicker && _isTagStage;
    final tagRows = phoneTags || tagsInFooter;
    final selectedTags = tagRows ? _sheetTags : const <String>[];
    final clauseKey = topicFilterClauseKey(filter.text.text);
    // A phone's sheet lays its rows out at the mockup's sheet sizes, which are
    // the menu's own sizes enlarged as its text is, from 13 to 17.
    final phoneSheet = DPhoneSheet.contains(context);
    double sized(double size) => phoneSheet ? size * 17 / 13 : size;
    // Browsing categories a level at a time, every row keeps the column of
    // the way into what is under it, so their counts line up.
    final browsingCategories = RegExp(
      r'^=?category:$',
    ).hasMatch(filter.text.text);
    final option = widget.options
        .where((option) => option.name == clauseKey)
        .firstOrNull;
    final phoneCategories = phoneScopePicker && !phoneTags;
    final pickedId = phoneCategories ? _pickedCategoryId : null;
    final parent = phoneCategories && browsingCategories
        ? widget.categories.where((c) => c.id == _categoryParentId).firstOrNull
        : null;
    final heading = phoneTags
        ? _tagHeading(context)
        : parent != null && parent.id == pickedId
        ? _categoryHeading(context, parent)
        : null;
    final selectedGroup = phoneTags
        ? _tokens
              .where((t) => RegExp(r'^-?tag[-_]group:').hasMatch(t))
              .firstOrNull
        : null;
    final groups = <String, List<TopicFilterSuggestion>>{};
    TopicFilterSuggestion? pickedCategory;
    final suggestions = loadingTags
        ? const <TopicFilterSuggestion>[]
        : filter.suggestions;
    for (final suggestion in suggestions) {
      if (phoneCategories &&
          (suggestion.categoryUp || suggestion.name.startsWith('=category:'))) {
        continue;
      }
      if (pickedId != null && suggestion.category?.id == pickedId) {
        pickedCategory ??= suggestion;
        continue;
      }
      if (phoneTags &&
          (suggestion.name.startsWith('in:') ||
              suggestion.name == selectedGroup)) {
        continue;
      }
      if (tagRows && _isPickedTag(suggestion, selectedTags)) {
        continue;
      }
      (groups[suggestion.menuGroup ??
                  (clauseKey == null ? _sheetGroup(suggestion) : '')] ??=
              [])
          .add(suggestion);
    }
    // The chosen category can be outside the level the sheet is browsing.
    if (pickedCategory == null && pickedId != null && browsingCategories) {
      final category = widget.categories
          .where((c) => c.id == pickedId)
          .firstOrNull;
      if (category != null) {
        pickedCategory = TopicFilterSuggestion(
          name: 'category:$pickedId',
          category: category,
        );
      }
    }
    // Every row's mark sits in a slot of one width, whatever the mark, so the
    // names line up from row to row.
    Widget slot(Widget mark) => SizedBox(
      width: sized(14),
      child: Align(heightFactor: 1, child: mark),
    );
    Widget row(TopicFilterSuggestion suggestion) => Row(
      children: [
        if (_isTagStage &&
            RegExp(r'^tags?:').hasMatch(suggestion.name) &&
            suggestion.term != null)
          tagRows || _sheetTags.isEmpty
              ? slot(DIcon(DIcons.hashtag, size: sized(14)))
              : IgnorePointer(
                  child: ExcludeSemantics(
                    child: DCheckbox(
                      size: DCheckboxSize.compact,
                      value: _sheetTags.contains(
                        _unquoteTopicFilterValue(suggestion.term!),
                      ),
                      readOnly: true,
                      onChanged: (_) {},
                    ),
                  ),
                )
        else if (suggestion.menuIcon case final icon?)
          slot(
            DIcon(
              DIcons.byName[icon] ?? DNativeIcons.byName[icon] ?? DIcons.filter,
              size: sized(12),
            ),
          )
        else if (suggestion.categoryUp)
          slot(
            DIcon(
              Directionality.of(context) == TextDirection.rtl
                  ? DIcons.chevronRight
                  : DIcons.chevronLeft,
              size: sized(12),
            ),
          )
        else if (suggestion.category case final category?)
          slot(
            CategoryIcon(
              category: category,
              size: sized(14),
              squareSize: sized(9),
              siteUrl: widget.siteUrl,
              showLock: false,
            ),
          )
        else if (suggestion.term != null &&
            const {'username', 'username_group_list'}.contains(option?.type))
          DAvatar(
            dimension: sized(20),
            border: false,
            fallback: DAvatarFallback(
              child: Text(suggestion.term!.characters.first.toUpperCase()),
            ),
          )
        else
          _topicFilterSuggestionIcon(suggestion, size: sized(16)),
        SizedBox(width: sized(10)),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text:
                            (suggestion.name.startsWith('=category:')
                                ? suggestion.category?.name
                                : null) ??
                            suggestion.displayName ??
                            suggestion.category?.name ??
                            (suggestion.term != null
                                ? _unquoteTopicFilterValue(suggestion.term!)
                                : _sentenceCaseTopicFilterValue(
                                    suggestion.name
                                        .replaceFirst(RegExp(r'^-'), '− ')
                                        .replaceAll(RegExp(r':$'), '')
                                        .replaceAll(':', ': '),
                                  )),
                        style: suggestion.categoryUp
                            ? TextStyle(
                                color: DTokens.of(context).mutedForeground,
                              )
                            : null,
                      ),
                      if (suggestion.name.startsWith('=category:'))
                        TextSpan(
                          text: context.l10n
                              .filterCategoryOnly(suggestion.category!.name)
                              .substring(suggestion.category!.name.length),
                          style: TextStyle(
                            color: DTokens.of(context).mutedForeground,
                          ),
                        ),
                      if (suggestion.category != null &&
                          !suggestion.categoryUp &&
                          (suggestion.description?.contains(' › ') ?? false))
                        TextSpan(
                          text:
                              '  ${context.l10n.filterCategoryIn(suggestion.description!.split(' › ').reversed.skip(1).toList().reversed.join(' › '))}',
                          style: TextStyle(
                            fontSize: sized(DiscourseTypography.metadata),
                            color: DTokens.of(context).mutedForeground,
                          ),
                        ),
                      if (suggestion.term == null &&
                          suggestion.category == null &&
                          suggestion.description != null)
                        TextSpan(
                          text: '  ${suggestion.description}',
                          style: TextStyle(
                            fontSize: sized(DiscourseTypography.metadata),
                            color: DTokens.of(context).mutedForeground,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Beside the name rather than in the mark's slot, so names
              // line up whether or not they are restricted.
              if (suggestion.category case final category?
                  when category.readRestricted && !suggestion.categoryUp)
                Padding(
                  padding: EdgeInsetsDirectional.only(start: sized(5)),
                  child: DIcon(
                    DIcons.lock,
                    size: sized(10),
                    color: DTokens.of(context).mutedForeground,
                  ),
                ),
            ],
          ),
        ),
        if (suggestion.category case final category?
            when !suggestion.categoryUp) ...[
          SizedBox(width: sized(10)),
          Text(
            '${_categoryCount(category, exact: suggestion.name.startsWith('='))}',
            style: TextStyle(
              fontSize: sized(DiscourseTypography.metadata),
              color: DTokens.of(context).mutedForeground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (phoneCategories &&
              suggestion.hasChildren &&
              category.id != pickedId)
            const DBreadcrumbSeparator()
          else if (!phoneCategories &&
              (suggestion.hasChildren || browsingCategories))
            Padding(
              padding: EdgeInsetsDirectional.only(start: sized(14)),
              // On the row's own edge, as far in from the sheet's as the
              // marks at the row's start are.
              child: Transform.translate(
                offset: Offset(
                  Directionality.of(context) == TextDirection.rtl
                      ? -sized(2)
                      : sized(2),
                  0,
                ),
                child: suggestion.hasChildren
                    ? DButton.iconOnly(
                        key: ValueKey(
                          'topic-filter-category-into-${category.id}',
                        ),
                        icon: DIcon(
                          Directionality.of(context) == TextDirection.rtl
                              ? DIcons.chevronLeft
                              : DIcons.chevronRight,
                          size: sized(10),
                        ),
                        tooltip: context.l10n.subcategoriesOf(category.name),
                        // Filled, so it is plain that it does something
                        // other than the row, which picks the category whole.
                        size: DButtonSize.segment,
                        shape: DButtonShape.pill,
                        variant: DButtonVariant.secondary,
                        backgroundColor: DTokens.of(
                          context,
                        ).foreground.withValues(alpha: .08),
                        interactiveBackgroundColor: DTokens.of(
                          context,
                        ).foreground.withValues(alpha: .12),
                        foregroundColor: DTokens.of(context).mutedForeground,
                        onPressed: () => _browseCategory(category),
                      )
                    : SizedBox(
                        width: DControlStyle.height(
                          DControlSize.segment,
                          context: context,
                        ),
                      ),
              ),
            ),
        ],
      ],
    );
    final tagModes = DToggleGroup<String>(
      wrap: !tagsInFooter,
      scrollable: !tagsInFooter,
      spacing: 4,
      size: tagsInFooter ? DToggleSize.filter : DToggleSize.regular,
      values: [_tagMode],
      allowEmptySelection: false,
      density: DToggleDensity.menuFilter,
      semanticLabel: context.l10n.matchTopicsThat,
      items: [
        for (final (value, label, hint) in [
          ('any', context.l10n.filterAny, context.l10n.filterAnyHint),
          ('all', context.l10n.filterAll, context.l10n.filterAllHint),
          ('none', context.l10n.none, context.l10n.filterNoneHint),
          ('notAll', context.l10n.filterNotAll, context.l10n.filterNotAllHint),
        ])
          DToggleGroupItem(
            value: value,
            tooltip: tagsInFooter ? hint : null,
            child: Text(label),
          ),
      ],
      onChanged: _sheetTags.isEmpty
          ? null
          : (values) {
              _tagMode = values.single;
              _setSheetTags(_sheetTags);
            },
    );
    final command = DCommand<String>(
      key: _sheetCommandKey,
      backgroundColor: Colors.transparent,
      fillsHighlight: !DControlStyle.isTouch(context),
      controller: _sheetCommand,
      query: widget.onlyKey == null
          ? filter.text.text
          : filter.text.text.replaceFirst('${widget.onlyKey}:', ''),
      shouldFilter: false,
      onValueChanged: (value) {
        final index = filter.suggestions.indexWhere(
          (item) => _commandValue(item) == value,
        );
        if (index >= 0) _selectSheetSuggestion(index);
      },
      onQueryChanged: (value) {
        if (widget.onlyKey != null) _setTokenDraft('${widget.onlyKey}:$value');
        filter.inputChanged(filter.text.text);
      },
      onSelected: (value) {
        if (value.startsWith('@')) {
          unawaited(_sheetAction(value));
          return;
        }
        final suggestion = filter.suggestions
            .where((item) => _commandValue(item) == value)
            .firstOrNull;
        if (suggestion != null) unawaited(_acceptSuggestion(suggestion));
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (parent != null)
            TopicCategoryLevelHeader(
              current: parent,
              categories: widget.categories,
              onBack: () => _browseCategory(parent, up: true),
            ),
          RepaintBoundary(
            child: Padding(
              padding: searchPicker || phoneScopePicker
                  ? const EdgeInsets.only(bottom: 6)
                  : const EdgeInsets.fromLTRB(2, 2, 2, 8),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: KeyedSubtree(
                  key: const ValueKey('topic-filter-token-field'),
                  child: phoneScopePicker
                      ? _phoneScopeSearchField(context)
                      : widget.returnToSearch == null
                      ? DCommandInput<String>(
                          density: DCommandInputDensity.menuFilter,
                          tokens: tagsInFooter ? const [] : _buildTokenChips(),
                          autofocus: widget.focusOnOpen,
                          key: widget.inputKey,
                          controller: widget.onlyKey == null
                              ? filter.text
                              : null,
                          onEmptyBackspace: widget.onlyKey == null
                              ? null
                              : _stepBackScope,
                          focusNode: _focus,
                          placeholder: widget.hintText,
                          semanticLabel: context.l10n.topicFilterQuery,
                          textInputAction: taxonomyScope
                              ? TextInputAction.done
                              : TextInputAction.search,
                          onSubmitted: taxonomyScope
                              ? (_) => widget.onDismiss?.call()
                              : null,
                        )
                      : DPhoneSheet.page(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: DInputGroup(
                              size: DControlSize.command,
                              variant: DInputGroupVariant.quiet,
                              children: [
                                DInputGroupAddon(
                                  alignment:
                                      DInputGroupAddonAlignment.inlineStart,
                                  child: DInputGroupButton.icon(
                                    key: const ValueKey(
                                      'search-back-to-results',
                                    ),
                                    icon: const DIcon(
                                      DIcons.chevronLeft,
                                      size: 14,
                                    ),
                                    tooltip: filter.text.text.isEmpty
                                        ? context.l10n.search
                                        : context.l10n.backToFilters,
                                    onPressed: filter.text.text.isEmpty
                                        ? widget.returnToSearch
                                        : _backToFilterFields,
                                  ),
                                ),
                                DInputGroupInput(
                                  key: widget.inputKey,
                                  controller: tagsInFooter
                                      ? _scopeSearchText
                                      : filter.text,
                                  focusNode: _focus,
                                  hintText: tagsInFooter
                                      ? context.l10n.searchTags
                                      : widget.hintText,
                                  semanticLabel: context.l10n.topicFilterQuery,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  textInputAction: TextInputAction.done,
                                  onChanged: (text) {
                                    if (tagsInFooter) {
                                      _setTokenDraft('tag:$text');
                                    }
                                    filter.inputChanged(filter.text.text);
                                  },
                                  onSubmitted: (_) {
                                    if (tagsInFooter &&
                                        _scopeSearchText.text.isEmpty) {
                                      _backToFilterFields();
                                    } else if (filter.text.text.isEmpty) {
                                      widget.returnToSearch!();
                                    } else {
                                      unawaited(_acceptSelectedOrFallback());
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (!searchPicker && !phoneScopePicker) const DSeparator(),
          ?heading,
          if (option?.type == 'date' &&
              (_activeMenuField == null || _menuDateSelected))
            DCalendar(
              onSelectionChanged: (selection, _) {
                if (selection is! DCalendarSingleSelection ||
                    selection.date == null) {
                  return;
                }
                _setTokenDraft('${option!.name}${selection.date!}');
                _commitTokenDraft();
                _focus.requestFocus();
                unawaited(filter.openSuggestions());
              },
            ),
          if (option?.type == 'number')
            DInput(
              key: ValueKey('topic-filter-number-${option!.name}'),
              semanticLabel: option.description ?? option.name,
              hintText: '0',
              keyboardType: TextInputType.number,
              onChanged: (value) {
                _setTokenDraft('${option.name}$value');
                filter.inputChanged(filter.text.text);
              },
              onSubmitted: (value) {
                if (int.tryParse(value) == null || int.parse(value) < 0) return;
                if (_activeMenuField != null) {
                  unawaited(_acceptSelectedOrFallback());
                  return;
                }
                _setTokenDraft('${option.name}$value');
                _commitTokenDraft();
                _focus.requestFocus();
                unawaited(filter.openSuggestions());
              },
            ),
          if ((!loadingTags ||
                  selectedTags.isNotEmpty ||
                  selectedGroup != null) &&
              !(option?.type == 'date' &&
                  (_activeMenuField == null || _menuDateSelected)))
            Flexible(
              child: DCommandList<String>(
                lazy: phoneScopePicker && widget.onlyKey == 'category',
                maxHeight:
                    const {
                      TargetPlatform.iOS,
                      TargetPlatform.android,
                      TargetPlatform.fuchsia,
                    }.contains(Theme.of(context).platform)
                    ? MediaQuery.sizeOf(context).height
                    : 360,
                children: [
                  if (widget.returnToSearch == null &&
                      clauseKey == null &&
                      filter.text.text.isEmpty &&
                      (_tokens.isNotEmpty || widget.initialQuery.isNotEmpty))
                    DCommandItem<String>(
                      key: const ValueKey('topic-filter-apply'),
                      value: _tokens.isEmpty ? '@clear' : '@apply',
                      leading: const DIcon(DIcons.filter, size: 14),
                      trailing: const DIcon(DNativeIcons.arrowRight, size: 12),
                      child: Text(
                        _tokens.isEmpty
                            ? context.l10n.clearFilter
                            : context.l10n.filterApplyCount(
                                _displayTokens().length,
                              ),
                      ),
                    ),
                  if (_isTagStage && !tagRows) ...[
                    DCommandItem<String>(
                      key: const ValueKey('topic-filter-done-tags'),
                      value: '@done-tags',
                      enabled: _canFinishTags,
                      leading: const DIcon(DIcons.tag, size: 14),
                      trailing: const DIcon(DIcons.check, size: 12),
                      child: Row(
                        children: [
                          Text(
                            context.l10n.done,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _sheetTags.isEmpty
                                  ? context.l10n.filterNoTagsYet
                                  : _sheetTags.join(', '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: DiscourseTypography.metadata,
                                color: DTokens.of(context).mutedForeground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_isTagStage && !tagRows && _sheetTags.isNotEmpty)
                    DCommandGroup<String>(
                      heading: Text(context.l10n.searchFilterMatch),
                      items: [
                        DCommandItem<String>(
                          value: '@tag-mode',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 5,
                            children: [
                              tagModes,
                              Text(
                                switch (_tagMode) {
                                  'all' => context.l10n.filterAllHint,
                                  'none' => context.l10n.filterNoneHint,
                                  'notAll' => context.l10n.filterNotAllHint,
                                  _ => context.l10n.filterAnyHint,
                                },
                                style: TextStyle(
                                  fontSize: DiscourseTypography.metadata,
                                  color: DTokens.of(context).mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  if (phoneTags && _scopeSearchText.text.isEmpty) ...[
                    for (final tag in selectedTags)
                      DCommandItem<String>(
                        key: ValueKey(('picked-filter-tag', tag)),
                        value: '@picked:$tag',
                        checked: true,
                        onSelected: (_) => _setSheetTags(
                          selectedTags.where((t) => t != tag).toList(),
                        ),
                        child: row(
                          TopicFilterSuggestion(
                            name: 'tag:$tag',
                            term: tag,
                            displayName: tag,
                          ),
                        ),
                      ),
                    if (selectedGroup != null)
                      DCommandItem<String>(
                        value: '@picked-group',
                        checked: true,
                        onSelected: (_) => _publishScope([]),
                        leading: const DIcon(DIcons.tag),
                        child: Text(
                          _unquoteTopicFilterValue(
                            selectedGroup.substring(
                              selectedGroup.indexOf(':') + 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                  if (pickedCategory case final suggestion?)
                    DCommandItem<String>(
                      value: '@picked-category',
                      checked: true,
                      onSelected: (_) => _pickPhoneCategory(suggestion),
                      child: row(suggestion),
                    ),
                  for (final group in groups.entries)
                    DCommandGroup<String>(
                      heading:
                          group.key.isEmpty ||
                              tagsInFooter ||
                              phoneTags && group.key == context.l10n.tags
                          ? null
                          : Text(group.key),
                      items: [
                        for (final suggestion in group.value)
                          DCommandItem<String>(
                            key: ValueKey(
                              'topic-filter-suggestion-${filter.suggestions.indexOf(suggestion)}',
                            ),
                            value: _commandValue(suggestion),
                            checked:
                                _isTagStage &&
                                suggestion.term != null &&
                                _sheetTags.contains(
                                  _unquoteTopicFilterValue(suggestion.term!),
                                ),
                            trailing: _isTagStage
                                ? Text(
                                    int.tryParse(
                                              suggestion.description ?? '',
                                            ) !=
                                            null
                                        ? suggestion.description!
                                        : '',
                                    style: TextStyle(
                                      fontSize: DiscourseTypography.metadata,
                                      color: DTokens.of(
                                        context,
                                      ).mutedForeground,
                                    ),
                                  )
                                : null,
                            child: row(suggestion),
                          ),
                      ],
                    ),
                  if (!loadingTags)
                    DCommandEmpty(child: Text(context.l10n.noResultsFound)),
                ],
              ),
            ),
          if (loadingTags) const Expanded(child: TagSearchSkeleton()),
        ],
      ),
    );
    return DSheetScrollBody(
      fill: searchPicker || phoneScopePicker,
      footer: searchPicker && _tokens.isNotEmpty
          ? DSheetFooter(
              padding: EdgeInsets.zero,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: DScrollArea(
                    axes: DScrollAxes.horizontal,
                    showScrollbar: false,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        ..._buildTokenChips(splitTags: tagsInFooter),
                        if (selectedTags.isNotEmpty) tagModes,
                      ],
                    ),
                  ),
                ),
              ],
            )
          : null,
      child:
          option?.type == 'date' ||
              option?.type == 'number' ||
              !tagRows && MediaQuery.textScalerOf(context).scale(1) > 1.5
          ? DScrollArea(child: command)
          : command,
    );
  }
}
