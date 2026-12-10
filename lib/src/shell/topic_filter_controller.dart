import 'dart:async';

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/widgets.dart';

import '../models/topic.dart';
import '../models/topic_filter.dart';

part 'topic_filter_menu.dart';

typedef TopicFilterLookup =
    Future<List<TopicFilterLookupValue>> Function(String term);
typedef TopicFilterCategoryLookup =
    Future<List<TopicCategory>> Function(String term);

@immutable
class TopicFilterSuggestion {
  const TopicFilterSuggestion({
    required this.name,
    this.displayName,
    this.description,
    this.term,
    this.isSuggestion = false,
    this.delimiters = const [],
    this.category,
    this.parentCategory,
    this.categoryUp = false,
    this.hasChildren = false,
    this.menuField,
    this.menuGroup,
    this.menuIcon,
    this.replaceKeys = const [],
  });

  final String name;
  final String? displayName;
  final String? description;
  final String? term;
  final bool isSuggestion;
  final List<TopicFilterModifier> delimiters;
  final TopicCategory? category;
  final TopicCategory? parentCategory;
  final bool categoryUp;
  final bool hasChildren;
  final String? menuField;
  final String? menuGroup;
  final String? menuIcon;
  final List<String> replaceKeys;
}

class TopicFilterSuggestions {
  const TopicFilterSuggestions({
    required this.options,
    required this.categories,
    required this.categoryLookup,
    required this.tags,
    required this.tagGroups,
    required this.users,
    required this.groups,
    this.knownTags,
    this.waitForRankedTags = false,
    this.hierarchicalCategories = false,
    this.categoryParentId,
    this.allOptions = false,
    this.menuField,
    this.menuDateSelected = false,
    this.scopedKey,
  });

  static const int maxResults = 20;

  final bool waitForRankedTags;
  final bool hierarchicalCategories;
  final int? categoryParentId;
  final bool allOptions;
  final String? menuField;
  final bool menuDateSelected;
  final String? scopedKey;
  final List<TopicFilterOption> options;
  final List<TopicCategory> categories;
  final TopicFilterCategoryLookup categoryLookup;
  final TopicFilterLookup tags;
  final TopicFilterLookup tagGroups;
  final TopicFilterLookup users;
  final TopicFilterLookup groups;
  final List<TopicFilterLookupValue>? knownTags;

  List<TopicFilterLookupValue> _tagMatches(
    String term,
    Iterable<TopicFilterLookupValue> remote,
  ) {
    final byName = {for (final tag in remote) tag.name.toLowerCase(): tag};
    for (final tag in knownTags ?? const <TopicFilterLookupValue>[]) {
      if (tag.name.toLowerCase().contains(term.toLowerCase())) {
        byName.putIfAbsent(tag.name.toLowerCase(), () => tag);
      }
    }
    return byName.values.toList();
  }

  Future<List<TopicFilterLookupValue>> _tagValues(String term) async =>
      _tagMatches(term, await tags(term));

  _FilterSegment _segment(String text) => scopedKey == null
      ? _FilterInput(text).lastSegment
      : _FilterSegment(
          word: text,
          prefix: '',
          filterName: scopedKey,
          value: text.startsWith('$scopedKey:')
              ? text.substring(scopedKey!.length + 1)
              : '',
          hasColon: true,
        );

  List<TopicFilterSuggestion>? _immediateSuggestions(String text) {
    final segment = _segment(text);
    if (!segment.hasColon || segment.filterName == null) return null;
    final option = _findOption(segment.filterName!);
    if (option?.type == 'category') {
      return _categorySuggestions(segment, option!, const []);
    }
    if (option?.type != 'tag') return null;
    final values = _values(option!, segment);
    final matches = (knownTags ?? const <TopicFilterLookupValue>[]).where(
      (tag) => tag.name.toLowerCase().contains(values.searchTerm.toLowerCase()),
    );
    final field = allOptions
        ? topicFilterMenuFields(options)
              .where(
                (field) =>
                    field.id == menuField &&
                    field.keys.contains('${segment.filterName}:'),
              )
              .firstOrNull
        : null;
    if (field?.id == 'tags') {
      if (waitForRankedTags && segment.value == '') return const [];
      return _tagMenuSuggestions(segment, field!, matches);
    }
    if (knownTags == null) return null;
    return values.lookupValues(
      matches,
      delimiterAware: true,
      quoteWhitespace: true,
    );
  }

