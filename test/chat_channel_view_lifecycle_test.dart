import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/foundation/timezone_environment.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/models/storable.dart';
import 'package:discourse_native/src/models/user_flair.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/plugin_ui_scope.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer.dart';
import 'package:discourse_native/src/plugins/chat/chat_controller.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_message_tile.dart';
import 'package:discourse_native/src/plugins/chat/chat_module.dart';
import 'package:discourse_native/src/plugins/chat/chat_pin.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/plugins/chat/chat_stream.dart';
import 'package:discourse_native/src/plugins/chat/chat_stream_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/chat/chat_user_avatar.dart';
import 'package:discourse_native/src/shell/cooked_html.dart';
import 'package:discourse_native/src/shell/desktop_panels.dart';
import 'package:discourse_native/src/shell/group_flair.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/site_emoji_image.dart';
import 'package:discourse_native/src/shell/stream_day_separator.dart';
import 'package:discourse_native/src/shell/topic_presentation.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/bundled_plugins.dart';
import 'support/button_surface.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';
import 'support/media_pipeline.dart';
import 'support/scroll_gestures.dart';

const _messageList = ValueKey('d-message-scroller-list');

Finder _groupEnd(int id) => find.byWidgetPredicate(
  (widget) =>
      widget is ChatMessageTile && widget.messageId == id && widget.endsGroup,
);

