import 'dart:convert';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_card.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/shell/adaptive_shell.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main({bool profile = false}) {
  testWidgets(
    'phone composer opens ready for the requested kind of writing',
    (tester) async {
      final shell = await _pumpMobileShell(tester);
      await shell.openNewTopicFromSidebar();
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.titleFocus.hasPrimaryFocus, isTrue);
      shell.closeComposer();
      await tester.pumpAndSettle();

      shell.openPrivateMessage(
        siteUrl: 'https://meta.discourse.org',
        targetRecipients: 'alex',
      );
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.titleFocus.hasPrimaryFocus, isTrue);
      shell.closeComposer();
      await tester.pumpAndSettle();

      shell.openTopic(_focusTopic);
      await tester.pumpAndSettle();
      shell.openReply();
      await tester.pumpAndSettle();
      expect(shell.visibleComposer!.focus.hasPrimaryFocus, isTrue);
      shell.closeComposer();
      await tester.pumpAndSettle();

      shell.openEdit(_focusPost);
      await tester.pumpAndSettle();
      final edit = shell.visibleComposer!;
      expect(edit.text.text, _focusPost.raw);
      expect(edit.focus.hasFocus, isFalse);
      expect(edit.titleFocus.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'phone replies use the author’s card banner under the status area',
    (tester) async {
      final shell = await _pumpMobileShell(
        tester,
        cards: const {
          'sam': UserCard(
            username: 'sam',
            cardBackgroundUrl: 'https://meta.discourse.org/reply-banner.png',
          ),
        },
      );
      shell.openTopic(_focusTopic);
      await tester.pumpAndSettle();
      shell.openReply();
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
      expect(tester.widget<DSheetContent>(sheet).headerImage, isNotNull);
      expect(tester.getTopLeft(sheet).dy, lessThan(59));
      final avatar = find.byKey(const ValueKey('composer-mobile-reply-avatar'));
      expect(avatar, findsOneWidget);
      expect(tester.getTopLeft(avatar).dy, greaterThan(59));
      final more = find.byKey(const ValueKey('composer-reply-options'));
      expect(
        tester.getCenter(more).dy,
        closeTo(tester.getCenter(avatar).dy, 1),
      );
      expect(
        tester.getRect(sheet).right - tester.getRect(more).right,
        DSpacing.md,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('@sam')),
        findsOneWidget,
      );
      expect(shell.visibleComposer!.focus.hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'phone More changes the kind and keeps the original draft',
    (tester) async {
      late FakeDiscourseApi api;
      final shell = await _pumpMobileShell(
        tester,
        onApi: (value) => api = value,
      );
      await shell.openNewTopicFromSidebar();
      await tester.pumpAndSettle();
      final topic = shell.visibleComposer!;
      topic.title.text = 'Workshop notes';
      topic.text.text = 'Bring a copy of the agenda.';
      await tester.pumpAndSettle();
      final more = find.byKey(const ValueKey('composer-more'));
      final title = find.byKey(const ValueKey('composer-topic-title'));
      final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
      expect(tester.getCenter(more).dy, closeTo(tester.getCenter(title).dy, 1));
      expect(
        tester.getRect(sheet).right - tester.getRect(more).right,
        DSpacing.md,
      );
      await tester.tap(more);
      await tester.pumpAndSettle();
      final options = find.byWidgetPredicate(
        (widget) =>
            widget is DSheetContent &&
            widget.variant == DSheetVariant.adaptiveMenu,
      );
      expect(options, findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('composer-change-to-message')),
      );
      await tester.pumpAndSettle();
      final message = shell.visibleComposer!;
      expect(message.target.isPrivateMessage, isTrue);
      expect(message.title.text, 'Workshop notes');
      expect(message.raw, 'Bring a copy of the agenda.');
      expect(topic.target.draftKey, isNot(message.target.draftKey));
      expect(shell.liveComposers, contains(topic));
      const data = ComposerDraft(reply: 'A saved draft');
      api.userDraftList = [
        UserDraft(key: message.target.draftKey, sequence: 1, data: data),
        for (var index = 0; index < 12; index++)
          UserDraft(
            key: 'topic_$index',
            sequence: 1,
            data: data,
            topicId: index,
            title: 'Saved draft $index',
          ),
      ];
      api.userDraftList.insert(
        2,
        UserDraft(key: topic.target.draftKey, sequence: 1, data: data),
      );
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Drafts'), findsOneWidget);
      expect(find.text('Workshop notes').hitTestable(), findsOneWidget);
      final draftRows = tester.widgetList<DDropdownMenuItem>(
        find.descendant(of: options, matching: find.byType(DDropdownMenuItem)),
      );
      final recentKeys = draftRows
          .map((row) => row.key)
          .whereType<ValueKey<(String, String)>>()
          .map((key) => key.value.$2);
      expect(recentKeys, [
        'topic_0',
        topic.target.draftKey,
        for (var index = 1; index < 9; index++) 'topic_$index',
      ]);
      for (final draft in [topic, message]) {
        await tester.runAsync(draft.finishDraftSaves);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('an eligible phone reply can send without bumping', (
    tester,
  ) async {
    late FakeDiscourseApi api;
    final shell = await _pumpMobileShell(
      tester,
      trustLevel: 4,
      onApi: (value) => api = value,
    );
    shell.openTopic(_focusTopic);
    await tester.pumpAndSettle();
    shell.openReply();
    await tester.pumpAndSettle();
    final composer = shell.visibleComposer!;
    composer.text.text = 'A reply that should leave the topic where it was.';
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-reply-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-no-bump')));
    await tester.pumpAndSettle();
    expect(composer.noBump, isTrue);
    await tester.tapAt(const Offset(380, 150));
    await tester.pumpAndSettle();
    await tester.runAsync(() => shell.submitComposer(composer: composer));
    await tester.pumpAndSettle();
    expect(api.created.single['noBump'], isTrue);
    expect(api.created.single['whisper'], isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('mobile composer keyboard retains the covered reader viewport', (
    tester,
  ) async {
    final shell = await _pumpMobileShell(tester);
    await shell.openNewTopicFromSidebar();
    await tester.pumpAndSettle();
    final reader = find.byKey(const ValueKey('mobile-content-panel'));
    final readerElement = tester.element(reader);
    final readerBounds = tester.getRect(reader);
    final composer = shell.visibleComposer!;
    final editor = tester.element(find.byType(ComposerEditor));
    final toolbar = find.byKey(const ValueKey('composer-toolbar-scroll'));
    for (final inset in [80.0, 160.0, 320.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      tester.view.padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      expect(tester.getRect(reader), readerBounds);
      expect(tester.element(reader), same(readerElement));
      expect(shell.visibleComposer, same(composer));
      expect(tester.element(find.byType(ComposerEditor)), same(editor));
      expect(tester.getRect(toolbar).bottom, lessThanOrEqualTo(844 - inset));
      expect(
        MediaQuery.viewInsetsOf(
          tester.element(find.byType(ComposerPanel)),
        ).bottom,
        inset,
      );
    }
    tester.view.physicalSize = const Size(430, 932);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 21);
    tester.view.padding = const FakeViewPadding(top: 62);
    await tester.binding.setSurfaceSize(const Size(430, 932));
    await tester.pumpAndSettle();
    final resized = tester.getRect(reader);
    expect(resized.width, greaterThan(readerBounds.width));
    expect(resized.height, greaterThan(readerBounds.height));
    expect(tester.element(reader), same(readerElement));
    expect(tester.element(find.byType(ComposerEditor)), same(editor));
    shell.closeComposer();
    await tester.pumpAndSettle();
    expect(tester.element(reader), same(readerElement));
    expect(tester.getRect(reader), resized);
    tester.view.viewInsets = const FakeViewPadding();
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 21);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(reader),
      Rect.fromLTRB(resized.left, resized.top, resized.right, 932),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
    'phone More keeps the editor steady on dismissal if the keyboard stays down',
    (tester) async {
      final shell = await _pumpMobileShell(tester);
      await shell.openNewTopicFromSidebar();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      tester.view.padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      final composer = shell.visibleComposer!;
      final editor = find.byKey(const ValueKey('composer-mobile-scroll'));
      final bar = find.byKey(const ValueKey('composer-action-bar'));
      final editorBounds = tester.getRect(editor);
      final barBounds = tester.getRect(bar);
      await tester.tap(find.byKey(const ValueKey('composer-more')));
      await tester.pumpAndSettle();
      final options = find.byWidgetPredicate(
        (widget) =>
            widget is DSheetContent &&
            widget.variant == DSheetVariant.adaptiveMenu,
      );
      expect(options, findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding();
      tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 100));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(options, findsNothing);
      expect(composer.titleFocus.hasPrimaryFocus, isTrue);
      expect(tester.getRect(editor), editorBounds);
      expect(tester.getRect(bar), barBounds);

      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.getRect(editor).height, greaterThan(editorBounds.height));
      expect(tester.getRect(bar).top, greaterThan(barBounds.top));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'phone composer paints the action bar behind both editor corners',
    (tester) async {
      final shell = await _pumpMobileShell(tester, theme: AppTheme.dark);
      await shell.openNewTopicFromSidebar();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      tester.view.padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('composer-action-bar'));
      final seam = tester.getRect(bar);
      final tokens = DTokens.of(tester.element(bar));
      final pixels = (await tester.runAsync(() async {
        final builder = ui.SceneBuilder();
        tester.binding.renderViews.single.debugLayer!.addToScene(builder);
        final scene = builder.build();
        final image = await scene.toImage(390, 844);
        try {
          return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          image.dispose();
          scene.dispose();
        }
      }))!;
      int pixel(double x, double y) {
        final offset = (y.floor() * 390 + x.floor()) * 4;
        return Color.fromARGB(
          pixels.getUint8(offset + 3),
          pixels.getUint8(offset),
          pixels.getUint8(offset + 1),
          pixels.getUint8(offset + 2),
        ).toARGB32();
      }

      final dockColor = tokens.wellFill.toARGB32();
      expect(pixel(seam.center.dx, seam.top + 2), dockColor);
      expect(pixel(seam.left + 2, seam.top - 2), dockColor);
      expect(pixel(seam.right - 3, seam.top - 2), dockColor);
      expect(pixel(seam.center.dx, seam.top - 2), tokens.background.toARGB32());
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final dismissal in ['swipe', 'close']) {
    testWidgets(
      'mobile composer $dismissal keeps the dock down while its keyboard retracts',
      (tester) async {
        final shell = await _pumpMobileShell(tester);
        await shell.openNewTopicFromSidebar();
        await tester.pumpAndSettle();
        final composer = shell.visibleComposer!;
        composer.title.text = 'A topic with enough title text';
        composer.text.text = 'A draft that minimizes.';
        await tester.runAsync(composer.flushDraft);
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        tester.view.padding = const FakeViewPadding(top: 59);
        await tester.pumpAndSettle();
        final reader = find.byKey(const ValueKey('mobile-content-panel'));
        final covered = tester.getRect(reader);
        expect(covered.bottom, 844);

        if (dismissal == 'swipe') {
          await tester.dragFrom(
            tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
            const Offset(0, 300),
          );
        } else {
          shell.closeComposer();
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-mobile-sheet')),
          findsNothing,
        );
        final dock = find.byKey(const ValueKey('mobile-bottom-bar'));
        final docked = tester.getRect(dock);
        for (final inset in [320.0, 240.0, 160.0, 80.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump();
          expect(tester.getRect(reader), covered, reason: 'keyboard $inset');
          expect(tester.getRect(dock), docked, reason: 'keyboard $inset');
        }
        tester.view.viewInsets = const FakeViewPadding();
        tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
        await tester.pumpAndSettle();
        expect(tester.getRect(reader).bottom, 844);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets(
    'a keyboard raised again after the mobile composer resizes the shell',
    (tester) async {
      final shell = await _pumpMobileShell(tester);
      await shell.openNewTopicFromSidebar();
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      tester.view.padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      shell.closeComposer();
      await tester.pumpAndSettle();
      final reader = find.byKey(const ValueKey('mobile-content-panel'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      await tester.pump();
      expect(tester.getRect(reader).bottom, 844);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pump();
      // The shell keeps one pixel between its pages and the keyboard.
      expect(tester.getRect(reader).bottom, 844 - 240 - 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'opening and closing the composer retains reader panels and focus',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('org.discourse.native/notification_opens');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const user = DiscourseUser(id: 7, username: 'sam', canCreateTopic: true);
      final shell = ShellController(
        instanceStore: FakeInstanceStore([
          instance('meta.discourse.org').copyWith(user: user),
        ]),
        api: FakeDiscourseApi(
          user: user,
          feeds: const {'/latest.json': []},
          creatableFeedPaths: const {'/latest.json'},
        ),
        authenticator: FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'key',
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
        updateStore: FakeUpdateStore(),
      );
      addTearDown(shell.dispose);
      await shell.load();
      await tester.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ShellScope(
          controller: shell,
          child: MaterialApp(
            theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
            home: const AdaptiveShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shell.topicPanelsVisible, isTrue);

      // The paint boundary must stay the panel's parent across the split
      // breakpoint. Moving its GlobalKey under a different parent would
      // deactivate the entire document and invalidate inherited dependencies.
      Element boundaryFor(String name) {
        final panel = tester.element(
          find.byKey(ValueKey('desktop-panel-$name'), skipOffstage: false),
        );
        Element? boundary;
        panel.visitAncestorElements((element) {
          if (element.widget is RepaintBoundary) {
            boundary = element;
            return false;
          }
          return true;
        });
        return boundary!;
      }

      final boundaries = {
        for (final name in ['main', 'secondary']) name: boundaryFor(name),
      };

      for (var iteration = 0; iteration < 3; iteration++) {
        final elapsed = Stopwatch()..start();

        final opening = shell.openNewTopicFromSidebar();
        await tester.pump();
        await tester.pump();
        await opening;
        await tester.pumpAndSettle();
        expect(find.byType(ComposerPanel), findsOneWidget);
        expect(shell.topicPanelsVisible, isFalse);
        expect(shell.visibleComposer!.focus.hasPrimaryFocus, isTrue);

        for (final entry in boundaries.entries) {
          expect(boundaryFor(entry.key), same(entry.value));
        }
        if (profile) {
          debugPrint(
            'COMPOSER_OPENING_PROFILE ${jsonEncode({'label': const String.fromEnvironment('PROFILE_LABEL', defaultValue: 'current'), 'iteration': iteration, 'settledMs': elapsed.elapsedMicroseconds / 1000})}',
          );
        }

        shell.closeComposer();
        await tester.pumpAndSettle();
        expect(shell.topicPanelsVisible, isTrue);
        for (final entry in boundaries.entries) {
          expect(boundaryFor(entry.key), same(entry.value));
        }
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

const _focusTopic = Topic(id: 7, slug: 'writing', title: 'Writing');
const _focusPost = Post(
  id: 8,
  postNumber: 1,
  username: 'sam',
  cooked: '<p>Already published</p>',
  raw: 'Already published',
  canEdit: true,
);

Future<ShellController> _pumpMobileShell(
  WidgetTester tester, {
  int trustLevel = 0,
  ThemeData? theme,
  Map<String, UserCard> cards = const {},
  void Function(FakeDiscourseApi)? onApi,
}) async {
  SharedPreferences.setMockInitialValues({});
  const channel = MethodChannel('org.discourse.native/notification_opens');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  final user = DiscourseUser(
    id: 7,
    username: 'sam',
    canCreateTopic: true,
    canSendPrivateMessages: true,
    trustLevel: trustLevel,
  );
  final api = FakeDiscourseApi(
    user: user,
    cards: cards,
    feeds: const {'/latest.json': []},
    creatableFeedPaths: const {'/latest.json'},
    topics: {
      _focusTopic.id: topicPayload(
        id: _focusTopic.id,
        title: _focusTopic.title,
        posts: const [_focusPost],
        stream: [_focusPost.id],
        postsCount: 1,
        canCreatePost: true,
      ),
    },
  );
  onApi?.call(api);
  final shell = ShellController(
    mobileNavigationEnabled: true,
    forumTabsEnabled: false,
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: user),
    ]),
    api: api,
    authenticator: FakeAuthenticator()
      ..keys['https://meta.discourse.org'] = 'key',
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    updateStore: FakeUpdateStore(),
  );
  addTearDown(shell.dispose);
  await shell.load();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
  tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
  addTearDown(tester.view.reset);
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        theme: (theme ?? AppTheme.light).copyWith(
          platform: defaultTargetPlatform,
        ),
        home: const AdaptiveShell(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shell;
}