  _ValueSuggester _values(TopicFilterOption option, _FilterSegment segment) =>
      _ValueSuggester(
        option: option,
        segment: segment,
        categories: categories,
        tags: _tagValues,
        tagGroups: tagGroups,
        users: users,
        groups: groups,
      );

  Future<List<TopicFilterSuggestion>> suggestions(
    String text, {
    ValueChanged<List<TopicFilterSuggestion>>? onPartialResults,
  }) async {
    final segment = _segment(text);
    if (allOptions) {
      final menu = await _menuSuggestions(
        segment,
        onPartialResults: onPartialResults,
      );
      if (menu != null) return menu;
    }
    if (segment.word.isEmpty) {
      final prioritized = [
        for (final option in options)
          if (allOptions || option.priority == 1) _fromOption(option),
      ]..sort((a, b) => a.name.compareTo(b.name));
      return (allOptions ? prioritized : prioritized.take(maxResults)).toList(
        growable: false,
      );
    }

    if (segment.filterName != null && segment.hasColon) {
      final option = _findOption(segment.filterName!);
      if (option?.type != null) {
        if (option!.type == 'category') {
          final values = _values(option, segment);
          final remote = values.searchTerm.isEmpty
              ? const <TopicCategory>[]
              : await categoryLookup(values.searchTerm.split(':').last);
          return _categorySuggestions(segment, option, remote);
        }
        return _values(option, segment).suggestions();
      }
    }

    return _filterOptions(segment.word, segment.prefix);
  }

  List<TopicFilterSuggestion> _categorySuggestions(
    _FilterSegment segment,
    TopicFilterOption option,
    List<TopicCategory> remote,
  ) {
    final parentIds = hierarchicalCategories
        ? {for (final category in categories) category.parentCategoryId}
        : const <int?>{};
    if (hierarchicalCategories &&
        segment.prefix.isEmpty &&
        (segment.value?.trim().isEmpty ?? true)) {
      final byId = {for (final category in categories) category.id: category};
      final parent = byId[categoryParentId];
      final siblings =
          categories
              .where(
                (category) =>
                    (byId.containsKey(category.parentCategoryId)
                        ? category.parentCategoryId
                        : null) ==
                    parent?.id,
              )
              .toList()
            ..sort((a, b) {
              final position = (a.position ?? 0).compareTo(b.position ?? 0);
              return position != 0
                  ? position
                  : a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });
      return [
        if (parent != null)
          TopicFilterSuggestion(
            name: 'category-up',
            displayName: parent.name,
            category: parent,
            categoryUp: true,
          ),
        if (parent != null && allOptions)
          TopicFilterSuggestion(
            name: '=category:${parent.id}',
            displayName: appL10n.filterCategoryOnly(parent.name),
            category: parent,
            isSuggestion: true,
          ),
        for (final category in siblings)
          TopicFilterSuggestion(
            name: 'category:${category.id}',
            displayName: category.name,
            category: category,
            parentCategory: parent,
            isSuggestion: true,
            hasChildren: parentIds.contains(category.id),
          ),
      ];
    }
    final values = _values(option, segment).categoryMatches(remote);
    if (allOptions && hierarchicalCategories && segment.prefix.isEmpty) {
      return [
        for (final value in values) ...[
          value,
          if (value.category case final category?
              when category.topicCount > 0 && parentIds.contains(category.id))
            TopicFilterSuggestion(
              name: '=${value.name}',
              displayName: appL10n.filterCategoryOnly(category.name),
              description: value.description,
              category: category,
              isSuggestion: true,
            ),
        ],
      ];
    }
    return values;
  }

