import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/composer_placement.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_theme.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/models/user_draft.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/placement_icon.dart';
import 'package:discourse_native/src/shell/composer/presentation.dart';
import 'package:discourse_native/src/shell/composer/presentation_controller.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/button_surface.dart';
import 'support/fakes.dart';

const _capture = ValueKey('composer-parity-capture');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    if (Platform.environment['COMPOSER_PARITY_RENDER_DIR'] == null) return;
    for (final (family, path) in [
      ('Lato', 'assets/fonts/Lato-Regular.ttf'),
      ('Open Sans', 'assets/fonts/OpenSans.ttf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(path))).load();
    }
  });

  testWidgets(
    'title and body align, Enter enters body and boundary keys return to title',
    (tester) async {
      final h = await _Harness.create(tester);
      final composer = h.shell.visibleComposer!;
      composer.title.text = 'The topic title';
      composer.text.value = const TextEditingValue(
        text: 'First paragraph\nSecond line',
        selection: TextSelection.collapsed(offset: 0),
      );
      await tester.pump();
      final title = find.descendant(
        of: find.byKey(const ValueKey('composer-topic-title')),
        matching: find.byType(EditableText),
      );
      final body = find.descendant(
        of: find.byType(ComposerEditor),
        matching: find.byType(EditableText),
      );
      expect(
        tester.getTopLeft(title).dx,
        closeTo(tester.getTopLeft(body).dx, .1),
      );
      composer.titleFocus.requestFocus();
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(composer.focus.hasPrimaryFocus, isTrue);
      expect(composer.text.selection.baseOffset, 0);
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.backspace,
      ]) {
        composer.text.selection = const TextSelection.collapsed(offset: 0);
        composer.focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(composer.titleFocus.hasPrimaryFocus, isTrue);
        expect(composer.title.selection.baseOffset, composer.title.text.length);
        expect(composer.text.text, 'First paragraph\nSecond line');
      }
      composer.text.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      composer.focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(composer.focus.hasPrimaryFocus, isTrue);
      expect(composer.text.text, ' paragraph\nSecond line');
      await tester.runAsync(composer.finishDraftSaves);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'iOS space bar moves the caret in a horizontally scrolled topic title',
    (tester) async {
      final h = await _Harness.create(
        tester,
        size: const Size(390, 844),
        mobile: true,
      );
      final composer = h.shell.visibleComposer!;
      final title = find.descendant(
        of: find.byKey(const ValueKey('composer-topic-title')),
        matching: find.byType(EditableText),
      );
      const text = 'A topic with a title that is much wider than the phone';
      await tester.enterText(title, text);
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(title);
      final render = editor.renderEditable;
      expect(render.offset.pixels, greaterThan(0));
      expect(composer.title.selection.baseOffset, text.length);

      editor.updateFloatingCursor(
        RawFloatingCursorPoint(
          state: FloatingCursorDragState.Start,
          offset: Offset.zero,
        ),
      );
      editor.updateFloatingCursor(
        RawFloatingCursorPoint(
          state: FloatingCursorDragState.Update,
          offset: const Offset(-85, 0),
        ),
      );
      await tester.pump();
      expect(render.floatingCursorOn, isTrue);
      editor.updateFloatingCursor(
        RawFloatingCursorPoint(state: FloatingCursorDragState.End),
      );
      await tester.pumpAndSettle();
      expect(
        composer.title.selection.baseOffset,
        inExclusiveRange(0, text.length),
      );
      expect(composer.title.text, text);
      expect(composer.titleFocus.hasPrimaryFocus, isTrue);

      final selection = composer.title.selection;
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(composer.focus.hasPrimaryFocus, isTrue);
      expect(render.offset.pixels, 0);
      expect(composer.title.selection, selection);

      composer.titleFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(render.offset.pixels, greaterThan(0));
      expect(composer.title.selection, selection);
      await tester.runAsync(composer.finishDraftSaves);
      await tester.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'draft tabs retain editors and undo, closing tabs saves and closes the last',
    (tester) async {
      final h = await _Harness.create(tester);
      final first = h.shell.visibleComposer!;
      first.title.text = 'First draft';
      first.text.value = const TextEditingValue(
        text: 'First source',
        selection: TextSelection.collapsed(offset: 5),
      );
      final firstEditor = tester.state(find.byType(ComposerEditor));
      await h.shell.openNewTopicFromSidebar();
      final second = h.shell.visibleComposer!;
      second.title.text = 'Second draft';
      second.text.text = 'Second source';
      await tester.pumpAndSettle();
      expect(h.shell.liveComposers, [first, second]);
      expect(find.byType(DDocumentTab), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('composer-all-drafts')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('First draft').hitTestable().last);
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(first));
      expect(
        tester.state(find.byType(ComposerEditor).hitTestable()),
        same(firstEditor),
      );
      expect(first.text.selection.baseOffset, 5);
      first.history.transact(() => first.text.text = 'First changed');
      h.shell.selectComposer(second);
      await tester.pumpAndSettle();
      h.shell.selectComposer(first);
      await tester.pumpAndSettle();
      first.history.undo();
      expect(first.text.text, 'First source');
      await tester.tap(
        find.byKey(ValueKey(('composer-draft-close', first))).hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(first.isDisposed, isTrue);
      expect(h.shell.visibleComposer, same(second));
      expect(
        h.api.draftsSaved.any(
          (d) =>
              d['draftKey'] == first.target.draftKey &&
              (d['data'] as String).contains('First source'),
        ),
        isTrue,
      );
      await tester.tap(
        find.byKey(ValueKey(('composer-draft-close', second))).hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(h.shell.liveComposers, isEmpty);
      expect(h.shell.visibleComposer, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mobile in [false, true]) {
    testWidgets(
      'closing the active draft reveals the neighboring minimized draft mobile=$mobile',
      (tester) async {
        final h = await _Harness.create(
          tester,
          mobile: mobile,
          size: mobile ? const Size(390, 844) : const Size(1000, 700),
        );
        final first = h.shell.visibleComposer!;
        first.text.text = 'First draft writing';
        await h.shell.openNewTopicFromSidebar();
        final next = h.shell.visibleComposer!;
        next.title.text = 'The neighboring draft';
        next.text.text = 'Neighbor writing';
        await tester.pumpAndSettle();
        final neighborEditor = tester.state(
          find.byType(ComposerEditor).hitTestable(),
        );
        next.text.selection = const TextSelection.collapsed(offset: 5);
        await _minimize(tester, mobile: mobile);
        await tester.pumpAndSettle();
        await h.shell.openNewTopicFromSidebar();
        final last = h.shell.visibleComposer!;
        last.text.text = 'Last draft writing';
        await tester.pumpAndSettle();
        h.shell.selectComposer(first);
        await tester.pumpAndSettle();
        if (mobile) {
          await tester.tap(find.byKey(const ValueKey('composer-close')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Save draft').hitTestable());
        } else {
          await tester.tap(
            find.byKey(ValueKey(('composer-draft-close', first))).hitTestable(),
          );
        }
        await tester.pumpAndSettle();
        expect(h.shell.visibleComposer, same(next));
        expect(find.byType(ComposerEditor).hitTestable(), findsOneWidget);
        expect(next.focus.hasFocus, isTrue);
        expect(
          tester.state(find.byType(ComposerEditor).hitTestable()),
          same(neighborEditor),
        );
        expect(next.text.selection.baseOffset, 5);
        for (final composer in h.shell.liveComposers) {
          await tester.runAsync(composer.finishDraftSaves);
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'background forum draft closure leaves the current minimized draft put away',
    (tester) async {
      final h = await _Harness.create(tester, secondSite: true);
      await h.shell.openNewTopicFromSidebar();
      final background = h.shell.visibleComposer!;
      background.text.text = 'Background forum draft';
      h.shell.selectInstance(1);
      await h.shell.loadFeed('latest');
      await h.shell.openNewTopicFromSidebar();
      await tester.pumpAndSettle();
      final current = h.shell.visibleComposer!;
      current.text.text = 'Current forum draft';
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-minimize')));
      await tester.pumpAndSettle();
      h.shell.closeComposer(composer: background);
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(current));
      expect(find.byType(ComposerEditor).hitTestable(), findsNothing);
      expect(
        find.byKey(const ValueKey('composer-restore')).hitTestable(),
        findsOneWidget,
      );
      for (final composer in h.shell.liveComposers) {
        await tester.runAsync(composer.finishDraftSaves);
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  for (final mobile in [false, true]) {
    testWidgets(
      'resuming a retained minimized draft reveals it (mobile=$mobile)',
      (tester) async {
        final h = await _Harness.create(
          tester,
          mobile: mobile,
          size: mobile ? const Size(390, 844) : const Size(1000, 700),
        );
        final composer = h.shell.visibleComposer!;
        composer.title.text = 'Resume this draft';
        composer.text.value = const TextEditingValue(
          text: 'Retained text and caret',
          selection: TextSelection.collapsed(offset: 6),
        );
        await tester.pumpAndSettle();
        await _minimize(tester, mobile: mobile);
        await tester.pumpAndSettle();
        expect(find.byType(ComposerEditor).hitTestable(), findsNothing);
        await h.shell.resumeDraft(
          composer.target.siteUrl,
          UserDraft(
            key: composer.target.draftKey,
            sequence: composer.draftSequence,
            data: const ComposerDraft(
              reply: 'Retained text and caret',
              title: 'Resume this draft',
              action: ComposerDraft.createTopicAction,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(h.shell.visibleComposer, same(composer));
        expect(find.byType(ComposerEditor).hitTestable(), findsOneWidget);
        expect(composer.focus.hasFocus, isTrue);
        expect(composer.text.selection.baseOffset, 6);
        await tester.runAsync(composer.finishDraftSaves);
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('position choices follow available workspace width', (
    tester,
  ) async {
    final h = await _Harness.create(
      tester,
      size: const Size(1000, 700),
      workspaceInset: 500,
    );
    await tester.tap(find.byKey(const ValueKey('composer-position')));
    await tester.pumpAndSettle();
    final group = tester.widget<DToggleGroup<ComposerPlacement>>(
      find.byType(DToggleGroup<ComposerPlacement>),
    );
    expect(group.items.map((item) => item.value), [
      ComposerPlacement.bottom,
      ComposerPlacement.fullScreen,
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.runAsync(h.shell.visibleComposer!.finishDraftSaves);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'All drafts reveals its page from full screen while retaining the editor',
    (tester) async {
      final h = await _Harness.create(tester);
      final composer = h.shell.visibleComposer!;
      composer.text.value = const TextEditingValue(
        text: 'Retained writing',
        selection: TextSelection.collapsed(offset: 4),
      );
      final presentation = tester
          .widget<ComposerPresentationHost>(
            find.byType(ComposerPresentationHost),
          )
          .controller!;
      presentation.dock(ComposerPlacement.fullScreen);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-all-drafts')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All drafts'));
      await tester.pumpAndSettle();
      expect(presentation.preference.placement, ComposerPlacement.right);
      expect(h.shell.currentContent!.id, 'drafts');
      expect(h.shell.visibleComposer, same(composer));
      expect(composer.text.selection.baseOffset, 4);
      await tester.runAsync(composer.finishDraftSaves);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'draft tabs keep authorized reply visibility controls available',
    (tester) async {
      final h = await _Harness.create(tester);
      const site = 'https://meta.discourse.org';
      h.shell.store.put(
        site,
        const TopicDetail(
          id: 7,
          title: 'A reply destination',
          stream: [],
          canCreatePost: true,
        ),
      );
      h.shell.pushContent(
        ContentRoute.topic(
          topicId: 7,
          slug: 'reply-destination',
          title: 'A reply destination',
        ),
      );
      h.shell.openReply();
      await tester.pumpAndSettle();
      final composer = h.shell.visibleComposer!;
      await tester.tap(find.byKey(const ValueKey('composer-reply-options')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-toggle-whisper')));
      await tester.pumpAndSettle();
      expect(composer.whisper, isTrue);
      expect(find.byKey(const ValueKey('composer-all-drafts')), findsOneWidget);
      await tester.runAsync(composer.finishDraftSaves);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a parked PM draft keeps one owner for the shared server key', (
    tester,
  ) async {
    final h = await _Harness.create(tester);
    final topicDraft = h.shell.visibleComposer!;
    h.shell.openPrivateMessage(
      siteUrl: 'https://meta.discourse.org',
      targetRecipients: 'first',
    );
    await tester.pumpAndSettle();
    final message = h.shell.visibleComposer!;
    expect(message.target.isPrivateMessage, isTrue);
    message.title.text = 'A private title';
    message.text.text = 'Private writing';
    h.shell.selectComposer(topicDraft);
    await tester.pumpAndSettle();
    message.beginClose();
    h.shell.openPrivateMessage(
      siteUrl: 'https://meta.discourse.org',
      targetRecipients: 'second',
    );
    expect(h.shell.visibleComposer, same(topicDraft));
    expect(
      h.shell.liveComposers.where((c) => c.target.isPrivateMessage),
      hasLength(1),
    );
    message.cancelClose();
    h.shell.openPrivateMessage(
      siteUrl: 'https://meta.discourse.org',
      targetRecipients: 'second',
    );
    await tester.pumpAndSettle();
    expect(message.isDisposed, isTrue);
    expect(
      h.shell.liveComposers.where((c) => c.target.isPrivateMessage),
      hasLength(1),
    );
    expect(h.shell.visibleComposer!.target.targetRecipients, 'second');
    expect(topicDraft.isDisposed, isFalse);
    await tester.runAsync(h.shell.visibleComposer!.finishDraftSaves);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'composer glyph borrows desktop panel visibility and dock position',
    (tester) async {
      final h = await _Harness.create(tester);
      final composer = h.shell.visibleComposer!;
      final icon = find.descendant(
        of: find.byType(ComposerPlacementIcon).first,
        matching: find.byType(DLayoutGlyph),
      );
      expect(tester.widget<DLayoutGlyph>(icon).mainVisible, isTrue);
      expect(tester.widget<DLayoutGlyph>(icon).secondaryVisible, isFalse);
      expect(tester.widget<DLayoutGlyph>(icon).dock, DLayoutGlyphDock.right);
      h.shell.topicPanelsVisible = true;
      composer.title.text = 'Rebuild the header';
      await tester.pump();
      expect(tester.widget<DLayoutGlyph>(icon).secondaryVisible, isTrue);
      await tester.runAsync(composer.finishDraftSaves);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'close offers Save first, Escape and outside keep writing, Enter saves',
    (tester) async {
      final h = await _Harness.create(tester);
      final composer = h.shell.visibleComposer!;
      composer.title.text = 'A retained title';
      composer.text.text = 'Keep this writing';
      await tester.pumpAndSettle();
      Future<void> openClose() async {
        await tester.tap(find.byKey(const ValueKey('composer-close')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-confirm-save')),
          findsOneWidget,
        );
        expect(composer.isDisposed, isFalse);
      }

      await openClose();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(composer));
      await openClose();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(composer));
      await openClose();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(composer.isDisposed, isTrue);
      final saved = ComposerDraft.decode(
        h.api.draftsSaved.last['data'] as String,
      )!;
      expect(saved.title, 'A retained title');
      expect(saved.reply, 'Keep this writing');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone close defaults Enter to Save draft and Escape keeps writing',
    (tester) async {
      final h = await _Harness.create(
        tester,
        mobile: true,
        size: const Size(390, 844),
      );
      final composer = h.shell.visibleComposer!;
      composer.title.text = 'A phone draft';
      composer.text.text = 'Keep the phone writing';
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-close')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(composer));
      await tester.tap(find.byKey(const ValueKey('composer-close')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(composer.isDisposed, isTrue);
      expect(
        h.api.draftsSaved.last['data'],
        contains('Keep the phone writing'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed close keeps the editor and the save choice usable', (
    tester,
  ) async {
    final store = _FailingDraftStore();
    final h = await _Harness.create(
      tester,
      drafts: store,
      draftFailure: const WriteException(WriteFailure.unreachable),
    );
    final composer = h.shell.visibleComposer!;
    composer.title.text = 'Retry this draft';
    composer.text.text = 'This source must survive';
    await tester.pumpAndSettle();
    store.fail = true;
    await tester.tap(find.byKey(const ValueKey('composer-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-confirm-save')));
    await tester.pumpAndSettle();
    expect(composer.isDisposed, isFalse);
    expect(composer.text.text, 'This source must survive');
    expect(find.byKey(const ValueKey('composer-confirm-save')), findsOneWidget);
    store.fail = false;
    await tester.tap(find.byKey(const ValueKey('composer-confirm-save')));
    await tester.pumpAndSettle();
    expect(composer.isDisposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'minimizing and restoring the composer keeps its state at each viewport and brightness',
    (tester) async {
      for (final dark in [false, true]) {
        for (final (name, size, scale, mobile) in [
          ('desktop', const Size(1200, 800), 1.0, false),
          ('desktop-large', const Size(1200, 900), 2.0, false),
          ('phone', const Size(390, 844), 1.0, true),
          ('phone-large', const Size(390, 844), 2.0, true),
        ]) {
          SharedPreferences.setMockInitialValues({});
          final h = await _Harness.create(
            tester,
            size: size,
            dark: dark,
            scale: scale,
            mobile: mobile,
          );
          final composer = h.shell.visibleComposer!;
          composer.title.text = 'Planning the next community gathering';
          composer.text.value = const TextEditingValue(
            text:
                'We can share a few ideas here.\n\nBring a question and something you have learned.',
            selection: TextSelection.collapsed(offset: 8),
          );
          await tester.pumpAndSettle();
          await _render(tester, '$name-${dark ? 'dark' : 'light'}-open');
          await _minimize(tester, mobile: mobile);
          await tester.pumpAndSettle();
          final card = find
              .byKey(const ValueKey('composer-restore'))
              .hitTestable();
          expect(card, findsOneWidget);
          expect(
            tester.getSize(card).width,
            lessThanOrEqualTo(mobile ? size.width : 460),
          );
          expect(tester.getSize(card).height, scale == 1 ? 52 : 85);
          expect(find.text('15 words'), findsOneWidget);
          await _render(tester, '$name-${dark ? 'dark' : 'light'}-minimized');
          await tester.tap(card);
          await tester.pumpAndSettle();
          expect(h.shell.visibleComposer, same(composer));
          expect(composer.text.selection.baseOffset, 8);
          expect(find.byType(ComposerEditor).hitTestable(), findsOneWidget);
          await tester.runAsync(composer.finishDraftSaves);
          await tester.pump();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
  );

  for (final dark in [false, true]) {
    testWidgets('mobile sheet handle uses flat dark=$dark', (tester) async {
      await _Harness.create(
        tester,
        mobile: true,
        size: const Size(390, 844),
        theme: dark ? AppTheme.dark : AppTheme.light,
      );
      final handle = find.byKey(const ValueKey('sheet-drag-handle'));
      expect(handle.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(handle);
      expect(bounds.center.dx, 195);
      for (final action in ['composer-close', 'composer-submit']) {
        expect(
          tester.getRect(find.byKey(ValueKey(action))).overlaps(bounds),
          isFalse,
        );
      }
      await _render(
        tester,
        'phone-sheet-handle-flat-${dark ? 'dark' : 'light'}',
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'phone close stays visible and usable above scrolled topic content dark=$dark',
      (tester) async {
        final h = await _Harness.create(
          tester,
          mobile: true,
          dark: dark,
          size: const Size(390, 844),
        );
        final composer = h.shell.visibleComposer!;
        composer.title.text = 'A topic title behind the close button';
        composer.text.text = List.generate(
          60,
          (i) => 'Line $i ${'word ' * 12}',
        ).join('\n');
        composer.focus.unfocus();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        final close = find.byKey(const ValueKey('composer-close'));
        final bounds = tester.getRect(close);
        final before = await _closeGlyphPixel(tester);
        final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
        await tester.drag(viewport, const Offset(0, -137));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CustomScrollView>(viewport).controller!.offset,
          greaterThan(50),
        );
        await _render(tester, 'close-layer-${dark ? 'dark' : 'light'}');
        final after = await _closeGlyphPixel(tester);
        expect(
          after,
          before,
          reason: 'The close glyph must remain readable above scrolling text.',
        );
        expect(tester.getRect(close), bounds);
        expect(close.hitTestable(), findsOneWidget);
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-save-draft')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('composer-confirm-discard')),
          findsOneWidget,
        );
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'phone composer More button and toolbar inset at scale $scale',
      (tester) async {
        await _Harness.create(
          tester,
          mobile: true,
          size: const Size(390, 844),
          scale: scale,
        );
        final more = find.byKey(const ValueKey('composer-more'));
        expect(tester.getSize(more).height, scale == 1 ? 40 : greaterThan(40));
        final glyphs = find.descendant(of: more, matching: find.byType(DIcon));
        expect(tester.getSize(glyphs.first).height, 18);
        expect(tester.getSize(glyphs.last).height, 15);

        final toolbar = find.byKey(const ValueKey('composer-toolbar-bar'));
        final actions = find.byType(DComposerActionBar);
        expect(
          tester.getRect(actions).top - tester.getRect(toolbar).bottom,
          12,
        );
      },
    );
  }

  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'phone dock actions are sized and colored for touch dark=$dark scale=$scale',
        (tester) async {
          final h = await _Harness.create(
            tester,
            mobile: true,
            size: const Size(390, 844),
            theme: dark ? AppTheme.dark : AppTheme.light,
            scale: scale,
          );
          final bar = tester.getRect(find.byType(DComposerActionBar));
          final handle = tester.getRect(
            find.byKey(const ValueKey('sheet-drag-handle')),
          );
          final close = find.byKey(const ValueKey('composer-close'));
          final undo = find.byKey(const ValueKey('composer-undo'));
          final redo = find.byKey(const ValueKey('composer-redo'));
          final submit = find.byKey(const ValueKey('composer-submit'));
          final category = find.byKey(const ValueKey('composer-category'));
          final tags = find.byKey(const ValueKey('composer-tags'));
          final tools = [
            for (final name in ['bold', 'italic', 'inlineCode', 'link'])
              find.byKey(ValueKey('composer-format-$name')),
          ];
          final tokens = DTokens.of(tester.element(submit));
          final quietFill = tokens.foreground.withValues(alpha: .05);
          final categoryBounds = tester.getRect(category);
          expect(categoryBounds.left, tester.getRect(close).left);
          expect(tester.getRect(tags).left, categoryBounds.right);
          expect(
            tester.getRect(tools.first).left - tester.getRect(tags).right,
            closeTo(8, .01),
          );
          final picker = find.ancestor(
            of: category,
            matching: find.byType(DButtonGroup),
          );
          expect(find.descendant(of: picker, matching: tags), findsOneWidget);
          expect(
            tester.widget<DButtonGroup>(picker).backgroundColor,
            quietFill,
          );
          for (final tool in tools) {
            expect(tester.getRect(tool).height, categoryBounds.height);
            expect(tester.getCenter(tool).dy, categoryBounds.center.dy);
            final icon = find.descendant(
              of: tool,
              matching: find.byType(DIcon),
            );
            expect(
              IconTheme.of(tester.element(icon)).color,
              tokens.mutedControlForeground,
            );
            if (tester.widget(tool) is DToggle) {
              final surface = tester.widget<AnimatedContainer>(
                find.descendant(
                  of: tool,
                  matching: find.byType(AnimatedContainer),
                ),
              );
              expect((surface.decoration as BoxDecoration).color, quietFill);
            } else {
              expect(buttonSurface(tester, of: tool).color, quietFill);
            }
          }
          final extent = tester.getSize(close).width;
          expect(extent, scale == 1 ? 50 : greaterThan(50));
          var previous = bar.left;
          for (final button in [close, undo, redo, submit]) {
            final bounds = tester.getRect(button);
            expect(bounds.height, extent);
            expect(bounds.left, greaterThanOrEqualTo(previous));
            expect(bar.contains(bounds.center), isTrue);
            expect(bounds.overlaps(handle), isFalse);
            previous = bounds.right;
          }
          expect(tester.widget<DButton>(undo).onPressed, isNull);
          expect(tester.widget<DButton>(redo).onPressed, isNull);
          expect(tester.widget<DButton>(submit).onPressed, isNull);
          expect(
            find.descendant(of: submit, matching: find.text('Create topic')),
            findsNothing,
          );
          expect(
            tester
                .widget<DIcon>(
                  find.descendant(of: submit, matching: find.byType(DIcon)),
                )
                .icon,
            DIcons.plus,
          );
          expect(find.byTooltip('Create topic'), findsOneWidget);
          expect(tester.getRect(submit).width, closeTo(72.4, .01));
          final neutralFill = buttonSurface(tester, of: close).color;

          final composer = h.shell.visibleComposer!;
          composer.title.text = 'Weekend ride along the river';
          composer.text.text =
              'I’m planning a Saturday ride along the river. Anyone want to join?';
          await tester.pumpAndSettle();
          expect(tester.widget<DButton>(submit).onPressed, isNotNull);
          expect(submit.hitTestable(), findsOneWidget);
          expect(buttonSurface(tester, of: submit).color, tokens.primary);
          expect(buttonSurface(tester, of: close).color, neutralFill);
          await _render(
            tester,
            'phone-dock-actions-${dark ? 'dark' : 'light'}-$scale',
          );
          await tester.runAsync(composer.finishDraftSaves);
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'minimized new topic keeps contrast on a blue forum palette flat',
    (tester) async {
      final h = await _Harness.create(
        tester,
        theme: AppTheme.fromPalette(
          const ForumTheme(
            id: 'blue-fixture',
            name: 'Blue',
            brightness: Brightness.dark,
            primary: Color(0xFFE0E8FF),
            secondary: Color(0xFF2443A5),
            tertiary: Color(0xFF88ADFF),
            quaternary: Color(0xFF88ADFF),
            danger: Color(0xFFFF7777),
            success: Color(0xFF70DB82),
            love: Color(0xFFFC94CB),
          ).resolve(Brightness.dark),
        ),
      );
      final composer = h.shell.visibleComposer!;
      composer.text.text = 'Hello';
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-minimize')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('composer-restore'));
      final title = find.descendant(of: card, matching: find.text('New topic'));
      final context = tester.element(title);
      expect(
        DefaultTextStyle.of(context).style.color,
        DTokens.of(context).foreground,
      );
      expect(DefaultTextStyle.of(context).style.fontWeight, FontWeight.w600);
      expect(find.text('1 word'), findsOneWidget);
      await _render(tester, 'desktop-blue-flat-minimized');
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(h.shell.visibleComposer, same(composer));
      expect(composer.text.text, 'Hello');
      await tester.runAsync(composer.finishDraftSaves);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<List<int>> _closeGlyphPixel(WidgetTester tester) async {
  final center = tester.getCenter(find.byKey(const ValueKey('composer-close')));
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_capture),
  );
  final local = boundary.globalToLocal(center);
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final pixels = <int>[
      for (var channel = 0; channel < 3; channel++)
        bytes!.getUint8(
          (local.dy.floor() * image.width + local.dx.floor()) * 4 + channel,
        ),
    ];
    image.dispose();
    return pixels;
  }))!;
}

Future<void> _minimize(WidgetTester tester, {required bool mobile}) async {
  if (mobile) {
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
      const Offset(0, 350),
    );
  } else {
    await tester.tap(find.byKey(const ValueKey('composer-minimize')));
  }
}

Future<void> _render(WidgetTester tester, String name) async {
  final output = Platform.environment['COMPOSER_PARITY_RENDER_DIR'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_capture),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

class _FailingDraftStore extends FakeDraftStore {
  bool fail = false;
  @override
  Future<void> write(
    String site,
    String key,
    String data, {
    bool Function()? ifCurrent,
  }) async {
    if (fail) throw StateError('Device storage unavailable');
    await super.write(site, key, data, ifCurrent: ifCurrent);
  }
}

class _Harness {
  _Harness(this.shell, this.api);
  final ShellController shell;
  final FakeDiscourseApi api;
  static Future<_Harness> create(
    WidgetTester tester, {
    Size size = const Size(1000, 700),
    bool dark = false,
    ThemeData? theme,
    double scale = 1,
    bool mobile = false,
    double workspaceInset = 0,
    bool secondSite = false,
    FakeDraftStore? drafts,
    WriteException? draftFailure,
  }) async {
    const user = DiscourseUser(
      id: 7,
      username: 'writer',
      canCreateTopic: true,
      canSendPrivateMessages: true,
      whisperer: true,
    );
    final api = FakeDiscourseApi(
      user: user,
      feeds: const {'/latest.json': []},
      creatableFeedPaths: const {'/latest.json'},
      composerCapabilities: const TopicComposerCapabilities(canTagTopics: true),
      draftFailure: draftFailure,
    );
    final shell = ShellController(
      instanceStore: FakeInstanceStore([
        instance('meta.discourse.org').copyWith(user: user),
        if (secondSite) instance('other.example').copyWith(user: user),
      ]),
      api: api,
      authenticator: FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'key'
        ..keys['https://other.example'] = 'other-key',
      drafts: drafts ?? FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
    );
    final presentation = ComposerPresentationController();
    addTearDown(shell.dispose);
    addTearDown(presentation.dispose);
    await shell.load();
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final baseTheme = theme ?? (dark ? AppTheme.dark : AppTheme.light);
    await tester.pumpWidget(
      ShellScope(
        controller: shell,
        child: MaterialApp(
          theme: baseTheme.copyWith(
            platform: mobile ? TargetPlatform.iOS : TargetPlatform.linux,
            textTheme:
                Platform.environment['COMPOSER_PARITY_RENDER_DIR'] == null
                ? null
                : baseTheme.textTheme.apply(fontFamily: 'Lato'),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: DToaster(child: child!),
          ),
          home: RepaintBoundary(
            key: _capture,
            child: ComposerPresentationHost(
              controller: presentation,
              child: Scaffold(
                body: Padding(
                  padding: EdgeInsets.only(left: workspaceInset),
                  child: const ComposerDock(child: SizedBox.expand()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await shell.openNewTopicFromSidebar();
    await tester.pumpAndSettle();
    return _Harness(shell, api);
  }
}
