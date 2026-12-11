import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/app.dart';

import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/notification_types.dart';
import 'package:discourse_native/src/shell/notification_list.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/user_menu.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart' show watchBrowser;
import 'support/topic_post_list.dart';

const _siteUrl = 'https://forum.example';
const _rowKey = ValueKey('notification-row-1');

void main() {
  for (final startingPost in [20, 137]) {
    testWidgets(
      'notification opens post 137 in the current tab from post $startingPost',
      (tester) async {
        final posts = [
          for (var number = 1; number <= 180; number++)
            Post(
              id: number,
              postNumber: number,
              username: 'sam',
              cooked:
                  '<p>Notification target $number</p>' *
                  (number % 7 == 0 ? 70 : number % 5 + 1),
            ),
        ];
        final topic = TopicDetail(
          id: 42,
          title: 'Notification topic',
          stream: [for (final post in posts) post.id],
          postsCount: posts.length,
        );
        final gate = Completer<void>();
        final (controller, api) = await _pumpMenu(
          tester,

          topicGate: gate,
          postNumber: 137,
          topics: {42: (detail: topic, posts: posts)},
        );
        controller.store
          ..put(_siteUrl, topic)
          ..putAll(_siteUrl, posts);
        await tester.tap(find.byKey(UserMenuButton.bellKey));
        await tester.pumpAndSettle();
        controller.openTopicUrl(
          '$_siteUrl/t/notification-topic/42/$startingPost',
        );
        await tester.pumpAndSettle();
        final originalTabId = controller.activeTabId;
        await tester.tap(find.byKey(UserMenuButton.bellKey));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(_rowKey));

        for (var frame = 0; frame < 20; frame++) {
          if (frame == 4) gate.complete();
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(controller.activeTabId, originalTabId);
        expect(controller.currentContent?.postNumber, 137);
        final target = find.byKey(const ValueKey(137));
        final viewport = tester.getRect(topicPostListFinder());
        expect(target, findsOneWidget);
        expect(tester.getRect(target).overlaps(viewport), isTrue);
        expect(api.topicPostNumbersOpened, [137]);
        expect(controller.topicScrollPostNumber(42), 137);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'post notifications reveal the exact target from each starting topic',
    (tester) async {
      for (final postNumber in [1, 7]) {
        for (final startingPoint in [
          'new topic',
          'same topic',
          'another topic',
        ]) {
          final posts = [
            for (var number = 1; number <= 30; number++)
              Post(
                id: number,
                postNumber: number,
                username: 'sam',
                cooked: '<p>Notification target $number</p>' * 4,
              ),
          ];
          final (controller, api) = await _pumpMenu(
            tester,
            postNumber: postNumber,
            topics: {
              42: (
                detail: TopicDetail(
                  id: 42,
                  title: 'Notification topic',
                  stream: [for (final post in posts) post.id],
                  postsCount: posts.length,
                  lastReadPostNumber: 23,
                ),
                posts: posts,
              ),
              43: topicPayload(id: 43, title: 'Another topic'),
            },
          );
          if (startingPoint != 'new topic') {
            await tester.tap(find.byKey(UserMenuButton.bellKey));
            await tester.pumpAndSettle();
            controller.openTopicUrl('$_siteUrl/t/notification-topic/42/20');
            await tester.pumpAndSettle();
            expect(controller.topicScrollPostNumber(42), 20);
            controller.saveTopicScrollPost(42, 20, viewportOffset: -24);
            if (startingPoint == 'another topic') {
              controller.openTopicUrl('$_siteUrl/t/another-topic/43/1');
              await tester.pumpAndSettle();
            }
            await tester.tap(find.byKey(UserMenuButton.bellKey));
            await tester.pumpAndSettle();
          }

          await tester.tap(find.byKey(_rowKey));
          await tester.pumpAndSettle();

          final target = find.byKey(ValueKey(postNumber));
          expect(target, findsOneWidget);
          final viewport = tester.getRect(topicPostListFinder());
          expect(tester.getRect(target).overlaps(viewport), isTrue);
          expect(
            tester.getTopLeft(target).dy,
            greaterThanOrEqualTo(viewport.top),
          );
          expect(controller.topicScrollPostNumber(42), postNumber);
          expect(api.markedRead, [1]);
          expect(find.byType(UserMenuPanel), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'read and unread rows switch hover immediately in ${brightness.name} mode',
      (tester) async {
        final theme = brightness == Brightness.dark
            ? AppTheme.dark
            : AppTheme.light;
        var opens = 0;
        final notifications = {
          for (final read in [false, true])
            read: DiscourseNotification.test(
              id: read ? 2 : 1,
              typeId: const NotificationTypeId(2),
              read: read,
              title: 'A useful topic',
              data: const {'display_username': 'sam'},
            ),
        };
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              backgroundColor: theme.shell.floating,
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 320,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final read in [false, true])
                        NotificationRow(
                          siteUrl: _siteUrl,
                          notification: notifications[read]!,
                          resolved: resolveCoreNotification(
                            _siteUrl,
                            notifications[read]!,
                            NamePolicy.usernameFirst,
                          ),
                          onTap: () => opens++,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rows = find.byType(NotificationRow);
        final tokens = DTokens.of(tester.element(rows.first));
        final backdrop = theme.shell.floating;
        final unread = Color.alphaBlend(
          tokens.primary.withValues(alpha: .12),
          backdrop,
        );
        Color background(int index) => _rowBackground(rows.at(index), backdrop);
        expect(background(0), unread);
        expect(background(1), backdrop);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(600, 400));
        addTearDown(mouse.removePointer);
        for (final hovered in [0, 1, 0]) {
          await mouse.moveTo(tester.getCenter(rows.at(hovered)));
          for (final frame in [
            Duration.zero,
            const Duration(milliseconds: 16),
          ]) {
            await tester.pump(frame);
            expect(background(hovered), DControlStyle.rowHover(tokens));
            expect(background(1 - hovered), hovered == 0 ? backdrop : unread);
          }
        }
        await mouse.moveTo(const Offset(600, 400));
        await tester.pump();
        expect(background(0), unread);
        expect(background(1), backdrop);
        expect(opens, 0);
        for (final row in [rows.first, rows.last]) {
          expect(
            tester
                .widget<DIcon>(
                  find.descendant(of: row, matching: find.byType(DIcon)),
                )
                .color,
            tokens.mutedControlForeground,
          );
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'middle-click keeps the menu open and opens the post from each notification section',
    (tester) async {
      for (final (section, type) in const [
        ('all', CoreNotificationTypes.replied),
        ('replies', CoreNotificationTypes.replied),
        ('likes', CoreNotificationTypes.liked),
        ('other', CoreNotificationTypes.edited),
        ('bookmarks', CoreNotificationTypes.bookmarkReminder),
      ]) {
        final (controller, api) = await _pumpMenu(tester, type: type);
        if (section != 'all') {
          await tester.ensureVisible(
            find.byKey(ValueKey('user-menu-tab-$section')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('user-menu-tab-$section')));
          await tester.pumpAndSettle();
        }
        final originalTabId = controller.activeTabId;

        await tester.tap(
          find.byKey(_rowKey),
          kind: PointerDeviceKind.mouse,
          buttons: kMiddleMouseButton,
        );
        await tester.pumpAndSettle();

        expect(controller.activeTabId, originalTabId);
        expect(controller.tabsForCurrentForum, hasLength(3));
        final opened = controller.tabsForCurrentForum.last.currentContent;
        expect(opened.topicId, 42);
        expect(opened.postNumber, 7);
        expect(api.markedRead, [1], reason: section);
        expect(find.byType(UserMenuPanel), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('primary click opens the notification and dismisses the menu', (
    tester,
  ) async {
    final (controller, api) = await _pumpMenu(tester);
    final originalId = controller.activeTabId;

    await tester.tap(find.byKey(_rowKey));
    await tester.pumpAndSettle();

    expect(controller.activeTabId, originalId);
    expect(controller.tabsForCurrentForum, hasLength(2));
    expect(controller.currentContent?.topicId, 42);
    expect(controller.currentContent?.postNumber, 7);
    expect(api.markedRead, [1]);
    expect(find.byType(UserMenuPanel), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a group inbox summary opens the inbox in the app', (
    tester,
  ) async {
    final launched = watchBrowser(tester);
    const inbox = '/topics/private-messages-group/reader/team.json';
    final (controller, api) = await _pumpMenu(
      tester,
      messageGroupNames: const ['team'],
      notification: DiscourseNotification.test(
        id: 1,
        typeId: NotificationTypeId(
          CoreNotificationTypes.groupMessageSummary.wireId,
        ),
        data: const {
          'group_id': 3,
          'group_name': 'team',
          'inbox_count': 2,
          'username': 'reader',
        },
      ),
      feeds: const {'/latest.json': [], inbox: []},
    );

    await tester.tap(find.byKey(_rowKey));
    await tester.pumpAndSettle();

    expect(launched, isEmpty);
    expect(controller.currentContent?.id, 'messages-group-team');
    expect(api.feedPaths, contains(inbox));
    expect(api.markedRead, [1]);
    expect(find.byType(UserMenuPanel), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('right-click opens a notification in the secondary panel', (
    tester,
  ) async {
    final (controller, _) = await _pumpMenu(tester);
    controller.desktopTopicTabs = true;
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(_rowKey),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in secondary panel').first);
    await tester.pumpAndSettle();

    expect(controller.currentContent?.topicId, 42);
    expect(controller.activeTab?.panel, ForumPanel.secondary);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Shift-click opens a notification in the secondary panel', (
    tester,
  ) async {
    final (controller, api) = await _pumpMenu(tester);
    controller.desktopTopicTabs = true;
    await tester.pumpAndSettle();
    final originalTabId = controller.activeTabId;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.byKey(_rowKey), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(controller.selectedTabIn(ForumPanel.main)?.id, originalTabId);
    expect(controller.activeTab?.panel, ForumPanel.secondary);
    expect(controller.currentContent?.topicId, 42);
    expect(api.markedRead, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'Shift-middle-click marks read and opens a secondary background tab',
    (tester) async {
      final (controller, api) = await _pumpMenu(tester);
      controller.desktopTopicTabs = true;
      await tester.pumpAndSettle();
      final originalTabId = controller.activeTabId;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(
        find.byKey(_rowKey),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(controller.activeTabId, originalTabId);
      final opened = controller.tabsForCurrentForum.last;
      expect(opened.panel, ForumPanel.secondary);
      expect(opened.currentContent.topicId, 42);
      expect(opened.currentContent.postNumber, 7);
      expect(api.markedRead, [1]);
      expect(find.byType(UserMenuPanel), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'middle-button drags and cancelled clicks leave notifications unread',
    (tester) async {
      final (controller, api) = await _pumpMenu(tester);
      final original = controller.activeTab;
      final position = tester.getCenter(find.byKey(_rowKey));
      final drag = await tester.startGesture(
        position,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await drag.moveBy(const Offset(100, 0));
      await drag.up();
      await tester.pumpAndSettle();

      final cancelled = await tester.startGesture(
        position,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await cancelled.cancel();
      await tester.pumpAndSettle();

      expect(controller.activeTab, original);
      expect(controller.tabsForCurrentForum, hasLength(2));
      expect(api.markedRead, isEmpty);
      expect(find.byType(UserMenuPanel), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Color _rowBackground(Finder row, Color backdrop) {
  var color = backdrop;
  for (final box
      in find
          .descendant(of: row, matching: find.byType(DecoratedBox))
          .evaluate()) {
    final decoration = (box.renderObject! as RenderDecoratedBox).decoration;
    if (decoration is BoxDecoration && decoration.color != null) {
      color = Color.alphaBlend(decoration.color!, color);
    }
  }
  return color;
}

Future<(ShellController, FakeDiscourseApi)> _pumpMenu(
  WidgetTester tester, {
  NotificationWireType type = CoreNotificationTypes.replied,
  int postNumber = 7,
  Map<int, TopicPayload> topics = const {},

  Completer<void>? topicGate,
  DiscourseNotification? notification,
  List<String> messageGroupNames = const [],
  Map<String, List<Topic>> feeds = const {'/latest.json': []},
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final user = DiscourseUser(
    id: 1,
    username: 'reader',
    messageGroupNames: messageGroupNames,
  );
  notification ??= DiscourseNotification.test(
    id: 1,
    typeId: NotificationTypeId(type.wireId),
    topicId: 42,
    postNumber: postNumber,
    slug: 'notification-topic',
    title: 'Notification topic',
    data: const {'display_username': 'sam'},
  );
  final api = FakeDiscourseApi(
    user: user,
    notificationList: [notification],
    replyNotificationList: [notification],
    likeNotificationList: [notification],
    otherNotificationList: [notification],
    reminderList: [notification],
    bookmarkList: const [],
    feeds: feeds,
    topics: topics,
    topicGate: topicGate,
  );
  await tester.pumpWidget(
    DiscourseApp(
      store: FakeInstanceStore([
        instance('forum.example').copyWith(user: user),
      ]),
      api: api,
      authenticator: FakeAuthenticator()..keys[_siteUrl] = 'key',
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      initialRootMode: ShellRootMode.forum,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(UserMenuButton.bellKey));
  await tester.pumpAndSettle();
  return (ShellScope.read(tester.element(find.byType(UserMenuPanel))), api);
}
