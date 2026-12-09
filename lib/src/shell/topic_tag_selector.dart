import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../foundation/latest_wins_queued_lookup_controller.dart';
import '../models/topic.dart';
import 'platform.dart';
import 'skeleton_fill.dart';
import 'topic_taxonomy_button.dart';

/// The tag button and searchable dropdown shared by filters and editors.
///
/// Selection is controlled by the caller. Known tags provide filter fallbacks;
/// editors supply category-scoped search and creation/limit capabilities.
/// Closing or removing the selector retires pending searches.
class TopicTagSelector extends StatefulWidget {
  const TopicTagSelector({
    super.key,
    required this.selectedTags,
    required this.search,
    required this.onChanged,
    this.knownTags = const [],
    this.capabilities = const TopicComposerCapabilities(),
    this.multiple = true,
    this.includeAll = false,
    this._placeholder,
    this.semanticLabel,
    this.keyPrefix = 'tag-selector',
    this.size = DButtonSize.regular,
    this.valueKey,
    this.inline = false,
    this.sheetOnMobile = false,
    this.quiet = true,
  });

  final List<TopicTag> selectedTags;
  final Future<TopicTagSearch> Function(String query) search;
  final ValueChanged<List<TopicTag>>? onChanged;
  final List<TopicTag> knownTags;
  final TopicComposerCapabilities capabilities;
  final bool multiple;
  final bool includeAll;
  final String? _placeholder;
  String get placeholder =>
      _placeholder ?? (includeAll ? appL10n.tags : appL10n.tagTopictagselector);
  final String? semanticLabel;
  final String keyPrefix;
  final DButtonSize size;
  final Key? valueKey;
  final bool inline;
  final bool sheetOnMobile;
  final bool quiet;

  @override
  State<TopicTagSelector> createState() => _TopicTagSelectorState();
}

class _TopicTagSelectorState extends State<TopicTagSelector> {
  static const _all = TopicTag(name: '');
  final _combobox = DComboboxController<TopicTag>();
  late final _lookup = LatestWinsQueuedLookupController<String, TopicTagSearch>(
    lookup: _search,
    onResult: _received,
    onError: (_, _) => _received(
      widget.includeAll
          ? TopicTagSearch(tags: _knownMatches(_query))
          : TopicTagSearch(forbiddenMessage: appL10n.couldnTLoadTags),
    ),
  );
  Timer? _debounce;
  String _query = '';
  TopicTagSearch _result = const TopicTagSearch();
  bool _loading = false;

  List<TopicTag> _knownMatches(String term) {
    final query = term.trim().toLowerCase();
    return widget.knownTags
        .where(
          (tag) =>
              tag.name.toLowerCase().contains(query) ||
              (tag.slug?.toLowerCase().contains(query) ?? false),
        )
        .toList(growable: false);
  }

  Future<TopicTagSearch> _search(String query) async {
    final known = _knownMatches(query);
    final result = await widget.search(query.trim());
    if (result.isForbidden || result.explanation != null) return result;
    final byName = <String, TopicTag>{};
    for (final tag
        in widget.includeAll
            ? [...result.results, ...known]
            : [...known, ...result.results]) {
      byName.putIfAbsent(tag.name.toLowerCase(), () => tag);
    }
    final ordered = byName.values.toList();
    if (widget.includeAll) {
      ordered.sort((a, b) {
        final usage = b.count.compareTo(a.count);
        if (usage != 0) return usage;
        final label = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return label != 0 ? label : a.name.compareTo(b.name);
      });
    }
    return TopicTagSearch(
      tags: List.unmodifiable(ordered),
      forbidden: result.forbidden,
      forbiddenMessage: result.forbiddenMessage,
    );
  }

  void _received(TopicTagSearch result) {
    setState(() {
      _result = result;
      _loading = false;
    });
    _highlight();
  }

