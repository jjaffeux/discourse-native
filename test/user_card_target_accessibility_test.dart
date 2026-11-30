import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/models/user_card.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/user_card.dart';
import 'package:discourse_native/src/shell/user_card_target.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _siteUrl = 'https://meta.example';

void main() {
  for (final activation in [
    (name: 'Enter', key: LogicalKeyboardKey.enter),
    (name: 'Space', key: LogicalKeyboardKey.space),
  ]) {
    testWidgets('the compact profile target opens from ${activation.name}', (
      tester,
    ) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      const profile = UserCard(username: 'profilee', name: 'Profilee');
      final api = FakeDiscourseApi(
        user: reader,
        totals: const NotificationTotals(),
        cards: const {'profilee': profile},
      );
      final authenticator = FakeAuthenticator()..keys[_siteUrl] = 'api-key';
      final controller = ShellController(
        instanceStore: FakeInstanceStore([
          instance('meta.example').copyWith(user: reader),
        ]),
        api: api,
        authenticator: authenticator,
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
        updater: FakeUpdater(),
        updateStore: FakeUpdateStore(),
      );
      await controller.load();
      addTearDown(controller.dispose);

      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          UserCardOpenerScope(
            open: showUserCard,
            child: ShellScope(
              controller: controller,
              child: MaterialApp(
                theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
                home: const Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: UserCardTarget(
                      username: 'profilee',
                      siteUrl: _siteUrl,
                      child: Text('Profilee'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final target = find.bySemanticsLabel('View profile for @profilee');
        expect(target, findsOneWidget);
        expect(tester.getSize(target).height, lessThan(44));
        expect(
          tester.getSemantics(target),
          isSemantics(
            label: 'View profile for @profilee',
            isButton: true,
            isFocusable: true,
            hasTapAction: true,
            hasFocusAction: true,
          ),
        );

        expect(
          find.descendant(
            of: find.byType(UserCardTarget),
            matching: find.byType(DButton),
          ),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester.getSemantics(target),
          isSemantics(isFocusable: true, isFocused: true),
        );
        expect(find.byType(DHoverCardContent), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(DHoverCardContent),
            matching: find.bySemanticsLabel('Profilee'),
          ),
          findsNothing,
        );

        await tester.sendKeyEvent(activation.key);
        await tester.pumpAndSettle();

        expect(api.cardsRequested, ['profilee']);
        expect(find.byType(DHoverCardContent), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('user-card-surface')),
            matching: find.text('Profilee'),
          ),
          findsOneWidget,
        );
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets(
    'mouse hover loads a visual preview without changing the action',
    (tester) async {
      const reader = DiscourseUser(username: 'reader', name: 'Reader');
      const profile = UserCard(
        username: 'profilee',
        name: 'Profilee',
        title: 'Community guide',
        location: 'Paris',
      );
      final api = FakeDiscourseApi(
        user: reader,
        totals: const NotificationTotals(),
        cards: const {'profilee': profile},
      );
      final authenticator = FakeAuthenticator()..keys[_siteUrl] = 'api-key';
      final controller = ShellController(
        instanceStore: FakeInstanceStore([
          instance('meta.example').copyWith(user: reader),
        ]),
        api: api,
        authenticator: authenticator,
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
        updater: FakeUpdater(),
        updateStore: FakeUpdateStore(),
      );
      await controller.load();
      addTearDown(controller.dispose);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          UserCardOpenerScope(
            open: showUserCard,
            child: ShellScope(
              controller: controller,
              child: MaterialApp(
                theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
                home: const Scaffold(
                  body: Center(
                    child: UserCardTarget(
                      username: 'profilee',
                      siteUrl: _siteUrl,
                      child: Text('Profilee'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.text('Profilee')));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();

        expect(api.cardsRequested, ['profilee']);
        expect(find.byType(DHoverCardContent), findsOneWidget);
        expect(find.text('Community guide'), findsOneWidget);
        expect(find.text('Paris'), findsOneWidget);
        expect(find.bySemanticsLabel('Community guide'), findsNothing);
        expect(
          find.bySemanticsLabel('View profile for @profilee'),
          findsOneWidget,
        );
        await mouse.removePointer();
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('mouse hover presents the application-owned fetch error', (
    tester,
  ) async {
    const reader = DiscourseUser(username: 'reader', name: 'Reader');
    final api = FakeDiscourseApi(
      user: reader,
      totals: const NotificationTotals(),
    );
    final authenticator = FakeAuthenticator()..keys[_siteUrl] = 'api-key';
    final controller = ShellController(
      instanceStore: FakeInstanceStore([
        instance('meta.example').copyWith(user: reader),
      ]),
      api: api,
      authenticator: authenticator,
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
    );
    await controller.load();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      UserCardOpenerScope(
        open: showUserCard,
        child: ShellScope(
          controller: controller,
          child: MaterialApp(
            theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
            home: const Scaffold(
              body: Center(
                child: UserCardTarget(
                  username: 'missing',
                  siteUrl: _siteUrl,
                  child: Text('Missing profile'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Missing profile')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(api.cardsRequested, ['missing']);
    expect(find.text("Couldn't reach meta.example."), findsOneWidget);
    expect(find.bySemanticsLabel("Couldn't reach meta.example."), findsNothing);
  });
}
