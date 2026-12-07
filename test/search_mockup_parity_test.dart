import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/search_results.dart';
import 'package:discourse_native/src/plugin_api/global_search_models.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/global_search_panel.dart';
import 'package:discourse_native/src/shell/search_words.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import 'support/global_search_fixtures.dart';

void main() {
  setUpAll(() async {
    if (Platform.environment['SEARCH_CAPTURE'] == '1') {
      await (FontLoader('Lato')
            ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
          .load();
    }
  });
  test('all words match prose, while scope values are not words', () {
    expect(searchWords('Design keyboard category:support @sam'), [
      'keyboard',
      'Design',
    ]);
    expect(
      searchWordsMatch('design keyboard', [
        'Keyboard access',
        'Design the flow',
      ]),
      isTrue,
    );
    expect(searchWordsMatch('design keyboard', ['Design the flow']), isFalse);
    expect(
      searchSnippet('${'lead ' * 30}keyboard match', 'keyboard'),
      startsWith('…'),
    );
    expect(searchWordPattern('c++ [x]')!.allMatches('C++ and [x]').length, 2);
  });

  test('HTML markers preserve links, escaping, code and interactive markup', () {
    final output = highlightSearchHtml(
      '<p>Design &amp; keyboard <a href="/design">design</a><code>design</code></p>',
      'design keyboard',
    );
    final fragment = html_parser.parseFragment(output);
    expect(fragment.querySelectorAll('mark').length, 3);
    expect(fragment.querySelector('a')!.attributes['href'], '/design');
    expect(fragment.querySelector('code')!.innerHtml, 'design');
    expect(fragment.text, 'Design & keyboard designdesign');
  });

  testWidgets(
    'topic search returns the scoped section with its title and post number',
    (tester) async {
      final wire = _SearchWireApi();
      final shell = createGlobalSearchFixtureController(api: wire);
      addTearDown(shell.dispose);
      await shell.load();
      final controller = shell.globalSearch;
      controller.configure(
        siteUrl: globalSearchFixtureSite,
        capabilities: const GlobalSearchCapabilities(authenticated: true),
      );
      controller.setPageContext(topicId: 1038, topicTitle: 'Current topic');
      controller.setContext(
        const GlobalSearchContext(
          scope: GlobalSearchScope.forum,
          condition: GlobalSearchCondition(
            filterId: 'topicId',
            value: ['1038'],
          ),
        ),
      );
      controller.setQuery('design keyboard');
      controller.submit();
      await tester.pumpAndSettle();
      final section = controller.sections.single;
      expect(section.topicId, 1038);
      expect(section.topicTitle, 'Current topic');
      expect((section.results.single.source as SearchPostHit).postNumber, 7);
    },
  );

  for (final tagging in [true, false]) {
    testWidgets('combined category/tag search respects tagging=$tagging', (
      tester,
    ) async {
      final api = _SearchWireApi();
      final shell = createGlobalSearchFixtureController(api: api);
      addTearDown(shell.dispose);
      await shell.load();
      final search = shell.globalSearch;
      search.configure(
        siteUrl: globalSearchFixtureSite,
        capabilities: GlobalSearchCapabilities(
          authenticated: true,
          tagging: tagging,
        ),
      );
      search.setScope(GlobalSearchScope.places);
      search.setQuery('design keyboard');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(search.sections, hasLength(1));
      expect(search.sections.single.scope, GlobalSearchScope.places);
      expect(
        search.results.where((result) => result.source is SearchCategoryHit),
        hasLength(1),
      );
      expect(
        search.results.where((result) => result.source is SearchTagHit),
        hasLength(tagging ? 1 : 0),
      );
      expect(
        api.requests.any(
          (request) =>
              request.uri.path == '/search/query.json' &&
              request.uri.queryParameters['term'] == 'design keyboard',
        ),
        isTrue,
      );
    });
  }

  testWidgets(
    'staged filters keep words, replace the same key and retain word history',
    (tester) async {
      final shell = createGlobalSearchFixtureController();
      addTearDown(shell.dispose);
      await shell.load();
      final search = shell.globalSearch;
      search.configure(
        siteUrl: globalSearchFixtureSite,
        capabilities: const GlobalSearchCapabilities(authenticated: true),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      search.setQuery('keyboard author:');
      expect(search.wordsQuery, 'keyboard');
      expect(search.stagedFilter?.id, 'author');
      search.completeFilter(
        const GlobalSearchCondition(filterId: 'author', value: ['sam']),
      );
      search.setQuery('keyboard Author:mira ');
      expect(search.conditions.single.text, 'mira');
      expect(search.query, 'keyboard ');
      search.submit();
      expect(search.recentSearches.first, 'keyboard @mira in:all-posts');
      search.removeRecentSearch(search.recentSearches.first);
      expect(search.recentSearches, isEmpty);
      search.setQuery('');
      search.submit();
      expect(search.recentSearches, isEmpty);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Applying search adds words to the focused list and closes the one sheet',
    (tester) async {
      final shell = createGlobalSearchFixtureController();
      addTearDown(shell.dispose);
      await shell.load();
      shell.pushContent(ContentRoute.topicList(TopicListMode.unread));
      await tester.pumpWidget(
        ShellScope(
          controller: shell,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(
              body: SizedBox(
                width: 600,
                child: ForumSearch(showNavigationControls: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ForumSearch.inputKey));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(ForumSearch.inputKey),
        'design keyboard',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      tester
          .widget<GlobalSearchPanel>(find.byType(GlobalSearchPanel))
          .onApply!();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byKey(ForumSearch.panelKey), findsNothing);
      expect(shell.currentContent!.topicListSearch, 'design keyboard');
      expect(
        TopicListMode.fromRoute(shell.currentContent),
        TopicListMode.unread,
      );
      expect(
        shell.search.wordsFor(
          globalSearchFixtureSite,
          shell.activeTabId,
          shell.currentContent!.id,
        ),
        'design keyboard',
      );
      await tester.tap(find.byKey(ForumSearch.inputKey));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(shell.globalSearch.query.trim(), 'design keyboard');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'word highlights belong to their page and tab and retire with the account',
    (tester) async {
      final shell = createGlobalSearchFixtureController();
      addTearDown(shell.dispose);
      await shell.load();
      final search = shell.search;
      search.setPageWords(
        globalSearchFixtureSite,
        'left',
        'topic-1038',
        'design',
      );
      expect(
        search.wordsFor(globalSearchFixtureSite, 'left', 'topic-1038'),
        'design',
      );
      expect(
        search.wordsFor(globalSearchFixtureSite, 'right', 'topic-1038'),
        isEmpty,
      );
      expect(
        search.wordsFor(globalSearchFixtureSite, 'left', 'topic-1037'),
        isEmpty,
      );
      search.forget(globalSearchFixtureSite);
      expect(
        search.wordsFor(globalSearchFixtureSite, 'left', 'topic-1038'),
        isEmpty,
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('phone Search opens a filter editor directly from its choices', (
    tester,
  ) async {
    final shell = createGlobalSearchFixtureController();
    addTearDown(shell.dispose);
    await shell.load();
    final controller = shell.globalSearch;
    controller.configure(
      siteUrl: globalSearchFixtureSite,
      capabilities: const GlobalSearchCapabilities(authenticated: true),
    );
    controller.setScope(GlobalSearchScope.users);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: GlobalSearchScopeFilterView(controller: controller),
        ),
      ),
    );
    final group = find.byKey(const ValueKey('phone-search-filter-userGroup'));
    final username = find.byKey(const ValueKey('phone-search-filter-userName'));
    expect(group, findsOneWidget);
    expect(username, findsOneWidget);
    expect(find.byType(EditableText), findsNothing);

    await tester.tap(username);
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('global-search-filter-value'));
    await tester.enterText(field, 'alice');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('global-search-filter-apply')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(controller.conditions.single.filterId, 'userName');
    expect(controller.conditions.single.value, ['alice']);
    expect(
      find.descendant(of: username, matching: find.text('alice')),
      findsOneWidget,
    );
    expect(group, findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (width, dark, scale) in [
    (1440.0, false, 1.0),
    (1440.0, true, 1.0),
    (390.0, false, 1.0),
    (390.0, true, 2.0),
  ]) {
    testWidgets('search sheet render $width dark=$dark scale=$scale', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final shell = createGlobalSearchFixtureController(
        api: _SearchWireApi(multipleTopics: true),
      );
      addTearDown(shell.dispose);
      await shell.load();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ShellScope(
          controller: shell,
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              theme: (dark ? AppTheme.dark : AppTheme.light).copyWith(
                textTheme: (dark ? AppTheme.dark : AppTheme.light).textTheme
                    .apply(fontFamily: "Lato"),
                platform: width < 700
                    ? TargetPlatform.iOS
                    : TargetPlatform.macOS,
              ),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 900),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: width < 700 ? width : 600,
                      child: ForumSearch(
                        fullScreen: width < 700,
                        showNavigationControls: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          width < 700
              ? const ValueKey('mobile-search-button')
              : ForumSearch.inputKey,
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      Future<void> capture(String suffix) async {
        if (Platform.environment['SEARCH_CAPTURE'] != '1') return;
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '/private/tmp/search-$width-$dark-$scale$suffix.png',
          ).writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }

      final sheet = find.ancestor(
        of: find.byKey(ForumSearch.panelKey),
        matching: find.byType(DSheetContent),
      );
      final entryHeight = width < 700 ? tester.getSize(sheet).height : 0.0;
      await capture('-entry');
      await tester.enterText(
        find.byKey(ForumSearch.inputKey),
        'design keyboard',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      shell.globalSearch.submit();
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSearchPanel), findsOneWidget);
      expect(find.text('See all'), findsNothing);
      expect(find.byType(DNavigationPill), findsNothing);
      expect(
        MediaQuery.textScalerOf(
          tester.element(find.byType(GlobalSearchPanel)),
        ).scale(13),
        13 * scale,
      );
      expect(
        tester.getRect(find.byKey(ForumSearch.panelKey)).right,
        lessThanOrEqualTo(width + .01),
      );
      expect(
        find.byKey(const ValueKey('global-search-filter-trigger')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('global-search-display-trigger')),
        findsNothing,
      );
      if (width < 700) {
        final field = find.byType(DInputGroup);
        final cancel = find.byKey(const ValueKey('mobile-search-back'));
        final clear = find.byKey(const ValueKey('forum-search-clear'));
        expect(cancel, findsNothing);
        expect(
          tester.getRect(field).left,
          closeTo(width - tester.getRect(field).right, .01),
        );
        expect(tester.getSize(field).width, greaterThan(width * .9));
        expect(clear, findsNothing);
        if (scale == 1) {
          expect(tester.getRect(field).height, closeTo(48, .2));
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .style
                .fontSize,
            16,
          );
        }
      }
      expect(tester.takeException(), isNull);

      if (width < 700) {
        final resultHeight = tester.getSize(sheet).height;
        expect(entryHeight, greaterThan(900 * .9));
        expect(resultHeight, closeTo(entryHeight, 1));
        expect(find.byKey(const ValueKey('section:forum:')), findsNothing);
        final firstTopic = find.byKey(const ValueKey('search-row:forum:99'));
        expect(
          find.descendant(
            of: firstTopic,
            matching: find.byType(TopicListSeparator),
          ),
          findsOneWidget,
        );
      } else {
        expect(find.byKey(const ValueKey('section:forum:')), findsOneWidget);
      }
      await capture('');
      if (width < 700) {
        final footer = find.byKey(const ValueKey('global-search-phone-footer'));
        final forum = find.byKey(const ValueKey('global-search-scope-forum'));
        expect(footer, findsOneWidget);
        expect(
          tester.getRect(footer).bottom,
          closeTo(tester.getRect(find.byType(GlobalSearchPanel)).bottom, .01),
        );
        expect(find.descendant(of: footer, matching: forum), findsOneWidget);
        final chat = find.byKey(
          const ValueKey('global-search-scope-chat/chat'),
        );
        if (chat.hitTestable().evaluate().isNotEmpty) {
          await tester.tap(chat);
          await tester.pumpAndSettle();
          expect(find.textContaining('Design chat'), findsWidgets);
          await capture('-chat');
          expect(
            find.byKey(const ValueKey('global-search-remove-scope')),
            findsNothing,
          );
          await tester.ensureVisible(forum);
          await tester.tap(forum);

          await tester.pumpAndSettle();
        }
        if (scale == 1) {
          final toggle = find.ancestor(
            of: forum,
            matching: find.byType(DToggle),
          );
          expect(tester.getSize(toggle).height, closeTo(44, .1));
        }
        shell.globalSearch.addCondition(
          const GlobalSearchCondition(filterId: 'author', value: ['mira']),
        );
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(forum, findsOneWidget);
        expect(
          find.descendant(
            of: footer,
            matching: find.byKey(
              const ValueKey('global-search-scope-filter-count'),
            ),
          ),
          findsOneWidget,
        );
        await capture('-condition');
        final queryHeight = tester.getSize(sheet).height;
        shell.globalSearch.rememberSearch();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(shell.globalSearch.query, isEmpty);
        expect(shell.globalSearch.conditions, isEmpty);
        expect(
          tester.getSize(sheet).height,
          greaterThanOrEqualTo(queryHeight - 1),
        );
        await capture('-escape-cleared');
        await tester.enterText(
          find.byKey(ForumSearch.inputKey),
          'design keyboard',
        );
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 330);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(GlobalSearchPanel)).bottom,
          lessThanOrEqualTo(570.01),
        );
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        expect(tester.takeException(), isNull);
        await capture('-keyboard');
        tester.view.resetViewInsets();
        shell.globalSearch.rememberSearch();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        final recent = find.byKey(
          const ValueKey('global-search-recent-design keyboard'),
        );
        expect(recent, findsOneWidget);
        expect(
          find.descendant(of: recent, matching: find.byType(DItemMedia)),
          findsOneWidget,
        );
        if (scale == 1) {
          // The mockup's phone sheet sizes for past searches.
          double fontOf(Finder text) =>
              tester.renderObject<RenderParagraph>(text).text.style!.fontSize!;
          expect(tester.getSize(recent).height, closeTo(42, .5));
          expect(
            fontOf(
              find.descendant(
                of: recent,
                matching: find.text('design keyboard'),
              ),
            ),
            17,
          );
          expect(fontOf(find.text('Recent searches')), 15);
          expect(
            fontOf(
              find.descendant(
                of: find.byKey(const ValueKey('global-search-clear-history')),
                matching: find.text('Clear'),
              ),
            ),
            15.5,
          );
          expect(
            tester
                .widgetList<DIcon>(
                  find.descendant(of: recent, matching: find.byType(DIcon)),
                )
                .map((icon) => icon.size),
            [15.5, 14.5],
          );
        }
        await capture('-recent');
        await tester.tap(
          find.byKey(const ValueKey('global-search-clear-history')),
        );
        await tester.pumpAndSettle();
        expect(shell.globalSearch.recentSearches, isEmpty);
        expect(shell.globalSearch.query, isEmpty);
        expect(find.text('Nothing searched for lately.'), findsOneWidget);
        expect(
          tester.getRect(footer).bottom,
          closeTo(tester.getRect(find.byType(GlobalSearchPanel)).bottom, .01),
        );
        expect(
          tester.getRect(footer).bottom,
          closeTo(tester.getRect(sheet).bottom, .01),
        );
        await capture('-history-cleared');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.panelKey), findsNothing);
        await tester.tap(find.byKey(const ValueKey('mobile-search-button')));
        await tester.pumpAndSettle();
        expect(find.text('Nothing searched for lately.'), findsOneWidget);
        final emptyHeight = tester.getSize(sheet).height;
        expect(emptyHeight, closeTo(entryHeight, 1));
        await capture('-empty-history-entry');
      }
    });
  }
}

