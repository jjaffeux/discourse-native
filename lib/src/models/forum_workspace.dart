import 'dart:convert';

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';

import 'content_route.dart';

String _restoredRootDestinationId(String root, ContentRoute first) =>
    (root == 'new-tab' || root == 'shortcuts') &&
        first.sameDestinationAs(ContentRoute.topicList(TopicListMode.latest))
    ? 'latest'
    : root;

({List<T> locations, int index})
_restoreListVisits<T extends ForumTabLocation?>(List<T> visits, int current) {
  final locations = <T>[];
  var index = -1;
  for (final (position, visit) in visits.indexed) {
    final route = visit?.contentStack.last;
    final previous = locations.lastOrNull?.contentStack.last;
    if (route != null && route.sharesListPageWith(previous)) {
      // Preserve the visible state if the cursor is inside an old list run.
      if (index != locations.length - 1) locations.last = visit;
    } else {
      locations.add(visit);
    }
    if (position == current) index = locations.length - 1;
  }
  return (locations: locations, index: index);
}

/// Stable panel identity, independent of its visual position.
enum ForumPanel { main, secondary }

@immutable
final class ForumTabAnchor {
  const ForumTabAnchor({
    required this.kind,
    required this.itemId,
    this.offset = 0,
  });

  final String kind;
  final int itemId;
  final double offset;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'item_id': itemId,
    if (offset != 0) 'offset': offset,
  };

  factory ForumTabAnchor.fromJson(Map<String, dynamic> json) {
    final kind = json['kind'];
    final itemId = json['item_id'];
    final offset = json['offset'];
    if (kind is! String || kind.isEmpty || itemId is! int || itemId < 0) {
      throw FormatException(appL10n.invalidForumTabAnchor);
    }
    final restoredOffset = offset is num ? offset.toDouble() : 0.0;
    return ForumTabAnchor(
      kind: kind,
      itemId: itemId,
      // A corrupt exponent such as `1e999` can decode to infinity. Retain the
      // useful item anchor, but never let non-finite local state reach a
      // ScrollController jump.
      offset: restoredOffset.isFinite ? restoredOffset : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ForumTabAnchor &&
      other.kind == kind &&
      other.itemId == itemId &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(kind, itemId, offset);
}

@immutable
final class ForumTabLocation {
  ForumTabLocation({
    required this.rootDestinationId,
    required List<ContentRoute> contentStack,
  }) : assert(rootDestinationId.isNotEmpty),
       assert(contentStack.isNotEmpty),
       assert(contentStack.length <= ForumTab.maximumContentRoutes),
       contentStack = List.unmodifiable(contentStack);

  final String rootDestinationId;
  final List<ContentRoute> contentStack;

  ForumTabLocation? withListState({
    required ForumTabLocation source,
    required int index,
    required ContentRoute route,
  }) {
    if (rootDestinationId != source.rootDestinationId ||
        contentStack.length <= index ||
        source.contentStack.length <= index ||
        !route.sharesListPageWith(source.contentStack[index])) {
      return null;
    }
    for (var i = 0; i <= index; i++) {
      if (!contentStack[i].sameDestinationAs(source.contentStack[i])) {
        return null;
      }
    }
    final stack = contentStack.toList();
    stack[index] = route;
    return ForumTabLocation(
      rootDestinationId: rootDestinationId,
      contentStack: stack,
    );
  }

  Map<String, Object?> toJson() => {
    'root_destination_id': rootDestinationId,
    'content_stack': [for (final route in contentStack) route.toJson()],
  };

  static final Expando<String> _encodings = Expando(
    'encoded forum tab location',
  );

  /// `jsonEncode(toJson())`, kept with this entry for every later tab that
  /// still holds it in its history.
  String get _encoded => _encodings[this] ??= jsonEncode(toJson());

  static ForumTabLocation? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final root = value['root_destination_id'];
    final routes = ForumTab._readRoutes(
      value['content_stack'],
      ForumTab.maximumContentRoutes,
      preserveRoot: true,
    );
    if (root is! String || root.isEmpty || routes.isEmpty) return null;
    return _restore(root, routes);
  }

  static ForumTabLocation _restore(String root, List<ContentRoute> routes) {
    final stack = <ContentRoute>[];
    for (final route in routes) {
      if (route.sharesListPageWith(stack.lastOrNull)) {
        stack.last = route;
      } else {
        stack.add(route);
      }
    }
    return ForumTabLocation(
      rootDestinationId: _restoredRootDestinationId(root, routes.first),
      contentStack: stack,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ForumTabLocation &&
      other.rootDestinationId == rootDestinationId &&
      listEquals(other.contentStack, contentStack);

  @override
  int get hashCode =>
      Object.hash(rootDestinationId, Object.hashAll(contentStack));
}

@immutable
final class ForumTab {
  ForumTab({
    required this.id,
    required this.rootDestinationId,
    this.panel = ForumPanel.main,
    required List<ContentRoute> contentStack,
    List<ContentRoute> forwardStack = const [],
    List<ForumTabLocation>? backHistory,
    List<ForumTabLocation>? forwardHistory,
    Map<String, ForumTabAnchor> anchors = const {},
    bool readsBesideSource = false,
  }) : assert(id.isNotEmpty),
       assert(rootDestinationId.isNotEmpty),
       assert(contentStack.isNotEmpty),
       assert(contentStack.length <= maximumContentRoutes),
       assert(forwardStack.length <= maximumHistoryEntries),
       assert(
         backHistory == null || backHistory.length <= maximumHistoryEntries,
       ),
       assert(
         forwardHistory == null ||
             forwardHistory.length <= maximumHistoryEntries,
       ),
       contentStack = List.unmodifiable(contentStack),
       backHistory = List.unmodifiable(
         backHistory ?? _legacyBackHistory(rootDestinationId, contentStack),
       ),
       forwardHistory = List.unmodifiable(
         forwardHistory ??
             _legacyForwardHistory(
               rootDestinationId,
               contentStack,
               forwardStack,
             ),
       ),
       anchors = Map.unmodifiable(anchors),
       readsBesideSource = readsBesideSource && contentStack.last.isTopic;

  static const int maximumContentRoutes = 64;
  static const int maximumHistoryEntries = 50;

  final String id;
  final ForumPanel panel;
  final String rootDestinationId;
  final List<ContentRoute> contentStack;
  // History is separate from the current page's parent routes. Replacing a
  // split-view reader or switching sidebar destinations is still a visit.
  // Entries contain route metadata only, never widgets or loaded page data.
  final List<ForumTabLocation> backHistory;
  final List<ForumTabLocation> forwardHistory;
  List<ContentRoute> get forwardStack => List.unmodifiable([
    for (final entry in forwardHistory) entry.contentStack.last,
  ]);

  final Map<String, ForumTabAnchor> anchors;

  /// The list under this reader was copied from the tab in the other panel it
  /// was opened beside, so the list is not this tab's own to return to. Only a
  /// reader holds this: landing on any other page makes the list its own.
  final bool readsBesideSource;

  ContentRoute get currentContent => contentStack.last;

  /// The list this tab was showing when it last arrived at [page]. A page can
  /// stay mounted under what it opened, so only visits up to that arrival say
  /// where it was reached from.
  ContentRoute? listBefore(CorePage page) {
    final visits = [...backHistory, location];
    final arrival = visits.lastIndexWhere(
      (visit) => visit.contentStack.last.isPage(page),
    );
    return visits
        .take(arrival + 1)
        .toList()
        .reversed
        .expand((visit) => visit.contentStack.reversed)
        .where((route) => route.isTopicList)
        .firstOrNull;
  }

  bool get canGoBack => backHistory.isNotEmpty;
  bool get canGoForward => forwardHistory.isNotEmpty;

  ForumTabLocation get location => ForumTabLocation(
    rootDestinationId: rootDestinationId,
    contentStack: contentStack,
  );

  ForumTab copyWith({
    ForumPanel? panel,
    String? rootDestinationId,
    List<ContentRoute>? contentStack,
    List<ForumTabLocation>? backHistory,
    List<ForumTabLocation>? forwardHistory,
    Map<String, ForumTabAnchor>? anchors,
    bool? readsBesideSource,
  }) => ForumTab(
    id: id,
    panel: panel ?? this.panel,
    rootDestinationId: rootDestinationId ?? this.rootDestinationId,
    contentStack: contentStack ?? this.contentStack,
    backHistory: backHistory ?? this.backHistory,
    forwardHistory: forwardHistory ?? this.forwardHistory,
    anchors: anchors ?? this.anchors,
    readsBesideSource: readsBesideSource ?? this.readsBesideSource,
  );

  ForumTab push(ContentRoute route) {
    late final List<ContentRoute> routes;
    if (contentStack.length < maximumContentRoutes) {
      routes = [...contentStack, route];
    } else {
      routes = [
        contentStack.first,
        ...contentStack.skip(contentStack.length - maximumContentRoutes + 2),
        route,
      ];
    }
    return navigate(contentStack: routes);
  }

  ForumTab navigate({
    String? rootDestinationId,
    required List<ContentRoute> contentStack,
  }) {
    final target = ForumTabLocation(
      rootDestinationId: rootDestinationId ?? this.rootDestinationId,
      contentStack: contentStack,
    );
    if (target == location) return this;
    return copyWith(
      rootDestinationId: target.rootDestinationId,
      contentStack: target.contentStack,
      backHistory: _bounded([...backHistory, location]),
      forwardHistory: const [],
    )._pruneAnchors();
  }

  ForumTab goBack() {
    if (!canGoBack) return this;
    return copyWith(
      rootDestinationId: backHistory.last.rootDestinationId,
      contentStack: backHistory.last.contentStack,
      backHistory: backHistory.take(backHistory.length - 1).toList(),
      forwardHistory: _bounded([...forwardHistory, location]),
    )._pruneAnchors();
  }

  ForumTab updateListState(ContentRoute route) {
    final source = location;
    final index = contentStack.lastIndexWhere(
      (page) => page.sharesListPageWith(route),
    );
    assert(index >= 0);
    if (route.sameDisplayAs(contentStack[index])) return this;

    List<ForumTabLocation> updateAdjacent(List<ForumTabLocation> history) {
      final updated = history.toList();
      for (var i = updated.length - 1; i >= 0; i--) {
        final visit = updated[i].withListState(
          source: source,
          index: index,
          route: route,
        );
        if (visit == null) break;
        updated[i] = visit;
      }
      return updated;
    }

    return copyWith(
      contentStack: source
          .withListState(source: source, index: index, route: route)!
          .contentStack,
      backHistory: updateAdjacent(backHistory),
      forwardHistory: updateAdjacent(forwardHistory),
    )._pruneAnchors();
  }

  ForumTab goForward() {
    if (!canGoForward) return this;
    return copyWith(
      rootDestinationId: forwardHistory.last.rootDestinationId,
      contentStack: forwardHistory.last.contentStack,
      backHistory: _bounded([...backHistory, location]),
      forwardHistory: forwardHistory.take(forwardHistory.length - 1).toList(),
    )._pruneAnchors();
  }

  ForumTab rewriteRoutes(ContentRoute Function(ContentRoute) rewrite) {
    // Route equality compares navigation identity, so it intentionally omits
    // presentation metadata such as the category color. Preserve rewrites of
    // those fields even when the route still has the same identity.
    var changed = false;
    List<ContentRoute>? rewriteStack(List<ContentRoute> routes) {
      final updated = [for (final route in routes) rewrite(route)];
      for (var index = 0; index < routes.length; index++) {
        if (!identical(updated[index], routes[index])) {
          changed = true;
          return updated;
        }
      }
      return null;
    }

    // An entry whose routes all survive stays the same instance, so it keeps
    // the encoding it already holds.
    ForumTabLocation rewriteLocation(ForumTabLocation entry) {
      final routes = rewriteStack(entry.contentStack);
      return routes == null
          ? entry
          : ForumTabLocation(
              rootDestinationId: entry.rootDestinationId,
              contentStack: routes,
            );
    }

    final updated = copyWith(
      contentStack: rewriteStack(contentStack),
      backHistory: backHistory.map(rewriteLocation).toList(),
      forwardHistory: forwardHistory.map(rewriteLocation).toList(),
    );
    return changed ? updated : this;
  }

  ForumTab _pruneAnchors() => copyWith(
    anchors: _retainAnchors({
      for (final route in contentStack) route.id,
      for (final entry in [...backHistory, ...forwardHistory])
        for (final route in entry.contentStack) route.id,
    }),
  );

  static List<ForumTabLocation> _bounded(List<ForumTabLocation> entries) =>
      entries.length <= maximumHistoryEntries
      ? entries
      : entries.sublist(entries.length - maximumHistoryEntries);

  static List<ForumTabLocation> _legacyBackHistory(
    String root,
    List<ContentRoute> routes,
  ) => _bounded([
    for (var index = 1; index < routes.length; index++)
      ForumTabLocation(
        rootDestinationId: _restoredRootDestinationId(root, routes.first),
        contentStack: routes.take(index).toList(),
      ),
  ]);

  static List<ForumTabLocation> _legacyForwardHistory(
    String root,
    List<ContentRoute> routes,
    List<ContentRoute> forward,
  ) {
    final entries = <ForumTabLocation>[];
    var stack = routes;
    for (final route in forward.reversed) {
      stack = [
        if (stack.length == maximumContentRoutes) ...[
          stack.first,
          ...stack.skip(2),
        ] else
          ...stack,
        route,
      ];
      entries.add(
        ForumTabLocation(
          rootDestinationId: _restoredRootDestinationId(root, stack.first),
          contentStack: stack,
        ),
      );
    }
    return entries.reversed.toList();
  }

  Map<String, ForumTabAnchor> _retainAnchors(Set<String> routeIds) => {
    for (final entry in anchors.entries)
      if (routeIds.contains(entry.key)) entry.key: entry.value,
  };

  Map<String, Object?> toJson() =>
      _toJson((entries) => [for (final entry in entries) entry.toJson()]);

  Map<String, Object?> _toJson(
    Object? Function(List<ForumTabLocation> entries) historyJson,
  ) => {
    'id': id,
    'panel': panel.name,
    'root_destination_id': rootDestinationId,
    'content_stack': [for (final route in contentStack) route.toJson()],
    'back_history': historyJson(backHistory),
    'forward_history': historyJson(forwardHistory),
    if (anchors.isNotEmpty)
      'anchors': {
        for (final entry in anchors.entries) entry.key: entry.value.toJson(),
      },
    if (readsBesideSource) 'reads_beside_source': true,
  };

  static final Expando<String> _encodings = Expando('encoded forum tab');

  /// `jsonEncode(toJson())`. A scroll anchor or navigation replaces the tab
  /// but not its untouched history entries, so only this tab's own fields and
  /// its newly visited entry are encoded again.
  String get _encoded => _encodings[this] ??= _encodeJsonObject(
    _toJson(
      (entries) =>
          _EncodedJsonArray([for (final entry in entries) entry._encoded]),
    ),
  );

  static ForumTab? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final id = json['id'];
    final root = json['root_destination_id'];
    final rawStack = json['content_stack'];
    if (id is! String ||
        id.isEmpty ||
        root is! String ||
        root.isEmpty ||
        rawStack is! List) {
      return null;
    }

    final routes = _readRoutes(
      rawStack,
      maximumContentRoutes,
      preserveRoot: true,
    );
    if (routes.isEmpty) return null;
    final location = ForumTabLocation._restore(root, routes);
    final stack = location.contentStack;
    final oldBack =
        _readHistory(json['back_history']) ?? _legacyBackHistory(root, stack);
    final oldForward =
        _readHistory(json['forward_history']) ??
        _legacyForwardHistory(
          root,
          stack,
          _readRoutes(json['forward_content_stack'], maximumHistoryEntries),
        );
    final restored = _restoreListVisits([
      ...oldBack,
      location,
      ...oldForward.reversed,
    ], oldBack.length);
    final backHistory = restored.locations.take(restored.index).toList();
    final forwardHistory = restored.locations
        .skip(restored.index + 1)
        .toList()
        .reversed
        .toList();
    final routeIds = {
      for (final route in stack) route.id,
      for (final entry in [...backHistory, ...forwardHistory])
        for (final route in entry.contentStack) route.id,
    };
    final anchors = <String, ForumTabAnchor>{};
    final rawAnchors = json['anchors'];
    if (rawAnchors is Map) {
      for (final entry in rawAnchors.entries) {
        if (entry.key is! String ||
            !routeIds.contains(entry.key) ||
            entry.value is! Map) {
          continue;
        }
        try {
          anchors[entry.key as String] = ForumTabAnchor.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        } on FormatException {
          // One stale viewport must not cost the rest of the tab.
        }
      }
    }
    return ForumTab(
      id: id,
      panel: switch (json['panel']) {
        'main' => ForumPanel.main,
        'secondary' => ForumPanel.secondary,
        _ => ForumPanel.main,
      },
      rootDestinationId: location.rootDestinationId,
      contentStack: stack,
      backHistory: backHistory,
      forwardHistory: forwardHistory,
      anchors: anchors,
      readsBesideSource: json['reads_beside_source'] == true,
    );
  }

  static List<ContentRoute> _readRoutes(
    Object? value,
    int limit, {
    bool preserveRoot = false,
  }) {
    final routes = <ContentRoute>[];
    if (value is! List) return routes;
    for (final rawRoute in value) {
      try {
        if (rawRoute is Map) {
          routes.add(
            ContentRoute.fromJson(Map<String, dynamic>.from(rawRoute)),
          );
          if (routes.length > limit) routes.removeAt(preserveRoot ? 1 : 0);
        }
      } on FormatException {
        // A broken route must not discard its usable neighbours.
      }
    }
    return routes;
  }

  static List<ForumTabLocation>? _readHistory(Object? value) {
    if (value is! List) return null;
    final entries = <ForumTabLocation>[];
    for (final rawEntry in value) {
      final entry = ForumTabLocation.tryFromJson(rawEntry);
      if (entry == null) continue;
      entries.add(entry);
      if (entries.length > maximumHistoryEntries) entries.removeAt(0);
    }
    return entries;
  }

  /// Whether these differ at most in [anchors] and in destination details
  /// outside [ContentDestination.identity], such as the post a topic route
  /// targets. Scrolling rewrites anchors without notifying anyone, and a
  /// timeline drag retargets the post at every step. A selector holding an
  /// older tab reads neither as a change, so neither may be drawn from it.
  /// Every other field counts, and routes, history included, compare by
  /// [ContentRoute.sameDisplayAs].
  bool sameExceptAnchors(ForumTab other) =>
      identical(other, this) ||
      (other.id == id &&
          other.panel == panel &&
          other.rootDestinationId == rootDestinationId &&
          _sameRoutes(other.contentStack, contentStack) &&
          _pairwiseSame(other.backHistory, backHistory, _sameVisit) &&
          _pairwiseSame(other.forwardHistory, forwardHistory, _sameVisit) &&
          other.readsBesideSource == readsBesideSource);

  static bool _sameRoutes(List<ContentRoute> a, List<ContentRoute> b) =>
      _pairwiseSame(a, b, (a, b) => a.sameDisplayAs(b));

  static bool _sameVisit(ForumTabLocation a, ForumTabLocation b) =>
      a.rootDestinationId == b.rootDestinationId &&
      _sameRoutes(a.contentStack, b.contentStack);

  @override
  bool operator ==(Object other) =>
      other is ForumTab &&
      sameExceptAnchors(other) &&
      mapEquals(other.anchors, anchors);

  @override
  int get hashCode => Object.hash(
    id,
    panel,
    rootDestinationId,
    Object.hashAll(contentStack),
    Object.hashAll(backHistory),
    Object.hashAll(forwardHistory),
    // MapEntry hashes by identity while == uses mapEquals, so the anchors
    // must be hashed by key/value pairs, order-independently, to keep equal
    // tabs — such as one snapshot decoded twice — on one hash code.
    Object.hashAllUnordered([
      for (final entry in anchors.entries) Object.hash(entry.key, entry.value),
    ]),
    readsBesideSource,
  );
}

/// The phone's chosen place and the visits in its history. A relaunch returns
/// to exactly these: the saved page alone cannot say which place it belongs
/// to, nor what was behind it.
@immutable
final class MobileNavigationState {
  MobileNavigationState({
    required this.place,
    required List<ForumTabLocation?> visits,
    required this.index,
  }) : assert(place.isNotEmpty),
       assert(visits.isNotEmpty),
       assert(visits.skip(1).every((visit) => visit != null)),
       assert(index >= 0 && index < visits.length),
       visits = List.unmodifiable(visits);

  /// The bar's name for the place.
  final String place;

  /// Only the first visit may be null: the place's own root, such as Chat's
  /// channel list.
  final List<ForumTabLocation?> visits;
  final int index;

  Map<String, Object?> toJson() => {
    'place': place,
    'visits': [for (final visit in visits) visit?.toJson()],
    'index': index,
  };

  static MobileNavigationState? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final place = value['place'];
    final rawVisits = value['visits'];
    final index = value['index'];
    if (place is! String ||
        place.isEmpty ||
        rawVisits is! List ||
        rawVisits.isEmpty ||
        rawVisits.length > ForumTab.maximumHistoryEntries + 1 ||
        index is! int ||
        index < 0 ||
        index >= rawVisits.length) {
      return null;
    }
    final visits = <ForumTabLocation?>[];
    for (final (position, raw) in rawVisits.indexed) {
      final visit = raw == null && position == 0
          ? null
          : ForumTabLocation.tryFromJson(raw);
      if (visit == null && position > 0) return null;
      visits.add(visit);
    }
    final restored = _restoreListVisits(visits, index);
    return MobileNavigationState(
      place: place,
      visits: restored.locations,
      index: restored.index,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MobileNavigationState &&
      other.place == place &&
      other.index == index &&
      listEquals(other.visits, visits);

  @override
  int get hashCode => Object.hash(place, index, Object.hashAll(visits));
}

@immutable
final class ForumWorkspace {
  ForumWorkspace({
    required this.siteUrl,
    required this.accountIdentity,
    required List<ForumTab> tabs,
    required this.activeTabId,
    this.homeTabId,
    this.mainTabId,
    this.secondaryTabId,
    this.mobile,
  }) : assert(siteUrl.isNotEmpty),
       assert(accountIdentity.isNotEmpty),
       assert(tabs.isNotEmpty),
       assert(tabs.length <= maximumWorkspaceTabs),
       assert(tabs.map((tab) => tab.id).toSet().length == tabs.length),
       assert(tabs.any((tab) => tab.id == activeTabId)),
       tabs = List.unmodifiable(tabs);

  static const int maximumTabs = 20;

  // A restored single-panel workspace may already be at the user tab limit.
  // Leave room for the other panel's initial list without discarding a document.
  static const int maximumWorkspaceTabs = maximumTabs + 1;

  final String siteUrl;
  final String accountIdentity;
  final List<ForumTab> tabs;
  final String activeTabId;
  final String? homeTabId;
  final String? mainTabId;
  final String? secondaryTabId;
  final MobileNavigationState? mobile;

  List<ForumTab> tabsIn(ForumPanel panel) =>
      tabs.where((tab) => tab.panel == panel).toList();

  ForumTab? selectedTabIn(ForumPanel panel) {
    if (activeTab.panel == panel) return activeTab;
    final id = panel == ForumPanel.main ? mainTabId : secondaryTabId;
    final selected = id == null ? null : tabById(id);
    return selected?.panel == panel
        ? selected
        : tabs.where((tab) => tab.panel == panel).firstOrNull;
  }

  /// The primary home document keeps its identity when tabs are reordered.
  ForumTab? get homeTab {
    final held = homeTabId == null ? null : tabById(homeTabId!);
    return held?.panel == ForumPanel.main
        ? held
        : tabs.where((tab) => tab.panel == ForumPanel.main).firstOrNull;
  }

  ForumTab get activeTab => tabs.firstWhere((tab) => tab.id == activeTabId);

  ForumTab? tabById(String id) {
    for (final tab in tabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  ForumWorkspace copyWith({
    List<ForumTab>? tabs,
    String? activeTabId,
    String? mainTabId,
    String? secondaryTabId,
    MobileNavigationState? mobile,
  }) => ForumWorkspace(
    siteUrl: siteUrl,
    accountIdentity: accountIdentity,
    tabs: tabs ?? this.tabs,
    activeTabId: activeTabId ?? this.activeTabId,
    homeTabId: homeTab?.id,
    mainTabId: mainTabId ?? selectedTabIn(ForumPanel.main)?.id,
    secondaryTabId: secondaryTabId ?? selectedTabIn(ForumPanel.secondary)?.id,
    mobile: mobile ?? this.mobile,
  );

  Map<String, Object?> toJson() =>
      _toJson((tabs) => [for (final tab in tabs) tab.toJson()]);

  Map<String, Object?> _toJson(
    Object? Function(List<ForumTab> tabs) tabsJson,
  ) => {
    'site_url': siteUrl,
    'account_identity': accountIdentity,
    'active_tab_id': activeTabId,
    'home_tab_id': homeTab?.id,
    'main_tab_id': selectedTabIn(ForumPanel.main)?.id,
    'secondary_tab_id': selectedTabIn(ForumPanel.secondary)?.id,
    'tabs': tabsJson(tabs),
    if (mobile case final mobile?) 'mobile': mobile.toJson(),
  };

  /// Writes exactly `jsonEncode(toJson())`. Tabs and their history entries
  /// are immutable and each keeps its own encoding, so a workspace that
  /// shares them with one written earlier encodes only what is new.
  void writeJson(StringSink out) => out.writeJsonObject(
    _toJson(
      (tabs) => _EncodedJsonArray([for (final tab in tabs) tab._encoded]),
    ),
  );

  static ForumWorkspace? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final siteUrl = json['site_url'];
    final accountIdentity = json['account_identity'];
    final rawTabs = json['tabs'];
    if (siteUrl is! String ||
        siteUrl.isEmpty ||
        accountIdentity is! String ||
        accountIdentity.isEmpty ||
        rawTabs is! List) {
      return null;
    }

    final tabs = <ForumTab>[];
    final seen = <String>{};
    for (final rawTab in rawTabs) {
      final rawId = rawTab is Map ? rawTab['id'] : null;
      final isPersistedActive = rawId == json['active_tab_id'];
      if (tabs.length >= maximumWorkspaceTabs && !isPersistedActive) continue;

      final tab = ForumTab.tryFromJson(rawTab);
      if (tab == null || !seen.add(tab.id)) continue;
      if (tabs.length < maximumWorkspaceTabs) {
        tabs.add(tab);
      } else {
        // Keep the restored active context reachable even when a snapshot
        // predates the cap. The oldest inactive overflow context is dropped.
        seen.remove(tabs.last.id);
        tabs[tabs.length - 1] = tab;
      }
    }
    if (tabs.isEmpty) return null;

    // The extra slot is only needed by a workspace with two panels. A legacy
    // or corrupt single-panel snapshot still observes the ordinary tab cap.
    if (tabs.length > maximumTabs &&
        tabs.every((tab) => tab.panel == tabs.first.panel)) {
      final index = tabs.lastIndexWhere(
        (tab) => tab.id != json['active_tab_id'],
      );
      seen.remove(tabs.removeAt(index).id);
    }

    final requestedActive = json['active_tab_id'];
    final activeTabId =
        requestedActive is String && seen.contains(requestedActive)
        ? requestedActive
        : tabs.first.id;
    return ForumWorkspace(
      siteUrl: siteUrl,
      accountIdentity: accountIdentity,
      tabs: tabs,
      activeTabId: activeTabId,
      homeTabId: json['home_tab_id'] is String
          ? json['home_tab_id'] as String
          : null,
      mainTabId: json['main_tab_id'] is String
          ? json['main_tab_id'] as String
          : null,
      secondaryTabId: json['secondary_tab_id'] is String
          ? json['secondary_tab_id'] as String
          : null,
      mobile: MobileNavigationState.tryFromJson(json['mobile']),
    );
  }

  bool _sameApartFromTabs(ForumWorkspace other) =>
      other.siteUrl == siteUrl &&
      other.accountIdentity == accountIdentity &&
      other.activeTabId == activeTabId &&
      other.homeTab?.id == homeTab?.id &&
      other.selectedTabIn(ForumPanel.main)?.id ==
          selectedTabIn(ForumPanel.main)?.id &&
      other.selectedTabIn(ForumPanel.secondary)?.id ==
          selectedTabIn(ForumPanel.secondary)?.id &&
      other.mobile == mobile;

  /// [ForumTab.sameExceptAnchors] across the workspace.
  bool sameExceptAnchors(ForumWorkspace other) =>
      identical(other, this) ||
      (_sameApartFromTabs(other) &&
          _pairwiseSame(other.tabs, tabs, (a, b) => a.sameExceptAnchors(b)));

  @override
  bool operator ==(Object other) =>
      other is ForumWorkspace &&
      _sameApartFromTabs(other) &&
      listEquals(other.tabs, tabs);

  @override
  int get hashCode => Object.hash(
    siteUrl,
    accountIdentity,
    activeTabId,
    homeTab?.id,
    selectedTabIn(ForumPanel.main)?.id,
    selectedTabIn(ForumPanel.secondary)?.id,
    mobile,
    Object.hashAll(tabs),
  );
}

bool _pairwiseSame<T>(List<T> a, List<T> b, bool Function(T a, T b) same) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (!identical(a[index], b[index]) && !same(a[index], b[index])) {
      return false;
    }
  }
  return true;
}

/// Array elements that are already JSON text.
final class _EncodedJsonArray {
  const _EncodedJsonArray(this.elements);

  final List<String> elements;
}

String _encodeJsonObject(Map<String, Object?> fields) =>
    (StringBuffer()..writeJsonObject(fields)).toString();

extension on StringSink {
  /// Writes what `jsonEncode(fields)` would, except that an
  /// [_EncodedJsonArray] value is written from the text it already holds.
  void writeJsonObject(Map<String, Object?> fields) {
    write('{');
    var first = true;
    for (final MapEntry(:key, :value) in fields.entries) {
      if (!first) write(',');
      first = false;
      write(jsonEncode(key));
      write(':');
      if (value is _EncodedJsonArray) {
        write('[');
        writeAll(value.elements, ',');
        write(']');
      } else {
        write(jsonEncode(value));
      }
    }
    write('}');
  }
}
