import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/tag_notification.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/adaptive_shell.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _siteUrl = 'https://meta.discourse.org';
const _category = TopicCategory(
  id: 5,
  name: 'Support',
  color: '0088CC',
  slug: 'support',
  permission: 1,
);
const _user = DiscourseUser(id: 7, username: 'reader');
const _author = DiscourseUser(id: 7, username: 'reader', canCreateTopic: true);

Future<ShellController> _openCategory(
  WidgetTester tester,
  FakeDiscourseApi api, {
  bool signedIn = true,
}) async {
  final site = instance(
    'meta.discourse.org',
  ).copyWith(user: signedIn ? _user : null);
  final authenticator = FakeAuthenticator();
  if (signedIn) authenticator.keys[_siteUrl] = 'api-key';
  await pumpShell(
    tester,
    laptop,
    instances: [site],
    api: api,
    authenticator: authenticator,
  );
  final controller = ShellScope.read(
    tester.element(find.byType(AdaptiveShell)),
  );
  expect(controller.openListUrl('/c/support/5'), isTrue);
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _openList(
  WidgetTester tester,
  FakeDiscourseApi api,
  String? path,
) async {
  final site = instance('meta.discourse.org').copyWith(user: _user);
  final authenticator = FakeAuthenticator()..keys[_siteUrl] = 'api-key';
  await pumpShell(
    tester,
    laptop,
    instances: [site],
    api: api,
    authenticator: authenticator,
  );
  final controller = ShellScope.read(
    tester.element(find.byType(AdaptiveShell)),
  );
  if (path != null) expect(controller.openListUrl(path), isTrue);
  await tester.pumpAndSettle();
}

const _tagBell = ValueKey('tag-notification-level-button');

void main() {
  testWidgets(
    'phone category and tag notifications open in a sheet',
    (tester) async {
      for (final tag in [false, true]) {
        const opens = MethodChannel('org.discourse.native/notification_opens');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(opens, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(opens, null));
        final api = FakeDiscourseApi(
          user: _user,
          feeds: const {
            '/latest.json': [],
            '/c/support/5.json': [],
            '/tag/ux/41.json': [],
          },
          categoryList: const [_category],
        )..tagNotificationLevels['41'] = TagNotificationLevel.tracking;
        await _openList(tester, api, tag ? '/tag/ux/41' : '/c/support/5');
        tester.view.physicalSize = phone;
        await tester.pumpAndSettle();
        final bell = find.byKey(
          tag ? _tagBell : const ValueKey('category-notification-level-button'),
        );
        await tester.tap(bell);
        await tester.pumpAndSettle();
        final sheet = find.byType(DSheetContent);
        final watching = find.descendant(
          of: sheet,
          matching: find.text('Watching'),
        );
        expect(watching.hitTestable(), findsOneWidget);
        await tester.tap(watching);
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(
          find.byTooltip(
            tag
                ? 'Tag notifications: Watching'
                : 'Category notifications: Watching',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  group('tag lists', () {
    FakeDiscourseApi api() => FakeDiscourseApi(
      user: _user,
      feeds: const {'/latest.json': [], '/tag/ux/41.json': []},
    );

    Future<void> choose(WidgetTester tester, String level) async {
      await tester.tap(find.byKey(_tagBell));
      await tester.pumpAndSettle();
      await tester.tap(find.text(level).last);
      await tester.pumpAndSettle();
    }

    testWidgets('saves a chosen level through the tag endpoint', (
      tester,
    ) async {
      final fake = api()
        ..tagNotificationLevels['41'] = TagNotificationLevel.tracking;
      await _openList(tester, fake, '/tag/ux/41');

      expect(fake.tagNotificationLevelReads, ['41']);
      expect(find.byTooltip('Tag notifications: Tracking'), findsOneWidget);

      await choose(tester, 'Watching');

      expect(fake.tagNotificationLevelsUpdated.single, (
        tag: '41',
        notificationLevel: TagNotificationLevel.watching,
      ));
      expect(find.byTooltip('Tag notifications: Watching'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows the prior level again when the server refuses', (
      tester,
    ) async {
      final gate = Completer<void>();
      final fake = api()
        ..tagNotificationLevels['41'] = TagNotificationLevel.tracking
        ..tagNotificationWriteGate = gate
        ..tagNotificationWriteFailure = StateError('refused');
      await _openList(tester, fake, '/tag/ux/41');

      await choose(tester, 'Muted');
      expect(find.byTooltip('Tag notifications: Muted'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.byTooltip('Tag notifications: Tracking'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('hides the control until the level is known', (tester) async {
      final held = Completer<void>();
      final fake = api()..tagNotificationReadGates.add(held);
      await _openList(tester, fake, '/tag/ux/41');

      expect(find.byKey(_tagBell), findsNothing);

      held.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(_tagBell), findsOneWidget);
    });

    testWidgets('a list with no tag or category draws no bell', (tester) async {
      final fake = api();
      await _openList(tester, fake, null);

      expect(find.byKey(const ValueKey('topic-list-feed-row')), findsOneWidget);
      expect(find.byKey(_tagBell), findsNothing);
      expect(fake.tagNotificationLevelReads, isEmpty);
    });
  });

  testWidgets('shows all web category notification levels and saves a choice', (
    tester,
  ) async {
    final gate = Completer<void>();
    final api = FakeDiscourseApi(
      user: _author,
      feeds: const {'/latest.json': [], '/c/support/5.json': []},
      creatableFeedPaths: const {'/c/support/5.json'},
      categoryList: const [_category],
      categoryNotificationGate: gate,
    );
    final controller = await _openCategory(tester, api);
    final button = find.byKey(
      const ValueKey('category-notification-level-button'),
    );

    expect(button, findsOneWidget);
    expect(find.byTooltip('Category notifications: Normal'), findsOneWidget);
    // Mobile navigation creates topics from the dock's primary action.
    final newTopicButton = find.byKey(const ValueKey('mobile-new-topic'));
    expect(newTopicButton, findsOneWidget);
    final notificationButtonRect = tester.getRect(button);
    final newTopicButtonRect = tester.getRect(newTopicButton);
    expect(notificationButtonRect.overlaps(newTopicButtonRect), isFalse);

    // Under mobile navigation the header trigger is an icon-only bell at
    // every width and text scale.
    final triggerLabel = find.descendant(
      of: button,
      matching: find.text('Normal'),
    );
    expect(triggerLabel, findsNothing);
    tester.view.physicalSize = phone;
    await tester.pumpAndSettle();
    expect(triggerLabel, findsNothing);
    expect(button, findsOneWidget);
    expect(tester.takeException(), isNull);

    await controller.appSettings.setTextScale(AppTextScale.percent200);
    await tester.pumpAndSettle();
    expect(triggerLabel, findsNothing);
    expect(button, findsOneWidget);
    expect(tester.takeException(), isNull);
    final controls = [
      button,
      find.byKey(const ValueKey('topic-list-feed-menu')),
      find.byKey(const ValueKey('topic-list-category-filter')),
      find.byKey(const ValueKey('mobile-search-button')),
    ];
    for (final control in controls) {
      expect(control.hitTestable(), findsOneWidget);
      final rect = tester.getRect(control);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(phone.width));
    }

    tester.view.physicalSize = laptop;
    await controller.appSettings.setTextScale(AppTextScale.percent100);
    await tester.pumpAndSettle();

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Watching'), findsOneWidget);
    expect(find.text('Tracking'), findsOneWidget);
    expect(find.text('Watching First Post'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DDropdownMenuContent),
        matching: find.text('Normal'),
      ),
      findsOneWidget,
    );
    expect(find.text('Muted'), findsOneWidget);

    await tester.tap(find.text('Watching First Post'));
    await tester.pumpAndSettle();

    expect(
      controller.categoryFor(5)?.notificationLevel,
      CategoryNotificationLevel.watchingFirstPost,
    );
    expect(
      find.byTooltip('Category notifications: Watching First Post'),
      findsOneWidget,
    );
    expect(api.categoryNotificationLevelsUpdated, [
      (
        siteUrl: _siteUrl,
        categoryId: 5,
        notificationLevel: CategoryNotificationLevel.watchingFirstPost,
      ),
    ]);

    gate.complete();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('rolls the selected level back when the server rejects it', (
    tester,
  ) async {
    final gate = Completer<void>();
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': [], '/c/support/5.json': []},
      categoryList: const [_category],
      categoryNotificationGate: gate,
      writeFailure: const WriteException(WriteFailure.forbidden),
    );
    final controller = await _openCategory(tester, api);
    final button = find.byKey(
      const ValueKey('category-notification-level-button'),
    );

    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted'));
    await tester.pumpAndSettle();
    expect(
      controller.categoryFor(5)?.notificationLevel,
      CategoryNotificationLevel.muted,
    );

    gate.complete();
    await tester.pumpAndSettle();

    expect(
      controller.categoryFor(5)?.notificationLevel,
      CategoryNotificationLevel.normal,
    );
    expect(find.byTooltip('Category notifications: Normal'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('does not show the category bell while signed out', (
    tester,
  ) async {
    final api = FakeDiscourseApi(
      feeds: const {'/latest.json': [], '/c/support/5.json': []},
      categoryList: const [_category],
    );

    await _openCategory(tester, api, signedIn: false);

    expect(
      find.byKey(const ValueKey('category-notification-level-button')),
      findsNothing,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