class _SearchWireApi extends GlobalSearchFixtureApi {
  _SearchWireApi({this.multipleTopics = false});

  final bool multipleTopics;

  @override
  Future<Map<String, dynamic>> pluginGetJson({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) async {
    final uri = Uri.parse(path);
    if (uri.path != '/search/query.json' && uri.path != '/search.json') {
      return super.pluginGetJson(
        siteUrl: siteUrl,
        path: path,
        apiKey: apiKey,
        clientId: clientId,
      );
    }
    requests.add((siteUrl: siteUrl, uri: uri));
    final personal =
        (uri.queryParameters['term'] ?? uri.queryParameters['q'] ?? '')
            .contains('in:personal') ||
        uri.queryParameters['type_filter'] == 'private_messages' ||
        uri.queryParameters['search_context[type]'] == 'private_messages';
    final inTopic = uri.queryParameters['search_context[type]'] == 'topic';
    final suggestions =
        uri.queryParameters['type_filter'] == 'exclude_topics' && !personal;
    return {
      if (!suggestions)
        'posts': [
          {
            'id': inTopic
                ? 77
                : personal
                ? 88
                : 99,
            'topic_id': personal ? 1040 : 1038,
            'post_number': inTopic ? 7 : 1,
            'username': 'sam',
            'blurb': 'Design a keyboard flow.',
          },
          if (multipleTopics && !personal && !inTopic)
            {
              'id': 101,
              'topic_id': 1041,
              'post_number': 1,
              'username': 'sam',
              'blurb': 'A second design for the keyboard.',
            },
        ],
      if (!suggestions)
        'topics': [
          {
            'id': personal ? 1040 : 1038,
            'title': personal
                ? 'Design keyboard message'
                : 'Design keyboard topic',
            'slug': 'design',
            'archetype': personal ? 'private_message' : 'regular',
            'posts_count': 12,
          },
          if (multipleTopics && !personal && !inTopic)
            {
              'id': 1041,
              'title': 'Another keyboard design',
              'slug': 'another-design',
              'archetype': 'regular',
              'posts_count': 3,
            },
        ],
      if (!personal && !inTopic)
        'users': [
          {'id': 7, 'username': 'design_keyboard', 'name': 'Design Keyboard'},
        ],
      if (!personal && !inTopic)
        'categories': [
          {
            'id': 1,
            'name': 'Design keyboard',
            'slug': 'design',
            'color': 'A787CB',
          },
        ],
      if (!personal && !inTopic)
        'tags': [
          {'id': 3, 'name': 'design-keyboard'},
        ],
      'grouped_search_result': {
        'more_full_page_results': false,
        'more_categories': true,
      },
    };
  }
}