  TopicFilterOption? _findOption(String name) {
    String normalized(String value) =>
        value.endsWith(':') ? value.substring(0, value.length - 1) : value;
    for (final option in options) {
      if (normalized(option.name) == name ||
          (option.alias != null && normalized(option.alias!) == name)) {
        return option;
      }
    }
    return null;
  }

  List<TopicFilterSuggestion> _filterOptions(String word, String prefix) {
    final search = word.toLowerCase().replaceFirst(prefix, '');
    final found = <TopicFilterSuggestion>[];

    for (final option in options) {
      if (found.length >= maxResults) break;
      final matches =
          option.name.toLowerCase().contains(search) ||
          (option.alias?.toLowerCase().contains(search) ?? false);
      if (!matches || option.name.toLowerCase() == search) continue;

      if (option.prefixes.isEmpty) {
        found.add(
          TopicFilterSuggestion(
            name: '$prefix${option.name}',
            description: option.description,
            isSuggestion: true,
            delimiters: option.delimiters,
          ),
        );
        continue;
      }

      if (prefix.isNotEmpty) {
        final modifier = option.prefixes
            .where((item) => item.name == prefix)
            .firstOrNull;
        if (modifier != null) {
          found.add(
            TopicFilterSuggestion(
              name: '$prefix${option.name}',
              description: modifier.description ?? option.description,
              isSuggestion: true,
              delimiters: option.delimiters,
            ),
          );
        }
      } else {
        found.add(_fromOption(option));
        for (final modifier in option.prefixes) {
          found.add(
            TopicFilterSuggestion(
              name: '${modifier.name}${option.name}',
              description: modifier.description ?? option.description,
              isSuggestion: true,
              delimiters: option.delimiters,
            ),
          );
        }
      }
    }

    found.sort((a, b) {
      final aStarts = a.name.toLowerCase().startsWith(search);
      final bStarts = b.name.toLowerCase().startsWith(search);
      if (aStarts != bStarts) return aStarts ? -1 : 1;
      return a.name.length.compareTo(b.name.length);
    });
    return found.take(maxResults).toList(growable: false);
  }

  static TopicFilterSuggestion _fromOption(TopicFilterOption option) =>
      TopicFilterSuggestion(
        name: option.name,
        description: option.description,
        delimiters: option.delimiters,
      );
}

class TopicFilterController extends ChangeNotifier {
  TopicFilterController({
    required String initialQuery,
    required this.submitQuery,
    required this.engine,
    this.onSuggestionsReady,
    this.debounce = const Duration(milliseconds: 300),
  }) : text = TextEditingController(text: initialQuery);

  final TextEditingController text;
  final Future<void> Function(String query) submitQuery;
  final VoidCallback? onSuggestionsReady;
  final Duration debounce;

  TopicFilterSuggestions engine;
  Timer? _timer;
  int _request = 0;
  int _suggestionSession = 0;
  bool _suggestionRunning = false;
  _QueuedTopicFilterSuggestions? _activeSuggestions;
  _QueuedTopicFilterSuggestions? _queuedSuggestions;
  bool _disposed = false;
  String? _lastSuggestionInput;
  ({String input, int session})? _receivedSuggestionsFor;

  ({String input, int session})? _immediateSuggestionsFor;
  List<TopicFilterSuggestion> _suggestions = const [];
  int _selectedIndex = -1;
  bool _open = false;

  List<TopicFilterSuggestion> get suggestions => _suggestions;
  bool get hasReceivedSuggestions =>
      _receivedSuggestionsFor ==
      (input: text.text, session: _suggestionSession);
  int get selectedIndex => _selectedIndex;
  bool get isOpen => _open && _suggestions.isNotEmpty;
  bool get menuRequested => _open;
  TopicFilterSuggestion? get selected =>
      _selectedIndex >= 0 && _selectedIndex < _suggestions.length
      ? _suggestions[_selectedIndex]
      : null;

  void updateEngine(TopicFilterSuggestions engine) {
    this.engine = engine;
    _suggestionSession++;
    _lastSuggestionInput = null;
    if (_open) unawaited(refreshSuggestions());
  }