  void _highlight() {
    final query = _query;
    final result = _result;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _combobox.isOpen &&
          _query == query &&
          identical(_result, result)) {
        _combobox.highlight(
          _newTag ?? _visibleResults.where(_enabled).firstOrNull,
        );
      }
    });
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
    if (!open) return;
    setState(() {
      _query = '';
      _result = const TopicTagSearch();
      _loading = true;
    });
    _highlight();
    _lookup.request('');
  }

  void _queryChanged(String query, DComboboxChangeReason reason) {
    if (reason != DComboboxChangeReason.input) return;
    _debounce?.cancel();
    _lookup.invalidate();
    _combobox.highlight(null);
    setState(() {
      _query = query;
      _result = const TopicTagSearch();
      _loading = true;
    });
    _highlight();
    _debounce = Timer(
      const Duration(milliseconds: 250),
      () => _lookup.request(query),
    );
  }

  bool _sameTag(TopicTag left, TopicTag right) =>
      left.id != null && right.id != null
      ? left.id == right.id
      : left.name.toLowerCase() == right.name.toLowerCase();

  bool _selected(TopicTag tag) =>
      widget.selectedTags.any((selected) => _sameTag(selected, tag));

  bool get _atMaximum {
    final maximum = widget.capabilities.maxTagsPerTopic;
    return maximum != null && widget.selectedTags.length >= maximum;
  }

  bool _enabled(TopicTag tag) =>
      !tag.disabled && (_selected(tag) || !_atMaximum);

  List<TopicTag> get _visibleResults {
    final seen = <String>{};
    return [
      for (final tag in [
        ...widget.selectedTags.where(
          (tag) =>
              tag.name.toLowerCase().contains(_query.trim().toLowerCase()) ||
              (tag.slug?.toLowerCase().contains(_query.trim().toLowerCase()) ??
                  false),
        ),
        if (_loading && widget.includeAll) ..._knownMatches(_query),
        if (!_loading) ..._result.results,
      ])
        if (seen.add(tag.name.toLowerCase())) tag,
    ];
  }

  TopicTag? get _newTag {
    final name = _query.trim();
    if (_loading ||
        _result.isForbidden ||
        _result.explanation != null ||
        _atMaximum ||
        !widget.capabilities.canCreateTagNamed(name) ||
        [
          ...widget.selectedTags,
          ..._result.results,
        ].any((tag) => tag.name.toLowerCase() == name.toLowerCase())) {
      return null;
    }
    return TopicTag(name: name);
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
    final selected = widget.selectedTags;
    final label = selected.length > 1
        ? context.l10n.tagsTopictagselectorValue((selected.length).toString())
        : selected.firstOrNull?.name ?? widget.placeholder;
    final prefix = widget.keyPrefix;
    final newTag = _newTag;
    final toolbarChip =
        widget.size == DButtonSize.toolbar || widget.size == DButtonSize.large;
    final pickerSheet = context.isTouch && !widget.includeAll;
    final visibleResults = _visibleResults
        .where(
          (tag) =>
              !pickerSheet ||
              !_selected(tag) ||
              widget.inline && _query.trim().isEmpty,
        )
        .toList();
    DComboboxOption<TopicTag> tagOption(TopicTag tag) => DComboboxOption(
      value: tag,
      label: tag.name,
      enabled: _enabled(tag),
      itemKey: ValueKey((
        '$prefix-option',
        widget.multiple ? tag.name : tag.slug ?? tag.name,
      )),
    );
    final options = [
      if (widget.includeAll)
        DComboboxOption(
          value: _all,
          label: context.l10n.allTags,
          itemKey: ValueKey('$prefix-all'),
        ),
      for (final tag in visibleResults.where(_selected)) tagOption(tag),
      if (newTag != null)
        DComboboxOption(
          value: newTag,
          label: context.l10n.createNewTag((newTag.name).toString()),
          itemKey: ValueKey('$prefix-create'),
        ),
      for (final tag in visibleResults.where((tag) => !_selected(tag)))
        tagOption(tag),
    ];
    final anchor = widget.inline
        ? const SizedBox.shrink()
        : DComboboxTrigger<TopicTag>(
            builder: (context, trigger) => TopicTaxonomyButton(
              buttonKey: widget.valueKey,
              size: widget.size,
              quiet: widget.quiet,
              quietSelected: selected.isNotEmpty,
              showChevron: !toolbarChip,
              label: label,
              icon: toolbarChip || selected.isEmpty
                  ? const DIcon(DIcons.tag)
                  : null,
              semanticLabel:
                  widget.semanticLabel ??
                  (selected.isEmpty
                      ? widget.placeholder
                      : context.l10n.tagsTopictagselector(
                          (selected.map((tag) => tag.name).join(', '))
                              .toString(),
                        )),
              onPressed: widget.onChanged == null ? null : trigger.toggle,
              focusNode: trigger.focusNode,
              expanded: trigger.open,
              maximumWidth: 210,
            ),
          );
    final input = Padding(
      padding: DInsets.menu,
      child: DComboboxInput<TopicTag>(
        size: context.isTouch ? DControlSize.filter : DControlSize.regular,
        key: ValueKey('$prefix-query'),
        placeholder: context.l10n.searchTags,
        semanticLabel: context.l10n.searchTagsTopictagselector,
        registerAsAnchor: false,
        autofocus: context.isTouch && !widget.inline,
        showTrigger: false,
      ),
    );
    final results = <Widget>[
      DComboboxList<TopicTag>(
        itemBuilder: (context, option) => Row(
          children: [
            if (widget.inline && !identical(option.value, newTag)) ...[
              const DIcon(DIcons.hashtag),
              const SizedBox(width: DSpacing.md),
            ],
            if (identical(option.value, newTag)) ...[
              const DIcon(DIcons.plus, size: 16),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(option.label),
                  if (option.value.disabledReason case final reason?)
                    Text(
                      reason,
                      style: TextStyle(
                        color: DTokens.of(context).mutedForeground,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_loading)
        const DComboboxStatus(child: SizedBox.shrink())
      else if (_result.explanation != null ||
          _visibleResults.isEmpty && newTag == null)
        DComboboxStatus(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _result.explanation ??
                  (_query.trim().isEmpty
                      ? context.l10n.noTagsAreAvailable
                      : context.l10n.noMatchingTags),
            ),
          ),
        ),
    ];
    final sheetChildren = [
      input,
      Expanded(
        child:
            _loading &&
                !(widget.inline && selected.isNotEmpty && _query.isEmpty)
            ? const _TagSearchSkeleton()
            : Column(children: results),
      ),
    ];
    final content = widget.inline
        ? DComboboxContent.inline(
            key: ValueKey('$prefix-popover'),
            children: sheetChildren,
          )
        : pickerSheet
        ? DComboboxContent.adaptiveSheet(
            key: ValueKey('$prefix-popover'),
            semanticLabel: context.l10n.tags,
            width: 280,
            children: sheetChildren,
          )
        : DComboboxContent(
            sheetOnMobile: widget.sheetOnMobile,
            fullScreenOnMobile: true,
            key: ValueKey('$prefix-popover'),
            semanticLabel: context.l10n.tags,
            width: 280,
            children: [input, ...results],
          );
    if (widget.multiple) {
      return DCombobox<TopicTag>.multipleControlled(
        controller: _combobox,
        value: selected.isEmpty && widget.includeAll ? const [_all] : selected,
        closeOnSelect: widget.inline || !context.isTouch,
        options: options,
        itemToStringLabel: (tag) => tag.name,
        enabled: widget.onChanged != null,
        equals: _sameTag,
        query: _query,
        filterLocally: false,
        onQueryChanged: (query, reason) => _queryChanged(
          query,
          pickerSheet &&
                  (reason == DComboboxChangeReason.itemPress ||
                      reason == DComboboxChangeReason.keyboard)
              ? DComboboxChangeReason.input
              : reason,
        ),
        onOpenChanged: _openChanged,
        onValuesChanged: (tags, _) {
          final clear = tags.contains(_all) && selected.isNotEmpty;
          if (_loading && !clear) {
            final changes = [
              ...selected.where(
                (tag) => !tags.any((value) => _sameTag(tag, value)),
              ),
              ...tags.where((tag) => tag != _all && !_selected(tag)),
            ];
            if (changes.any(
              (tag) =>
                  !_enabled(tag) ||
                  !_visibleResults.any((value) => _sameTag(tag, value)),
            )) {
              return;
            }
          }
          widget.onChanged?.call(
            clear ? const [] : tags.where((tag) => tag != _all).toList(),
          );
        },
        anchor: anchor,
        content: content,
      );
    }
    return DCombobox<TopicTag>.controlled(
      controller: _combobox,
      value: selected.firstOrNull ?? (widget.includeAll ? _all : null),
      options: options,
      enabled: widget.onChanged != null,
      equals: _sameTag,
      query: _query,
      filterLocally: false,
      onQueryChanged: _queryChanged,
      onOpenChanged: _openChanged,
      onChanged: (tag, _) {
        if (_loading &&
            tag != null &&
            tag != _all &&
            (!_enabled(tag) ||
                !_visibleResults.any((value) => _sameTag(tag, value)))) {
          return;
        }
        if (tag == _all || tag == null) {
          if (selected.isNotEmpty) widget.onChanged?.call(const []);
        } else if (!_selected(tag)) {
          widget.onChanged?.call([tag]);
        }
      },
      anchor: anchor,
      content: content,
    );
  }
}

class _TagSearchSkeleton extends StatelessWidget {
  const _TagSearchSkeleton();

  @override
  Widget build(BuildContext context) => DSkeletonRegion(
    semanticsLabel: context.l10n.findingTags,
    color: skeletonFill(context, on: SkeletonSurface.floating),
    child: Padding(
      padding: DInsets.menu,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            for (
              var index = 0;
              (index + 1) * DControlStyle.rowHeight <= constraints.maxHeight;
              index++
            )
              SizedBox(
                height: DControlStyle.rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DSpacing.sm),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DSkeleton(
                      width: index.isEven ? 104 : 72,
                      height: 14,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
