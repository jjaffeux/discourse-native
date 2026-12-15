import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:discourse_native/src/app.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/badge_route.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/shell/directory_skeleton.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/shell/users_page.dart';
import 'package:discourse_native/src/ui/components/d_pull_to_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'mobile_shell_test.dart' show pumpMobileShellFixture;
import 'support/bundled_plugins.dart';
import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _team = 'https://team.discourse.org';
const _platforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});
final _handle = find.byKey(const ValueKey('sheet-drag-handle'));
final _latestRow = find.byKey(const ValueKey('topic-card-7'));

/// Widgets on the page rather than in the shell header, which names the
/// previous visit too.
Finder _onPage(bool Function(Widget widget) test, String description) =>
    find.byElementPredicate((element) {
      if (!test(element.widget)) return false;
      var inHeader = false;
      element.visitAncestorElements((ancestor) {
        inHeader = ancestor.widget.key == const ValueKey('mobile-header');
        return !inHeader;
      });
      return !inHeader;
    }, description: description);

bool _isText(Widget widget, String text) =>
    widget is Text && widget.data == text;

final _user = DiscourseUser(
  id: 7,
  username: 'reader',
  hidePresence: false,
  canCreateTopic: true,
  canSendPrivateMessages: true,
  plugins: PluginData.none.withValue(
    chatCurrentUserDataKey,
    const ChatCurrentUser(hasChatEnabled: true, canDirectMessage: true),
  ),
);

SiteConfig _config({String defaultHomepage = ''}) => SiteConfig(
  userStatusEnabled: true,
  defaultHomepage: defaultHomepage,
  plugins: PluginData.none.withValue(
    chatSettingsDataKey,
    const ChatSettings(chatEnabled: false),
  ),
);

final _trendingRow = find.byKey(const ValueKey('topic-card-9'));

/// A phone app with nothing saved for its forums, as on a fresh install or
/// after an older build, listening for tapped notifications on [opens]. Each
/// forum's homepage is Latest unless it is [defaultHomepage].
Future<({ShellController shell, FakeDiscourseApi api})> _launch(
  WidgetTester tester, {
  required StreamController<String> opens,
  List<String> sites = const [_site],
  Completer<void>? configGate,
  String defaultHomepage = '',
  FakeForumTabStore? forumTabs,
}) async {
  final config = _config(defaultHomepage: defaultHomepage);
  tester.view.physicalSize = phone;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  replaceEmojiCache(MockClient((_) async => http.Response('', 404)));
  final api = FakeDiscourseApi(
    user: _user,
    siteConfigs: {for (final site in sites) site: config},
    siteConfigGate: configGate,
    feeds: const {
      '/latest.json': [Topic(id: 7, title: 'Latest topic', slug: 'latest')],
      '/hot.json': [Topic(id: 9, title: 'Trending topic', slug: 'trending')],
    },
    topics: {42: topicPayload(id: 42, title: 'Notified topic')},
  );
  await tester.pumpWidget(
    DiscourseApp(
      store: FakeInstanceStore([
        for (final site in sites)
          instance(
            Uri.parse(site).host,
            title: Uri.parse(site).host,
          ).copyWith(user: _user, config: config),
      ]),
      api: api,
      authenticator: FakeAuthenticator()
        ..keys.addAll({for (final site in sites) site: 'key'}),
      drafts: FakeDraftStore(),
      forumTabs: forumTabs ?? FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      initialRootMode: ShellRootMode.forum,
      pluginManifest: bundledWidgetTestManifest,
      notificationOpenUrls: opens.stream,
    ),
  );
  final shell = tester.widget<ShellScope>(find.byType(ShellScope)).notifier!;
  return (shell: shell, api: api);
}

Future<TestGesture> _pullSheetDown(WidgetTester tester) async {
  final drag = await tester.startGesture(tester.getCenter(_handle.last));
  await drag.moveBy(const Offset(0, 20));
  await drag.moveBy(const Offset(0, 300));
  await tester.pump(const Duration(milliseconds: 16));
  return drag;
}

