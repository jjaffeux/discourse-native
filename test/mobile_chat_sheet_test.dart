import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/foundation/read_dwell.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/forum_theme_preferences.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugins/chat/chat_api.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_message_tile.dart';
import 'package:discourse_native/src/plugins/chat/chat_mobile_sidebar.dart';
import 'package:discourse_native/src/plugins/chat/chat_module.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread_view.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' show pumpMobileShellFixture;
import 'support/bundled_plugins.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';
import 'support/keyboard_test_harness.dart';

const _site = 'https://meta.discourse.org';
final _handle = find.byKey(const ValueKey('sheet-drag-handle'));
final _sheet = find.byType(DSheetContent);
final _header = find.byKey(const ValueKey('mobile-header'));
final _dock = find.byKey(const ValueKey('mobile-bottom-bar'));
final _channelScroll = find.descendant(
  of: find.descendant(
    of: find.byType(ChatChannelView),
    matching: find.byType(DMessageScrollerViewport),
  ),
  matching: find.byType(Scrollable),
);
const _platforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

Future<ShellController> _fixture(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool direct = false,
  bool browse = false,
  FakeForumTabStore? forumTabs,
  DateTime Function()? chatClock,
  void Function(FakeDiscourseApi)? onApi,
}) async {
  final channel = ChatChannel(
    id: 10,
    title: direct ? 'sam' : 'Support',
    kind: direct ? ChatChannelKind.directMessage : ChatChannelKind.category,
    users: direct ? const [ChatUser(id: 2, username: 'sam')] : const [],
    membership: const ChatMembership(following: true),
    threadingEnabled: true,
  );
  final shell = await pumpMobileShellFixture(
    tester,
    size: size,
    forumTabs: forumTabs,
    pluginManifest: chatClock == null
        ? null
        : PluginManifest([
            for (final module in bundledWidgetTestManifest.modules)
              if (module is ChatModule)
                ChatModule(
                  apiFactory: (transport) => transport as ChatApi,
                  clock: chatClock,
                )
              else
                module,
          ]),
    chatBrowsePage: browse ? ChatChannelBrowsePage(channels: [channel]) : null,
    onApi: onApi,
    conversations: ChatChannels(
      hasThreads: true,
      public: direct ? const [] : [channel],
      direct: direct ? [channel] : const [],
    ),
    chatThread: const ChatThread(
      id: 3,
      channelId: 10,
      title: 'Support thread',
      status: 'open',
      replyCount: 39,
    ),
    chatMessages: [
      for (var id = 1; id <= 40; id++)
        ChatMessage(
          id: id,
          channelId: 10,
          threadId: 3,
          cooked: '<p>Message $id about the next community release.</p>',
          author: ChatMessageAuthor(
            id: id % 2 + 1,
            username: 'reader${id % 2}',
          ),
          createdAt: DateTime.utc(2026, 10, 1).add(Duration(minutes: id)),
        ),
    ],
  );
  if (forumTabs == null) shell.selectMobilePanel('chat');
  if (const bool.fromEnvironment('captureChatSheet')) {
    await shell.forumSettings.setShared(
      shell.forumSettings.shared.copyWith(
        font: ForumFont.lato,
        interfaceFont: ForumFont.lato,
      ),
    );
  }
  await tester.pumpAndSettle();
  return shell;
}

Future<void> _dismiss(WidgetTester tester) async {
  final drag = await tester.startGesture(tester.getCenter(_handle));
  await drag.moveBy(const Offset(0, 20));
  await drag.moveBy(const Offset(0, 180));
  await tester.pump();
  await drag.up();
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('captureChatSheet')) return;
  final size = tester.view.physicalSize;
  await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(size.width.toInt(), size.height.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '/private/tmp/inset-body-chat-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
    scene.dispose();
  });
}