void main() {
  const firstSite = 'https://one.example';
  const secondSite = 'https://two.example';

  setUp(() {
    final environment = TimezoneEnvironment.instance;
    final previousZone = environment.deviceTimezone;
    environment.setDeviceTimezone('Etc/UTC');
    addTearDown(() => environment.setDeviceTimezone(previousZone));
  });

  testWidgets(
    'account timezone controls message clocks and midnight grouping',
    (tester) async {
      final environment = TimezoneEnvironment.instance;
      final previousZone = environment.deviceTimezone;
      environment.setDeviceTimezone('Europe/Paris');
      addTearDown(() => environment.setDeviceTimezone(previousZone));
      const user = DiscourseUser(
        id: 7,
        username: 'reader',
        timezone: 'America/Los_Angeles',
      );
      final api = _ChatApi(
        user: user,
        chatChannelsBySite: const {
          firstSite: ChatChannels(
            public: [
              ChatChannel(
                id: 9,
                title: 'General',
                kind: ChatChannelKind.category,
                membership: ChatMembership(following: true),
              ),
            ],
            direct: [],
          ),
        },
        openPages: {
          firstSite: [
            (
              messages: [
                _message(1, createdAt: DateTime.utc(2026, 10, 31, 6, 59)),
                _message(
                  2,
                  createdAt: DateTime.utc(2026, 10, 31, 7, 1),
                  authorId: 3,
                ),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          ],
        },
      );
      final controller = await _controller(api, sites: [firstSite], user: user);
      addTearDown(controller.dispose);
      await controller.chat.loadChannels(firstSite);
      expect(controller.openChatChannel(9), isTrue);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('chat-message-time-1')))
            .data,
        '11:59 PM',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('chat-message-time-2')))
            .data,
        '12:01 AM',
      );
      expect(
        tester
            .widgetList<StreamDaySeparator>(find.byType(StreamDaySeparator))
            .map((separator) => separator.day),
        containsAll([DateTime(2026, 10, 30), DateTime(2026, 10, 31)]),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 1000.0]) {
    testWidgets(
      'moderator selection actions fit a ${width}px channel at 200% text',
      (tester) async {
        const user = DiscourseUser(id: 7, username: 'moderator', staff: true);
        const source = ChatChannel(
          id: 9,
          title: 'Bugs',
          kind: ChatChannelKind.category,
          canModerate: true,
          membership: ChatMembership(following: true),
        );
        const destination = ChatChannel(
          id: 10,
          title: 'Support',
          kind: ChatChannelKind.category,
          membership: ChatMembership(following: true),
        );
        final api = _ChatApi(
          user: user,
          chatChannelsBySite: const {
            firstSite: ChatChannels(public: [source, destination], direct: []),
          },
          openPages: {
            firstSite: [_messagesPage(1, 2)],
          },
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          user: user,
        );
        addTearDown(controller.dispose);
        await controller.chat.loadChannels(firstSite);
        expect(controller.openChatChannel(9), isTrue);
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          _TestView(
            controller: controller,
            theme: AppTheme.light.copyWith(platform: defaultTargetPlatform),
          ),
        );
        await tester.pumpAndSettle();
        if (defaultTargetPlatform == TargetPlatform.macOS) {
          await _startSelectingNewestMessage(tester);
        } else {
          await tester.longPress(find.text('Message 2', findRichText: true));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Select'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Select'));
          await tester.pumpAndSettle();
        }
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('chat-move-selection')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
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
        for (final action in ['quote', 'copy', 'move', 'delete', 'cancel']) {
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
      variant: TargetPlatformVariant({
        width == 320 ? TargetPlatform.iOS : TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  }

  for (final (platform, width) in [
    (TargetPlatform.iOS, 390.0),
    (TargetPlatform.android, 1000.0),
    (TargetPlatform.macOS, 390.0),
  ]) {
    testWidgets('opening a channel composer on $platform at $width', (
      tester,
    ) async {
      final controller = await _controller(
        _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 1)],
          },
        ),
        sites: const [firstSite],
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 0));
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _TestView(
          controller: controller,
          theme: AppTheme.light.copyWith(platform: platform),
        ),
      );
      await tester.pumpAndSettle();

      final fieldFinder = find.byType(TextField);
      final field = tester.widget<TextField>(fieldFinder);
      final autofocus = platform == TargetPlatform.macOS;
      expect(field.focusNode!.hasPrimaryFocus, autofocus);
      expect(tester.testTextInput.isVisible, autofocus);

      await tester.tap(fieldFinder);
      await tester.pumpAndSettle();
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });
  }

  for (final target in const <ChatStreamTarget>[
    ChatChannelTarget(9),
    ChatThreadTarget(channelId: 9, threadId: 3),
  ]) {
    testWidgets('transcript $target is always centered at a maximum of 825px', (
      tester,
    ) async {
      final controller = await _controller(
        _ChatApi(openPages: const {}),
        sites: const [firstSite],
      );
      addTearDown(controller.dispose);
      final messages = [_message(1)];
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 1))
        ..putAll(firstSite, messages);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final width in [1200.0, 600.0]) {
        await tester.binding.setSurfaceSize(Size(width, 600));
        await tester.pumpWidget(
          _TestStreamView(
            controller: controller,
            messages: messages,
            target: target,
            stream: const ChatStreamState(
              messageIds: [1],
              fetchedOnce: true,
              fetches: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final row = tester.getRect(find.byType(ChatMessageTile));
        expect(row.width, width > 825 ? 825 : width);
        expect(row.center.dx, width / 2);
        expect(tester.getSize(find.byKey(_messageList)).width, width);
        expect(tester.takeException(), isNull);
      }
    });
  }

  group('DM sender groups', () {
    for (final outgoing in [false, true]) {
      testWidgets(
        'unframed rows align a ${outgoing ? 'sent' : 'received'} run',
        (tester) async {
          final authorId = outgoing ? 7 : 2;
          final messages = [
            _message(1, authorId: authorId),
            _message(
              2,
              authorId: authorId,
              reactions: const [ChatReaction(emoji: 'heart', count: 1)],
            ),
            _message(
              3,
              authorId: authorId,
              cooked:
                  '<p>I went through the whole flow this morning and the '
                  'only part that felt wrong was the step where you pick a '
                  'category. Everything either side of it is fine, it is '
                  'that one screen.</p>',
            ),
            _message(
              4,
              authorId: authorId,
              createdAt: DateTime.utc(2026, 1, 1, 0, 40),
            ),
          ];
          final controller = await _controller(
            _ChatApi(
              user: const DiscourseUser(id: 7, username: 'reader'),
              openPages: const {},
            ),
            sites: const [firstSite],
            user: const DiscourseUser(id: 7, username: 'reader'),
          );
          addTearDown(controller.dispose);
          controller.chatRecords
            ..put(firstSite, _channel(lastRead: 4))
            ..putAll(firstSite, messages);

          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              messages: messages,
              stream: const ChatStreamState(
                messageIds: [1, 2, 3, 4],
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();

          BorderRadius radius(int id) {
            final bubble = find.byKey(ValueKey('chat-message-bubble-$id'));
            final surface = tester.widget<AnimatedContainer>(
              find.descendant(
                of: bubble,
                matching: find.byType(AnimatedContainer),
              ),
            );
            return (surface.decoration! as BoxDecoration).borderRadius!
                as BorderRadius;
          }

          for (final id in [1, 2, 3, 4]) {
            expect(radius(id), BorderRadius.zero);
            final bubble = find.byKey(ValueKey('chat-message-bubble-$id'));
            expect(
              tester.getTopLeft(bubble).dx,
              tester
                  .getTopLeft(
                    find.byKey(const ValueKey('chat-message-bubble-1')),
                  )
                  .dx,
            );
          }
          expect(
            tester
                .getSize(find.byKey(const ValueKey('chat-message-bubble-3')))
                .height,
            greaterThan(
              tester
                  .getSize(find.byKey(const ValueKey('chat-message-bubble-1')))
                  .height,
            ),
          );
        },
      );
    }

    testWidgets('compact rows show the avatar on the first bubble', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 3)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(
        firstSite,
        _channel(
          lastRead: 3,
          kind: ChatChannelKind.directMessage,
          isGroup: true,
        ),
      );
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(find.byType(ChatMessageTile), findsNWidgets(3));
      expect(find.byType(DMessageHeader), findsOneWidget);
      for (final bubble in find.byType(DBubbleContent).evaluate()) {
        expect(
          tester.getSize(find.byWidget(bubble.widget)).width,
          closeTo(
            tester.getSize(find.byType(DMessageContent).first).width,
            .01,
          ),
        );
      }
      final tiles = find.byType(ChatMessageTile);
      expect(
        find.descendant(of: tiles, matching: find.byType(ChatUserAvatar)),
        findsOneWidget,
      );
      expect(_groupEnd(1), findsNothing);
      expect(_groupEnd(2), findsNothing);
      expect(_groupEnd(3), findsOneWidget);
      for (var id = 1; id <= 2; id++) {
        final current = find.descendant(
          of: find.byKey(ValueKey('chat-message-$id')),
          matching: find.byType(DBubbleContent),
        );
        final next = find.descendant(
          of: find.byKey(ValueKey('chat-message-${id + 1}')),
          matching: find.byType(DBubbleContent),
        );
        expect(
          tester.getTopLeft(next).dy - tester.getBottomLeft(current).dy,
          closeTo(8, .01),
        );
      }
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      testWidgets('same sender with reactions across a time gap on $platform', (
        tester,
      ) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [
              (
                messages: [
                  _message(
                    1,
                    reactions: const [ChatReaction(emoji: 'heart', count: 1)],
                  ),
                  _message(2, createdAt: DateTime.utc(2026, 1, 1, 0, 10)),
                  _message(
                    3,
                    createdAt: DateTime.utc(2026, 1, 1, 0, 11),
                    authorId: 3,
                  ),
                ],
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            ],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(
          firstSite,
          _channel(
            lastRead: 3,
            kind: ChatChannelKind.directMessage,
            isGroup: true,
          ),
        );
        await tester.pumpWidget(
          _TestView(
            controller: controller,
            theme: AppTheme.light.copyWith(platform: platform),
          ),
        );
        await tester.pumpAndSettle();
        for (final id in [1, 2, 3]) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('chat-message-$id')),
              matching: find.byType(ChatUserAvatar),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.byKey(const ValueKey('chat-reaction-pill-1-heart')),
          findsOneWidget,
        );
        final reactions = tester.getRect(
          find.byKey(const ValueKey('chat-reactions')),
        );
        final bubble = tester.getRect(
          find.descendant(
            of: find.byKey(const ValueKey('chat-message-1')),
            matching: find.byType(DBubbleContent),
          ),
        );
        expect(reactions.top - bubble.bottom, closeTo(4, .01));
        if (platform == TargetPlatform.macOS) {
          final nextRow = tester.getRect(
            find.descendant(
              of: find.byKey(const ValueKey('chat-message-2')),
              matching: find.byType(DMessage),
            ),
          );
          expect(nextRow.top - reactions.bottom, closeTo(8, .01));
        }
      });
    }

    testWidgets(
      'a live append moves shared metadata and keeps messages individually selectable',
      (tester) async {
        const reader = DiscourseUser(id: 7, username: 'reader');
        final api = _ChatApi(
          user: reader,
          chatChannelsBySite: {
            firstSite: ChatChannels(
              direct: [
                _channel(
                  lastRead: 1,
                  kind: ChatChannelKind.directMessage,
                  isGroup: true,
                ),
              ],
            ),
          },
          openPages: {
            firstSite: [_messagesPage(1, 1)],
          },
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          user: reader,
        );
        addTearDown(controller.dispose);
        await controller.chat.loadChannels(firstSite);
        await controller.chat.openChannel(firstSite, 9);
        await tester.pumpWidget(
          _TestView(
            controller: controller,
            theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
          ),
        );
        await tester.pumpAndSettle();
        expect(_groupEnd(1), findsOneWidget);
        FakeSiteTracker.built
            .singleWhere((tracker) => tracker.siteUrl == firstSite)
            .deliverPluginMessage('/chat/9/new-messages', {
              'type': 'channel',
              'channel_id': 9,
              'message': {
                'id': 2,
                'chat_channel_id': 9,
                'message': 'Another message',
                'cooked': '<p>Another message</p>',
                'created_at': '2026-01-01T00:02:00.000Z',
                'user': {'id': 2, 'username': 'sam'},
              },
            });
        await tester.pumpAndSettle();
        expect(controller.chat.stream(firstSite, 9).messageIds, [1, 2]);
        expect(_groupEnd(1), findsNothing);
        expect(_groupEnd(2), findsOneWidget);
        expect(find.byKey(ChatMessageTile.bodySelectionKey(1)), findsOneWidget);
        expect(find.byKey(ChatMessageTile.bodySelectionKey(2)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ChatMessageTile),
            matching: find.byType(ChatUserAvatar),
          ),
          findsOneWidget,
        );
        await _startSelectingNewestMessage(tester);
        expect(find.text('1 message selected'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('chat-message-selector-1')));
        await tester.pump();
        expect(find.text('2 messages selected'), findsOneWidget);
      },
    );

    testWidgets(
      'sender groups end at each author, time, deletion and unread boundary',
      (tester) async {
        for (final boundary in ['author', 'time', 'day', 'deleted', 'unread']) {
          final api = _ChatApi(openPages: const {});
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          final messages = [
            _message(1),
            if (boundary == 'deleted')
              _message(2, deletedAt: DateTime.utc(2026)),
            _message(
              3,
              authorId: boundary == 'author' ? 3 : 2,
              createdAt: boundary == 'time'
                  ? DateTime.utc(2026, 1, 1, 0, 8)
                  : boundary == 'day'
                  ? DateTime.utc(2026, 1, 2)
                  : null,
            ),
            if (boundary == 'unread') _message(4),
          ];
          controller.chatRecords
            ..put(
              firstSite,
              _channel(lastRead: 1, kind: ChatChannelKind.directMessage),
            )
            ..putAll(firstSite, messages);
          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              messages: messages,
              lastReadMessageId: boundary == 'unread' ? 1 : null,
              stream: ChatStreamState(
                messageIds: [for (final message in messages) message.id],
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(_groupEnd(1), findsOneWidget, reason: boundary);
          expect(_groupEnd(boundary == 'unread' ? 4 : 3), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'prepending history and deleting the last message recompute group boundaries',
      (tester) async {
        final api = _ChatApi(openPages: const {});
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(
          firstSite,
          _channel(lastRead: 3, kind: ChatChannelKind.directMessage),
        );
        Future<void> render(List<ChatMessage> messages) async {
          controller.chatRecords.putAll(firstSite, messages);
          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              messages: messages,
              stream: ChatStreamState(
                messageIds: [for (final message in messages) message.id],
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await render([_message(2), _message(3)]);
        await render([_message(1), _message(2), _message(3)]);
        expect(_groupEnd(1), findsNothing);
        expect(_groupEnd(2), findsNothing);
        expect(_groupEnd(3), findsOneWidget);
        await render([
          _message(1),
          _message(2),
          _message(3, deletedAt: DateTime.utc(2026)),
        ]);
        expect(_groupEnd(2), findsOneWidget);
        expect(_groupEnd(3), findsNothing);
      },
    );
  });

  group('window identity, selection, and paging', () {
    testWidgets('the same channel ID anchors independently on each site', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 40), _messagesPage(1, 40)],
          secondSite: [
            _messagesPage(1, 40),
            _messagesPage(1, 40),
            _messagesPage(1, 40),
          ],
        },
        gatedOpen: (siteUrl: secondSite, number: 3, gate: gate),
      );
      final controller = await _controller(api);
      addTearDown(controller.dispose);
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 5))
        ..put(secondSite, _channel(lastRead: 40));

      await controller.chat.openChannel(firstSite, 9);
      await controller.chat.openChannel(secondSite, 9);
      await controller.chat.openChannel(secondSite, 9);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      final scrollable = _verticalChatScroll();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );

      controller.selectInstance(1);
      await tester.pump();
      await tester.pump();

      expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);

      gate.complete();
      await tester.pump();
    });

    testWidgets('fill-towards-present state is independent per site', (
      tester,
    ) async {
      final page = _messagesPage(1, 3, canLoadMoreFuture: true);
      final api = _ChatApi(
        openPages: {
          firstSite: [page, page],
          secondSite: [page, page, page],
        },
        failNewer: true,
        failedOpen: (siteUrl: secondSite, number: 3),
      );
      final controller = await _controller(api);
      addTearDown(controller.dispose);
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 3))
        ..put(secondSite, _channel(lastRead: 3));

      await controller.chat.openChannel(firstSite, 9);
      await controller.chat.openChannel(secondSite, 9);
      await controller.chat.openChannel(secondSite, 9);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(api.newerSites, [firstSite]);

      controller.selectInstance(1);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(api.newerSites, [firstSite, secondSite]);
    });

    testWidgets('a nested code-block scroll does not page the chat stream', (
      tester,
    ) async {
      final messages = [
        for (var id = 1; id <= 80; id++)
          _message(
            id,
            cooked: id == 80
                ? '<pre><code>${List.filled(80, 'long-token').join()}</code></pre>'
                : '<p>Message $id</p>',
          ),
      ];
      final page = (
        messages: messages,
        canLoadMorePast: true,
        canLoadMoreFuture: false,
        targetMessageId: null,
      );
      final api = _ChatApi(
        openPages: {
          firstSite: [page, page],
          secondSite: const [],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 80));
      await controller.chat.openChannel(firstSite, 9);

      final depths = <int>[];
      await tester.pumpWidget(
        _TestView(
          controller: controller,
          onScroll: (notification) {
            depths.add(notification.depth);
            return false;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(api.olderSites, isEmpty);
      depths.clear();

      final horizontal = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.right,
      );
      expect(horizontal, findsOneWidget);
      await tester.drag(horizontal, const Offset(-10000, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));

      expect(depths, contains(greaterThan(0)));
      expect(api.olderSites, isEmpty);
    });

    testWidgets('selects messages and copies core transcript Markdown', (
      tester,
    ) async {
      final copied = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(
            (call.arguments as Map<Object?, Object?>)['text']! as String,
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 2)],
        },
        chatQuoteMarkdown: '[chat channel="Chat"]\nSelected\n[/chat]',
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 2));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      await _startSelectingNewestMessage(tester);

      expect(
        tester
            .widget<DCheckbox>(
              find.byKey(const ValueKey('chat-message-selector-2')),
            )
            .value,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('chat-message-selection-bar')),
        findsOne,
      );
      expect(find.byKey(const ValueKey('chat-quote-selection')), findsOne);
      expect(find.text('1 message selected'), findsOne);

      await tester.tap(find.byKey(const ValueKey('chat-message-selector-1')));
      await tester.pump();
      expect(find.text('2 messages selected'), findsOne);
      await tester.tap(find.byKey(const ValueKey('chat-copy-selection')));
      await tester.pumpAndSettle();

      expect(api.chatQuotesGenerated.single.channelId, 9);
      expect(api.chatQuotesGenerated.single.messageIds, [1, 2]);
      expect(copied, ['[chat channel="Chat"]\nSelected\n[/chat]']);
      expect(find.text('Messages copied!'), findsOne);

      await tester.tap(find.bySemanticsLabel('Close notification'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-cancel-selection')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('chat-message-selection-bar')),
        findsNothing,
      );
      expect(find.byType(DCheckbox), findsNothing);
    });

    testWidgets('confirms and bulk-deletes an allowed message selection', (
      tester,
    ) async {
      const user = DiscourseUser(id: 2, username: 'sam');
      final api = _ChatApi(
        user: user,
        openPages: {
          firstSite: [_messagesPage(1, 2)],
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: user,
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 2, canDeleteSelf: true),
      );

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      await _startSelectingNewestMessage(tester);
      await tester.tap(find.byKey(const ValueKey('chat-message-selector-1')));
      await tester.pump();

      final deleteButton = find.byKey(const ValueKey('chat-delete-selection'));
      expect(tester.widget<DButton>(deleteButton).onPressed, isNotNull);
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete selected messages?'), findsOne);
      expect(
        find.text('Are you sure you want to delete 2 messages?'),
        findsOne,
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm-delete-chat-messages')),
      );
      await tester.pumpAndSettle();

      expect(api.chatMessageBatchesDeleted.single.channelId, 9);
      expect(api.chatMessageBatchesDeleted.single.messageIds, [1, 2]);
      expect(find.text('2 messages were deleted. [view all]'), findsOne);
      expect(find.text('Messages deleted.'), findsOne);
      expect(tester.widget<DButton>(deleteButton).onPressed, isNull);
    });

    testWidgets('moves a moderator selection and opens its destination', (
      tester,
    ) async {
      const user = DiscourseUser(id: 7, username: 'moderator', staff: true);
      const source = ChatChannel(
        id: 9,
        title: 'Bugs',
        kind: ChatChannelKind.category,
        canModerate: true,
        membership: ChatMembership(following: true),
      );
      const destination = ChatChannel(
        id: 10,
        title: 'Support',
        kind: ChatChannelKind.category,
        membership: ChatMembership(following: true),
      );
      final api = _ChatApi(
        user: user,
        chatChannelsBySite: const {
          firstSite: ChatChannels(public: [source, destination], direct: []),
        },
        chatMoveFirstMessageId: 101,
        openPages: {
          firstSite: [_messagesPage(1, 2)],
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: user,
      );
      addTearDown(controller.dispose);
      await controller.chat.loadChannels(firstSite);
      expect(controller.openChatChannel(9), isTrue);

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      await _startSelectingNewestMessage(tester);
      await tester.tap(find.byKey(const ValueKey('chat-message-selector-1')));
      await tester.pump();

      final moveButton = find.byKey(const ValueKey('chat-move-selection'));
      expect(tester.widget<DButton>(moveButton).onPressed, isNotNull);
      await tester.tap(moveButton);
      await tester.pumpAndSettle();
      expect(find.text('Move messages'), findsOne);
      await tester.tap(find.byKey(const ValueKey('chat-move-destination')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Support').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm-move-chat-messages')),
      );
      await tester.pumpAndSettle();

      expect(api.chatMessageMoves.single.channelId, 9);
      expect(api.chatMessageMoves.single.destinationChannelId, 10);
      expect(api.chatMessageMoves.single.messageIds, [1, 2]);
      expect(controller.currentContent?.id, 'chat-c-10');
      expect(
        find.byKey(const ValueKey('chat-message-selection-bar')),
        findsNothing,
      );
    });

    testWidgets('a queued history page cannot target a replacement window', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [
            _messagesPage(1, 1, canLoadMorePast: true),
            _messagesPage(10, 1, canLoadMorePast: true),
            _messagesPage(20, 1, canLoadMorePast: true),
          ],
          secondSite: const [],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));
      await controller.chat.openChannel(firstSite, 9);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Replace the mounted reader before its queued history fill runs.
        unawaited(_mountedReader(tester).open(force: true));
      });
      await tester.pumpWidget(_TestView(controller: controller));

      expect(_mountedReader(tester).stream.oldestId, 10);
      expect(api.olderSites, isEmpty);
    });

    testWidgets('a failed history page is asked for again only by a scroll', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      // Tall enough to show the whole window, so only its oldest row's build
      // can ask for history.
      await tester.binding.setSurfaceSize(const Size(800, 3000));
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 20, canLoadMorePast: true)],
        },
        failOlder: true,
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 20));

      await tester.pumpWidget(_TestView(controller: controller));
      // Each failure republishes the window, which rebuilds its oldest row.
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump();
      }

      final oldest = find.byWidgetPredicate(
        (widget) => widget is ChatMessageTile && widget.messageId == 1,
      );
      expect(oldest, findsOne);
      expect(api.olderSites, [firstSite]);

      await tester.binding.setSurfaceSize(const Size(800, 700));
      await tester.pumpAndSettle();
      expect(oldest.hitTestable(), findsNothing);
      expect(api.olderSites, hasLength(1));

      await tester.drag(_verticalChatScroll(), const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(oldest, findsOne);
      final asked = api.olderSites.length;
      expect(asked, greaterThan(1));

      // Scrolled to the oldest edge, the same failed window is not re-asked.
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump();
      }
      expect(api.olderSites, hasLength(asked));
    });

    for (final older in [true, false]) {
      testWidgets(
        'a failed ${older ? 'older' : 'newer'} page is asked for once per drag',
        (tester) async {
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.binding.setSurfaceSize(const Size(800, 400));
          final api = _ChatApi(
            openPages: {
              firstSite: [
                _messagesPage(
                  1,
                  20,
                  canLoadMorePast: older,
                  canLoadMoreFuture: !older,
                ),
              ],
            },
            failOlder: older,
            failNewer: !older,
          );
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          controller.chatRecords.put(
            firstSite,
            _channel(lastRead: older ? 20 : 1),
          );

          await tester.pumpWidget(_TestView(controller: controller));
          await tester.pumpAndSettle();
          final requests = older ? api.olderSites : api.newerSites;
          final position = tester
              .state<ScrollableState>(_verticalChatScroll())
              .position;
          expect(position.maxScrollExtent, greaterThan(16));
          final travel = position.pixels < position.maxScrollExtent / 2
              ? 8.0
              : -8.0;

          Future<int> requestsDuringDrag() async {
            final before = requests.length;
            await dragOnceThroughUpdates(
              tester,
              _verticalChatScroll(),
              travel: travel,
            );
            return requests.length - before;
          }

          expect(
            [await requestsDuringDrag(), await requestsDuringDrag()],
            [1, 1],
          );

          final start = position.pixels.clamp(
            8.0,
            position.maxScrollExtent - 8,
          );
          final afterDrags = requests.length;
          for (var update = 0; update < 20; update++) {
            position.jumpTo(start + (update.isEven ? 8 : -8));
            await tester.pump();
          }
          expect(requests, hasLength(afterDrags));
        },
      );
    }

    testWidgets('a fresh load lets a failed page be asked for again', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(800, 400));
      final page = _messagesPage(1, 20, canLoadMorePast: true);
      final api = _ChatApi(
        openPages: {
          firstSite: [page, page],
        },
        failOlder: true,
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 20));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      Future<void> nudge() async {
        final position = tester
            .state<ScrollableState>(_verticalChatScroll())
            .position;
        position.jumpTo(position.pixels + 8);
        await tester.pump();
        position.jumpTo(position.pixels - 8);
        await tester.pump();
      }

      await nudge();
      expect(api.olderSites, [firstSite]);

      await _mountedReader(tester).open(force: true);
      await tester.pumpAndSettle();
      await nudge();

      expect(api.olderSites, [firstSite, firstSite]);
    });

    testWidgets('a page that loaded asks for the next one on the next scroll', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(800, 400));
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(10, 20, canLoadMorePast: true)],
        },
        olderCanLoadMorePast: true,
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 29));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(_verticalChatScroll())
          .position;
      final start = position.pixels;
      Future<void> nudge(double offset) async {
        position.jumpTo(start + offset);
        await tester.pump();
      }

      await nudge(8);
      final asked = api.olderSites.length;
      expect(asked, greaterThan(0));
      await nudge(16);
      expect(api.olderSites.length, greaterThan(asked));
    });

    testWidgets('a paging flag does not reproject the whole message window', (
      tester,
    ) async {
      final older = Completer<ChatMessagePage>();
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 50, canLoadMorePast: true)],
        },
        gatedOlder: older,
      );
      final reads = _MessageReads();
      final controller = await _controller(
        api,
        sites: const [firstSite],
        messageReads: reads,
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 50));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      // Opening reads the page it stores, so the zeros below come from the
      // store Chat actually reads rather than from a store it does not use.
      expect(reads.count, greaterThan(0));
      reads.count = 0;

      final request = _mountedReader(tester).loadOlder();
      await tester.pump();

      expect(_mountedReader(tester).stream.loadingOlder, isTrue);
      expect(reads.count, 0);

      older.complete(_messagesPage(-1, 1));
      await request;
      await tester.pump();

      // The page seam is resolved through the rows' stable refs; the fifty-message
      // window already projected is never scanned again. This is the bound that
      // keeps repeated backscrolling from becoming progressively more expensive.
      expect(reads.count, 0);
    });

    testWidgets('a live message does not reproject the held window', (
      tester,
    ) async {
      // Admission legitimately reads the arriving record and the newest one it
      // is ordered against; anything proportional to the window is a rescan.
      Future<({List<int> reads, int capacity})> liveArrivalReads(
        int window,
      ) async {
        const reader = DiscourseUser(id: 7, username: 'reader');
        final newestAt = DateTime.utc(2026, 1, 1, 0, window);
        final api = _ChatApi(
          user: reader,
          chatChannelsBySite: {
            firstSite: ChatChannels(
              public: [
                ChatChannel(
                  id: 9,
                  title: 'Chat',
                  kind: ChatChannelKind.category,
                  membership: ChatMembership(
                    following: true,
                    lastReadMessageId: window - 10,
                  ),
                  lastMessageId: window,
                  lastMessageAt: newestAt,
                ),
              ],
            ),
          },
          openPages: {
            firstSite: [_messagesPage(1, window)],
          },
        );
        final reads = _MessageReads();
        final controller = await _controller(
          api,
          sites: const [firstSite],
          messageReads: reads,
          user: reader,
        );
        try {
          await controller.chat.loadChannels(firstSite);
          await controller.chat.openChannel(firstSite, 9);
          await tester.pumpWidget(_TestView(controller: controller));
          await tester.pumpAndSettle();
          expect(
            controller.chat.stream(firstSite, 9).messageIds,
            hasLength(window),
          );
          // The count below is only meaningful from the store Chat reads.
          expect(reads.count, greaterThan(0));
          tester
              .state<ScrollableState>(_verticalChatScroll())
              .position
              .jumpTo(600);
          await tester.pumpAndSettle();
          final anchored = _visibleMessageTops(tester);
          expect(anchored, isNotEmpty);
          final tracker = FakeSiteTracker.built.singleWhere(
            (tracker) => tracker.siteUrl == firstSite,
          );
          final samples = <int>[];
          for (var arrival = 1; arrival <= 8; arrival++) {
            reads.count = 0;
            tracker.deliverPluginMessage('/chat/9/new-messages', {
              'type': 'channel',
              'channel_id': 9,
              'message': {
                'id': window + arrival,
                'chat_channel_id': 9,
                'message': 'hello',
                'cooked': '<p>hello</p>',
                'created_at': newestAt
                    .add(Duration(minutes: arrival))
                    .toIso8601String(),
                'user': {'id': 2, 'username': 'sam'},
              },
            });
            await tester.pump();
            await tester.pump();
            samples.add(reads.count);
            _expectSameTops(_visibleMessageTops(tester), anchored);

            final stream = controller.chat.stream(firstSite, 9);
            expect(stream.messageIds.last, window + arrival);
            expect(
              stream.messageIds,
              hasLength(
                window ==
                        controller
                            .chat
                            .canonicalMessageRetentionBudgetForTesting
                    ? window
                    : window + arrival,
              ),
            );
            final items = tester
                .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                .items;
            expect(
              items.whereType<ChatStreamMessage>().map((item) => item.id),
              stream.messageIds,
            );
            expect(
              items,
              buildChatStream(
                controller.chat.messages(firstSite, 9),
                time: controller.chat.timeFor(firstSite),
                lastReadMessageId: stream.lastReadOnOpen,
              ),
            );
          }
          return (
            reads: samples,
            capacity:
                controller.chat.canonicalMessageRetentionBudgetForTesting!,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      }

      final small = await liveArrivalReads(50);
      final large = await liveArrivalReads(400);
      final capacity = await liveArrivalReads(small.capacity);
      if (const bool.fromEnvironment('CHAT_WINDOW_BENCHMARK')) {
        debugPrint(
          'CHAT_WINDOW_READS capacity=${small.capacity} '
          'small=${small.reads} large=${large.reads} capacityReads=${capacity.reads}',
        );
      }

      // Arrivals must not reread message records from the retained window.
      expect(large.reads, small.reads);
      expect(capacity.reads, small.reads);
    });

    for (final intoPast in [false, true]) {
      for (final deleted in [false, true]) {
        testWidgets(
          'a replacement fetch rebuilds retained grouping past $intoPast deleted $deleted',
          (tester) async {
            final api = _ChatApi(
              openPages: {},
              chatChannelsBySite: {
                firstSite: ChatChannels(public: [_channel(lastRead: 0)]),
              },
            );
            final controller = await _controller(api, sites: const [firstSite]);
            final capacity =
                controller.chat.canonicalMessageRetentionBudgetForTesting!;
            final first = intoPast ? 101 : 1;
            final replacementFirst = first + (intoPast ? -1 : 1);
            api.openPages[firstSite] = [
              _messagesPage(first, capacity),
              (
                messages: [
                  for (
                    var id = replacementFirst;
                    id < replacementFirst + capacity;
                    id++
                  )
                    if (id == 500)
                      _message(
                        id,
                        authorId: deleted ? 2 : 3,
                        deletedAt: deleted ? DateTime.utc(2026, 1, 2) : null,
                      )
                    else
                      _message(id),
                ],
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            ];
            await controller.chat.loadChannels(firstSite);
            try {
              await controller.chat.openChannel(firstSite, 9);
              await tester.pumpWidget(_TestView(controller: controller));
              await tester.pumpAndSettle();
              final before = _mountedReader(tester).stream;
              final oldItems = tester
                  .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                  .items;
              final oldFollowing = oldItems
                  .whereType<ChatStreamMessage>()
                  .firstWhere((item) => item.id == 501);
              expect(oldFollowing.chained, isTrue);
              controller.chatRecords.put(
                firstSite,
                _channel(lastRead: before.lastReadOnOpen ?? 0),
              );

              await _mountedReader(tester).open(force: true);
              await tester.pump();

              final stream = _mountedReader(tester).stream;
              expect(stream.fetches, before.fetches + 1);
              expect(stream.lastReadOnOpen, before.lastReadOnOpen);
              expect(stream.messageIds, hasLength(capacity));
              expect(stream.messageIds.first, replacementFirst);
              final items = tester
                  .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                  .items;
              expect(
                items
                    .whereType<ChatStreamMessage>()
                    .firstWhere((item) => item.id == 501)
                    .chained,
                isFalse,
              );
              expect(
                items,
                buildChatStream(
                  _mountedReader(tester).messages,
                  time: controller.chat.timeFor(firstSite),
                  lastReadMessageId: stream.lastReadOnOpen,
                ),
              );
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              controller.dispose();
            }
          },
        );
      }
    }

    for (final nonmonotone in [false, true]) {
      testWidgets(
        'a changed retained overlap falls back with nonmonotone $nonmonotone',
        (tester) async {
          final api = _ChatApi(
            openPages: {},
            chatChannelsBySite: {
              firstSite: ChatChannels(public: [_channel(lastRead: 0)]),
            },
          );
          final controller = await _controller(api, sites: const [firstSite]);
          final capacity =
              controller.chat.canonicalMessageRetentionBudgetForTesting!;
          final ids = [
            if (nonmonotone) ...[
              1,
              for (var id = 3; id <= capacity; id++) id,
              2,
            ] else ...[
              for (var id = 1; id <= capacity; id++) id,
            ],
          ];
          api.openPages[firstSite] = [
            (
              messages: [
                for (var index = 0; index < ids.length; index++)
                  _message(
                    ids[index],
                    createdAt: DateTime.utc(2026, 1, 1, 0, index + 1),
                  ),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
            (
              messages: [
                for (var id = 2; id <= capacity + 2; id++)
                  if (id != 500) _message(id),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          ];
          await controller.chat.loadChannels(firstSite);
          controller.chatRecords.put(
            firstSite,
            _channel(lastRead: nonmonotone ? 2 : capacity - 10),
          );
          try {
            await controller.chat.openChannel(firstSite, 9);
            await tester.pumpWidget(_TestView(controller: controller));
            await tester.pumpAndSettle();
            if (nonmonotone) {
              for (var arrival = 1; arrival <= 2; arrival++) {
                FakeSiteTracker.built
                    .singleWhere((tracker) => tracker.siteUrl == firstSite)
                    .deliverPluginMessage('/chat/9/new-messages', {
                      'type': 'channel',
                      'channel_id': 9,
                      'message': {
                        'id': capacity + arrival,
                        'chat_channel_id': 9,
                        'cooked': '<p>Another arrival</p>',
                        'created_at': DateTime.utc(
                          2026,
                          1,
                          1,
                          0,
                          capacity + arrival,
                        ).toIso8601String(),
                        'user': {'id': 2, 'username': 'sam'},
                      },
                    });
              }
            } else {
              await _mountedReader(tester).open(force: true);
            }
            await tester.pump();

            final stream = _mountedReader(tester).stream;
            expect(stream.messageIds, hasLength(capacity));
            expect(stream.messageIds.first, nonmonotone ? 4 : 2);
            expect(stream.messageIds.last, capacity + 2);
            expect(
              tester
                  .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                  .items,
              buildChatStream(
                _mountedReader(tester).messages,
                time: controller.chat.timeFor(firstSite),
                lastReadMessageId: stream.lastReadOnOpen,
              ),
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            controller.dispose();
          }
        },
      );
    }

    for (final atPresent in [false, true]) {
      testWidgets(
        'an older page slides the retained projection at present $atPresent',
        (tester) async {
          final api = _ChatApi(
            openPages: {},
            chatChannelsBySite: {
              firstSite: ChatChannels(public: [_channel(lastRead: 0)]),
            },
          );
          final reads = _MessageReads();
          final controller = await _controller(
            api,
            sites: const [firstSite],
            messageReads: reads,
          );
          final capacity =
              controller.chat.canonicalMessageRetentionBudgetForTesting!;
          api.openPages[firstSite] = [
            _messagesPage(101, capacity, canLoadMorePast: true),
          ];
          await controller.chat.loadChannels(firstSite);
          controller.chatRecords.put(
            firstSite,
            _channel(lastRead: capacity + 90),
          );
          try {
            await controller.chat.openChannel(firstSite, 9);
            await tester.pumpWidget(_TestView(controller: controller));
            await tester.pumpAndSettle();
            if (!atPresent) {
              tester
                  .state<ScrollableState>(_verticalChatScroll())
                  .position
                  .jumpTo(3000);
              await tester.pumpAndSettle();
            }
            final middle = tester
                .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                .items
                .whereType<ChatStreamMessage>()
                .firstWhere((item) => item.id == 500);
            expect(_mountedReader(tester).stream.canLoadMorePast, isTrue);
            reads.count = 0;

            await _mountedReader(tester).loadOlder();
            expect(_mountedReader(tester).stream.messageIds.first, 100);
            await tester.pump();
            await tester.pump();

            expect(api.olderSites, contains(firstSite));
            expect(reads.count, lessThan(50));
            final stream = _mountedReader(tester).stream;
            expect(stream.messageIds, hasLength(capacity));
            expect(api.newerSites, atPresent ? contains(firstSite) : isEmpty);
            expect(stream.messageIds.first, atPresent ? 101 : 100);
            expect(stream.messageIds.last, capacity + (atPresent ? 100 : 99));
            final items = tester
                .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                .items;
            expect(
              items.whereType<ChatStreamMessage>().firstWhere(
                (item) => item.id == 500,
              ),
              same(middle),
            );
            expect(
              items,
              buildChatStream(
                _mountedReader(tester).messages,
                time: controller.chat.timeFor(firstSite),
                lastReadMessageId: stream.lastReadOnOpen,
              ),
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            controller.dispose();
          }
        },
      );
    }

    for (final atCapacity in [false, true]) {
      testWidgets(
        'a live arrival keeps an optimistic tail at capacity $atCapacity',
        (tester) async {
          final api = _ChatApi(
            openPages: {},
            chatChannelsBySite: {
              firstSite: ChatChannels(public: [_channel(lastRead: 0)]),
            },
          );
          final gate = Completer<void>();
          api.chatSendGate = gate;
          final controller = await _controller(api, sites: const [firstSite]);
          final window = atCapacity
              ? controller.chat.canonicalMessageRetentionBudgetForTesting!
              : 50;
          api.openPages[firstSite] = [_messagesPage(1, window)];
          await controller.chat.loadChannels(firstSite);
          controller.chatRecords.put(firstSite, _channel(lastRead: window));
          try {
            await controller.chat.openChannel(firstSite, 9);
            await tester.pumpWidget(_TestView(controller: controller));
            await tester.pumpAndSettle();
            final sending = controller.chat.sendMessage(
              firstSite,
              9,
              OutgoingChatMessage.text('Still sending'),
            )!;
            await tester.pump();
            final localIds = controller.chat
                .stream(firstSite, 9)
                .localMessageIds;
            expect(localIds, [sending.localId]);

            FakeSiteTracker.built
                .singleWhere((tracker) => tracker.siteUrl == firstSite)
                .deliverPluginMessage('/chat/9/new-messages', {
                  'type': 'channel',
                  'channel_id': 9,
                  'message': {
                    'id': window + 1,
                    'chat_channel_id': 9,
                    'cooked': '<p>Another arrival</p>',
                    'created_at': DateTime.utc(
                      2026,
                      1,
                      1,
                      0,
                      window + 1,
                    ).toIso8601String(),
                    'user': {'id': 2, 'username': 'sam'},
                  },
                });
            await tester.pump();

            final stream = controller.chat.stream(firstSite, 9);
            expect(stream.messageIds.last, window + 1);
            expect(stream.localMessageIds, same(localIds));
            final items = tester
                .widget<ChatMessageStream>(find.byType(ChatMessageStream))
                .items;
            expect(
              items.whereType<ChatStreamMessage>().last.id,
              sending.localId,
            );
            expect(
              items,
              buildChatStream(
                controller.chat.messages(firstSite, 9),
                time: controller.chat.timeFor(firstSite),
                lastReadMessageId: stream.lastReadOnOpen,
              ),
            );
          } finally {
            gate.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            controller.dispose();
          }
        },
      );
    }

    testWidgets('message skeletons represent paging in either direction', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final message = _message(1);
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 1))
        ..put(firstSite, message);
      final semantics = tester.ensureSemantics();

      try {
        await tester.pumpWidget(
          _TestStreamView(
            controller: controller,
            messages: [message],
            stream: const ChatStreamState(
              messageIds: [1],
              loadingOlder: true,
              loadingNewer: true,
              fetchedOnce: true,
              fetches: 1,
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final older = find.byKey(const ValueKey('chat-loading-older-skeleton'));
        final newer = find.byKey(const ValueKey('chat-loading-newer-skeleton'));
        expect(older, findsOneWidget);
        expect(newer, findsOneWidget);
        expect(
          find.descendant(of: older, matching: find.byType(DSkeleton)),
          findsNWidgets(5),
        );
        expect(
          find.descendant(of: newer, matching: find.byType(DSkeleton)),
          findsNWidgets(5),
        );
        expect(find.bySemanticsLabel('Loading older messages'), findsOneWidget);
        expect(find.bySemanticsLabel('Loading newer messages'), findsOneWidget);
        expect(find.byType(DSpinner), findsNothing);
      } finally {
        semantics.dispose();
      }
    });
  });

  group('navigation and reading state', () {
    testWidgets(
      'jump to latest reaches the bottom when the latest page overlaps the read message',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = _ChatApi(
          failNewer: true,
          openPages: {
            firstSite: [
              _messagesPage(1, 40, canLoadMoreFuture: true),
              _messagesPage(1, 80),
            ],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 1));
        await controller.chat.openChannel(firstSite, 9);
        await tester.pumpWidget(
          ValueListenableBuilder<ChatStreamState>(
            valueListenable: controller.chat.streamListenable(firstSite, 9),
            builder: (context, stream, _) => _TestStreamView(
              controller: controller,
              theme: AppTheme.light.copyWith(platform: defaultTargetPlatform),
              messages: [
                for (final id in stream.messageIds)
                  controller.chat.messageRef(firstSite, id).value!,
              ],
              lastReadMessageId: stream.lastReadOnOpen,
              stream: stream,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(controller.chat.stream(firstSite, 9).atPresent, isFalse);
        expect(controller.chat.stream(firstSite, 9).newestId, 40);
        final button = find.bySemanticsLabel('Jump to latest messages');
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(controller.chat.stream(firstSite, 9).newestId, 80);
        final position = tester
            .state<ScrollableState>(_verticalChatScroll())
            .position;
        expect(position.pixels, 0);
        expect(button, findsNothing);
        expect(
          find.text('Message 80', findRichText: true).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );

    testWidgets(
      'jump to latest reaches the bottom after both a drag and an active fling',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final controller = await _controller(
          _ChatApi(
            openPages: {
              firstSite: [_messagesPage(1, 80)],
            },
          ),
          sites: const [firstSite],
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 80));
        await tester.pumpWidget(
          _TestView(
            controller: controller,
            theme: AppTheme.light.copyWith(platform: defaultTargetPlatform),
          ),
        );
        await tester.pumpAndSettle();
        final scrollable = _verticalChatScroll();
        final position = tester.state<ScrollableState>(scrollable).position;
        for (final moving in [false, true]) {
          expect(position.pixels, 0);
          if (moving) {
            await tester.fling(scrollable, const Offset(0, 400), 1500);
            await tester.pump(const Duration(milliseconds: 100));
            expect(position.isScrollingNotifier.value, isTrue);
          } else {
            await tester.drag(scrollable, const Offset(0, 400));
            await tester.pumpAndSettle();
          }
          expect(position.pixels, greaterThan(120));
          final button = find.bySemanticsLabel('Jump to latest messages');
          expect(button.hitTestable(), findsOneWidget);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(position.pixels, 0);
          expect(button, findsNothing);
          expect(
            find.text('Message 80', findRichText: true).hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );

    for (final target in const <ChatStreamTarget>[
      ChatChannelTarget(9),
      ChatThreadTarget(channelId: 9, threadId: 3),
    ]) {
      testWidgets(
        'Arrow, Home, End, and Command+Arrow navigate the ${target.isThread ? 'thread' : 'channel'} stream',
        (tester) async {
          final api = _ChatApi(openPages: const {});
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          final messages = [for (var id = 1; id <= 80; id++) _message(id)];
          controller.chatRecords
            ..put(firstSite, _channel(lastRead: 80))
            ..putAll(firstSite, messages);

          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              messages: messages,
              target: target,
              stream: ChatStreamState(
                messageIds: [for (final message in messages) message.id],
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final scroll = tester
              .state<ScrollableState>(_verticalChatScroll())
              .position;
          expect(scroll.pixels, 0);

          expect(await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp), isTrue);
          await tester.pumpAndSettle();
          expect(scroll.pixels, greaterThan(0));

          final afterUp = scroll.pixels;
          expect(
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown),
            isTrue,
          );
          await tester.pumpAndSettle();
          expect(scroll.pixels, lessThan(afterUp));

          // The current route's stream owns navigation immediately.
          await tester.sendKeyEvent(LogicalKeyboardKey.home);
          await tester.pump();
          expect(scroll.pixels, closeTo(scroll.maxScrollExtent, 0.1));
          expect(scroll.pixels, greaterThan(0));

          await tester.sendKeyEvent(LogicalKeyboardKey.end);
          await tester.pump();
          expect(scroll.pixels, 0);

          // Pointer interaction can give this stream ownership in a split layout.
          await tester.tap(find.byKey(_messageList));
          await tester.pump();

          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await tester.pump();
          expect(scroll.pixels, closeTo(scroll.maxScrollExtent, 0.1));

          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await tester.pump(const Duration(milliseconds: 50));
          expect(scroll.pixels, 0);
        },
      );
    }

    for (final forward in [false, true]) {
      testWidgets(
        'history page retains mounted HTML and viewport anchor forward $forward',
        (tester) async {
          final api = _ChatApi(openPages: const {});
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          final messages = [for (var id = 1; id <= 80; id++) _message(id)];
          controller.chatRecords
            ..put(firstSite, _channel(lastRead: 80))
            ..putAll(firstSite, messages);
          Widget view(List<ChatMessage> page) => _TestStreamView(
            controller: controller,
            messages: page,
            stream: ChatStreamState(
              messageIds: [for (final message in page) message.id],
              fetchedOnce: true,
              fetches: 1,
              canLoadMoreFuture: forward,
            ),
          );
          final held = forward
              ? messages.take(40).toList()
              : messages.skip(40).toList();
          await tester.pumpWidget(view(held));
          await tester.pumpAndSettle();
          final position = tester
              .state<ScrollableState>(_verticalChatScroll())
              .position;
          if (!forward) {
            position.jumpTo(320);
            await tester.pumpAndSettle();
          }
          final seen = _visibleMessageTops(tester);
          final html = find.byType(CookedHtml).evaluate().toSet();
          expect(seen, isNotEmpty);
          expect(html, isNotEmpty);
          await tester.pumpWidget(view(messages));
          await tester.pumpAndSettle();
          final after = _visibleMessageTops(tester);
          if (forward) {
            expect(after.keys, containsAll(seen.keys));
            final anchor = find.byKey(const ValueKey('chat-message-40'));
            expect(
              tester.getBottomLeft(anchor).dy,
              closeTo(tester.getRect(_verticalChatScroll()).bottom, 0.1),
            );
          } else {
            _expectSameTops(after, seen);
          }
          expect(html.every((element) => element.mounted), isTrue);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('a day landing supersedes a staged forward-page correction', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final messages = [for (var id = 1; id <= 80; id++) _message(id)];
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 80))
        ..putAll(firstSite, messages);
      Widget view(List<ChatMessage> page) => _TestStreamView(
        controller: controller,
        messages: page,
        stream: ChatStreamState(
          messageIds: [for (final message in page) message.id],
          fetchedOnce: true,
          fetches: 1,
          canLoadMoreFuture: true,
        ),
      );
      await tester.pumpWidget(view(messages.take(40).toList()));
      await tester.pumpAndSettle();
      final day = tester
          .widgetList<StreamDaySeparator>(find.byType(StreamDaySeparator))
          .singleWhere((separator) => separator.floating);
      tester.binding.addPostFrameCallback((_) => day.onTap!());
      await tester.pumpWidget(view(messages));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-message-1')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a deferred Home correction cannot move a replacement thread', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final messages = [for (var id = 1; id <= 80; id++) _message(id)];
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 80))
        ..putAll(firstSite, messages);
      Widget view(ChatStreamTarget target) => _TestStreamView(
        controller: controller,
        messages: messages,
        target: target,
        stream: ChatStreamState(
          messageIds: [for (final message in messages) message.id],
          fetchedOnce: true,
          fetches: 1,
        ),
      );
      await tester.pumpWidget(view(const ChatChannelTarget(9)));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(_verticalChatScroll())
          .position;
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpWidget(
        view(const ChatThreadTarget(channelId: 9, threadId: 3)),
      );
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('jump to latest is a named compact keyboard target', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [
            _messagesPage(1, 120, canLoadMoreFuture: true),
            _messagesPage(180, 1),
          ],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));
      final semantics = tester.ensureSemantics();

      try {
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();

        final icon = find.descendant(
          of: find.bySemanticsLabel('Jump to latest messages'),
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon == DIcons.chevronDown,
          ),
        );
        expect(icon, findsOneWidget);
        final target = find.ancestor(of: icon, matching: find.byType(DButton));
        expect(tester.getSize(target), const Size.square(30));
        final tokens = DTokens.of(tester.element(target));
        final surface = buttonSurface(tester, of: target);
        expect(surface.borderRadius, BorderRadius.circular(15));
        expect(surface.color, tokens.raisedBackground);
        expect(
          surface.borderColor,
          Color.lerp(tokens.background, tokens.foreground, .12),
        );
        expect(
          tester.getCenter(target).dx,
          tester.getCenter(find.byType(ChatChannelView)).dx,
        );
        expect(
          tester.getSemantics(target),
          isSemantics(
            label: 'Jump to latest messages',
            isButton: true,
            isFocusable: true,
            hasTapAction: true,
            hasFocusAction: true,
          ),
        );

        bool targetIsFocused() =>
            tester
                .getSemantics(target)
                .getSemanticsData()
                .flagsCollection
                .isFocused ==
            Tristate.isTrue;
        // Virtualization changes how many message actions precede this target.
        final tabLimit =
            FocusManager.instance.rootScope.traversalDescendants.length;
        for (var step = 0; step < tabLimit && !targetIsFocused(); step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(targetIsFocused(), isTrue);
        expect(
          tester.getSemantics(target),
          isSemantics(isFocusable: true, isFocused: true),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(icon, findsNothing);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('End loads the latest window from historical messages', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [
            _messagesPage(1, 120, canLoadMoreFuture: true),
            _messagesPage(180, 1),
          ],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      expect(api.targetMessageIds, [null]);

      await tester.tap(find.byKey(_messageList));
      await tester.pump();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.end), isTrue);
      await tester.pumpAndSettle();

      expect(api.targetMessageIds, [null, null]);
      expect(_mountedReader(tester).stream.newestId, 180);
      expect(_mountedReader(tester).stream.atPresent, isTrue);
      expect(
        tester.state<ScrollableState>(_verticalChatScroll()).position.pixels,
        0,
      );
    });

    testWidgets(
      'a background same-channel message link waits for its own tab',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(40, 5)],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 40));
        controller.desktopTopicTabs = true;
        expect(controller.openChatChannel(9), isTrue);
        final source = controller.activeTabId;
        await tester.pumpWidget(
          ShellScope(
            controller: controller,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              home: const TopicPresentationPreferences(
                child: Scaffold(body: DesktopPanels()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        api.targetMessageIds.clear();
        expect(
          find.byKey(const ValueKey('chat-message-highlight')),
          findsNothing,
        );

        final openedTabs = <String>[];
        for (final messageId in [42, 43, 44]) {
          expect(
            await controller.pluginSession
                .require(chatShellService)
                .openPluginUrl(
                  '$firstSite/chat/c/-/9/$messageId',
                  origin: PluginLinkOrigin.mainPanelNewTab,
                ),
            isTrue,
          );
          openedTabs.add(controller.tabsForCurrentForum.last.id);
          await tester.pumpAndSettle();
        }

        expect(controller.activeTabId, source);
        expect(api.targetMessageIds.whereType<int>(), isEmpty);
        expect(
          find.byKey(const ValueKey('chat-message-highlight')),
          findsNothing,
        );

        controller.closeTab(openedTabs.removeLast());
        await tester.pumpAndSettle();
        expect(controller.chatNavigation.value?.messageId, 43);

        controller.selectTab(openedTabs.first);
        await tester.pumpAndSettle();

        expect(api.targetMessageIds, contains(42));
        expect(api.targetMessageIds, isNot(contains(43)));
        expect(
          find.byKey(const ValueKey('chat-message-highlight')),
          findsOneWidget,
        );
        api.targetMessageIds.clear();
        controller.selectTab(openedTabs.last);
        await tester.pumpAndSettle();
        expect(api.targetMessageIds, contains(43));
        expect(controller.chatNavigation.value, isNull);
      },
    );

    testWidgets(
      'an explicit channel target is fetched and transiently highlighted',
      (tester) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(40, 5)],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 40));
        controller.chatNavigation.offer(
          ChatNavigationTarget(
            siteUrl: 'https://one.example',
            route: ChatRoute.channel(9),
            messageId: 42,
          ),
        );

        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();

        expect(api.targetMessageIds, [42]);
        expect(controller.chatNavigation.value, isNull);
        expect(
          find.byKey(const ValueKey('chat-message-highlight')),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('chat-message-highlight')),
          findsNothing,
        );
      },
    );

    testWidgets('a direct-reply indicator fetches and highlights its message', (
      tester,
    ) async {
      const reply = ChatReplyTo(
        id: 1,
        userId: 2,
        excerpt: 'Message 1',
        username: 'sam',
      );
      final page = (
        messages: [
          _message(1),
          _message(2),
          _message(3, authorId: 3, replyTo: reply),
        ],
        canLoadMorePast: false,
        canLoadMoreFuture: false,
        targetMessageId: null,
      );
      final api = _ChatApi(
        openPages: {
          firstSite: [page, page],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 2));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ChatMessageTile.replyIndicatorKey(reply.id)));
      await tester.pumpAndSettle();

      expect(api.targetMessageIds.last, reply.id);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-message-highlight')),
          matching: find.byKey(const ValueKey('chat-message-1')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('channel loading never builds the expanded header', (
      tester,
    ) async {
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final controller = await _controller(
        _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 30)],
          },
          gatedOpen: (siteUrl: firstSite, number: 1, gate: gate),
        ),
        sites: const [firstSite],
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 30));
      await tester.pumpWidget(_TestView(controller: controller));
      final header = find.byKey(const ValueKey('chat-channel-header'));
      final height = tester.getSize(header).height;
      void compactOnly() {
        expect(tester.getSize(header).height, height);
        expect(height, 47);
        expect(
          find.byKey(
            const ValueKey('chat-channel-header-metadata'),
            skipOffstage: false,
          ),
          findsNothing,
        );
        expect(
          find.byKey(
            const ValueKey('content-header-separator'),
            skipOffstage: false,
          ),
          findsNothing,
        );
      }

      compactOnly();
      await tester.pump();
      compactOnly();
      gate.complete();
      await tester.pumpAndSettle();
      compactOnly();
      final position = tester
          .state<ScrollableState>(_verticalChatScroll())
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      compactOnly();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a short channel retracts its own header on an upward swipe',
      (tester) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 14)],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 14));
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        final scroll = _verticalChatScroll();
        final position = tester.state<ScrollableState>(scroll).position;
        expect(position.maxScrollExtent, greaterThan(40));
        expect(position.maxScrollExtent, lessThan(position.viewportDimension));
        position.jumpTo(position.maxScrollExtent - 40);
        await tester.pumpAndSettle();
        final geometry = DPageSurface.headerGeometryOf(
          tester.element(find.byType(ChatMessageStream)),
        )!;
        expect(geometry.visibleExtent, greaterThan(0));
        final viewport = tester.getRect(scroll);
        // A touch composer floats over the bottom of the transcript.
        await tester.timedDragFrom(
          Offset(
            viewport.center.dx,
            viewport.bottom - geometry.footerExtent - 16,
          ),
          const Offset(0, -180),
          const Duration(milliseconds: 300),
        );
        await tester.pumpAndSettle();
        expect(position.pixels, 0);
        expect(
          geometry.visibleExtent,
          0,
          reason:
              'offset=${position.pixels} max=${position.maxScrollExtent} viewport=${position.viewportDimension}',
        );
        expect(
          find
              .byKey(const ValueKey('content-header-title-action'))
              .hitTestable(),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }),
    );

    testWidgets(
      'pinned bar follows chat scroll direction and the top edge',
      (tester) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 80)],
          },
          chatPinsByChannel: {
            9: (
              pins: [
                ChatPin(
                  id: 91,
                  messageId: 2,
                  message: _message(2).withPinned(true),
                  pinnedBy: const ChatMessageAuthor(id: 4, username: 'sam'),
                  excerpt: 'Important answer',
                ),
              ],
              membership: const ChatMembership(following: true),
            ),
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(
          firstSite,
          _channel(lastRead: 80, pinnedMessagesCount: 1),
        );
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        final bar = find.byKey(const ValueKey('chat-pinned-message-bar'));
        final scroll = _verticalChatScroll();
        final position = tester.state<ScrollableState>(scroll).position;
        final streamElement = tester.element(find.byType(ChatMessageStream));
        final composerTop = tester.getTopLeft(find.byType(ChatComposer)).dy;
        position.jumpTo(700);
        await tester.pumpAndSettle();
        expect(bar.hitTestable(), findsOneWidget);
        void expectBar({required bool visible}) =>
            expect(bar.hitTestable(), visible ? findsOneWidget : findsNothing);

        Future<void> wheel(double delta) async {
          // The floating header shares the viewport's upper area; send input
          // through the exposed transcript below it.
          final viewport = tester.getRect(scroll);
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: Offset(viewport.center.dx, viewport.bottom - 8),
              scrollDelta: Offset(0, delta),
            ),
          );
          await tester.pumpAndSettle();
        }

        await wheel(200);
        expectBar(visible: false);
        final hiddenBottom = tester.getBottomLeft(bar).dy;
        expect(
          find.byKey(const ValueKey('chat-channel-header')),
          findsOneWidget,
        );
        final headerHeight = tester
            .getSize(find.byKey(const ValueKey('chat-channel-header')))
            .height;
        // The channel identity is revealed before the pinned row below it.
        await tester.pump(const Duration(milliseconds: 401));
        await wheel(-headerHeight - 60);
        expect(tester.getBottomLeft(bar).dy, greaterThan(hiddenBottom + 20));
        expectBar(visible: true);
        await wheel(-headerHeight - tester.getSize(bar).height);
        expectBar(visible: true);
        await tester.pump(const Duration(milliseconds: 401));
        await wheel(2000);
        expect(position.pixels, 0);
        expectBar(visible: false);
        // Lay out the oldest rows before using the virtual list's final extent.
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        position.jumpTo(position.maxScrollExtent - 40);
        await tester.pumpAndSettle();
        await wheel(-40);
        expectBar(visible: true);
        expect(
          tester.element(find.byType(ChatMessageStream)),
          same(streamElement),
        );
        expect(tester.getTopLeft(find.byType(ChatComposer)).dy, composerTop);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }),
    );

    for (final scale in [1.0, 2.0]) {
      testWidgets('pin sheet mounts only its viewport at text scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final api = _ChatApi(
          user: const DiscourseUser(id: 7, username: 'reader'),
          openPages: {
            firstSite: [_messagesPage(1, 3)],
          },
          chatPinsByChannel: {
            9: (
              pins: [
                for (var i = 1; i <= ChatPin.maximumPerChannel; i++)
                  ChatPin(
                    id: i,
                    messageId: i,
                    message: _message(i).withPinned(true),
                    pinnedBy: const ChatMessageAuthor(id: 4, username: 'sam'),
                    excerpt: 'Pinned answer $i',
                  ),
              ],
              membership: const ChatMembership(following: true),
            ),
          },
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          user: const DiscourseUser(id: 7, username: 'reader'),
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(
          firstSite,
          _channel(lastRead: 3, pinnedMessagesCount: ChatPin.maximumPerChannel),
        );
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Pinned messages'));
        await tester.pumpAndSettle();
        final rows = find.byWidgetPredicate(
          (widget) =>
              widget is DItem &&
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith('chat-pin-'),
          skipOffstage: false,
        );
        final mounted = rows.evaluate().length;
        debugPrint(
          'LAZY_LIST pins scale=$scale mounted=$mounted total=${ChatPin.maximumPerChannel}',
        );
        expect(mounted, lessThan(ChatPin.maximumPerChannel));
        final last = find.byKey(const ValueKey('chat-pin-1'));
        final scrollable = find
            .descendant(
              of: find.byType(DSheetContent),
              matching: find.byType(Scrollable),
            )
            .last;
        await tester.scrollUntilVisible(last, 500, scrollable: scrollable);
        await tester.tap(last);
        await tester.pumpAndSettle();
        expect(api.targetMessageIds.last, 1);
        expect(find.byType(DSheetContent), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }

    testWidgets('the pinned bar jumps to a pin and opens the complete list', (
      tester,
    ) async {
      final first = _message(
        2,
        authorId: -4000,
        flair: const UserFlair(
          groupId: 12,
          name: 'discourse_ai_users',
          url: 'discourse-ai',
        ),
      ).withPinned(true);
      final second = _message(3).withPinned(true);
      final api = _ChatApi(
        user: const DiscourseUser(id: 7, username: 'reader'),
        openPages: {
          firstSite: [_messagesPage(1, 3), _messagesPage(1, 3)],
        },
        chatPinsByChannel: {
          9: (
            pins: [
              ChatPin(
                id: 91,
                messageId: 2,
                message: first,
                pinnedBy: const ChatMessageAuthor(id: 4, username: 'sam'),
                excerpt: 'First important answer',
              ),
              ChatPin(
                id: 92,
                messageId: 3,
                message: second,
                pinnedBy: const ChatMessageAuthor(id: 7, username: 'reader'),
                excerpt: 'Newest important answer',
              ),
            ],
            membership: const ChatMembership(
              following: true,
              hasUnseenPins: true,
            ),
          ),
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: const DiscourseUser(id: 7, username: 'reader'),
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 3, pinnedMessagesCount: 2, hasUnseenPins: true),
      );

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(find.text('Pinned message'), findsOneWidget);
      expect(find.text('Newest important answer'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-pinned-message-bar')));
      await tester.pumpAndSettle();
      expect(api.targetMessageIds.last, 3);

      await tester.tap(find.byTooltip('Pinned messages'));
      await tester.pumpAndSettle();
      expect(find.text('Pinned messages'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-pin-91')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-pin-92')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-pin-91')),
          matching: find.byType(GroupFlairBadge),
        ),
        findsOneWidget,
      );
      expect(api.chatPinsRead, [9]);
      expect(
        controller.chat.channel(firstSite, 9)?.membership.hasUnseenPins,
        isFalse,
      );
    });

    testWidgets('pinned previews render emoji in the bar and complete list', (
      tester,
    ) async {
      installTestMediaPipeline(
        client: MockClient((_) async => http.Response('', 404)),
      );
      final first = _message(2).withPinned(true);
      final second = _message(3).withPinned(true);
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 3)],
        },
        emojisBySite: {
          firstSite: const [
            SiteEmoji(name: 'megaphone', url: '/emoji/megaphone.png'),
            SiteEmoji(name: 'tada', url: '/emoji/tada.png'),
          ],
        },
        chatPinsByChannel: {
          9: (
            pins: [
              ChatPin(
                id: 91,
                messageId: 2,
                message: first,
                pinnedBy: const ChatMessageAuthor(id: 4, username: 'sam'),
                excerpt: ':megaphone: First important answer',
              ),
              ChatPin(
                id: 92,
                messageId: 3,
                message: second,
                pinnedBy: const ChatMessageAuthor(id: 7, username: 'reader'),
                excerpt: ':tada: Newest important answer',
              ),
            ],
            membership: const ChatMembership(following: true),
          ),
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: const DiscourseUser(id: 7, username: 'reader'),
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 3, pinnedMessagesCount: 2),
      );

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<SiteEmojiImage>(
              find.descendant(
                of: find.byKey(const ValueKey('chat-pinned-message-bar')),
                matching: find.byType(SiteEmojiImage),
              ),
            )
            .name,
        'tada',
      );

      await tester.tap(find.byTooltip('Pinned messages'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<SiteEmojiImage>(
              find.descendant(
                of: find.byKey(const ValueKey('chat-pin-91')),
                matching: find.byType(SiteEmojiImage),
              ),
            )
            .name,
        'megaphone',
      );
      expect(
        tester
            .widget<SiteEmojiImage>(
              find.descendant(
                of: find.byKey(const ValueKey('chat-pin-92')),
                matching: find.byType(SiteEmojiImage),
              ),
            )
            .name,
        'tada',
      );
    });

    testWidgets('the ordinary last-read anchor is never highlighted', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(40, 5)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 42));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(api.targetMessageIds, [null]);
      expect(
        find.byKey(const ValueKey('chat-message-highlight')),
        findsNothing,
      );
    });

    testWidgets('a replayed send cannot credit a read before the first page', (
      tester,
    ) async {
      final gate = Completer<void>();
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 3)],
        },
        gatedOpen: (siteUrl: firstSite, number: 1, gate: gate),
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump();

      // The root subscription resumes from the channel-list cursor, so the
      // bus replays sends newer than the list while the page is in flight.
      final tracker = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == firstSite,
      );
      expect(tracker.pluginChannelCallbacks['/chat/9'], isNotEmpty);
      tracker.deliverPluginMessage('/chat/9', {
        'type': 'sent',
        'chat_message': {
          'id': 3,
          'chat_channel_id': 9,
          'cooked': '<p>Message 3</p>',
          'created_at': '2026-01-01T00:03:00.000Z',
          'user': {'id': 2, 'username': 'sam'},
        },
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.byType(ChatMessageTile), findsNothing);
      expect(api.chatReadsMarked, isEmpty);

      gate.complete();
      await tester.pumpAndSettle();

      expect(_mountedReader(tester).stream.lastReadOnOpen, 1);
      await tester.pump(const Duration(milliseconds: 600));
    });

    testWidgets('a paused dwell resumes without crediting hidden time', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      addTearDown(() => _resumeLifecycle(tester));
      controller.chatRecords.put(firstSite, _channel(lastRead: 0));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.chatReadsMarked, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 2));
      expect(api.chatReadsMarked, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.chatReadsMarked, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(api.chatReadsMarked, [(channelId: 9, messageId: 1)]);
    });

    testWidgets('a visible-edge recheck while inactive credits after resume', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      addTearDown(() => _resumeLifecycle(tester));
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(api.chatReadsMarked, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 0, tracking: const ChatTracking(unreadCount: 1)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(api.chatReadsMarked, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 499));
      expect(api.chatReadsMarked, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();

      // ignore: avoid_print
      print(
        'PERF_PROOF read-dwell-owner '
        'chat_credited_after_resume=${api.chatReadsMarked.length}',
      );
      expect(api.chatReadsMarked, [(channelId: 9, messageId: 1)]);
    });

    testWidgets('a visible-edge recheck in a hidden pane credits on return', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(api.chatReadsMarked, isEmpty);

      await tester.pumpWidget(
        _TestView(controller: controller, tickerEnabled: false),
      );
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 0, tracking: const ChatTracking(unreadCount: 1)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(api.chatReadsMarked, isEmpty);

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump(const Duration(milliseconds: 499));
      expect(api.chatReadsMarked, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(api.chatReadsMarked, [(channelId: 9, messageId: 1)]);
    });

    testWidgets(
      'a ticker-disabled dwell resumes without crediting hidden time',
      (tester) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 1)],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 0));

        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(api.chatReadsMarked, isEmpty);

        await tester.pumpWidget(
          _TestView(controller: controller, tickerEnabled: false),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(api.chatReadsMarked, isEmpty);

        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pump(const Duration(milliseconds: 200));
        expect(api.chatReadsMarked, isEmpty);
        await tester.pump(const Duration(milliseconds: 600));
        expect(api.chatReadsMarked, [(channelId: 9, messageId: 1)]);
      },
    );

    testWidgets(
      'opening the Settings modal synchronously pauses a pending dwell',
      (tester) async {
        final api = _ChatApi(
          openPages: {
            firstSite: [_messagesPage(1, 1)],
          },
        );
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 0));

        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(api.chatReadsMarked, isEmpty);

        expect(controller.openAppSettingsModal(), isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(api.chatReadsMarked, isEmpty);

        controller.closeAppSettingsModal();
        await tester.pump(const Duration(milliseconds: 200));
        expect(api.chatReadsMarked, isEmpty);
        await tester.pump(const Duration(milliseconds: 600));
        expect(api.chatReadsMarked, [(channelId: 9, messageId: 1)]);
      },
    );

    testWidgets('the Settings modal releases and restores the channel view', (
      tester,
    ) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 1));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pump();
      await tester.pump();
      final tracker = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == firstSite,
      );
      expect(tracker.pluginChannelCallbacks['/chat/9'], isNotEmpty);

      expect(controller.openAppSettingsModal(), isTrue);
      expect(tracker.pluginChannelCallbacks['/chat/9'], isEmpty);

      controller.closeAppSettingsModal();
      await tester.pump();
      expect(tracker.pluginChannelCallbacks['/chat/9'], isNotEmpty);
    });

    for (final threadingEnabled in [true, false]) {
      for (final existing in [true, false]) {
        testWidgets(
          'hover Reply routes with threading=$threadingEnabled and existing thread=$existing',
          (tester) async {
            final message = _message(
              7,
              thread: existing
                  ? const ChatThreadPreview(threadId: 3, replyCount: 1)
                  : null,
            );
            final api = _ChatApi(
              user: const DiscourseUser(id: 1, username: 'reader'),
              openPages: {
                firstSite: [
                  (
                    messages: [message],
                    canLoadMorePast: false,
                    canLoadMoreFuture: false,
                    targetMessageId: null,
                  ),
                ],
              },
              createdChatThreadsByKey: {
                FakeDiscourseApi.createdChatThreadKey(9, 7): const ChatThread(
                  id: 3,
                  channelId: 9,
                  status: 'open',
                  replyCount: 0,
                  membership: ChatThreadMembership(threadId: 3),
                ),
              },
            );
            final controller = await _controller(
              api,
              sites: const [firstSite],
              user: const DiscourseUser(id: 1, username: 'reader'),
            );
            addTearDown(controller.dispose);
            controller.chatRecords.put(
              firstSite,
              _channel(lastRead: 0).withThreadingEnabled(threadingEnabled),
            );
            await tester.pumpWidget(_TestView(controller: controller));
            await tester.pumpAndSettle();

            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: Offset.zero);
            addTearDown(mouse.removePointer);
            await mouse.moveTo(tester.getCenter(find.byType(ChatMessageTile)));
            await tester.pump();
            await tester.tap(
              find.byTooltip('More message actions').hitTestable(),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Reply'));
            await tester.pumpAndSettle();

            expect(
              api.chatThreadsCreated,
              threadingEnabled && !existing
                  ? [(channelId: 9, originalMessageId: 7, title: null)]
                  : isEmpty,
            );
            if (threadingEnabled) {
              expect(controller.currentContent?.id, 'chat-c-9-t-3');
              expect(controller.chatNavigation.value?.focusComposer, isTrue);
              expect(find.text('Replying to @sam'), findsNothing);
            } else {
              expect(controller.currentContent?.id, isNot('chat-c-9-t-3'));
              expect(find.text('Replying to @sam'), findsOneWidget);
              expect(
                tester
                    .widget<TextField>(find.byType(TextField))
                    .focusNode!
                    .hasFocus,
                isTrue,
              );
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        );
      }
    }

    testWidgets(
      'read-only channels remove Reply while existing threads remain openable',
      (tester) async {
        const replyAction = CustomSemanticsAction(label: 'Reply');
        Finder replyActionFor(int messageId) => find.descendant(
          of: find.byKey(ChatMessageTile.actionsKey(messageId)),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                (widget.properties.customSemanticsActions?.containsKey(
                      replyAction,
                    ) ??
                    false),
          ),
        );
        final existing = _message(
          2,
          thread: const ChatThreadPreview(
            threadId: 3,
            replyCount: 1,
            lastReplyId: 2,
          ),
        );
        final api = _ChatApi(
          user: const DiscourseUser(id: 1, username: 'reader'),
          openPages: {
            firstSite: [
              (
                messages: [_message(1), existing],
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            ],
          },
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          user: const DiscourseUser(id: 1, username: 'reader'),
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 0));

        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        expect(replyActionFor(1), findsOneWidget);
        expect(replyActionFor(2), findsOneWidget);

        controller.chatRecords.put(
          firstSite,
          const ChatChannel(
            id: 9,
            title: 'Chat',
            kind: ChatChannelKind.category,
            status: ChatChannelStatus.readOnly,
            membership: ChatMembership(following: true),
            threadingEnabled: true,
          ),
        );
        await tester.pump();

        expect(replyActionFor(1), findsNothing);
        expect(replyActionFor(2), findsNothing);

        controller.chatRecords.put(firstSite, _channel(lastRead: 0));
        await tester.pump();
        expect(replyActionFor(1), findsOneWidget);
        expect(replyActionFor(2), findsOneWidget);

        final threadPreview = find.byKey(ChatMessageTile.threadPreviewKey(3));
        expect(
          tester.widget<DBubbleContent>(threadPreview).action,
          DBubbleContentAction.link,
        );
        await tester.tap(threadPreview);
        await tester.pumpAndSettle();

        expect(controller.currentContent?.id, 'chat-c-9-t-3');
      },
    );
  });

  group('live updates and mounted presentation', () {
    testWidgets(
      'a live thread reply count leaves the header and window alone',
      (tester) async {
        final controller = await _controller(
          _ChatApi(
            openPages: {
              firstSite: [_messagesPage(1, 2)],
            },
          ),
          sites: const [firstSite],
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 2));
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        final header = find.byKey(const ValueKey('chat-channel-header'));
        final headerSize = tester.getSize(header);
        final tracker = FakeSiteTracker.built.singleWhere(
          (tracker) => tracker.siteUrl == firstSite,
        );
        void update(int replies) => tracker.deliverPluginMessage('/chat/9', {
          'type': 'update_thread_original_message',
          'original_message_id': 1,
          'thread_id': 3,
          'preview': {'reply_count': replies},
        });
        update(1);
        await tester.pump();
        final revision = controller.chat.stream(firstSite, 9).revision;
        update(2);
        await tester.pump();
        expect(controller.chat.message(firstSite, 1)?.thread?.replyCount, 2);
        expect(controller.chat.stream(firstSite, 9).revision, revision);
        expect(tester.getSize(header), headerSize);
      },
    );

    testWidgets(
      'a large-text channel keeps a single-line header and a reachable transcript',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 560));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        tester.platformDispatcher.textScaleFactorTestValue = 3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = await _controller(
          _ChatApi(
            openPages: {
              firstSite: [_messagesPage(1, 2)],
            },
          ),
          sites: const [firstSite],
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 2));
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final header = find.byKey(const ValueKey('chat-channel-header'));
        final metadata = find.byKey(
          const ValueKey('chat-channel-header-metadata'),
        );
        expect(metadata, findsNothing);
        expect(
          find.byKey(const ValueKey('content-header-separator')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('content-header-title-action')),
          findsOneWidget,
        );
        expect(tester.getSize(header).height, lessThan(100));
        expect(
          tester.getSize(find.byType(ChatMessageStream)).height,
          greaterThan(0),
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final deletedCount in [1, 2]) {
      testWidgets(
        'reading a DM ending in $deletedCount deleted messages clears its unread badge',
        (tester) async {
          const reader = DiscourseUser(id: 7, username: 'reader', staff: true);
          final newestId = deletedCount + 1;
          final api = _ChatApi(
            user: reader,
            chatChannelsBySite: {
              firstSite: ChatChannels(
                direct: [
                  ChatChannel(
                    id: 9,
                    title: 'Chat',
                    kind: ChatChannelKind.directMessage,
                    membership: const ChatMembership(
                      following: true,
                      lastReadMessageId: 1,
                    ),
                    tracking: const ChatTracking(unreadCount: 1),
                    lastMessageId: newestId,
                  ),
                ],
              ),
            },
            openPages: {
              firstSite: [
                (
                  messages: [
                    _message(1),
                    for (var id = 2; id <= newestId; id++)
                      _message(id, deletedAt: DateTime.utc(2026, 9, 22)),
                  ],
                  canLoadMorePast: false,
                  canLoadMoreFuture: false,
                  targetMessageId: null,
                ),
              ],
            },
          );
          final controller = await _controller(
            api,
            sites: const [firstSite],
            user: reader,
          );
          addTearDown(controller.dispose);
          await controller.chat.loadChannels(firstSite);
          await controller.chat.openChannel(firstSite, 9);
          await tester.pumpWidget(
            _TestView(controller: controller, tickerEnabled: false),
          );
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 600));

          expect(api.chatReadsMarked, isEmpty);
          expect(
            controller.chat.channel(firstSite, 9)?.badge.isVisible,
            isTrue,
          );

          await tester.pumpWidget(_TestView(controller: controller));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();

          expect(api.chatReadsMarked, [(channelId: 9, messageId: newestId)]);
          final channel = controller.chat.channel(firstSite, 9)!;
          expect(channel.membership.lastReadMessageId, newestId);
          expect(channel.tracking, ChatTracking.none);
          expect(channel.badge.isVisible, isFalse);
          expect(
            find.text(
              deletedCount == 1
                  ? 'A message was deleted. [view]'
                  : '2 messages were deleted. [view all]',
            ),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('a visible live message clears its sidebar unread state', (
      tester,
    ) async {
      const reader = DiscourseUser(id: 7, username: 'reader');
      final api = _ChatApi(
        user: reader,
        chatChannelsBySite: {
          firstSite: ChatChannels(
            public: [
              ChatChannel(
                id: 9,
                title: 'Chat',
                kind: ChatChannelKind.category,
                membership: const ChatMembership(
                  following: true,
                  lastReadMessageId: 1,
                ),
                lastMessageId: 1,
                lastMessageAt: DateTime.utc(2026, 1, 1, 0, 1),
              ),
            ],
          ),
        },
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: reader,
      );
      addTearDown(controller.dispose);
      await controller.chat.loadChannels(firstSite);
      await controller.chat.openChannel(firstSite, 9);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      final tracker = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == firstSite,
      );
      tracker.deliverPluginMessage('/chat/9/new-messages', {
        'type': 'channel',
        'channel_id': 9,
        'message': {
          'id': 2,
          'chat_channel_id': 9,
          'message': 'hello',
          'cooked': '<p>hello</p>',
          'created_at': '2026-01-01T00:02:00.000Z',
          'user': {'id': 2, 'username': 'sam'},
        },
      });
      await tester.pump();

      expect(controller.chat.channel(firstSite, 9)?.badge.dot, isTrue);

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(api.chatReadsMarked, [(channelId: 9, messageId: 2)]);
      expect(
        controller.chat.channel(firstSite, 9)?.tracking,
        ChatTracking.none,
      );
      expect(controller.chat.channel(firstSite, 9)?.badge.isVisible, isFalse);

      // Tracking and the channel stream are independent MessageBus channels.
      // A delayed aggregate can arrive after the pane has already credited
      // the same visible edge.
      tracker.deliverPluginMessage('/chat/user-tracking-state/7', {
        'channel_id': 9,
        'last_read_message_id': 2,
        'unread_count': 1,
        'mention_count': 0,
        'watched_threads_unread_count': 0,
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(api.chatReadsMarked, [(channelId: 9, messageId: 2)]);
      expect(controller.chat.channel(firstSite, 9)?.badge.isVisible, isFalse);
    });

    testWidgets(
      'scrolling hides message actions until the pointer moves again',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final api = _ChatApi(openPages: const {});
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          final messages = [for (var id = 1; id <= 40; id++) _message(id)];
          controller.chatRecords
            ..put(firstSite, _channel(lastRead: 40))
            ..putAll(firstSite, messages);

          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
              messages: messages,
              stream: ChatStreamState(
                messageIds: [for (final message in messages) message.id],
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          final hoveredMessage = find
              .byType(ChatMessageTile)
              .hitTestable()
              .first;
          final pointerPosition = tester.getCenter(hoveredMessage);
          await mouse.moveTo(pointerPosition);
          await tester.pump();
          expect(find.bySemanticsLabel('More message actions'), findsOneWidget);

          // Full-width message text is selectable; drag the transcript gutter.
          final scroll = await tester.startGesture(
            Offset(tester.getRect(hoveredMessage).left + 2, pointerPosition.dy),
          );
          await scroll.moveBy(const Offset(0, 200));
          await tester.pump();
          expect(find.bySemanticsLabel('More message actions'), findsNothing);
          await mouse.moveBy(const Offset(0, 1));
          await tester.pump();
          expect(find.bySemanticsLabel('More message actions'), findsNothing);

          await scroll.up();
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('More message actions'), findsNothing);

          await mouse.moveTo(
            tester.getCenter(find.byType(ChatMessageTile).hitTestable().last),
          );
          await tester.pump();
          expect(find.bySemanticsLabel('More message actions'), findsOneWidget);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets('a failed thread creation is explained', (tester) async {
      final api = _ChatApi(
        openPages: {
          firstSite: [_messagesPage(1, 1)],
        },
      );
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 0));

      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(ChatMessageTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reply'));
      await tester.pumpAndSettle();

      expect(api.chatThreadsCreated.single.originalMessageId, 1);
      expect(
        find.text('Could not start this thread. Try again.'),
        findsOneWidget,
      );
    });

    testWidgets('jump to latest visibly renders its pending message count', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final message = _message(1);
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 0))
        ..put(firstSite, message);

      await tester.pumpWidget(
        _TestStreamView(
          controller: controller,
          messages: [message],
          stream: const ChatStreamState(
            messageIds: [1],
            canLoadMoreFuture: true,
            pendingNewMessages: 3,
            fetchedOnce: true,
            fetches: 1,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('chat-jump-pending-count')),
        findsOneWidget,
      );
      expect(find.text('3'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Jump to latest messages, 3 new'),
        findsOneWidget,
      );
    });

    testWidgets('a live delete collapses the message in a mounted pane', (
      tester,
    ) async {
      const author = DiscourseUser(id: 2, username: 'sam');
      final api = _ChatApi(
        user: author,
        openPages: {
          firstSite: [_messagesPage(1, 3)],
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: author,
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(firstSite, _channel(lastRead: 3));

      await controller.chat.openChannel(firstSite, 9);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Message 2', findRichText: true),
        findsOneWidget,
      );

      final tracker = FakeSiteTracker.built.singleWhere(
        (tracker) => tracker.siteUrl == firstSite,
      );
      tracker.deliverPluginMessage('/chat/9', {
        'type': 'delete',
        'deleted_id': 2,
        'deleted_at': '2026-05-05T11:00:00.000Z',
      });
      await tester.pump();

      expect(
        find.textContaining('Message 2', findRichText: true),
        findsNothing,
      );
      final deleted = find.text('A message was deleted. [view]');
      expect(deleted, findsOneWidget);

      await tester.tap(deleted);
      await tester.pumpAndSettle();

      expect(deleted, findsNothing);
      expect(
        find.textContaining('Message 2', findRichText: true),
        findsOneWidget,
      );
    });

    for (final target in const <ChatStreamTarget>[
      ChatChannelTarget(9),
      ChatThreadTarget(channelId: 9, threadId: 3),
    ]) {
      testWidgets(
        'a deleted run follows core in a ${target.isThread ? 'thread' : 'channel'}',
        (tester) async {
          final api = _ChatApi(openPages: const {});
          final controller = await _controller(api, sites: const [firstSite]);
          addTearDown(controller.dispose);
          final messages = [
            _message(1, deletedAt: DateTime.utc(2026, 8, 25)),
            _message(2, deletedAt: DateTime.utc(2026, 8, 25)),
          ];
          controller.chatRecords
            ..put(firstSite, _channel(lastRead: 0))
            ..put(
              firstSite,
              const ChatThread(
                id: 3,
                channelId: 9,
                status: 'open',
                replyCount: 2,
                membership: ChatThreadMembership(
                  threadId: 3,
                  lastReadMessageId: 0,
                ),
              ),
            )
            ..putAll(firstSite, messages);

          await tester.pumpWidget(
            _TestStreamView(
              controller: controller,
              messages: messages,
              target: target,
              stream: const ChatStreamState(
                messageIds: [1, 2],
                lastReadOnOpen: 0,
                fetchedOnce: true,
                fetches: 1,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final deleted = find.text('2 messages were deleted. [view all]');
          expect(deleted, findsOneWidget);
          final background = tester.widget<ColoredBox>(
            find.ancestor(of: deleted, matching: find.byType(ColoredBox)).first,
          );
          expect(background.color, AppTheme.light.colorScheme.errorContainer);
          final button = tester.widget<DButton>(
            find.ancestor(of: deleted, matching: find.byType(DButton)),
          );
          expect(button.variant, DButtonVariant.ghost);

          await tester.pump(const Duration(milliseconds: 600));
          expect(
            target.isThread
                ? controller.chat
                      .thread(firstSite, 3)
                      ?.membership
                      ?.lastReadMessageId
                : controller.chat
                      .channel(firstSite, 9)
                      ?.membership
                      .lastReadMessageId,
            2,
          );

          await tester.tap(deleted);
          await tester.pumpAndSettle();

          expect(deleted, findsNothing);
          expect(find.byType(ChatMessageTile), findsNWidgets(2));
          expect(
            find.textContaining('Message 1', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.textContaining('Message 2', findRichText: true),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('a deleted run restores the exact message it retained', (
      tester,
    ) async {
      const reader = DiscourseUser(id: 7, username: 'reader');
      final deleted = _message(
        2,
        authorId: 7,
        deletedAt: DateTime.utc(2026, 8, 25),
        deletedById: 7,
      );
      final api = _ChatApi(
        user: reader,
        openPages: {
          firstSite: [
            (
              messages: [deleted],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          ],
        },
      );
      final controller = await _controller(
        api,
        sites: const [firstSite],
        user: reader,
      );
      addTearDown(controller.dispose);
      controller.chatRecords.put(
        firstSite,
        _channel(lastRead: 2, canDeleteSelf: true),
      );

      await controller.chat.openChannel(firstSite, 9);
      await tester.pumpWidget(_TestView(controller: controller));
      await tester.pumpAndSettle();

      final deletedLabel = find.text('A message was deleted. [view]');
      expect(deletedLabel, findsOneWidget);
      expect(find.text('Restore deleted message'), findsNothing);

      await tester.tap(deletedLabel);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Message 2', findRichText: true),
        findsOneWidget,
      );

      await tester.longPress(find.byType(ChatMessageTile));
      await tester.pumpAndSettle();
      expect(find.text('Restore deleted message'), findsOneWidget);
      await tester.tap(find.text('Restore deleted message'));
      await tester.pumpAndSettle();

      expect(api.chatMessagesRestored, [(channelId: 9, messageId: 2)]);
      expect(deletedLabel, findsNothing);
      expect(
        find.textContaining('Message 2', findRichText: true),
        findsOneWidget,
      );
    });

    // Every third row is taller, so what an arrival pushes the reader by is
    // not one uniform row height.
    final present = [
      for (var id = 1; id <= 40; id++)
        _message(
          id,
          cooked: id % 3 == 0 ? '<p>Message $id</p><p>More</p>' : null,
        ),
    ];
    // Taller than any row it joins, so no correction can assume its extent.
    final arrival = _message(41, cooked: '<p>One</p><p>Two</p><p>Three</p>');

    // Opens messages 1 to 40 on a window at the present: one fetch
    // generation and no future to load, so a newer ID can only be a live
    // arrival. Returns what delivers [arrival] to it.
    Future<Future<void> Function()> openPresentWindow(
      WidgetTester tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 40))
        ..putAll(firstSite, present);
      Widget view(List<ChatMessage> messages) => _TestStreamView(
        controller: controller,
        messages: messages,
        stream: ChatStreamState(
          messageIds: [for (final message in messages) message.id],
          fetchedOnce: true,
          fetches: 1,
        ),
      );
      await tester.pumpWidget(view(present));
      await tester.pumpAndSettle();
      return () {
        controller.chatRecords.put(firstSite, arrival);
        return tester.pumpWidget(view([...present, arrival]));
      };
    }

    ScrollPosition chatScroll(WidgetTester tester) =>
        tester.state<ScrollableState>(_verticalChatScroll()).position;

    testWidgets(
      'foreground revalidation holds the reader at each distance and catchup size',
      (tester) async {
        for (final distance in [0.0, 40.0, 320.0]) {
          for (final missed in [0, 1]) {
            var now = DateTime.utc(2026, 11, 1, 12);
            final newer = Completer<ChatMessagePage>();
            final api = _ChatApi(
              openPages: {
                firstSite: [
                  (
                    messages: present,
                    canLoadMorePast: false,
                    canLoadMoreFuture: false,
                    targetMessageId: null,
                  ),
                ],
              },
              gatedNewer: newer,
            );
            final controller = await _controller(
              api,
              sites: const [firstSite],
              clock: () => now,
            );
            addTearDown(controller.dispose);
            controller.chatRecords.put(firstSite, _channel(lastRead: 40));
            await tester.binding.setSurfaceSize(const Size(390, 844));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await tester.pumpWidget(_TestView(controller: controller));
            await tester.pumpAndSettle();
            chatScroll(tester).jumpTo(distance);
            await tester.pumpAndSettle();
            final seen = _visibleMessageTops(tester);
            expect(seen, isNotEmpty);

            void expectHeld() {
              final visible = _visibleMessageTops(tester);
              for (final entry in seen.entries) {
                expect(
                  visible[entry.key],
                  moreOrLessEquals(entry.value),
                  reason:
                      'message ${entry.key} moved after reopening $distance px back with $missed missed',
                );
              }
            }

            controller.setForeground(false);
            now = now.add(ChatController.resumeResyncThreshold);
            controller.setForeground(true);
            await tester.pump();
            expect(api.newerSites, [firstSite]);
            await tester.pump();
            expect(
              find.byKey(const ValueKey('chat-loading-newer-skeleton')),
              findsNothing,
            );
            expectHeld();

            newer.complete(_messagesPage(41, missed));
            await tester.pump();
            await tester.pump();
            for (var frame = 0; frame < 6; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              expectHeld();
            }
            await tester.pumpAndSettle();
            expect(_mountedReader(tester).stream.newestId, 40 + missed);
            expectHeld();
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'repeated immediate foreground catchups keep the reader in place',
      (tester) async {
        var now = DateTime.utc(2026, 11, 1, 12);
        final api = _ChatApi(
          openPages: {
            firstSite: [
              (
                messages: present,
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            ],
          },
          newerPages: [_messagesPage(41, 1), _messagesPage(42, 1)],
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          clock: () => now,
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 40));
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();
        final seen = _visibleMessageTops(tester);

        for (var resync = 1; resync <= 2; resync++) {
          controller.setForeground(false);
          now = now.add(ChatController.resumeResyncThreshold);
          controller.setForeground(true);
          await tester.pump();
          await tester.pump();
          await tester.pump();
          await tester.pumpAndSettle();

          expect(api.newerSites, hasLength(resync));
          expect(_mountedReader(tester).stream.newestId, 40 + resync);
          final visible = _visibleMessageTops(tester);
          for (final entry in seen.entries) {
            expect(
              visible[entry.key],
              moreOrLessEquals(entry.value),
              reason: 'message ${entry.key} moved on foreground $resync',
            );
          }
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );

    testWidgets(
      'jump to latest counts only other authors after sending and scrolling up',
      (tester) async {
        const reader = DiscourseUser(id: 7, username: 'reader');
        final api = _ChatApi(
          user: reader,
          chatSentMessageId: 41,
          openPages: {
            firstSite: [_messagesPage(1, 40)],
          },
        );
        final controller = await _controller(
          api,
          sites: const [firstSite],
          user: reader,
        );
        addTearDown(controller.dispose);
        controller.chatRecords.put(firstSite, _channel(lastRead: 40));
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_TestView(controller: controller));
        await tester.pumpAndSettle();

        final send = controller.chat.sendMessage(
          firstSite,
          9,
          OutgoingChatMessage.text('Mine'),
        )!;
        await tester.pumpAndSettle();
        expect(_mountedReader(tester).stream.localMessageIds, [send.localId]);
        chatScroll(tester).jumpTo(500);
        await tester.pumpAndSettle();

        final tracker = FakeSiteTracker.built.single;
        void arrive(int id, int authorId, {String? stagedId}) =>
            tracker.deliverPluginMessage('/chat/9', {
              'type': 'sent',
              'staged_id': ?stagedId,
              'chat_message': {
                'id': id,
                'chat_channel_id': 9,
                'cooked': authorId == reader.id ? '<p>Mine</p>' : '<p>Hi</p>',
                'created_at': '2026-01-01T00:$id:00.000Z',
                'user': {'id': authorId, 'username': 'user$authorId'},
              },
            });

        arrive(41, reader.id!, stagedId: send.stagedId);
        await tester.pumpAndSettle();
        expect(_mountedReader(tester).stream.newestId, 41);
        expect(_mountedReader(tester).stream.localMessageIds, isEmpty);
        expect(
          find.byKey(const ValueKey('chat-jump-pending-count')),
          findsNothing,
        );
        expect(
          find.bySemanticsLabel('Jump to latest messages'),
          findsOneWidget,
        );

        arrive(42, 2);
        arrive(43, reader.id!);
        await tester.pumpAndSettle();
        expect(_mountedReader(tester).stream.newestId, 43);
        expect(
          find.bySemanticsLabel('Jump to latest messages, 1 new'),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'live messages keep a reader anchored at each retained history distance',
      (tester) async {
        for (final distance in [11.0, 120.0, 160.0, 320.0, 800.0]) {
          final deliverArrival = await openPresentWindow(tester);
          chatScroll(tester).jumpTo(distance);
          await tester.pumpAndSettle();
          final seen = _visibleMessageTops(tester);
          final heldHtml = find.byType(CookedHtml).evaluate().toSet();
          expect(heldHtml, isNotEmpty);
          if (distance > 120) expect(seen.keys, isNot(contains(40)));

          await deliverArrival();
          await tester.pumpAndSettle();

          _expectSameTops(_visibleMessageTops(tester)..remove(41), seen);
          expect(heldHtml.every((element) => element.mounted), isTrue);
          final jump = find.bySemanticsLabel('Jump to latest messages, 1 new');
          expect(jump, findsOneWidget);
          await tester.tap(jump);
          await tester.pumpAndSettle();
          expect(_visibleMessageTops(tester), contains(41));
          expect(jump, findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    for (final distance in [0.0, 10.0]) {
      testWidgets(
        'a live message moves the transcript with the live edge for a reader '
        '${distance.round()}px from it',
        (tester) async {
          final deliverArrival = await openPresentWindow(tester);
          final position = chatScroll(tester)..jumpTo(distance);
          await tester.pumpAndSettle();
          final seen = _visibleMessageTops(tester);
          final newestBottom = tester
              .getBottomLeft(find.byKey(const ValueKey('chat-message-40')))
              .dy;

          await deliverArrival();
          await tester.pumpAndSettle();

          expect(position.pixels, distance);
          expect(
            tester
                .getBottomLeft(find.byKey(const ValueKey('chat-message-41')))
                .dy,
            newestBottom,
          );
          final moved = _visibleMessageTops(tester);
          final shifts = {
            for (final id in seen.keys)
              if (moved[id] case final top?) seen[id]! - top,
          };
          expect(shifts, hasLength(1));
          expect(shifts.single, greaterThan(0));
          expect(
            find.bySemanticsLabel(RegExp('^Jump to latest')),
            findsNothing,
          );
        },
      );
    }

    testWidgets('a live message keeps the inactive reader at their message', (
      tester,
    ) async {
      final deliverArrival = await openPresentWindow(tester);
      addTearDown(() => _resumeLifecycle(tester));
      final seen = _visibleMessageTops(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await deliverArrival();
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      _expectSameTops(_visibleMessageTops(tester)..remove(41), seen);
      expect(
        find.bySemanticsLabel('Jump to latest messages, 1 new'),
        findsOneWidget,
      );
    });

    testWidgets(
      'a live message during a drag into history leaves the drag live',
      (tester) async {
        final deliverArrival = await openPresentWindow(tester);
        final position = chatScroll(tester)..jumpTo(320);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getCenter(_verticalChatScroll()),
        );
        // Past the touch slop, then a real movement.
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump();
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump();
        expect(position.isScrollingNotifier.value, isTrue);

        await deliverArrival();
        await tester.pump();
        final dragged = position.pixels;
        await gesture.moveBy(const Offset(0, 25));
        await tester.pump();

        expect(position.pixels, dragged + 25);
        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'a scroll in the frame a live message arrives keeps its place',
      (tester) async {
        final deliverArrival = await openPresentWindow(tester);
        final position = chatScroll(tester)..jumpTo(320);
        await tester.pumpAndSettle();

        // Stands in for a landing already scheduled when the message arrives:
        // it runs after the arrival's layout, before the hold would apply.
        tester.binding.addPostFrameCallback((_) => position.jumpTo(500));
        await deliverArrival();
        await tester.pumpAndSettle();

        expect(position.pixels, 500);
      },
    );

    testWidgets('a bounded live append still counts its new trailing row', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final heldMessages = [for (var id = 1; id <= 120; id++) _message(id)];
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 120))
        ..putAll(firstSite, heldMessages);

      await tester.pumpWidget(
        _TestStreamView(
          controller: controller,
          messages: heldMessages,
          stream: ChatStreamState(
            messageIds: [for (final message in heldMessages) message.id],
            fetchedOnce: true,
            fetches: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final position = tester
          .state<ScrollableState>(_verticalChatScroll())
          .position;
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      final seen = _visibleMessageTops(tester);
      final live = _message(121);
      controller.chatRecords.put(firstSite, live);

      await tester.pumpWidget(
        _TestStreamView(
          controller: controller,
          messages: [...heldMessages.skip(1), live],
          stream: ChatStreamState(
            messageIds: [for (var id = 2; id <= 121; id++) id],
            fetchedOnce: true,
            fetches: 1,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      _expectSameTops(_visibleMessageTops(tester), seen);
      expect(
        find.bySemanticsLabel('Jump to latest messages, 1 new'),
        findsOneWidget,
      );
    });

    testWidgets(
      'a completely replaced bounded window counts retained arrivals',
      (tester) async {
        final api = _ChatApi(openPages: const {});
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        final heldMessages = [for (var id = 1; id <= 40; id++) _message(id)];
        controller.chatRecords
          ..put(firstSite, _channel(lastRead: 40))
          ..putAll(firstSite, heldMessages);

        await tester.pumpWidget(
          _TestStreamView(
            controller: controller,
            messages: heldMessages,
            stream: ChatStreamState(
              messageIds: [for (final message in heldMessages) message.id],
              fetchedOnce: true,
              fetches: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        tester
            .state<ScrollableState>(_verticalChatScroll())
            .position
            .jumpTo(600);
        await tester.pump();
        final currentMessages = [
          for (var id = 41; id <= 80; id++) _message(id),
        ];
        controller.chatRecords.putAll(firstSite, currentMessages);

        await tester.pumpWidget(
          _TestStreamView(
            controller: controller,
            messages: currentMessages,
            stream: ChatStreamState(
              messageIds: [for (final message in currentMessages) message.id],
              fetchedOnce: true,
              fetches: 1,
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.bySemanticsLabel('Jump to latest messages, 40 new'),
          findsOneWidget,
        );
      },
    );

    testWidgets('the day crossing the top of chat stays pinned', (
      tester,
    ) async {
      final api = _ChatApi(openPages: const {});
      final controller = await _controller(api, sites: const [firstSite]);
      addTearDown(controller.dispose);
      final firstDay = DateTime(2020, 1, 2);
      final secondDay = DateTime(2020, 1, 3);
      final messages = [
        for (var id = 1; id <= 48; id++)
          _message(
            id,
            createdAt: DateTime.utc(
              2020,
              1,
              id <= 24 ? 2 : 3,
              0,
              id <= 24 ? id : id - 24,
            ),
          ),
      ];
      controller.chatRecords
        ..put(firstSite, _channel(lastRead: 48))
        ..putAll(firstSite, messages);

      final theme = AppTheme.dark;
      await tester.pumpWidget(
        _TestStreamView(
          controller: controller,
          messages: messages,
          stream: ChatStreamState(
            messageIds: [for (final message in messages) message.id],
            fetchedOnce: true,
            fetches: 1,
          ),
          theme: theme,
        ),
      );
      await tester.pumpAndSettle();

      final floatingSecond = find.byKey(
        ValueKey(('chat-floating-day', secondDay)),
      );
      expect(floatingSecond, findsOneWidget);
      expect(tester.getSize(floatingSecond).height, StreamDaySeparator.height);
      final floatingDecoration = buttonSurface(tester, of: floatingSecond);
      expect(
        floatingDecoration.color,
        DTokens.of(tester.element(floatingSecond)).raisedBackground,
      );
      expect(
        floatingDecoration.borderColor,
        Color.lerp(theme.shell.content, theme.colorScheme.onSurface, .12),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(floatingSecond));
      await tester.pump();

      final hoveredDecoration = buttonSurface(tester, of: floatingSecond);
      expect(hoveredDecoration.color, theme.shell.hover);

      await mouse.moveTo(Offset.zero);
      await tester.pump();

      final list = tester.widget<DMessageScrollerViewport>(
        find.byType(DMessageScrollerViewport),
      );
      list.listController!.jumpToItem(
        index: 35,
        scrollController: list.scrollController!,
        alignment: 0.5,
      );
      await tester.pumpAndSettle();

      expect(floatingSecond, findsNothing);
      expect(
        find.byKey(ValueKey(('chat-floating-day', firstDay))),
        findsOneWidget,
      );
    });

    testWidgets(
      'chat renders the elapsed time before a message after a long gap',
      (tester) async {
        final api = _ChatApi(openPages: const {});
        final controller = await _controller(api, sites: const [firstSite]);
        addTearDown(controller.dispose);
        final messages = [
          _message(1, createdAt: DateTime.utc(2026, 1, 1)),
          _message(2, createdAt: DateTime.utc(2026, 1, 9)),
        ];
        controller.chatRecords
          ..put(firstSite, _channel(lastRead: 2))
          ..putAll(firstSite, messages);

        await tester.pumpWidget(
          _TestStreamView(
            controller: controller,
            messages: messages,
            stream: const ChatStreamState(
              messageIds: [1, 2],
              fetchedOnce: true,
              fetches: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey(('chat-time-gap', 2))),
          findsOneWidget,
        );
        expect(find.text('8 days later'), findsOneWidget);
      },
    );
  });
}

void _resumeLifecycle(WidgetTester tester) {
  var state = tester.binding.lifecycleState;
  if (state == AppLifecycleState.paused) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    state = AppLifecycleState.hidden;
  }
  if (state == AppLifecycleState.hidden) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    state = AppLifecycleState.inactive;
  }
  if (state == AppLifecycleState.inactive) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

Finder _verticalChatScroll() => find.byWidgetPredicate(
  (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.up,
);

/// The on-screen top of each message row the reader can see, by message ID.
Map<int, double> _visibleMessageTops(WidgetTester tester) {
  final viewport = tester.getRect(_verticalChatScroll());
  return {
    for (final tile in tester.widgetList<ChatMessageTile>(
      find.byType(ChatMessageTile),
    ))
      if (tester.getRect(find.byWidget(tile)).overlaps(viewport))
        tile.messageId: tester.getTopLeft(find.byWidget(tile)).dy,
  };
}

void _expectSameTops(Map<int, double> actual, Map<int, double> expected) {
  expect(actual.keys.toSet(), expected.keys.toSet());
  for (final MapEntry(key: id, value: top) in expected.entries) {
    expect(actual[id], moreOrLessEquals(top), reason: 'message $id moved');
  }
}

Future<void> _startSelectingNewestMessage(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  await mouse.moveTo(
    tester.getCenter(find.byKey(const ValueKey('chat-message-2'))),
  );
  await tester.pump();
  final more = find.byKey(const ValueKey('chat-message-more-actions-2'));
  if (more.evaluate().isEmpty) {
    await tester.longPress(find.byKey(const ValueKey('chat-message-2')));
  } else {
    await tester.tap(more);
  }
  await tester.pumpAndSettle();
  await tester.tap(find.text('Select'));
  await tester.pumpAndSettle();
  await mouse.removePointer();
}

Future<ShellController> _controller(
  _ChatApi api, {
  List<String> sites = const ['https://one.example', 'https://two.example'],
  _MessageReads? messageReads,
  DiscourseUser? user,
  DateTime Function()? clock,
}) async {
  final account = user ?? const DiscourseUser(id: 7, username: 'joffreyj');
  final authenticator = _SynchronousAuthenticator();
  for (final siteUrl in sites) {
    authenticator.keys[siteUrl] = 'key';
  }
  final plugins = clock != null
      ? PluginInstaller.install(
          PluginManifest([
            for (final module in bundledWidgetTestManifest.modules)
              if (module is ChatModule)
                ChatModule(apiFactory: (_) => api, clock: clock)
              else
                module,
          ]),
        )
      : messageReads == null
      ? installedPlugins
      : installBundledPluginsWithChatStore(
          (policy) => _CountingStore(policy, messageReads),
        );
  if (messageReads != null || clock != null) addTearDown(plugins.close);
  final controller = ShellController(
    plugins: plugins,
    instanceStore: FakeInstanceStore([
      for (final siteUrl in sites)
        DiscourseInstance(
          url: siteUrl,
          title: Uri.parse(siteUrl).host,
          apiVersion: 4,
          user: account,
        ),
    ]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
  );
  await controller.load();
  return controller;
}

final class _TestView extends StatelessWidget {
  const _TestView({
    required this.controller,
    this.onScroll,
    this.theme,
    this.tickerEnabled = true,
  });

  final ShellController controller;
  final ThemeData? theme;
  final NotificationListenerCallback<ScrollNotification>? onScroll;
  final bool tickerEnabled;

  @override
  Widget build(BuildContext context) => ShellScope(
    controller: controller,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => DToaster(child: child!),
        home: Scaffold(
          body: TickerMode(
            enabled: tickerEnabled,
            child: NotificationListener<ScrollNotification>(
              onNotification: onScroll ?? (_) => false,
              child: const ChatChannelView(channelId: 9),
            ),
          ),
        ),
      ),
    ),
  );
}

final class _TestStreamView extends StatelessWidget {
  const _TestStreamView({
    required this.controller,
    required this.messages,
    required this.stream,
    this.target = const ChatChannelTarget(9),
    this.theme,
    this.lastReadMessageId,
  });

  final ShellController controller;
  final List<ChatMessage> messages;
  final ChatStreamState stream;
  final ChatStreamTarget target;
  final ThemeData? theme;
  final int? lastReadMessageId;

  @override
  Widget build(BuildContext context) => ShellScope(
    controller: controller,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => DToaster(child: child!),
        home: Scaffold(
          body: ChatMessageStream(
            siteUrl: 'https://one.example',
            target: target,
            items: buildChatStream(
              messages,
              time: controller.chat.timeFor('https://one.example'),
              lastReadMessageId: lastReadMessageId,
            ),
            stream: stream,
          ),
        ),
      ),
    ),
  );
}

final class _SynchronousAuthenticator extends FakeAuthenticator {
  @override
  Future<String?> apiKeyFor(String siteUrl) => SynchronousFuture(keys[siteUrl]);

  @override
  Future<String> clientId() => SynchronousFuture('test-client');
}

typedef _OpenGate = ({String siteUrl, int number, Completer<void> gate});
typedef _FailedOpen = ({String siteUrl, int number});

final class _ChatApi extends FakeDiscourseApi {
  _ChatApi({
    super.user,
    super.chatSentMessageId,
    super.emojisBySite,
    super.chatChannelsBySite,
    super.chatPinsByChannel,
    super.chatQuoteMarkdown,
    super.chatMoveFirstMessageId,
    super.createdChatThreadsByKey,
    required this.openPages,
    this.failNewer = false,
    this.failOlder = false,
    this.olderCanLoadMorePast = false,
    this.gatedOpen,
    this.failedOpen,
    this.gatedOlder,
    this.gatedNewer,
    this.newerPages = const [],
  });

  final Map<String, List<ChatMessagePage>> openPages;
  final bool failNewer;
  final bool failOlder;
  final bool olderCanLoadMorePast;
  final _OpenGate? gatedOpen;
  final _FailedOpen? failedOpen;
  final Completer<ChatMessagePage>? gatedOlder;
  final Completer<ChatMessagePage>? gatedNewer;
  final List<ChatMessagePage> newerPages;
  final Map<String, int> _openCounts = {};
  final List<String> olderSites = [];
  final List<String> newerSites = [];
  final List<int?> targetMessageIds = [];

  @override
  Future<ChatMessagePage> chatMessages({
    required String siteUrl,
    required int channelId,
    int? before,
    int? after,
    int? targetMessageId,
    bool fromLastRead = false,
    int pageSize = 50,
    String? apiKey,
    String? clientId,
  }) {
    if (before != null) {
      olderSites.add(siteUrl);
      if (failOlder) throw StateError('older page refused');
      final gate = gatedOlder;
      if (gate != null) return gate.future;
      return SynchronousFuture(
        _messagesPage(before - 1, 1, canLoadMorePast: olderCanLoadMorePast),
      );
    }
    if (after != null) {
      newerSites.add(siteUrl);
      if (failNewer) throw StateError('newer page refused');
      if (gatedNewer case final gate?) return gate.future;
      if (newerPages.isNotEmpty) {
        return SynchronousFuture(
          newerPages[(newerSites.length - 1).clamp(0, newerPages.length - 1)],
        );
      }
      return SynchronousFuture(_messagesPage(after + 1, 1));
    }

    targetMessageIds.add(targetMessageId);

    final count = (_openCounts[siteUrl] ?? 0) + 1;
    _openCounts[siteUrl] = count;
    final failure = failedOpen;
    if (failure != null &&
        failure.siteUrl == siteUrl &&
        failure.number == count) {
      throw StateError('open refused');
    }
    final pages = openPages[siteUrl] ?? const <ChatMessagePage>[];
    if (pages.isEmpty) throw StateError('No open page for $siteUrl');
    final page = pages[(count - 1).clamp(0, pages.length - 1)];
    final gate = gatedOpen;
    if (gate != null && gate.siteUrl == siteUrl && gate.number == count) {
      return gate.gate.future.then((_) => page);
    }
    return SynchronousFuture(page);
  }
}

final class _MessageReads {
  int count = 0;
}

/// Chat's private store, counting the message reads that also reorder its LRU.
final class _CountingStore extends Store {
  _CountingStore(StorePolicy policy, this._reads) : super(policy: policy);

  final _MessageReads _reads;

  @override
  T? read<T extends Storable<T>>(String siteUrl, Object id) {
    if (T == ChatMessage) _reads.count++;
    return super.read<T>(siteUrl, id);
  }
}

ChatChannel _channel({
  required int lastRead,
  ChatChannelKind kind = ChatChannelKind.category,
  bool isGroup = false,
  bool canDeleteSelf = false,
  int pinnedMessagesCount = 0,
  bool hasUnseenPins = false,
  ChatTracking tracking = ChatTracking.none,
}) => ChatChannel(
  id: 9,
  title: 'Chat',
  kind: kind,
  tracking: tracking,
  isGroup: isGroup,
  canDeleteSelf: canDeleteSelf,
  pinnedMessagesCount: pinnedMessagesCount,
  membership: ChatMembership(
    following: true,
    lastReadMessageId: lastRead,
    hasUnseenPins: hasUnseenPins,
  ),
  threadingEnabled: true,
);

ChatMessagePage _messagesPage(
  int first,
  int count, {
  bool canLoadMorePast = false,
  bool canLoadMoreFuture = false,
}) => (
  messages: [for (var id = first; id < first + count; id++) _message(id)],
  canLoadMorePast: canLoadMorePast,
  canLoadMoreFuture: canLoadMoreFuture,
  targetMessageId: null,
);

ChatMessage _message(
  int id, {
  String? cooked,
  ChatThreadPreview? thread,
  DateTime? createdAt,
  int authorId = 2,
  UserFlair? flair,
  DateTime? deletedAt,
  int? deletedById,
  ChatReplyTo? replyTo,
  List<ChatReaction> reactions = const [],
}) => ChatMessage(
  id: id,
  channelId: 9,
  cooked: cooked ?? '<p>Message $id</p>',
  author: ChatMessageAuthor(id: authorId, username: 'sam', flair: flair),
  createdAt: createdAt ?? DateTime.utc(2026, 1, 1).add(Duration(minutes: id)),
  deletedAt: deletedAt,
  deletedById: deletedById,
  replyTo: replyTo,
  threadId: thread?.threadId,
  thread: thread,
  reactions: reactions,
);

ChatConversationReader _mountedReader(WidgetTester tester) =>
    tester.widget<ChatMessageStream>(find.byType(ChatMessageStream)).reader!;