  void inputChanged(String value) {
    _suggestionSession++;
    _lastSuggestionInput = null;
    _open = true;
    _publishImmediateSuggestions();
    _selectedIndex = _suggestions.isEmpty ? -1 : 0;
    _timer?.cancel();
    _timer = Timer(debounce, refreshSuggestions);
    notifyListeners();
  }

  Future<void> openSuggestions() async {
    _open = true;
    await ensureFreshSuggestions();
  }

  Future<bool> ensureFreshSuggestions() async {
    if (_disposed) return false;
    final input = text.text;
    final session = _suggestionSession;
    if (_lastSuggestionInput == input || _hasUsableImmediateSuggestions) {
      return true;
    }
    _timer?.cancel();
    _timer = null;
    final refresh = refreshSuggestions();
    final request = _request;
    if (_hasUsableImmediateSuggestions) return true;
    await refresh;
    // A keyboard action waiting on this lookup belongs to the input and menu
    // session that started it, even when the user later returns to that text.
    return !_disposed &&
        input == text.text &&
        session == _suggestionSession &&
        request == _request;
  }

  Future<void> refreshSuggestions() {
    if (_disposed) return Future<void>.value();
    _timer?.cancel();
    _timer = null;
    final input = text.text;
    final request = ++_request;
    if (_publishImmediateSuggestions()) notifyListeners();
    final queued = _QueuedTopicFilterSuggestions(
      input,
      request,
      _suggestionSession,
      engine,
    );
    if (_suggestionRunning) {
      _queuedSuggestions?.complete();
      _queuedSuggestions = queued;
    } else {
      _startSuggestions(queued);
    }
    return queued.done.future;
  }

  bool get _hasUsableImmediateSuggestions =>
      _immediateSuggestionsFor ==
          (input: text.text, session: _suggestionSession) &&
      _suggestions.isNotEmpty;

  bool _publishImmediateSuggestions() {
    final snapshot = (input: text.text, session: _suggestionSession);
    if (_immediateSuggestionsFor == snapshot) return false;
    final local = engine._immediateSuggestions(text.text);
    final selectedName = _immediateSuggestionsFor?.input == snapshot.input
        ? selected?.name
        : null;
    _immediateSuggestionsFor = local == null ? null : snapshot;
    if (local == null) return false;
    _suggestions = local;
    final retained = local.indexWhere((item) => item.name == selectedName);
    _selectedIndex = retained >= 0
        ? retained
        : local.isEmpty
        ? -1
        : 0;
    return true;
  }

  bool _isCurrent(_QueuedTopicFilterSuggestions queued) =>
      !_disposed &&
      queued.request == _request &&
      queued.session == _suggestionSession &&
      identical(queued.engine, engine) &&
      queued.input == text.text;

  void _startSuggestions(_QueuedTopicFilterSuggestions queued) {
    _suggestionRunning = true;
    _activeSuggestions = queued;
    unawaited(_runSuggestions(queued));
  }

  Future<void> _runSuggestions(_QueuedTopicFilterSuggestions queued) async {
    List<TopicFilterSuggestion> result;
    var failed = false;
    try {
      result = await queued.engine.suggestions(
        queued.input,
        onPartialResults: (values) {
          if (!_isCurrent(queued)) return;
          final selectedName = selected?.name;
          _immediateSuggestionsFor = (
            input: queued.input,
            session: queued.session,
          );
          _receivedSuggestionsFor = _immediateSuggestionsFor;
          _suggestions = values;
          final retained = values.indexWhere(
            (item) => item.name == selectedName,
          );
          _selectedIndex = retained >= 0
              ? retained
              : values.isEmpty
              ? -1
              : 0;
          notifyListeners();
          onSuggestionsReady?.call();
        },
      );
    } catch (_) {
      failed = true;
      result = const [];
    }
    if (_isCurrent(queued)) {
      _receivedSuggestionsFor = (input: queued.input, session: queued.session);
      // A thrown lookup is not an answer for this input: recording it would
      // make ensureFreshSuggestions treat the failure as final and never retry.
      if (!failed) _lastSuggestionInput = queued.input;
      if (!failed || !_hasUsableImmediateSuggestions) {
        final selectedName = _hasUsableImmediateSuggestions
            ? selected?.name
            : null;
        _suggestions = result;
        final retained = result.indexWhere((item) => item.name == selectedName);
        _selectedIndex = retained >= 0
            ? retained
            : result.isEmpty
            ? -1
            : 0;
      }
      notifyListeners();
      onSuggestionsReady?.call();
    }
    queued.complete();
    if (identical(_activeSuggestions, queued)) {
      _activeSuggestions = null;
    }
    _suggestionRunning = false;

    final next = _queuedSuggestions;
    _queuedSuggestions = null;
    if (next == null) return;
    if (!_isCurrent(next)) {
      next.complete();
      return;
    }
    _startSuggestions(next);
  }

