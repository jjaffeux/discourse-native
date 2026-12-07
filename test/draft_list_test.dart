import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/app.dart';
import 'package:discourse_native/src/app_shortcuts.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/plugin_api/core_plugin_manifest.dart';
import 'package:discourse_native/src/plugins/bundled_plugin_manifest.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/draft_list.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/site_emoji_image.dart';
import 'package:discourse_native/src/shell/topic_create_button.dart';
import 'package:discourse_native/src/shell/topic_title.dart';
import 'package:discourse_native/src/shell/user_menu.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart'
    show
        ConstrainedBox,
        ColoredBox,
        Focus,
        FocusManager,
        GlobalKey,
        InkWell,
        MaterialApp,
        MediaQuery,
        Scaffold,
        Scrollable,
        MouseRegion,
        Offset,
        RepaintBoundary,
        Size,
        SizedBox,
        TextScaler,
        ValueKey,
        ValueListenableBuilder;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart'
    show FontLoader, LogicalKeyboardKey, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/media_pipeline.dart';

const _siteUrl = 'https://meta.discourse.org';
const _draft = UserDraft(
  key: 'new_topic',
  sequence: 4,
  data: ComposerDraft(
    reply: 'A draft :smiley: from another device',
    action: ComposerDraft.createTopicAction,
    title: 'Native :sparkles: drafts page',
    categoryId: 5,
  ),
);

