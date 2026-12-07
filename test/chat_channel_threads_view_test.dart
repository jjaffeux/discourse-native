import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/plugin_ui_scope.dart';
import 'package:discourse_native/src/plugins/chat/chat_browse_skeleton.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_threads_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';
import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _user = DiscourseUser(id: 7, username: 'reader');
const _channelId = 9;
const _channel = ChatChannel(
  id: _channelId,
  title: 'Support',
  kind: ChatChannelKind.category,
  membership: ChatMembership(following: true),
  threadingEnabled: true,
);

void main() {
  testWidgets(
    'mobile channel Threads shows a skeleton while its first page loads',
    (tester) async {
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final shell = await _pumpMobileThreads(tester, threadGate: gate);
      final chat = shell.pluginSession.require(chatControllerService);
      expect(chat.channelThreadsLoading(_site, _channelId), isTrue);
      final skeleton = find.byType(ChatBrowseSkeleton);
      expect(skeleton, findsOneWidget);
      expect(find.byType(DSkeleton), findsWidgets);
      expect(find.byType(DSpinner), findsNothing);
      expect(find.text('Thread 1'), findsNothing);
      final bounds = tester.getRect(skeleton);
      final header = tester.getRect(
        find.byKey(const ValueKey('content-header')),
      );
      expect(bounds.top, greaterThanOrEqualTo(header.bottom));
      expect(bounds.height, greaterThan(300));
      expect(bounds.width, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(ChatBrowseSkeleton), findsNothing);
      expect(find.text('Thread 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final more in [false, true]) {
    testWidgets(
      'channel Threads keeps rows with a skeleton during ${more ? 'paging' : 'refresh'}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final firstPage = FakeDiscourseApi.chatChannelThreadPageKey(
          _channelId,
          0,
        );
        final pages = {
          firstPage: ChatThreadPage(threads: [_thread(1)], hasMore: more),
          FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 1):
              ChatThreadPage(threads: [_thread(2)]),
        };
        final api = _GatedThreadsApi(
          user: _user,
          chatChannelsBySite: {
            _site: const ChatChannels(public: [_channel]),
          },
          chatChannelThreadPagesByKey: pages,
        );
        if (more) api.heldOffset = 1;
        final pagingGate = more ? (api.pageGate = Completer<void>()) : null;
        final shell = await _pump(tester, api, settle: !more);
        final chat = shell.pluginSession.require(chatControllerService);
        if (!more) pages[firstPage] = ChatThreadPage(threads: [_thread(2)]);
        final gate = pagingGate ?? (api.pageGate = Completer<void>());
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        final loading = more
            ? Future<void>.value()
            : chat.loadChannelThreads(_site, _channelId, force: true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(chat.channelThreadsLoadingMore(_site, _channelId), isTrue);
        expect(find.text('Thread 1'), findsOneWidget);
        expect(find.text('Thread 2'), findsNothing);
        final skeleton = find.byType(ChatBrowseSkeleton);
        expect(skeleton, findsOneWidget);
        expect(tester.widget<ChatBrowseSkeleton>(skeleton).rows, 2);
        expect(
          tester.getRect(skeleton).top,
          greaterThan(tester.getRect(find.text('Thread 1')).bottom),
        );
        expect(find.byType(DSpinner), findsNothing);
        expect(tester.takeException(), isNull);

        gate.complete();
        await loading;
        await tester.pumpAndSettle();
        expect(find.byType(ChatBrowseSkeleton), findsNothing);
        expect(find.text('Thread 1'), more ? findsOneWidget : findsNothing);
        expect(find.text('Thread 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('empty channel refresh shows a skeleton instead of empty state', (
    tester,
  ) async {
    final api = _GatedThreadsApi(
      user: _user,
      chatChannelsBySite: {
        _site: const ChatChannels(public: [_channel]),
      },
      chatChannelThreadPagesByKey: {
        FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0):
            const ChatThreadPage(threads: []),
      },
    );
    final shell = await _pump(tester, api);
    final chat = shell.pluginSession.require(chatControllerService);
    final gate = api.pageGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final loading = chat.loadChannelThreads(_site, _channelId, force: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ChatBrowseSkeleton), findsOneWidget);
    expect(
      find.text('There are no active threads in this channel.'),
      findsNothing,
    );
    gate.complete();
    await loading;
    await tester.pumpAndSettle();
    expect(find.byType(ChatBrowseSkeleton), findsNothing);
    expect(
      find.text('There are no active threads in this channel.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed page waits for Try again instead of scrolling', (
    tester,
  ) async {
    final firstPage = FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0);
    final api = FakeDiscourseApi(
      user: _user,
      chatChannelsBySite: {
        _site: const ChatChannels(
          public: [
            ChatChannel(
              id: _channelId,
              title: 'Support',
              kind: ChatChannelKind.category,
              membership: ChatMembership(following: true),
              threadingEnabled: true,
            ),
          ],
        ),
      },
      chatChannelThreadPagesByKey: {
        firstPage: ChatThreadPage(
          threads: [for (var id = 1; id <= 20; id++) _thread(id)],
          hasMore: true,
        ),
      },
    );
    await _pump(tester, api);
    Iterable<int> offsets() =>
        api.chatChannelThreadPagesRequested.map((request) => request.offset);
    expect(offsets(), [0]);

    final list = find.byKey(
      const PageStorageKey<String>('chat-channel-$_channelId-threads'),
    );
    await tester.fling(list, const Offset(0, -6000), 6000);
    await tester.pumpAndSettle();
    for (var drag = 0; drag < 5; drag++) {
      await tester.drag(list, const Offset(0, 40));
      await tester.drag(list, const Offset(0, -40));
      await tester.pumpAndSettle();
    }

    expect(offsets(), [0, 20]);
    expect(find.text('Could not load this channel’s threads.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(offsets(), [0, 20, 20]);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('Try again after a failed refresh reloads the first page', (
    tester,
  ) async {
    final firstPage = FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0);
    final pages = {
      firstPage: ChatThreadPage(threads: [_thread(1)]),
    };
    final api = FakeDiscourseApi(
      user: _user,
      chatChannelsBySite: {
        _site: const ChatChannels(public: [_channel]),
      },
      chatChannelThreadPagesByKey: pages,
    );
    final controller = await _pump(tester, api);
    Iterable<int> offsets() =>
        api.chatChannelThreadPagesRequested.map((request) => request.offset);
    expect(offsets(), [0]);

    pages.remove(firstPage);
    await controller.pluginSession
        .require(chatShellService)
        .hydratePluginRoute(
          _site,
          ChatRoute.channelThreadsRouteId(_channelId),
          force: true,
        );
    await tester.pumpAndSettle();
    expect(offsets(), [0, 0]);
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Could not load this channel’s threads.'), findsOneWidget);

    pages[firstPage] = ChatThreadPage(threads: [_thread(2), _thread(1)]);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(offsets(), [0, 0, 0]);
    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Could not load this channel’s threads.'), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('reopening the list adds new threads behind the held rows', (
    tester,
  ) async {
    final firstPage = FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0);
    final pages = {
      firstPage: ChatThreadPage(threads: [_thread(1)], hasMore: true),
      FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 1): ChatThreadPage(
        threads: [_thread(2)],
      ),
    };
    final api = _GatedThreadsApi(
      user: _user,
      chatChannelsBySite: {
        _site: const ChatChannels(public: [_channel]),
      },
      chatChannelThreadPagesByKey: pages,
    );
    final controller = await _pump(tester, api);
    Iterable<int> offsets() =>
        api.chatChannelThreadPagesRequested.map((request) => request.offset);
    await tester.pumpAndSettle();
    expect(offsets(), [0, 1]);
    expect(find.text('Thread 2'), findsOneWidget);

    await _mount(tester, controller, shown: false);
    pages[firstPage] = ChatThreadPage(
      threads: [_thread(3), _thread(1)],
      hasMore: true,
    );
    final gate = api.pageGate = Completer<void>();
    await _mount(tester, controller);
    await tester.pump();

    expect(offsets(), [0, 1, 0]);
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Thread 3'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Thread 2'), findsOneWidget);
    expect(find.text('Thread 3'), findsOneWidget);
  });

  testWidgets('a failed refresh on reopening keeps the held rows quietly', (
    tester,
  ) async {
    final firstPage = FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0);
    final pages = {
      firstPage: ChatThreadPage(threads: [_thread(1)]),
    };
    final api = FakeDiscourseApi(
      user: _user,
      chatChannelsBySite: {
        _site: const ChatChannels(public: [_channel]),
      },
      chatChannelThreadPagesByKey: pages,
    );
    final controller = await _pump(tester, api);
    Iterable<int> offsets() =>
        api.chatChannelThreadPagesRequested.map((request) => request.offset);

    await _mount(tester, controller, shown: false);
    pages.remove(firstPage);
    await _mount(tester, controller);
    await tester.pumpAndSettle();

    expect(offsets(), [0, 0]);
    expect(find.text('Thread 1'), findsOneWidget);
    expect(find.text('Could not load this channel’s threads.'), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  group('on a narrow phone', () {
    testWidgets(
      'the Threads header fits its channel line at each phone text scale',
      (tester) async {
        for (final scale in [1.0, 2.0, 3.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _pumpMobileThreads(tester);

          expect(tester.takeException(), isNull);
          final header = tester.getRect(
            find.byKey(const ValueKey('content-header')),
          );
          final title = tester.getRect(find.text('Threads'));
          final channel = tester.getRect(find.text('Support'));
          // The app raises the mobile baseline before accessibility scaling.
          if (scale == 1) expect(header.height, greaterThan(shellHeaderHeight));
          final textTheme = AppTheme.light.textTheme;
          expect(
            title.height,
            greaterThanOrEqualTo(_mobileLine(textTheme.titleSmall!, scale) - 1),
          );
          expect(
            channel.height,
            greaterThanOrEqualTo(_mobileLine(textTheme.labelSmall!, scale) - 1),
          );
          expect(title.bottom, channel.top);
          expect(title.top, greaterThan(header.top));
          expect(channel.bottom, lessThan(header.bottom));
          expect(
            title.top - header.top,
            closeTo(header.bottom - channel.bottom, 1),
          );
          expect(
            tester.getRect(find.text('Thread 1')).top,
            greaterThan(header.bottom),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  });
}

ChatThread _thread(int id) => ChatThread(
  id: id,
  channelId: _channelId,
  status: 'open',
  replyCount: 1,
  title: 'Thread $id',
  originalMessage: ChatThreadOriginalMessage(
    id: id * 10,
    channelId: _channelId,
    author: const ChatMessageAuthor(id: 2, username: 'sam'),
    excerpt: 'Original $id',
  ),
);

/// The production mobile shell on a 320x720 phone, on a channel's threads.
Future<ShellController> _pumpMobileThreads(
  WidgetTester tester, {
  Completer<void>? threadGate,
}) async {
  final user = DiscourseUser(
    id: _user.id,
    username: _user.username,
    plugins: PluginData.none.withValue(
      chatCurrentUserDataKey,
      const ChatCurrentUser(hasChatEnabled: true, canDirectMessage: true),
    ),
  );
  final config = SiteConfig(
    plugins: PluginData.none.withValue(
      chatSettingsDataKey,
      const ChatSettings(chatEnabled: true, publicChannelsEnabled: true),
    ),
  );
  await pumpShell(
    tester,
    const Size(320, 720),
    instances: [
      instance(
        'meta.discourse.org',
        title: 'Meta',
      ).copyWith(user: user, config: config),
    ],
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    api: _GatedThreadsApi(
      user: user,
      totals: chatNotificationTotals(),
      siteConfigs: {_site: config},
      feeds: const {'/latest.json': []},
      chatChannelsBySite: {
        _site: const ChatChannels(
          public: [
            ChatChannel(
              id: _channelId,
              title: 'Support',
              kind: ChatChannelKind.category,
              membership: ChatMembership(following: true),
              threadingEnabled: true,
            ),
          ],
        ),
      },
      chatMessagesByKey: {
        FakeDiscourseApi.chatMessagesKey(_channelId): (
          messages: const <ChatMessage>[],
          canLoadMorePast: false,
          canLoadMoreFuture: false,
          targetMessageId: null,
        ),
      },
      chatChannelThreadPagesByKey: {
        FakeDiscourseApi.chatChannelThreadPageKey(_channelId, 0):
            ChatThreadPage(threads: [_thread(1)]),
      },
    )..pageGate = threadGate,
  );
  final shell = ShellScope.read(tester.element(find.byType(MainContent)));
  await shell.pluginSession.require(chatControllerService).loadChannels(_site);
  final chat = shell.pluginSession.require(chatShellService);
  expect(chat.openChannel(_channelId), isTrue);
  await tester.pumpAndSettle();
  expect(
    chat.openChannelThreads(siteUrl: _site, channelId: _channelId),
    isTrue,
  );
  if (threadGate == null) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(shell.currentContent?.id, ChatRoute.channelThreadsRouteId(_channelId));
  return shell;
}

Future<ShellController> _pump(
  WidgetTester tester,
  FakeDiscourseApi api, {
  bool settle = true,
}) async {
  final controller = ShellController(
    plugins: installedPlugins,
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: _user),
    ]),
    api: api,
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
  );
  addTearDown(controller.dispose);
  await controller.load();
  await controller.pluginSession
      .require(chatControllerService)
      .loadChannels(_site);
  await _mount(tester, controller);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return controller;
}

/// Mounts the threads list under [controller], or unmounts it while keeping
/// the controller's chat state.
Future<void> _mount(
  WidgetTester tester,
  ShellController controller, {
  bool shown = true,
}) => tester.pumpWidget(
  ShellScope(
    controller: controller,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: shown
              ? const ChatChannelThreadsView(
                  siteUrl: _site,
                  channelId: _channelId,
                )
              : const SizedBox.shrink(),
        ),
      ),
    ),
  ),
);

/// Holds channel thread pages behind [pageGate] while one is set, so a test
/// can look at the list while a refresh is in flight.
final class _GatedThreadsApi extends FakeDiscourseApi {
  _GatedThreadsApi({
    super.user,
    super.totals,
    super.siteConfigs,
    super.feeds,
    super.chatMessagesByKey,
    super.chatChannelsBySite,
    super.chatChannelThreadPagesByKey,
  });

  Completer<void>? pageGate;
  int? heldOffset;

  @override
  Future<ChatThreadPage> chatChannelThreads({
    required String siteUrl,
    required String apiKey,
    required int channelId,
    int offset = 0,
    int limit = ChatThreadPage.pageSize,
    String? clientId,
  }) async {
    final page = await super.chatChannelThreads(
      siteUrl: siteUrl,
      apiKey: apiKey,
      channelId: channelId,
      offset: offset,
      limit: limit,
      clientId: clientId,
    );
    if (pageGate case final held?
        when heldOffset == null || heldOffset == offset) {
      await held.future;
    }
    return page;
  }
}

/// The whole mobile line box at [scale], so clipped header text cannot pass.
double _mobileLine(TextStyle style, double scale) =>
    style.fontSize! *
    (DiscourseTypography.mobileBase / DiscourseTypography.base) *
    scale *
    style.height!;
