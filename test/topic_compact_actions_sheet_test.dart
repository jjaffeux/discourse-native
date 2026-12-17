import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/post_flag.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugins/assign/assignment.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_actions.dart';
import 'package:discourse_native/src/shell/topic_inbox_header.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _mobile = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});
const _foot = 34.0;
final _tools = find.byType(TopicHeaderTools);
final _more = find.byKey(const ValueKey('topic-more-actions'));
final _menu = find.byType(DDropdownMenuContent);
Finder get _menuSheet =>
    find.ancestor(of: _menu, matching: find.byType(DSheetContent)).first;

void main() => topicCompactActionsSheetTests();

void topicCompactActionsSheetTests({
  bool native = false,
  Future<void> Function(WidgetTester tester, String name)? onCapture,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('org.discourse.native/notification_opens'),
          (_) async => null,
        );
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(entry['family'] as String);
      for (final face
          in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(face['asset'] as String));
      }
      await loader.load();
    }
  });
  testWidgets(
    'the floating topic toolbar shows the assignee at 18 and lists them',
    (tester) async {
      await _openCompact(tester, assigned: true, canAssign: false);
      final assignment = find.descendant(
        of: _tools,
        matching: find.byKey(const Key('assign-topic-header')),
      );
      final avatar = find.descendant(
        of: assignment,
        matching: find.byType(DAvatar),
      );
      expect(tester.getSize(avatar), const Size.square(18));
      expect(find.byTooltip('Assigned to sam'), findsOneWidget);
      await tester.tap(assignment);
      await tester.pumpAndSettle();
      expect(find.text('Assigned topic to').hitTestable(), findsOneWidget);
      expect(find.text('@sam').hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('assign-topic-change')), findsNothing);
    },
    variant: native ? TargetPlatformVariant.only(TargetPlatform.iOS) : _mobile,
  );

  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 740), 2.0),
  ]) {
    testWidgets(
      'topic saves in place and reminder, bell and assignment open sheets at ${size.width} $scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final (shell, api) = await _openCompact(
          tester,
          size: size,
          assigned: true,
        );
        final reader = shell.currentContent;
        final bookmark = find.byKey(
          const ValueKey('topic-header-bookmark-button'),
        );
        await tester.tap(bookmark);
        await tester.pumpAndSettle();
        expect(api.createdBookmarks, hasLength(1));
        expect(find.byType(DSheetContent), findsOneWidget);
        final remind = find.widgetWithText(DButton, 'Remind me');
        expect(remind.hitTestable(), findsOneWidget);
        await tester.tap(remind);
        await tester.pumpAndSettle();
        final sheet = find.byType(DSheetContent).last;
        expect(tester.widget<DSheetContent>(sheet).side, DSheetSide.bottom);
        expect(
          tester.widget<DSheetContent>(sheet).variant,
          DSheetVariant.adaptiveMenu,
        );
        await _capture(tester, 'bookmark-${size.width.toInt()}-$scale', size);
        expect(find.text('Edit bookmark'), findsOneWidget);
        expect(find.byTooltip('Close'), findsNothing);
        expect(tester.widget<DSheetContent>(sheet).initiallyExpanded, isTrue);
        final note = find.descendant(
          of: sheet,
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(note).focusNode.hasPrimaryFocus,
          isTrue,
        );
        await tester.tap(
          scale > 1.5
              ? find.byTooltip('Cancel')
              : find.widgetWithText(DButton, 'Cancel'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit bookmark'), findsNothing);
        expect(api.updatedBookmarks, isEmpty);
        expect(find.byType(DSheetContent), findsOneWidget);

        final bell = find.byKey(
          const ValueKey('topic-header-notification-button'),
        );
        await tester.tap(bell);
        await tester.pumpAndSettle();
        expect(tester.widget<DSheetContent>(sheet).side, DSheetSide.bottom);
        expect(
          tester.widget<DSheetContent>(sheet).variant,
          DSheetVariant.adaptiveMenu,
        );
        expect(find.text('Watching').hitTestable(), findsOneWidget);
        await _capture(tester, 'bell-${size.width.toInt()}-$scale', size);
        await tester.tap(find.text('Watching'));
        await tester.pumpAndSettle();
        expect(api.topicNotificationLevelsUpdated, [
          (topicId: 7, notificationLevel: TopicNotificationLevel.watching),
        ]);
        expect(find.byType(DDropdownMenuContent), findsNothing);
        expect(find.byType(DSheetContent), findsOneWidget);
        await tester.tap(bell);
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(20, 100));
        await tester.pumpAndSettle();
        expect(find.byType(DDropdownMenuContent), findsNothing);

        // Assigning has its own part of the pill, which lists every
        // assignment with a way to give each to someone else or take it back.
        final shortcut = find.descendant(
          of: _tools,
          matching: find.byKey(const Key('assign-topic-header')),
        );
        await tester.tap(shortcut);
        await tester.pumpAndSettle();
        expect(
          tester.widget<DSheetContent>(find.byType(DSheetContent).last).variant,
          DSheetVariant.adaptiveMenu,
        );
        final change = find.byKey(const Key('assign-topic-change'));
        expect(change.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const Key('assign-topic-remove')).hitTestable(),
          findsOneWidget,
        );
        // Both round, the filter size a phone draws 36 before the sheet's
        // zoom.
        final changeSize = tester.getSize(change);
        expect(changeSize.width, changeSize.height);
        expect(
          tester.getSize(find.byKey(const Key('assign-topic-remove'))),
          changeSize,
        );
        await _capture(tester, 'assign-${size.width.toInt()}-$scale', size);
        await tester.tap(change);
        await tester.pumpAndSettle();
        // The list is put away and the picker opens on its field.
        expect(find.text('Assigned topic to'), findsNothing);
        expect(find.text('Reassign topic to…'), findsOneWidget);
        Navigator.of(tester.element(find.text('Reassign topic to…'))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsOneWidget);
        expect(shell.currentContent, reader);

        // The same trigger can reopen, and its sheet belongs to the reader.
        await tester.tap(_more);
        await tester.pumpAndSettle();
        expect(_menu, findsOneWidget);
        shell.closeTopic();
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: native
          ? TargetPlatformVariant.only(TargetPlatform.iOS)
          : _mobile,
    );
  }
  testWidgets(
    'compact topic actions retain menu geometry in each theme and text scale',
    (tester) async {
      for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
        for (final (size, scale) in [
          (const Size(390, 844), 1.0),
          (const Size(320, 740), 2.0),
        ]) {
          if (native) {
            expect(ui.ImageFilter.isShaderFilterSupported, isTrue);
          }
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final (shell, _) = await _openCompact(tester, size: size, mode: mode);
          final reader = shell.currentContent;
          final scroll = tester
              .widget<CustomScrollView>(
                find
                    .descendant(
                      of: find.byType(TopicView),
                      matching: find.byType(CustomScrollView),
                    )
                    .first,
              )
              .controller!;
          final offset = scroll.offset;
          expect(
            find.byKey(const ValueKey('topic-header-taxonomy')).hitTestable(),
            findsNothing,
          );
          expect(
            find.descendant(
              of: _tools,
              matching: find.byType(TopicBookmarkButton),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: _tools,
              matching: find.byType(TopicNotificationLevelButton),
            ),
            findsOneWidget,
          );
          // Assigning is a part of the pill; one actions button stands for
          // staff's tools.
          expect(
            find.descendant(
              of: _tools,
              matching: find.byKey(const Key('assign-topic-header')),
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('topic-status-button')),
            findsNothing,
          );
          expect(_more.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(_more).right,
            lessThanOrEqualTo(size.width - DSpacing.sm),
          );
          tester.widget<DButton>(_more).focusNode!.requestFocus();
          await tester.pump();
          await tester.tap(_more);
          await tester.pumpAndSettle();
          expect(
            tester.widget<DSheetContent>(_menuSheet).variant,
            DSheetVariant.adaptiveMenu,
          );
          expect(
            tester.widget<DDropdownMenuContent>(_menu).padding,
            const EdgeInsets.fromLTRB(8, 0, 8, 8),
          );
          await tester.drag(
            find.byKey(const ValueKey('sheet-drag-handle')).last,
            const Offset(0, -600),
          );
          await tester.pumpAndSettle();
          final bounds = tester.getRect(_menuSheet);
          expect(bounds.left, 0);
          expect(bounds.right, size.width);
          expect(bounds.bottom, size.height);
          expect(
            find.descendant(of: _menuSheet, matching: find.byType(DSheetTitle)),
            findsNothing,
          );
          // Anyone's commands, then staff's, a rule between the groups,
          // every row stacked on the one before.
          const rule = 'rule';
          final children = tester.widget<DDropdownMenuContent>(_menu).children;
          expect(
            [
              for (final child in children)
                child is DDropdownMenuSeparator
                    ? rule
                    : (child.key! as ValueKey<String>).value,
            ],
            [
              'topic-share-action',
              'topic-flag-button',
              'topic-mark-unread',
              rule,
              'topic-status-closed',
              'topic-status-archived',
            ],
          );
          final rows = find.descendant(
            of: _menu,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DDropdownMenuItem ||
                  widget is DDropdownMenuSeparator,
            ),
          );
          expect(rows, findsNWidgets(children.length));
          double? previousBottom;
          for (var index = 0; index < children.length; index++) {
            final rect = tester.getRect(rows.at(index));
            if (previousBottom != null) {
              expect(rect.top, closeTo(previousBottom, .01));
            }
            previousBottom = rect.bottom;
          }
          for (var index = 0; index < children.length; index++) {
            if (children[index] is! DDropdownMenuItem) continue;
            await tester.ensureVisible(rows.at(index));
            await tester.pumpAndSettle();
            expect(rows.at(index).hitTestable(), findsOneWidget);
            final row = tester.getRect(rows.at(index));
            expect(row.left, closeTo(bounds.left + 8, .001));
            expect(row.right, closeTo(bounds.right - 8, .001));
          }
          for (final label in [
            'Share topic',
            'Flag topic',
            'Mark unread',
            'Close topic',
            'Archive topic',
          ]) {
            expect(
              find.descendant(of: _menu, matching: find.text(label)),
              findsOneWidget,
            );
          }
          expect(
            find.descendant(of: _menu, matching: find.byType(DButtonGroup)),
            findsNothing,
          );
          final semantics = tester.ensureSemantics();
          expect(
            tester.getSemantics(find.text('Share topic')).label,
            'Share topic',
          );
          semantics.dispose();
          final platform = Theme.of(tester.element(_menu)).platform;
          await _capture(
            tester,
            '${platform.name}-${mode.name}-${size.width.toInt()}-${scale.toInt()}x',
            size,
          );
          await onCapture?.call(
            tester,
            '${platform.name}-${mode.name}-${size.width.toInt()}-${scale.toInt()}x',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_menu, findsNothing);
          expect(shell.currentContent, same(reader));
          expect(scroll.offset, offset);
          expect(tester.widget<DButton>(_more).focusNode!.hasFocus, isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
    variant: native ? TargetPlatformVariant.only(TargetPlatform.iOS) : _mobile,
  );
  testWidgets(
    'compact moderation sits in the actions sheet and applies the selected command',
    (tester) async {
      final (shell, api) = await _openCompact(tester);
      final reader = shell.currentContent;
      expect(find.byKey(const ValueKey('topic-status-button')), findsNothing);
      await tester.tap(_more);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DSheetContent>(_menuSheet).variant,
        DSheetVariant.adaptiveMenu,
      );
      // Staff's tools share the actions sheet, past a rule after anyone's.
      expect(find.text('Share topic'), findsOneWidget);
      expect(
        tester.getRect(find.text('Close topic')).top,
        greaterThan(
          tester.getRect(find.byType(DDropdownMenuSeparator).last).bottom,
        ),
      );
      expect(find.text('Close topic').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Close topic'));
      await tester.pumpAndSettle();
      expect(_menu, findsNothing);
      expect(shell.currentContent, same(reader));
      expect(shell.currentTopic!.closed, isTrue);
      expect(api.topicStatusesUpdated, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: native ? TargetPlatformVariant.only(TargetPlatform.iOS) : _mobile,
  );
}

Future<(ShellController, FakeDiscourseApi)> _openCompact(
  WidgetTester tester, {
  Size size = phone,
  AppThemeMode mode = AppThemeMode.dark,
  bool assigned = false,
  bool canAssign = true,
}) async {
  const user = DiscourseUser(id: 9, username: 'moderator', staff: true);
  final api = FakeDiscourseApi(
    user: user,
    feeds: const {
      '/latest.json': [
        Topic(id: 7, title: 'A long community discussion', slug: 'discussion'),
      ],
    },
    categoryPostActionCatalog: const SitePostActionCatalog(
      topicFlags: [
        PostFlagType(
          id: 3,
          nameKey: 'off_topic',
          name: 'Off-Topic',
          description: '',
          appliesTo: ['Topic'],
        ),
      ],
    ),
    topics: {
      7: topicPayload(
        id: 7,
        title: 'A long community discussion',
        canCreatePost: true,
        canCloseTopic: true,
        canArchiveTopic: true,
        canFlagTopic: true,
        topicActions: const [PostActionSummary(id: 3, canAct: true)],
        tags: const [
          TopicTag(id: 1, name: 'design'),
          TopicTag(id: 2, name: 'mobile'),
        ],
        plugins: PluginData.none.withValue(
          assignmentsDataKey,
          Assignments(
            canAssign: canAssign,
            direct: assigned
                ? const Assignment(
                    assignee: AssignmentUser(username: 'sam', name: 'Sam'),
                  )
                : null,
          ),
        ),
        posts: [
          for (var id = 1; id <= 50; id++)
            Post(
              id: id,
              postNumber: id,
              username: 'reader',
              createdAt: DateTime.utc(2026, 9, 1, 0, id),
              cooked:
                  '<p>Post $id discusses mobile navigation, reading and the community.</p>',
            ),
        ],
      ),
    },
  );
  await pumpShell(
    tester,
    size,
    instances: [instance('meta.discourse.org').copyWith(user: user)],
    api: api,
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
  );
  tester.view.padding = const FakeViewPadding(top: 44, bottom: _foot);
  tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: _foot);
  final shell = ShellScope.read(
    tester.element(find.byKey(const ValueKey('topic-card-7'))),
  );
  shell.openTopicPost(siteUrl: _site, topicId: 7, postNumber: 4);
  await tester.pumpAndSettle();
  await shell.forumSettings.setThemeMode(_site, mode);
  await shell.forumSettings.setShared(
    shell.forumSettings.shared.copyWith(
      font: ForumFont.lato,
      interfaceFont: ForumFont.lato,
    ),
  );
  await tester.pumpAndSettle();
  expect(_tools.hitTestable(), findsOneWidget);
  return (shell, api);
}

Future<void> _capture(WidgetTester tester, String name, Size size) async {
  const directory = String.fromEnvironment('TOPIC_COMPACT_CAPTURE_DIR');
  if (directory.isEmpty) return;
  final bytes = await captureTopicCompactSheet(tester, size);
  await tester.runAsync(() async {
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png').writeAsBytes(bytes);
  });
}

Future<List<int>> captureTopicCompactSheet(
  WidgetTester tester,
  Size size,
) async {
  return (await tester.runAsync(() async {
    RenderObject root = tester.renderObject(find.byType(DSheetContent).last);
    while (root.parent != null) {
      root = root.parent!;
    }
    final builder = ui.SceneBuilder();
    (root as RenderView).debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(size.width.toInt(), size.height.toInt());
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return bytes.buffer.asUint8List().toList();
    } finally {
      image.dispose();
      scene.dispose();
    }
  }))!;
}