Future<List<int>> _pixels(WidgetTester tester, Rect region) async {
  return (await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final size = tester.view.physicalSize;
    final image = await scene.toImage(size.width.toInt(), size.height.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = <int>[];
    for (var y = region.top.toInt(); y < region.bottom.toInt(); y++) {
      final row = bytes!.buffer.asUint8List(
        (y * image.width + region.left.toInt()) * 4,
        region.width.toInt() * 4,
      );
      for (var i = 0; i < row.length; i += 4) {
        result.addAll(row.sublist(i, i + 3));
      }
    }
    image.dispose();
    scene.dispose();
    return result;
  }))!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('org.discourse.native/notification_opens');
  setUpAll(() async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    if (const bool.fromEnvironment('captureChatSheet')) {
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final entry in manifest.cast<Map<String, dynamic>>()) {
        final loader = FontLoader(entry['family'] as String);
        for (final face
            in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
          loader.addFont(rootBundle.load(face['asset'] as String));
        }
        await loader.load();
      }
    }
  });
  tearDownAll(() => messenger.setMockMethodCallHandler(channel, null));

  for (final panel in [true, false]) {
    testWidgets('reading a channel clears its count behind the sheet on the '
        '${panel ? "Chat tab" : "Chats page"}', (tester) async {
      final shell = await _fixture(tester);
      if (!panel) {
        shell.pluginSession.require(chatShellService).openChats();
        await tester.pumpAndSettle();
      }
      await shell.appSettings.setReduceMotion(true);
      final unreadCount = panel ? 2 : 30;
      FakeSiteTracker.built.last
          .deliverPluginMessage('/chat/user-tracking-state/7', {
            'channel_id': 10,
            'last_read_message_id': 40 - unreadCount,
            'unread_count': unreadCount,
          });
      await tester.pumpAndSettle();
      final inbox = tester.element(find.byType(ChatMobileSidebar));
      final row = find.descendant(
        of: find.byElementPredicate((e) => e == inbox, skipOffstage: false),
        matching: find.byKey(
          const ValueKey('chat-inbox-channel-10'),
          skipOffstage: false,
        ),
        skipOffstage: false,
      );
      final badge = find.descendant(
        of: row,
        matching: find.byKey(
          const ValueKey('chat-inbox-unread-10'),
          skipOffstage: false,
        ),
        skipOffstage: false,
      );
      expect(
        find.descendant(of: badge, matching: find.text('$unreadCount')),
        findsOne,
      );
      final badgeRect = tester.getRect(badge);
      final unread = await _pixels(tester, badgeRect);
      await tester.tap(row.hitTestable());
      if (!panel) {
        // Landing further back must leave unread messages alone.
        await tester.pumpAndSettle();
        await tester.pump(ReadDwell.interval);
        expect(badge, findsOne);
        final position = tester.state<ScrollableState>(_channelScroll).position;
        expect(position.pixels, greaterThan(0));
        position.jumpTo(0);
      }
      await tester.pumpAndSettle();
      await tester.pump(ReadDwell.interval);
      await tester.pumpAndSettle();
      expect(_sheet, findsOne);
      expect(shell.chat.channel(_site, 10)!.tracking.unreadCount, 0);
      expect(row, findsOne);
      expect(TickerMode.valuesOf(tester.element(row)).enabled, isFalse);
      expect(badge, findsNothing);

      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 360));
      await tester.pump();
      expect(tester.getRect(_sheet).top, greaterThan(badgeRect.bottom));
      expect(find.byKey(const ValueKey('chat-inbox-channel-10')), findsOne);
      expect(row.hitTestable(), findsNothing);
      expect(badge, findsNothing);
      // A stale history image could still cover the updated row.
      final revealed = await _pixels(tester, badgeRect);
      await drag.up();
      await tester.pumpAndSettle();
      expect(row.hitTestable(), findsOne);
      expect(badge, findsNothing);
      final read = await _pixels(tester, badgeRect);
      int difference(List<int> pixels) => [
        for (var i = 0; i < pixels.length; i++) (pixels[i] - revealed[i]).abs(),
      ].reduce((a, b) => a + b);
      expect(difference(read), lessThan(difference(unread)));
    }, variant: _platforms);
  }

  for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
    testWidgets('chat page sheet geometry ${mode.name} flat', (tester) async {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await _fixture(tester);
      await shell.forumSettings.setThemeMode(_site, mode);
      await shell.forumSettings.setThemes(
        _site,
        ForumThemePreferences.preset('dracula'),
      );
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.lato,
          interfaceFont: ForumFont.lato,
        ),
      );
      await tester.pumpAndSettle();
      final platform = Theme.of(tester.element(_header)).platform.name;
      await _capture(tester, '$platform-${mode.name}-flat-inbox');
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(_sheet);
      expect(bounds.left, 0);
      expect(bounds.right, 390);
      expect(
        bounds.bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(bounds.top, tester.getRect(_header).bottom + 6);
      expect(tester.getSize(_handle), const Size(36, 5));
      expect(tester.getRect(_handle).top, bounds.top + 8);
      final surface = find
          .descendant(of: _sheet, matching: find.byType(DPageSurface))
          .first;
      expect(
        tester.widget<DPageSurface>(surface).borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(DMobileDockGeometry.capsuleRadius),
          bottom: Radius.circular(55),
        ),
      );
      expect(find.byType(ChatChannelView), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Support'), findsWidgets);
      expect(
        find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
        findsNothing,
      );
      semantics.dispose();
      final header = tester.getRect(_header);
      final name =
          '${Theme.of(tester.element(_sheet)).platform.name}-${mode.name}-flat';
      await _capture(tester, '$name-open');
      final drag = await tester.startGesture(
        tester.getCenter(_handle).translate(0, 10),
      );
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 70));
      await tester.pump();
      expect(tester.getRect(_sheet).top, greaterThan(bounds.top));
      expect(_dock, findsNothing);
      expect(tester.getRect(_header), header);
      await _capture(tester, '$name-pull');
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getRect(_sheet), bounds);
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }

  for (final origin in ['inbox', 'directory', 'channel']) {
    for (final reducedMotion in [false, true]) {
      testWidgets(
        'pull after resuming reveals departing $origin pixels with reduced motion $reducedMotion',
        (tester) async {
          final shell = await _fixture(tester);
          await shell.appSettings.setReduceMotion(reducedMotion);
          await tester.pumpAndSettle();
          if (origin == 'directory') {
            shell.pluginSession.require(chatShellService).openChannels();
          } else if (origin == 'channel') {
            shell.openChatChannel(10);
          }
          await tester.pumpAndSettle();
          final originEntry = shell.mobileNavigation.entryId;
          final platform = Theme.of(tester.element(_header)).platform.name;
          final panel = tester.getRect(
            find.byKey(const ValueKey('mobile-content-panel')),
          );
          final region = Rect.fromLTWH(24, panel.top + 12, 342, 56);
          final previous = await _pixels(tester, region);
          expect(previous.toSet().length, greaterThan(8));
          await _capture(tester, '$platform-$origin-source-$reducedMotion');
          if (origin == 'channel') {
            shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
          } else {
            shell.openChatChannel(10);
          }
          await tester.pumpAndSettle();
          final currentEntry = shell.mobileNavigation.entryId;
          if (origin == 'inbox') {
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pumpAndSettle();
            tester.view.viewInsets = FakeViewPadding.zero;
            await tester.pumpAndSettle();
          }
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            if (state == AppLifecycleState.paused) {
              tester.binding.handleMemoryPressure();
            }
          }
          await tester.pumpAndSettle();
          final drag = await tester.startGesture(tester.getCenter(_handle));
          await drag.moveBy(const Offset(0, 20));
          await drag.moveBy(const Offset(0, 90));
          await tester.pump();
          final exposed = await _pixels(tester, region);
          await _capture(tester, '$platform-$origin-revealed-$reducedMotion');
          final difference =
              List.generate(
                previous.length,
                (i) => (previous[i] - exposed[i]).abs(),
              ).reduce((total, value) => total + value) /
              previous.length;
          expect(
            difference,
            reducedMotion ? lessThan(3) : greaterThan(3),
            reason: reducedMotion
                ? 'the departure pixels align within snapshot antialiasing'
                : 'background depth changes the departure size and brightness',
          );
          expect(exposed.toSet().length, greaterThan(8));
          expect(find.byType(ComposerEditor), findsOneWidget);
          expect(
            find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
            findsNothing,
          );
          await drag.cancel();
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.entryId, same(currentEntry));
          await _dismiss(tester);
          expect(shell.mobileNavigation.entryId, same(originEntry));
          if (origin == 'channel') {
            expect(
              tester
                  .widget<DSheetViewport>(find.byType(DSheetViewport))
                  .underlay,
              isNotNull,
              reason:
                  'dismissing the thread must preserve the channel underlay',
            );
            await _dismiss(tester);
            expect(
              find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
        variant: _platforms,
      );
    }
  }

  testWidgets(
    'pulling down a restored channel reveals the Chat list before dismissal',
    (tester) async {
      final tab = ForumTab(
        id: 'chat-tab',
        rootDestinationId: 'chat-c-10',
        contentStack: const [
          ContentRoute(
            destination: ExtensionDestination('chat-c-10'),
            title: 'Support',
            icon: DIcons.comment,
          ),
        ],
      );
      final shell = await _fixture(
        tester,
        forumTabs: FakeForumTabStore([
          ForumWorkspace(
            siteUrl: _site,
            accountIdentity: 'user:reader',
            tabs: [tab],
            activeTabId: tab.id,
            mobile: MobileNavigationState(
              place: 'panel/chat',
              visits: [null, tab.location],
              index: 1,
            ),
          ),
        ]),
      );
      await shell.appSettings.setReduceMotion(true);
      await tester.pumpAndSettle();
      final channel = find.byType(ChatChannelView);
      final row = find.byKey(const ValueKey('chat-inbox-channel-10'));
      expect(channel.hitTestable(), findsOneWidget);

      final region = Rect.fromLTWH(
        24,
        tester.getRect(_sheet).top + 12,
        342,
        90,
      );
      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 180));
      await tester.pump();
      expect(row.hitTestable(), findsNothing);
      final revealed = await _pixels(tester, region);
      await drag.up();
      await tester.pumpAndSettle();

      expect(shell.mobileNavigation.atRoot, isTrue);
      expect(row.hitTestable(), findsOneWidget);
      final inbox = await _pixels(tester, region);
      expect(inbox.toSet().length, greaterThan(8));
      final difference =
          List.generate(
            inbox.length,
            (i) => (inbox[i] - revealed[i]).abs(),
          ).reduce((total, value) => total + value) /
          inbox.length;
      expect(difference, lessThan(3));
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'pulling down a restored topic reveals the previous chat conversation',
    (tester) async {
      final topic = ContentRoute.topic(
        topicId: 7,
        slug: 'shared',
        title: 'Shared topic card',
      );
      final tab = ForumTab(
        id: 'chat-tab',
        rootDestinationId: topic.id,
        contentStack: [topic],
      );
      final saved = ForumWorkspace(
        siteUrl: _site,
        accountIdentity: 'user:reader',
        tabs: [tab],
        activeTabId: tab.id,
        mobile: MobileNavigationState(
          place: 'panel/chat',
          visits: [
            null,
            ForumTabLocation(
              rootDestinationId: 'chat-c-10',
              contentStack: const [
                ContentRoute(
                  destination: ExtensionDestination('chat-c-10'),
                  title: 'Support',
                  icon: DIcons.comment,
                ),
              ],
            ),
            tab.location,
          ],
          index: 2,
        ),
      );
      final shell = await _fixture(
        tester,
        forumTabs: FakeForumTabStore([
          ForumWorkspace.tryFromJson(jsonDecode(jsonEncode(saved)))!,
        ]),
      );
      final previous = shell.mobileNavigation.previousEntryId;
      expect(shell.currentContent?.topicId, 7);

      final region = Rect.fromLTWH(
        24,
        tester.getRect(_header).bottom + 48,
        342,
        135,
      );
      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 380));
      await tester.pump();
      expect(shell.currentContent?.topicId, 7);
      final exposed = await _pixels(tester, region);
      expect(
        exposed.toSet().length,
        greaterThan(8),
        reason: 'The pull should expose the transcript above the topic sheet.',
      );
      expect(find.byType(ChatChannelView).hitTestable(), findsNothing);
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 7);
      await _dismiss(tester);
      expect(shell.mobileNavigation.entryId, same(previous));
      expect(find.byType(ChatChannelView).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final hasChannelVisit in [false, true]) {
    testWidgets(
      hasChannelVisit
          ? 'relaunch preserves the channel visit and adds the missing Chat list'
          : 'relaunch with only a thread restores dismissal to the Chat list',
      (tester) async {
        final channel = ForumTabLocation(
          rootDestinationId: 'chat-c-10',
          contentStack: const [
            ContentRoute(
              destination: ExtensionDestination('chat-c-10'),
              title: 'Support',
              icon: DIcons.comment,
            ),
          ],
        );
        final tab = ForumTab(
          id: 'chat-tab',
          rootDestinationId: 'chat-c-10-t-3',
          contentStack: const [
            ContentRoute(
              destination: ExtensionDestination('chat-c-10-t-3'),
              title: 'Thread',
              subtitle: 'Support',
              icon: DIcons.comments,
            ),
          ],
        );
        final saved = ForumWorkspace(
          siteUrl: _site,
          accountIdentity: 'user:reader',
          tabs: [tab],
          activeTabId: tab.id,
          mobile: MobileNavigationState(
            place: hasChannelVisit ? 'panel/chat' : 'topics',
            visits: [if (hasChannelVisit) channel, tab.location],
            index: hasChannelVisit ? 1 : 0,
          ),
        );
        final shell = await _fixture(
          tester,
          forumTabs: FakeForumTabStore([
            ForumWorkspace.tryFromJson(jsonDecode(jsonEncode(saved)))!,
          ]),
        );
        expect(find.byType(ChatThreadView).hitTestable(), findsOneWidget);
        final previousVisit = shell.mobileNavigation.previousEntryId;

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ChatChannelView).hitTestable(), findsOneWidget);
        if (hasChannelVisit) {
          expect(shell.mobileNavigation.entryId, same(previousVisit));
        }

        await _dismiss(tester);
        expect(
          find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
          findsOneWidget,
        );

        expect(shell.handleForward(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(ChatChannelView).hitTestable(), findsOneWidget);
        expect(shell.handleForward(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(ChatThreadView).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  for (final direct in [false, true]) {
    testWidgets(
      'system Back dismisses a thread then its ${direct ? 'DM' : 'channel'} sheet',
      (tester) async {
        final shell = await _fixture(tester, direct: direct);
        final root = shell.mobileNavigation.entryId;
        shell.openChatChannel(10);
        await tester.pumpAndSettle();
        final conversation = shell.mobileNavigation.entryId;
        shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
        await tester.pumpAndSettle();
        final thread = shell.mobileNavigation.entryId;
        for (final (current, previous) in [
          (thread, conversation),
          (conversation, root),
        ]) {
          // The shared header is outside message swipe/reply controls.
          await tester.dragFrom(
            Offset(100, tester.getCenter(_header).dy),
            const Offset(180, 0),
          );
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.entryId, same(current));
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(shell.mobileNavigation.entryId, same(previous));
          expect(shell.mobileNavigation.sidebarOpen, isFalse);
        }
        expect(shell.mobileNavigation.entryId, isNot(same(thread)));
        expect(_sheet, findsNothing);
        expect(
          find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );

    testWidgets(
      '${direct ? 'direct' : 'channel'} dismissal restores its originating list',
      (tester) async {
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        final shell = await _fixture(tester, direct: direct);
        final origin = shell.mobileNavigation.entryId;
        shell.openChatChannel(10);
        await tester.pumpAndSettle();
        expect(_handle, findsOneWidget);
        await _capture(
          tester,
          '${Theme.of(tester.element(_sheet)).platform.name}-${direct ? "direct" : "channel"}-open',
        );
        await _dismiss(tester);
        expect(shell.mobileNavigation.entryId, same(origin));
        expect(shell.mobileNavigation.atRoot, isTrue);
        expect(_sheet, findsNothing);
        expect(
          tester
              .getRect(find.byKey(const ValueKey('mobile-content-panel')))
              .bottom,
          tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
        );
        expect(
          find.byKey(const ValueKey('chat-inbox-channel-10')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets('conversation dismissal restores an explicit channel directory', (
    tester,
  ) async {
    final shell = await _fixture(tester);
    shell.pluginSession.require(chatShellService).openChannels();
    await tester.pumpAndSettle();
    final entry = shell.mobileNavigation.entryId;
    expect(shell.currentContent?.id, ChatRoute.channelsRouteId);
    expect(_sheet, findsNothing);
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    await _dismiss(tester);
    expect(shell.mobileNavigation.entryId, same(entry));
    expect(shell.currentContent?.id, ChatRoute.channelsRouteId);
    expect(_sheet, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('swiping forward restores the channel scroll position', (
    tester,
  ) async {
    var chatTime = DateTime.utc(2026, 10, 1, 1);
    late FakeDiscourseApi api;
    final shell = await _fixture(
      tester,
      chatClock: () => chatTime,
      onApi: (value) => api = value,
    );
    final channel = find
        .byKey(const ValueKey('chat-inbox-channel-10'))
        .hitTestable();
    await tester.tap(channel);
    await tester.pumpAndSettle();
    final channelVisit = shell.mobileNavigation.entryId;
    double channelOffset() =>
        tester.state<ScrollableState>(_channelScroll).position.pixels;
    expect(channelOffset(), 0);
    await tester.drag(_channelScroll, const Offset(0, 360));
    await tester.pumpAndSettle();
    final before = channelOffset();
    expect(before, greaterThan(100));
    final visibleMessages = find.byType(ChatMessageTile).hitTestable();
    final messageId = tester
        .widget<ChatMessageTile>(visibleMessages.at(2))
        .messageId;
    final message = find
        .byKey(ValueKey('chat-message-$messageId'))
        .hitTestable();
    final messageTop = tester.getTopLeft(message).dy;

    Future<void> dismissChannel() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await dismissChannel();
    expect(shell.mobileNavigation.atRoot, isTrue);
    expect(_channelScroll, findsNothing);

    Future<void> swipeForward() async {
      final surface = tester.getRect(find.byKey(const ValueKey('mobile-root')));
      await tester.dragFrom(
        Offset(surface.right - 5, surface.center.dy),
        const Offset(-180, 0),
      );
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(channelVisit));
      expect(channelOffset(), closeTo(before, 1));
      expect(tester.getTopLeft(message).dy, closeTo(messageTop, 1));
    }

    await swipeForward();
    await dismissChannel();
    chatTime = chatTime.add(const Duration(minutes: 1));
    final pageKey = FakeDiscourseApi.chatMessagesKey(10);
    final page = api.chatMessagesByKey[pageKey]!;
    api.chatMessagesByKey[pageKey] = (
      messages: [page.messages.last],
      canLoadMorePast: true,
      canLoadMoreFuture: false,
      targetMessageId: null,
    );
    api.chatMessagesByKey[FakeDiscourseApi.chatMessagesKey(10, after: 40)] = (
      messages: const [],
      canLoadMorePast: false,
      canLoadMoreFuture: false,
      targetMessageId: null,
    );
    await swipeForward();

    await dismissChannel();
    await tester.tap(channel);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.entryId, isNot(same(channelVisit)));
    expect(channelOffset(), isNot(closeTo(before, 1)));
  }, variant: _platforms);

  testWidgets('swiping down a thread preserves the channel scroll position', (
    tester,
  ) async {
    final shell = await _fixture(tester);
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    double channelOffset() =>
        tester.state<ScrollableState>(_channelScroll).position.pixels;
    await tester.drag(_channelScroll, const Offset(0, 360));
    await tester.pumpAndSettle();
    final before = channelOffset();
    expect(before, greaterThan(100));

    shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
    await tester.pumpAndSettle();
    final thread = find.byType(ChatThreadView);
    expect(thread, findsOneWidget);
    final drag = await tester.startGesture(tester.getCenter(_handle));
    await drag.moveBy(const Offset(0, 20));
    await drag.moveBy(const Offset(0, 180));
    await tester.pump();
    await drag.up();
    for (var frame = 0; frame < 60 && thread.evaluate().isNotEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(thread, findsNothing);
    expect(channelOffset(), closeTo(before, 1));
    await tester.pumpAndSettle();
    expect(channelOffset(), closeTo(before, 1));
  }, variant: _platforms);

  testWidgets('dismissing a thread leaves the covered channel at rest', (
    tester,
  ) async {
    final shell = await _fixture(tester);
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(_channelScroll).position;
    await tester.fling(_channelScroll, const Offset(0, 180), 1500);
    await tester.pump(const Duration(milliseconds: 16));
    expect(position.isScrollingNotifier.value, isTrue);

    shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(ChatThreadView), findsOneWidget);
    final coveredOffset = position.pixels;
    await _dismiss(tester);

    expect(find.byType(ChatThreadView), findsNothing);
    expect(
      tester.state<ScrollableState>(_channelScroll).position.pixels,
      closeTo(coveredOffset, .01),
    );
  }, variant: _platforms);

  testWidgets('dismissing a topic keeps the channel at its oldest message', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    final shell = await _fixture(tester);
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(_channelScroll).position;
    expect(position.pixels, greaterThan(100));
    expect(position.extentAfter, closeTo(0, .01));
    final channelVisit = shell.mobileNavigation.entryId;

    shell.openTopic(const Topic(id: 7, title: 'Shared topic', slug: 'shared'));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    await _dismiss(tester);

    expect(shell.mobileNavigation.entryId, same(channelVisit));
    expect(
      tester.state<ScrollableState>(_channelScroll).position.extentAfter,
      closeTo(0, .01),
    );
  }, variant: _platforms);

  testWidgets('thread dismissal keeps the channel free of navigation tabs', (
    tester,
  ) async {
    final shell = await _fixture(tester);
    shell.openChatChannel(10);
    await tester.pumpAndSettle();
    shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
    await tester.pumpAndSettle();
    expect(_dock, findsNothing);
    await tester.drag(_handle, const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(find.byType(ChatChannelView).hitTestable(), findsOneWidget);
    expect(_dock, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('a channel opened from the channel panel is dismissed back to '
      'the Chats page', (tester) async {
    late FakeDiscourseApi api;
    final shell = await _fixture(
      tester,
      browse: true,
      onApi: (value) => api = value,
    );
    api.chatBrowsePagesByKey[FakeDiscourseApi.chatBrowseKey(
          status: ChatChannelBrowseStatus.open,
        )] =
        api.chatBrowsePagesByKey[FakeDiscourseApi.chatBrowseKey()]!;
    shell.pluginSession.require(chatShellService).openBrowseChannels();
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('chat-channel-panel-field'));
    final row = find.byKey(const ValueKey('chat-channel-panel-channel-10'));
    expect(field, findsOneWidget);
    expect(shell.currentContent?.id, ChatRoute.inboxRouteId);
    // The panel opens on what can still be joined, and this one already is.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('chat-channel-panel-membership')),
        matching: find.text('All'),
      ),
    );
    await tester.pumpAndSettle();
    expect(row.hitTestable(), findsOneWidget);
    api.chatBrowseRequested.clear();

    await tester.tap(
      find.descendant(of: row, matching: find.textContaining('Support')),
    );
    await tester.pumpAndSettle();
    expect(field, findsNothing, reason: 'Opening a channel puts it away');
    expect(_sheet, findsOneWidget);
    await _dismiss(tester);

    expect(_sheet, findsNothing);
    expect(shell.currentContent?.id, ChatRoute.inboxRouteId);
    expect(find.byType(ChatMobileSidebar), findsOneWidget);
    expect(field, findsNothing, reason: 'Asked for once, shown once');
    expect(api.chatBrowseRequested, isEmpty);
  }, variant: _platforms);

  testWidgets('each Chat thread entry dismisses through its parent channel', (
    tester,
  ) async {
    for (final origin in [
      'channel',
      'direct',
      'my-threads',
      'channel-threads',
      'channel-info',
    ]) {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await _fixture(tester, direct: origin == 'direct');
      final chat = shell.pluginSession.require(chatShellService);
      if (origin == 'my-threads') chat.openMyThreads();
      if (origin == 'channel-info') {
        chat.openChannelInfo(siteUrl: _site, channelId: 10);
      }
      if (origin == 'channel-threads') {
        chat.openChannelThreads(siteUrl: _site, channelId: 10);
      }
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      final entry = shell.mobileNavigation.entryId;
      final atRoot = shell.mobileNavigation.atRoot;
      final route = shell.currentContent?.id;
      if (origin == 'channel' || origin == 'direct') {
        shell.openChatChannel(10);
      }
      shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
      await tester.pumpAndSettle();
      expect(find.byType(ChatThreadView), findsOneWidget);
      expect(
        tester.getRect(_sheet).bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(tester.getRect(_sheet).top, tester.getRect(_header).bottom + 6);
      if (origin == 'channel' || origin == 'direct') {
        await _capture(
          tester,
          '${Theme.of(tester.element(_sheet)).platform.name}-$origin-thread-open',
        );
      }
      if (origin == 'channel') {
        await tester.drag(
          find
              .descendant(
                of: find.byType(ChatThreadView),
                matching: find.byType(DSheetDragRegion),
              )
              .hitTestable()
              .first,
          const Offset(0, 180),
        );
        await tester.pumpAndSettle();
      } else {
        await _dismiss(tester);
      }
      expect(shell.currentContent?.id, ChatRoute.channel(10).routeId);
      expect(find.byType(ChatChannelView), findsOneWidget);
      await _dismiss(tester);
      expect(shell.mobileNavigation.entryId, same(entry));
      expect(shell.mobileNavigation.atRoot, atRoot);
      if (!atRoot) expect(shell.currentContent?.id, route);
      expect(_sheet, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  }, variant: _platforms);

  for (final thread in [false, true]) {
    testWidgets(
      '${thread ? 'thread' : 'conversation'} short and cancelled pulls retain scroll, editor, draft and focus',
      (tester) async {
        final shell = await _fixture(tester, direct: true);
        if (thread) {
          shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
        } else {
          shell.openChatChannel(10);
        }
        await tester.pumpAndSettle();
        final editor = find.byType(ComposerEditor);
        final textField = find.descendant(
          of: editor,
          matching: find.byType(TextField),
        );
        await tester.enterText(textField, 'Keep this draft while pulling');
        await tester.pumpAndSettle();
        final element = tester.element(editor);
        final composer = tester.widget<ComposerEditor>(editor).composer;
        final stream = find.byType(DMessageScrollerViewport);
        final streamElement = tester.element(stream);
        final scroll = tester
            .widget<DMessageScrollerViewport>(stream)
            .scrollController!;
        scroll.jumpTo(100);
        await tester.pumpAndSettle();
        final offset = scroll.offset;
        final entry = shell.mobileNavigation.entryId;
        final bounds = tester.getRect(_sheet);
        final drag = await tester.startGesture(tester.getCenter(_handle));
        await drag.moveBy(const Offset(0, 20));
        await drag.moveBy(const Offset(0, 60));
        await tester.pump();
        expect(
          tester.getRect(_sheet.hitTestable()).top,
          greaterThan(bounds.top),
        );
        await drag.cancel();
        await tester.pumpAndSettle();
        final shortPull = await tester.startGesture(tester.getCenter(_handle));
        await shortPull.moveBy(
          const Offset(0, 20),
          timeStamp: const Duration(milliseconds: 100),
        );
        await shortPull.moveBy(
          const Offset(0, 50),
          timeStamp: const Duration(milliseconds: 300),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await shortPull.up();
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.entryId, same(entry));
        expect(tester.element(editor), same(element));
        expect(tester.widget<ComposerEditor>(editor).composer, same(composer));
        expect(composer.text.text, 'Keep this draft while pulling');
        expect(composer.focus.hasFocus, isTrue);
        expect(tester.element(stream), same(streamElement));
        expect(scroll.offset, offset);
        expect(tester.getRect(_sheet), bounds);
        await _dismiss(tester);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets(
    'the fixed header dismisses the active thread and then its channel',
    (tester) async {
      final shell = await _fixture(tester);
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      final channelEntry = shell.mobileNavigation.entryId;
      shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
      await tester.pumpAndSettle();
      final headerDrag = find
          .ancestor(of: _header, matching: find.byType(DSheetDragRegion))
          .first;
      await tester.drag(headerDrag, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(channelEntry));
      expect(find.byType(ChatChannelView), findsOneWidget);
      await tester.drag(headerDrag, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.atRoot, isTrue);
      expect(_sheet, findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'downward conversation header drag dismisses and stale callbacks preserve newer visits',
    (tester) async {
      final shell = await _fixture(tester);
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      final oldDismiss = tester
          .widget<DSheetViewport>(find.byType(DSheetViewport))
          .onDismiss!;
      final region = find
          .descendant(
            of: find.byType(ChatChannelView),
            matching: find.byType(DSheetDragRegion),
          )
          .hitTestable()
          .first;
      await tester.drag(region, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.atRoot, isTrue);
      shell.pushContent(
        const ContentRoute(
          destination: PageDestination(CorePage.users),
          title: 'Users',
          icon: DIcons.user,
        ),
      );
      await tester.pumpAndSettle();
      final entry = shell.mobileNavigation.entryId;
      oldDismiss();
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(entry));
      expect(shell.currentContent?.id, 'users');
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final safeBottom in [0.0, 34.0]) {
    testWidgets(
      'chat composer stays in the safe area without tabs ($safeBottom)',
      (tester) async {
        tester.view.padding = FakeViewPadding(top: 44, bottom: safeBottom);
        tester.view.viewPadding = FakeViewPadding(top: 44, bottom: safeBottom);
        final shell = await _fixture(tester);
        shell.openChatChannel(10);
        await tester.pumpAndSettle();
        final composer = find.byKey(const ValueKey('chat-composer'));
        final messages = find.byType(DMessageScrollerViewport);
        final origin = tester.getRect(composer);
        final localFoot = defaultTargetPlatform == TargetPlatform.android
            ? 0.0
            : safeBottom;
        expect(
          tester.getRect(_sheet).bottom - origin.bottom,
          closeTo(localFoot > 12 ? localFoot : 12, 1),
        );
        expect(_dock, findsNothing);
        final viewport = tester.widget<DMessageScrollerViewport>(messages);
        viewport.scrollController!.jumpTo(700);
        await tester.pumpAndSettle();
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(messages),
            scrollDelta: const Offset(0, 160),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(composer), origin);
        expect(_dock, findsNothing);
        expect(
          find.byKey(const ValueKey('chat-composer-send')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets('the Chat tabs return after dismissing a channel', (
    tester,
  ) async {
    final shell = await _fixture(tester);
    final chat = find.byKey(const ValueKey('mobile-mode-panel/chat'));
    await tester.tap(chat);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Support').first);
    await tester.pumpAndSettle();
    expect(find.byType(ChatChannelView), findsOneWidget);
    expect(_dock, findsNothing);

    await tester.drag(_handle, const Offset(0, 180));
    await tester.pumpAndSettle();

    expect(shell.mobileNavigation.atRoot, isTrue);
    expect(find.byType(ChatChannelView).hitTestable(), findsNothing);
    expect(chat.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('chat-search-entry')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  for (final thread in [false, true]) {
    testWidgets(
      'chat reading sheet extends behind keyboard and keeps its content above it (thread: $thread)',
      (tester) async {
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        final shell = await _fixture(tester);
        shell.openChatChannel(10);
        if (thread) {
          shell.openChatThread(siteUrl: _site, channelId: 10, threadId: 3);
        }
        await shell.appSettings.setReduceMotion(true);
        await tester.pumpAndSettle();
        BorderRadius corners() =>
            tester
                    .widget<DPageSurface>(
                      find
                          .descendant(
                            of: _sheet,
                            matching: find.byType(DPageSurface),
                          )
                          .first,
                    )
                    .borderRadius!
                as BorderRadius;
        expect(corners().bottomLeft.x, 55);
        await tester.showKeyboard(
          find.descendant(
            of: find.byType(ComposerEditor),
            matching: find.byType(TextField),
          ),
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        tester.view.padding = const FakeViewPadding(top: 44);
        await tester.pumpAndSettle();
        await _capture(
          tester,
          'keyboard-corners-${thread ? 'thread' : 'channel'}',
        );
        expect(corners().topLeft.x, 31);
        expect(corners().bottomLeft.x, 0);
        expect(corners().bottomRight.x, 0);
        expect(
          tester.getRect(_sheet).bottom,
          tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('chat-composer'))).bottom,
          lessThanOrEqualTo(544),
        );
        expect(
          tester.getRect(find.byType(DMessageScrollerViewport)).bottom,
          lessThanOrEqualTo(544),
        );
        FocusManager.instance.primaryFocus?.unfocus();
        tester.view.viewInsets = FakeViewPadding.zero;
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        await tester.pumpAndSettle();
        expect(corners().bottomLeft.x, 55);
      },
      variant: _platforms,
    );
  }

  testWidgets(
    'dismissing the upload sheet keeps the chat composer steady as the keyboard returns',
    (tester) async {
      const safeArea = FakeViewPadding(top: 44, bottom: 34);
      const keyboard = FakeViewPadding(bottom: 300);
      tester.view.padding = safeArea;
      tester.view.viewPadding = safeArea;
      final shell = await _fixture(tester, direct: true);
      shell.openChatChannel(10);
      await tester.pumpAndSettle();

      final composer = find.byKey(const ValueKey('chat-composer'));
      final field = find.descendant(
        of: composer,
        matching: find.byType(TextField),
      );
      final uploadSheet = find.byWidgetPredicate(
        (widget) =>
            widget is DSheetContent &&
            widget.variant == DSheetVariant.adaptiveMenu,
      );
      await tester.showKeyboard(field);
      tester.view.viewInsets = keyboard;
      tester.view.padding = const FakeViewPadding(top: 44);
      await tester.pumpAndSettle();
      final composerBounds = tester.getRect(composer);
      final transcriptBounds = tester.getRect(
        find.byType(DMessageScrollerViewport),
      );

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      expect(uploadSheet, findsOneWidget);
      tester.view.viewInsets = FakeViewPadding.zero;
      tester.view.padding = safeArea;
      await tester.pumpAndSettle();
      expect(tester.getRect(composer), composerBounds);

      await tester.tapAt(const Offset(20, 100));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(uploadSheet, findsNothing);
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      expect(tester.getRect(composer), composerBounds);

      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      tester.view.padding = const FakeViewPadding(top: 44);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(composer), composerBounds);
      expect(
        tester.getRect(find.byType(DMessageScrollerViewport)),
        transcriptBounds,
      );

      tester.view.viewInsets = keyboard;
      await tester.pumpAndSettle();
      expect(tester.getRect(composer), composerBounds);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'chat page paint and navigation outline share keyboard animation',
    (tester) async {
      const keyboardChannel = MethodChannel('org.discourse.native/keyboard');
      Map<String, Object>? snapshot;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        keyboardChannel,
        (call) async => call.method == 'keyboardTransition' ? snapshot : false,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          keyboardChannel,
          null,
        ),
      );
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await _fixture(tester);
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      void expectCorners(double bottom) {
        final surface = tester.widget<DPageSurface>(
          find
              .descendant(of: _sheet, matching: find.byType(DPageSurface))
              .first,
        );
        final radius = surface.borderRadius! as BorderRadius;
        expect(radius.topLeft.x, 31);
        expect(radius.bottomLeft.x, closeTo(bottom, .01));
        final history = tester.widget<DHistoryTransition>(
          find.byType(DHistoryTransition),
        );
        expect(
          history.tabClipper!.borderRadius.bottomLeft.x,
          closeTo(bottom, .01),
        );
      }

      expectCorners(55);
      await tester.showKeyboard(
        find.descendant(
          of: find.byType(ComposerEditor),
          matching: find.byType(TextField),
        ),
      );
      snapshot = keyboardFramePayload();
      await sendKeyboardFrame(tester);
      await tester.pump();
      expectCorners(55);
      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      tester.view.padding = const FakeViewPadding(top: 44);
      await tester.pump(const Duration(milliseconds: 200));
      expectCorners(27.5);
      await _capture(tester, 'keyboard-corners-channel-midpoint');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump(const Duration(milliseconds: 200));
      expectCorners(0);
      snapshot = keyboardFramePayload(inset: 0);
      await sendKeyboardFrame(tester, inset: 0);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      await tester.pump(const Duration(milliseconds: 200));
      expectCorners(27.5);
      tester.view.viewInsets = FakeViewPadding.zero;
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      await tester.pumpAndSettle();
      expectCorners(55);
      snapshot = keyboardFramePayload(milliseconds: 0);
      await sendKeyboardFrame(tester, milliseconds: 0);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expectCorners(0);
      final child = showDDialog<void>(
        context: tester.element(_sheet),
        builder: (_, controller) => DDialogContent(
          children: [
            DButton(
              label: const Text('Close corner child'),
              onPressed: () => controller.close(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      snapshot = keyboardFramePayload(inset: 0, milliseconds: 0);
      await sendKeyboardFrame(tester, inset: 0, milliseconds: 0);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expectCorners(0);
      await tester.tap(find.text('Close corner child'));
      await tester.pumpAndSettle();
      await child;
      expectCorners(55);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final width in [320.0, 800.0]) {
    testWidgets('chat sheet keyboard, safe areas and reduced motion at $width', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await _fixture(tester, size: Size(width, 844));
      shell.openChatChannel(10);
      await shell.appSettings.setTextScale(AppTextScale.percent200);
      await shell.appSettings.setReduceMotion(true);
      await tester.pumpAndSettle();
      expect(tester.getRect(_sheet).width, width);
      expect(
        tester.getRect(_sheet).bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(_dock, findsNothing);
      expect(
        tester.getRect(find.byKey(const ValueKey('chat-composer-send'))).bottom,
        lessThanOrEqualTo(
          defaultTargetPlatform == TargetPlatform.android ? 798 : 814,
        ),
      );
      await tester.showKeyboard(
        find.descendant(
          of: find.byType(ComposerEditor),
          matching: find.byType(TextField),
        ),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = const FakeViewPadding(top: 44);
      await tester.pumpAndSettle();
      final send = find.byKey(const ValueKey('chat-composer-send'));
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(544));
      expect(_dock.hitTestable(), findsNothing);
      expect(
        tester.getRect(_sheet).bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        Colors.transparent,
      );
      final composer = find.byKey(const ValueKey('chat-composer'));
      expect(tester.getRect(composer).bottom, closeTo(532, .01));
      await _capture(
        tester,
        '${Theme.of(tester.element(_sheet)).platform.name}-keyboard-${width.toInt()}',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      tester.view.viewInsets = const FakeViewPadding();
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(_sheet).bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      await _capture(
        tester,
        '${Theme.of(tester.element(_sheet)).platform.name}-keyboard-closed-${width.toInt()}',
      );
      await _dismiss(tester);
      expect(shell.mobileNavigation.atRoot, isTrue);
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }
}
