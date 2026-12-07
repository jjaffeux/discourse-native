import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/sidebar.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/forum_search.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_metrics.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/title_bar.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _site = 'https://meta.discourse.org';
const _inbox = '/topics/private-messages/reader.json';
const _unread = '/topics/private-messages-unread/reader.json';
const _sent = '/topics/private-messages-sent/reader.json';
const _archive = '/topics/private-messages-archive/reader.json';
const _groupInbox = '/topics/private-messages-group/reader/team.json';
const _groupUnread = '/topics/private-messages-group/reader/team/unread.json';
const _groupArchive = '/topics/private-messages-group/reader/team/archive.json';

void main() {
  testWidgets('message folder selection uses the explicit destination mode', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    setup.controller.pushContent(
      const ContentRoute(
        destination: MessagesDestination(legacyKey: 'messages-unread'),
        title: 'Messages',
        icon: DIcons.envelope,
      ),
    );
    await tester.pumpAndSettle();

    setup.controller.selectMessageListMode(MessageListMode.unread);
    await tester.pumpAndSettle();

    expect(
      setup.controller.topicListContent!.messageListMode,
      MessageListMode.unread,
    );
    expect(find.text('Unread personal message'), findsOneWidget);
    expect(setup.api.feedPaths, contains(_unread));
  });

  testWidgets('message inbox selection uses the explicit destination group', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    setup.controller.pushContent(
      ContentRoute(
        destination: MessagesDestination(
          groupName: 'engineering-infrastructure-platform-team',
          legacyKey: ContentRoute.messages(groupName: 'team').id,
        ),
        title: 'Messages',
        icon: DIcons.envelope,
      ),
    );
    await tester.pumpAndSettle();

    setup.controller.selectMessageInbox('team');
    await tester.pumpAndSettle();

    expect(setup.controller.topicListContent!.messageGroupName, 'team');
    expect(find.text('Group inbox message'), findsOneWidget);
    expect(setup.api.feedPaths, contains(_groupInbox));
  });

  testWidgets('repeated message searches load the selected mailbox', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    final shell = setup.controller;
    for (final group in <String?>[null, 'team']) {
      shell.selectMessageInbox(group);
      shell.selectMessageListMode(MessageListMode.archive);
      await tester.pumpAndSettle();
      final path = group == null ? _archive : _groupArchive;
      for (final words in ['first', 'second']) {
        final searchedPath = '$path?search=$words';
        setup.api.feeds[searchedPath] = setup.api.feeds[path]!;
        setup.api.feedPaths.clear();
        shell.applySearchToList(words, const []);
        await tester.pumpAndSettle();
        expect(setup.api.feedPaths, [searchedPath]);
        expect(shell.currentContent?.isMessages, isTrue);
        expect(shell.currentContent?.messageGroupName, group);
        expect(shell.currentContent?.messageListMode, MessageListMode.archive);
      }
      shell.clearSearchWords();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isMessages, isTrue);
      expect(shell.currentContent?.messageGroupName, group);
      expect(shell.currentContent?.messageListMode, MessageListMode.archive);
      expect(shell.currentContent?.topicListSearch, isEmpty);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'swiping the inbox hides its title and keeps the selectors',
    (tester) async {
      await _pumpInbox(tester, width: 390, inboxCount: 40);
      final title = find.text('Messages');
      final list = find.byType(TopicListView);
      expect(title.hitTestable(), findsOneWidget);
      await tester.timedDrag(
        list,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(title.hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('message-list-menu')).hitTestable(),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.timedDrag(
        list,
        const Offset(0, 160),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(title.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
  for (final group in [false, true]) {
    testWidgets(
      'archives ${group ? 'group' : 'personal'} PMs beside Reply and undoes',
      (tester) async {
        final setup = await _pumpInbox(tester);
        final shell = setup.controller;
        final api = setup.api;
        if (group) shell.selectMessageInbox('team');
        shell.selectMessageListMode(MessageListMode.archive);
        await tester.pumpAndSettle();
        shell.selectMessageListMode(MessageListMode.inbox);
        await tester.pumpAndSettle();
        final topicId = group ? 5 : 1;
        final inboxPath = group ? _groupInbox : _inbox;
        final archivePath = group ? _groupArchive : _archive;
        final inboxRows = api.feeds[inboxPath]!;
        final archiveRows = api.feeds[archivePath]!;
        await tester.tap(find.byKey(ValueKey('topic-card-$topicId')));
        await tester.pumpAndSettle();
        final archive = find.byKey(const ValueKey('message-archive-button'));
        final reply = find.byKey(const ValueKey('topic-reply-button'));
        expect(
          tester.getRect(archive).left,
          greaterThan(tester.getRect(reply).right),
        );
        expect(
          find.byTooltip(
            group ? 'Archive from the team inbox' : 'Archive from your inbox',
          ),
          findsOneWidget,
        );
        api.feeds[inboxPath] = [];
        api.feeds[archivePath] = [...archiveRows, ...inboxRows];
        await tester.tap(archive);
        await tester.pumpAndSettle();
        expect(api.messagesArchived, [
          (siteUrl: _site, topicId: topicId, archived: true),
        ]);
        expect(shell.currentTopic!.messageArchived, isTrue);
        expect(shell.currentTopic!.archived, isFalse);
        expect(find.text('Move to inbox'), findsOneWidget);
        expect(find.byKey(ValueKey('topic-card-$topicId')), findsNothing);
        expect(
          shell.topicFeeds
              .feedFor(
                _site,
                ContentRoute.messages(
                  groupName: group ? 'team' : null,
                  mode: MessageListMode.archive,
                ).id,
              )!
              .topicIds,
          contains(topicId),
        );
        api.feeds[inboxPath] = inboxRows;
        api.feeds[archivePath] = archiveRows;
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(api.messagesArchived.last, (
          siteUrl: _site,
          topicId: topicId,
          archived: false,
        ));
        expect(find.text('Undo'), findsNothing);
        expect(shell.currentTopic!.messageArchived, isFalse);
        expect(find.byKey(ValueKey('topic-card-$topicId')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Undo keeps the original PM after navigating to another message',
    (tester) async {
      final setup = await _pumpInbox(tester, inboxCount: 2);
      await tester.tap(find.byKey(const ValueKey('topic-card-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('message-archive-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-card-10')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(setup.api.messagesArchived.map((write) => write.topicId), [1, 1]);
      expect(setup.controller.currentTopic!.id, 10);
      expect(
        setup.controller.store.read<TopicDetail>(_site, 1)!.messageArchived,
        isFalse,
      );
    },
  );

  testWidgets('PM archive is hidden without permission', (tester) async {
    final setup = await _pumpInbox(
      tester,
      user: const DiscourseUser(username: 'reader'),
    );
    await tester.tap(find.byKey(const ValueKey('topic-card-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-archive-button')), findsNothing);
    expect(setup.api.messagesArchived, isEmpty);
  });

  testWidgets('failed archive retains the inbox and exposes the error', (
    tester,
  ) async {
    final setup = await _pumpInbox(
      tester,
      writeFailure: const WriteException(WriteFailure.forbidden),
    );
    await tester.tap(find.byKey(const ValueKey('topic-card-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('message-archive-button')));
    await tester.pumpAndSettle();
    expect(setup.controller.currentTopic!.messageArchived, isFalse);
    expect(find.byKey(const ValueKey('topic-card-1')), findsOneWidget);
    expect(
      find.text(const WriteException(WriteFailure.forbidden).message),
      findsOneWidget,
    );
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets(
    'pending archive disables repeat clicks and ignores a forgotten account',
    (tester) async {
      final setup = await _pumpInbox(tester);
      final gate = Completer<void>();
      setup.api.messageArchiveGate = gate;
      await tester.tap(find.byKey(const ValueKey('topic-card-1')));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('message-archive-button'));
      await tester.tap(button);
      await tester.pump();
      expect(tester.widget<DButton>(button).loading, isTrue);
      expect(tester.widget<DButton>(button).onPressed, isNull);
      expect(
        await setup.controller.updateMessageArchived(_site, 1, true),
        isNotNull,
      );
      expect(setup.api.messagesArchived, hasLength(1));
      setup.controller.lifecycle.invalidate(_site);
      gate.complete();
      await tester.pumpAndSettle();
      expect(setup.controller.currentTopic!.messageArchived, isFalse);
      expect(find.text('Undo'), findsNothing);
    },
  );

  testWidgets('the archived PM action fits on a phone and with large text', (
    tester,
  ) async {
    for (final width in [360.0, 640.0]) {
      final setup = await _pumpInbox(
        tester,
        width: width,
        textScale: width == 640 ? 2 : 1,
      );
      setup.controller.selectMessageListMode(MessageListMode.archive);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic-card-4')));
      await tester.pumpAndSettle();
      expect(find.text('Move to inbox'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('message-archive-button')));
      await tester.pumpAndSettle();
      expect(setup.api.messagesArchived.single.archived, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('message folders use category-free native topic rows', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    await setup.controller.appSettings.setTopicListMode(
      TopicListDisplayMode.compact,
    );
    for (final group in <String?>[null, 'team']) {
      setup.controller.selectMessageInbox(group);
      for (final mode in MessageListMode.values) {
        if (group != null && mode == MessageListMode.sent) continue;
        setup.controller.selectMessageListMode(mode);
        await tester.pumpAndSettle();
        expect(find.text('Category'), findsNothing);
        expect(find.bySemanticsLabel('No category'), findsNothing);
        expect(find.byType(DTable), findsNothing);
        expect(find.byType(DItem), findsWidgets);
        expect(tester.takeException(), isNull);
      }
    }
  });

  for (final (platform, width, textScale) in [
    (TargetPlatform.macOS, 1440.0, 1.0),
    (TargetPlatform.linux, 640.0, 2.0),
  ]) {
    testWidgets(
      'places message filters below the title at $width on ${platform.name} with ${textScale}x text',
      (tester) async {
        final setup = await _pumpInbox(
          tester,
          width: width,
          textScale: textScale,
        );
        setup.controller.selectMessageInbox(
          'engineering-infrastructure-platform-team',
        );
        await tester.pumpAndSettle();

        final title = find.text('Messages');
        final picker = find.byKey(const ValueKey('message-inbox-selector'));
        final navigation = find.byKey(
          const ValueKey('message-list-navigation'),
        );
        final folder = tester.getRect(
          find.byKey(const ValueKey('message-list-menu')),
        );
        final divider = find.byKey(const ValueKey('message-header-separator'));
        expect(title, findsOneWidget);
        expect(
          find.text('engineering-infrastructure-platform-team'),
          findsOneWidget,
        );
        expect(tester.getRect(title).bottom, lessThan(folder.top));
        expect(tester.getCenter(picker).dy, closeTo(folder.center.dy, 1));
        expect(tester.getRect(picker).left, folder.right + DSpacing.sm);
        expect(tester.getRect(picker).right, lessThanOrEqualTo(width));
        expect(divider, findsNothing);
        expect(folder.left, tester.getRect(navigation).left);
        expect(DefaultTextStyle.of(tester.element(title)).style.fontSize, 22);
        expect(
          tester.widget<DButton>(picker).variant,
          DButtonVariant.secondary,
        );
        expect(tester.widget<DButton>(picker).size, DButtonSize.filter);
        expect(find.byType(ForumSearch), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Personal'));
        await tester.pumpAndSettle();
        expect(setup.controller.currentContent, ContentRoute.messages());
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'the mobile Messages header fits each width and text scale',
    (tester) async {
      for (final width in [320.0, 640.0]) {
        for (final textScale in [1.0, 2.0]) {
          final setup = await _pumpInbox(
            tester,
            width: width,
            textScale: textScale,
            mobileNavigation: true,
          );
          final title = find.text('Messages');
          final folder = find.byKey(const ValueKey('message-list-menu'));
          final inbox = find.byKey(const ValueKey('message-inbox-selector'));
          final divider = find.byKey(
            const ValueKey('message-header-separator'),
          );
          expect(find.byTooltip('Display'), findsNothing);
          expect(find.byKey(const ValueKey('topic-list-filter')), findsNothing);
          expect(
            tester.getRect(title).bottom,
            lessThan(tester.getRect(folder).top),
          );
          final folderSurface = find.descendant(
            of: folder,
            matching: find.byKey(const Key('d-select-trigger-visual')),
          );
          final inboxSurface = find.descendant(
            of: inbox,
            matching: find.byKey(const Key('d-select-trigger-visual')),
          );
          expect(
            tester.getCenter(folderSurface).dy,
            tester.getCenter(inboxSurface).dy,
          );
          expect(
            tester.getRect(folderSurface).right + DSpacing.controlGap,
            tester.getRect(inboxSurface).left,
          );
          expect(divider, findsNothing);
          expect(DefaultTextStyle.of(tester.element(title)).style.fontSize, 22);
          expect(
            tester.widget<DSelect<MessageListMode>>(folder).size,
            tester.widget<DSelect<String>>(inbox).size,
          );
          setup.controller.selectMessageInbox(
            'engineering-infrastructure-platform-team',
          );
          await tester.pumpAndSettle();
          expect(tester.getCenter(folder).dy, tester.getCenter(inbox).dy);
          expect(
            tester.getRect(inbox).right,
            lessThanOrEqualTo(width - DSpacing.lg),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'switches message folders and inboxes using their own cached feeds',
    (tester) async {
      final setup = await _pumpInbox(tester);
      final shell = setup.controller;

      Future<void> folder(String mode) async {
        await tester.tap(find.byKey(const ValueKey('message-list-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('message-list-$mode')));
        await tester.pumpAndSettle();
      }

      Future<void> inbox(String label) async {
        await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await folder('unread');
      expect(find.text('Unread personal message'), findsOneWidget);
      await inbox('team');
      expect(find.text('Unread group message'), findsOneWidget);
      expect(find.byKey(const ValueKey('message-list-sent')), findsNothing);
      await folder('archive');
      expect(find.text('Archived group message'), findsOneWidget);
      await inbox('Personal');
      expect(find.text('Archived personal message'), findsOneWidget);
      await folder('sent');
      expect(find.text('Sent personal message'), findsOneWidget);
      await inbox('team');
      expect(shell.currentContent?.messageListMode, MessageListMode.inbox);
      expect(find.text('Group inbox message'), findsOneWidget);
      await inbox('Personal');
      expect(find.text('Personal inbox message'), findsOneWidget);
      expect(setup.api.feedPaths, [
        _inbox,
        _unread,
        _groupUnread,
        _groupArchive,
        _archive,
        _sent,
        _groupInbox,
      ]);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('restored inbox keeps its label and a route back to Personal', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    setup.controller.replaceCurrentContent(
      ContentRoute.messages(groupName: 'former-team'),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Choose inbox: former-team'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
    await tester.pumpAndSettle();
    final menu = find.byType(DComboboxContent);
    expect(
      find.descendant(of: menu, matching: find.text('former-team')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: menu, matching: find.text('Personal')),
    );
    await tester.pumpAndSettle();
    expect(setup.controller.currentContent, ContentRoute.messages());
    expect(menu, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'an open inbox menu rejects stale session, folder and site actions',
    (tester) async {
      for (final change in ['session', 'folder', 'site']) {
        final setup = await _pumpInbox(tester, secondSite: true);
        final shell = setup.controller;
        await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
        await tester.pumpAndSettle();
        switch (change) {
          case 'session':
            shell.lifecycle.invalidate(_site);
          case 'folder':
            shell.selectMessageListMode(MessageListMode.unread);
          case 'site':
            shell.selectInstance(1);
            shell.selectDestination(
              const SidebarDestination(
                id: 'messages',
                label: 'Messages',
                icon: DIcons.inbox,
              ),
            );
        }
        final route = shell.currentContent;
        // Activate the still-mounted old menu before its next frame.
        await tester.tap(find.text('team'));
        await tester.pumpAndSettle();
        expect(shell.currentContent, route, reason: change);
        expect(shell.currentContent?.messageGroupName, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('navigation retires an open inbox menu', (tester) async {
    final setup = await _pumpInbox(tester);
    await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
    await tester.pumpAndSettle();
    setup.controller.pushContent(ContentRoute.userActivity());
    await tester.pumpAndSettle();
    expect(find.byType(DComboboxContent), findsNothing);
  });

  testWidgets('keyboard inbox switching keeps the trigger focused', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    setup.controller.selectMessageListMode(MessageListMode.sent);
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('message-inbox-selector'));
    await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(DComboboxContent),
        matching: find.byType(TextField),
      ),
      'tEaM',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      setup.controller.currentContent,
      ContentRoute.messages(groupName: 'team'),
    );
    expect(tester.widget<DButton>(picker).focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byType(DComboboxContent), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(DComboboxContent),
        matching: find.byType(TextField),
      ),
      'personal',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(setup.controller.currentContent, ContentRoute.messages());
    expect(tester.widget<DButton>(picker).focusNode!.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final group in [null, 'team']) {
    testWidgets(
      'activates ${group ?? 'Personal'} folders ahead of the selected message at 200% text',
      (tester) async {
        final setup = await _pumpInbox(tester, width: 360, textScale: 2);
        setup.controller.selectMessageInbox(group);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        await tester.pumpAndSettle();
        Future<void> chooseWithKeyboard(LogicalKeyboardKey key) async {
          await tester.tap(find.byKey(const ValueKey('message-list-menu')));
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(key);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }

        await chooseWithKeyboard(LogicalKeyboardKey.keyU);
        expect(
          find.text(
            group == null ? 'Unread personal message' : 'Unread group message',
          ),
          findsOneWidget,
        );
        await chooseWithKeyboard(LogicalKeyboardKey.end);
        expect(
          find.text(
            group == null
                ? 'Archived personal message'
                : 'Archived group message',
          ),
          findsOneWidget,
        );
        await chooseWithKeyboard(
          group == null ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.keyU,
        );
        expect(
          find.text(
            group == null ? 'Sent personal message' : 'Unread group message',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'new personal message opens the composer and selects recipients there',
    (tester) async {
      final setup = await _pumpInbox(tester);
      await tester.tap(find.byKey(const ValueKey('new-message-button')));
      await tester.pumpAndSettle();
      expect(setup.controller.visibleComposer?.target.targetRecipients, '');
      expect(setup.controller.visibleComposer?.canSubmit, isFalse);
      expect(find.text('Continue'), findsNothing);
      final target = setup.controller.visibleComposer!.target;
      expect(target.mode, ComposerMode.privateMessage);
      expect(target.targetRecipients, '');
      expect(target.originFeedId, 'messages');
      expect(setup.api.topicsCreated, isEmpty);
    },
  );

  testWidgets('new group message addresses the selected group', (tester) async {
    final setup = await _pumpInbox(tester);
    setup.controller.selectMessageInbox('team');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-message-button')));
    await tester.pumpAndSettle();
    expect(setup.controller.visibleComposer?.target.targetRecipients, 'team');
    expect(find.text('Continue'), findsNothing);
    expect(setup.api.topicsCreated, isEmpty);
  });

  for (final group in [true, false]) {
    testWidgets(
      'a message sent from ${group ? 'the group inbox' : 'Sent'} joins it',
      (tester) async {
        final setup = await _pumpInbox(tester, desktopTitleBar: true);
        final shell = setup.controller;
        final api = setup.api;
        if (group) {
          shell.selectMessageInbox('team');
        } else {
          shell.selectMessageListMode(MessageListMode.sent);
        }
        await tester.pumpAndSettle();
        final path = group ? _groupInbox : _sent;
        const created = Topic(
          id: 901,
          title: 'A brand new conversation',
          slug: 'created-topic',
          privateMessage: true,
        );
        api.topics[created.id] = (
          detail: const TopicDetail(
            id: 901,
            title: 'A brand new conversation',
            stream: [9001],
            postsCount: 1,
            privateMessage: true,
          ),
          posts: const [
            Post(
              id: 9001,
              postNumber: 1,
              username: 'reader',
              userId: 1,
              cooked: '<p>Hello there, how are you doing?</p>',
            ),
          ],
        );
        await tester.tap(find.byKey(const ValueKey('new-message-button')));
        await tester.pumpAndSettle();
        final composer = shell.visibleComposer!;
        if (!group) composer.setRecipients(['sam']);
        composer.title.text = created.title;
        composer.text.text = 'Hello there, how are you doing?';
        api.feeds[path] = [created, ...api.feeds[path]!];
        final reads = api.feedPaths.length;

        await shell.submitComposer();
        await tester.pumpAndSettle();

        expect(api.topicsCreated, hasLength(1));
        expect(shell.currentContent?.topicId, 901);
        expect(find.byKey(const ValueKey('topic-card-901')), findsOneWidget);
        // Core lists a message nobody else has posted in under Sent and the
        // group inbox only; unopened folders wait until they are opened.
        expect(api.feedPaths.sublist(reads), [path]);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'keeps Personal visible without groups and hides unauthorized compose',
    (tester) async {
      await _pumpInbox(
        tester,
        user: const DiscourseUser(id: 1, username: 'reader'),
      );
      expect(find.text('Personal'), findsOneWidget);
      expect(find.byKey(const ValueKey('new-message-button')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('message-list-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-list-sent')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'message reader keeps its list, title-bar actions and collapse control',
    (tester) async {
      final setup = await _pumpInbox(
        tester,
        inboxCount: 20,
        desktopTitleBar: true,
      );
      final shell = setup.controller;
      final list = find.byType(TopicListView);
      final listElement = tester.element(list);
      final scroll = tester
          .widget<Scrollable>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          )
          .controller!;
      scroll.jumpTo(350);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('topic-card-14'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 14);
      expect(shell.topicListContent, ContentRoute.messages());
      expect(shell.currentFeedId, 'messages');
      expect(tester.element(list), same(listElement));
      expect(tester.widget<DItem>(row).selected, isTrue);
      final listPane = find.byKey(const ValueKey('inbox-topic-list-pane'));
      final readerPane = find.byKey(const ValueKey('inbox-topic-reader-pane'));
      expect(tester.getRect(listPane).right, tester.getRect(readerPane).left);
      expect(find.byKey(const ValueKey('topic-list-bottom-bar')), findsNothing);
      expect(find.byKey(const ValueKey('topic-bottom-bar')), findsNothing);
      expect(find.byKey(const ValueKey('title-bar-reply')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-message-button')), findsNothing);
      // Bookmarking lives in the reader header; replying lives in the title bar.
      expect(
        find.byKey(const ValueKey('topic-header-bookmark-button')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Collapse message'));
      await tester.pumpAndSettle();
      expect(find.byType(TopicView), findsNothing);
      expect(tester.element(list), same(listElement));
      expect(scroll.offset, greaterThan(0));
      expect(row.hitTestable(), findsOneWidget);
      expect(shell.currentContent, ContentRoute.messages());
      expect(find.byKey(const ValueKey('title-bar-reply')), findsNothing);
      expect(find.byKey(const ValueKey('new-message-button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('reader tabs retain the message list and its scroll position', (
    tester,
  ) async {
    final setup = await _pumpInbox(
      tester,
      inboxCount: 30,
      desktopTopicTabs: true,
    );
    final shell = setup.controller;
    final list = find.byType(TopicListView);
    final listElement = tester.element(list);
    ScrollController listScroll() => tester
        .widget<Scrollable>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .controller!;
    final scroll = listScroll();

    // Middle-click opens each reader in a background tab, so the list keeps
    // its element and scroll position while readers open.
    final listTabId = shell.activeTabId;
    await tester.tap(
      find.byKey(const ValueKey('topic-card-1')),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pump();
    expect(tester.element(list), same(listElement));
    expect(listScroll(), same(scroll));
    await tester.pumpAndSettle();
    expect(shell.activeTabId, listTabId);
    final firstReaderTabId = shell.tabsForCurrentForum.last.id;
    expect(firstReaderTabId, isNot(listTabId));

    scroll.jumpTo(350);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('topic-card-14'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final rowElement = tester.element(row);
    final offset = scroll.offset;
    expect(offset, greaterThan(0));

    void expectRetainedList() {
      expect(tester.element(list), same(listElement));
      expect(tester.element(row), same(rowElement));
      expect(listScroll(), same(scroll));
      expect(scroll.offset, closeTo(offset, 1));
      expect(row.hitTestable(), findsOneWidget);
    }

    await tester.tap(
      row,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pump();
    expectRetainedList();
    await tester.pumpAndSettle();
    expectRetainedList();
    expect(shell.activeTabId, listTabId);
    final secondReaderTabId = shell.tabsForCurrentForum.last.id;
    expect(secondReaderTabId, isNot(firstReaderTabId));

    // Each reader tab is its own document.
    shell.selectTab(secondReaderTabId);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 14);
    shell.selectTab(firstReaderTabId);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 1);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      '${platform == TargetPlatform.macOS ? 'message gj/gk shortcuts' : 'message arrows'} navigate the source feed and paginate',
      (tester) async {
        final desktop = platform == TargetPlatform.macOS;
        final setup = await _pumpInbox(
          tester,
          inboxCount: 2,
          paginate: true,
          desktopTitleBar: desktop,
        );
        final shell = setup.controller;
        await tester.tap(find.byKey(const ValueKey('topic-card-1')));
        await tester.pumpAndSettle();
        final previous = find.byKey(const ValueKey('inbox-previous-topic'));
        final next = find.byKey(const ValueKey('inbox-next-topic'));
        if (desktop) {
          expect(previous, findsNothing);
          expect(next, findsNothing);
        } else {
          expect(tester.widget<DButton>(previous).onPressed, isNull);
          await tester.tap(next);
          await tester.pumpAndSettle();
          expect(shell.currentContent?.topicId, 10);
          await tester.tap(previous);
          await tester.pumpAndSettle();
          expect(shell.currentContent?.topicId, 1);
        }
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        for (final id in [10, 100]) {
          if (desktop) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
            await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
          } else {
            await tester.tap(next);
          }
          await tester.pumpAndSettle();
          expect(shell.currentContent?.topicId, id);
          expect(shell.contentStack, hasLength(2));
        }
        expect(setup.api.feedPaths, contains('$_inbox?page=1'));
        if (desktop) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        } else {
          expect(tester.widget<DButton>(next).onPressed, isNull);
          await tester.tap(previous);
        }
        await tester.pumpAndSettle();
        expect(shell.currentContent?.topicId, 10);

        // Recipients are chosen inside the composer, which this MainContent
        // harness does not host; the composer keeps the source feed.
        if (desktop) {
          await tester.tap(find.byTooltip('Collapse message'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const ValueKey('new-message-button')));
        await tester.pumpAndSettle();
        if (desktop) {
          expect(shell.currentContent, ContentRoute.messages());
        } else {
          expect(shell.currentContent?.topicId, 10);
        }
        expect(shell.visibleComposer?.target.targetRecipients, '');
        expect(shell.visibleComposer?.target.originFeedId, 'messages');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'folders and group inboxes retain the reader and compose context',
    (tester) async {
      final setup = await _pumpInbox(tester, desktopTitleBar: true);
      final shell = setup.controller;
      await tester.tap(find.byKey(const ValueKey('topic-card-1')));
      await tester.pumpAndSettle();
      final reader = tester.element(find.byType(TopicView));
      await tester.tap(find.byKey(const ValueKey('message-list-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('message-list-sent')));
      await tester.pumpAndSettle();
      expect(
        shell.topicListContent,
        ContentRoute.messages(mode: MessageListMode.sent),
      );
      expect(tester.element(find.byType(TopicView)), same(reader));
      expect(find.text('Sent personal message'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('team'));
      await tester.pumpAndSettle();
      expect(shell.topicListContent, ContentRoute.messages(groupName: 'team'));
      expect(shell.activeTab?.rootDestinationId, 'messages');
      expect(tester.element(find.byType(TopicView)), same(reader));
      expect(find.byKey(const ValueKey('message-list-sent')), findsNothing);
      await tester.tap(find.byTooltip('Collapse message'));
      await tester.pumpAndSettle();
      expect(shell.currentContent, ContentRoute.messages(groupName: 'team'));
      await tester.tap(find.byKey(const ValueKey('new-message-button')));
      await tester.pumpAndSettle();
      expect(shell.visibleComposer?.target.targetRecipients, 'team');
      expect(
        shell.visibleComposer?.target.originFeedId,
        ContentRoute.messages(groupName: 'team').id,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('narrow message reader goes back to its retained list', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester, width: 390);
    await tester.tap(find.byKey(const ValueKey('topic-card-1')));
    await tester.pumpAndSettle();
    expect(find.byType(TopicListView), findsNothing);
    expect(find.byType(TopicListView, skipOffstage: false), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-bottom-bar')), findsOneWidget);
    await tester.tap(find.byTooltip('Back to message list'));
    await tester.pumpAndSettle();
    expect(find.byType(TopicListView), findsOneWidget);
    expect(setup.controller.currentContent, ContentRoute.messages());
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('open inbox menu rejects folder changes beside the same reader', (
    tester,
  ) async {
    final setup = await _pumpInbox(tester);
    final shell = setup.controller;
    await tester.tap(find.byKey(const ValueKey('topic-card-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('message-inbox-selector')));
    await tester.pumpAndSettle();
    shell.selectMessageListMode(MessageListMode.unread, keepTopicOpen: true);
    await tester.tap(find.text('team'));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 1);
    expect(
      shell.topicListContent,
      ContentRoute.messages(mode: MessageListMode.unread),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

Future<({ShellController controller, FakeDiscourseApi api})> _pumpInbox(
  WidgetTester tester, {
  double width = 1440,
  double textScale = 1,
  bool secondSite = false,
  WriteException? writeFailure,
  int inboxCount = 1,
  bool paginate = false,
  bool desktopTopicTabs = false,
  bool desktopTitleBar = false,
  bool mobileNavigation = false,
  DiscourseUser user = const DiscourseUser(
    id: 1,
    username: 'reader',
    canSendPrivateMessages: true,
    groups: ['team', 'engineering-infrastructure-platform-team'],
    messageGroupNames: ['team', 'engineering-infrastructure-platform-team'],
  ),
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final feeds = {
    _inbox: 'Personal inbox message',
    _unread: 'Unread personal message',
    _sent: 'Sent personal message',
    _archive: 'Archived personal message',
    _groupInbox: 'Group inbox message',
    _groupUnread: 'Unread group message',
    _groupArchive: 'Archived group message',
  };
  final rows = <String, List<Topic>>{
    '/latest.json': const [],
    for (final (index, entry) in feeds.entries.indexed)
      entry.key: [
        Topic(
          id: index + 1,
          title: entry.value,
          slug: 'message-$index',
          privateMessage: true,
        ),
        if (entry.key == _inbox)
          for (var i = 1; i < inboxCount; i++)
            Topic(
              id: i + 9,
              title: 'Personal message $i',
              slug: 'personal-$i',
              privateMessage: true,
            ),
      ],
    if (paginate)
      '$_inbox?page=1': const [
        Topic(
          id: 100,
          title: 'Next page message',
          slug: 'next-page',
          privateMessage: true,
        ),
      ],
  };
  final api = FakeDiscourseApi(
    writeFailure: writeFailure,
    user: user,
    feeds: rows,
    nextPages: {if (paginate) _inbox: '$_inbox?page=1'},
    topics: {
      for (final row in rows.values.expand((rows) => rows))
        row.id: (
          detail: TopicDetail(
            id: row.id,
            title: row.title,
            stream: [row.id * 100],
            postsCount: 1,
            privateMessage: true,
            messageArchived: row.id == 4 || row.id == 7,
            allowedMessageGroups: row.id >= 5 && row.id <= 7
                ? const ['team']
                : const [],
            allowedMessageUsers: row.id < 5 || row.id > 7
                ? const [TopicParticipant(username: 'reader')]
                : const [],
            canCreatePost: true,
          ),
          posts: [
            Post(
              id: row.id * 100,
              postNumber: 1,
              username: 'alex',
              userId: 2,
              cooked: '<p>Message body ${row.id}</p>',
            ),
          ],
        ),
    },
  );
  final controller = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: user),
      if (secondSite) instance('team.example').copyWith(user: user),
    ]),
    api: api,
    authenticator: FakeAuthenticator()
      ..keys[_site] = 'api-key'
      ..keys['https://team.example'] = 'other-key',
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    forumTabsEnabled: desktopTopicTabs,
    mobileNavigationEnabled: mobileNavigation,
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    ownsApi: false,
  );
  addTearDown(controller.dispose);
  controller.desktopTopicTabs = desktopTopicTabs;
  await controller.load();
  controller.selectDestination(
    const SidebarDestination(
      id: 'messages',
      label: 'Messages',
      icon: DIcons.inbox,
    ),
  );
  await tester.pumpWidget(
    ShellScope(
      controller: controller,
      child: MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: DToaster(
          child: Scaffold(
            body: Column(
              children: [
                if (desktopTitleBar) const ShellTitleBar(),
                Expanded(
                  child: MainContent(
                    layout: width < 600
                        ? ShellLayout.compact
                        : ShellLayout.expanded,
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
  return (controller: controller, api: api);
}
