import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/badge_route.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/empty_state.dart';
import 'package:discourse_native/src/shell/mobile_navigation.dart';
import 'package:discourse_native/src/shell/mobile_shell.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/user_menu.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mobile_shell_test.dart' as fixture;
import 'support/dock_panel.dart';
import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

/// The phone bar's panel of places inside the shell: what it must leave
/// alone while it moves, and what the shell leaves to it.
void main() {
  final panel = find.byKey(DMobileDock.panelKey);
  final dismissHint = find.widgetWithText(
    DButton,
    "Don't show this hint again",
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('on a phone a plain toast is said by the bar, and one with '
      'something to press is a card', (tester) async {
    await fixture.pumpMobileShellFixture(tester);
    final toasts = DToast.of(tester.element(find.byType(DMobileDock)));
    toasts.add(
      const DToastOptions(description: 'Saved', type: DToastType.success),
    );
    await tester.pump();
    expect(toasts.toasts, isEmpty);
    expect(
      find.descendant(
        of: find.byKey(DMobileDock.hintKey),
        matching: find.text('Saved'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Saved'), findsNothing);

    toasts.add(
      DToastOptions(
        description: 'Archived',
        action: DToastAction(label: 'Undo', onPressed: () {}),
      ),
    );
    await tester.pump();
    expect(toasts.toasts, hasLength(1));
    expect(find.byKey(DMobileDock.hintKey), findsNothing);
    expect(find.text('Undo'), findsOneWidget);
    toasts.close(toasts.toasts.single.id);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the profile tile opens the profile menu and the notifications '
      'place opens notifications, marked current and its count put away '
      'while they are open', (tester) async {
    await fixture.pumpMobileShellFixture(tester);
    await openDockPanel(tester);
    await tester.tap(
      find.byKey(DMobileDock.tileKey(const ValueKey('mobile-mode-profile'))),
    );
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(find.byType(UserMenuPanel), findsNothing);
    expect(find.byKey(const ValueKey('user-menu-own-card')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // The top bar has no bell on a phone: notifications is the bar's place.
    expect(find.byKey(UserMenuButton.bellKey), findsNothing);
    final notifications = find.byKey(
      const ValueKey('mobile-mode-notifications'),
    );
    expect(notifications, findsOneWidget);
    expect(
      tester.widget<DMobileDockItem>(notifications).label,
      'Notifications',
    );
    expect(tester.widget<DMobileDockItem>(notifications).selected, isFalse);
    // In the fourth column, a gap after the third place, before the action.
    final third = tester.getRect(
      find.byKey(const ValueKey('mobile-mode-destination/all-categories')),
    );
    final place = tester.getRect(notifications);
    expect(place.left - third.right, closeTo(4, .01));
    expect(place.width, closeTo(third.width, .01));
    expect(
      place.right,
      lessThan(
        tester.getRect(find.byKey(const ValueKey('mobile-new-topic'))).left,
      ),
    );
    await tester.tap(notifications);
    await tester.pumpAndSettle();
    expect(
      tester.widget<UserMenuPanel>(find.byType(UserMenuPanel)).view,
      UserMenuView.notifications,
    );
    expect(tester.widget<DMobileDockItem>(notifications).selected, isTrue);
    expect(tester.widget<DMobileDockItem>(notifications).badge, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(UserMenuPanel), findsNothing);
    expect(tester.widget<DMobileDockItem>(notifications).selected, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the panel groups places in scrolling rows above the account controls',
    (tester) async {
      await fixture.pumpMobileShellFixture(tester, events: true);
      await openDockPanel(tester);
      final topics = dockPanelTile('Topics');
      final categories = dockPanelTile('Categories');
      final badges = dockPanelTile('Badges');
      final notifications = dockPanelTile('Notifications');
      final interface = dockPanelTile('Interface');
      final profile = find.byKey(
        DMobileDock.tileKey(const ValueKey('mobile-mode-profile')),
      );
      final forum = find.byKey(
        DMobileDock.tileKey(const ValueKey('mobile-dock-forum-picker')),
      );
      final forumLogo = find.descendant(
        of: forum,
        matching: find.byKey(const ValueKey('forum-identity-logo')),
      );
      final profileFace = find.descendant(
        of: profile,
        matching: find.byType(UserMenuAvatar),
      );
      expect(find.text('Browse'), findsOneWidget);
      expect(tester.getRect(topics).top, tester.getRect(categories).top);
      expect(
        tester.getRect(notifications).top,
        greaterThan(tester.getRect(topics).bottom),
      );
      expect(
        tester.getRect(interface).top - tester.getRect(notifications).bottom,
        closeTo(28, .01),
      );
      final separator = find.descendant(
        of: panel,
        matching: find.byType(DSeparator),
      );
      expect(dismissHint.hitTestable(), findsOneWidget);
      expect(
        tester.widget<DButton>(dismissHint).variant,
        DButtonVariant.outline,
      );
      expect(
        tester.getRect(dismissHint).top,
        greaterThan(tester.getRect(interface).bottom),
      );
      expect(
        tester.getRect(dismissHint).bottom,
        lessThan(tester.getRect(separator).top),
      );
      expect(
        tester.getRect(separator).bottom,
        lessThan(tester.getRect(forum).top),
      );
      expect(tester.getRect(forumLogo).left, tester.getRect(topics).left);
      expect(tester.getSize(profileFace), const Size.square(48));
      expect(
        tester.getRect(profile).bottom,
        lessThan(tester.getRect(panel).bottom),
      );
      expect(
        find.byKey(const ValueKey('mobile-mode-topics')).hitTestable(),
        findsNothing,
      );
      expect(badges.hitTestable(), findsNothing);
      await tester.ensureVisible(badges);
      await tester.pumpAndSettle();
      expect(badges.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('the bar peeks once while the phone shell stands, leaving the '
      'shell and the page alone, and not again as the sidebar gives it back', (
    tester,
  ) async {
    final shell = await fixture.pumpMobileShellFixture(tester);
    final hint = find.text('Swipe up for more');
    final root = tester.element(find.byType(MobileForumRoot));
    final page = tester.element(find.byType(TopicListView));
    final header = tester.element(find.byKey(const ValueKey('mobile-header')));
    var notifications = 0;
    void count() => notifications++;
    shell.addListener(count);
    addTearDown(() => shell.removeListener(count));
    final rebuilt = <Element>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      rebuilt.add(element);
      previous?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    var peeked = false;
    for (var step = 0; step < 60; step++) {
      await tester.pump(const Duration(milliseconds: 100));
      peeked |= hint.evaluate().isNotEmpty;
    }
    expect(peeked, isTrue);
    expect(hint, findsNothing);
    expect(rebuilt, isNotEmpty);
    expect(rebuilt, isNot(contains(root)));
    expect(rebuilt, isNot(contains(page)));
    expect(rebuilt, isNot(contains(header)));
    expect(notifications, 0);

    shell.toggleMobileSidebar();
    await tester.pumpAndSettle();
    shell.closeMobileSidebar();
    await tester.pumpAndSettle();
    for (var step = 0; step < 60; step++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(hint, findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('seeing the swipe hint does not dismiss it on later launches', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'discourse_native.mobile_dock_hint_seen': true,
    });
    final hint = find.text('Swipe up for more');

    await fixture.pumpMobileShellFixture(tester);
    await tester.pump(DMobileDock.peekAfter);
    await tester.pump(DMobileDock.settleDuration);
    expect(hint, findsOneWidget);
    await openDockPanel(tester);
    expect(dismissHint, findsOneWidget);
    await tester.tap(find.byKey(DMobileDock.grabberKey));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    SharedPreferences.resetStatic();
    await fixture.pumpMobileShellFixture(tester);
    await tester.pump(DMobileDock.peekAfter);
    await tester.pump(DMobileDock.settleDuration);
    expect(hint, findsOneWidget);
  });

  testWidgets(
    'dismissing the hint removes the button and survives a relaunch',
    (tester) async {
      final hint = find.text('Swipe up for more');
      await fixture.pumpMobileShellFixture(tester);
      await tester.pump(DMobileDock.peekAfter);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      await openDockPanel(tester);
      final height = tester.getSize(panel).height;
      await tester.tap(dismissHint);
      await tester.pumpAndSettle();
      expect(dismissHint, findsNothing);
      expect(tester.getSize(panel).height, lessThan(height));

      await tester.tap(find.byKey(DMobileDock.grabberKey));
      await tester.pumpAndSettle();
      await openDockPanel(tester);
      expect(dismissHint, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      SharedPreferences.resetStatic();
      await fixture.pumpMobileShellFixture(tester);
      await tester.pump(DMobileDock.peekAfter);
      await tester.pump(DMobileDock.settleDuration);
      expect(hint, findsNothing);
      await openDockPanel(tester);
      expect(dismissHint, findsNothing);
      await tester.tap(find.byKey(DMobileDock.grabberKey));
      await tester.pumpAndSettle();

      final toasts = DToast.of(tester.element(find.byType(DMobileDock)));
      toasts.add(const DToastOptions(description: 'Saved'));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(DMobileDock.hintKey),
          matching: find.text('Saved'),
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets('due under a sheet, the swipe hint waits for the sheet to go', (
    tester,
  ) async {
    final hint = find.text('Swipe up for more');

    await fixture.pumpMobileShellFixture(tester);
    await tester.tap(find.byKey(const ValueKey('mobile-dock-menu')));
    await tester.pumpAndSettle();
    final sheet = find.byType(DSheetContent);
    expect(sheet, findsOneWidget);
    await tester.pump(DMobileDock.peekAfter);
    await tester.pump(DMobileDock.settleDuration);
    expect(hint, findsNothing);

    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(hint, findsNothing);
    await tester.pump(DMobileDock.peekAfter);
    await tester.pump(DMobileDock.settleDuration);
    expect(hint, findsOneWidget);
  });

  testWidgets('with no site the swipe hint is kept for the first one added, '
      'and shows once its sheet has gone', (tester) async {
    final hint = find.text('Swipe up for more');

    await pumpShell(
      tester,
      const Size(390, 844),
      store: FakeInstanceStore(const []),
      api: FakeDiscourseApi(
        results: {
          'meta.discourse.org': instance('meta.discourse.org', title: 'Meta'),
        },
      ),
    );
    expect(find.byType(EmptyState), findsOneWidget);
    await tester.pump(DMobileDock.peekAfter * 3);
    expect(hint, findsNothing);

    await tester.tap(find.widgetWithText(DButton, 'Add a site'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'meta.discourse.org');
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(DMobileDock.peekAfter);
    await tester.pump(DMobileDock.settleDuration);
    expect(find.byType(DSheetContent), findsNothing);
    expect(hint, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('notifications paused recolours the you tile\'s ring without '
      'rebuilding the shell\'s chrome', (tester) async {
    final shell = await fixture.pumpMobileShellFixture(tester);
    await openDockPanel(tester);
    final you = find.byKey(
      DMobileDock.tileKey(const ValueKey('mobile-mode-profile')),
    );
    final ringedAvatar = find.descendant(
      of: you,
      matching: find.byWidgetPredicate(
        (widget) => widget is DAvatar && widget.ring,
      ),
    );
    Color? ring() => tester.widget<DAvatar>(ringedAvatar).ringColor;
    final tokens = DTokens.of(tester.element(you));
    expect(ring(), tokens.success);
    // The chrome's builder ran if and only if the frame it builds is a new
    // widget; the dirty set says what was told to rebuild.
    final frame = find.byKey(const ValueKey('mobile-root'));
    final header = find.byKey(const ValueKey('mobile-header'));
    final frameBefore = tester.widget(frame);
    final headerBefore = tester.widget(header);
    final root = tester.element(find.byType(MobileForumRoot));
    final chrome = tester.element(
      find.ancestor(of: frame, matching: find.byType(ListenableBuilder)).first,
    );
    final page = tester.element(find.byType(TopicListView));
    final rebuilt = <Element>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      rebuilt.add(element);
      previous?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    shell.doNotDisturb.acceptSnapshot(
      shell.currentInstance!.url,
      DateTime.now().add(const Duration(hours: 1)),
      isCurrent: true,
    );
    await tester.pump();
    expect(ring(), tokens.subtleMark);
    expect(rebuilt, isNotEmpty);
    expect(rebuilt, isNot(contains(root)));
    expect(rebuilt, isNot(contains(chrome)));
    expect(rebuilt, isNot(contains(page)));
    expect(tester.widget(frame), same(frameBefore));
    expect(tester.widget(header), same(headerBefore));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the system back closes the panel and goes nowhere else', (
    tester,
  ) async {
    final shell = await fixture.pumpMobileShellFixture(tester);
    final home = shell.currentContent;
    final badge = ContentRoute.badges(BadgeRoute.detail(1));
    shell.pushContent(badge);
    await tester.pumpAndSettle();
    expect(shell.currentContent, badge);
    expect(shell.canPopContent, isTrue);
    await openDockPanel(tester);
    expect(panel, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(shell.currentContent, badge);
    expect(shell.canPopContent, isTrue);
    // Closed, the back is the shell's again.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.currentContent, home);
    expect(tester.takeException(), isNull);
  });

  testWidgets('while the panel is out nothing under it scrolls, and the bar '
      'does not fold', (tester) async {
    await fixture.pumpMobileShellFixture(
      tester,
      topics: [
        for (var id = 7; id < 40; id++)
          Topic(id: id, title: 'Discussion $id', slug: 'discussion-$id'),
      ],
    );
    final surface = find.byKey(const ValueKey('mobile-dock-surface'));
    final rest = tester.getRect(surface);
    final list = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(TopicListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final offset = list.position.pixels;
    await openDockPanel(tester);
    expect(panel, findsOneWidget);
    // A scroll over the page meets the dim: the press closes the panel and
    // the page never moves.
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('mobile-header'))),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(list.position.pixels, offset);
    expect(tester.getRect(surface), rest);
    // Closed, the same scroll moves the page and folds the bar.
    await tester.drag(find.byType(TopicListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(list.position.pixels, greaterThan(offset));
    expect(tester.getSize(surface).width, lessThan(rest.width));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the dock opens without rebuilding and closes for the sidebar or composer',
    (tester) async {
      final shell = await fixture.pumpMobileShellFixture(tester);
      final root = tester.element(find.byType(MobileForumRoot));
      final chrome = tester.element(
        find
            .descendant(
              of: find.byType(MobileForumRoot),
              matching: find.byType(ListenableBuilder),
            )
            .first,
      );
      final page = tester.element(find.byType(TopicListView));
      final header = tester.element(
        find.byKey(const ValueKey('mobile-header')),
      );
      var notifications = 0;
      void count() => notifications++;
      shell.addListener(count);
      addTearDown(() => shell.removeListener(count));
      final rebuilt = <Element>{};
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        rebuilt.add(element);
        previous?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);

      final topics = tester.getCenter(
        find.byKey(const ValueKey('mobile-mode-topics')),
      );
      final opening = await tester.createGesture();
      await opening.down(topics, timeStamp: Duration.zero);
      for (var step = 1; step <= 6; step++) {
        await opening.moveBy(
          const Offset(0, -12),
          timeStamp: Duration(milliseconds: 16 * step),
        );
        await tester.pump();
      }
      expect(panel, findsOneWidget);
      expect(rebuilt, isNotEmpty);
      expect(rebuilt, isNot(contains(root)));
      expect(rebuilt, isNot(contains(chrome)));
      expect(rebuilt, isNot(contains(page)));
      expect(rebuilt, isNot(contains(header)));
      expect(notifications, 0);
      await opening.up(timeStamp: const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(rebuilt, isNot(contains(root)));
      expect(rebuilt, isNot(contains(chrome)));
      expect(rebuilt, isNot(contains(page)));
      expect(notifications, 0);
      // The drag pressed nothing: Topics was under the finger and is still
      // the place, not a place gone to.
      expect(shell.mobileNavigation.tab, MobileTab.topics);
      debugOnRebuildDirtyWidget = previous;
      shell.removeListener(count);

      expect(panel, findsOneWidget);
      shell.toggleMobileSidebar();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      shell.closeMobileSidebar();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      // After the sidebar dismisses the dock, Back belongs to the shell.
      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isTopic, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.isTopic, isFalse);

      // Opening the composer hides the dock as soon as the composer appears.
      await openDockPanel(tester);
      final newTopic = find.byKey(const ValueKey('mobile-new-topic'));
      expect(newTopic.hitTestable(), findsNothing);
      await tester.tap(find.byKey(DMobileDock.grabberKey));
      await tester.pumpAndSettle();
      await tester.tap(newTopic);
      final composer = find.byKey(const ValueKey('composer-topic-title'));
      for (var frame = 0; composer.evaluate().isEmpty && frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(composer, findsOneWidget);
      expect(panel, findsNothing);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'holding a Browse tile and dragging scrolls the row without reordering it',
    (tester) async {
      final shell = await fixture.pumpMobileShellFixture(tester, events: true);
      await openDockPanel(tester);
      final topics = dockPanelTile('Topics');
      final categories = dockPanelTile('Categories');
      final events = dockPanelTile('Events');
      final start = tester.getCenter(categories);
      final gesture = await tester.startGesture(start);
      // Past the former 320 ms reorder delay, before the kit's long-press tooltip.
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(topics));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getCenter(categories).dx, lessThan(start.dx));
      expect(
        tester.getCenter(topics).dx,
        lessThan(tester.getCenter(categories).dx),
      );
      expect(
        tester.getCenter(categories).dx,
        lessThan(tester.getCenter(events).dx),
      );
      expect(shell.mobileNavigation.tab, MobileTab.topics);
      expect(
        tester.widget<DMobileDockItem>(categories).customSemanticsActions,
        isNull,
      );
      await tester.tap(find.byKey(DMobileDock.grabberKey));
      await tester.pumpAndSettle();
      final bar = tester.widget<DMobileDock>(find.byType(DMobileDock));
      expect(bar.places.skip(1).take(2).map((place) => place.label), [
        'Topics',
        'Categories',
      ]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'a place in the Messages row closes the panel and opens the page',
    (tester) async {
      final shell = await fixture.pumpMobileShellFixture(tester);
      await openDockPanel(tester);
      final chat = dockPanelTile('Chat');
      await tester.ensureVisible(chat);
      await tester.pumpAndSettle();
      await tester.tap(chat);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(shell.mobileNavigation.tab, const MobileTab.panel('chat'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the Users and Groups choice stays beside the folded dock', (
    tester,
  ) async {
    final shell = await fixture.pumpMobileShellFixture(tester);
    await openDockPanel(tester);
    final users = dockPanelTile('Users');
    await tester.ensureVisible(users);
    await tester.pumpAndSettle();
    await tester.tap(users);
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.tab, MobileTab.users);
    final choice = find.byKey(const ValueKey('mobile-people-directory-switch'));
    final bar = find.byKey(const ValueKey('mobile-dock-surface'));
    expect(tester.getRect(choice).bottom, lessThan(tester.getRect(bar).top));
    DScrollChrome.maybeOf(tester.element(choice))!.foldNavigation();
    await tester.pumpAndSettle();
    expect(choice.hitTestable(), findsOneWidget);
    final reveal = find.byKey(const ValueKey('mobile-dock-reveal'));
    expect(reveal.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(choice).left,
      greaterThan(tester.getRect(reveal).right),
    );
    await tester.tap(
      find.descendant(of: choice, matching: find.text('Groups')),
    );
    await tester.pumpAndSettle();
    expect(shell.currentContent?.groupRoute?.isDirectory, isTrue);
    expect(shell.mobileNavigation.tab, MobileTab.users);
    await tester.tap(find.descendant(of: choice, matching: find.text('Users')));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'users');
    expect(tester.takeException(), isNull);
  });
}
