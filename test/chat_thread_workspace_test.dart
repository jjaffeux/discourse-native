import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show CheckedState;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/data/user_api_key.dart';
import 'package:discourse_native/src/foundation/icons/d_native_icons.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_message_tile.dart';
import 'package:discourse_native/src/plugins/chat/chat_notification_counter.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread_panel_width_store.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread_view.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/cooked_html.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'support/bundled_plugins.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';

const String _siteUrl = 'https://meta.discourse.org';
const _messageList = ValueKey('d-message-scroller-list');
const int _channelId = 9;
const int _threadId = 3;
const String _channelTitle = 'Support';
const String _threadTitle = 'Rate limiting logging added by Discourse';
const DiscourseUser _reader = DiscourseUser(
  id: 7,
  username: 'reader',
  name: 'Reader',
);

const ChatChannel _channel = ChatChannel(
  id: _channelId,
  title: _channelTitle,
  kind: ChatChannelKind.category,
  membership: ChatMembership(following: true),
  threadingEnabled: true,
);

const ChatThread _thread = ChatThread(
  id: _threadId,
  channelId: _channelId,
  status: 'open',
  replyCount: 5,
  title: _threadTitle,
  membership: ChatThreadMembership(
    threadId: _threadId,
    notificationLevel: ChatThreadNotificationLevel.tracking,
  ),
);

const ChatThread _editableThread = ChatThread(
  id: _threadId,
  channelId: _channelId,
  status: 'open',
  replyCount: 5,
  title: _threadTitle,
  membership: ChatThreadMembership(
    threadId: _threadId,
    notificationLevel: ChatThreadNotificationLevel.tracking,
  ),
  originalMessage: ChatThreadOriginalMessage(
    id: 10,
    channelId: _channelId,
    author: ChatMessageAuthor(id: 7, username: 'reader', name: 'Reader'),
  ),
);

const ChatMessage _threadOriginal = ChatMessage(
  id: 41,
  channelId: _channelId,
  cooked: '<p>Original message inside the thread</p>',
  author: ChatMessageAuthor(id: 2, username: 'sam', name: 'Sam'),
  threadId: _threadId,
  thread: ChatThreadPreview(threadId: _threadId, replyCount: 5),
);

const ChatMessage _channelOriginal = ChatMessage(
  id: 10,
  channelId: _channelId,
  cooked: '<p>Open the existing thread</p>',
  author: ChatMessageAuthor(id: 2, username: 'sam', name: 'Sam'),
  threadId: _threadId,
  thread: ChatThreadPreview(
    threadId: _threadId,
    replyCount: 5,
    lastReplyId: 41,
  ),
);

const ChatMessagePage _channelPage = (
  messages: <ChatMessage>[_channelOriginal],
  canLoadMorePast: false,
  canLoadMoreFuture: false,
  targetMessageId: null,
);

const ChatMessagePage _threadPage = (
  messages: <ChatMessage>[_threadOriginal],
  canLoadMorePast: false,
  canLoadMoreFuture: false,
  targetMessageId: null,
);

