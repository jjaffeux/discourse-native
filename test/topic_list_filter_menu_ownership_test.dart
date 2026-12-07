import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/sidebar_tag.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/topic_filter.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_list_navigation.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _site = 'https://meta.discourse.org';
const _otherSite = 'https://other.discourse.org';
const _user = DiscourseUser(id: 7, username: 'sam');
const _parent = TopicCategory(
  id: 1,
  name: 'Original category',
  slug: 'original',
  color: '123456',
);
const _child = TopicCategory(
  id: 2,
  parentCategoryId: 1,
  name: 'Original child',
  slug: 'original-child',
  color: '123456',
);
const _otherParent = TopicCategory(
  id: 1,
  name: 'Replacement category',
  slug: 'replacement',
  color: '123456',
);
const _otherChild = TopicCategory(
  id: 2,
  parentCategoryId: 1,
  name: 'Replacement child',
  slug: 'replacement-child',
  color: '123456',
);
const _tag = SidebarTag(id: 3, name: 'Original tag', slug: 'original-tag');

void main() {
  testWidgets('category filter local result latency trace', (tester) async {
    final samples = <int>[];
    for (var trial = 0; trial < 5; trial++) {
      final fixture = await _fixture(tester);
      final oldLookup = Completer<List<TopicCategory>>();
      final newLookup = Completer<List<TopicCategory>>();
      fixture.api.pendingCategories['Original'] = oldLookup;
      fixture.api.pendingCategories['child'] = newLookup;
      await _open(tester, 'category');
      await _query(tester, 'Original');
      expect(fixture.api.categorySearchTerms, ['Original']);
      await tester.enterText(
        find.byKey(const ValueKey('topic-filter-input')),
        'child',
      );
      int? firstMatchMs;
      for (var elapsed = 0; elapsed < 4500; elapsed += 25) {
        if (elapsed == 2000) oldLookup.complete(const []);
        if (elapsed == 4000) newLookup.complete(const []);
        await tester.pump(const Duration(milliseconds: 25));
        if (firstMatchMs == null &&
            find
                .textContaining(_child.name, findRichText: true)
                .evaluate()
                .isNotEmpty) {
          firstMatchMs = elapsed + 25;
        }
      }
      expect(fixture.api.categorySearchTerms, ['Original', 'child']);
      expect(firstMatchMs, isNotNull);
      expect(
        find.textContaining(_child.name, findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      samples.add(firstMatchMs!);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    final report = {
      'runtime': 'Flutter widget test, virtual clock, real Native filter menu',
      'remote_response_release_ms': [2000, 4000],
      'sampling_interval_ms': 25,
      'input_to_rendered_local_match_ms': samples,
      'trials': samples.length,
      'failures': 0,
    };
    File(
      Platform.environment['CATEGORY_FILTER_TRACE_OUTPUT']!,
    ).writeAsStringSync(jsonEncode(report));
    debugPrint('CATEGORY_FILTER_TRACE ${jsonEncode(report)}');
  }, skip: Platform.environment['CATEGORY_FILTER_TRACE_OUTPUT'] == null);

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      'category typing selects local matches while lookups wait on $platform',
      (tester) async {
        final fixture = await _fixture(tester, platform: platform);
        final oldLookup = Completer<List<TopicCategory>>();
        final newLookup = Completer<List<TopicCategory>>();
        fixture.api.pendingCategories['Original'] = oldLookup;
        fixture.api.pendingCategories['child'] = newLookup;
        addTearDown(() {
          if (!oldLookup.isCompleted) oldLookup.complete(const []);
          if (!newLookup.isCompleted) newLookup.complete(const []);
        });
        await _open(tester, 'category');
        await _query(tester, 'Original');
        expect(fixture.api.categorySearchTerms, ['Original']);
        await _query(tester, 'child');

        expect(
          find.textContaining(_child.name, findRichText: true),
          findsOneWidget,
        );
        expect(fixture.api.categorySearchTerms, ['Original']);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          'child',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(fixture.shell.topicListContent?.categoryId, _child.id);
        expect(find.byType(DCommandList<String>), findsNothing);
        expect(oldLookup.isCompleted, isFalse);
        expect(newLookup.isCompleted, isFalse);

        oldLookup.complete(const [_parent]);
        newLookup.complete(const []);
        await tester.pumpAndSettle();
        expect(fixture.shell.topicListContent?.categoryId, _child.id);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final menu in ['category', 'tag']) {
      testWidgets(
        menu == 'tag'
            ? 'Tags Enter picks the first match then closes when empty on $platform'
            : 'Category Done dismisses autocomplete without selecting on $platform',
        (tester) async {
          final fixture = await _fixture(tester, platform: platform);
          if (menu == 'category') {
            fixture.shell.selectTopicListCategory(_child);
            await tester.pumpAndSettle();
          }
          await _open(tester, menu);
          expect(find.byType(DSheetContent), findsOneWidget);
          if (menu == 'tag') {
            await tester.tap(find.text(_tag.name).last);
            await tester.pumpAndSettle();
            expect(fixture.shell.topicListContent?.tagNames, [_tag.name]);
          }
          await _query(tester, menu == 'tag' ? 'new' : 'Original');
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byType(DCommandList<String>),
              matching: find.text(menu == 'tag' ? 'New result' : _parent.name),
            ),
            findsOneWidget,
          );
          if (menu == 'tag') {
            expect(fixture.api.searches.last.term, 'new');
            expect(find.text('New second'), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          }
          final command = tester.widget<DCommand<String>>(
            find.byType(DCommand<String>),
          );
          expect(
            command.controller!.value,
            menu == 'tag' ? contains('New second') : isNotNull,
          );
          expect(
            tester.testTextInput.setClientArgs!['inputAction'],
            'TextInputAction.done',
          );

          if (menu == 'tag' && platform == TargetPlatform.iOS) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            await tester.testTextInput.receiveAction(TextInputAction.done);
          }
          await tester.pumpAndSettle();

          if (menu == 'tag') {
            expect(
              fixture.shell.topicListContent?.topicFilterQuery,
              'tag:"Original tag,New result"',
            );
            expect(find.byType(DSheetContent), findsOneWidget);
            final input = find.byKey(const ValueKey('topic-filter-input'));
            final editable = tester.widget<EditableText>(
              find.descendant(of: input, matching: find.byType(EditableText)),
            );
            expect(tester.widget<DInput>(input).controller!.text, isEmpty);
            expect(editable.focusNode.hasFocus, isTrue);
            expect(tester.testTextInput.isVisible, isTrue);
            if (platform == TargetPlatform.iOS) {
              await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            } else {
              await tester.testTextInput.receiveAction(TextInputAction.done);
            }
            await tester.pumpAndSettle();
          }

          expect(find.byType(DSheetContent), findsNothing);
          expect(find.byType(DCommandList<String>), findsNothing);
          expect(
            fixture.shell.topicListContent?.categoryId,
            menu == 'category' ? _child.id : isNull,
          );
          expect(fixture.shell.topicListContent?.tagNames, isEmpty);
          expect(
            fixture.shell.topicListContent?.topicFilterQuery,
            menu == 'tag' ? 'tag:"Original tag,New result"' : isEmpty,
          );
          expect(fixture.navigator.currentState!.canPop(), isFalse);
          expect(tester.testTextInput.isVisible, isFalse);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        menu == 'tag'
            ? 'Tags Enter keeps an unmatched query and closes when cleared on $platform'
            : 'Category Done closes empty and unmatched queries on $platform',
        (tester) async {
          final fixture = await _fixture(tester, platform: platform);
          if (menu == 'tag') {
            await _open(tester, menu);
            await _query(tester, 'missing-filter');
            await tester.pumpAndSettle();
            await tester.testTextInput.receiveAction(TextInputAction.done);
            await tester.pumpAndSettle();
            expect(find.byType(DSheetContent), findsOneWidget);
            expect(fixture.shell.topicListContent?.tagNames, isEmpty);
            await _query(tester, '');
            await tester.testTextInput.receiveAction(TextInputAction.done);
            await tester.pumpAndSettle();
            expect(find.byType(DSheetContent), findsNothing);
            return;
          }
          for (final query in ['', 'missing-filter']) {
            await _open(tester, menu);
            await _query(tester, query);
            await tester.pumpAndSettle();

            await tester.testTextInput.receiveAction(TextInputAction.done);
            await tester.pumpAndSettle();

            expect(find.byType(DSheetContent), findsNothing);
            expect(fixture.shell.topicListContent?.categoryId, isNull);
            expect(fixture.shell.topicListContent?.tagNames, isEmpty);
            expect(fixture.navigator.currentState!.canPop(), isFalse);
            expect(tester.testTextInput.isVisible, isFalse);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    for (final menu in [
      'category',
      if (platform == TargetPlatform.android) 'subcategory',
      'tag',
    ]) {
      testWidgets(
        'MainContent $menu menu refuses a replaced feed on $platform',
        (tester) async {
          final fixture = await _fixture(tester, platform: platform);
          final shell = fixture.shell;
          if (menu == 'subcategory') shell.selectTopicListCategory(_parent);
          await tester.pumpAndSettle();
          final navigation = tester.element(find.byType(TopicListNavigation));
          await _open(tester, menu);

          await shell.selectTopicListMode(TopicListMode.topYearly);
          await tester.pumpAndSettle();
          // The real inbox workspace retains this navigation within a tab.
          expect(tester.element(find.byType(TopicListNavigation)), navigation);
          final replacement = shell.topicListContent;
          expect(
            fixture.observer.pops,
            platform == TargetPlatform.android ? 1 : 0,
          );
          expect(find.byType(DCommandList<String>), findsNothing);
          expect(shell.topicListContent, replacement);
          expect(tester.takeException(), isNull);
          expect(
            fixture.observer.pops,
            platform == TargetPlatform.android ? 1 : 0,
          );

          await _open(tester, menu);
          await _choose(tester, menu);
          expect(shell.currentTopicListMode, TopicListMode.topYearly);
          if (menu == 'tag') {
            expect(shell.topicListContent?.tagNames, [_tag.name]);
          } else {
            expect(
              shell.topicListContent?.categoryId,
              menu == 'category' ? 1 : 2,
            );
          }
          expect(find.byType(DSheetContent), findsNothing);
          expect(find.byType(DCommandList<String>), findsNothing);
          expect(
            fixture.navigator.currentState!.canPop(),
            isFalse,
            reason: 'The owned menu closes without leaving a route behind',
          );
        },
      );
    }
  }

  for (final menu in ['category', 'subcategory', 'tag']) {
    testWidgets(
      '$menu result refuses a forum switch before the next frame, including colliding IDs',
      (tester) async {
        final fixture = await _fixture(tester);
        final shell = fixture.shell;
        if (menu == 'subcategory') {
          shell.selectInstance(1);
          shell.selectTopicListCategory(_otherParent);
          shell.selectInstance(0);
          shell.selectTopicListCategory(_parent);
          await tester.pumpAndSettle();
        }
        await _open(tester, menu);
        if (menu == 'subcategory') {
          await tester.tap(
            find.byKey(const ValueKey('topic-filter-category-into-1')),
          );
          await tester.pumpAndSettle();
        }
        final command = tester.widget<DCommand<String>>(
          find.byType(DCommand<String>),
        );
        final list = tester.widget<DCommandList<String>>(
          find.byType(DCommandList<String>),
        );
        final choices = list.children.whereType<DCommandGroup<String>>().expand(
          (group) => group.items,
        );
        final value = choices
            .firstWhere(
              (item) => menu == 'tag'
                  ? item.value.startsWith('tag:')
                  : item.value == 'category:${menu == 'category' ? 1 : 2}',
            )
            .value;
        void done() => command.onSelected!('@done-tags');
        shell.selectInstance(1);
        final replacement = shell.topicListContent;
        // Deliver both old callbacks before Flutter rebuilds the anchor.
        command.onSelected!(value);
        done();
        await tester.pumpAndSettle();
        expect(shell.currentInstance?.url, _otherSite);
        expect(shell.topicListContent, replacement);
        expect(tester.takeException(), isNull);

        await _open(tester, menu);
        await _choose(tester, menu, otherForum: true);
        if (menu == 'tag') {
          expect(shell.topicListContent?.tagNames, [_tag.name]);
        } else {
          expect(
            shell.topicListContent?.categoryId,
            menu == 'category' ? 1 : 2,
          );
          expect(
            shell.topicListContent?.feedPath,
            menu == 'category'
                ? '/c/replacement/1.json'
                : '/c/replacement/replacement-child/2.json',
          );
        }
      },
    );
  }

  for (final (inline, change) in [
    (false, 'round trip'),
    (true, 'tab'),
    (true, 'tags'),
  ]) {
    testWidgets('tag selection retires after $change (inline: $inline)', (
      tester,
    ) async {
      final fixture = await _fixture(tester, inline: inline);
      final shell = fixture.shell;
      if (change != 'tab') shell.selectTopicListTags(['kept']);
      await tester.pumpAndSettle();
      final openingFeed = shell.topicListContent;
      await _open(tester, 'tag');
      switch (change) {
        case 'tab':
          _createTopicsTab(shell);
          expect(shell.topicListContent, openingFeed);
        case 'tags':
          shell.selectTopicListTags(['replacement']);
        case 'round trip':
          await shell.selectTopicListMode(TopicListMode.topYearly);
          await tester.pumpAndSettle();
          await shell.selectTopicListMode(TopicListMode.latest);
          expect(shell.topicListContent, openingFeed);
      }
      await tester.pumpAndSettle();
      final replacement = shell.topicListContent;
      final searches = fixture.api.searches.length;
      expect(find.byType(DCommandList<String>), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.api.searches, hasLength(searches));
      expect(shell.topicListContent, replacement);

      await _open(tester, 'tag');
      await _choose(tester, 'tag');
      expect(shell.topicListContent?.tagNames, [_tag.name]);
    });
  }

  testWidgets(
    'a list tag replaces its previous value and survives unrelated notifications',
    (tester) async {
      final fixture = await _fixture(tester);
      fixture.shell.selectTopicListTags(['kept']);
      await tester.pumpAndSettle();
      await _open(tester, 'tag');
      fixture.shell.openAppSettingsModal();
      await tester.pump();
      fixture.shell.closeAppSettingsModal();
      await tester.pump();
      await _choose(tester, 'tag');
      expect(fixture.shell.topicListContent?.tagNames, ['Original tag']);

      await _open(tester, 'tag');
      await _choose(tester, 'tag');
      expect(fixture.shell.topicListContent?.tagNames, ['Original tag']);
      await _open(tester, 'tag');
      await tester.tap(find.text('Original tag').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-filter-done-tags')));
      await tester.pumpAndSettle();
      expect(fixture.shell.topicListContent?.tagNames, isEmpty);
    },
  );

  testWidgets('tag picker results retire across every owner replacement', (
    tester,
  ) async {
    for (final change in ['feed', 'tab', 'forum', 'account', 'reconnect']) {
      final fixture = await _fixture(tester);
      final shell = fixture.shell;
      final api = fixture.api;
      await _open(tester, 'tag');
      api.searches.clear();
      final pending = Completer<List<TopicFilterLookupValue>>();
      api.pending['old'] = pending;
      await _query(tester, 'old');
      expect(api.searches, [
        (siteUrl: _site, term: 'old', apiKey: 'original-key'),
      ]);

      switch (change) {
        case 'feed':
          await shell.selectTopicListMode(TopicListMode.topYearly);
        case 'tab':
          _createTopicsTab(shell);
        case 'forum':
          shell.selectInstance(1);
        case 'account':
          api.reader = const DiscourseUser(id: 8, username: 'replacement');
          await shell.connectCurrentInstance();
        case 'reconnect':
          await shell.connectCurrentInstance();
      }
      await tester.pump();
      pending.complete(const [TopicFilterLookupValue(name: 'Old result')]);
      await tester.pumpAndSettle();
      expect(find.text('Old result'), findsNothing, reason: change);
      expect(fixture.observer.pops, 0);

      expect(find.byType(DCommandList<String>), findsNothing);
      expect(find.byKey(const ValueKey('topic-filter-input')), findsNothing);
      expect(api.searches, hasLength(1));

      await _open(tester, 'tag');
      await _query(tester, 'new');
      await tester.pumpAndSettle();
      expect(api.searches.last, (
        siteUrl: change == 'forum' ? _otherSite : _site,
        term: 'new',
        apiKey: change == 'account' || change == 'reconnect'
            ? 'api-key'
            : 'original-key',
      ));
      await tester.tap(find.text('New result'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-filter-done-tags')));
      await tester.pumpAndSettle();
      expect(shell.topicListContent?.tagNames, ['New result']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('retiring a menu does not pop a route above it', (tester) async {
    final fixture = await _fixture(tester);
    await _open(tester, 'category');
    unawaited(
      fixture.navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covering route')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await fixture.shell.selectTopicListMode(TopicListMode.topYearly);
    await tester.pumpAndSettle();
    expect(find.text('Covering route'), findsOneWidget);
    expect(fixture.observer.pops, 0);
    fixture.navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(DCommandList<String>), findsNothing);
    expect(fixture.shell.topicListContent?.categoryId, isNull);
    expect(fixture.observer.pops, 1);
  });
}

// A new tab opens on the Start page; show the forum's topics in it.
void _createTopicsTab(ShellController shell) {
  shell.createTab();
  shell.selectDestination(shell.currentInstance!.defaultDestination);
}

Future<void> _open(WidgetTester tester, String menu) async {
  await tester.tap(
    find.byKey(
      ValueKey(
        'topic-list-${menu == 'subcategory' ? 'category' : menu}-filter',
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(
  WidgetTester tester,
  String menu, {
  bool otherForum = false,
}) async {
  final label = switch (menu) {
    'category' => otherForum ? _otherParent.name : _parent.name,
    'subcategory' => otherForum ? _otherChild.name : _child.name,
    _ => _tag.name,
  };
  if (menu == 'subcategory') {
    await tester.tap(
      find.byKey(
        ValueKey(
          'topic-filter-category-into-${otherForum ? _otherParent.id : _parent.id}',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
  if (menu == 'tag') {
    while (find
        .byKey(const ValueKey('topic-filter-token-remove-0'))
        .evaluate()
        .isNotEmpty) {
      await tester.tap(
        find.byKey(const ValueKey('topic-filter-token-remove-0')),
      );
      await tester.pumpAndSettle();
    }
  }
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
  if (menu == 'tag') {
    final input = find.byKey(const ValueKey('topic-filter-input'));
    if (DControlStyle.isTouch(tester.element(input))) {
      await tester.showKeyboard(input);
      await tester.testTextInput.receiveAction(TextInputAction.done);
    } else {
      await tester.tap(find.byKey(const ValueKey('topic-filter-done-tags')));
    }
    await tester.pumpAndSettle();
  }
}

Future<void> _query(WidgetTester tester, String text) async {
  await tester.enterText(
    find.byKey(const ValueKey('topic-filter-input')),
    text,
  );
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
}

Future<_Fixture> _fixture(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.macOS,
  bool inline = false,
}) async {
  final api = _FilterApi();
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: _user),
      instance('other.discourse.org').copyWith(user: _user),
    ]),
    api: api,
    authenticator: FakeAuthenticator()
      ..keys[_site] = 'original-key'
      ..keys[_otherSite] = 'original-key',
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: true,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
  );
  addTearDown(shell.dispose);
  await shell.load();
  await shell.loadCategories(_site);
  await shell.loadCategories(_otherSite);
  final fixture = _Fixture(shell, api);
  tester.view.physicalSize = const Size(1000, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        navigatorKey: fixture.navigator,
        navigatorObservers: [fixture.observer],
        theme: AppTheme.light.copyWith(platform: platform),
        home: Scaffold(
          body: inline
              ? const TopicListNavigation(child: SizedBox.expand())
              : const MainContent(layout: ShellLayout.expanded),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

class _Fixture {
  _Fixture(this.shell, this.api);

  final ShellController shell;
  final _FilterApi api;
  final navigator = GlobalKey<NavigatorState>();
  final observer = _RouteObserver();
}

class _RouteObserver extends NavigatorObserver {
  int pops = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => pops++;
}

class _FilterApi extends FakeDiscourseApi {
  _FilterApi() : super(user: _user, feeds: const {'/latest.json': []});

  DiscourseUser reader = _user;
  final searches = <({String siteUrl, String term, String? apiKey})>[];
  final pending = <String, Completer<List<TopicFilterLookupValue>>>{};
  final pendingCategories = <String, Completer<List<TopicCategory>>>{};

  @override
  Future<List<TopicCategory>> searchCategories({
    required String siteUrl,
    required String term,
    required String apiKey,
    bool includeUncategorized = true,
    bool includeAncestors = false,
    String? clientId,
  }) {
    categorySearchTerms.add(term);
    return pendingCategories[term]?.future ?? Future.value(const []);
  }

  @override
  Future<DiscourseUser> currentUser({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async => reader;

  @override
  Future<CategoryLoadResult> loadCategories({
    required String siteUrl,
    String? apiKey,
    String? clientId,
    int page = 1,
  }) async => CategoryLoadResult(
    siteUrl == _site ? [_parent, _child] : [_otherParent, _otherChild],
    complete: true,
    siteTopTags: const [_tag],
  );

  @override
  Future<List<TopicFilterLookupValue>> searchFilterTags({
    required String siteUrl,
    required String term,
    int? categoryId,
    int limit = 5,
    String? apiKey,
    String? clientId,
  }) async {
    searches.add((siteUrl: siteUrl, term: term, apiKey: apiKey));
    if (pending[term] case final gate?) return gate.future;
    return term == 'new'
        ? const [
            TopicFilterLookupValue(name: 'New result', description: '9'),
            TopicFilterLookupValue(name: 'New second', description: '1'),
          ]
        : const [];
  }
}
