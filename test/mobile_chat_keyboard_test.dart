import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/mobile_navigation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' as fixture;
import 'support/chat_shell.dart';

void main() {
  testWidgets(
    'chat history swipes keep the composer in place during keyboard dismissal',
    (tester) async {
      final shell = await fixture.pumpMobileShellFixture(
        tester,
        conversations: const ChatChannels(
          public: [
            ChatChannel(
              id: 10,
              title: 'Support',
              kind: ChatChannelKind.category,
              membership: ChatMembership(following: true),
              threadingEnabled: true,
            ),
          ],
          direct: [],
        ),
        chatThread: const ChatThread(
          id: 3,
          channelId: 10,
          title: 'Support thread',
          status: 'open',
          replyCount: 0,
        ),
      );
      tester.view.viewPadding = const FakeViewPadding(bottom: 34);
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);

      final composer = find.byKey(const ValueKey('chat-composer')).last;
      final dock = find.byKey(const ValueKey('mobile-dock-surface'));
      double composerGap() =>
          tester.getTopLeft(dock).dy - tester.getBottomLeft(composer).dy;

      await tester.tap(find.byKey(const ValueKey('mobile-mode-panel/chat')));
      await tester.pumpAndSettle();
      shell.openChatChannel(10);
      await tester.pumpAndSettle();
      final channelVisit = shell.mobileNavigation.entryId;
      final channelGap = composerGap();
      shell.openChatThread(
        siteUrl: shell.currentInstance!.url,
        channelId: 10,
        threadId: 3,
      );
      await tester.pumpAndSettle();
      final threadVisit = shell.mobileNavigation.entryId;
      final threadComposer = tester.getRect(composer);
      final isIos =
          Theme.of(tester.element(composer)).platform == TargetPlatform.iOS;
      final backPreview = find.descendant(
        of: find.byKey(const ValueKey('history-previous-preview')),
        matching: find.byType(RawImage),
      );
      Future<void> startBackSwipe() async {
        await tester.flingFrom(
          const Offset(4, 240),
          const Offset(160, 0),
          1200,
        );
        await tester.pump();
      }

      await startBackSwipe();
      // Android consumes the bottom safe area outside the history viewport.
      // Its keyboard changes the viewport geometry and can evict the image.
      final channelPreview = isIos
          ? tester.widget<RawImage>(backPreview).image!.clone()
          : null;
      if (channelPreview != null) addTearDown(channelPreview.dispose);
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(channelVisit));

      final editor = find.descendant(
        of: composer,
        matching: find.byType(EditableText),
      );
      await tester.tap(editor);
      tester.view.padding = const FakeViewPadding();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester.getBottomLeft(composer).dy,
        lessThan(threadComposer.bottom),
      );

      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      Future<void> waitForVisit(Object visit) async {
        for (
          var frame = 0;
          frame < 24 && shell.mobileNavigation.entryId != visit;
          frame++
        ) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(shell.mobileNavigation.entryId, same(visit));
        await tester.pump();
      }

      await tester.flingFrom(
        Offset(width - 4, 240),
        const Offset(-160, 0),
        1200,
      );
      await waitForVisit(threadVisit);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.getRect(composer), threadComposer);
      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(composer), threadComposer);
      await startBackSwipe();
      if (channelPreview != null) {
        expect(
          tester.widget<RawImage>(backPreview).image!.isCloneOf(channelPreview),
          isTrue,
          reason:
              'Back should preview the channel with its composer over the dock.',
        );
      }
      await waitForVisit(channelVisit);
      expect(composerGap(), closeTo(channelGap, .5));
      await tester.pumpAndSettle();
      final restingComposerBottom = tester.getBottomLeft(composer).dy;
      await tester.tap(editor);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester.getBottomLeft(composer).dy,
        lessThan(restingComposerBottom),
      );
      tester.widget<EditableText>(editor).focusNode.unfocus();
      tester.view.viewInsets = const FakeViewPadding();
      tester.view.padding = const FakeViewPadding(bottom: 34);
      await tester.pumpAndSettle();
      expect(composerGap(), closeTo(channelGap, .5));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'Find a chat keeps the sheet and dock behind the keyboard',
    (tester) async {
      final safeBottom = defaultTargetPlatform == TargetPlatform.iOS
          ? 34.0
          : 0.0;
      final safeArea = FakeViewPadding(bottom: safeBottom);
      tester.view.viewPadding = safeArea;
      tester.view.padding = safeArea;
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      final shell = await fixture.pumpMobileShellFixture(tester);
      shell.selectMobilePanel('chat');
      await tester.pumpAndSettle();

      final field = find.byKey(const ValueKey('chat-search-entry'));
      final sheet = find.byKey(const ValueKey('mobile-content-panel'));
      final dock = find.byKey(const ValueKey('mobile-dock-surface'));
      final list = find.ancestor(
        of: find.text('Direct messages'),
        matching: find.byType(ListView),
      );
      final restingSheet = tester.getRect(sheet);
      final restingDock = tester.getRect(dock);
      final restingField = tester.getRect(field);
      final screenBottom =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;

      await tester.tap(field);
      tester.view.padding = FakeViewPadding.zero;
      for (final inset in [150.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        final keyboardTop = screenBottom - inset;
        expect(tester.getRect(sheet), restingSheet);
        expect(tester.getRect(dock), restingDock);
        expect(tester.getTopLeft(dock).dy, greaterThan(keyboardTop));
        expect(tester.getRect(field), restingField);
        expect(tester.getRect(list).bottom, keyboardTop);
      }
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(find.text('Direct messages'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      tester.view.padding = safeArea;
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet), restingSheet);
      expect(tester.getRect(dock), restingDock);

      await tester.enterText(field, 'sam');
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(find.text('Results'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('Results'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Find a chat'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'Topics releases chat input before replacing its editor',
    (tester) async {
      final shell = await fixture.pumpMobileShellFixture(tester);
      await tester.tap(find.byKey(const ValueKey('mobile-mode-panel/chat')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('sam').first);
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(ComposerEditor),
        matching: find.byType(EditableText),
      );
      final topics = find.byKey(const ValueKey('mobile-mode-topics'));
      final topicsCenter = tester.getCenter(topics);
      await tester.tap(editor);
      final composer = tester
          .widget<ComposerEditor>(find.byType(ComposerEditor))
          .composer;
      expect(composer.focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tapAt(topicsCenter);
      await tester.idle();
      expect(shell.mobileNavigation.tab, MobileTab.topics);
      expect(
        tester.testTextInput.isVisible,
        isFalse,
        reason:
            'Leaving Chat must release text input before its editor is removed.',
      );
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.tab, MobileTab.topics);
      expect(find.byType(ComposerEditor), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
