import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/shell/mobile_place_order_controller.dart';
import 'package:discourse_native/src/shell/mobile_shell.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' as fixture;
import 'support/badge_fixtures.dart';
import 'support/boards_fixture.dart' show boardFixtureJson;
import 'support/dock_panel.dart';
import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _user = DiscourseUser(id: 7, username: 'reader');

final class _TabApi extends FakeDiscourseApi {
  _TabApi()
    : super(
        user: _user,
        bookmarkList: const [],
        feedGates: {},
        feeds: const {
          '/latest.json': [],
          '/topics/private-messages/reader.json': [],
        },
      );

  final reads = <String>[];
  String? pendingPath;
  Completer<void>? readGate;

  Future<T> _read<T>(String path, Future<T> Function() response) async {
    reads.add(path);
    if (path == pendingPath) await readGate?.future;
    return response();
  }

  @override
  Future<CategoryLoadResult> loadCategories({
    required String siteUrl,
    String? apiKey,
    String? clientId,
    int page = 1,
  }) => _read(
    '/categories.json',
    () => super.loadCategories(
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
      page: page,
    ),
  );

  @override
  Future<BookmarkListPage> bookmarkListPage({
    required String siteUrl,
    required String apiKey,
    required String username,
    int page = 0,
    String? clientId,
  }) => _read(
    '/bookmarks.json',
    () => super.bookmarkListPage(
      siteUrl: siteUrl,
      apiKey: apiKey,
      username: username,
      page: page,
      clientId: clientId,
    ),
  );

