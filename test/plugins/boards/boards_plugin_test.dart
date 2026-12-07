import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_plugin_test.dart';
import 'package:discourse_native/discourse_ui.dart' show DButton;
import 'package:discourse_native/src/plugins/boards/boards_controller.dart';
import 'package:discourse_native/src/plugins/boards/boards_data.dart';
import 'package:discourse_native/src/plugins/boards/boards_module.dart';
import 'package:discourse_native/src/plugins/boards/boards_navigation.dart';
import 'package:discourse_native/src/plugins/boards/boards_plugin.dart';
import 'package:discourse_native/src/shell/content_page_contract.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/boards_fixture.dart';

void main() {
  test(
    'Boards schema is owned by its independently installable plugin',
    () async {
      final installed = PluginInstaller.install(
        const PluginManifest([boardsModule]),
      );
      addTearDown(installed.close);
      final json = <String, dynamic>{
        'id': 500,
        'title': 'Search',
        'board_memberships': [
          {
            'board_id': 1,
            'board_name': 'Roadmap',
            'cards': [
              {'card_id': 101, 'column_title': 'Backlog'},
            ],
          },
        ],
      };
      expect(
        installed.models
            .topicSummary(json, boardsSite)
            .plugins
            .get(boardsMembershipKey)!
            .values
            .single
            .cardId,
        101,
      );
      expect(
        const DiscourseModelCodec.core()
            .topicSummary(json, boardsSite)
            .plugins
            .get(boardsMembershipKey),
        isNull,
      );
      expect(installed.descriptors.single.dependencies, isEmpty);
      expect(installed.descriptors.single.routeNamespaces, {'boards'});
    },
  );
  for (final (label, boardCount, cardCount, expectedRoute) in [
    ('one board', 1, 1, 'boards/1/cards/101'),
    ('multiple cards on one board', 1, 2, 'boards/1/cards/101'),
    ('multiple boards', 2, 1, null),
  ]) {
    testWidgets('topic header navigation with $label needs no lookup', (
      tester,
    ) async {
      final fixture = BoardsFixture();
      addTearDown(fixture.dispose);
      final host = await PluginHostHarness.open(
        transport: fixture.transport,
        manifest: const PluginManifest([boardsModule]),
        sites: [
          PluginHostSite(
            url: boardsSite,
            apiKey: 'key',
            user: const PluginHostUser(id: 2, username: 'lee'),
            config: fixture.config,
          ),
        ],
      );
      addTearDown(host.close);
      final installed = PluginInstaller.install(
        const PluginManifest([boardsModule]),
      );
      addTearDown(installed.close);
      final topic = installed.models.topic({
        'id': 500,
        'title': 'Search',
        'board_memberships': [
          for (var board = 1; board <= boardCount; board++)
            {
              'board_id': board,
              'board_name': 'Board $board',
              'cards': [
                for (var card = 1; card <= cardCount; card++)
                  {'card_id': 100 + card, 'column_title': 'Column $card'},
              ],
            },
        ],
      }, boardsSite).detail;
      late TopicPropertyHeaderAction action;
      late BuildContext actionContext;
      await tester.pumpWidget(
        host.scope(
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  final section = const BoardsPlugin()
                      .topicProperties(
                        PluginUiScope.contextFor(context, boardsPluginId),
                        boardsSite,
                        topic,
                      )
                      .single;
                  action = section.compactAction!;
                  actionContext = context;
                  return action.icon;
                },
              ),
            ),
          ),
        ),
      );
      final requestsBefore = fixture.transport.requests.length;
      final routeBefore = host.currentContent;
      final button = find.byWidgetPredicate(
        (widget) => widget is DIcon && widget.icon == boardsIcon,
      );
      expect(button, findsOneWidget);
      action.onSelected?.call(actionContext);
      await tester.pump();
      if (expectedRoute != null) {
        expect(host.currentContent?.id, expectedRoute);
        expect(action.onSelected, isNotNull);
      } else {
        expect(host.currentContent, routeBefore);
        expect(action.onSelected, isNull);
      }
      expect(fixture.transport.requests.length, requestsBefore);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('a topic row marks each board pill with the Boards icon', (
    tester,
  ) async {
    final fixture = BoardsFixture(enabled: true);
    addTearDown(fixture.dispose);
    final host = await PluginHostHarness.open(
      transport: fixture.transport,
      manifest: const PluginManifest([boardsModule]),
      sites: [
        PluginHostSite(
          url: boardsSite,
          apiKey: 'key',
          user: const PluginHostUser(id: 2, username: 'lee'),
          config: fixture.config,
        ),
      ],
    );
    addTearDown(host.close);
    final installed = PluginInstaller.install(
      const PluginManifest([boardsModule]),
    );
    addTearDown(installed.close);
    final topic = installed.models.topicSummary({
      'id': 500,
      'title': 'Search',
      'board_memberships': [
        {
          'board_id': 1,
          'board_name': 'Roadmap',
          'cards': [
            {'card_id': 101, 'column_title': 'Backlog'},
          ],
        },
        {
          'board_id': 2,
          'board_name': 'Triage',
          'cards': [
            {'card_id': 102, 'column_title': ''},
          ],
        },
      ],
    }, boardsSite);
    await tester.pumpWidget(
      host.scope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => Wrap(
                children: const BoardsPlugin().topicListMetadata(
                  PluginUiScope.contextFor(context, boardsPluginId),
                  boardsSite,
                  topic,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    for (final name in ['Roadmap · Backlog', 'Triage']) {
      final pill = find.ancestor(
        of: find.text(name),
        matching: find.byType(DButton),
      );
      final icon = find.descendant(
        of: pill,
        matching: find.byWidgetPredicate(
          (widget) => widget is DIcon && widget.icon == boardsIcon,
        ),
      );
      expect(icon, findsOneWidget);
      expect(
        tester.getRect(icon).right,
        lessThanOrEqualTo(tester.getRect(find.text(name)).left),
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final connected in [true, false]) {
    testWidgets(
      'Boards sidebar follows directory visibility (connected: $connected)',
      (tester) async {
        for (final visibility in ['visible', 'empty', 'archived']) {
          final fixture = BoardsFixture(connected: connected);
          addTearDown(fixture.dispose);
          final board = Map<String, dynamic>.from(fixture.data['board'] as Map);
          board['archived'] = visibility == 'archived';
          final path = connected
              ? '/boards/api/boards.json'
              : '/boards/api/boards.json?allowed_permissions=view';
          final transport = RecordingPluginTransport(
            responders: {
              'GET $path': (_) => {
                'boards': [if (visibility != 'empty') board],
              },
            },
          );
          final host = await PluginHostHarness.open(
            transport: transport,
            manifest: const PluginManifest([boardsModule]),
            sites: [
              PluginHostSite(
                url: boardsSite,
                apiKey: connected ? 'key' : null,
                user: connected
                    ? const PluginHostUser(id: 2, username: 'lee')
                    : null,
                config: fixture.config,
              ),
            ],
          );
          addTearDown(host.close);
          final controller = host.require(boardsControllerKey);
          const plugin = BoardsPlugin();
          await tester.pumpWidget(
            host.scope(
              child: MaterialApp(
                home: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) {
                    final owned = PluginUiScope.contextFor(
                      context,
                      boardsPluginId,
                    );
                    return Text(
                      plugin
                          .communitySidebarDestinations(owned)
                          .map((item) => item.id)
                          .join(),
                    );
                  },
                ),
              ),
            ),
          );
          controller.activatePluginSite(boardsSite, connected: connected);
          await tester.pumpAndSettle();
          expect(
            find.text('boards'),
            visibility == 'visible' ? findsOneWidget : findsNothing,
            reason: visibility,
          );
          expect(
            transport.requests.where((request) => request.path == path),
            isNotEmpty,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }

  for (final enabled in [false, true]) {
    testWidgets(
      'registered Boards route and heading respect setting $enabled',
      (tester) async {
        final fixture = BoardsFixture(enabled: enabled);
        addTearDown(fixture.dispose);
        final host = await PluginHostHarness.open(
          transport: fixture.transport,
          manifest: const PluginManifest([boardsModule]),
          sites: [
            PluginHostSite(
              url: boardsSite,
              apiKey: 'key',
              user: const PluginHostUser(id: 2, username: 'lee'),
              config: fixture.config,
            ),
          ],
        );
        addTearDown(host.close);
        final controller = host.require(boardsControllerKey);
        final navigation = host.require(boardsNavigationKey);
        expect(controller.enabled(boardsSite), enabled);
        final navigated = await navigation.openPluginUrl(
          '$boardsSite/boards/roadmap/1',
        );
        expect(navigated, enabled);
        const plugin = BoardsPlugin();
        const route = ContentRoute(
          destination: ExtensionDestination('boards/1'),
          title: 'Boards',
          icon: boardsIcon,
        );
        await tester.pumpWidget(
          host.scope(
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    for (final id in ['boards', 'boards/1']) {
                      final ownedRoute = ContentRoute(
                        destination: ExtensionDestination(id),
                        title: 'Boards',
                        icon: boardsIcon,
                      );
                      final ownsChrome = plugin.ownsContentChrome(
                        context,
                        ownedRoute,
                      );
                      expect(ownsChrome, isTrue);
                      for (final touch in [false, true]) {
                        expect(
                          ContentPageContract.resolve(ownedRoute).headerFor(
                            hasSite: true,
                            connected: enabled,
                            touch: touch,
                            canPop: true,
                            mobileNavigation: touch,
                            nativeTitleBar: !touch,
                            pluginOwnsChrome: ownsChrome,
                          ),
                          PageHeader.none,
                        );
                      }
                    }
                    expect(
                      plugin.ownsContentChrome(
                        context,
                        const ContentRoute(
                          destination: ExtensionDestination('other'),
                          title: 'Other',
                          icon: boardsIcon,
                        ),
                      ),
                      isFalse,
                    );
                    final owned = PluginUiScope.contextFor(
                      context,
                      boardsPluginId,
                    );
                    return plugin.content(owned, route)!;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Product roadmap'),
          enabled ? findsOneWidget : findsNothing,
        );
        if (!enabled) expect(fixture.transport.requests, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
