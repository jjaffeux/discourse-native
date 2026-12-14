import 'dart:async';
import 'dart:convert';

import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/site_lifecycle.dart';
import 'package:discourse_native/src/plugin_api/global_search_filters.dart';
import 'package:discourse_native/src/plugin_api/global_search_models.dart';
import 'package:discourse_native/src/plugins/chat/chat_global_search.dart';
import 'package:discourse_native/src/shell/global_search_api.dart';
import 'package:discourse_native/src/shell/global_search_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/fakes.dart';

const _site = 'https://example.test';

void main() {
  testWidgets('identical filter consumers share one HTTP read', (tester) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final counted = _CountingLookupApi(api);
    final controller = _controller(api, searchApi: counted);
    addTearDown(controller.dispose);
    final filter = globalSearchFilter('author')!;
    final first = controller.lookupChoices(filter, 'sam');
    final second = controller.lookupChoices(filter, 'sam');
    await tester.pump();
    expect(counted.lookupStarts, 1);
    expect(client.requests, hasLength(1));
    client.requests.single.complete({
      'users': [
        {'username': 'sam', 'name': 'Sam'},
      ],
    });
    expect((await first).single.value, 'sam');
    expect((await second).single.value, 'sam');
    final refresh = controller.lookupChoices(filter, 'sam');
    await tester.pump();
    expect(client.requests, hasLength(2));
    client.requests.last.complete({'users': <Object?>[]});
    expect(await refresh, isEmpty);
  });

  for (final (contributed, action) in [
    (false, 'dispose'),
    (true, 'configure'),
  ]) {
    testWidgets(
      '$action cancels pending ${contributed ? 'contributed' : 'core'} filter reads',
      (tester) async {
        final client = _SearchClient();
        final api = DiscourseApi(client: client);
        addTearDown(api.close);
        final controller = _controller(api, chat: contributed);
        await tester.pump();
        final filter = globalSearchFilter(
          contributed ? 'chatChannel' : 'author',
          controller.capabilities,
        )!;
        final pending = controller.lookupChoices(filter, 'sam');
        await tester.pump();
        expect(client.requests, hasLength(1));
        if (action == 'dispose') {
          controller.dispose();
        } else {
          controller.configure(
            siteUrl: _site,
            capabilities: const GlobalSearchCapabilities(
              authenticated: true,
              username: 'new-account',
            ),
          );
          addTearDown(controller.dispose);
        }
        await tester.pump();
        expect(client.requests.single.aborted, isTrue);
        expect(await pending, isEmpty);
      },
    );
  }

  testWidgets(
    'disposing a filter owner leaves another owner of the same HTTP read alive',
    (tester) async {
      final client = _SearchClient();
      final api = DiscourseApi(client: client);
      addTearDown(api.close);
      final lifecycle = SiteLifecycle();
      final first = _controller(api, lifecycle: lifecycle);
      final second = _controller(api, lifecycle: lifecycle);
      addTearDown(second.dispose);
      await tester.pump();
      final filter = globalSearchFilter('author')!;
      final retired = first.lookupChoices(filter, 'sam');
      final live = second.lookupChoices(filter, 'sam');
      await tester.pump();
      expect(client.requests, hasLength(1));
      first.dispose();
      await tester.pump();
      expect(client.requests.single.aborted, isFalse);
      expect(await retired, isEmpty);
      client.requests.single.complete({
        'users': [
          {'username': 'sam'},
        ],
      });
      expect((await live).single.value, 'sam');
    },
  );

  testWidgets('shared filter errors reach both consumers and can retry', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final controller = _controller(api);
    addTearDown(controller.dispose);
    final filter = globalSearchFilter('author')!;
    final first = controller.lookupChoices(filter, 'sam');
    final second = controller.lookupChoices(filter, 'sam');
    final firstError = expectLater(first, throwsA(isA<SiteLookupException>()));
    final secondError = expectLater(
      second,
      throwsA(isA<SiteLookupException>()),
    );
    await tester.pump();
    expect(client.requests, hasLength(1));
    client.requests.single.response.completeError(StateError('offline'));
    await firstError;
    await secondError;
    final retry = controller.lookupChoices(filter, 'sam');
    await tester.pump();
    expect(client.requests, hasLength(2));
    client.requests.last.complete({
      'users': [
        {'username': 'sam'},
      ],
    });
    expect((await retry).single.value, 'sam');
  });

  testWidgets('superseded searches abort while another owner stays alive', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final controller = _controller(api)..setScope(GlobalSearchScope.forum);
    addTearDown(controller.dispose);
    controller.setQuery('first');
    await tester.pump(const Duration(milliseconds: 10));
    final unrelated = api.pluginGetJson(
      siteUrl: _site,
      path: '/search.json?q=first&page=1',
      apiKey: 'key',
      clientId: 'test-client',
    );
    await tester.pump();
    expect(client.requests, hasLength(2));
    expect(client.requests[0].request.url, client.requests[1].request.url);

    controller.setQuery('second');
    await tester.pump(const Duration(milliseconds: 10));
    controller.setQuery('newest');
    await tester.pump(const Duration(milliseconds: 10));

    expect(client.requests.map((r) => r.term), [
      'first',
      'first',
      'second',
      'newest',
    ]);
    expect(client.requests[0].aborted, isTrue);
    expect(client.requests[2].aborted, isTrue);
    expect(client.requests[1].aborted, isFalse);
    client.requests.last.complete(_result('Newest result'));
    await tester.pump();
    expect(controller.results.single.title, 'Newest result');
    expect(controller.error, isNull);
    client.requests[1].complete({'topics': <Object?>[]});
    expect(await unrelated, {'topics': <Object?>[]});
  });

  testWidgets('the newest search starts after stalled credentials time out', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final credentials = _PendingCredentials();
    final controller = _controller(api, credentials: credentials)
      ..setScope(GlobalSearchScope.forum);
    addTearDown(controller.dispose);

    for (final term in ['first', 'second', 'hawk 2026']) {
      controller.setQuery(term);
      await tester.pump(const Duration(milliseconds: 10));
    }

    expect(client.requests, isEmpty);
    await tester.pump(const Duration(seconds: 31));
    expect(credentials.reads, hasLength(3));
    credentials.reads.last.complete('key');
    await tester.pump();
    expect(client.requests.single.term, 'hawk 2026');
    client.requests.single.complete(_result('Newest result'));
    await tester.pump();
    expect(controller.results.single.title, 'Newest result');
  });

  testWidgets('a stalled credential read leaves loading and can retry', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final credentials = _PendingCredentials();
    final controller = _controller(api, credentials: credentials)
      ..setScope(GlobalSearchScope.forum)
      ..setQuery('hawk 2026');
    addTearDown(controller.dispose);
    await tester.pump(const Duration(milliseconds: 10));
    expect(controller.phase, GlobalSearchPhase.loading);

    await tester.pump(const Duration(seconds: 31));
    expect(controller.phase, GlobalSearchPhase.failed);
    expect(controller.error, contains('timed out'));

    controller.retry();
    await tester.pump();
    credentials.reads.last.complete('key');
    await tester.pump();
    expect(client.requests.single.term, 'hawk 2026');
    client.requests.single.complete(_result('Retried result'));
    await tester.pump();
    expect(controller.results.single.title, 'Retried result');
  });

  testWidgets(
    'default Topics & Posts sends one request and switching aborts it',
    (tester) async {
      final client = _SearchClient();
      final api = DiscourseApi(client: client);
      addTearDown(api.close);
      final controller =
          _controller(
              api,
              chat: true,
              debounceDuration: const Duration(milliseconds: 400),
            )
            ..setPageContext(topicId: 42, topicTitle: 'Current topic')
            ..setQuery('firs');
      addTearDown(controller.dispose);

      expect(controller.scope, GlobalSearchScope.forum);
      expect(
        controller.scopes.map((scope) => scope.keyName),
        isNot(contains('all')),
      );
      await tester.pump(const Duration(milliseconds: 399));
      expect(client.requests, isEmpty);
      controller.setQuery('first');
      await tester.pump(const Duration(milliseconds: 399));
      expect(client.requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      final forum = client.requests.single;
      expect(forum.request.url.path, '/search.json');
      expect(forum.request.url.queryParameters, {'q': 'first', 'page': '1'});

      controller.setScope(chatSearchScope);
      await tester.pump(const Duration(milliseconds: 400));
      expect(forum.aborted, isTrue);
      expect(client.requests, hasLength(2));
      final chat = client.requests.last;
      expect(chat.request.url.path, '/chat/api/search.json');
      expect(chat.request.url.queryParameters['query'], 'first');
      chat.complete({});
      await tester.pump();
      expect(controller.query, 'first');
      expect(controller.scope, chatSearchScope);
      expect(client.rowLookups, isEmpty);
    },
  );

  testWidgets(
    'topic context waits for submit and sends one contextual lookup',
    (tester) async {
      final client = _SearchClient();
      final api = DiscourseApi(client: client);
      addTearDown(api.close);
      final controller = _controller(api, chat: true)
        ..setContext(
          const GlobalSearchContext(
            scope: GlobalSearchScope.forum,
            condition: GlobalSearchCondition(
              filterId: 'topicId',
              value: ['42'],
            ),
          ),
        )
        ..setQuery('needle');
      addTearDown(controller.dispose);
      await tester.pump(const Duration(seconds: 1));
      expect(client.requests, isEmpty);

      controller.submit();
      await tester.pump();
      final request = client.requests.single;
      expect(request.request.url.path, '/search/query.json');
      expect(request.request.url.queryParameters, {
        'term': 'needle',
        'search_context[type]': 'topic',
        'search_context[id]': '42',
      });
      request.complete(_result('Scoped result'));
      await tester.pump();
      expect(controller.sections.single.topicId, 42);
      expect(controller.results.single.id, startsWith('in-topic:'));
      expect(client.rowLookups, isEmpty);
    },
  );

  testWidgets('typing in Messages sends only a PM-context request', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final controller = _controller(api, chat: true)
      ..setScope(GlobalSearchScope.messages)
      ..setQuery('needle');
    addTearDown(controller.dispose);
    await tester.pump(const Duration(milliseconds: 10));
    final request = client.requests.single;
    expect(request.request.url.path, '/search/query.json');
    expect(request.request.url.queryParameters, {
      'term': 'needle',
      'type_filter': 'exclude_topics',
      'search_context[type]': 'private_messages',
      'search_context[id]': 'mira',
    });
    final body = _result('PM match');
    (body['topics'] as List<Map<String, Object>>).single['archetype'] =
        'private_message';
    request.complete(body);
    await tester.pump();
    expect(controller.results.single.title, 'PM match');
    expect(client.rowLookups, isEmpty);
  });

  testWidgets('superseding a pending page aborts it and resets pagination', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final controller = _controller(api)
      ..setScope(GlobalSearchScope.forum)
      ..setQuery('first');
    addTearDown(controller.dispose);
    await tester.pump(const Duration(milliseconds: 10));
    client.requests.single.complete({
      ..._result('First page'),
      'grouped_search_result': {'more_posts': true},
    });
    await tester.pump();
    expect(controller.hasMore, isTrue);
    controller.loadMore();
    await tester.pump();
    expect(client.requests.last.request.url.queryParameters['page'], '2');
    expect(controller.results.single.title, 'First page');
    controller.setQuery('newest');
    await tester.pump(const Duration(milliseconds: 10));
    expect(client.requests[1].aborted, isTrue);
    expect(client.requests.last.term, 'newest');
    expect(client.requests.last.request.url.queryParameters['page'], '1');
    client.requests.last.complete(_result('Newest result'));
    await tester.pump();
    expect(controller.results.single.title, 'Newest result');
    expect(controller.hasMore, isFalse);
  });

  // SearchController#show runs a :full_page search, and
  // Search::GroupedSearchResults#add reports a truncated page of one as
  // more_full_page_results; more_posts belongs to the header search only.
  testWidgets('forum search offers the next page the server has', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final controller = _controller(api)
      ..setScope(GlobalSearchScope.forum)
      ..setQuery('first');
    addTearDown(controller.dispose);
    await tester.pump(const Duration(milliseconds: 10));
    expect(client.requests.single.request.url.path, '/search.json');
    final body = _result('First page');
    client.requests.single.complete({
      ...body,
      'grouped_search_result': {
        'term': 'first',
        'more_full_page_results': true,
        'can_create_topic': true,
        'extra': <String, Object?>{},
      },
    });
    await tester.pump();

    expect(controller.results.single.title, 'First page');
    expect(controller.hasMore, isTrue);
    expect(client.rowLookups, isEmpty);

    controller.loadMore();
    await tester.pump();
    expect(client.requests.last.request.url.queryParameters['page'], '2');
    client.requests.last.complete({
      'posts': <Object?>[],
      'topics': <Object?>[],
      'grouped_search_result': <String, Object?>{},
    });
    await tester.pump();
  });
  testWidgets('cancellable forum reads retain the search timeout', (
    tester,
  ) async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    Object? failure;
    unawaited(
      api
          .pluginGetJsonCancellable(
            siteUrl: _site,
            path: '/search.json?q=test',
            apiKey: 'key',
            abortTrigger: Completer<void>().future,
          )
          .then<void>(
            (_) {},
            onError: (Object error) {
              failure = error;
            },
          ),
    );
    await tester.pump();
    expect(client.requests, hasLength(1));
    await tester.pump(const Duration(seconds: 11));
    expect(failure, isNull);
    await tester.pump(const Duration(seconds: 20));
    expect(
      failure,
      isA<SiteLookupException>().having(
        (error) => error.cause,
        'cause',
        isA<TimeoutException>(),
      ),
    );
  });

  test('a pre-cancelled search read never reaches HTTP', () async {
    final client = _SearchClient();
    final api = DiscourseApi(client: client);
    addTearDown(api.close);
    final abort = Completer<void>()..complete();
    await expectLater(
      api.pluginGetJsonCancellable(
        siteUrl: _site,
        path: '/search.json?q=test',
        apiKey: 'key',
        abortTrigger: abort.future,
      ),
      throwsA(
        isA<SiteLookupException>().having(
          (error) => error.cause,
          'cause',
          isA<http.RequestAbortedException>(),
        ),
      ),
    );
    expect(client.requests, isEmpty);
  });

  for (final action in ['clear', 'too short', 'account', 'dispose']) {
    testWidgets('$action aborts active search reads', (tester) async {
      final client = _SearchClient();
      final api = DiscourseApi(client: client);
      addTearDown(api.close);
      final lifecycle = SiteLifecycle();
      final controller = _controller(api, lifecycle: lifecycle)
        ..setScope(GlobalSearchScope.forum)
        ..setQuery('first');
      await tester.pump(const Duration(milliseconds: 10));
      expect(client.requests, hasLength(1));
      switch (action) {
        case 'clear':
          controller.setQuery('');
        case 'too short':
          controller.setQuery('a');
        case 'account':
          lifecycle.invalidate(_site);
          controller.configure(
            siteUrl: _site,
            capabilities: const GlobalSearchCapabilities(authenticated: true),
          );
        case 'dispose':
          controller.dispose();
      }
      await tester.pump();
      expect(client.requests.single.aborted, isTrue);
      if (action != 'dispose') {
        expect(controller.results, isEmpty);
        expect(controller.error, isNull);
        controller.dispose();
      }
    });
  }
}