  @override
  Future<Map<String, dynamic>> pluginGetJson({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) => _read(Uri.parse(path).path, () async {
    return switch (Uri.parse(path).path) {
      '/directory-columns.json' => {'directory_columns': <Object>[]},
      '/directory_items.json' => {
        'directory_items': <Object>[],
        'total_rows_directory_items': 0,
      },
      '/groups.json' => {'groups': <Object>[], 'total_rows_groups': 0},
      '/badges.json' => badgeCatalogWire,
      _ => super.pluginGetJson(
        siteUrl: siteUrl,
        path: path,
        apiKey: apiKey,
        clientId: clientId,
      ),
    };
  });
}

// Start on Topics with this destination in the recent slot.
Future<void> _rememberTab(String tab) async {
  final controller = MobilePlaceOrderController(_site, 'user:reader');
  await controller.remember(tab);
  controller.dispose();
}

void main() {
  testWidgets(
    'rapid tab taps share the selected pending request',
    (tester) async {
      for (final (tab, path) in [
        ('messages', '/topics/private-messages/reader.json'),
        ('destination/user-bookmarks', '/bookmarks.json'),
        ('destination/all-categories', '/categories.json'),
        ('destination/groups', '/groups.json'),
        ('destination/badges', '/badges.json'),
        ('users', '/directory_items.json'),
      ]) {
        final groups = tab == 'destination/groups';
        await _rememberTab(groups ? 'users' : tab);
        final api = _TabApi();
        await pumpShell(
          tester,
          phone,
          key: UniqueKey(),
          api: api,
          instances: [
            instance(
              'meta.discourse.org',
            ).copyWith(user: _user, config: const SiteConfig()),
          ],
          authenticator: FakeAuthenticator()..keys[_site] = 'key',
        );
        final shell = ShellScope.read(
          tester.element(find.byType(MobileForumRoot)),
        );
        expect(shell.mobileNavigation.tab.name, 'topics', reason: tab);
        if (groups) {
          await tester.tap(find.byKey(const ValueKey('mobile-mode-users')));
          await tester.pumpAndSettle();
        }
        final button = groups
            ? find.descendant(
                of: find.byKey(
                  const ValueKey('mobile-people-directory-switch'),
                ),
                matching: find.text('Groups'),
              )
            : find.byKey(ValueKey('mobile-mode-$tab'));
        expect(button.hitTestable(), findsOneWidget, reason: tab);
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        api.pendingPath = path;
        api.readGate = gate;
        api.feedGates[path] = gate;
        int requests() => path.contains('private-messages')
            ? api.feedPaths.where((value) => value == path).length
            : api.reads.where((value) => value == path).length;
        final before = requests();

        for (var tap = 0; tap < 6; tap++) {
          await tester.tap(button);
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(requests() - before, 1, reason: tab);
        gate.complete();
        await tester.pumpAndSettle();
        expect(requests() - before, 1, reason: tab);
        expect(shell.mobileNavigation.tab.name, groups ? 'users' : tab);
        if (groups) {
          expect(shell.currentContent?.groupRoute?.isDirectory, isTrue);
        }

        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(requests() - before, groups ? 1 : 2, reason: tab);
        api.pendingPath = null;
        api.readGate = null;
        api.feedGates.remove(path);
        expect(tester.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  const platforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  testWidgets(
    'account pages stay in the profile menu even after a prior visit',
    (tester) async {
      await _rememberTab('destination/summary');
      await fixture.pumpMobileShellFixture(tester);
      final dock = tester.widget<DMobileDock>(find.byType(DMobileDock));
      const accountPages = ['Summary', 'Activity', 'Preferences'];
      for (final name in accountPages) {
        expect(dock.places.map((place) => place.label), isNot(contains(name)));
      }
      await openDockPanel(tester);
      await tester.tap(
        find.byKey(DMobileDock.tileKey(const ValueKey('mobile-mode-profile'))),
      );
      await tester.pumpAndSettle();
      for (final name in accountPages) {
        expect(find.text(name), findsOneWidget);
      }
    },
    variant: platforms,
  );

  const upcoming = 'destination/events-upcoming';
  testWidgets(
    'rapid $upcoming taps do not reload the current page',
    (tester) => _expectNoReload(tester, upcoming),
    variant: platforms,
  );

  testWidgets('rapid taps do not reload the current mobile page', (
    tester,
  ) async {
    for (final tab in [
      'panel/chat',
      'destination/appearance',
      'destination/boards',
      'destination/dashboard',
      'destination/drafts',
    ]) {
      await _expectNoReload(tester, tab);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  }, variant: platforms);
}

Future<void> _expectNoReload(WidgetTester tester, String tab) async {
  late FakeDiscourseApi api;
  final shell = await fixture.pumpMobileShellFixture(
    tester,
    events: true,
    board: boardFixtureJson(),
    user: const DiscourseUser(id: 7, username: 'reader', staff: true),
    onApi: (value) => api = value,
  );
  if (tab == 'destination/drafts') {
    api.userDraftList = const [
      UserDraft(
        key: 'new_topic',
        sequence: 1,
        data: ComposerDraft(title: 'Draft topic', reply: 'Draft body'),
      ),
    ];
    await shell.draftList.load(shell.currentInstance!, refresh: true);
    await tester.pumpAndSettle();
  }
  await openDockPanel(tester);
  final key = ValueKey('mobile-mode-$tab');
  final tile = find.byKey(DMobileDock.tileKey(key));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
  final reveal = find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable();
  final button = find.byKey(key);
  final requests = [
    List.of(api.pluginReadPaths),
    api.chatChannelsRequested.length,
    api.userSummaryRequests.length,
    api.userActivityRequests.length,
    api.userDraftRequests.length,
    api.userPreferenceLoads.length,
  ];
  for (var tap = 0; tap < 6; tap++) {
    // Events folds the dock whenever the schedule opens.
    if (reveal.evaluate().isNotEmpty) {
      await tester.tap(reveal);
      await tester.pumpAndSettle();
    }
    expect(button.hitTestable(), findsOneWidget, reason: '$tab tap $tap');
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
  expect(
    [
      api.pluginReadPaths,
      api.chatChannelsRequested.length,
      api.userSummaryRequests.length,
      api.userActivityRequests.length,
      api.userDraftRequests.length,
      api.userPreferenceLoads.length,
    ],
    requests,
    reason: tab,
  );
  expect(tester.takeException(), isNull);
}