/// The share of the band a pulled-down sheet uncovers that is only the bare
/// window background, the colour of the gutter beside a page card.
Future<double> _bareShareAboveSheet(WidgetTester tester) async {
  final sheetTop = tester.getTopLeft(_handle.last).dy;
  final size = tester.view.physicalSize;
  return (await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(size.width.toInt(), size.height.toInt());
    try {
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      int at(int x, int y) => pixels.getUint32((y * image.width + x) * 4);
      final bare = at(2, 160);
      var samples = 0;
      var bareSamples = 0;
      for (var y = 100; y < sheetTop - 30; y += 6) {
        for (var x = 24; x < image.width - 24; x += 6) {
          samples++;
          if (at(x, y) == bare) bareSamples++;
        }
      }
      return samples == 0 ? 1.0 : bareSamples / samples;
    } finally {
      image.dispose();
      scene.dispose();
    }
  }))!;
}

ForumTabLocation _at(List<ContentRoute> stack) =>
    ForumTabLocation(rootDestinationId: stack.first.id, contentStack: stack);

/// A phone workspace as the previous launch saved it.
FakeForumTabStore _saved(List<ForumTabLocation?> visits, {String? place}) {
  final current =
      visits.last ?? _at([ContentRoute.topicList(TopicListMode.latest)]);
  final tab = ForumTab(
    id: 'saved-tab',
    rootDestinationId: current.rootDestinationId,
    contentStack: current.contentStack,
  );
  final workspace = ForumWorkspace(
    siteUrl: _site,
    accountIdentity: 'user:reader',
    tabs: [tab],
    activeTabId: tab.id,
    mobile: MobileNavigationState(
      place: place ?? 'topics',
      visits: visits,
      index: visits.length - 1,
    ),
  );
  return FakeForumTabStore([
    ForumWorkspace.tryFromJson(jsonDecode(jsonEncode(workspace)))!,
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.discourse.native/notification_opens');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => null));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets(
    'a push that launches the app before the site config answers still '
    'loads the Latest list it covers',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      expect(
        shell
            .mobileNavigation
            .previousLocation
            ?.contentStack
            .single
            .isTopicList,
        isTrue,
      );

      configGate.complete();
      await tester.pumpAndSettle();
      expect(
        api.feedPaths,
        contains('/latest.json'),
        reason: 'The list the topic covers is read while the topic shows.',
      );

      final drag = await _pullSheetDown(tester);
      expect(_latestRow, findsOneWidget);
      await drag.moveBy(const Offset(0, 200));
      await drag.up();
      await tester.pump();
      expect(_latestRow, findsOneWidget);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isTopicList, isTrue);
      expect(_latestRow, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('a push for another forum loads the Latest list it covers', (
    tester,
  ) async {
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      sites: const [_site, _team],
    );
    await tester.pumpAndSettle();
    expect(shell.currentInstance?.url, _site);
    final before = api.feedPaths.length;

    opens.add('$_team/t/notified/42/1');
    await tester.pumpAndSettle();
    expect(shell.currentInstance?.url, _team);
    expect(shell.currentContent?.topicId, 42);
    expect(
      api.feedPaths.sublist(before),
      contains('/latest.json'),
      reason: 'The list the topic covers is read while the topic shows.',
    );

    expect(shell.handleBack(), isTrue);
    await tester.pump();
    expect(_latestRow, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'a push that launches the app before the site config answers keeps the '
    'Trending homepage beneath the topic',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final store = FakeForumTabStore();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
        forumTabs: store,
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      final topic = shell.mobileNavigation.entryId;

      configGate.complete();
      await tester.pumpAndSettle();
      expect(api.feedPaths, contains('/hot.json'));
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(shell.currentContent?.topicId, 42);
      expect(shell.mobileNavigation.entryId, same(topic));
      expect(
        shell.mobileNavigation.previousLocation?.contentStack.single.id,
        'hot',
      );
      // Back on a wide window reads the tab's own history.
      expect(shell.activeTab!.backHistory.last.contentStack.single.id, 'hot');

      final drag = await _pullSheetDown(tester);
      expect(_trendingRow, findsOneWidget);
      await drag.moveBy(const Offset(0, 200));
      await drag.up();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(_latestRow, findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'the next launch restores the Trending homepage beneath a pushed topic',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final store = FakeForumTabStore();
      await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
        forumTabs: store,
      );
      await tester.pumpAndSettle();
      configGate.complete();
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      final relaunch = StreamController<String>();
      addTearDown(relaunch.close);
      final (:shell, :api) = await _launch(
        tester,
        opens: relaunch,
        defaultHomepage: 'hot',
        forumTabs: store,
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      expect(
        shell.mobileNavigation.previousLocation?.contentStack.single.id,
        'hot',
      );
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a push for another forum keeps its Trending homepage beneath the topic',
    (tester) async {
      final opens = StreamController<String>.broadcast(sync: true);
      addTearDown(opens.close);
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        sites: const [_site, _team],
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      final before = api.feedPaths.length;

      opens.add('$_team/t/notified/42/1');
      await tester.pumpAndSettle();
      expect(shell.currentInstance?.url, _team);
      expect(shell.currentContent?.topicId, 42);
      expect(api.feedPaths.sublist(before), ['/hot.json']);

      expect(shell.handleBack(), isTrue);
      await tester.pump();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a homepage uncovered before the site config answers waits for it and '
    'opens as Trending',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      expect(shell.handleBack(), isTrue);
      // The list waits on a loading skeleton, which never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shell.currentContent?.isTopicList, isTrue);
      expect(api.feedPaths, isEmpty);

      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(api.feedPaths, ['/hot.json']);

      expect(shell.handleForward(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      expect(
        shell.mobileNavigation.previousLocation?.contentStack.single.id,
        'hot',
      );
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a page opened from the dock before the site config answers leaves the '
    'Trending homepage beneath the topic',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      shell.selectDestination(
        shell.currentInstance!.sections
            .expand((section) => section.destinations)
            .firstWhere((destination) => destination.id == 'users'),
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'users');

      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final pushed in [true, false]) {
    testWidgets(
      'Topics chosen while the homepage waits for the site config stays '
      'Latest${pushed ? ' after a push' : ''}',
      (tester) async {
        final opens = StreamController<String>();
        addTearDown(opens.close);
        if (pushed) opens.add('$_site/t/notified/42/1');
        final configGate = Completer<void>();
        final (:shell, :api) = await _launch(
          tester,
          opens: opens,
          configGate: configGate,
          defaultHomepage: 'hot',
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        if (pushed) {
          expect(shell.handleBack(), isTrue);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }
        shell.selectDestination(shell.currentInstance!.defaultDestination);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(_latestRow, findsOneWidget);

        configGate.complete();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'latest');
        expect(_latestRow, findsOneWidget);
        expect(api.feedPaths, isNot(contains('/hot.json')));
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets(
    'refreshing the homepage while it waits for the site config opens '
    'Trending',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final refreshed = shell.refreshCurrentTab();
      await tester.pump();
      expect(api.feedPaths, isEmpty);
      configGate.complete();
      await refreshed;
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('a push for Latest before the site config answers keeps Latest', (
    tester,
  ) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    opens.add('$_site/latest');
    final configGate = Completer<void>();
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(_latestRow, findsOneWidget);
    expect(api.feedPaths, isNot(contains('/hot.json')));
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  for (final released in [false, true]) {
    testWidgets(
      'a back swipe ${released ? 'settling' : 'in progress'} from a pushed '
      'badge when the site config answers lands on Trending',
      (tester) async {
        final opens = StreamController<String>();
        addTearDown(opens.close);
        opens.add('$_site/badges/1/first');
        final configGate = Completer<void>();
        final (:shell, :api) = await _launch(
          tester,
          opens: opens,
          configGate: configGate,
          defaultHomepage: 'hot',
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(shell.mobileNavigation.canGoBack, isTrue);
        final drag = await tester.startGesture(const Offset(150, 400));
        await drag.moveBy(const Offset(20, 0));
        await drag.moveBy(const Offset(120, 0));
        await tester.pump(const Duration(milliseconds: 16));
        if (released) {
          await drag.up();
          await tester.pump(const Duration(milliseconds: 16));
        }

        configGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        if (!released) {
          await drag.moveBy(const Offset(60, 0));
          await drag.up();
        }
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'hot');
        expect(_trendingRow, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets(
    'refreshing a pushed topic while the homepage waits reads no Latest',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 42);

      await shell.refreshCurrentTab();
      await tester.pumpAndSettle();
      expect(api.feedPaths, isEmpty);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(api.feedPaths, ['/hot.json']);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a topic reader reconciling its visit while the homepage waits reads no '
    'Latest',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      final reader = shell.createTopicReader(
        shell.focusedTabContext,
        shell.currentContent!,
      );
      addTearDown(reader.close);

      await tester.runAsync(reader.reconcileVisit);
      await tester.pump();
      expect(api.feedPaths, isEmpty);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(api.feedPaths, ['/hot.json']);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'Latest chosen as the list mode while the homepage waits stays Latest',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // What the feed menu's Latest item does.
      await shell.selectTopicListMode(TopicListMode.latest);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_latestRow, findsOneWidget);

      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(_latestRow, findsOneWidget);
      expect(api.feedPaths, isNot(contains('/hot.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets("the waiting list's own refresh reads no Latest", (tester) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    final configGate = Completer<void>();
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // What the list's Refresh accessibility action runs.
    await tester.runAsync(
      tester
          .widget<DPullToRefresh>(find.byType(DPullToRefresh).first)
          .onRefresh!,
    );
    await tester.pump();
    expect(api.feedPaths, isEmpty);
    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'hot');
    expect(api.feedPaths, ['/hot.json']);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'resuming a new-topic draft while the homepage waits reads no Latest',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      unawaited(
        shell.resumeDraft(
          _site,
          const UserDraft(
            key: 'new_topic_saved',
            sequence: 1,
            data: ComposerDraft(reply: 'Body text here', title: 'A title'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(api.feedPaths, isEmpty);
      expect(_latestRow, findsNothing);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(api.feedPaths, ['/hot.json']);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a topic created while the homepage waits reads no Latest beneath it',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(shell.openNewTopicFromSidebar);
      await tester.pump(const Duration(seconds: 1));
      final composer = shell.visibleComposer!;
      composer.title.text = 'A brand new topic title';
      composer.text.text = 'A body that is long enough to be accepted here.';

      await tester.runAsync(shell.submitComposer);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(shell.currentContent?.isTopic, isTrue);
      expect(api.feedPaths, isEmpty);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(api.feedPaths, ['/hot.json']);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'Latest opened over a pushed topic does not fill the homepage waiting '
    'beneath',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => shell.openInAppLink('$_site/latest'));
      await tester.pumpAndSettle();
      expect(_latestRow, findsOneWidget);
      expect(api.feedPaths, ['/latest.json']);

      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shell.contentStack.single.id, 'latest');
      expect(_latestRow, findsNothing);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(_trendingRow, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'a saved Latest bookmark opened while the homepage waits stays Latest',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final opened = await tester.runAsync(
        () => shell.openDestinationRoute(
          ContentRoute.topicList(TopicListMode.latest),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(opened, TabOpenResult.opened);
      expect(_latestRow, findsOneWidget);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(_latestRow, findsOneWidget);
      expect(api.feedPaths, isNot(contains('/hot.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'the forum mark while the homepage waits opens Latest and keeps it',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      shell.openMobileHome();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_latestRow, findsOneWidget);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(api.feedPaths, isNot(contains('/hot.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'Latest chosen while the homepage waits draws a Latest feed already '
    'loaded',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => shell.openInAppLink('$_site/latest'));
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_latestRow, findsNothing);

      unawaited(shell.selectTopicListMode(TopicListMode.latest));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_latestRow, findsOneWidget);
      expect(api.feedPaths, ['/latest.json']);
      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('a live new topic draws no banner over the waiting homepage', (
    tester,
  ) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    opens.add('$_site/t/notified/42/1');
    final configGate = Completer<void>();
    final (:shell, api: _) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pumpAndSettle();
    expect(shell.handleBack(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    for (final tracker in FakeSiteTracker.built.where(
      (tracker) => tracker.siteUrl == _site,
    )) {
      tracker.deliver({
        'topic_id': 77,
        'message_type': 'new_topic',
        'payload': {
          'category_id': 1,
          'highest_post_number': 1,
          'last_read_post_number': null,
          'created_in_new_period': true,
        },
      });
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(shell.incomingCount('latest'), greaterThan(0));
    expect(find.byKey(const ValueKey('incoming-topics-button')), findsNothing);
    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'hot');
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'the same page pushed twice before the site config keeps Trending '
    'beneath it',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/about');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pumpAndSettle();
      final page = shell.currentContent?.id;
      opens.add('$_site/about');
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, page);

      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('an empty filter on the waiting homepage chooses no list', (
    tester,
  ) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    final configGate = Completer<void>();
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.runAsync(() => shell.applyTopicListFilterQuery(''));
    await tester.pump();
    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'hot');
    expect(api.feedPaths, isNot(contains('/latest.json')));
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('a Latest link over the waiting homepage reads Latest at once', (
    tester,
  ) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    final configGate = Completer<void>();
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.runAsync(() => shell.openInAppLink('$_site/latest'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_latestRow, findsOneWidget);
    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(api.feedPaths, isNot(contains('/hot.json')));
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'a back swipe toward the waiting homepage draws no Latest another page '
    'loaded',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/u/reader/messages');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => shell.openInAppLink('$_site/latest'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shell.handleBack(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shell.currentContent?.id, 'messages');

      final drag = await tester.startGesture(const Offset(150, 400));
      await drag.moveBy(const Offset(20, 0));
      await drag.moveBy(const Offset(120, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        find.text('Latest topic'),
        findsNothing,
        reason: 'The page beneath stands for Trending, not Latest.',
      );
      await drag.up();
      configGate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('an empty search on the waiting homepage chooses no list', (
    tester,
  ) async {
    final opens = StreamController<String>();
    addTearDown(opens.close);
    opens.add('$_site/t/notified/42/1');
    final configGate = Completer<void>();
    final (:shell, :api) = await _launch(
      tester,
      opens: opens,
      configGate: configGate,
      defaultHomepage: 'hot',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(shell.handleBack(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey('mobile-search-button')).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.showKeyboard(find.byKey(ForumSearch.inputKey).first);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_latestRow, findsNothing);

    configGate.complete();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'hot');
    expect(api.feedPaths, isNot(contains('/latest.json')));
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'an empty search over two topics on the waiting homepage shows that list',
    (tester) async {
      final opens = StreamController<String>();
      addTearDown(opens.close);
      opens.add('$_site/t/notified/42/1');
      final configGate = Completer<void>();
      final (:shell, :api) = await _launch(
        tester,
        opens: opens,
        configGate: configGate,
        defaultHomepage: 'hot',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => shell.openInAppLink('$_site/t/linked/43'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      shell.search.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.showKeyboard(find.byKey(ForumSearch.inputKey).first);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shell.currentContent?.isTopic, isFalse);

      configGate.complete();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'hot');
      expect(api.feedPaths, isNot(contains('/latest.json')));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  group('a topic opened by the push that launched the app', () {
    final latest = ContentRoute.topicList(TopicListMode.latest);
    final topic = ContentRoute.topic(
      topicId: 7,
      slug: 'shared',
      title: 'Shared topic card',
    );
    final users = ContentRoute.fromDestination(
      const SidebarDestination(id: 'users', label: 'Users', icon: DIcons.users),
    );
    final badges = ContentRoute.badges(const BadgeRoute.directory());
    final categories = ContentRoute.allCategories();

    Finder directory(DirectorySkeletonKind kind, String live) => _onPage(
      (widget) =>
          widget is DirectorySkeleton && widget.kind == kind ||
          _isText(widget, live),
      'the $kind directory',
    );

    final cases = <String, (FakeForumTabStore Function(), Finder, String?)>{
      // A list kept in the tab is drawn live beneath the topic; this guards
      // that path rather than the rebuilt one.
      'Latest': (
        () => _saved([
          _at([latest]),
        ]),
        _latestRow,
        latest.id,
      ),
      // These were never painted before the notification covered them.
      'a topic': (
        () => _saved([
          _at([latest]),
          _at([latest, topic]),
        ]),
        _onPage(
          (widget) =>
              widget is TopicLoadingSkeleton ||
              _isText(widget, 'Shared topic card'),
          'topic 7',
        ),
        topic.id,
      ),
      'Users': (
        () => _saved([
          _at([users]),
        ], place: 'users'),
        directory(DirectorySkeletonKind.users, 'Filter users'),
        users.id,
      ),
      'Badges': (
        () => _saved([
          _at([badges]),
        ], place: 'destination/badges'),
        directory(DirectorySkeletonKind.badges, 'All badges'),
        badges.id,
      ),
      'Categories': (
        () => _saved([
          _at([categories]),
        ]),
        directory(DirectorySkeletonKind.categories, 'Categories'),
        categories.id,
      ),
      'the Chat list': (
        () => _saved([null], place: 'panel/chat'),
        _onPage((widget) => _isText(widget, 'Direct messages'), 'Chat list'),
        null,
      ),
    };

    for (final MapEntry(key: name, value: (store, page, id)) in cases.entries) {
      testWidgets('shows $name behind it while it is pulled down', (
        tester,
      ) async {
        final opens = StreamController<String>();
        addTearDown(opens.close);
        opens.add('$_site/t/notified/8/1');
        final shell = await pumpMobileShellFixture(
          tester,
          forumTabs: store(),
          notificationOpenUrls: opens.stream,
          onApi: (api) =>
              api.topics[8] = topicPayload(id: 8, title: 'Notified topic'),
        );
        expect(shell.currentContent?.topicId, 8);
        expect(shell.mobileNavigation.previousEntryId, isNotNull);

        final drag = await _pullSheetDown(tester);
        expect(shell.currentContent?.topicId, 8);
        expect(
          page,
          findsWidgets,
          reason: 'The pulled-down topic uncovers $name.',
        );
        expect(
          await _bareShareAboveSheet(tester),
          lessThan(.5),
          reason: 'The band above the sheet is a page, not the bare window.',
        );
        await drag.moveBy(const Offset(0, 200));
        await drag.up();
        await tester.pump(const Duration(milliseconds: 120));
        expect(shell.currentContent?.topicId, 8);
        expect(page, findsWidgets, reason: 'Dismissing still shows $name.');
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, id);
        expect(page, findsWidgets);
        expect(tester.takeException(), isNull);
      }, variant: _platforms);
    }

    // Reduced motion keeps the page beneath a pulled sheet at rest, so what
    // stands in for it must sit exactly where the page settles.
    for (final (name, store, standIn, settled) in [
      (
        'the Chat list',
        () => _saved([null], place: 'panel/chat'),
        cases['the Chat list']!.$2,
        cases['the Chat list']!.$2,
      ),
      (
        'Users',
        () => _saved([
          _at([users]),
        ], place: 'users'),
        find.byWidgetPredicate(
          (widget) =>
              widget is DirectorySkeleton &&
              widget.kind == DirectorySkeletonKind.users,
        ),
        find.byType(UsersPage),
      ),
    ]) {
      testWidgets('uncovers $name where it rests', (tester) async {
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final opens = StreamController<String>();
        addTearDown(opens.close);
        opens.add('$_site/t/notified/8/1');
        final shell = await pumpMobileShellFixture(
          tester,
          forumTabs: store(),
          notificationOpenUrls: opens.stream,
          onApi: (api) =>
              api.topics[8] = topicPayload(id: 8, title: 'Notified topic'),
        );
        expect(shell.currentContent?.topicId, 8);

        final drag = await _pullSheetDown(tester);
        final pulled = tester.getTopLeft(standIn.first);
        await drag.moveBy(const Offset(0, 200));
        await drag.up();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.topicId, isNot(8));
        expect(tester.getTopLeft(settled.first), pulled);
        expect(tester.takeException(), isNull);
      }, variant: _platforms);
    }
  });
}