GlobalSearchController _controller(
  DiscourseApi api, {
  bool chat = false,
  SiteLifecycle? lifecycle,
  GlobalSearchApi? searchApi,
  FakeApiCredentialReader? credentials,
  Duration debounceDuration = const Duration(milliseconds: 1),
}) =>
    GlobalSearchController(
      api: searchApi ?? GlobalSearchApi(transport: api),
      credentials:
          credentials ?? (FakeApiCredentialReader()..keys[_site] = 'key'),
      lifecycle: lifecycle ?? SiteLifecycle(),
      debounceDuration: debounceDuration,
    )..configure(
      siteUrl: _site,
      capabilities: GlobalSearchCapabilities(
        authenticated: true,
        username: 'mira',
        contributions: [if (chat) const ChatGlobalSearch()],
        enabledContributions: {if (chat) 'chat'},
      ),
    );

class _PendingCredentials extends FakeApiCredentialReader {
  final reads = <Completer<String?>>[];

  @override
  Future<String?> apiKeyFor(String siteUrl) {
    final read = Completer<String?>();
    reads.add(read);
    return read.future;
  }
}

Map<String, dynamic> _result(String title) => {
  'posts': [
    {'id': 1, 'topic_id': 42, 'post_number': 1, 'blurb': 'A result'},
  ],
  'topics': [
    {'id': 42, 'title': title, 'slug': 'result'},
  ],
};

