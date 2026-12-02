import 'dart:async';

import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';

import 'gif.dart';
import 'gifs_api.dart';

final class GifPickerController extends ChangeNotifier {
  GifPickerController({
    required this.siteUrl,
    required this.api,
    required PluginRequestHost requests,
    required this.fileDetail,
    this.maxResults,
    this.searchDebounce = const Duration(milliseconds: 700),
  }) : _requests = requests,
       _lease = requests.capture(siteUrl);

  static const int minimumQueryLength = 3;

  final String siteUrl;
  final GifsApi api;
  final PluginRequestHost _requests;
  // The controller lives for one picker opening, even if its account changes.
  final PluginSiteLease _lease;
  final String fileDetail;

  final int? maxResults;

  final Duration searchDebounce;

  List<GifCategory> _categories = const [];
  List<GifResult> _results = const [];
  String _query = '';
  String? _activeQuery;
  String? _nextPosition;
  final _completedPositions = <String>{};
  String? _categoriesError;
  String? _searchError;
  bool _loadingCategories = false;
  bool _searchPending = false;
  bool _searching = false;
  bool _loadingMore = false;
  bool _disposed = false;
  int _categoryRequest = 0;
  int _searchRequest = 0;
  Timer? _debounce;

  List<GifCategory> get categories => _categories;
  List<GifResult> get results => _results;
  String get query => _query;
  bool get hasActiveSearch =>
      _activeQuery != null ||
      _searchPending ||
      _query.trim().length >= minimumQueryLength;
  String? get error => hasActiveSearch ? _searchError : _categoriesError;
  bool get searchPending => _searchPending;
  bool get searching => _searching;
  bool get loadingMore => _loadingMore;
  bool get loadingContent => hasActiveSearch
      ? _searchPending || _searching || _loadingMore
      : _loadingCategories;
  bool get showingCategories => !hasActiveSearch && _categories.isNotEmpty;
  bool get isCurrent => _isCurrent;
  bool get canLoadMore =>
      _isCurrent &&
      !_searching &&
      !_loadingMore &&
      _nextPosition != null &&
      !_atLimit;

  ScrollPagingGate get paging => ScrollPagingGate(
    hasMore: _nextPosition != null && !_atLimit,
    busy: _searching || _loadingMore,
    lastPageFailed: error != null,
  );

  bool get _isCurrent => !_disposed && _lease.isCurrent;

  bool get _atLimit {
    final limit = maxResults;
    return limit != null && limit > 0 && _results.length >= limit;
  }

  Future<void> loadCategories() async {
    if (!_isCurrent || _loadingCategories) return;
    final request = ++_categoryRequest;
    _loadingCategories = true;
    _categoriesError = null;
    _notify();

    try {
      final session = await _session();
      if (!_categoryIsCurrent(request)) return;
      if (session == null) {
        _categoriesError = _missingCredentials;
        return;
      }
      final categories = await session.run(
        () => api.gifCategories(
          siteUrl: siteUrl,
          apiKey: session.apiKey!,
          clientId: session.clientId,
        ),
      );
      if (!_categoryIsCurrent(request)) return;
      _categories = List.unmodifiable(categories);
    } catch (error) {
      if (_categoryIsCurrent(request)) {
        _categoriesError = _errorMessage(error);
      }
    } finally {
      if (_categoryIsCurrent(request)) {
        _loadingCategories = false;
        _notify();
      }
    }
  }

  void updateQuery(String value) {
    if (!_isCurrent || value == _query) return;
    _query = value;
    _debounce?.cancel();
    _debounce = null;
    ++_searchRequest;
    _activeQuery = null;
    _nextPosition = null;
    _results = const [];
    _searchError = null;
    _searching = false;
    _loadingMore = false;

    final query = value.trim();
    if (query.length < minimumQueryLength) {
      _searchPending = false;
      _notify();
      return;
    }

    _searchPending = true;
    final request = _searchRequest;
    _debounce = Timer(searchDebounce, () {
      _debounce = null;
      unawaited(_searchFirstPage(query, request: request));
    });
    _notify();
  }

  /// Featured server terms bypass the free-text minimum length.
  Future<void> selectCategory(GifCategory category) {
    if (!_isCurrent) return Future.value();
    _query = category.searchTerm;
    _debounce?.cancel();
    _debounce = null;
    final request = ++_searchRequest;
    _activeQuery = null;
    _nextPosition = null;
    _results = const [];
    _searchError = null;
    _searchPending = false;
    _searching = false;
    _loadingMore = false;
    _notify();
    return _searchFirstPage(
      category.searchTerm,
      request: request,
      bypassLengthCheck: true,
    );
  }