  void moveSelection(int delta) {
    if (_suggestions.isEmpty) return;
    _selectedIndex = _selectedIndex < 0
        ? (delta > 0 ? 0 : _suggestions.length - 1)
        : (_selectedIndex + delta) % _suggestions.length;
    notifyListeners();
  }

  void select(int index) {
    if (index < 0 || index >= _suggestions.length || index == _selectedIndex) {
      return;
    }
    _selectedIndex = index;
    notifyListeners();
  }

  Future<void> accept(TopicFilterSuggestion choice) async {
    _suggestionSession++;
    final input = _FilterInput(text.text);
    var replacement = choice.name;
    if (choice.isSuggestion) {
      if (!replacement.endsWith(':') && choice.delimiters.length < 2) {
        replacement += ' ';
      }
    } else if (!replacement.endsWith(':') && choice.delimiters.isEmpty) {
      replacement += ' ';
    }

    final value = input.replaceLast(replacement);
    text.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _lastSuggestionInput = null;
    await refreshSuggestions();
  }

  Future<void> submit() async {
    dismiss();
    await submitQuery(text.text);
  }

  Future<void> clear() async {
    _suggestionSession++;
    text.clear();
    _lastSuggestionInput = null;
    await submitQuery('');
    _open = true;
    await refreshSuggestions();
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    _suggestionSession++;
    _open = false;
    _suggestions = const [];
    _selectedIndex = -1;
    // The suggestions were just discarded, so the input must not read as
    // already answered: reopening for the same text has to rebuild them.
    _lastSuggestionInput = null;
    _request++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    _timer?.cancel();
    _activeSuggestions?.complete();
    _activeSuggestions = null;
    _queuedSuggestions?.complete();
    _queuedSuggestions = null;
    text.dispose();
    super.dispose();
  }
}

final class _QueuedTopicFilterSuggestions {
  _QueuedTopicFilterSuggestions(
    this.input,
    this.request,
    this.session,
    this.engine,
  );

  final String input;
  final int request;
  final int session;
  final TopicFilterSuggestions engine;
  final Completer<void> done = Completer();

  void complete() {
    if (!done.isCompleted) done.complete();
  }
}

class _ValueSuggester {
  _ValueSuggester({
    required this.option,
    required this.segment,
    required this.categories,
    required this.tags,
    required this.tagGroups,
    required this.users,
    required this.groups,
  }) {
    _parseMultiValue();
  }

  final TopicFilterOption option;
  final _FilterSegment segment;
  final List<TopicCategory> categories;
  final TopicFilterLookup tags;
  final TopicFilterLookup tagGroups;
  final TopicFilterLookup users;
  final TopicFilterLookup groups;

  late List<String> previousValues;
  late String searchTerm;
  late String valuePrefix;

  void _parseMultiValue() {
    final value = segment.value ?? '';
    if (option.delimiters.isEmpty) {
      previousValues = const [];
      searchTerm = value;
      valuePrefix = '';
      return;
    }

    final escaped = option.delimiters
        .map((item) => RegExp.escape(item.name))
        .join();
    final parts = value.split(RegExp('[$escaped]'));
    previousValues = parts
        .take(parts.length - 1)
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    searchTerm = parts.last.trim();
    valuePrefix = value.substring(0, value.length - searchTerm.length);
  }

  String _name(String term) =>
      '${segment.prefix}${segment.filterName}:$valuePrefix$term';