class _SearchClient extends http.BaseClient {
  final requests = <_SearchRequest>[];

  /// Topic-row reads (`/filter.json`, `/t/`) that a search must not send;
  /// answered empty and recorded so tests can assert that none were sent.
  final rowLookups = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/filter.json' ||
        request.url.path.startsWith('/t/')) {
      rowLookups.add(request.url);
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
    }
    if (request.url.path == '/site/settings.json') {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode('{"chat_enabled":true,"chat_search_enabled":true}'),
        ),
        200,
      );
    }
    if (request.url.path == '/directory-columns.json') {
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
    }
    if (request.url.path == '/session/current.json') {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            '{"current_user":{"has_chat_enabled":true,"can_chat":true}}',
          ),
        ),
        200,
      );
    }
    final pending = _SearchRequest(request);
    requests.add(pending);
    return pending.response.future;
  }
}

class _SearchRequest {
  _SearchRequest(this.request) {
    if (request case http.Abortable(:final abortTrigger)) {
      unawaited(
        abortTrigger?.then((_) {
          aborted = true;
          if (!response.isCompleted) {
            response.completeError(http.RequestAbortedException(request.url));
          }
        }),
      );
    }
  }

  final http.BaseRequest request;
  final response = Completer<http.StreamedResponse>();
  bool aborted = false;
  String get term =>
      request.url.queryParameters['q'] ??
      request.url.queryParameters['term'] ??
      '';

  void complete(Map<String, dynamic> body) => response.complete(
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200),
  );
}

class _CountingLookupApi extends GlobalSearchApi {
  _CountingLookupApi(DiscourseApi api) : super(transport: api);
  int lookupStarts = 0;

  @override
  Future<List<GlobalSearchFilterChoice>> lookupChoices({
    required String siteUrl,
    required String? apiKey,
    String? clientId,
    required GlobalSearchFilter filter,
    required String term,
    GlobalSearchCapabilities capabilities = const GlobalSearchCapabilities(),
    Future<void>? abortTrigger,
  }) {
    lookupStarts++;
    return super.lookupChoices(
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
      filter: filter,
      term: term,
      capabilities: capabilities,
      abortTrigger: abortTrigger,
    );
  }
}