  Future<void> _searchFirstPage(
    String query, {
    required int request,
    bool bypassLengthCheck = false,
  }) async {
    if (!_searchIsCurrent(request)) return;
    if (!bypassLengthCheck && query.length < minimumQueryLength) return;
    // Retries must supersede earlier attempts before listeners can run.
    final pageRequest = ++_searchRequest;
    _activeQuery = query;
    _searchPending = false;
    _searching = true;
    _loadingMore = false;
    _searchError = null;
    _results = const [];
    _nextPosition = null;
    _completedPositions.clear();
    _notify();
    await _loadPage(query, request: pageRequest, position: '0', replace: true);
  }

  Future<void> loadMore() async {
    final query = _activeQuery;
    final position = _nextPosition;
    if (query == null || position == null || !canLoadMore) return;
    final request = ++_searchRequest;
    _loadingMore = true;
    _searchError = null;
    _notify();
    await _loadPage(
      query,
      request: request,
      position: position,
      replace: false,
    );
  }

  Future<void> retry() {
    if (!_isCurrent) return Future.value();
    final query = _activeQuery;
    if (query == null) return loadCategories();
    if (_nextPosition != null) return loadMore();
    return _searchFirstPage(
      query,
      request: _searchRequest,
      bypassLengthCheck: true,
    );
  }

  Future<void> _loadPage(
    String query, {
    required int request,
    required String position,
    required bool replace,
  }) async {
    if (!_searchIsCurrent(request)) return;
    try {
      final session = await _session();
      if (!_searchIsCurrent(request)) return;
      if (session == null) {
        _searchError = _missingCredentials;
        return;
      }
      final page = await session.run(
        () => api.searchGifs(
          siteUrl: siteUrl,
          apiKey: session.apiKey!,
          clientId: session.clientId,
          query: query,
          fileDetail: fileDetail,
          position: position,
        ),
      );
      if (!_searchIsCurrent(request)) return;

      final unique = <String, GifResult>{
        if (!replace)
          for (final result in _results) result.url: result,
      };
      for (final result in page.results) {
        unique.putIfAbsent(result.url, () => result);
      }
      var results = unique.values.toList(growable: false);
      final limit = maxResults;
      if (limit != null && limit > 0 && results.length > limit) {
        results = results.take(limit).toList(growable: false);
      }
      _results = List.unmodifiable(results);
      _completedPositions.add(position);
      _nextPosition =
          page.hasMore &&
              !_atLimit &&
              !_completedPositions.contains(page.nextPosition)
          ? page.nextPosition
          : null;
      _searchError = null;
    } catch (error) {
      if (_searchIsCurrent(request)) {
        _searchError = _errorMessage(error);
      }
    } finally {
      if (_searchIsCurrent(request)) {
        _searching = false;
        _loadingMore = false;
        _notify();
      }
    }
  }

  Future<PluginRequestCredentials?> _session() async {
    if (!_isCurrent) return null;
    final credentials = await _requests.credentialsFor(siteUrl);
    if (!_isCurrent || credentials.apiKey == null) {
      return null;
    }
    return credentials;
  }

  bool _categoryIsCurrent(int request) =>
      _isCurrent && request == _categoryRequest;
  bool _searchIsCurrent(int request) => _isCurrent && request == _searchRequest;

  void _notify() {
    if (_isCurrent) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _debounce?.cancel();
    _debounce = null;
    super.dispose();
  }
}

String get _missingCredentials =>
    appL10n.connectToThisSiteBeforeSearchingForGIFs;

String _errorMessage(Object error) {
  if (error is SiteLookupException) {
    return switch (error.statusCode) {
      400 || 414 => appL10n.thatGIFSearchIsTooLong,
      401 || 403 => appL10n.gIFSearchIsNotConfiguredForThisSiteOrItsAPI,
      404 => appL10n.gIFSearchIsNotEnabledForThisSite,
      429 => appL10n.tooManyGIFSearchesTryAgainInAMoment,
      _ => appL10n.couldnTLoadGIFsCheckTheConnectionAndTryAgain,
    };
  }
  return appL10n.couldnTLoadGIFsCheckTheConnectionAndTryAgain;
}