  Future<List<TopicFilterSuggestion>> suggestions() => switch (option.type) {
    'tag' => _remote(tags, delimiterAware: true, quoteWhitespace: true),
    'tag_group' => _remote(tagGroups, quote: true),
    'username' => _remote(users, delimiterAware: true),
    'group' => _remote(groups, delimiterAware: true, displayTermOnly: true),
    'username_group_list' => _usersAndGroups(),
    'date' => Future.value(_dates()),
    'number' => Future.value(_numbers()),
    _ => Future.value(const []),
  };

  List<TopicFilterSuggestion> categoryMatches(List<TopicCategory> remote) {
    final query = searchTerm.toLowerCase();
    final byId = <int, TopicCategory>{
      for (final category in remote) category.id: category,
    };
    for (final category in categories) {
      byId.putIfAbsent(category.id, () => category);
    }
    final result = <TopicFilterSuggestion>[];
    for (final category in byId.values) {
      final path = _categoryPath(category, byId);
      final slugPath = path.map((item) => item.slug).join(':');
      final label = path.map((item) => item.name).join(' › ');
      if (query.isNotEmpty &&
          !category.name.toLowerCase().contains(query) &&
          !category.slug.toLowerCase().contains(query) &&
          !slugPath.toLowerCase().contains(query) &&
          !label.toLowerCase().contains(query)) {
        continue;
      }
      result.add(
        TopicFilterSuggestion(
          name: _name(slugPath),
          description: label,
          term: slugPath,
          isSuggestion: true,
          category: category,
          parentCategory: path.length > 1 ? path[path.length - 2] : null,
        ),
      );
      if (result.length == _maximumCategorySuggestions) break;
    }
    return result;
  }

  static List<TopicCategory> _categoryPath(
    TopicCategory category,
    Map<int, TopicCategory> byId,
  ) {
    final reversed = <TopicCategory>[];
    final visited = <int>{};
    TopicCategory? current = category;
    while (current != null && visited.add(current.id)) {
      reversed.add(current);
      current = current.parentCategoryId == null
          ? null
          : byId[current.parentCategoryId!];
    }
    return reversed.reversed.toList(growable: false);
  }

  static const int _maximumCategorySuggestions = 10;

  Future<List<TopicFilterSuggestion>> _remote(
    TopicFilterLookup lookup, {
    bool delimiterAware = false,
    bool quote = false,
    bool quoteWhitespace = false,
    bool displayTermOnly = false,
  }) async {
    return lookupValues(
      await lookup(searchTerm),
      delimiterAware: delimiterAware,
      quote: quote,
      quoteWhitespace: quoteWhitespace,
      displayTermOnly: displayTermOnly,
    );
  }

  List<TopicFilterSuggestion> lookupValues(
    Iterable<TopicFilterLookupValue> values, {
    bool delimiterAware = false,
    bool quote = false,
    bool quoteWhitespace = false,
    bool displayTermOnly = false,
  }) {
    final used = delimiterAware
        ? previousValues.map((item) => item.toLowerCase()).toSet()
        : const <String>{};
    var result = <TopicFilterSuggestion>[];
    for (final value in values) {
      if (used.contains(value.name.toLowerCase())) continue;
      final term =
          quote || quoteWhitespace && value.name.contains(RegExp(r'\s'))
          ? _quoteIfNeeded(value.name)
          : value.name;
      result.add(
        TopicFilterSuggestion(
          name: _name(term),
          displayName: displayTermOnly ? value.name : null,
          description: displayTermOnly ? null : value.description,
          term: term,
          isSuggestion: true,
        ),
      );
      if (result.length == TopicFilterSuggestions.maxResults) break;
    }
    if (delimiterAware) result = _prepareDelimiters(result);
    return result
        .take(TopicFilterSuggestions.maxResults)
        .toList(growable: false);
  }

