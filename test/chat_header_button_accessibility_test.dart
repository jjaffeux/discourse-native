import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/app.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_header_button.dart';
import 'package:discourse_native/src/plugins/chat/chat_header_menu.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/user_menu.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';
import 'support/fakes.dart';

const _siteUrl = 'https://meta.discourse.org';

void main() {
  const desktopCases = [
    (1000.0, false, 0),
    (1000.0, true, 128),
    (1440.0, false, 128),
    (1440.0, true, 0),
  ];
  testWidgets(
    'desktop Chat header matches mockup control gaps across states',
    (tester) async {
      for (final (width, chatEnabled, count) in desktopCases) {
        await _pump(
          tester,
          width: width,
          chatEnabled: chatEnabled,
          mentionCount: count,
          bellCount: count,
        );
        final chatVisible = chatEnabled;
        expect(
          find.byKey(ChatHeaderButton.buttonKey),
          chatVisible ? findsOneWidget : findsNothing,
        );
        final controls = [
          find.byType(DInputGroup),
          if (chatVisible) find.byKey(ChatHeaderButton.buttonKey),
          find.byKey(UserMenuButton.bellKey),
        ];
        for (var index = 1; index < controls.length; index++) {
          final previous = tester.getRect(controls[index - 1]);
          final current = tester.getRect(controls[index]);
          expect(
            current.left - previous.right,
            closeTo(index == 1 ? 11 : 6, .01),
            reason:
                'Width $width, Chat $chatEnabled, count $count, control $index',
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.fuchsia,
    }),
  );

  const mobileCases = [
    (390.0, false, 0),
    (390.0, true, 128),
    (430.0, false, 128),
    (430.0, true, 0),
  ];
  testWidgets(
    'mobile header keeps account gaps across Chat and unread states',
    (tester) async {
      for (final (width, chatEnabled, count) in mobileCases) {
        await _pump(
          tester,
          width: width,
          chatEnabled: chatEnabled,
          mentionCount: count,
          bellCount: count,
        );
        expect(find.byKey(ChatHeaderButton.buttonKey), findsNothing);
        _expectMobileHeaderGaps(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final width in [320.0, 390.0]) {
    testWidgets(
      'real macOS header fits large notification counts at $width and 200%',
      (tester) async {
        final previous = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        try {
          await _pump(tester, mentionCount: 128, bellCount: 128, width: width);
          expect(tester.takeException(), isNull);
          expect(find.byKey(ForumSearch.inputKey), findsOneWidget);
          final chat = tester.getRect(find.byKey(ChatHeaderButton.buttonKey));
          final bell = tester.getRect(find.byKey(UserMenuButton.bellKey));
          final avatar = tester.getRect(find.byKey(UserMenuButton.avatarKey));
          expect(chat.overlaps(bell), isFalse);
          expect(bell.overlaps(avatar), isFalse);
          expect(chat.left, greaterThanOrEqualTo(0));
          expect(chat.top, greaterThanOrEqualTo(53));
          expect(avatar.right, lessThanOrEqualTo(width));
          await tester.tap(find.byKey(UserMenuButton.bellKey));
          await tester.pumpAndSettle();
          expect(find.byType(UserMenuPanel), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          debugDefaultTargetPlatformOverride = previous;
        }
      },
    );
  }

  testWidgets(
    'large mobile header counts fit both widths at 200% text',
    (tester) async {
      for (final width in [320.0, 390.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, mentionCount: 128, bellCount: 128, width: width);
        expect(tester.takeException(), isNull);
        expect(find.byKey(ChatHeaderButton.buttonKey), findsNothing);
        final search = tester.getRect(
          find.byKey(const ValueKey('mobile-search-button')),
        );
        final notifications = tester.getRect(
          find.byKey(const ValueKey('mobile-mode-notifications')),
        );
        expect(search.overlaps(notifications), isFalse);
        expect(find.byKey(UserMenuButton.bellKey), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('mobile-header')),
            matching: find.byKey(UserMenuButton.avatarKey),
          ),
          findsNothing,
        );
        for (final rect in [search, notifications]) {
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(width));
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('unread chat has one descriptive keyboard button', (
    tester,
  ) async {
    await _pump(tester, unreadCount: 4);
    final semantics = tester.ensureSemantics();
    try {
      final button = find.byKey(ChatHeaderButton.buttonKey);
      expect(button, findsOneWidget);
      final count = find.byKey(ChatHeaderButton.unreadDotKey);
      expect(tester.widget<Text>(count).data, '4');
      expect(find.byKey(ChatHeaderButton.urgentBadgeKey), findsNothing);
      expect(find.byTooltip('Chat, 4 unread messages'), findsOneWidget);
      final control = tester.widget<DButton>(button);
      expect(control.variant, DButtonVariant.ghost);
      expect(control.backgroundColor, isNull);
      expect(control.foregroundColor, isNotNull);
      expect(tester.getSize(button).height, 36);
      expect(tester.getSize(button).width, greaterThan(34));
      expect(
        tester.getSemantics(button),
        isSemantics(
          label: 'Chat, 4 unread messages',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );

      final controller = ShellScope.read(tester.element(button));
      final focus = _focusButton(tester, button);
      await tester.pumpAndSettle();

      expect(focus.hasPrimaryFocus, isTrue);
      expect(
        tester.getSemantics(button),
        isSemantics(isFocusable: true, isFocused: true),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHeaderMenu), findsOneWidget);
      expect(tester.widget<DButton>(button).variant, DButtonVariant.primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHeaderMenu), findsNothing);
      expect(controller.currentContent?.id, 'latest');
    } finally {
      semantics.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('bell sets its count beside it and fills only while open', (
    tester,
  ) async {
    await _pump(tester, bellCount: 3);
    final button = find.byKey(UserMenuButton.bellKey);
    final badge = find.byKey(UserMenuButton.unreadDotKey);
    expect(tester.widget(badge), isA<DBadge>());
    expect(
      find.descendant(of: badge, matching: find.text('3')),
      findsOneWidget,
    );
    final glyph = tester.getRect(
      find.descendant(of: button, matching: find.byType(DIcon)),
    );
    expect(tester.getRect(badge).left - glyph.right, 5);
    expect(tester.getRect(badge).center.dy, closeTo(glyph.center.dy, .5));
    expect(tester.widget<DButton>(button).variant, DButtonVariant.ghost);
    expect(
      find.descendant(of: button, matching: find.byType(DSeparator)),
      findsNothing,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(UserMenuPanel), findsOneWidget);
    expect(badge, findsNothing);
    expect(tester.widget<DButton>(button).variant, DButtonVariant.primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<DButton>(button).variant, DButtonVariant.ghost);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('urgent chat announces the uncapped count only once', (
    tester,
  ) async {
    await _pump(tester, mentionCount: 103);
    final semantics = tester.ensureSemantics();
    try {
      final button = find.byKey(ChatHeaderButton.buttonKey);
      final badge = find.byKey(ChatHeaderButton.urgentBadgeKey);
      expect(
        find.descendant(of: button, matching: find.text('99+')),
        findsOneWidget,
      );
      expect(find.byTooltip('Chat, 103 urgent messages'), findsOneWidget);

      final capsule = tester.widget<DButton>(button);
      expect(capsule.variant, DButtonVariant.ghost);
      expect(capsule.backgroundColor, isNull);
      expect(tester.getRect(button).contains(tester.getTopLeft(badge)), isTrue);
      expect(
        tester.getRect(button).contains(tester.getBottomRight(badge)),
        isTrue,
      );

      final node = tester.getSemantics(button);
      expect(node.label, 'Chat, 103 urgent messages');
      expect(node.tooltip, isEmpty);
      expect(
        node,
        isSemantics(
          label: 'Chat, 103 urgent messages',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
    } finally {
      semantics.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final mode in [
    ChatSeparateSidebarMode.never,
    ChatSeparateSidebarMode.always,
    ChatSeparateSidebarMode.fullscreen,
  ]) {
    testWidgets('desktop full-page chat with ${mode.wireName} sidebar mode', (
      tester,
    ) async {
      final shell = await _pump(tester, mentionCount: 3, sidebarMode: mode);
      final previous = shell.currentContent;
      final button = find.byKey(ChatHeaderButton.buttonKey);
      expect(find.byKey(ChatHeaderButton.urgentBadgeKey), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHeaderMenu), findsOneWidget);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'chat-c-9');
      expect(button, findsOneWidget);
      expect(find.byKey(ChatHeaderButton.urgentBadgeKey), findsNothing);
      expect(find.byKey(ChatHeaderButton.unreadDotKey), findsNothing);
      expect(tester.widget<DButton>(button).tooltip, 'Chat');

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(
        shell.currentContent?.id,
        mode == ChatSeparateSidebarMode.never ? 'chat-c-9' : previous?.id,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // Mobile has no header shortcut, so fullscreen takes the same path as always.
  for (final mode in [
    ChatSeparateSidebarMode.never,
    ChatSeparateSidebarMode.always,
  ]) {
    testWidgets(
      'mobile omits the chat shortcut before and after opening chat with ${mode.wireName} sidebar mode',
      (tester) async {
        final shell = await _pump(
          tester,
          mentionCount: 3,
          sidebarMode: mode,
          width: 390,
        );
        final button = find.byKey(ChatHeaderButton.buttonKey);
        expect(button, findsNothing);
        _expectMobileHeaderGaps(tester);
        shell.pluginSession.require(chatShellService).openChannels();
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'chat-channels');
        expect(button, findsNothing);
        _expectMobileHeaderGaps(tester);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets(
    'chat header respects both site and account availability',
    (tester) async {
      for (final scenario in [
        (siteEnabled: false, userEnabled: true),
        (siteEnabled: true, userEnabled: false),
      ]) {
        await _pump(
          tester,
          siteEnabled: scenario.siteEnabled,
          userEnabled: scenario.userEnabled,
          width: 390,
        );
        expect(find.byKey(ChatHeaderButton.buttonKey), findsNothing);
        if (find
            .byKey(const ValueKey('mobile-search-button'))
            .evaluate()
            .isNotEmpty) {
          _expectMobileHeaderGaps(tester);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}

void _expectMobileHeaderGaps(WidgetTester tester) {
  final search = find.byKey(const ValueKey('mobile-search-button'));
  final header = tester.getRect(find.byKey(const ValueKey('mobile-header')));
  expect(tester.getRect(search).right, closeTo(header.right - 14, .01));
  expect(search.hitTestable(), findsOneWidget);
  expect(find.byKey(UserMenuButton.bellKey), findsNothing);
  expect(
    find.byKey(const ValueKey('mobile-mode-notifications')).hitTestable(),
    findsOneWidget,
  );
  expect(tester.takeException(), isNull);
}

Future<ShellController> _pump(
  WidgetTester tester, {
  int unreadCount = 0,
  int mentionCount = 0,
  int bellCount = 0,
  bool chatEnabled = true,
  double width = 1440,
  bool siteEnabled = true,
  bool userEnabled = true,
  ChatSeparateSidebarMode sidebarMode = ChatSeparateSidebarMode.never,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final user = DiscourseUser(
    id: 7,
    username: 'reader',
    name: 'Reader',
    plugins: PluginData.none.withValue(
      chatCurrentUserDataKey,
      ChatCurrentUser(hasChatEnabled: userEnabled, lastChannelId: 9),
    ),
  );
  final config = SiteConfig(
    plugins: PluginData.none.withValue(
      chatSettingsDataKey,
      ChatSettings(chatEnabled: siteEnabled, separateSidebarMode: sidebarMode),
    ),
  );
  final site = instance(
    'meta.discourse.org',
  ).copyWith(user: user, config: config);
  final channel = ChatChannel(
    id: 9,
    title: 'Bugs',
    kind: ChatChannelKind.category,
    slug: 'bugs',
    membership: const ChatMembership(following: true),
    tracking: ChatTracking(
      unreadCount: unreadCount,
      mentionCount: mentionCount,
    ),
  );
  final api = FakeDiscourseApi(
    user: user,
    siteConfigs: {_siteUrl: config},
    totals: chatNotificationTotals(
      unreadNotifications: bellCount,
      available: chatEnabled,
    ),
    feeds: const {'/latest.json': []},
    chatChannelsBySite: {
      _siteUrl: ChatChannels(
        public: [channel],
        direct: const [],
        presence: const ChatPresence(),
      ),
    },
    chatMessagesByKey: {
      FakeDiscourseApi.chatMessagesKey(9): (
        messages: const <ChatMessage>[],
        canLoadMorePast: false,
        canLoadMoreFuture: false,
        targetMessageId: null,
      ),
    },
  );

  await tester.pumpWidget(
    DiscourseApp(
      store: FakeInstanceStore([site]),
      api: api,
      authenticator: FakeAuthenticator()..keys[_siteUrl] = 'api-key',
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      initialRootMode: ShellRootMode.forum,
      pluginManifest: bundledWidgetTestManifest,
    ),
  );
  await tester.pumpAndSettle();
  final shell = tester
      .widget<ShellScope>(find.byType(ShellScope).first)
      .notifier!;
  shell.closeMobileSidebar();
  await tester.pumpAndSettle();
  return shell;
}

FocusNode _focusButton(WidgetTester tester, Finder button) {
  final inkWell = find.descendant(of: button, matching: find.byType(InkWell));
  expect(inkWell, findsOneWidget);
  final focusChild = find
      .descendant(of: inkWell, matching: find.byType(MouseRegion))
      .first;
  final focus = Focus.of(tester.element(focusChild));
  focus.requestFocus();
  return focus;
}
