import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/user_directory.dart';
import 'package:discourse_native/src/shell/forum_tab_scope.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/users_page.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/users_directory_fixture.dart';

const _site = 'https://users.example';
const _users = ContentRoute(
  destination: PageDestination(CorePage.users),
  title: 'Users',
  icon: DIcons.users,
);

void main() {
  setUpAll(() async {
    if (const String.fromEnvironment('USERS_EVIDENCE_DIR').isNotEmpty) {
      await (FontLoader(
        'UsersReview',
      )..addFont(rootBundle.load('assets/fonts/OpenSans.ttf'))).load();
    }
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Users host refresh reloads current directory columns', (
    tester,
  ) async {
    final api = _DirectoryApi();
    final shell = ShellController(
      instanceStore: FakeInstanceStore([instance('users.example')]),
      api: api,
      authenticator: FakeAuthenticator(),
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updateStore: FakeUpdateStore(),
    );
    addTearDown(shell.dispose);
    await shell.load();
    shell.pushContent(_users);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.forBrightness(Brightness.light),
        home: Material(
          child: ShellScope(
            controller: shell,
            child: const UsersDirectoryHost(siteUrl: _site),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<UsersPage>(find.byType(UsersPage)).data.columns.single.id,
      1,
    );
    api.customColumn = true;
    await tester.widget<UsersPage>(find.byType(UsersPage)).onRefresh!();
    await tester.pumpAndSettle();
    expect(
      tester.widget<UsersPage>(find.byType(UsersPage)).data.columns.single.id,
      14,
    );
    final rows = api.pluginReadPaths.where(
      (path) => path.startsWith('/directory_items.json'),
    );
    expect(Uri.parse(rows.last).queryParameters['user_field_ids'], '42');
    expect(
      api.pluginReadPaths.where((path) => path == '/directory-columns.json'),
      hasLength(2),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone directory shows names, handles and the sorted statistic', (
    tester,
  ) async {
    await pumpUsersDirectoryFixture(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
      totalRows: 10,
    );
    await tester.pumpAndSettle();
    final users = find.byType(UsersPage);
    expect(find.text('Community Member 1', findRichText: true), findsOneWidget);
    expect(find.text('@member_1', findRichText: true), findsOneWidget);
    expect(find.byType(DChartBar), findsWidgets);
    final sort = find.byKey(const ValueKey('users-sort'));
    await tester.ensureVisible(sort);
    await tester.tap(sort);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Username').last);
    await tester.pumpAndSettle();
    expect(tester.widget<UsersPage>(users).data.query.order, 'username');
    expect(find.byType(DChartBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone directory ranks ascending filtered rows against all users',
    (tester) async {
      final fixture = await pumpUsersDirectoryFixture(
        tester,
        size: const Size(393, 852),
        platform: TargetPlatform.iOS,
        totalRows: 300,
      );
      await tester.pumpAndSettle();
      UsersPage page() => tester.widget<UsersPage>(find.byType(UsersPage));
      Iterable<Uri> peakRequests() => fixture.api.reads
          .map(Uri.parse)
          .where((uri) => uri.queryParameters['limit'] == '1');

      page().onSearchChanged!('first');
      page().onSortChanged!('likes_given', true);
      await tester.pumpAndSettle();

      final lookup = peakRequests().single;
      expect(lookup.queryParameters, {
        'limit': '1',
        'order': 'likes_given',
        'period': 'weekly',
      });
      final bars = tester.widgetList<DChartBar>(find.byType(DChartBar));
      expect(bars.first.fraction, closeTo(1 / 300, 0.00001));

      page().onSearchChanged!('second');
      await tester.pumpAndSettle();
      expect(page().data.query.search, 'second');
      expect(peakRequests(), hasLength(1));
      expect(
        tester.widgetList<DChartBar>(find.byType(DChartBar)).first.fraction,
        closeTo(1 / 300, 0.00001),
      );
    },
  );

  testWidgets('Users retries a failed next page and keeps the loaded rows', (
    tester,
  ) async {
    var failNextPage = true;
    final fixture = await pumpUsersDirectoryFixture(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
      totalRows: usersDirectoryPageSize + 1,
      beforeRead: (path) async {
        if (Uri.parse(path).queryParameters['page'] == '1' && failNextPage) {
          failNextPage = false;
          throw StateError('The next page is temporarily unavailable');
        }
      },
    );
    await tester.pumpAndSettle();
    final users = find.byType(UsersPage);
    List<int> rowIds() => [
      for (final item in tester.widget<UsersPage>(users).data.items) item.id,
    ];
    List<String?> pageRequests() => [
      for (final path in fixture.api.reads)
        if (Uri.parse(path) case final uri
            when uri.path == '/directory_items.json')
          uri.queryParameters['page'],
    ];
    final firstPage = rowIds();
    expect(firstPage, hasLength(usersDirectoryPageSize));
    final position = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    expect(pageRequests(), [null, '1']);
    expect(rowIds(), firstPage);
    final error = find.text("Couldn't load more users.");
    expect(error, findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(pageRequests(), [null, '1', '1']);
    expect(rowIds(), [...firstPage, firstPage.last + 1]);
    expect(error, findsNothing);
  });

  testWidgets('Users shows a failed refresh while keeping the loaded rows', (
    tester,
  ) async {
    var failRefresh = false;
    final pageRequests = <String?>[];
    final fixture = await pumpUsersDirectoryFixture(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
      totalRows: 2 * usersDirectoryPageSize + 1,
      beforeRead: (path) async {
        final uri = Uri.parse(path);
        if (uri.path != '/directory_items.json') return;
        final page = uri.queryParameters['page'];
        pageRequests.add(page);
        if (failRefresh && page == null) {
          failRefresh = false;
          throw StateError('The directory refresh is temporarily unavailable');
        }
      },
    );
    await tester.pumpAndSettle();
    final finder = find.byType(UsersPage);
    List<UserDirectoryItem> rows() =>
        tester.widget<UsersPage>(finder).data.items;
    final loadedRows = rows();
    expect(loadedRows.length, greaterThanOrEqualTo(usersDirectoryPageSize));
    expect(loadedRows.length, lessThan(2 * usersDirectoryPageSize + 1));

    pageRequests.clear();
    failRefresh = true;
    await fixture.shell.refreshCurrentTab();
    await tester.pumpAndSettle();

    expect(pageRequests, [null]);
    final error = find.text("Couldn't load the user directory.");
    expect(error, findsOneWidget);
    expect(rows(), loadedRows);
    final position = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(pageRequests, [null]);
    expect(error, findsOneWidget);
    position.jumpTo(0);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(pageRequests.take(2), [null, null]);
    expect(
      rows().take(usersDirectoryPageSize).map((item) => item.id),
      loadedRows.take(usersDirectoryPageSize).map((item) => item.id),
    );
    expect(error, findsNothing);
  });

  testWidgets('unfocused displayed Users pane owns its search', (tester) async {
    final api = _DirectoryApi();
    final shell = ShellController(
      instanceStore: FakeInstanceStore([instance('users.example')]),
      api: api,
      authenticator: FakeAuthenticator(),
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updateStore: FakeUpdateStore(),
    );
    addTearDown(shell.dispose);
    await shell.load();
    shell.desktopTopicTabs = true;
    shell.pushContent(_users);
    final mainId = shell.activeTabId!;
    shell.createTab(panel: ForumPanel.secondary);
    shell.pushContent(_users);
    final secondaryId = shell.activeTabId!;
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final capture = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: MaterialApp(
          theme: AppTheme.forBrightness(
            Brightness.light,
            fontFamily: 'UsersReview',
          ),
          home: Material(
            child: ShellScope(
              controller: shell,
              child: Row(
                children: [
                  for (final (id, panel) in [
                    (mainId, ForumPanel.main),
                    (secondaryId, ForumPanel.secondary),
                  ])
                    Expanded(
                      child: ForumTabScope(
                        tabId: id,
                        panel: panel,
                        child: UsersDirectoryHost(
                          key: ValueKey(id),
                          siteUrl: _site,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pane = find.byKey(ValueKey(mainId));
    final search = find.descendant(
      of: pane,
      matching: find.byKey(const ValueKey('users-search')),
    );
    await tester.enterText(search, 'sam');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(shell.activeTabId, secondaryId);
    expect(shell.search.usersQueryFor(_site, mainId).search, 'sam');
    expect(shell.search.usersQueryFor(_site, secondaryId).search, isEmpty);
    final pages = tester.widgetList<UsersPage>(find.byType(UsersPage)).toList();
    expect(pages[0].data.query.search, 'sam');
    expect(pages[1].data.query.search, isEmpty);
    final held = pages.first;
    held.onPeriodChanged!(UserDirectoryPeriod.monthly);
    held.onGroupChanged!('design');
    held.onSortChanged!('username', true);
    await tester.pumpAndSettle();
    final first = shell.tabContext(mainId);
    const selected = UserDirectoryQuery(
      search: 'sam',
      period: UserDirectoryPeriod.monthly,
      group: 'design',
      order: 'username',
      ascending: true,
    );
    expect(first.usersQuery, selected);
    expect(
      shell.tabContext(secondaryId).usersQuery,
      const UserDirectoryQuery(),
    );
    final secondSearch = find.descendant(
      of: find.byKey(ValueKey(secondaryId)),
      matching: find.byKey(const ValueKey('users-search')),
    );
    await tester.enterText(secondSearch, 'hawk');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(first.usersQuery, selected);
    expect(shell.tabContext(secondaryId).usersQuery.search, 'hawk');
    await tester.tap(
      find.descendant(
        of: pane,
        matching: find.byKey(const ValueKey('users-period-filter')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    expect(first.usersQuery.period, UserDirectoryPeriod.yearly);
    expect(
      shell.tabContext(secondaryId).usersQuery.period,
      UserDirectoryPeriod.weekly,
    );
    expect(shell.activeTabId, secondaryId);
    const evidence = String.fromEnvironment('USERS_EVIDENCE_DIR');
    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final pixels = await boundary.toImage();
        final bytes = await pixels.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$evidence/two-users-panes.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        pixels.dispose();
      });
    }
    final requests = api.pluginReadPaths.length;
    final visible = tester.widget<UsersPage>(
      find.descendant(of: pane, matching: find.byType(UsersPage)),
    );
    shell.closeTab(mainId);
    visible.onSearchChanged!('retired');
    visible.onPeriodChanged!(UserDirectoryPeriod.daily);
    await tester.pumpAndSettle();
    expect(shell.search.usersQueryFor(_site, mainId).search, 'sam');
    expect(api.pluginReadPaths.length, requests);
    expect(shell.reopenClosedTab(mainId), isTrue);
    await tester.pumpAndSettle();
    expect(shell.tabContext(mainId).usersQuery.search, 'sam');
    expect(
      shell.tabContext(mainId).usersQuery.period,
      UserDirectoryPeriod.yearly,
    );
    final retiredRoute = tester.widget<UsersPage>(
      find.descendant(of: pane, matching: find.byType(UsersPage)),
    );
    shell.pushContent(ContentRoute.allCategories());
    retiredRoute.onSearchChanged!('wrong route');
    expect(shell.search.usersQueryFor(_site, mainId).search, 'sam');
    shell.lifecycle.invalidate(_site);
    retiredRoute.onSortChanged!('likes_received', false);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _DirectoryApi extends FakeDiscourseApi {
  bool customColumn = false;
  @override
  Future<Map<String, dynamic>> pluginGetJson({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) async {
    pluginReadPaths.add(path);
    final uri = Uri.parse(path);
    if (uri.path == '/directory-columns.json') {
      return {
        'directory_columns': [
          if (customColumn)
            {
              'id': 14,
              'name': 'GitHub Username',
              'type': 'user_field',
              'user_field_id': 42,
            }
          else
            {
              'id': 1,
              'name': 'likes_received',
              'type': 'automatic',
              'position': 1,
            },
        ],
      };
    }
    if (uri.path == '/groups/search.json') {
      return {
        'groups': [
          {'name': 'design'},
        ],
      };
    }
    if (uri.path == '/directory_items.json') {
      return {
        'directory_items': [
          {
            'id': 1,
            'user': {
              'id': 1,
              'username': uri.queryParameters['name'] ?? 'reader',
            },
            'likes_received': 20,
          },
        ],
        'meta': {'total_rows_directory_items': 1},
      };
    }
    return super.pluginGetJson(
      siteUrl: siteUrl,
      path: path,
      apiKey: apiKey,
      clientId: clientId,
    );
  }
}