  Future<List<TopicFilterSuggestion>> _usersAndGroups() async {
    final used = previousValues.map((item) => item.toLowerCase()).toSet();
    var result = <TopicFilterSuggestion>[
      if (used.isEmpty)
        for (final entry in option.extraEntries)
          if (searchTerm.isEmpty ||
              entry.name.toLowerCase().contains(searchTerm.toLowerCase()) ||
              (entry.description?.toLowerCase().contains(
                    searchTerm.toLowerCase(),
                  ) ??
                  false))
            TopicFilterSuggestion(
              name: _name(entry.name),
              description: entry.description,
              term: entry.name,
              isSuggestion: true,
            ),
    ];

    final responses = await Future.wait([
      users(searchTerm),
      groups(searchTerm),
    ]);
    for (final values in responses) {
      for (final value in values) {
        if (used.contains(value.name.toLowerCase())) continue;
        result.add(
          TopicFilterSuggestion(
            name: _name(value.name),
            description: value.description,
            term: value.name,
            isSuggestion: true,
          ),
        );
      }
    }
    result = _prepareDelimiters(result);
    result.sort((a, b) {
      final query = searchTerm.toLowerCase();
      final aExact = a.term?.toLowerCase() == query;
      final bExact = b.term?.toLowerCase() == query;
      return aExact == bExact ? 0 : (aExact ? -1 : 1);
    });
    return result
        .take(TopicFilterSuggestions.maxResults)
        .toList(growable: false);
  }

  List<TopicFilterSuggestion> _prepareDelimiters(
    List<TopicFilterSuggestion> source,
  ) {
    if (option.delimiters.isEmpty) return source;
    final used = previousValues.map((item) => item.toLowerCase()).toSet();
    final result = [
      for (final item in source)
        if (!used.contains(item.term?.toLowerCase()))
          TopicFilterSuggestion(
            name: item.name,
            displayName: item.displayName,
            description: item.description,
            term: item.term,
            isSuggestion: item.isSuggestion,
            delimiters: option.delimiters,
            category: item.category,
          ),
    ];

    final query = searchTerm.toLowerCase();
    if (query.isNotEmpty &&
        result.any((item) => item.term?.toLowerCase() == query)) {
      for (final delimiter in option.delimiters) {
        result.add(
          TopicFilterSuggestion(
            name: _name('$searchTerm${delimiter.name}'),
            description: delimiter.description,
            isSuggestion: true,
            delimiters: option.delimiters,
          ),
        );
      }
    }
    return result;
  }

  List<TopicFilterSuggestion> _dates() {
    final values = [
      ('1', appL10n.yesterday),
      ('7', appL10n.lastWeek),
      ('30', appL10n.lastMonth),
      ('365', appL10n.lastYear),
    ];
    final query = searchTerm.toLowerCase();
    return [
      for (final (value, description) in values)
        if (query.isEmpty ||
            value.contains(query) ||
            description.toLowerCase().contains(query))
          TopicFilterSuggestion(
            name: _name(value),
            description: description,
            term: value,
            isSuggestion: true,
          ),
    ];
  }

  List<TopicFilterSuggestion> _numbers() => [
    for (final value in const ['0', '1', '5', '10', '20'])
      if (searchTerm.isEmpty || value.contains(searchTerm))
        TopicFilterSuggestion(
          name: _name(value),
          term: value,
          isSuggestion: true,
        ),
  ];

  static String _quoteIfNeeded(String name) {
    if (!RegExp(r'''[\s&\-()'\"]''').hasMatch(name)) return name;
    final doubleQuote = name.contains('"');
    final singleQuote = name.contains("'");
    if (doubleQuote && !singleQuote) return "'$name'";
    if (singleQuote && !doubleQuote) return '"$name"';
    if (doubleQuote && singleQuote) {
      return "'${name.replaceAll("'", r"\'")}'";
    }
    return '"$name"';
  }
}

class _FilterInput {
  _FilterInput(this.text) {
    final terms = _scanTopicFilterQuery(text).terms;
    _lastMatch = topicFilterQueryEndsWithSeparator(text) || terms.isEmpty
        ? null
        : terms.last;
  }

  final String text;
  late final _TopicFilterTerm? _lastMatch;