void main() {
  setUpAll(() async {
    await (FontLoader(
      'DraftHeaderReview',
    )..addFont(rootBundle.load('assets/fonts/OpenSans.ttf'))).load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (size, textScale, dark) in [
    (const Size(390, 844), 1.0, false),
    (const Size(1100, 800), 1.0, false),
    (const Size(390, 844), 2.0, true),
    (const Size(1100, 800), 2.0, true),
  ]) {
    testWidgets(
      'shared draft header retracts and returns at $size, scale $textScale',
      (tester) async {
        final capture = GlobalKey();
        await _pumpList(
          tester,
          size: size,
          textScale: textScale,
          dark: dark,
          captureKey: capture,
          userDrafts: [
            for (var index = 0; index < 30; index++)
              UserDraft(
                key: 'topic_$index',
                sequence: 1,
                topicId: index + 1,
                title: 'Sailing draft $index',
                data: const ComposerDraft(reply: 'An unfinished reply.'),
              ),
          ],
        );
        final title = find.text('Drafts');
        final viewport = find.byType(Scrollable);
        final bounds = tester.getRect(viewport);
        expect(title.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Sailing draft 0')).dy,
          greaterThan(tester.getBottomLeft(title).dy),
        );
        Future<void> export(String state) async {
          final directory = Platform.environment['DRAFT_HEADER_EXPORT_DIR'];
          if (directory == null) return;
          await tester.runAsync(() async {
            final image =
                await (capture.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(directory).create(recursive: true);
            await File(
              '$directory/drafts-${size.width.toInt()}-${textScale.toInt()}-$state.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        Future<void> wheel(double amount) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(viewport),
              scrollDelta: Offset(0, amount),
            ),
          );
          await tester.pumpAndSettle();
        }

        await export('top');
        await wheel(400);
        expect(title.hitTestable(), findsNothing);
        expect(tester.getRect(viewport), bounds);
        await export('down');
        await tester.pump(const Duration(milliseconds: 500));
        await wheel(-160);
        expect(title.hitTestable(), findsOneWidget);
        await export('up');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        size.width < 600 ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }

  testWidgets('pull does not refresh loaded or empty drafts', (tester) async {
    for (final empty in [false, true]) {
      final api = _RefreshDraftsApi(empty ? [] : [_draft]);
      final fixture = await _pumpList(tester, api: api);
      expect(find.text('Drafts').hitTestable(), findsOneWidget);
      expect(find.byType(DPullToRefresh), findsNothing);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, 450));
      await tester.pumpAndSettle();
      expect(api.userDraftRequests, hasLength(1));
      expect(fixture.controller.draftList.feedFor(_siteUrl).error, isNull);
      expect(find.byType(DSpinner), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'long draft dropdown retains bounded rows and far resume at scale $scale',
      (tester) async {
        final drafts = [
          for (var index = 0; index < 200; index++)
            UserDraft(
              key: 'new_topic_$index',
              sequence: 1,
              data: ComposerDraft(
                reply: 'Saved body $index',
                action: ComposerDraft.createTopicAction,
                title: 'Saved draft $index',
              ),
            ),
        ];
        expect(drafts.every((draft) => draft.canResume), isTrue);
        await _pump(tester, userDrafts: drafts, draftCount: drafts.length);
        await tester.tap(find.byKey(TopicCreateButton.buttonKey));
        await tester.pumpAndSettle();
        final shell = ShellScope.read(
          tester.element(find.byType(ComposerPanel)),
        );
        await shell.appSettings.setTextScale(
          scale == 2 ? AppTextScale.percent200 : AppTextScale.percent100,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('composer-all-drafts')));
        await tester.pumpAndSettle();
        while (shell.draftList.feedFor(_siteUrl).hasMore) {
          await shell.draftList.load(shell.currentInstance!);
        }
        await tester.pumpAndSettle();
        expect(shell.draftList.feedFor(_siteUrl).drafts.length, 200);
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(DDropdownMenuContent)),
          ).scale(14),
          14 * scale,
        );
        final mounted = find
            .byType(DDropdownMenuItem, skipOffstage: false)
            .evaluate()
            .length;
        debugPrint('DRAFT_DROPDOWN_MOUNTED scale=$scale rows=$mounted');
        expect(mounted, lessThan(40));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          startsWith('Dropdown item'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(find.text('Saved draft 199').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Saved draft 199'));
        await tester.pumpAndSettle();
        expect(shell.visibleComposer!.target.draftKey, 'new_topic_199');
        expect(shell.visibleComposer!.raw, 'Saved body 199');
        expect(find.byType(DDropdownMenuContent), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  group('topic creation controls', () {
    testWidgets(
      'start a fresh topic while saved drafts stay in the composer menu',
      (tester) async {
        final fixture = await _pump(tester);
        await tester.tap(find.byKey(TopicCreateButton.buttonKey));
        await tester.pumpAndSettle();
        final shell = ShellScope.read(
          tester.element(find.byType(ComposerPanel)),
        );
        final fresh = shell.visibleComposer!;

        expect(fresh.title.text, isEmpty);
        expect(fresh.raw, isEmpty);
        expect(fresh.target.draftKey, isNot(_draft.key));
        expect(fixture.api.draftsRequested, isEmpty);

        await tester.tap(find.byKey(const ValueKey('composer-all-drafts')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(_draft.displayTitle));
        await tester.pumpAndSettle();

        expect(shell.visibleComposer!.target.draftKey, _draft.key);
        expect(shell.visibleComposer!.raw, _draft.data!.reply);
        expect(shell.visibleComposer!.title.text, _draft.data!.title);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final minimized in [false, true]) {
      testWidgets(
        'retain ${minimized ? 'a minimized' : 'an open'} topic draft and confirm its explicit removal',
        (tester) async {
          final fixture = await _pump(tester);
          await tester.tap(find.byKey(TopicCreateButton.buttonKey));
          await tester.pumpAndSettle();
          final shell = ShellScope.read(
            tester.element(find.byType(ComposerPanel)),
          );
          final first = shell.visibleComposer!;
          first.title.text = 'Do not silently replace this topic';
          first.text.text = 'Keep this unfinished body';
          await tester.pumpAndSettle();
          if (minimized) {
            await tester.tap(find.byKey(const ValueKey('composer-minimize')));
            await tester.pumpAndSettle();
          }

          first.focus.unfocus();
          first.titleFocus.unfocus();
          await tester.pump();
          await tester.sendKeyEvent(newTopicShortcut.trigger);
          await tester.pumpAndSettle();
          final second = shell.visibleComposer!;
          expect(second, isNot(same(first)));
          expect(second.target.draftKey, isNot(first.target.draftKey));
          expect(second.raw, isEmpty);
          expect(first.isDisposed, isFalse);
          expect(shell.liveComposers, containsAll([first, second]));
          expect(first.raw, 'Keep this unfinished body');
          expect(fixture.api.userDraftsDeleted, isEmpty);
          expect(
            find.byKey(const ValueKey('composer-discard-dialog')),
            findsNothing,
          );

          await tester.tap(find.byKey(const ValueKey('composer-all-drafts')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(DDropdownMenuContent),
              matching: find.text(first.title.text),
            ),
          );
          await tester.pumpAndSettle();
          expect(shell.visibleComposer, same(first));

          await tester.tap(find.byKey(const ValueKey('composer-close')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('composer-discard-dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const ValueKey('composer-cancel-discard')),
          );
          await tester.pumpAndSettle();
          expect(shell.visibleComposer, same(first));
          expect(first.raw, 'Keep this unfinished body');
          expect(fixture.api.userDraftsDeleted, isEmpty);

          await tester.tap(find.byKey(const ValueKey('composer-close')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('composer-confirm-discard')),
          );
          await tester.pumpAndSettle();

          expect(first.isDisposed, isTrue);
          expect(shell.visibleComposer, same(second));
          expect(shell.visibleComposer!.raw, isEmpty);
          expect(
            fixture.api.userDraftsDeleted.single.draftKey,
            first.target.draftKey,
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    testWidgets(
      'show the title-bar tooltip, icon, colors, and honor the shortcut when wide',
      (tester) async {
        await _pump(tester);

        final nativeButton = tester.widget<DButton>(
          find.byKey(TopicCreateButton.buttonKey),
        );
        expect(nativeButton.tooltip, 'New topic');
        expect(nativeButton.shape, DButtonShape.pill);
        expect(
          tester
              .widget<DCard>(
                find
                    .ancestor(
                      of: find.byKey(TopicCreateButton.buttonKey),
                      matching: find.byType(DCard),
                    )
                    .first,
              )
              .variant,
          DCardVariant.primaryCapsule,
        );
        expect(nativeButton.density, DButtonDensity.chrome);
        expect(
          find.descendant(
            of: find.byKey(TopicCreateButton.buttonKey),
            matching: find.byWidgetPredicate(
              (widget) => widget is DIcon && widget.icon == DIcons.penToSquare,
            ),
          ),
          findsOneWidget,
        );
        await tester.sendKeyEvent(newTopicShortcut.trigger);
        await tester.pumpAndSettle();
        expect(find.byType(ComposerPanel), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });

  group('recent-draft menu', () {
    testWidgets('loads and resumes a recent draft', (tester) async {
      final fixture = await _pump(tester);

      expect(fixture.api.userDraftRequests, isEmpty);
      await tester.tap(find.byKey(TopicCreateButton.draftsButtonKey));
      await tester.pumpAndSettle();

      expect(fixture.api.userDraftRequests, [
        (siteUrl: _siteUrl, offset: 0, limit: 30),
      ]);
      final row = find.byKey(const ValueKey('recent-draft-new_topic'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon == DIcons.layerGroup,
          ),
        ),
        findsOneWidget,
      );

      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.byType(ComposerPanel), findsOneWidget);
      final shell = ShellScope.read(tester.element(find.byType(ComposerPanel)));
      expect(
        shell.visibleComposer?.title.text,
        'Native :sparkles: drafts page',
      );
      expect(shell.visibleComposer?.draftSequence, 4);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('closes when its chevron is pressed again', (tester) async {
      final fixture = await _pump(tester);
      final button = find.byKey(TopicCreateButton.draftsButtonKey);
      final row = find.byKey(const ValueKey('recent-draft-new_topic'));

      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(row, findsOneWidget);
      expect(fixture.api.userDraftRequests, hasLength(1));

      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(row, findsNothing);
      expect(fixture.api.userDraftRequests, hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('marks a Voice transcript with closed captions', (
      tester,
    ) async {
      const transcript = UserDraft(
        key: 'new_topic_voice_7_1788170000000',
        sequence: 6,
        data: ComposerDraft(
          reply: 'Transcript in progress',
          action: ComposerDraft.createTopicAction,
          title: 'Call transcript: Lounge',
        ),
      );
      await _pump(
        tester,
        draftCount: 1,
        userDrafts: const [transcript],
        withPlugins: true,
      );

      await tester.tap(find.byKey(TopicCreateButton.draftsButtonKey));
      await tester.pumpAndSettle();

      final row = find.byKey(
        const ValueKey('recent-draft-new_topic_voice_7_1788170000000'),
      );
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DIcon && widget.icon == DIcons.closedCaptioning,
          ),
        ),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('matches core draft icons and the four-row limit', (
      tester,
    ) async {
      final drafts = [
        _draft,
        const UserDraft(
          key: 'new_private_message_1',
          sequence: 5,
          data: ComposerDraft(reply: 'Private draft', title: 'A message'),
        ),
        for (var index = 1; index <= 4; index++)
          UserDraft(
            key: 'topic_$index',
            sequence: index,
            data: ComposerDraft(reply: 'Reply $index'),
            topicId: index,
            title: 'Reply draft $index',
            slug: 'reply-draft-$index',
          ),
      ];
      await _pump(tester, draftCount: drafts.length, userDrafts: drafts);

      await tester.tap(find.byKey(TopicCreateButton.draftsButtonKey));
      await tester.pumpAndSettle();

      final privateRow = find.byKey(
        const ValueKey('recent-draft-new_private_message_1'),
      );
      final replyRow = find.byKey(const ValueKey('recent-draft-topic_1'));
      expect(privateRow, findsOneWidget);
      expect(replyRow, findsOneWidget);
      expect(
        find.descendant(
          of: privateRow,
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon == DIcons.envelope,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: replyRow,
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon == DIcons.reply,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('recent-draft-topic_3')), findsNothing);
      expect(find.text('+2 other drafts'), findsOneWidget);
      expect(find.text('view all drafts'), findsOneWidget);

      await tester.tap(find.text('view all drafts'));
      await tester.pumpAndSettle();

      expect(find.byType(DraftListView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(DraftListView),
          matching: find.text('Drafts'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DPageSurface>(
              find
                  .ancestor(
                    of: find.byType(DraftListView),
                    matching: find.byType(DPageSurface),
                  )
                  .first,
            )
            .header,
        isNull,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('draft-list entry points', () {
    testWidgets('stops highlighting Drafts after opening a topic', (
      tester,
    ) async {
      await _pump(tester);
      final drafts = find.descendant(
        of: find.byType(InstanceSidebar),
        matching: find.text('Drafts'),
      );

      await tester.tap(drafts);
      await tester.pumpAndSettle();

      final button = find.ancestor(
        of: drafts,
        matching: find.byType(DSidebarMenuButton),
      );
      expect(tester.widget<DSidebarMenuButton>(button).isActive, isTrue);

      final shell = ShellScope.read(tester.element(find.byType(MaterialApp)));
      shell.pushContent(
        ContentRoute.topic(topicId: 42, slug: 'daily-log', title: 'Daily Log'),
      );
      await tester.pump();

      expect(shell.destinationId, 'drafts');
      expect(shell.currentContent?.isTopic, isTrue);
      expect(tester.widget<DSidebarMenuButton>(button).isActive, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('shows the draft count in the sidebar badge', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await _pump(tester);

        final count = find.descendant(
          of: find.byType(InstanceSidebar),
          matching: find.text('1'),
        );

        expect(count, findsOneWidget);
        expect(
          find.ancestor(of: count, matching: find.byType(DSidebarMenuBadge)),
          findsOneWidget,
        );
        // A draft count is not unread activity.
        expect(
          tester.getSemantics(find.bySemanticsLabel('Drafts, 1')),
          isSemantics(isButton: true),
        );
      } finally {
        semantics.dispose();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('open the account-backed page from the sidebar', (
      tester,
    ) async {
      final fixture = await _pump(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(InstanceSidebar),
          matching: find.text('Drafts'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DraftListView), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TopicTitle &&
              widget.title == 'Native :sparkles: drafts page',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(DraftListView),
          matching: find.text('Support'),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TopicTitle &&
              widget.title == 'A draft :smiley: from another device',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widgetList<SiteEmojiImage>(
              find.descendant(
                of: find.byType(DraftListView),
                matching: find.byType(SiteEmojiImage),
              ),
            )
            .map((emoji) => emoji.name),
        ['sparkles', 'smiley'],
      );
      expect(find.byTooltip('Remove draft'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(DraftListView),
          matching: find.byType(UserMenuAvatar),
        ),
        findsNothing,
      );
      expect(fixture.api.userDraftRequests, [
        (siteUrl: _siteUrl, offset: 0, limit: 30),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('open the same page from the profile row', (tester) async {
      await _pump(tester);

      await tester.tap(find.byKey(UserMenuButton.avatarKey));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('user-menu-own-card'));
      final menuDrafts = find.descendant(
        of: find.byType(DDropdownMenuContent),
        matching: find.text('Drafts'),
      );
      expect(menu, findsOneWidget);
      expect(menuDrafts, findsOneWidget);
      await tester.tap(menuDrafts);
      await tester.pumpAndSettle();

      expect(menu, findsNothing);
      expect(find.byType(DraftListView), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TopicTitle &&
              widget.title == 'Native :sparkles: drafts page',
        ),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('draft-list presentation', () {
    testWidgets('uses wide draft-row skeletons while loading', (tester) async {
      final gate = Completer<void>();
      await _pump(tester, userDraftGate: gate);
      final semantics = tester.ensureSemantics();
      // The main panel is a list column beside the secondary one; drafts get
      // their wide rows once the main panel has the window to itself.
      await tester.tap(
        find.byKey(const ValueKey('panel-split-view-secondary')),
      );
      await tester.pumpAndSettle();

      try {
        await tester.tap(
          find.descendant(
            of: find.byType(InstanceSidebar),
            matching: find.text('Drafts'),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('draft-list-loading-skeleton')),
          findsOneWidget,
        );
        expect(
          tester
              .getSize(
                find.byKey(
                  const ValueKey('draft-list-loading-skeleton-content'),
                ),
              )
              .height,
          greaterThanOrEqualTo(
            tester
                    .getSize(
                      find.byKey(const ValueKey('draft-list-loading-skeleton')),
                    )
                    .height -
                36,
          ),
        );
        final skeletonRows = find.descendant(
          of: find.byKey(const ValueKey('draft-list-loading-skeleton')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ConstrainedBox &&
                widget.constraints.minHeight ==
                    DraftListView.wideRowMinimumHeight,
          ),
        );
        final skeletonRowCount = skeletonRows.evaluate().length;
        expect(skeletonRowCount, greaterThan(0));
        for (var index = 0; index < skeletonRowCount; index += 1) {
          expect(
            tester.getSize(skeletonRows.at(index)).height,
            greaterThanOrEqualTo(DraftListView.wideRowMinimumHeight),
          );
        }
        expect(find.bySemanticsLabel('Loading drafts'), findsOneWidget);

        gate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('draft-list-loading-skeleton')),
          findsNothing,
        );
        expect(find.byTooltip('Remove draft'), findsOneWidget);
        final draftRow = find.ancestor(
          of: find.byTooltip('Remove draft'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ConstrainedBox &&
                widget.constraints.minHeight ==
                    DraftListView.wideRowMinimumHeight,
          ),
        );
        expect(
          tester.getSize(draftRow.first).height,
          greaterThanOrEqualTo(DraftListView.wideRowMinimumHeight),
        );
      } finally {
        try {
          if (!gate.isCompleted) {
            gate.complete();
            await tester.pumpAndSettle();
          }
        } finally {
          semantics.dispose();
        }
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('supports keyboard removal and opening the draft row', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 844));
      final controller = ShellScope.read(
        tester.element(find.byType(MaterialApp)),
      );
      controller.openDrafts(_siteUrl);
      await tester.pumpAndSettle();

      final remove = find.byTooltip('Remove draft');
      final button = tester.widget<DButton>(
        find.ancestor(of: remove, matching: find.byType(DButton)),
      );
      expect(button.size, DButtonSize.small);
      final row = find.ancestor(
        of: remove,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ConstrainedBox &&
              widget.constraints.minHeight ==
                  DraftListView.compactRowMinimumHeight,
        ),
      );
      expect(
        tester.getSize(row.first).height,
        greaterThanOrEqualTo(DraftListView.compactRowMinimumHeight),
      );

      await _focusDraftAction(tester, remove);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(find.text('Remove draft?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getTopLeft(row.first) + const Offset(24, 24));
      await tester.pumpAndSettle();

      expect(find.byType(ComposerPanel), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('keeps compact skeletons at the compact row minimum', (
      tester,
    ) async {
      final gate = Completer<void>();
      await _pump(tester, size: const Size(390, 844), userDraftGate: gate);

      try {
        // The phone sidebar no longer lists Drafts; open the page directly.
        ShellScope.read(
          tester.element(find.byType(MaterialApp)),
        ).openDrafts(_siteUrl);
        await tester.pump();
        await tester.pump();

        final skeletonRows = find.descendant(
          of: find.byKey(const ValueKey('draft-list-loading-skeleton')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ConstrainedBox &&
                widget.constraints.minHeight ==
                    DraftListView.compactRowMinimumHeight,
          ),
        );
        final skeletonRowCount = skeletonRows.evaluate().length;
        expect(skeletonRowCount, greaterThan(0));
        for (var index = 0; index < skeletonRowCount; index += 1) {
          expect(
            tester.getSize(skeletonRows.at(index)).height,
            greaterThanOrEqualTo(DraftListView.compactRowMinimumHeight),
          );
        }

        gate.complete();
        await tester.pumpAndSettle();
      } finally {
        if (!gate.isCompleted) {
          gate.complete();
          await tester.pumpAndSettle();
        }
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('uses base-scale breakpoints for zoomed draft rows', (
      tester,
    ) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final gate = Completer<void>();

      try {
        await _pump(tester, size: const Size(1300, 900), userDraftGate: gate);
        final controller = ShellScope.read(
          tester.element(find.byType(MaterialApp)),
        );
        await controller.appSettings.setTextScale(AppTextScale.percent200);
        await tester.pump();
        controller.openDrafts(_siteUrl);
        expect(controller.destinationId, 'drafts');
        await tester.pump();
        await tester.pump();
        expect(find.byType(DraftListView), findsOneWidget);

        final skeletonRows = find.descendant(
          of: find.byKey(const ValueKey('draft-list-loading-skeleton')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ConstrainedBox &&
                widget.constraints.minHeight ==
                    DraftListView.compactRowMinimumHeight,
          ),
        );
        expect(skeletonRows, findsWidgets);
        expect(
          find.descendant(
            of: find.byType(DraftListView),
            matching: find.text('Drafts').hitTestable(),
          ),
          findsOneWidget,
        );

        gate.complete();
        await tester.pumpAndSettle();

        final draftRow = find.ancestor(
          of: find.byTooltip('Remove draft'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ConstrainedBox &&
                widget.constraints.minHeight ==
                    DraftListView.compactRowMinimumHeight,
          ),
        );
        expect(draftRow, findsOneWidget);
      } finally {
        try {
          if (!gate.isCompleted) {
            gate.complete();
            await tester.pumpAndSettle();
          }
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      }
    });

    testWidgets('announces a draft row as a button without its separator', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpList(
        tester,
        userDrafts: [
          UserDraft(
            key: 'new_topic',
            sequence: 4,
            createdAt: DateTime.now().subtract(const Duration(hours: 3)),
            data: const ComposerDraft(
              reply: 'A draft from another device',
              action: ComposerDraft.createTopicAction,
              title: 'Native drafts page',
              categoryId: 5,
            ),
          ),
        ],
      );
      final row = tester
          .getSemantics(find.bySemanticsLabel(RegExp('^Native drafts page')))
          .getSemanticsData();
      expect(
        row.label,
        'Native drafts page\nSupport\n3h\nA draft from another device',
      );
      expect(row.flagsCollection.isButton, isTrue);
      expect(row.hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
    });
  });

  group('draft-list boundaries', () {
    for (final explicitlyForget in [false, true]) {
      testWidgets(
        'reloads a mounted list after account rotation with forget=$explicitlyForget',
        (tester) async {
          final fixture = await _pumpList(tester);
          fixture.controller.lifecycle.invalidate(_siteUrl);
          if (explicitlyForget) fixture.controller.draftList.forget(_siteUrl);
          await tester.pump();
          await tester.pump();
          expect(fixture.api.userDraftRequests, [
            (siteUrl: _siteUrl, offset: 0, limit: 30),
            (siteUrl: _siteUrl, offset: 0, limit: 30),
          ]);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Remove draft'), findsOneWidget);
        },
      );
    }

    for (final fails in [false, true]) {
      testWidgets('keeps loaded rows on screen while a refresh '
          '${fails ? 'fails' : 'replaces them'}', (tester) async {
        final api = _RefreshDraftsApi([_draft]);
        final fixture = await _pumpList(tester, api: api);
        final drafts = fixture.controller.draftList;
        final site = fixture.controller.instances.firstWhere(
          (instance) => instance.url == _siteUrl,
        );
        final heldTitle = find.byWidgetPredicate(
          (widget) =>
              widget is TopicTitle &&
              widget.title == 'Native :sparkles: drafts page',
        );
        final freshTitle = find.byWidgetPredicate(
          (widget) => widget is TopicTitle && widget.title == 'Fresh draft',
        );
        expect(heldTitle, findsOneWidget);

        final response = api.response = Completer<UserDraftPage>();
        final refresh = drafts.load(site, refresh: true);
        await tester.pump();

        expect(api.userDraftRequests.last, (
          siteUrl: _siteUrl,
          offset: 0,
          limit: 30,
        ));
        expect(drafts.feedFor(_siteUrl).loading, isTrue);
        expect(
          find.byKey(const ValueKey('draft-list-loading-skeleton')),
          findsNothing,
        );
        expect(heldTitle, findsOneWidget);

        if (fails) {
          response.completeError(StateError('offline'));
        } else {
          response.complete(
            const UserDraftPage(
              drafts: [
                UserDraft(
                  key: 'topic_9',
                  sequence: 1,
                  data: ComposerDraft(reply: 'Fresh body'),
                  topicId: 9,
                  title: 'Fresh draft',
                ),
              ],
              rawItemCount: 1,
            ),
          );
        }
        await tester.pumpAndSettle();
        await refresh;

        if (fails) {
          expect(heldTitle, findsOneWidget);
          expect(
            find.text("Couldn't load drafts from meta.discourse.org."),
            findsOneWidget,
          );
          expect(find.text('Retry'), findsOneWidget);
          expect(find.text('Try again'), findsNothing);
        } else {
          expect(heldTitle, findsNothing);
          expect(freshTitle, findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('cancels a removal confirmed after its account expires', (
      tester,
    ) async {
      final fixture = await _pumpList(tester);
      await tester.tap(find.byTooltip('Remove draft'));
      await tester.pumpAndSettle();
      fixture.controller.lifecycle.invalidate(_siteUrl);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(fixture.api.userDraftsDeleted, isEmpty);
      expect(find.byTooltip('Remove draft'), findsOneWidget);
    });

    testWidgets('cancels a removal when the mounted list changes forums', (
      tester,
    ) async {
      final site = ValueNotifier(_siteUrl);
      addTearDown(site.dispose);
      final fixture = await _pumpList(tester, selectedSite: site);
      await tester.tap(find.byTooltip('Remove draft'));
      await tester.pumpAndSettle();
      site.value = 'https://team.discourse.org';
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(fixture.api.userDraftsDeleted, isEmpty);
      expect(find.byTooltip('Remove draft'), findsOneWidget);
    });

    testWidgets('builds only nearby rows and still reaches the next page', (
      tester,
    ) async {
      final fixture = await _pumpList(
        tester,
        userDrafts: [
          for (var index = 0; index < 60; index++)
            UserDraft(
              key: 'topic_$index',
              sequence: index,
              data: ComposerDraft(reply: 'Body $index'),
              topicId: index + 1,
              title: 'Draft $index',
            ),
        ],
      );
      expect(find.byTooltip('Remove draft').evaluate().length, lessThan(15));
      expect(find.text('Load more'), findsNothing);
      await tester.scrollUntilVisible(
        find.byWidgetPredicate(
          (widget) => widget is TopicTitle && widget.title == 'Draft 59',
        ),
        400,
        scrollable: find.byType(Scrollable),
      );
      expect(fixture.api.userDraftRequests, [
        (siteUrl: _siteUrl, offset: 0, limit: 30),
        (siteUrl: _siteUrl, offset: 30, limit: 30),
        (siteUrl: _siteUrl, offset: 60, limit: 30),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Retry requests the failed next Drafts page', (tester) async {
      final saved = [
        for (var index = 0; index < 31; index++)
          UserDraft(
            key: 'topic_$index',
            sequence: 1,
            data: ComposerDraft(reply: 'Body $index'),
            topicId: index + 1,
            title: 'Draft $index',
          ),
      ];
      final api = _RefreshDraftsApi(saved);
      final fixture = await _pumpList(tester, api: api, userDrafts: saved);
      final drafts = fixture.controller.draftList;
      final site = fixture.controller.instances.firstWhere(
        (instance) => instance.url == _siteUrl,
      );

      final response = api.response = Completer<UserDraftPage>();
      final more = drafts.load(site);
      await tester.pump();
      response.completeError(StateError('offline'));
      await more;
      await tester.pumpAndSettle();

      expect(api.userDraftRequests.map((request) => request.offset), [0, 30]);
      expect(
        find.text("Couldn't load more drafts from meta.discourse.org."),
        findsOneWidget,
      );
      expect(drafts.feedFor(_siteUrl).drafts, saved.take(30));

      api.response = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(api.userDraftRequests.map((request) => request.offset), [
        0,
        30,
        30,
      ]);
      expect(drafts.feedFor(_siteUrl).drafts, saved);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('mounting a cached full page preserves its continuation', (
      tester,
    ) async {
      final fixture = await _pumpList(
        tester,
        preloadDrafts: true,
        userDrafts: [
          for (var i = 0; i < 31; i++)
            UserDraft(
              key: 'topic_$i',
              sequence: 1,
              topicId: i + 1,
              title: 'Cached draft $i',
              data: const ComposerDraft(reply: 'Reply'),
            ),
        ],
      );
      expect(fixture.api.userDraftRequests, [
        (siteUrl: _siteUrl, offset: 0, limit: 30),
      ]);
      expect(fixture.controller.draftList.feedFor(_siteUrl).nextOffset, 30);
      expect(fixture.controller.draftList.feedFor(_siteUrl).hasMore, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('loads past an invalid full page without rendering fake rows', (
      tester,
    ) async {
      final draftApi = DiscourseApi(
        client: MockClient((request) async {
          final offset = int.parse(request.url.queryParameters['offset']!);
          return http.Response(
            jsonEncode({
              'drafts': offset == 0
                  ? List<Object?>.filled(30, null)
                  : [
                      {
                        'draft_key': 'topic_30',
                        'sequence': 1,
                        'topic_id': 30,
                        'title': 'The valid draft',
                        'data': {'reply': 'Still reachable'},
                      },
                    ],
            }),
            200,
          );
        }),
      );
      addTearDown(draftApi.close);
      final pages = await tester.runAsync(
        () async => <int, UserDraftPage>{
          for (final offset in [0, 30])
            offset: await draftApi.userDrafts(
              siteUrl: _siteUrl,
              apiKey: 'api-key',
              offset: offset,
              limit: 30,
            ),
        },
      );
      final requestedOffsets = <int>[];
      await _pumpList(
        tester,
        api: _ProjectedDraftsApi(pages!, requestedOffsets),
      );

      expect(find.text('No drafts yet'), findsNothing);
      expect(requestedOffsets, [0, 30]);
      expect(find.byTooltip('Remove draft'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is TopicTitle && widget.title == 'The valid draft',
        ),
        findsOneWidget,
      );
      expect(find.text('Still reachable'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits long category names beside compact draft actions', (
      tester,
    ) async {
      await _pumpList(
        tester,
        textScale: 2,
        categoryName: 'Support for administrators and community managers',
      );
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Remove draft'), findsOneWidget);
    });

    testWidgets('scrolls empty-state copy in a short window with large text', (
      tester,
    ) async {
      await _pumpList(
        tester,
        size: const Size(390, 180),
        textScale: 2,
        userDrafts: const [],
      );
      expect(tester.takeException(), isNull);
      final copy = find.text(
        'Replies and topics you start writing will appear here.',
      );
      await tester.scrollUntilVisible(
        copy,
        100,
        scrollable: find.byType(Scrollable),
      );
      expect(copy.hitTestable(), findsOneWidget);
    });
  });

  group('draft lifecycle', () {
    testWidgets('refreshes after another client changes the draft count', (
      tester,
    ) async {
      final fixture = await _pump(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(InstanceSidebar),
          matching: find.text('Drafts'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TopicTitle &&
              widget.title == 'Native :sparkles: drafts page',
        ),
        findsOneWidget,
      );
      expect(fixture.api.userDraftRequests, hasLength(1));

      fixture.api.userDraftList = const [];
      final tracker = FakeSiteTracker.built.single;
      expect(tracker.pluginChannelCallbacks, contains('/user-drafts/7'));
      tracker.deliverPluginMessage('/user-drafts/7', const {'draft_count': 0});
      await tester.pumpAndSettle();

      expect(find.text('No drafts yet'), findsOneWidget);
      expect(fixture.api.userDraftRequests, hasLength(2));
      final shell = ShellScope.read(tester.element(find.byType(DraftListView)));
      expect(shell.currentInstance?.user?.draftCount, 0);
      expect(shell.draftCountFor(_siteUrl), 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'count publication cannot queue a stale refresh behind a successor',
      (tester) async {
        final fixture = await _pumpList(tester);
        final shell = ShellScope.read(
          tester.element(find.byType(DraftListView)),
        );
        var rotated = false;
        Future<void>? successor;
        shell.addListener(() {
          if (rotated || shell.currentInstance?.user?.draftCount != 0) return;
          rotated = true;
          shell.lifecycle.invalidate(_siteUrl);
          successor = shell.draftList.load(shell.currentInstance!);
        });
        final tracker = FakeSiteTracker.built.lastWhere(
          (tracker) => tracker.siteUrl == _siteUrl && !tracker.disposed,
        );
        tracker.deliverPluginMessage('/user-drafts/7', const {
          'draft_count': 0,
        });
        await tester.pumpAndSettle();
        await successor;
        expect(rotated, isTrue);
        expect(fixture.api.userDraftRequests, hasLength(2));
        expect(shell.draftList.feedFor(_siteUrl).loaded, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final draftKey in [
      'new_topic',
      'new_topic_1789070000000',
      'new_topic_voice_7_1788170000000',
    ]) {
      testWidgets('edits, saves and discards the listed $draftKey draft', (
        tester,
      ) async {
        final draft = UserDraft(key: draftKey, sequence: 4, data: _draft.data);
        final fixture = await _pump(tester, userDrafts: [draft]);
        await tester.tap(
          find.descendant(
            of: find.byType(InstanceSidebar),
            matching: find.text('Drafts'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tapAt(
          tester.getTopLeft(find.byTooltip('Remove draft')) -
              const Offset(100, 0),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ComposerPanel), findsOneWidget);
        final shell = ShellScope.read(
          tester.element(find.byType(ComposerPanel)),
        );
        expect(
          shell.visibleComposer?.title.text,
          'Native :sparkles: drafts page',
        );
        expect(
          shell.visibleComposer?.text.text,
          'A draft :smiley: from another device',
        );
        expect(shell.visibleComposer?.draftSequence, 4);
        final composer = shell.visibleComposer!;
        expect(composer.target.draftKey, draftKey);
        expect(composer.categoryId, 5);
        expect(fixture.api.draftsRequested.single.draftKey, draftKey);

        composer.text.text = 'Updated draft from the native app';
        await tester.pump(ComposerController.draftDebounce);
        await tester.pumpAndSettle();
        expect(fixture.api.draftsSaved.single['draftKey'], draftKey);
        expect(fixture.api.draftsSaved.single['sequence'], 4);
        expect(
          fixture.api.draftsSaved.single['data'],
          contains('Updated draft from the native app'),
        );

        expect(await shell.discardComposer(composer), isNull);
        await tester.pumpAndSettle();
        expect(fixture.api.userDraftsDeleted.single.draftKey, draftKey);
        expect(fixture.api.userDraftsDeleted.single.sequence, 5);
        expect(shell.draftCountFor(_siteUrl), 0);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }

    testWidgets('posts a resumed topic using its original draft key', (
      tester,
    ) async {
      const draft = UserDraft(
        key: 'new_topic_1789070000000',
        sequence: 4,
        data: ComposerDraft(
          reply: 'A complete topic body from another device',
          action: ComposerDraft.createTopicAction,
          title: 'Ready to post from the native app',
          categoryId: 5,
        ),
      );
      final fixture = await _pump(tester, userDrafts: const [draft]);
      await tester.tap(find.byKey(TopicCreateButton.draftsButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('recent-draft-${draft.key}')));
      await tester.pumpAndSettle();

      final shell = ShellScope.read(tester.element(find.byType(ComposerPanel)));
      await shell.submitComposer();
      await tester.pumpAndSettle();

      expect(fixture.api.topicsCreated.single['draftKey'], draft.key);
      expect(fixture.api.topicsCreated.single['raw'], draft.data!.reply);
      expect(find.byType(ComposerPanel), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    for (final beforeResponse in [true, false]) {
      testWidgets(
        'removes only the draft when its count arrives ${beforeResponse ? 'before' : 'after'} the response',
        (tester) async {
          final gate = Completer<void>();
          final fixture = await _pump(
            tester,
            draftDeleteGate: gate,
            draftCount: 2,
            userDrafts: [
              _draft,
              UserDraft(key: 'new_topic_other', sequence: 1, data: _draft.data),
            ],
          );
          await tester.tap(
            find.descendant(
              of: find.byType(InstanceSidebar),
              matching: find.text('Drafts'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Remove draft').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Remove'));
          await tester.pump();
          if (!beforeResponse) {
            gate.complete();
            await tester.pumpAndSettle();
          }
          FakeSiteTracker.built.single.deliverPluginMessage(
            '/user-drafts/7',
            const {'draft_count': 1},
          );
          await tester.pump();
          expect(fixture.api.userDraftRequests, hasLength(1));
          if (beforeResponse) gate.complete();
          await tester.pumpAndSettle();
          expect(find.byTooltip('Remove draft'), findsOneWidget);
          expect(fixture.api.userDraftRequests, hasLength(1));
          final shell = ShellScope.read(
            tester.element(find.byType(DraftListView)),
          );
          expect(shell.draftCountFor(_siteUrl), 1);
          expect(
            shell.draftList.feedFor(_siteUrl).drafts.single.key,
            'new_topic_other',
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    testWidgets('removes a draft from the page and server count', (
      tester,
    ) async {
      final fixture = await _pump(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(InstanceSidebar),
          matching: find.text('Drafts'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Remove draft'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(find.text('No drafts yet'), findsOneWidget);
      expect(fixture.api.userDraftsDeleted, [
        (siteUrl: _siteUrl, draftKey: 'new_topic', sequence: 4),
      ]);
      final shell = ShellScope.read(tester.element(find.byType(DraftListView)));
      expect(shell.draftCountFor(_siteUrl), 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });
}

typedef _Fixture = ({FakeDiscourseApi api});

Future<_Fixture> _pump(
  WidgetTester tester, {
  bool withPlugins = false,
  Size size = const Size(1440, 900),
  int draftCount = 1,
  List<UserDraft> userDrafts = const [_draft],
  Completer<void>? userDraftGate,
  Completer<void>? draftDeleteGate,
}) async {
  installTestMediaPipeline(
    client: MockClient((_) async => http.Response('', 404)),
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final site = instance('meta.discourse.org').copyWith(
    user: DiscourseUser(
      id: 7,
      username: 'reader',
      draftCount: draftCount,
      canCreateTopic: true,
      sidebarShowCountOfNewItems: true,
    ),
  );
  final api = FakeDiscourseApi(
    user: site.user,
    totals: const NotificationTotals(),
    userDraftList: userDrafts,
    userDraftGate: userDraftGate,
    draftDeleteGate: draftDeleteGate,
    categoryList: const [
      TopicCategory(id: 5, name: 'Support', color: '0088CC'),
    ],
    feeds: const {'/latest.json': []},
    creatableFeedPaths: const {'/latest.json'},
    emojisBySite: {
      _siteUrl: const [
        SiteEmoji(name: 'sparkles', url: '/images/emoji/sparkles.png'),
        SiteEmoji(name: 'smiley', url: '/images/emoji/smiley.png'),
      ],
    },
  );
  final authenticator = FakeAuthenticator()..keys[_siteUrl] = 'api-key';
  await tester.pumpWidget(
    DiscourseApp(
      pluginManifest: withPlugins ? bundledPluginManifest : corePluginManifest,
      store: FakeInstanceStore([site]),
      api: api,
      authenticator: authenticator,
      drafts: FakeDraftStore(),
      forumTabs: FakeForumTabStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
      initialRootMode: ShellRootMode.forum,
    ),
  );
  await tester.pumpAndSettle();
  return (api: api);
}

Future<void> _focusDraftAction(WidgetTester tester, Finder action) async {
  final inkWell = find.descendant(of: action, matching: find.byType(InkWell));
  expect(inkWell, findsOneWidget);
  final focusChild = find
      .descendant(of: inkWell, matching: find.byType(MouseRegion))
      .first;
  final focus = Focus.of(tester.element(focusChild));
  focus.requestFocus();
  await tester.pumpAndSettle();
  expect(focus.hasPrimaryFocus, isTrue);
}

Future<({ShellController controller, FakeDiscourseApi api})> _pumpList(
  WidgetTester tester, {
  Size size = const Size(390, 600),
  double textScale = 1,
  bool dark = false,
  GlobalKey? captureKey,
  String categoryName = 'Support',
  List<UserDraft> userDrafts = const [_draft],
  ValueNotifier<String>? selectedSite,
  FakeDiscourseApi? api,
  bool preloadDrafts = false,
}) async {
  installTestMediaPipeline(
    client: MockClient((_) async => http.Response('', 404)),
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final sites = [
    for (final host in ['meta.discourse.org', 'team.discourse.org'])
      instance(host).copyWith(
        user: DiscourseUser(
          id: 7,
          username: 'reader',
          draftCount: userDrafts.length,
        ),
      ),
  ];
  api ??= FakeDiscourseApi(
    user: sites.first.user,
    userDraftList: userDrafts,
    categoryList: [TopicCategory(id: 5, name: categoryName, color: '0088CC')],
    feeds: const {'/latest.json': []},
  );
  final authenticator = FakeAuthenticator();
  for (final site in sites) {
    authenticator.keys[site.url] = 'api-key';
  }
  final controller = ShellController(
    instanceStore: FakeInstanceStore(sites),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    updateStore: FakeUpdateStore(),
  );
  addTearDown(controller.dispose);
  await controller.load();
  if (preloadDrafts) {
    await controller.draftList.load(sites.first);
  }
  await tester.pumpWidget(
    ShellScope(
      controller: controller,
      child: MaterialApp(
        theme: captureKey == null
            ? (dark ? AppTheme.dark : AppTheme.light)
            : (dark ? AppTheme.dark : AppTheme.light).copyWith(
                textTheme: (dark ? AppTheme.dark : AppTheme.light).textTheme
                    .apply(fontFamily: 'DraftHeaderReview'),
              ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: captureKey,
            child: ColoredBox(
              color:
                  (dark ? AppTheme.dark : AppTheme.light).colorScheme.surface,
              child: selectedSite == null
                  ? const DraftListView(siteUrl: _siteUrl)
                  : ValueListenableBuilder<String>(
                      valueListenable: selectedSite,
                      builder: (context, siteUrl, _) =>
                          DraftListView(siteUrl: siteUrl),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (controller: controller, api: api);
}

class _RefreshDraftsApi extends FakeDiscourseApi {
  _RefreshDraftsApi(List<UserDraft> drafts)
    : super(
        user: const DiscourseUser(id: 7, username: 'reader'),
        userDraftList: drafts,
        feeds: const {'/latest.json': []},
      );

  Completer<UserDraftPage>? response;

  @override
  Future<UserDraftPage> userDrafts({
    required String siteUrl,
    required String apiKey,
    String? clientId,
    int offset = 0,
    int limit = 30,
  }) {
    if (response case final response?) {
      userDraftRequests.add((siteUrl: siteUrl, offset: offset, limit: limit));
      return response.future;
    }
    return super.userDrafts(
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
      offset: offset,
      limit: limit,
    );
  }
}

class _ProjectedDraftsApi extends FakeDiscourseApi {
  _ProjectedDraftsApi(this.pages, this.offsets)
    : super(
        user: const DiscourseUser(id: 7, username: 'reader'),
        feeds: const {'/latest.json': []},
      );

  final Map<int, UserDraftPage> pages;
  final List<int> offsets;

  @override
  Future<UserDraftPage> userDrafts({
    required String siteUrl,
    required String apiKey,
    int offset = 0,
    int limit = 30,
    String? clientId,
  }) async {
    offsets.add(offset);
    return pages[offset]!;
  }
}
