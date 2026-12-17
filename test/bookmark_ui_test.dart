import 'dart:async';
import 'dart:io';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/bookmark_reminder_store.dart';
import 'package:discourse_native/src/data/site_preference_keys.dart';
import 'package:discourse_native/src/data/write_failure.dart';

import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/foundation/timezone_environment.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_theme_presets.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/bookmark_ui.dart';
import 'package:discourse_native/src/shell/post_actions.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Fault injection at shared_preferences' platform boundary is test-only.
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/bundled_plugins.dart';
import 'support/fakes.dart';
import 'support/phone_sheet.dart';
import 'support/view_capture.dart';

const _site = 'https://meta.example';
const _lastCustomKey = 'bookmark.last-custom.https%3A%2F%2Fmeta.example.reader';
const _post = Post(
  id: 12,
  postNumber: 2,
  username: 'sam',
  cooked: '<p>Post body</p>',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TimezoneEnvironment.instance.ensureDatabase();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    if (Platform.environment['PRESENTATION_POLISH_RENDER_DIR'] == null) return;
    await (FontLoader(
      'Lato',
    )..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))).load();
  });

  final capturePath = Platform.environment['PRESENTATION_POLISH_RENDER_DIR'];
  final phoneNow = DateTime.utc(2026, 12, 16, 19, 31);

  Future<FakeDiscourseApi> openPhoneEditor(WidgetTester tester) {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    tester.view.physicalSize = ios
        ? const Size(430, 932)
        : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    addTearDown(tester.view.reset);
    return _openEditor(
      tester,
      now: phoneNow,
      platform: defaultTargetPlatform,
      theme: ios
          ? AppTheme.fromPalette(
              forumThemePresets
                  .firstWhere((theme) => theme.id == 'solarized')
                  .resolve(Brightness.dark),
              fontFamily: capturePath == null ? null : 'Lato',
            )
          : null,
    );
  }

  testWidgets(
    'phone bookmark editor opens expanded with Note focused and Save pinned',
    (tester) async {
      final platform = defaultTargetPlatform;
      final api = await openPhoneEditor(tester);
      final sheet = phoneSheet('Edit bookmark');
      final top = tester.getTopLeft(sheet).dy;
      expect(top, inInclusiveRange(59, 90));
      final note = find.byType(EditableText).first;
      expect(
        tester.widget<EditableText>(note).focusNode.hasPrimaryFocus,
        isTrue,
      );
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('After you are notified'), findsNothing);
      final save = find.widgetWithText(DButton, 'Save');
      expect(save.hitTestable(), findsOneWidget);
      expect(
        find.ancestor(of: save, matching: find.byType(SingleChildScrollView)),
        findsNothing,
      );
      await captureTestView(
        tester,
        'bookmark-expanded-${platform.name}',
        directory: capturePath,
      );
      final inset = platform == TargetPlatform.iOS ? 346.0 : 300.0;
      await raiseKeyboard(tester, inset: inset);
      await captureTestView(
        tester,
        'bookmark-focused-${platform.name}',
        directory: capturePath,
      );
      expect(tester.getTopLeft(sheet).dy, closeTo(top, 1));
      expect(
        tester.getRect(save).bottom,
        lessThanOrEqualTo(tester.view.physicalSize.height - inset),
      );
      expect(note.hitTestable(), findsOneWidget);
      final before = tester.getRect(save);
      final body = find
          .descendant(
            of: find.byType(DSheetContent),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      final scrollable = find
          .descendant(of: body, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(save), before);
      expect(save.hitTestable(), findsOneWidget);

      position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.enterText(note, 'Follow up after the meeting');
      await tester.pumpAndSettle();
      final tomorrow = find.widgetWithText(DToggle, 'Tomorrow');
      await tester.ensureVisible(tomorrow);
      await tester.tap(tomorrow);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(sheet).dy, closeTo(top, 1));
      expect(tester.widget<DToggle>(tomorrow).pressed, isTrue);
      expect(find.text('After you are notified'), findsOneWidget);
      final instant = DateTime.utc(2026, 12, 17, 7);
      expect(
        find.text(
          formatBookmarkReminder(
            tester.element(sheet),
            instant,
            'Europe/Paris',
          ),
        ),
        findsOneWidget,
      );
      await captureTestView(
        tester,
        'bookmark-selected-${platform.name}',
        directory: capturePath,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.updatedBookmarks.single.name, 'Follow up after the meeting');
      expect(api.updatedBookmarks.single.reminderAt, instant);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'phone editor can save a note above the keyboard at 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2026, 12, 16, 19, 31),
        platform: defaultTargetPlatform,
      );
      await raiseKeyboard(tester, inset: 150);
      await raiseKeyboard(tester, inset: 300);
      await captureTestView(
        tester,
        'bookmark-large-${defaultTargetPlatform.name}',
        directory: Platform.environment['PRESENTATION_POLISH_RENDER_DIR'],
      );
      final note = find.byType(EditableText);
      expect(note.hitTestable(), findsOneWidget);
      tester.testTextInput.enterText('Read this later');
      await tester.pumpAndSettle();
      final save = find.widgetWithText(DButton, 'Save');
      expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(340));
      expect(find.byTooltip('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.updatedBookmarks.single.name, 'Read this later');
      expect(api.updatedBookmarks.single.reminderAt, isNull);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'phone editor previews and saves a duration without a separate Set action',
    (tester) async {
      final platform = defaultTargetPlatform;
      final api = await openPhoneEditor(tester);
      await raiseKeyboard(
        tester,
        inset: platform == TargetPlatform.iOS ? 346 : 300,
      );
      await tester.enterText(find.byType(EditableText), 'Check replies');
      final duration = find.widgetWithText(DToggle, 'Duration');
      await tester.ensureVisible(duration);
      await tester.tap(duration);
      await tester.pumpAndSettle();
      final input = find.byType(EditableText).last;
      final amount = tester.widget<EditableText>(input);
      expect(amount.keyboardType, TextInputType.number);
      expect(amount.focusNode.hasPrimaryFocus, isTrue);
      expect(
        amount.controller.selection.textInside(amount.controller.text),
        '1',
      );
      expect(find.text('day'), findsOneWidget);
      final save = find.widgetWithText(DButton, 'Save');
      await tester.enterText(input, '0');
      await tester.pumpAndSettle();
      expect(tester.widget<DButton>(save).onPressed, isNull);
      expect(find.text('Enter a whole number from 1 to 3650.'), findsOneWidget);
      expect(
        tester
            .widget<DToggle>(find.widgetWithText(DToggle, 'No reminder'))
            .pressed,
        isFalse,
      );
      await tester.enterText(input, '3');
      await tester.pumpAndSettle();
      expect(find.text('days'), findsOneWidget);
      final expected = phoneNow.add(const Duration(days: 3));
      final preview = formatBookmarkReminder(
        tester.element(save),
        expected,
        'Europe/Paris',
      );
      expect(find.text(preview), findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      await captureTestView(
        tester,
        'bookmark-duration-${platform.name}',
        directory: capturePath,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.updatedBookmarks.single.name, 'Check replies');
      expect(api.updatedBookmarks.single.reminderAt, expected);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'switching away from an invalid duration discards its error and draft',
    (tester) async {
      final api = await openPhoneEditor(tester);
      final duration = find.widgetWithText(DToggle, 'Duration');
      await tester.ensureVisible(duration);
      await tester.tap(duration);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).last, '0');
      await tester.pumpAndSettle();
      final save = find.widgetWithText(DButton, 'Save');
      expect(tester.widget<DButton>(save).onPressed, isNull);
      final tomorrow = find.widgetWithText(DToggle, 'Tomorrow');
      await tester.ensureVisible(tomorrow);
      await tester.tap(tomorrow);
      await tester.pumpAndSettle();
      expect(tester.widget<DToggle>(duration).pressed, isFalse);
      expect(find.byType(EditableText), findsOneWidget);
      expect(find.byType(DFieldError), findsNothing);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(
        api.updatedBookmarks.single.reminderAt,
        DateTime.utc(2026, 12, 17, 7),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'phone editor preserves the reply preference with or without a reminder',
    (tester) async {
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2026, 12, 16, 19, 31),
        platform: TargetPlatform.iOS,
      );
      final reply = find.widgetWithText(
        DSwitchTile,
        'Remove bookmark after I reply',
      );
      await tester.ensureVisible(reply);
      await tester.tap(reply);
      await tester.pumpAndSettle();
      final tomorrow = find.widgetWithText(DToggle, 'Tomorrow');
      await tester.ensureVisible(tomorrow);
      await tester.tap(tomorrow);
      await tester.pumpAndSettle();
      expect(reply, findsNothing);
      final preference = find.byType(DSelect<BookmarkAutoDeletePreference>);
      expect(
        find.descendant(
          of: preference,
          matching: find.text('Remove bookmark after I reply'),
        ),
        findsOneWidget,
      );
      final clear = find.widgetWithText(DToggle, 'No reminder');
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(tester.widget<DSwitchTile>(reply).value, isTrue);
      await _saveEditor(tester);
      final update = api.updatedBookmarks.single;
      expect(update.reminderAt, isNull);
      expect(
        update.autoDeletePreference,
        BookmarkAutoDeletePreference.onOwnerReply,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'phone editor protects an unscheduled bookmark from accidental deletion',
    (tester) async {
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2026, 12, 16, 19, 31),
        platform: TargetPlatform.iOS,
      );
      await tester.enterText(find.byType(EditableText), 'Keep this draft');
      final remove = find.byTooltip('Delete bookmark');
      expect(remove.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(remove).right,
        lessThan(tester.getRect(find.widgetWithText(DButton, 'Cancel')).left),
      );
      await tester.tap(remove);
      await tester.pumpAndSettle();
      final confirm = phoneSheet('Delete bookmark?');
      expect(confirm, findsOneWidget);
      await tester.tap(
        find.descendant(of: confirm, matching: find.text('Cancel')),
      );
      await tester.pumpAndSettle();
      expect(api.deletedBookmarks, isEmpty);
      expect(find.text('Keep this draft'), findsOneWidget);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: confirm, matching: find.text('Delete')),
      );
      await tester.pumpAndSettle();
      expect(api.deletedBookmarks, [81]);
      expect(phoneSheet('Edit bookmark'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'production bookmark relative reminders fit narrow and wide layouts at 200% text',
    (tester) async {
      for (final width in [320.0, 1000.0]) {
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        final (controller, api) = await _controller();
        addTearDown(controller.dispose);
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          _postActionsHost(
            controller,
            platform: defaultTargetPlatform,
            post: _post,
            height: defaultTargetPlatform == TargetPlatform.macOS ? 200 : 650,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('post-more-actions-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Bookmark'));
        await tester.pumpAndSettle();
        if (defaultTargetPlatform != TargetPlatform.macOS) {
          await tester.tap(find.widgetWithText(DButton, 'Remind me'));
        } else {
          await tester.tap(find.text('More options'));
        }
        await tester.pumpAndSettle();
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final mobile = defaultTargetPlatform != TargetPlatform.macOS;
        final earliest = DateTime.now().toUtc().add(const Duration(hours: 3));
        if (mobile) {
          final duration = find.widgetWithText(DToggle, 'Duration');
          await tester.ensureVisible(duration);
          await tester.tap(duration);
          await tester.pumpAndSettle();
          expect(tester.widget<DToggle>(duration).pressed, isTrue);
          expect(find.widgetWithText(DButton, 'Set'), findsNothing);
        }
        final amount = find.byWidgetPredicate(
          (widget) =>
              widget is DInput && widget.keyboardType == TextInputType.number,
        );
        await tester.ensureVisible(amount);
        await tester.pumpAndSettle();
        final unit = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == 'DSelect<_RelativeUnit>',
        );
        final set = find.widgetWithText(DButton, 'Set');
        final bounds = tester.getRect(find.byType(Form));
        for (final control in [amount, unit, if (!mobile) set]) {
          await tester.ensureVisible(control);
          await tester.pumpAndSettle();
          final rect = tester.getRect(control);
          expect(rect.left, greaterThanOrEqualTo(bounds.left));
          expect(rect.right, lessThanOrEqualTo(bounds.right));
          expect(control.hitTestable(), findsOneWidget);
        }
        if (width == 1000) {
          expect(
            tester.getRect(amount).right,
            lessThan(tester.getRect(unit).left),
          );
          if (!mobile) {
            expect(
              tester.getRect(unit).right,
              lessThan(tester.getRect(set).left),
            );
          }
          expect(
            tester.getRect(amount).bottom,
            closeTo(tester.getRect(unit).bottom, 1),
          );
        }
        await tester.enterText(amount, '3');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(unit);
        await tester.pumpAndSettle();
        await tester.tap(unit);
        await tester.pumpAndSettle();
        await tester.tap(find.text('hours').last);
        await tester.pumpAndSettle();
        if (!mobile) {
          await tester.ensureVisible(set);
          await tester.pumpAndSettle();
          await tester.tap(set);
          await tester.pumpAndSettle();
        }
        final latest = DateTime.now().toUtc().add(const Duration(hours: 3));
        await _scrollEditorToEnd(tester, 'Save');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(api.updatedBookmarks, hasLength(1));
        final reminder = api.updatedBookmarks.single.reminderAt!;
        expect(reminder.isBefore(earliest), isFalse);
        expect(reminder.isAfter(latest), isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'footer bookmark opens quick-create and saves editor changes once',
    (tester) async {
      final (controller, api) = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _postActionsHost(
          controller,
          platform: TargetPlatform.macOS,
          post: _post,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('post-more-actions-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Bookmark'));
      await tester.pumpAndSettle();

      expect(api.createdBookmarks, hasLength(1));
      expect(find.text('Bookmarked!'), findsOneWidget);
      expect(find.text('In 2 hours'), findsOneWidget);
      expect(find.text('More options'), findsOneWidget);

      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();

      expect(find.text('Times use Europe/Paris.'), findsOneWidget);
      await tester.enterText(find.byType(DInput).first, 'Follow up');
      await tester.tap(find.text('Tomorrow').last);
      await _scrollEditorToEnd(tester, 'Save');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(api.updatedBookmarks, hasLength(1));
      expect(api.updatedBookmarks.single.name, 'Follow up');
      expect(api.updatedBookmarks.single.reminderAt, isNotNull);
    },
  );

  testWidgets('touch long-press exposes the same bookmark action', (
    tester,
  ) async {
    final (controller, api) = await _controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _postActionsHost(
        controller,
        platform: TargetPlatform.android,
        post: _post,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Post body'));
    await tester.pumpAndSettle();
    expect(find.text('Bookmark'), findsOneWidget);

    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    expect(api.createdBookmarks, hasLength(1));
    expect(find.text('Saved'), findsOneWidget);
  });

  testWidgets('large text keeps both saved post actions reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (controller, api) = await _controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _postActionsHost(
        controller,
        platform: TargetPlatform.android,
        post: _post,
        height: 600,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bookmark this post'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(
      find.widgetWithText(DButton, 'Remind me').hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(DButton, 'Undo'));
    await tester.pumpAndSettle();
    expect(api.deletedBookmarks, [1000]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone footer saves in place and Remind me opens the sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (controller, api) = await _controller(
      topic: topicPayload(
        id: 7,
        title: 'Getting optical size right',
        canCreatePost: true,
        posts: const [
          Post(
            id: 12,
            postNumber: 2,
            username: 'samira',
            cooked:
                '<p>Worth trying the caption cut at actual size. At 12 pt '
                'the wider spacing does more for readability than adding weight.</p>'
                '<p>I left the two settings side by side in my test file. '
                'The difference is easiest to see on a phone.</p>',
            likeCount: 4,
            canLike: true,
          ),
          Post(
            id: 13,
            postNumber: 3,
            username: 'jules',
            cooked:
                '<p>The spacing difference shows up immediately in the menu labels.</p>',
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller, TargetPlatform.iOS, const TopicView()),
    );
    await tester.pumpAndSettle();
    final path = Platform.environment['PRESENTATION_POLISH_RENDER_DIR'];
    final bookmark = find.byKey(
      const ValueKey(('post-footer-action', 2, 'Bookmark')),
    );
    await tester.tap(bookmark);
    await tester.pumpAndSettle();
    expect(api.createdBookmarks, hasLength(1));
    expect(find.text('Saved'), findsOneWidget);
    final first = find.byKey(
      const ValueKey(('post-footer-action', 2, 'Bookmarked')),
    );
    expect(
      tester.getBottomLeft(first).dy,
      lessThan(tester.getTopLeft(find.text('Saved')).dy),
    );
    expect(
      tester.getBottomLeft(find.text('Saved')).dy,
      lessThan(tester.getTopLeft(find.text('jules')).dy),
    );
    await captureTestView(tester, 'bookmark-in-place', directory: path);
    expect(find.byType(DSheetContent), findsNothing);
    await tester.tap(find.widgetWithText(DButton, 'Undo'));
    await tester.pumpAndSettle();
    expect(api.deletedBookmarks, [1000]);

    await tester.tap(bookmark);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DButton, 'Remind me'));
    await tester.pumpAndSettle();
    expectPhoneSheet(tester, title: 'Edit bookmark');
    await captureTestView(tester, 'bookmark-reminder-sheet', directory: path);
    final tomorrow = find.text('Tomorrow');
    await tester.ensureVisible(tomorrow);
    await tester.tap(tomorrow);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(DInput).first, 'Compare at 12 pt');
    await _saveEditor(tester);

    expect(api.createdBookmarks, hasLength(2));
    expect(api.updatedBookmarks.single.bookmarkId, 1001);
    expect(api.updatedBookmarks.single.name, 'Compare at 12 pt');
    expect(api.updatedBookmarks.single.reminderAt, isNotNull);
    expect(find.byType(DSheetContent), findsNothing);
    final notice = find.byType(BookmarkSavedNotice);
    expect(find.text('Compare at 12 pt'), findsOneWidget);
    final date = formatBookmarkReminder(
      tester.element(notice),
      api.updatedBookmarks.single.reminderAt!,
      'Europe/Paris',
    );
    expect(find.text(date), findsOneWidget);
    expect(find.widgetWithText(DButton, 'Remind me'), findsNothing);
    await captureTestView(tester, 'bookmark-with-reminder', directory: path);
    await tester.tap(find.widgetWithText(DButton, 'Edit'));
    await tester.pumpAndSettle();
    expectPhoneSheet(tester, title: 'Edit bookmark');
    final note = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(note.focusNode.hasPrimaryFocus, isTrue);
    expect(note.controller.text, 'Compare at 12 pt');
    expect(
      note.controller.selection,
      TextSelection.collapsed(offset: note.controller.text.length),
    );
    expect(
      tester.widget<DToggle>(find.widgetWithText(DToggle, 'Tomorrow')).pressed,
      isTrue,
    );
    await tester.enterText(find.byType(EditableText).first, 'Discard this');
    await tester.tap(find.widgetWithText(DButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(phoneSheet('Edit bookmark'), findsNothing);
    expect(api.updatedBookmarks, hasLength(1));
    expect(find.text('Compare at 12 pt'), findsOneWidget);
  });

  testWidgets('phone bookmark failure leaves the reader usable and retryable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (controller, api) = await _controller();
    addTearDown(controller.dispose);
    api.configuredWriteFailure = const WriteException(WriteFailure.rateLimited);
    await tester.pumpWidget(
      _host(
        controller,
        defaultTargetPlatform,
        Builder(
          builder: (context) => DButton(
            onPressed: () => unawaited(
              showPostBookmarkMenu(
                context: context,
                controller: controller,
                siteUrl: _site,
                topicId: 7,
                post: controller.store.read<Post>(_site, _post.id) ?? _post,
              ),
            ),
            label: const Text('Open bookmark'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open bookmark'));
    await tester.pumpAndSettle();
    expect(find.byType(DSheetContent), findsNothing);
    expect(find.text(api.configuredWriteFailure!.message), findsOneWidget);
    expect(api.createdBookmarks, isEmpty);

    api.configuredWriteFailure = null;
    await tester.tap(find.text('Open bookmark'));
    await tester.pumpAndSettle();
    expect(api.createdBookmarks, hasLength(1));
    expect(find.byType(DSheetContent), findsNothing);
    await tester.tap(find.widgetWithText(DButton, 'Remind me'));
    await tester.pumpAndSettle();
    expectPhoneSheet(tester, title: 'Edit bookmark');

    final tomorrow = find.text('Tomorrow');
    await tester.ensureVisible(tomorrow);
    await tester.tap(tomorrow);
    await tester.pumpAndSettle();
    await _saveEditor(tester);
    expect(api.updatedBookmarks.single.reminderAt, isNotNull);
    expect(phoneSheet('Bookmark post'), findsNothing);
    expect(find.text('Reminder set'), findsOneWidget);

    await tester.tap(find.text('Open bookmark'));
    await tester.pumpAndSettle();
    expect(find.text('Change reminder'), findsOneWidget);
    final clear = find.text('Clear reminder');
    expect(clear.hitTestable(), findsOneWidget);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(api.updatedBookmarks, hasLength(2));
    expect(api.updatedBookmarks.last.reminderAt, isNull);
    expect(find.text('Reminder cleared'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a phone confirms deleting a reminder in its sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (controller, api) = await _controller();
    addTearDown(controller.dispose);
    final reminded = _post.copyWith(
      bookmark: Bookmark(
        id: 81,
        bookmarkableId: 12,
        bookmarkableType: 'Post',
        postNumber: 2,
        reminderAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    await tester.pumpWidget(
      _host(
        controller,
        TargetPlatform.iOS,
        Builder(
          builder: (context) => DButton(
            onPressed: () => unawaited(
              showPostBookmarkMenu(
                context: context,
                controller: controller,
                siteUrl: _site,
                topicId: 7,
                post: reminded,
              ),
            ),
            label: const Text('Open bookmark'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open bookmark'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('sheet-drag-handle')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete bookmark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete bookmark'));
    await tester.pumpAndSettle();

    expectPhoneSheet(tester, title: 'Delete bookmark?');
    expect(
      find.descendant(
        of: phoneSheet('Delete bookmark?'),
        matching: find.text('This also removes its scheduled reminder.'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: phoneSheet('Delete bookmark?'),
        matching: find.widgetWithText(DButton, 'Delete'),
      ),
    );
    await tester.pumpAndSettle();
    expect(phoneSheet('Delete bookmark?'), findsNothing);
    expect(api.deletedBookmarks, [81]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a saved bookmark is available in More actions', (tester) async {
    final (controller, _) = await _controller();
    addTearDown(controller.dispose);
    const bookmarkedPost = Post(
      id: 12,
      postNumber: 2,
      username: 'sam',
      cooked: '<p>Post body</p>',
      bookmark: Bookmark(
        id: 81,
        bookmarkableId: 12,
        bookmarkableType: 'Post',
        postNumber: 2,
      ),
    );
    await tester.pumpWidget(
      _postActionsHost(
        controller,
        platform: TargetPlatform.macOS,
        post: bookmarkedPost,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Edit this post bookmark'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('post-more-actions-2')));
    await tester.pumpAndSettle();
    final action = find.widgetWithText(DDropdownMenuItem, 'Bookmarked');
    expect(action, findsOneWidget);
    final icon = tester.widget<DIcon>(
      find.descendant(of: action, matching: find.byType(DIcon)),
    );
    expect(icon.icon, DIcons.bookmark);
    expect(icon.color, Theme.of(tester.element(action)).colorScheme.primary);
  });

  testWidgets('editor prefill is local and cancel discards it', (tester) async {
    final (controller, api) = await _controller();
    addTearDown(controller.dispose);
    const bookmark = Bookmark(
      id: 81,
      bookmarkableId: 12,
      bookmarkableType: 'Post',
      postNumber: 2,
      name: 'Original note',
    );
    await tester.pumpWidget(
      _host(
        controller,
        TargetPlatform.macOS,
        Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(
              showBookmarkEditor(
                context: context,
                controller: controller.bookmarkTarget(BookmarkTargetType.post),
                siteUrl: _site,
                topicId: 7,
                bookmark: bookmark,
              ),
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    expect(find.text('Original note'), findsOneWidget);

    await tester.enterText(find.byType(DInput).first, 'Changed locally');
    await _scrollEditorToEnd(tester, 'Cancel');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(api.updatedBookmarks, isEmpty);
  });

  for (final editPreference in [false, true]) {
    testWidgets(
      'editor preserves an unchanged expired reminder for ${editPreference ? 'auto-delete' : 'note'} edits',
      (tester) async {
        final reminder = DateTime.utc(2026, 4, 14, 8);
        final api = await _openEditor(
          tester,
          now: DateTime.utc(2026, 4, 15, 12),
          reminder: reminder,
        );
        if (editPreference) {
          final preference = find.byType(DSelect<BookmarkAutoDeletePreference>);
          await tester.ensureVisible(preference);
          await tester.tap(preference);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete once I reply').last);
          await tester.pumpAndSettle();
        } else {
          await tester.enterText(find.byType(DInput).first, 'Updated note');
        }
        await _saveEditor(tester);
        expect(api.updatedBookmarks, hasLength(1));
        final update = api.updatedBookmarks.single;
        expect(update.reminderAt, reminder);
        expect(update.name, editPreference ? null : 'Updated note');
        expect(
          update.autoDeletePreference,
          editPreference
              ? BookmarkAutoDeletePreference.onOwnerReply
              : BookmarkAutoDeletePreference.never,
        );
        expect(find.text('Save'), findsNothing);
      },
    );
  }

  testWidgets('editor preserves a reminder that expires while open', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 4, 15, 12);
    final reminder = now.add(const Duration(minutes: 1));
    final api = await _openEditor(
      tester,
      now: now,
      clock: () => now,
      reminder: reminder,
    );
    now = reminder;
    await tester.enterText(find.byType(DInput).first, 'Updated after expiry');
    await _saveEditor(tester);
    expect(api.updatedBookmarks.single.reminderAt, reminder);
    expect(api.updatedBookmarks.single.name, 'Updated after expiry');
    expect(find.text('Save'), findsNothing);
  });

  testWidgets(
    'editor preserves a stored normalized March 1 beyond the maximum',
    (tester) async {
      final reminder = DateTime.utc(2034, 3, 1, 12);
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2024, 2, 29, 12),
        reminder: reminder,
        timezone: 'Etc/UTC',
      );
      await _saveEditor(tester);
      expect(api.updatedBookmarks.single.reminderAt, reminder);
      expect(find.text('Save'), findsNothing);
    },
  );

  testWidgets('editor rejects a changed reminder that expires while open', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 4, 15, 12);
    final api = await _openEditor(
      tester,
      now: now,
      clock: () => now,
      reminder: now.subtract(const Duration(days: 1)),
    );
    await tester.ensureVisible(find.text('Tomorrow'));
    await tester.tap(find.text('Tomorrow'));
    now = now.add(const Duration(days: 3));
    await _saveEditor(tester);
    expect(api.updatedBookmarks, isEmpty);
    expect(find.text('Choose a reminder in the future.'), findsOneWidget);
  });

  for (final clear in [false, true]) {
    testWidgets(
      'editor ${clear ? 'clears' : 'reschedules'} an expired reminder',
      (tester) async {
        final now = DateTime.utc(2026, 4, 15, 12);
        final reminder = now.subtract(const Duration(days: 1));
        final api = await _openEditor(tester, now: now, reminder: reminder);
        final choice = find.text(clear ? 'No reminder' : 'Tomorrow');
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await _saveEditor(tester);
        expect(api.updatedBookmarks, hasLength(1));
        final updatedReminder = api.updatedBookmarks.single.reminderAt;
        if (clear) {
          expect(updatedReminder, isNull);
        } else {
          expect(updatedReminder!.isAfter(now), isTrue);
          expect(updatedReminder, isNot(reminder));
        }
        expect(find.text('Save'), findsNothing);
      },
    );
  }

  testWidgets(
    'editor opens and saves with a wrong-typed last custom preference',
    (tester) async {
      const malformed = <String>['private reminder suggestion'];
      SharedPreferences.setMockInitialValues({_lastCustomKey: malformed});
      final reminder = DateTime.utc(2026, 4, 17, 8);
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2026, 4, 15, 12),
        reminder: reminder,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Last custom time'), findsNothing);
      expect(find.text('Tomorrow'), findsOneWidget);
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
      expect(preferences.get(_lastCustomKey), malformed);
      await _saveEditor(tester);
      expect(tester.takeException(), isNull);
      expect(api.updatedBookmarks.single.reminderAt, reminder);
      expect(find.text('Open editor'), findsOneWidget);
    },
  );

  for (final throwsError in [true, false]) {
    testWidgets(
      'custom reminder stays usable when preference write ${throwsError ? 'throws' : 'is rejected'}',
      (tester) async {
        final now = DateTime.utc(2026, 4, 15, 12);
        final api = await _openEditor(tester, now: now);
        final preferences = _FailingBookmarkPreferences(
          throwsError: throwsError,
        );
        SharedPreferencesStorePlatform.instance = preferences;
        await _openCustomPicker(tester);
        await _confirmPicker(tester);
        expect(preferences.writes, 0);
        expect(find.text('Last custom time'), findsOneWidget);
        await tester.ensureVisible(find.text('No reminder'));
        await tester.tap(find.text('No reminder'));
        await tester.pump();
        await tester.ensureVisible(find.text('Last custom time'));
        await tester.tap(find.text('Last custom time'));
        await tester.pump();
        await _saveEditor(tester);
        expect(preferences.writes, 1);
        expect(tester.takeException(), isNull);
        expect(
          api.updatedBookmarks.single.reminderAt,
          now.add(const Duration(hours: 1)),
        );
        expect(find.text('Open editor'), findsOneWidget);
        final cached = await SharedPreferences.getInstance();
        await cached.reload();
        expect(cached.containsKey(_lastCustomKey), isFalse);
      },
    );
  }

  testWidgets('custom picker clamps a past reminder to the account day', (
    tester,
  ) async {
    final api = await _openEditor(
      tester,
      now: DateTime.utc(2026, 4, 15, 8),
      reminder: DateTime.utc(2026, 4, 14, 10),
    );

    await _openCustomPicker(tester);
    final picker = tester.widget<DDatePickerInput>(
      find.byType(DDatePickerInput),
    );
    expect(picker.initialValue, DCalendarDate(2026, 4, 15));
    expect(picker.startMonth, DCalendarDate(2026, 4, 15));
    expect(
      tester.widget<DTimeInput>(find.byType(DTimeInput)).initialValue,
      const DTimeValue(hour: 12, minute: 0),
    );
    await _confirmPicker(tester);
    expect(api.updatedBookmarks, isEmpty);
    await _saveEditor(tester);

    expect(
      api.updatedBookmarks.single.reminderAt,
      DateTime.utc(2026, 4, 15, 10),
    );
  });

  for (final scenario in [
    (
      label: 'a future reminder on the previous account day',
      timezone: 'America/Los_Angeles',
      now: DateTime.utc(2026, 1, 2, 0, 30),
      reminder: DateTime.utc(2026, 1, 2, 1, 30),
      day: DateTime(2026, 1, 1),
      hour: 17,
    ),
    (
      label: 'a new reminder on the previous account day',
      timezone: 'America/Los_Angeles',
      now: DateTime.utc(2026, 1, 2, 0, 30),
      reminder: null,
      day: DateTime(2026, 1, 1),
      hour: 17,
    ),
    (
      label: 'a future reminder on the next account day',
      timezone: 'Pacific/Kiritimati',
      now: DateTime.utc(2026, 1, 1, 23, 30),
      reminder: DateTime.utc(2026, 1, 2, 0, 30),
      day: DateTime(2026, 1, 2),
      hour: 14,
    ),
  ]) {
    testWidgets('custom picker uses ${scenario.label}', (tester) async {
      final environment = TimezoneEnvironment.instance;
      final originalDeviceTimezone = environment.deviceTimezone;
      environment.setDeviceTimezone('Etc/UTC');
      addTearDown(() => environment.setDeviceTimezone(originalDeviceTimezone));
      final api = await _openEditor(
        tester,
        now: scenario.now,
        reminder: scenario.reminder,
        timezone: scenario.timezone,
      );

      await _openCustomPicker(tester);
      final picker = tester.widget<DDatePickerInput>(
        find.byType(DDatePickerInput),
      );
      expect(picker.initialValue, DCalendarDate.fromDateTime(scenario.day));
      expect(picker.startMonth, DCalendarDate.fromDateTime(scenario.day));
      expect(
        tester.widget<DDatePickerInput>(find.byType(DDatePickerInput)).today,
        DCalendarDate.fromDateTime(scenario.day),
      );
      expect(
        picker.endMonth,
        DCalendarDate(
          scenario.day.year + 10,
          scenario.day.month,
          scenario.day.day,
        ),
      );
      expect(
        tester.widget<DTimeInput>(find.byType(DTimeInput)).initialValue,
        DTimeValue(hour: scenario.hour, minute: 30),
      );
      await _confirmPicker(tester);
      await _saveEditor(tester);

      expect(
        api.updatedBookmarks.single.reminderAt,
        scenario.now.add(const Duration(hours: 1)),
      );
    });
  }

  testWidgets('custom picker clamps a reminder beyond its upper bound', (
    tester,
  ) async {
    final api = await _openEditor(
      tester,
      now: DateTime.utc(2026, 4, 15, 12),
      reminder: DateTime.utc(2046, 4, 15, 8),
      timezone: 'Asia/Kolkata',
    );

    await _openCustomPicker(tester);
    final picker = tester.widget<DDatePickerInput>(
      find.byType(DDatePickerInput),
    );
    expect(picker.initialValue, DCalendarDate(2036, 4, 15));
    expect(picker.initialValue, picker.endMonth);
    expect(
      tester.widget<DTimeInput>(find.byType(DTimeInput)).initialValue,
      const DTimeValue(hour: 13, minute: 30),
    );
    await _confirmPicker(tester);
    await _saveEditor(tester);

    expect(
      api.updatedBookmarks.single.reminderAt,
      DateTime.utc(2036, 4, 15, 8),
    );
  });

  testWidgets('cancel keeps the original reminder and remembered custom time', (
    tester,
  ) async {
    const store = BookmarkReminderStore();
    final lastCustom = DateTime.utc(2026, 4, 20, 10);
    final reminder = DateTime.utc(2026, 4, 17, 8);
    await store.write(_site, 'reader', lastCustom);
    final api = await _openEditor(
      tester,
      now: DateTime.utc(2026, 4, 15, 12),
      reminder: reminder,
    );
    await _openCustomPicker(tester);
    await _enterPickerDate(tester, DateTime(2026, 4, 18));
    await tester.enterText(
      find.descendant(
        of: find.byType(DTimeInput),
        matching: find.byType(TextField),
      ),
      '15:45',
    );
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();

    expect(find.byType(DDatePickerInput), findsNothing);
    expect(await store.read(_site, 'reader'), lastCustom);
    expect(api.updatedBookmarks, isEmpty);
    await _saveEditor(tester);
    expect(api.updatedBookmarks.single.reminderAt, reminder);
  });

  testWidgets(
    'phone custom reminder keeps both fields together at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final now = DateTime.utc(2026, 4, 15, 12);
      final api = await _openEditor(
        tester,
        now: now,
        platform: defaultTargetPlatform,
      );
      await _openCustomPicker(tester);
      expectPhoneSheet(tester, title: 'Custom date and time');
      expect(find.byType(DDatePickerInput), findsOneWidget);
      final time = find.byType(DTimeInput);
      await tester.ensureVisible(time);
      await tester.tap(time);
      await tester.pumpAndSettle();

      final timeSheet = phoneSheet('Time');
      expect(timeSheet, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: timeSheet,
          matching: find.widgetWithText(DButton, 'Apply'),
        ),
      );
      await tester.pumpAndSettle();
      expect(phoneSheet('Custom date and time'), findsOneWidget);
      await _confirmPicker(tester);
      expect(api.updatedBookmarks, isEmpty);
      expect(await const BookmarkReminderStore().read(_site, 'reader'), isNull);
      await _saveEditor(tester);
      expect(
        api.updatedBookmarks.single.reminderAt,
        now.add(const Duration(hours: 1)),
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final scenario in [
    (
      label: 'rejects a DST gap without changing the reminder',
      now: DateTime.utc(2026, 3, 28),
      reminder: DateTime.utc(2026, 3, 28, 1, 30),
      date: DateTime(2026, 3, 29),
      expected: null,
    ),
    (
      label: 'converts a valid time across the spring DST change',
      now: DateTime.utc(2026, 3, 28),
      reminder: DateTime.utc(2026, 3, 28, 2, 30),
      date: DateTime(2026, 3, 29),
      expected: DateTime.utc(2026, 3, 29, 1, 30),
    ),
    (
      label: 'resolves a DST overlap deterministically',
      now: DateTime.utc(2026, 10, 24),
      reminder: DateTime.utc(2026, 10, 24, 0, 30),
      date: DateTime(2026, 10, 25),
      expected: DateTime.utc(2026, 10, 25, 1, 30),
    ),
  ]) {
    testWidgets('custom picker ${scenario.label}', (tester) async {
      final api = await _openEditor(
        tester,
        now: scenario.now,
        reminder: scenario.reminder,
      );
      await _openCustomPicker(tester);
      await _enterPickerDate(tester, scenario.date);
      if (scenario.expected == null) {
        expect(
          find.text(
            'That local time does not exist because of daylight saving time.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<DButton>(
                find.byKey(const ValueKey('bookmark-picker-apply')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
      } else {
        await _confirmPicker(tester);
      }
      expect(await const BookmarkReminderStore().read(_site, 'reader'), isNull);
      expect(api.updatedBookmarks, isEmpty);
      await _saveEditor(tester);
      expect(
        await const BookmarkReminderStore().read(_site, 'reader'),
        scenario.expected,
      );
      expect(
        api.updatedBookmarks.single.reminderAt,
        scenario.expected ?? scenario.reminder,
      );
    });
  }

  testWidgets(
    'custom picker keeps instant validation: Choose a reminder in the future.',
    (tester) async {
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2026, 4, 15, 12),
        reminder: DateTime.utc(2026, 4, 15, 12, 0, 30),
      );
      await _openCustomPicker(tester);
      expect(
        tester
            .widget<DButton>(
              find.byKey(const ValueKey('bookmark-picker-apply')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Choose a reminder in the future.'), findsOneWidget);
      expect(api.updatedBookmarks, isEmpty);
    },
  );

  testWidgets(
    'bookmark save enforces the ten-year boundary across each civil date',
    (tester) async {
      for (final scenario in [
        (
          label: 'leap-day exact boundary',
          now: DateTime.utc(2024, 2, 29, 12),
          reminder: DateTime.utc(2034, 2, 28, 12),
          valid: true,
        ),
        (
          label: 'leap-day one minute beyond boundary',
          now: DateTime.utc(2024, 2, 29, 12),
          reminder: DateTime.utc(2034, 2, 28, 12, 1),
          valid: false,
        ),
        (
          label: 'ordinary exact boundary',
          now: DateTime.utc(2026, 4, 15, 12),
          reminder: DateTime.utc(2036, 4, 15, 12),
          valid: true,
        ),
        (
          label: 'ordinary one minute beyond boundary',
          now: DateTime.utc(2026, 4, 15, 12),
          reminder: DateTime.utc(2036, 4, 15, 12, 1),
          valid: false,
        ),
      ]) {
        final api = await _openEditor(
          tester,
          now: scenario.now,
          reminder: scenario.reminder.add(const Duration(seconds: 30)),
          timezone: 'Etc/UTC',
        );
        await _openCustomPicker(tester);
        if (scenario.valid) {
          await _confirmPicker(tester);
          await _saveEditor(tester);
          expect(
            api.updatedBookmarks.single.reminderAt,
            scenario.reminder,
            reason: scenario.label,
          );
          expect(find.text('Save'), findsNothing);
        } else {
          expect(api.updatedBookmarks, isEmpty);
          expect(
            find.text('Choose a reminder no more than 10 years away.'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'bookmark picker shows the maximum date in each reader timezone',
    (tester) async {
      for (final scenario in [
        (
          label: 'UTC leap day',
          zone: 'Etc/UTC',
          now: DateTime.utc(2024, 2, 29, 12),
          lastDay: DateTime(2034, 2, 28),
        ),
        (
          label: 'previous reader day from UTC leap day',
          zone: 'America/Los_Angeles',
          now: DateTime.utc(2024, 2, 29, 0, 30),
          lastDay: DateTime(2034, 2, 27),
        ),
        (
          label: 'next reader day from UTC February 28',
          zone: 'Pacific/Kiritimati',
          now: DateTime.utc(2024, 2, 28, 23, 30),
          lastDay: DateTime(2034, 3, 1),
        ),
        (
          label: 'ten-year daylight saving offset change',
          zone: 'Europe/Paris',
          now: DateTime.utc(2026, 3, 29, 22, 30),
          lastDay: DateTime(2036, 3, 29),
        ),
      ]) {
        await _openEditor(tester, now: scenario.now, timezone: scenario.zone);
        await _openCustomPicker(tester);
        final picker = tester.widget<DDatePickerInput>(
          find.byType(DDatePickerInput),
        );
        expect(
          picker.endMonth,
          DCalendarDate.fromDateTime(scenario.lastDay),
          reason: scenario.label,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'custom picker permits a valid next reader day at the UTC maximum',
    (tester) async {
      final maximum = DateTime.utc(2034, 2, 28, 23, 30);
      final api = await _openEditor(
        tester,
        now: DateTime.utc(2024, 2, 28, 23, 30),
        reminder: maximum,
        timezone: 'Pacific/Kiritimati',
      );
      await _openCustomPicker(tester);
      final picker = tester.widget<DDatePickerInput>(
        find.byType(DDatePickerInput),
      );
      expect(picker.initialValue, DCalendarDate(2034, 3, 1));
      expect(picker.endMonth, DCalendarDate(2034, 3, 1));
      expect(
        tester.widget<DTimeInput>(find.byType(DTimeInput)).initialValue,
        const DTimeValue(hour: 13, minute: 30),
      );
      await _confirmPicker(tester);
      await _saveEditor(tester);
      expect(api.updatedBookmarks.single.reminderAt, maximum);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('grouped topic bookmarks are ordered by post number', (
    tester,
  ) async {
    const later = Bookmark(
      id: 83,
      bookmarkableId: 14,
      bookmarkableType: 'Post',
      postNumber: 4,
      name: 'Later',
    );
    const earlier = Bookmark(
      id: 82,
      bookmarkableId: 13,
      bookmarkableType: 'Post',
      postNumber: 3,
      name: 'Earlier',
    );
    final topic = _topic(bookmarks: const [later, earlier]);
    final (controller, _) = await _controller(topic: topic);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        controller,
        TargetPlatform.macOS,
        Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(
              showTopicBookmarkMenu(
                context: context,
                controller: controller,
                siteUrl: _site,
                topic: topic.detail,
              ),
            ),
            child: const Text('Manage bookmarks'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Manage bookmarks'));
    await tester.pumpAndSettle();

    expect(find.text('Post #3'), findsOneWidget);
    expect(find.text('Post #4'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Post #3')).dy,
      lessThan(tester.getTopLeft(find.text('Post #4')).dy),
    );
    expect(find.text('Delete all bookmarks'), findsOneWidget);
  });
}

final class _FailingBookmarkPreferences extends InMemorySharedPreferencesStore {
  _FailingBookmarkPreferences({required this.throwsError}) : super.empty();

  final bool throwsError;
  int writes = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final ownedKey = BookmarkReminderStore.preferences.keyFor(
      const SitePreferenceIdentity.account(_site, 'reader'),
    );
    if (key != 'flutter.$ownedKey') {
      return super.setValue(valueType, key, value);
    }
    writes++;
    if (throwsError) throw PlatformException(code: 'unavailable');
    return false;
  }
}

final class _BookmarkUiApi extends FakeDiscourseApi {
  _BookmarkUiApi({
    required super.user,
    required super.feeds,
    required super.topics,
    required super.siteConfigs,
    required super.bookmarkList,
  });

  WriteException? configuredWriteFailure;

  @override
  WriteException? get writeFailure => configuredWriteFailure;
}

Future<(ShellController, _BookmarkUiApi)> _controller({
  TopicPayload? topic,
  String timezone = 'Europe/Paris',
}) async {
  final payload = topic ?? _topic();
  final user = DiscourseUser(username: 'reader', timezone: timezone);
  final api = _BookmarkUiApi(
    user: user,
    feeds: const {
      '/latest.json': [Topic(id: 7, title: 'Topic', slug: 'topic')],
    },
    topics: {7: payload},
    siteConfigs: const {_site: SiteConfig.unknown()},
    bookmarkList: const [],
  );
  final authenticator = FakeAuthenticator()..keys[_site] = 'api-key';
  final controller = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.example').copyWith(user: user),
    ]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    plugins: installedPlugins,
  );
  await controller.load();
  controller.pushContent(
    ContentRoute.topic(topicId: 7, slug: 'topic', title: 'Topic'),
  );
  await controller.loadTopic(7, 'topic');
  return (controller, api);
}

TopicPayload _topic({List<Bookmark> bookmarks = const []}) => (
  detail: TopicDetail(
    id: 7,
    title: 'Topic',
    stream: const [12],
    postsCount: 1,
    canCreatePost: true,
    bookmarks: bookmarks,
  ),
  posts: const [_post],
);

Widget _postActionsHost(
  ShellController controller, {
  required TargetPlatform platform,
  required Post post,
  double height = 120,
}) => _host(
  controller,
  platform,
  ConstrainedBox(
    // Accommodate the final Button touch targets in both action rows.
    constraints: BoxConstraints(
      minWidth: 240,
      maxWidth: 240,
      minHeight: height,
    ),
    child: PostActions(
      siteUrl: _site,
      post: post,
      persistent: true,
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Post body'),
          PostActionsFooter(child: SizedBox.shrink()),
        ],
      ),
    ),
  ),
);

Widget _host(
  ShellController controller,
  TargetPlatform platform,
  Widget child, {
  ThemeData? theme,
}) => ShellScope(
  controller: controller,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (_, child) => DTouchTargets(child: DToaster(child: child!)),
    theme:
        (theme ??
                AppTheme.forBrightness(
                  Brightness.light,
                  fontFamily:
                      Platform.environment['PRESENTATION_POLISH_RENDER_DIR'] ==
                          null
                      ? null
                      : 'Lato',
                ))
            .copyWith(platform: platform),
    home: Builder(
      builder: (context) => Scaffold(
        backgroundColor: Theme.of(context).shell.content,
        body: Center(child: child),
      ),
    ),
  ),
);

Future<void> _scrollEditorToEnd(WidgetTester tester, String action) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  final button = find.text(action);
  await tester.ensureVisible(button);
  await tester.pump();
  expect(button.hitTestable(), findsOneWidget);
}

Future<FakeDiscourseApi> _openEditor(
  WidgetTester tester, {
  required DateTime now,
  DateTime Function()? clock,
  DateTime? reminder,
  String timezone = 'Europe/Paris',
  TargetPlatform platform = TargetPlatform.macOS,
  ThemeData? theme,
}) async {
  final bookmark = Bookmark(
    id: 81,
    bookmarkableId: 12,
    bookmarkableType: 'Post',
    postNumber: 2,
    reminderAt: reminder,
    autoDeletePreference: BookmarkAutoDeletePreference.never,
  );
  final (controller, api) = await _controller(
    topic: _topic(bookmarks: [bookmark]),
    timezone: timezone,
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    _host(
      controller,
      platform,
      Builder(
        builder: (context) => DButton(
          onPressed: () => unawaited(
            showBookmarkEditor(
              context: context,
              controller: controller.bookmarkTarget(BookmarkTargetType.post),
              siteUrl: _site,
              topicId: 7,
              bookmark: bookmark,
              now: clock ?? () => now,
            ),
          ),
          label: const Text('Open editor'),
        ),
      ),
      theme: theme,
    ),
  );
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
  return api;
}

Future<void> _openCustomPicker(WidgetTester tester) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey('bookmark-custom-reminder')),
  );
  await tester.tap(find.byKey(const ValueKey('bookmark-custom-reminder')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.byType(DDatePickerInput), findsOneWidget);
}

Future<void> _confirmPicker(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('bookmark-picker-apply')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _enterPickerDate(WidgetTester tester, DateTime date) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(DDatePickerInput),
      matching: find.byType(TextField),
    ),
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
  );
  await tester.pump();
}

Future<void> _saveEditor(WidgetTester tester) async {
  await _scrollEditorToEnd(tester, 'Save');
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}