  _FilterSegment get lastSegment {
    final word = _lastMatch?.value ?? '';
    final prefix = RegExp(r'^(-=|=-|-|=)').firstMatch(word)?.group(0) ?? '';
    final withoutPrefix = word.substring(prefix.length);
    final colon = withoutPrefix.indexOf(':');
    return _FilterSegment(
      word: word,
      prefix: prefix,
      filterName: colon > 0
          ? withoutPrefix.substring(0, colon).toLowerCase()
          : null,
      value: colon > 0 ? withoutPrefix.substring(colon + 1) : null,
      hasColon: colon > 0,
    );
  }

  String replaceLast(String replacement) {
    final match = _lastMatch;
    if (match == null) return '$text$replacement';
    return text.replaceRange(match.start, match.end, replacement);
  }
}

/// Splits a Discourse topic-filter query into clauses without breaking quoted
/// values. Whitespace outside a quoted value is treated as a separator.
List<String> splitTopicFilterQuery(String query) => [
  for (final term in _scanTopicFilterQuery(query).terms) term.value,
];

String? topicFilterClauseKey(String clause) =>
    RegExp(r'^(-=|=-|-|=)?[\w-]+:').stringMatch(clause);

String setTopicFilterShortcut(
  String query,
  String shortcut, {
  required bool selected,
}) {
  final key = topicFilterClauseKey(shortcut)?.toLowerCase();
  final clauses = splitTopicFilterQuery(query)
    ..removeWhere(
      (clause) => selected && key != null
          ? topicFilterClauseKey(clause)?.toLowerCase() == key
          : clause == shortcut,
    );
  if (selected) clauses.add(shortcut);
  return clauses.join(' ');
}

/// Whether [query] ends at a clause boundary rather than inside a quoted
/// value.
bool topicFilterQueryEndsWithSeparator(String query) {
  if (query.isEmpty ||
      !_isTopicFilterWhitespace(query.codeUnitAt(query.length - 1))) {
    return false;
  }
  return !_scanTopicFilterQuery(query).hasOpenQuote;
}

_TopicFilterScan _scanTopicFilterQuery(String query) {
  final terms = <_TopicFilterTerm>[];
  int? start;
  int? quote;
  var escaped = false;

  for (var index = 0; index < query.length; index++) {
    final character = query.codeUnitAt(index);
    if (start == null) {
      if (_isTopicFilterWhitespace(character)) continue;
      start = index;
    }

    if (quote != null) {
      if (escaped) {
        escaped = false;
      } else if (character == 0x5C) {
        escaped = true;
      } else if (character == quote) {
        quote = null;
      }
      continue;
    }

    final startsQuotedValue = character == 0x22 || character == 0x27;
    final atQuoteBoundary =
        index == start || query.codeUnitAt(index - 1) == 0x3A;
    if (startsQuotedValue && atQuoteBoundary) {
      quote = character;
      continue;
    }

    if (_isTopicFilterWhitespace(character)) {
      terms.add(
        _TopicFilterTerm(
          value: query.substring(start, index),
          start: start,
          end: index,
        ),
      );
      start = null;
    }
  }

  if (start != null) {
    terms.add(
      _TopicFilterTerm(
        value: query.substring(start),
        start: start,
        end: query.length,
      ),
    );
  }
  return _TopicFilterScan(terms: terms, hasOpenQuote: quote != null);
}

bool _isTopicFilterWhitespace(int character) => switch (character) {
  0x09 || 0x0A || 0x0B || 0x0C || 0x0D || 0x20 => true,
  _ => false,
};

class _TopicFilterScan {
  const _TopicFilterScan({required this.terms, required this.hasOpenQuote});

  final List<_TopicFilterTerm> terms;
  final bool hasOpenQuote;
}

class _TopicFilterTerm {
  const _TopicFilterTerm({
    required this.value,
    required this.start,
    required this.end,
  });

  final String value;
  final int start;
  final int end;
}

@immutable
class _FilterSegment {
  const _FilterSegment({
    required this.word,
    required this.prefix,
    required this.filterName,
    required this.value,
    required this.hasColon,
  });

  final String word;
  final String prefix;
  final String? filterName;
  final String? value;
  final bool hasColon;
}