ChatMessagePage _workspaceMessagesPage(int first, {int? threadId}) => (
  messages: [
    for (var id = first; id < first + 80; id++)
      ChatMessage(
        id: id,
        channelId: _channelId,
        cooked: '<p>Message $id</p>',
        author: const ChatMessageAuthor(id: 2, username: 'sam', name: 'Sam'),
        createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: id)),
        threadId: threadId,
      ),
  ],
  canLoadMorePast: false,
  canLoadMoreFuture: false,
  targetMessageId: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  testWidgets('Back preserves a loaded channel when the network goes offline', (
    tester,
  ) async {
    final fixture = await _fixture();
    addTearDown(fixture.shell.dispose);
    fixture.shell.openChatChannel(_channelId);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);
    final channelText = find.text(
      'Open the existing thread',
      findRichText: true,
    );
    expect(channelText, findsOneWidget);
    expect(fixture.api.chatMessagesRequested, hasLength(1));

    fixture.shell.openChatThread(
      siteUrl: _siteUrl,
      channelId: _channelId,
      threadId: _threadId,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatThreadView), findsOneWidget);
    fixture.api.chatMessagesByKey.remove('9');
    expect(fixture.shell.handleBack(canReturnToSidebar: false), isTrue);
    await tester.pumpAndSettle();

    expect(channelText, findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
  ]) {
    testWidgets('thread composer focus follows $platform at both widths', (
      tester,
    ) async {
      for (final width in [390.0, 1000.0]) {
        final fixture = await _fixture();
        addTearDown(fixture.shell.dispose);

        await _pumpWorkspace(
          tester,
          fixture.shell,
          width: width,
          platform: platform,
        );

        final fieldFinder = find.descendant(
          of: find.byType(ChatThreadView),
          matching: find.byType(TextField),
        );
        final field = tester.widget<TextField>(fieldFinder);
        final autofocus = platform == TargetPlatform.macOS;
        expect(
          field.focusNode!.hasPrimaryFocus,
          autofocus,
          reason: '$platform at $width',
        );
        expect(tester.testTextInput.isVisible, autofocus);

        fixture.shell.openChatThread(
          siteUrl: _siteUrl,
          channelId: _channelId,
          threadId: _threadId,
          focusComposer: true,
        );
        await tester.pumpAndSettle();
        expect(
          field.focusNode!.hasPrimaryFocus,
          autofocus,
          reason: '$platform at $width',
        );
        expect(tester.testTextInput.isVisible, autofocus);

        await tester.tap(fieldFinder);
        await tester.pumpAndSettle();
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets(
    'the thread send control settles only once every staged reply is delivered',
    (tester) async {
      final fixture = await _fixture();
      addTearDown(fixture.shell.dispose);
      final firstGate = Completer<void>();
      fixture.api.chatSendGate = firstGate;
      await _pumpWorkspace(tester, fixture.shell, width: 1000);
      final threadView = find.byType(ChatThreadView);
      final field = find.descendant(
        of: threadView,
        matching: find.byType(TextField),
      );
      final send = find.descendant(
        of: threadView,
        matching: find.byKey(const ValueKey('chat-composer-send')),
      );
      DButton sendButton() => tester.widget<DButton>(send);
      expect(
        field,
        findsOneWidget,
        reason: 'the composer opens once the thread detail has loaded',
      );

      await tester.enterText(field, 'first reply');
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      expect(sendButton().loading, isTrue);

      await tester.enterText(field, 'second reply');
      await tester.pump();
      sendButton().onPressed!();
      await tester.pump();
      expect(sendButton().loading, isTrue);

      final secondGate = Completer<void>();
      fixture.api.chatSendGate = secondGate;
      firstGate.complete();
      await tester.pump();
      await tester.pump();
      expect(fixture.api.chatMessagesSent.map((sent) => sent.message), [
        'first reply',
        'second reply',
      ]);
      expect(
        fixture.api.chatMessagesSent.map((sent) => sent.threadId),
        everyElement(_threadId),
      );
      expect(
        sendButton().loading,
        isTrue,
        reason: 'the second reply is still on its way',
      );

      secondGate.complete();
      await tester.pump();
      await tester.pump();
      expect(
        sendButton().loading,
        isFalse,
        reason: 'both replies have been delivered',
      );
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  for (final width in const [390.0, 1000.0]) {
    testWidgets(
      'thread route replaces the channel at ${width.toInt()} logical pixels',
      (tester) async {
        final fixture = await _fixture();
        addTearDown(fixture.shell.dispose);

        await _pumpWorkspace(tester, fixture.shell, width: width);

        expect(fixture.shell.currentContent?.id, 'chat-c-9-t-3');
        expect(find.byType(ChatThreadWorkspace), findsOneWidget);
        expect(find.byType(ChatChannelView), findsNothing);
        expect(find.byTooltip('Back'), findsNothing);
        await _openThreadActions(tester);
        expect(find.byTooltip('Back'), findsOneWidget);
        expect(find.text(_threadTitle), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is DButton &&
                widget.tooltip?.startsWith('Thread notifications:') == true,
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Close thread'), findsNothing);
        expect(find.bySemanticsLabel('Thread pane width'), findsNothing);
        _expectThreadBodyTargets(tester);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();

        expect(fixture.shell.currentContent?.id, 'chat-c-9');
        expect(find.byType(ChatThreadWorkspace), findsNothing);
        expect(find.byType(ChatChannelView), findsOneWidget);
      },
    );
  }

  testWidgets(
    'untitled threads use the original message as their conversation title',
    (tester) async {
      final fixture = await _fixture(
        thread: _thread.copyWith(
          clearTitle: true,
          originalMessage: const ChatThreadOriginalMessage(
            id: 10,
            channelId: _channelId,
            author: ChatMessageAuthor(id: 2, username: 'sam'),
            cooked: '<p>A title &amp; details</p>',
          ),
        ),
      );
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(tester, fixture.shell, width: 390);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-thread-title-action')),
          matching: find.text('A title & details'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Thread in #Support', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the Settings modal releases and restores the active thread view',
    (tester) async {
      final fixture = await _fixture();
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(tester, fixture.shell, width: 1000);

      final tracker = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == _siteUrl,
      );
      const threadChannel = '/chat/9/thread/3';
      expect(tracker.pluginChannelCallbacks[threadChannel], isNotEmpty);

      expect(fixture.shell.openAppSettingsModal(), isTrue);
      expect(tracker.pluginChannelCallbacks[threadChannel], isEmpty);

      fixture.shell.closeAppSettingsModal();
      expect(tracker.pluginChannelCallbacks[threadChannel], isNotEmpty);
    },
  );

  testWidgets(
    'expanded thread route shows channel and thread panes at 1440 logical pixels',
    (tester) async {
      SharedPreferences.setMockInitialValues(const {
        ChatThreadPanelWidthStore.storageKey: 480.0,
      });
      final fixture = await _fixture();
      addTearDown(fixture.shell.dispose);
      final semantics = tester.ensureSemantics();
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await _pumpWorkspace(tester, fixture.shell, width: 1440);

        expect(fixture.shell.currentContent?.id, 'chat-c-9-t-3');
        expect(find.byType(ChatThreadWorkspace), findsOneWidget);
        expect(find.byType(ChatChannelView), findsOneWidget);
        expect(find.byType(ChatThreadView), findsOneWidget);
        expect(find.byTooltip('Back'), findsNothing);
        expect(find.text(_channelTitle), findsOneWidget);
        expect(find.text(_threadTitle), findsOneWidget);
        await _openThreadActions(tester);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is DButton &&
                widget.tooltip?.startsWith('Thread notifications:') == true,
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Close thread'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('chat-thread-title-action')),
        );
        await tester.pumpAndSettle();
        final channelPane = find.byKey(const ValueKey('chat-channel-pane'));
        final threadPane = find.byKey(const ValueKey('chat-thread-pane'));
        _expectThreadBodyTargets(tester);
        expect(
          tester
              .widgetList<ChatUploadDropRegion>(
                find.byType(ChatUploadDropRegion),
              )
              .map((region) => region.title),
          containsAll([
            'Drop files to upload to #$_channelTitle',
            'Drop files to upload to this thread',
          ]),
        );

        final divider = find.bySemanticsLabel('Thread pane width');
        expect(divider, findsOneWidget);
        expect(tester.getSize(divider).width, 1);
        final border = find.byKey(const ValueKey('chat-thread-divider-border'));
        expect(tester.getSize(border), Size(1, tester.getSize(divider).height));
        final channelStream = find.descendant(
          of: channelPane,
          matching: find.byKey(_messageList),
        );
        final threadStream = find.descendant(
          of: threadPane,
          matching: find.byKey(_messageList),
        );
        final channelWidth = tester.getSize(channelPane).width;
        final threadWidth = tester.getSize(threadPane).width;
        final channelPadding =
            tester.widget<SuperListView>(channelStream).padding! as EdgeInsets;
        final threadPadding =
            tester.widget<SuperListView>(threadStream).padding! as EdgeInsets;
        final channelInset = ((channelWidth - 825) / 2).clamp(
          0.0,
          double.infinity,
        );
        final threadInset = ((threadWidth - 825) / 2).clamp(
          0.0,
          double.infinity,
        );
        expect(tester.getSize(channelStream).width, channelWidth);
        expect(tester.getSize(threadStream).width, threadWidth);
        expect(channelPadding.left, closeTo(channelInset, 0.001));
        expect(channelPadding.right, closeTo(channelInset, 0.001));
        expect(threadPadding.left, closeTo(threadInset, 0.001));
        expect(threadPadding.right, closeTo(threadInset, 0.001));
        expect(channelPadding.vertical, 16);
        expect(threadPadding.vertical, 16);
        expect(
          tester
              .getSize(
                find.descendant(
                  of: channelPane,
                  matching: find.byType(ChatComposer),
                ),
              )
              .width,
          channelWidth,
        );
        expect(
          tester
              .getSize(
                find.descendant(
                  of: threadPane,
                  matching: find.byType(ChatComposer),
                ),
              )
              .width,
          threadWidth,
        );
        expect(
          tester.getTopRight(channelPane).dx,
          tester.getTopLeft(border).dx,
        );
        expect(tester.getTopRight(border).dx, tester.getTopLeft(threadPane).dx);
        final theme = Theme.of(tester.element(border));
        expect(
          tester
              .widget<ColoredBox>(
                find.descendant(of: border, matching: find.byType(ColoredBox)),
              )
              .color,
          theme.shell.divider,
        );
        final node = tester.getSemantics(divider);
        final data = node.getSemanticsData();
        expect(data.value, '480 pixels');
        expect(data.increasedValue, '504 pixels');
        expect(data.decreasedValue, '456 pixels');
        expect(data.hasAction(SemanticsAction.increase), isTrue);
        expect(data.hasAction(SemanticsAction.decrease), isTrue);

        tester.platformDispatcher.onSemanticsActionEvent!(
          SemanticsActionEvent(
            type: SemanticsAction.increase,
            viewId: tester.view.viewId,
            nodeId: node.id,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          (await SharedPreferences.getInstance()).getDouble(
            ChatThreadPanelWidthStore.storageKey,
          ),
          504,
        );

        await _openThreadActions(tester);
        await tester.tap(find.byTooltip('Close thread'));
        await tester.pumpAndSettle();

        expect(fixture.shell.currentContent?.id, 'chat-c-9');
        expect(find.byType(ChatThreadWorkspace), findsNothing);
        expect(find.byType(ChatChannelView), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
        semantics.dispose();
      }
    },
  );

  testWidgets('split route moves only the active chat stream', (tester) async {
    final fixture = await _fixture(
      channelPage: _workspaceMessagesPage(1),
      threadPage: _workspaceMessagesPage(101, threadId: _threadId),
    );
    addTearDown(fixture.shell.dispose);

    await _pumpWorkspace(tester, fixture.shell, width: 1440);

    final channelList = find.descendant(
      of: find.byKey(const ValueKey('chat-channel-pane')),
      matching: find.byKey(_messageList),
    );
    final threadList = find.descendant(
      of: find.byKey(const ValueKey('chat-thread-pane')),
      matching: find.byKey(_messageList),
    );
    final channelScroll = tester
        .widget<SuperListView>(channelList)
        .controller!
        .position;
    final threadScroll = tester
        .widget<SuperListView>(threadList)
        .controller!
        .position;
    expect(channelScroll.pixels, 0);
    expect(threadScroll.pixels, 0);

    final focusedEditors = tester
        .widgetList<EditableText>(find.byType(EditableText))
        .where((editor) => editor.focusNode.hasFocus);
    expect(focusedEditors, hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(channelScroll.pixels, 0);
    expect(threadScroll.pixels, 0);

    // Interacting with the thread gives its list shortcut ownership without
    // moving the channel beside it.
    await tester.tap(threadList);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(channelScroll.pixels, 0);
    expect(threadScroll.pixels, closeTo(threadScroll.maxScrollExtent, 0.1));
    expect(threadScroll.pixels, greaterThan(0));

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(threadScroll.pixels, 0);

    // Interacting with the channel transfers shortcut ownership to its pane.
    await tester.tap(channelList);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();

    expect(channelScroll.pixels, closeTo(channelScroll.maxScrollExtent, 0.1));
    expect(channelScroll.pixels, greaterThan(0));
    expect(threadScroll.pixels, 0);
  });

  for (final width in [390.0, 1440.0]) {
    testWidgets('rendered conversation headers in the workspace at $width', (
      tester,
    ) async {
      await (FontLoader(
        'HeaderReview',
      )..addFont(rootBundle.load('assets/fonts/OpenSans.ttf'))).load();
      final fixture = await _fixture(
        channelPage: _workspaceMessagesPage(1),
        threadPage: _workspaceMessagesPage(101, threadId: _threadId),
      );
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(
        tester,
        fixture.shell,
        width: width,
        render: true,
        platform: width < 500 ? TargetPlatform.iOS : TargetPlatform.macOS,
      );
      expect(
        find.byKey(const ValueKey('chat-thread-compact-header')),
        findsOneWidget,
      );
      await _exportWorkspace(tester, '${width.toInt()}-latest');
      for (final list in tester.widgetList<SuperListView>(
        find.byKey(_messageList),
      )) {
        list.controller!.position.jumpTo(
          list.controller!.position.maxScrollExtent,
        );
      }
      await tester.pumpAndSettle();
      expect(
        find.text('Thread in #Support', findRichText: true),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('chat-thread-header')), findsOneWidget);
      expect(find.byTooltip('Thread notifications: Tracking'), findsNothing);
      await _exportWorkspace(tester, '${width.toInt()}-full');
      final list = find.descendant(
        of: find.byType(ChatThreadView),
        matching: find.byKey(_messageList),
      );
      final position = tester.widget<SuperListView>(list).controller!.position;
      position.jumpTo(position.maxScrollExtent - 700);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-thread-compact-header')),
        findsOneWidget,
      );
      await _exportWorkspace(tester, '${width.toInt()}-compact');
      await _openThreadActions(tester);
      expect(find.byTooltip('Thread notifications: Tracking'), findsOneWidget);
      await _exportWorkspace(tester, '${width.toInt()}-actions');
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [1000.0, 1440.0]) {
    testWidgets('chat pane headers follow their transcript at $width pixels', (
      tester,
    ) async {
      final fixture = await _fixture(
        channelPage: _workspaceMessagesPage(1),
        threadPage: _workspaceMessagesPage(101, threadId: _threadId),
      );
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(tester, fixture.shell, width: width);
      final threadTitle = find.text(_threadTitle);
      final channelTitle = find.text(_channelTitle);
      final panes = [
        (find.byType(ChatThreadView), threadTitle),
        if (width == 1440) (find.byType(ChatChannelView), channelTitle),
      ];
      for (final (pane, title) in panes) {
        final list = find.descendant(
          of: pane,
          matching: find.byKey(_messageList),
        );
        final stream = find.descendant(
          of: pane,
          matching: find.byType(ChatMessageStream),
        );
        final composer = find.descendant(
          of: pane,
          matching: find.byType(ChatComposer),
        );
        final position = tester
            .widget<SuperListView>(list)
            .controller!
            .position;
        final held = tester.element(stream);
        final composerTop = tester.getTopLeft(composer).dy;
        final viewport = tester.getRect(list);
        // Each pane installs the topic's Native edge fades even in a host
        // without an application-wide Native scroll behavior.
        expect(
          find.descendant(
            of: pane,
            matching: find.ancestor(
              of: list,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is ScrollConfiguration &&
                    widget.behavior is DScrollBehavior,
              ),
            ),
          ),
          findsOneWidget,
        );
        position.jumpTo(700);
        await tester.pumpAndSettle();
        expect(title.hitTestable(), findsOneWidget);

        Future<void> wheel(double delta) async {
          // pumpAndSettle waits for the motion, but the completed header also
          // holds its position before accepting a reversal.
          await tester.pump(Duration(milliseconds: const DHeaderTuning().hold));
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(list),
              scrollDelta: Offset(0, delta),
            ),
          );
          await tester.pumpAndSettle();
        }

        await wheel(200);
        expect(title.hitTestable(), findsNothing);
        expect(tester.element(stream), same(held));
        expect(tester.getRect(list), viewport);
        expect(tester.getTopLeft(composer).dy, composerTop);
        if (width == 1440) {
          expect(
            (pane == panes.first.$1 ? channelTitle : threadTitle).hitTestable(),
            findsOneWidget,
          );
        }
        await wheel(-20);
        // A small reversal stays within the Native header's 40px slack.
        expect(title.hitTestable(), findsNothing);
        await wheel(-40);
        expect(title.hitTestable(), findsOneWidget);
        await wheel(100);
        expect(title.hitTestable(), findsNothing);
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        position.jumpTo(position.maxScrollExtent - 40);
        await tester.pumpAndSettle();
        await wheel(-40);
        expect(title.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(composer).dy, composerTop);
        expect(tester.takeException(), isNull);
      }
    });
  }

  for (final width in const [390.0, 1440.0]) {
    testWidgets(
      'a forum totals change does not rebuild held messages at $width pixels',
      (tester) async {
        final fixture = await _fixture(
          channelPage: _workspaceMessagesPage(1),
          threadPage: _workspaceMessagesPage(101, threadId: _threadId),
        );
        addTearDown(fixture.shell.dispose);
        await _pumpWorkspace(tester, fixture.shell, width: width);
        final held = find
            .byType(CookedHtml, skipOffstage: false)
            .evaluate()
            .toSet();
        expect(
          find.descendant(
            of: find.byType(ChatThreadView),
            matching: find.byType(CookedHtml, skipOffstage: false),
          ),
          findsAtLeastNWidgets(10),
        );
        final shell = fixture.shell.pluginSession.require(chatShellService);
        var shellChanges = 0;
        void countShellChange() => shellChanges++;
        shell.addListener(countShellChange);
        addTearDown(() => shell.removeListener(countShellChange));
        final rebuilt = _recordMessageRebuilds();

        FakeSiteTracker.built
            .lastWhere((tracker) => tracker.siteUrl == _siteUrl)
            .deliverNotification(const {'all_unread_notifications_count': 3});
        // Forum totals do not change the Chat shell projection.
        fixture.shell.notifyListeners();
        await tester.pumpAndSettle();

        expect(shellChanges, 0);
        expect(rebuilt, isEmpty);
        expect(
          find.byType(CookedHtml, skipOffstage: false).evaluate().toSet(),
          held,
        );
      },
    );

    testWidgets(
      'account changes that rows do not read keep held messages at $width pixels',
      (tester) async {
        final fixture = await _fixture(
          channelPage: _workspaceMessagesPage(1),
          threadPage: _workspaceMessagesPage(101, threadId: _threadId),
        );
        addTearDown(fixture.shell.dispose);
        await _pumpWorkspace(tester, fixture.shell, width: width);
        final held = find
            .byType(CookedHtml, skipOffstage: false)
            .evaluate()
            .toSet();
        expect(
          find.descendant(
            of: find.byType(ChatThreadView),
            matching: find.byType(CookedHtml, skipOffstage: false),
          ),
          findsAtLeastNWidgets(10),
        );
        final shell = fixture.shell.pluginSession.require(chatShellService);
        var shellChanges = 0;
        void countShellChange() => shellChanges++;
        shell.addListener(countShellChange);
        addTearDown(() => shell.removeListener(countShellChange));
        final tracker = FakeSiteTracker.built.lastWhere(
          (tracker) => tracker.siteUrl == _siteUrl,
        );
        final rebuilt = _recordMessageRebuilds();

        // Each replaces the account record the rows' permission checks read.
        tracker.deliverPluginMessage('/user-drafts/7', const {
          'draft_count': 4,
        });
        await tester.pumpAndSettle();
        tracker.deliverPluginMessage('/user-status', const {
          '7': {'description': 'In a meeting', 'emoji': 'calendar'},
        });
        await tester.pumpAndSettle();

        expect(shell.currentUser?.draftCount, 4);
        expect(shell.currentUser?.status?.description, 'In a meeting');
        expect(shellChanges, 2);
        expect(rebuilt, isEmpty);
        expect(
          find.byType(CookedHtml, skipOffstage: false).evaluate().toSet(),
          held,
        );
      },
    );

    testWidgets(
      'the thread pane follows the site settings and account at $width pixels',
      (tester) async {
        final siteConfigGate = Completer<void>();
        final sessionUser = Completer<DiscourseUser>();
        const sam = ChatMessageAuthor(id: 2, username: 'sam', name: 'Sam');
        final fixture = await _fixture(
          threadPage: (
            messages: [
              ChatMessage(
                id: 201,
                channelId: _channelId,
                cooked: '<p>Before the pause</p>',
                author: sam,
                createdAt: DateTime.utc(2026, 8, 1, 10),
                threadId: _threadId,
              ),
              ChatMessage(
                id: 202,
                channelId: _channelId,
                cooked: '<p>After the pause</p>',
                author: sam,
                createdAt: DateTime.utc(2026, 8, 4, 10),
                threadId: _threadId,
              ),
            ],
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
          siteConfig: const SiteConfig(showTimeGapDays: 2),
          siteConfigGate: siteConfigGate,
          sessionUser: sessionUser,
        );
        addTearDown(fixture.shell.dispose);
        await _pumpWorkspace(tester, fixture.shell, width: width);
        final gap = find.descendant(
          of: find.byType(ChatThreadView),
          matching: find.text('3 days later'),
        );
        Set<String?> actionsOf(int id) => {
          for (final semantics in tester.widgetList<Semantics>(
            find.descendant(
              of: find.byKey(ChatMessageTile.actionsKey(id)),
              matching: find.byType(Semantics),
            ),
          ))
            ...?semantics.properties.customSemanticsActions?.keys.map(
              (action) => action.label,
            ),
        };
        expect(gap, findsNothing);
        final split = find.byType(ChatChannelView).evaluate().isNotEmpty;
        expect(split, width >= 1440);
        expect(actionsOf(202), contains('Copy link'));
        expect(actionsOf(202), isNot(contains('Rebuild HTML')));
        if (split) expect(actionsOf(10), isNot(contains('Rebuild HTML')));
        await _openThreadActions(tester);
        expect(find.byTooltip('Thread settings'), findsNothing);

        // The site's settings arrive after the restored thread has drawn
        // with the defaults.
        siteConfigGate.complete();
        await tester.pumpAndSettle();
        expect(gap, findsOneWidget);

        // The session refresh finds the stored account is now staff.
        sessionUser.complete(
          const DiscourseUser(
            id: 7,
            username: 'reader',
            name: 'Reader',
            staff: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(actionsOf(202), contains('Rebuild HTML'));
        if (split) expect(actionsOf(10), contains('Rebuild HTML'));
        await _openThreadActions(tester);
        expect(find.byTooltip('Thread settings'), findsOneWidget);
      },
    );
  }

  for (final width in [390.0, 1400.0]) {
    testWidgets(
      'rename controls track silence while settings are open at $width pixels',
      (tester) async {
        final fixture = await _fixture(editableThread: true);
        addTearDown(fixture.shell.dispose);
        await _pumpWorkspace(tester, fixture.shell, width: width);
        void silence(bool value) => fixture.shell.chatRecords.put(
          _siteUrl,
          ChatChannel(
            id: _channelId,
            title: _channelTitle,
            kind: ChatChannelKind.category,
            membership: const ChatMembership(following: true),
            threadingEnabled: true,
            userSilenced: value,
          ),
        );
        await _openThreadActions(tester);
        final openSettings = tester
            .widget<DButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is DButton && widget.tooltip == 'Thread settings',
              ),
            )
            .onPressed!;
        silence(true);
        openSettings();
        await tester.pumpAndSettle();
        expect(find.text('Thread settings'), findsNothing);
        expect(find.byTooltip('Thread settings'), findsNothing);
        silence(false);
        await tester.pumpAndSettle();
        await _openThreadActions(tester);
        await tester.tap(find.byTooltip('Thread settings'));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('chat-thread-title-field'));
        final save = find.byKey(const ValueKey('chat-thread-title-save'));
        await tester.enterText(field, 'Retained draft');
        silence(true);
        await tester.pumpAndSettle();
        expect(tester.widget<DInput>(field).enabled, isFalse);
        expect(tester.widget<DButton>(save).onPressed, isNull);
        expect(
          find.text('You can no longer edit this thread title.'),
          findsOneWidget,
        );
        expect(fixture.api.chatThreadTitlesUpdated, isEmpty);
        silence(false);
        await tester.pumpAndSettle();
        expect(tester.widget<DInput>(field).enabled, isTrue);
        expect(tester.widget<DInput>(field).controller!.text, 'Retained draft');
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(fixture.api.chatThreadTitlesUpdated, const [
          (channelId: _channelId, threadId: _threadId, title: 'Retained draft'),
        ]);
      },
    );
  }

  testWidgets(
    'a late forbidden rename keeps the title and draft and allows retry',
    (tester) async {
      final fixture = await _fixture(editableThread: true);
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(tester, fixture.shell, width: 1000);
      await _openThreadActions(tester);
      await tester.tap(find.byTooltip('Thread settings'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('chat-thread-title-field'));
      final save = find.byKey(const ValueKey('chat-thread-title-save'));
      await tester.enterText(field, 'Retry title');
      final response = Completer<void>();
      fixture.api.titleResponse = response;
      await tester.tap(save);
      await tester.pump();
      expect(fixture.api.chatThreadTitlesUpdated, const [
        (channelId: _channelId, threadId: _threadId, title: 'Retry title'),
      ]);
      response.completeError(const WriteException(WriteFailure.forbidden));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save the thread title. Try again.'),
        findsOneWidget,
      );
      expect(
        fixture.shell.chat.thread(_siteUrl, _threadId)?.title,
        _threadTitle,
      );
      expect(tester.widget<DInput>(field).controller!.text, 'Retry title');
      fixture.api.titleResponse = null;
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Thread settings'), findsNothing);
      expect(
        fixture.shell.chat.thread(_siteUrl, _threadId)?.title,
        'Retry title',
      );
      expect(fixture.api.chatThreadTitlesUpdated, const [
        (channelId: _channelId, threadId: _threadId, title: 'Retry title'),
        (channelId: _channelId, threadId: _threadId, title: 'Retry title'),
      ]);
    },
  );

  testWidgets('thread notification choices use an anchored descriptive menu', (
    tester,
  ) async {
    final fixture = await _fixture();
    addTearDown(fixture.shell.dispose);
    final semantics = tester.ensureSemantics();
    try {
      await _pumpWorkspace(tester, fixture.shell, width: 1000);

      await _openThreadActions(tester);
      final trigger = find.byWidgetPredicate(
        (widget) =>
            widget is DButton &&
            widget.tooltip?.startsWith('Thread notifications:') == true,
      );
      final triggerRect = tester.getRect(trigger);
      DIconData triggerIcon() => tester
          .widget<DIcon>(
            find.descendant(of: trigger, matching: find.byType(DIcon)),
          )
          .icon;
      expect(triggerIcon(), DNativeIcons.bell);

      await tester.tap(trigger);
      await tester.pumpAndSettle();

      final surface = find.byType(DDropdownMenuContent);
      expect(surface, findsOneWidget);
      expect(tester.getSize(surface).width, 336);
      expect(
        tester.getTopLeft(surface).dy,
        inInclusiveRange(triggerRect.bottom + 4, triggerRect.bottom + 6),
      );
      expect(
        tester.widget<DDropdownMenuContent>(surface).semanticLabel,
        'Thread notifications',
      );
      expect(find.text('Mentions only'), findsOneWidget);
      expect(find.text('Mentions and unread reply count'), findsOneWidget);
      expect(find.text('Every reply and unread count'), findsOneWidget);
      expect(find.byType(PopupMenuButton), findsNothing);

      Finder option(ChatThreadNotificationLevel level) =>
          find.byWidgetPredicate(
            (widget) =>
                widget is DDropdownMenuRadioItem<ChatThreadNotificationLevel> &&
                widget.value == level,
          );
      List<DIconData> optionIcons(ChatThreadNotificationLevel level) => tester
          .widgetList<DIcon>(
            find.descendant(of: option(level), matching: find.byType(DIcon)),
          )
          .map((widget) => widget.icon)
          .toList();

      expect(
        optionIcons(ChatThreadNotificationLevel.normal),
        contains(DNativeIcons.bell),
      );
      expect(
        optionIcons(ChatThreadNotificationLevel.tracking),
        contains(DNativeIcons.bell),
      );
      expect(
        optionIcons(ChatThreadNotificationLevel.watching),
        contains(DNativeIcons.bellRing),
      );

      final selected = tester.getSemantics(
        option(ChatThreadNotificationLevel.tracking),
      );
      expect(
        selected.getSemanticsData().flagsCollection.isChecked,
        CheckedState.isTrue,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(surface, findsNothing);
      expect(fixture.api.chatThreadNotificationLevelsUpdated, const [
        (
          channelId: _channelId,
          threadId: _threadId,
          notificationLevel: ChatThreadNotificationLevel.watching,
        ),
      ]);
      expect(triggerIcon(), DNativeIcons.bellRing);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'thread notifications can be selected immediately with reduced motion',
    (tester) async {
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final fixture = await _fixture();
      addTearDown(fixture.shell.dispose);

      await _pumpWorkspace(tester, fixture.shell, width: 1000);
      await _openThreadActions(tester);
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is DButton &&
              widget.tooltip?.startsWith('Thread notifications:') == true,
        ),
      );
      await tester.pump();

      final surface = find.byType(DDropdownMenuContent);
      expect(surface, findsOneWidget);
      expect(find.text('Watching').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Watching'));
      await tester.pump();
      expect(surface, findsNothing);
      expect(
        fixture
            .api
            .chatThreadNotificationLevelsUpdated
            .single
            .notificationLevel,
        ChatThreadNotificationLevel.watching,
      );
    },
  );

  testWidgets('legacy muted threads display and can select Normal', (
    tester,
  ) async {
    final fixture = await _fixture(
      thread: _thread.copyWith(
        membership: _thread.membership!.withNotificationLevel(
          ChatThreadNotificationLevel.muted,
        ),
      ),
    );
    addTearDown(fixture.shell.dispose);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);
    await _openThreadActions(tester);
    await tester.tap(find.byTooltip('Thread notifications: Normal'));
    await tester.pumpAndSettle();
    expect(find.text('Muted'), findsNothing);
    await tester.tap(find.text('Normal'));
    await tester.pumpAndSettle();
    expect(
      fixture.api.chatThreadNotificationLevelsUpdated.single.notificationLevel,
      ChatThreadNotificationLevel.normal,
    );
  });

  testWidgets('thread selection rejects an expired session before rebuilding', (
    tester,
  ) async {
    final fixture = await _fixture();
    addTearDown(fixture.shell.dispose);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);
    await _openThreadActions(tester);
    await tester.tap(find.byTooltip('Thread notifications: Tracking'));
    await tester.pumpAndSettle();
    fixture.shell.lifecycle.invalidate(_siteUrl);
    await tester.tap(find.text('Watching'));
    await tester.pumpAndSettle();
    expect(fixture.api.chatThreadNotificationLevelsUpdated, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a moderator selecting in the thread pane is not offered Move', (
    tester,
  ) async {
    final fixture = await _fixture(
      channels: const [
        ChatChannel(
          id: _channelId,
          title: _channelTitle,
          kind: ChatChannelKind.category,
          canModerate: true,
          membership: ChatMembership(following: true),
          threadingEnabled: true,
        ),
        ChatChannel(
          id: 10,
          title: 'Bugs',
          kind: ChatChannelKind.category,
          membership: ChatMembership(following: true),
        ),
      ],
      threadPage: (
        messages: [
          _threadOriginal,
          ChatMessage(
            id: 51,
            channelId: _channelId,
            cooked: '<p>A reply inside the thread</p>',
            author: const ChatMessageAuthor(id: 2, username: 'sam'),
            createdAt: DateTime.utc(2026, 8, 11, 10),
            threadId: _threadId,
          ),
        ],
        canLoadMorePast: false,
        canLoadMoreFuture: false,
        targetMessageId: null,
      ),
    );
    addTearDown(fixture.shell.dispose);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);
    expect(
      fixture.shell.chat.messageMoveDestinations(_siteUrl, _channelId),
      isNotEmpty,
    );

    final threadView = find.byType(ChatThreadView);
    final reply = find.descendant(
      of: threadView,
      matching: find.byKey(const ValueKey('chat-message-51')),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(reply));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('chat-message-more-actions-51')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: threadView,
        matching: find.byKey(const ValueKey('chat-message-selection-bar')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('chat-move-selection')), findsNothing);
  });

  for (final width in [320.0, 1000.0]) {
    testWidgets(
      'moderator selection actions fit a ${width}px thread at 200% text',
      (tester) async {
        final fixture = await _fixture(
          channels: const [
            ChatChannel(
              id: _channelId,
              title: _channelTitle,
              kind: ChatChannelKind.category,
              canModerate: true,
              membership: ChatMembership(following: true),
              threadingEnabled: true,
            ),
            ChatChannel(
              id: 10,
              title: 'Bugs',
              kind: ChatChannelKind.category,
              membership: ChatMembership(following: true),
            ),
          ],
          threadPage: (
            messages: [
              _threadOriginal,
              ChatMessage(
                id: 51,
                channelId: _channelId,
                cooked: '<p>A reply inside the thread</p>',
                author: const ChatMessageAuthor(id: 2, username: 'sam'),
                createdAt: DateTime.utc(2026, 8, 11, 10),
                threadId: _threadId,
              ),
            ],
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
        );
        addTearDown(fixture.shell.dispose);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpWorkspace(
          tester,
          fixture.shell,
          width: width,
          platform: defaultTargetPlatform,
        );
        final threadView = find.byType(ChatThreadView);
        final reply = find.descendant(
          of: threadView,
          matching: find.byKey(const ValueKey('chat-message-51')),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(reply));
        await tester.pump();
        final more = find.byKey(const ValueKey('chat-message-more-actions-51'));
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more);
        } else {
          await tester.longPress(
            find.text('A reply inside the thread', findRichText: true),
          );
        }
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('chat-move-selection')), findsNothing);
        final bar = tester.getRect(
          find.byKey(const ValueKey('chat-message-selection-bar')),
        );
        expect(bar.height, lessThan(220));
        final selected = tester.getRect(find.text('1 message selected'));
        final quote = tester.getRect(
          find.byKey(const ValueKey('chat-quote-selection')),
        );
        if (width == 320) {
          expect(selected.bottom, lessThanOrEqualTo(quote.top));
        } else {
          expect(selected.center.dy, closeTo(quote.center.dy, 1));
        }
        for (final action in ['quote', 'copy', 'delete', 'cancel']) {
          final button = find.byKey(ValueKey('chat-$action-selection'));
          final rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(bar.left));
          expect(rect.right, lessThanOrEqualTo(bar.right));
          expect(button.hitTestable(), findsOneWidget);
        }
        await tester.tap(find.byKey(const ValueKey('chat-cancel-selection')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('chat-message-selection-bar')),
          findsNothing,
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets('Arrow Up edits the last current-user message in a thread', (
    tester,
  ) async {
    final fixture = await _fixture(
      threadPage: (
        messages: [
          ChatMessage(
            id: 51,
            channelId: _channelId,
            raw: 'thread reply from reader',
            cooked: '<p>thread reply from reader</p>',
            author: const ChatMessageAuthor(
              id: 7,
              username: 'reader',
              name: 'Reader',
            ),
            createdAt: DateTime.utc(2026, 8, 11, 10),
            threadId: _threadId,
          ),
          ChatMessage(
            id: 52,
            channelId: _channelId,
            raw: 'later reply from Sam',
            cooked: '<p>later reply from Sam</p>',
            author: const ChatMessageAuthor(
              id: 2,
              username: 'sam',
              name: 'Sam',
            ),
            createdAt: DateTime.utc(2026, 8, 11, 11),
            threadId: _threadId,
          ),
        ],
        canLoadMorePast: false,
        canLoadMoreFuture: false,
        targetMessageId: null,
      ),
    );
    addTearDown(fixture.shell.dispose);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);

    final threadView = find.byType(ChatThreadView);
    final field = find.descendant(
      of: threadView,
      matching: find.byType(TextField),
    );
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: threadView,
        matching: find.byKey(const ValueKey('chat-composer-edit-cancel')),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(field).controller!.text,
      'thread reply from reader',
    );
  });

  for (final rollback in [false, true]) {
    for (final (width, platform) in [
      (390.0, TargetPlatform.iOS),
      (1000.0, TargetPlatform.macOS),
    ]) {
      testWidgets(
        'open thread settings retire after ${rollback ? 'connection rollback' : 'account replacement'} at $width',
        (tester) async {
          final auth = _ThreadSettingsAuthenticator(failPersistence: rollback)
            ..keys[_siteUrl] = 'api-key';
          final fixture = await _fixture(
            editableThread: true,
            authenticator: auth,
          );
          addTearDown(fixture.shell.dispose);
          const replacement = DiscourseUser(
            id: 8,
            username: 'replacement',
            staff: true,
          );
          fixture.api.accounts['replacement-key'] = replacement;
          await _pumpWorkspace(
            tester,
            fixture.shell,
            width: width,
            platform: platform,
          );
          await _openThreadActions(tester);
          await tester.tap(find.byTooltip('Thread settings'));
          await tester.pumpAndSettle();
          final field = find.byKey(const ValueKey('chat-thread-title-field'));
          final element = tester.element(field);
          final openingSave = tester
              .widget<DButton>(
                find.byKey(const ValueKey('chat-thread-title-save')),
              )
              .onPressed!;
          await tester.enterText(field, 'Private title from opening account');

          await fixture.shell.connectCurrentInstance();
          await fixture.shell.chat.loadChannels(_siteUrl);
          fixture.shell.openChatThread(
            siteUrl: _siteUrl,
            channelId: _channelId,
            threadId: _threadId,
          );
          await tester.pumpAndSettle();

          expect(auth.keys[_siteUrl], rollback ? 'api-key' : 'replacement-key');
          expect(
            fixture.shell.currentInstance?.user,
            rollback ? _reader : replacement,
          );
          expect(
            fixture.shell.chat.canEditThreadTitle(
              _siteUrl,
              fixture.shell.chat.thread(_siteUrl, _threadId),
            ),
            isTrue,
          );
          expect(tester.element(field), same(element));
          expect(
            tester.widget<DInput>(field).controller!.text,
            'Private title from opening account',
          );
          expect(
            tester
                .widget<DButton>(
                  find.byKey(const ValueKey('chat-thread-title-save')),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(
            find.byKey(const ValueKey('chat-thread-title-save')),
          );
          openingSave();
          await tester.pumpAndSettle();

          expect(fixture.api.chatThreadTitlesUpdated, isEmpty);
        },
      );
    }
  }

  testWidgets('an untitled thread header reads its excerpt once, as served', (
    tester,
  ) async {
    final thread = ChatThread.fromJson(const {
      'id': _threadId,
      'channel_id': _channelId,
      'status': 'open',
      'reply_count': 5,
      'title': null,
      'current_user_membership': {
        'thread_id': _threadId,
        'notification_level': 2,
      },
      'original_message': {
        'id': 10,
        'chat_channel_id': _channelId,
        'user': {'id': 7, 'username': 'reader'},
        'message': 'Wrap it in <details> please',
        'cooked': '<p>Wrap it in &lt;details&gt; please</p>',
        'excerpt': 'Wrap it in &lt;details&gt; please',
      },
    }, _siteUrl);
    final fixture = await _fixture(thread: thread);
    addTearDown(fixture.shell.dispose);

    await _pumpWorkspace(tester, fixture.shell, width: 1000);

    expect(find.text('Wrap it in <details> please'), findsOneWidget);
  });

  testWidgets('original author can edit the thread title', (tester) async {
    final fixture = await _fixture(editableThread: true);
    addTearDown(fixture.shell.dispose);

    await _pumpWorkspace(tester, fixture.shell, width: 1000);

    await _openThreadActions(tester);
    expect(find.byTooltip('Thread settings'), findsOneWidget);
    await tester.tap(find.byTooltip('Thread settings'));
    await tester.pumpAndSettle();

    expect(find.text('Thread settings'), findsOneWidget);
    final titleField = find.byKey(const ValueKey('chat-thread-title-field'));
    expect(titleField, findsOneWidget);
    expect(tester.widget<DInput>(titleField).maxLength, 100);

    await tester.enterText(titleField, 'Deploy plan');
    await tester.tap(find.byKey(const ValueKey('chat-thread-title-save')));
    await tester.pumpAndSettle();

    expect(fixture.api.chatThreadTitlesUpdated, const [
      (channelId: _channelId, threadId: _threadId, title: 'Deploy plan'),
    ]);
    expect(find.text('Thread settings'), findsNothing);
    expect(find.text('Deploy plan'), findsOneWidget);
  });

  for (final (width, platform) in [
    (390.0, TargetPlatform.iOS),
    (1000.0, TargetPlatform.macOS),
  ]) {
    testWidgets('thread settings saves a 51-emoji title at $width', (
      tester,
    ) async {
      final fixture = await _fixture(editableThread: true);
      addTearDown(fixture.shell.dispose);
      await _pumpWorkspace(
        tester,
        fixture.shell,
        width: width,
        platform: platform,
      );
      await _openThreadActions(tester);
      await tester.tap(find.byTooltip('Thread settings'));
      await tester.pumpAndSettle();

      final title = '🧵' * 51;
      final field = find.byKey(const ValueKey('chat-thread-title-field'));
      await tester.enterText(field, title);
      expect(tester.widget<DInput>(field).controller!.text, title);
      await tester.tap(find.byKey(const ValueKey('chat-thread-title-save')));
      await tester.pumpAndSettle();

      expect(fixture.api.chatThreadTitlesUpdated, [
        (channelId: _channelId, threadId: _threadId, title: title),
      ]);
      expect(fixture.shell.chat.thread(_siteUrl, _threadId)?.title, title);
      expect(find.text('Thread settings'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('thread settings rejects titles over 100 Unicode scalars', (
    tester,
  ) async {
    final fixture = await _fixture(editableThread: true);
    addTearDown(fixture.shell.dispose);
    await _pumpWorkspace(tester, fixture.shell, width: 1000);
    await _openThreadActions(tester);
    await tester.tap(find.byTooltip('Thread settings'));
    await tester.pumpAndSettle();
    final title = 'e\u0301' * 51;
    final field = find.byKey(const ValueKey('chat-thread-title-field'));
    await tester.enterText(field, title);
    expect(tester.widget<DInput>(field).controller!.text, title);
    await tester.tap(find.byKey(const ValueKey('chat-thread-title-save')));
    await tester.pumpAndSettle();

    expect(fixture.api.chatThreadTitlesUpdated, isEmpty);
    expect(
      find.text('Could not save the thread title. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Thread settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('thread notification choices use the Native dropdown on touch', (
    tester,
  ) async {
    final fixture = await _fixture();
    addTearDown(fixture.shell.dispose);

    await _pumpWorkspace(
      tester,
      fixture.shell,
      width: 390,
      platform: TargetPlatform.iOS,
    );

    await _openThreadActions(tester);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is DButton &&
            widget.tooltip?.startsWith('Thread notifications:') == true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DDropdownMenuContent), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Mentions and unread reply count'), findsOneWidget);

    await tester.tap(find.text('Normal'));
    await tester.pumpAndSettle();

    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(
      fixture.api.chatThreadNotificationLevelsUpdated.single.notificationLevel,
      ChatThreadNotificationLevel.normal,
    );
  });

  test(
    'panel width store restores positive finite widths and ignores invalid values',
    () async {
      final persistence = _MemoryPanelWidthPersistence();
      final store = ChatThreadPanelWidthStore(persistence: persistence);

      expect(await store.read(), isNull);

      await store.write(512);
      expect(persistence.writes, [512]);
      expect(
        await ChatThreadPanelWidthStore(persistence: persistence).read(),
        512,
      );

      await store.write(0);
      await store.write(-1);
      await store.write(double.nan);
      await store.write(double.infinity);
      expect(persistence.writes, [512]);

      persistence.width = double.infinity;
      expect(await store.read(), isNull);
    },
  );
}

/// Message tiles and bodies whose elements build from now on, whether
/// rebuilt in place or mounted afresh.
List<Element> _recordMessageRebuilds() {
  final rebuilt = <Element>[];
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    previous?.call(element, builtOnce);
    if (element.widget is ChatMessageTile || element.widget is CookedHtml) {
      rebuilt.add(element);
    }
  };
  addTearDown(() => debugOnRebuildDirtyWidget = previous);
  return rebuilt;
}

void _expectThreadBodyTargets(WidgetTester tester) {
  final threadView = find.byType(ChatThreadView);
  expect(
    find.descendant(of: threadView, matching: find.byType(ChatMessageTile)),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: threadView,
      matching: find.byKey(ChatMessageTile.threadPreviewKey(_threadId)),
    ),
    findsNothing,
  );
  expect(
    find.descendant(of: threadView, matching: find.text('5 replies')),
    findsNothing,
  );

  final composerFinder = find.descendant(
    of: threadView,
    matching: find.byType(ChatComposer),
  );
  expect(composerFinder, findsOneWidget);
  final composer = tester.widget<ChatComposer>(composerFinder);
  expect(composer.siteUrl, _siteUrl);
  expect(composer.channelId, _channelId);
  expect(composer.threadId, _threadId);

  final editorFinder = find.descendant(
    of: threadView,
    matching: find.byType(ComposerEditor),
  );
  expect(editorFinder, findsOneWidget);
  final editor = tester.widget<ComposerEditor>(editorFinder);
  expect(editor.enableDropTarget, isFalse);
  expect(editor.composer.target.siteUrl, _siteUrl);
  expect(
    (editor.composer.target as PluginComposerTarget).policy.kind,
    chatMessageComposerTarget,
  );
  expect(
    (editor.composer.target as PluginComposerTarget)
        .data[chatComposerChannelId],
    _channelId,
  );
  expect(
    (editor.composer.target as PluginComposerTarget).data[chatComposerThreadId],
    _threadId,
  );
  expect(editor.composer.target.draftKey, 'chat_9_thread_3');
  final dropRegion = tester.widget<ChatUploadDropRegion>(
    find.descendant(
      of: threadView,
      matching: find.byType(ChatUploadDropRegion),
    ),
  );
  expect(dropRegion.title, 'Drop files to upload to this thread');
}

Future<({ShellController shell, _WorkspaceApi api})> _fixture({
  bool editableThread = false,
  ChatThread? thread,
  List<ChatChannel> channels = const [_channel],
  ChatMessagePage channelPage = _channelPage,
  ChatMessagePage threadPage = _threadPage,
  SiteConfig? siteConfig,
  Completer<void>? siteConfigGate,
  Completer<DiscourseUser>? sessionUser,
  FakeAuthenticator? authenticator,
}) async {
  final api = _WorkspaceApi(
    thread: thread ?? (editableThread ? _editableThread : _thread),
    channels: channels,
    channelPage: channelPage,
    threadPage: threadPage,
    siteConfig: siteConfig,
    siteConfigGate: siteConfigGate,
    sessionUser: sessionUser,
  );
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      const DiscourseInstance(
        url: _siteUrl,
        title: 'Discourse Meta',
        apiVersion: 4,
        user: _reader,
      ),
    ]),
    api: api,
    authenticator:
        authenticator ?? (FakeAuthenticator()..keys[_siteUrl] = 'api-key'),
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: false,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
    plugins: installedPlugins,
  );
  await shell.load();
  await shell.chat.loadChannels(_siteUrl);
  shell.openChatThread(
    siteUrl: _siteUrl,
    channelId: _channelId,
    threadId: _threadId,
  );
  return (shell: shell, api: api);
}

Future<void> _pumpWorkspace(
  WidgetTester tester,
  ShellController shell, {
  required double width,
  TargetPlatform? platform,
  bool render = false,
}) async {
  tester.view.physicalSize = Size(width, width < 600 ? 844 : 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        theme: AppTheme.light.copyWith(
          platform: platform ?? TargetPlatform.macOS,
          textTheme: render
              ? AppTheme.light.textTheme.apply(fontFamily: 'HeaderReview')
              : null,
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: const ValueKey('chat-workspace-render'),
            child: MainContent(layout: ShellLayout.forWidth(width)),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final class _MemoryPanelWidthPersistence
    implements ChatThreadPanelWidthPersistence {
  double? width;
  final List<double> writes = [];

  @override
  Future<double?> readWidth() async => width;

  @override
  Future<bool> writeWidth(double width) async {
    writes.add(width);
    this.width = width;
    return true;
  }
}

final class _WorkspaceApi extends FakeDiscourseApi {
  _WorkspaceApi({
    this.thread = _thread,
    List<ChatChannel> channels = const [_channel],
    ChatMessagePage channelPage = _channelPage,
    ChatMessagePage threadPage = _threadPage,
    SiteConfig? siteConfig,
    super.siteConfigGate,
    this.sessionUser,
  }) : super(
         user: _reader,
         totals: chatNotificationTotals(),
         feeds: const {'/latest.json': []},
         chatChannelsBySite: {_siteUrl: ChatChannels(public: channels)},
         chatMessagesByKey: {'9': channelPage, 'thread-9-3': threadPage},
         chatThreadsByKey: {'9~3': thread},
         siteConfigs: {_siteUrl: ?siteConfig},
       );

  /// Answers the session's account refresh when completed; until then the
  /// stored account stays current.
  final Completer<DiscourseUser>? sessionUser;

  @override
  Future<DiscourseUser> currentUser({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) =>
      sessionUser?.future ??
      super.currentUser(siteUrl: siteUrl, apiKey: apiKey, clientId: clientId);

  Completer<void>? titleResponse;

  @override
  Future<void> updateChatThreadTitle({
    required String siteUrl,
    required String apiKey,
    required int channelId,
    required int threadId,
    required String title,
    String? clientId,
  }) async {
    await super.updateChatThreadTitle(
      siteUrl: siteUrl,
      apiKey: apiKey,
      channelId: channelId,
      threadId: threadId,
      title: title,
      clientId: clientId,
    );
    await titleResponse?.future;
  }

  final ChatThread thread;
}

final class _ThreadSettingsAuthenticator extends FakeAuthenticator {
  _ThreadSettingsAuthenticator({required this.failPersistence})
    : super(
        credentials: const UserApiCredentials(
          key: 'replacement-key',
          apiVersion: 4,
          push: false,
        ),
      );

  final bool failPersistence;

  @override
  Future<void> persistCredentials(
    String siteUrl,
    UserApiCredentials credentials,
  ) async {
    if (failPersistence) throw StateError('Keychain write failed');
    await super.persistCredentials(siteUrl, credentials);
  }
}

Future<void> _openThreadActions(WidgetTester tester) async {
  if (find.byTooltip('Back').evaluate().isNotEmpty ||
      find.byTooltip('Close thread').evaluate().isNotEmpty) {
    return;
  }
  await tester.tap(find.byKey(const ValueKey('chat-thread-title-action')));
  await tester.pumpAndSettle();
}

Future<void> _exportWorkspace(WidgetTester tester, String name) async {
  final directory = Platform.environment['CHAT_HEADER_EXPORT_DIR'];
  if (directory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('chat-workspace-render')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/workspace-$name.png',
      ).writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
