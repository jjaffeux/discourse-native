import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugins/chat/chat_direct_message_search.dart';
import 'package:discourse_native/src/shell/relative_time.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/theme/discourse_typography.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/native_ui_evidence.dart';
import 'support/start_chatting_fixture.dart';

void main() {
  late StartChattingApi api;
  late ShellController shell;
  final dialog = find.byKey(const ValueKey('chat-new-direct-message-dialog'));
  final sheet = find.byKey(const ValueKey('chat-new-direct-message-sheet'));
  final search = find.byKey(const ValueKey('chat-new-direct-message-search'));
  final startGroup = find.byKey(
    const ValueKey('chat-new-group-direct-message'),
  );
  final createGroup = find.byKey(
    const ValueKey('chat-create-group-direct-message'),
  );
  Finder user(String username) =>
      find.byKey(ValueKey('chat-new-direct-message-user-$username'));
  Finder commandRow(Finder label) =>
      find.ancestor(of: label, matching: find.byType(GestureDetector)).first;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = StartChattingApi();
    shell = await startChattingShell(api, maximumMembers: 3);
  });
  tearDown(() async {
    shell.dispose();
    await shell.pluginTeardown;
  });

  Future<void> pump(
    WidgetTester tester, {
    double scale = 1,
    bool rtl = false,
    bool dark = false,
  }) async {
    await prepareNativeUiEvidence(tester);
    await tester.pumpWidget(
      StartChattingFixture(shell: shell, textScale: scale, rtl: rtl),
    );
    if (dark) {
      await tester.tap(find.text('Dark appearance'));
      await tester.pumpAndSettle();
    }
    tester
        .widget<DButton>(find.byKey(const ValueKey('open-start-chatting')))
        .focusNode!
        .requestFocus();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('open-start-chatting')));
    await tester.pumpAndSettle();
  }

  Future<void> query(WidgetTester tester, String text) async {
    await tester.enterText(search, text);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  Future<void> primaryK(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'loaded conversations remain selectable during remote search',
    (tester) async {
      final response = Completer<ChatDirectMessageSearchResults>();
      api.pendingSearches['maya'] = response;
      await pump(tester);
      await tester.enterText(search, 'maya');
      await tester.pump();
      final channel = find.byKey(
        const ValueKey('chat-new-direct-message-channel-55'),
      );
      expect(channel, findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-new-direct-message-channel-57')),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(response.isCompleted, isFalse);
      expect(channel, findsOneWidget);
      await tester.tap(channel);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'chat-c-55');
      expect(api.directMessageChannelsRequested, isEmpty);
      response.complete(ChatDirectMessageSearchResults(const []));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );

  for (final (policy, title, detail) in [
    (NamePolicy.usernameFirst, 'maya', 'Maya Chen'),
    (const NamePolicy(namesPeople: true), 'Maya Chen', '@maya'),
    (NamePolicy.nameFirst, 'Maya Chen', '@maya'),
  ]) {
    testWidgets('a person in the results reads as a $policy site sets it', (
      tester,
    ) async {
      shell.dispose();
      await shell.pluginTeardown;
      shell = await startChattingShell(api, namePolicy: policy);
      await pump(tester);
      await query(tester, 'maya');

      expect(
        tester.widget<Text>(user('maya')).textSpan!.toPlainText(),
        '$title  $detail',
      );
    });
  }

  testWidgets(
    'group creation comes first, then recent chats and followed channels '
    'interleaved by activity',
    (tester) async {
      await pump(tester);
      final command = tester
          .widget<DCommand<String>>(find.byType(DCommand<String>))
          .controller!;
      expect(command.value, 'new-group');
      expect(
        tester.getBottomLeft(startGroup).dy,
        lessThan(tester.getTopLeft(find.text('Recent conversations')).dy),
      );
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(command.value, 'c-55');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(command.value, 'c-60');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(command.value, 'c-56');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'chat-c-56');
      expect(api.directMessageChannelRequests, isEmpty);
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('Escape and Cmd K dismiss and restore trigger focus', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(
      tester
          .widget<DButton>(find.byKey(const ValueKey('open-start-chatting')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
    await primaryK(tester);
    expect(dialog, findsOneWidget);
    await primaryK(tester);
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'server results retain ranking and disabled users are skipped by keyboard',
    (tester) async {
      api.pendingSearches['alias'] = Completer();
      await pump(tester);
      await tester.enterText(search, 'alias');
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Searching…'), findsNothing);
      expect(find.byType(DSkeletonRegion), findsOneWidget);
      expect(find.byType(DSkeleton), findsWidgets);
      api.pendingSearches['alias']!.complete(
        ChatDirectMessageSearchResults([
          const ChatDirectMessageUser(
            identifier: 'u-disabled',
            matchQuality: 1,
            enabled: false,
            username: 'disabled',
          ),
          startChattingPeople[1],
          startChattingPeople[0],
        ]),
      );
      await tester.pumpAndSettle();
      final command = tester
          .widget<DCommand<String>>(find.byType(DCommand<String>))
          .controller!;
      expect(command.value, 'u-3');
      expect(user('theo'), findsOneWidget);
      expect(user('maya'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(api.directMessageChannelsRequested, ['theo']);
      expect(shell.currentContent?.id, 'chat-c-57');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('search finds followed public channels and opens them', (
    tester,
  ) async {
    await pump(tester);
    await query(tester, 'general');
    expect(
      api.chatDirectMessageSearchRequests.last.includeCategoryChannels,
      isTrue,
    );
    expect(find.text('Channels'), findsOneWidget);
    final channel = find.byKey(
      const ValueKey('chat-new-direct-message-channel-60'),
    );
    expect(channel, findsOneWidget);
    expect(
      tester
          .widget<DCommand<String>>(find.byType(DCommand<String>))
          .controller!
          .value,
      'c-60',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'chat-c-60');
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'stale search cannot replace a newer query or group composition',
    (tester) async {
      api.pendingSearches['maya'] = Completer();
      await pump(tester);
      await tester.enterText(search, 'maya');
      await tester.pump(const Duration(milliseconds: 350));
      await query(tester, 'theo');
      api.pendingSearches['maya']!.complete(
        ChatDirectMessageSearchResults([startChattingPeople[0]]),
      );
      await tester.pumpAndSettle();
      expect(user('theo'), findsOneWidget);
      expect(user('maya'), findsNothing);
      api.pendingSearches['old'] = Completer();
      await tester.enterText(search, 'old');
      await tester.pump(const Duration(milliseconds: 350));
      await query(tester, '');
      await tester.ensureVisible(startGroup);
      await tester.tap(startGroup);
      await tester.pumpAndSettle();
      api.pendingSearches['old']!.complete(
        ChatDirectMessageSearchResults([startChattingPeople[0]]),
      );
      await tester.pumpAndSettle();
      expect(user('maya'), findsNothing);
      expect(find.text('Search for people or groups to add.'), findsOneWidget);
    },
  );

  testWidgets(
    'selecting yourself preserves both other-recipient slots and their label',
    (tester) async {
      shell.dispose();
      await shell.pluginTeardown;
      shell = await startChattingShell(api, maximumMembers: 2);
      api.pendingSearches['reader'] = Completer();
      await pump(tester);
      await tester.tap(startGroup);
      await tester.pumpAndSettle();
      await tester.enterText(search, 'reader');
      await tester.pump(const Duration(milliseconds: 350));
      api.pendingSearches['reader']!.complete(
        ChatDirectMessageSearchResults(const [
          ChatDirectMessageUser(
            identifier: 'u-7',
            matchQuality: 1,
            enabled: true,
            username: 'reader',
          ),
        ]),
      );
      await tester.pumpAndSettle();
      await tester.tap(user('reader'));
      await tester.pumpAndSettle();
      expect(find.text('0 of 2 people selected'), findsOneWidget);
      expect(tester.widget<DButton>(createGroup).onPressed, isNotNull);
      for (final username in ['maya', 'theo']) {
        await query(tester, username);
        await tester.tap(user(username));
        await tester.pumpAndSettle();
      }
      expect(find.text('2 of 2 people selected'), findsOneWidget);
      for (final identifier in ['u-7', 'u-2', 'u-3']) {
        expect(
          find.byKey(ValueKey('chat-new-group-member-$identifier')),
          findsOneWidget,
        );
      }
      await tester.tap(createGroup);
      await tester.pumpAndSettle();
      expect(api.directMessageChannelRequests.single.usernames, [
        'reader',
        'maya',
        'theo',
      ]);
      expect(shell.currentContent?.id, 'chat-c-59');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'group members clear search, enforce limits, and can be removed',
    (tester) async {
      await pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('New group chat'), findsOneWidget);
      expect(tester.widget<DButton>(createGroup).onPressed, isNull);
      await query(tester, 'design');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('3 of 3 people selected'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: search, matching: find.byType(EditableText)),
            )
            .controller
            .text,
        isEmpty,
      );
      await query(tester, 'maya');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('3 of 3 people selected'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-new-group-member-u-2')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('chat-new-group-member-g-8')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 people selected'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('chat-new-group-name')),
        'Design review',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(api.directMessageChannelRequests, isEmpty);
      await tester.tap(createGroup);
      await tester.pumpAndSettle();
      final request = api.directMessageChannelRequests.single;
      expect(request.usernames, ['maya']);
      expect(request.name, 'Design review');
      expect(request.upsert, isFalse);
      expect(shell.currentContent?.id, 'chat-c-59');
      expect(
        api.chatDirectMessageSearchRequests.every(
          (request) =>
              !request.includeDirectMessageChannels &&
              !request.includeCategoryChannels,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('failed creation retries and dismissal owns late completion', (
    tester,
  ) async {
    await pump(tester);
    await query(tester, 'maya');
    api.failCreation = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Could not start this chat.'), findsOneWidget);
    expect(user('maya'), findsOneWidget);
    api.failCreation = false;
    api.creationGate = Completer<void>();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Opening conversation…'), findsNothing);
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(api.directMessageChannelRequests, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    // Complete during the exit transition while the dialog is still mounted.
    await tester.pump(const Duration(milliseconds: 10));
    api.creationGate!.complete();
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(shell.currentContent?.id, isNot('chat-c-55'));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('empty and failed searches recover when typing again', (
    tester,
  ) async {
    await pump(tester);
    await query(tester, 'nobody');
    expect(
      find.text('No matches found. Try another name or username.'),
      findsOneWidget,
    );
    api.failSearch = true;
    await query(tester, 'error');
    expect(find.text('Could not search Chat.'), findsOneWidget);
    api.failSearch = false;
    await query(tester, 'maya');
    expect(user('maya'), findsOneWidget);
    expect(find.byType(DAlert), findsNothing);
  });

  testWidgets(
    'typing never resizes or moves the picker',
    (tester) async {
      await pump(tester);
      final surface = defaultTargetPlatform == TargetPlatform.iOS
          ? sheet
          : dialog;
      final bounds = tester.getRect(surface);
      final input = tester.getRect(search);
      for (final text in ['m', 'maya', 'nobody', '']) {
        await tester.enterText(search, text);
        await tester.pump();
        expect(tester.getRect(surface), bounds, reason: 'searching "$text"');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(tester.getRect(surface), bounds, reason: 'results for "$text"');
        expect(tester.getRect(search), input, reason: 'results for "$text"');
      }
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );

  for (final dark in [false, true]) {
    testWidgets(
      'touch opens a unified ${dark ? 'dark' : 'light'} adaptive menu above the keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(430, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pump(tester, dark: dark);
        void expectUnifiedSurface() {
          final command = find.byKey(
            const ValueKey('chat-destination-command'),
          );
          final surface = tester.widget<Material>(
            find.descendant(of: command, matching: find.byType(Material)).first,
          );
          expect(surface.color, Colors.transparent);
          final content = tester.widget<DSheetContent>(sheet);
          expect(content.variant, DSheetVariant.adaptiveMenu);
          expect(content.sizeToContent, isFalse);
          expect(content.fillAvailableHeight, isFalse);
          expect(find.byType(DSheetTitle), findsNothing);
          expect(find.byTooltip('Close'), findsNothing);
          expect(
            find.byKey(const ValueKey('sheet-drag-handle')),
            findsOneWidget,
          );
        }

        expectUnifiedSurface();
        void expectPickerSpacing() {
          final handleBounds = tester.getRect(
            find.byKey(const ValueKey('sheet-drag-handle')),
          );
          final searchPill = find.descendant(
            of: search,
            matching: find.byType(DInputGroup),
          );
          final searchStyle = tester.widget<DInputGroup>(searchPill);
          expect(searchStyle.variant, DInputGroupVariant.quiet);
          expect(searchStyle.size, DControlSize.filter);
          final inputBounds = tester.getRect(searchPill);
          final groupBounds = tester.getRect(commandRow(startGroup));
          final directMessage = find.byKey(
            const ValueKey('chat-new-direct-message-channel-55'),
          );
          final publicChannel = find.byKey(
            const ValueKey('chat-new-direct-message-channel-60'),
          );
          final groupChat = find.byKey(
            const ValueKey('chat-new-direct-message-channel-56'),
          );
          final recentRowBounds = tester.getRect(commandRow(directMessage));
          final sheetBounds = tester.getRect(sheet);
          expect(
            inputBounds.top - handleBounds.bottom,
            greaterThanOrEqualTo(8),
          );
          expect(groupBounds.left, closeTo(inputBounds.left, .01));
          expect(groupBounds.right, closeTo(inputBounds.right, .01));
          expect(groupBounds.left - sheetBounds.left, closeTo(8, .5));
          expect(sheetBounds.right - groupBounds.right, closeTo(8, .5));
          expect(inputBounds.height, closeTo(40, 1));
          expect(recentRowBounds.height, closeTo(42, 1));
          for (final label in [startGroup, publicChannel, groupChat]) {
            expect(
              tester.getTopLeft(label).dx,
              closeTo(tester.getTopLeft(directMessage).dx, .01),
            );
          }
          final timestamps = find.descendant(
            of: find.byType(RelativeTimeText),
            matching: find.byType(Text),
          );
          expect(timestamps, findsWidgets);
          for (var i = 0; i < timestamps.evaluate().length; i++) {
            final label = timestamps.at(i);
            expect(
              tester.getRect(label).right,
              closeTo(groupBounds.right - 12, .5),
            );
            final style = tester.widget<Text>(label).style;
            expect(
              style?.color,
              DTokens.of(tester.element(label)).mutedForeground,
            );
            expect(style?.fontSize, DiscourseTypography.metadata);
          }
          expect(
            groupBounds.top - inputBounds.bottom,
            greaterThanOrEqualTo(12),
          );
          expect(
            tester.getTopLeft(find.text('Recent conversations')).dy -
                groupBounds.bottom,
            greaterThanOrEqualTo(8),
          );
        }

        final appearance = dark ? 'dark' : 'light';
        await captureNativeUi(
          tester,
          'chat-picker-$appearance-$defaultTargetPlatform',
        );
        expectPickerSpacing();
        expect(find.byType(DKbd), findsNothing);
        expect(find.text('↵'), findsNothing);
        expect(find.text('navigate'), findsNothing);
        final input = find.descendant(
          of: search,
          matching: find.byType(EditableText),
        );
        expect(dialog, findsNothing);
        expect(tester.getTopLeft(sheet).dy, closeTo(844 * .45, 1));
        expect(tester.getBottomLeft(sheet).dy, lessThanOrEqualTo(844));
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        await captureNativeUi(
          tester,
          'chat-picker-keyboard-$appearance-$defaultTargetPlatform',
        );
        expectPickerSpacing();
        expect(tester.getTopLeft(sheet).dy, lessThan(844 * .55));
        expect(tester.getBottomLeft(sheet).dy, 844);
        expect(tester.getRect(search).bottom, lessThanOrEqualTo(544));
        final list = find.byKey(
          const ValueKey('chat-new-direct-message-results'),
        );
        expect(tester.getBottomLeft(list).dy, lessThanOrEqualTo(544));
        expect(
          tester.getSize(list).height,
          greaterThan((544 - tester.getTopLeft(sheet).dy) / 2),
          reason: 'results take the space the keyboard leaves',
        );

        expect(tester.takeException(), isNull, reason: 'keyboard shown');
        await tester.tap(startGroup);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'group form shown');
        await query(tester, 'maya');
        await tester.tap(user('maya'));
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(createGroup).dy, lessThanOrEqualTo(544));
        expectUnifiedSurface();
        expect(tester.takeException(), isNull, reason: 'member added');
        expect(tester.widget<DButton>(createGroup).onPressed, isNotNull);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);

        await tester.drag(
          find.byKey(const ValueKey('sheet-drag-handle')),
          const Offset(0, 650),
        );
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('narrow RTL and large text keep group controls reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pump(tester, scale: 2, rtl: true);
    await tester.ensureVisible(startGroup);
    await tester.tap(startGroup);
    await tester.pumpAndSettle();
    await query(tester, 'maya');
    await tester.ensureVisible(user('maya'));
    await tester.pumpAndSettle();
    await captureNativeUi(tester, 'chat-picker-large-text-rtl');
    await tester.tap(user('maya'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(createGroup);
    expect(tester.widget<DButton>(createGroup).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });
}
