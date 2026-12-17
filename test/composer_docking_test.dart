import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/composer_layout_store.dart';
import 'package:discourse_native/src/models/composer_draft.dart';
import 'package:discourse_native/src/models/composer_placement.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/presentation.dart';
import 'package:discourse_native/src/shell/composer/presentation_controller.dart';
import 'package:discourse_native/src/shell/instance_sidebar.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_panel.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/button_surface.dart';
import 'support/fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('full screen composer excludes its retained reader input', (
    tester,
  ) async {
    final readerFocus = FocusNode();
    addTearDown(readerFocus.dispose);
    final harness = await _Harness.create(
      tester,
      reader: DInput(focusNode: readerFocus),
    );
    readerFocus.requestFocus();
    await tester.pump();
    expect(readerFocus.hasFocus, isTrue);

    harness.presentation.dock(ComposerPlacement.fullScreen);
    await tester.pumpAndSettle();
    expect(readerFocus.hasFocus, isFalse);
    readerFocus.requestFocus();
    await tester.pump();
    expect(readerFocus.hasFocus, isFalse);

    harness.presentation.dock(ComposerPlacement.right);
    await tester.pumpAndSettle();
    readerFocus.requestFocus();
    await tester.pump();
    expect(readerFocus.hasFocus, isTrue);
  });

  testWidgets('the bottom-right window corner moves with the composer', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      windowCorner: 10,
      reader: Builder(
        builder: (context) => DPageSurface(
          key: const ValueKey('corner-reader'),
          borderRadius: WorkspacePanelCorner.borderRadiusOf(context),
          child: const SizedBox.expand(),
        ),
      ),
    );
    DCard readerCard() => tester.widget<DCard>(
      find.descendant(
        of: find.byKey(const ValueKey('corner-reader')),
        matching: find.byType(DCard),
      ),
    );
    DCard composerCard() => tester.widget<DCard>(
      find.descendant(
        of: find.byType(WorkspacePanel),
        matching: find.byType(DCard),
      ),
    );
    bool hasCorner(DCard card) =>
        (card.borderRadius as BorderRadius?)?.bottomRight ==
        const Radius.circular(10);

    for (final placement in [
      ComposerPlacement.right,
      ComposerPlacement.left,
      ComposerPlacement.bottom,
      ComposerPlacement.right,
    ]) {
      harness.presentation.dock(placement);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('composer-header'))).height,
        placement.isSide ? 56 : 44,
      );
      expect(hasCorner(readerCard()), placement == ComposerPlacement.left);
      expect(hasCorner(composerCard()), placement != ComposerPlacement.left);
    }
    await _pickPosition(tester, ComposerPlacement.fullScreen);
    await tester.pumpAndSettle();
    expect(hasCorner(composerCard()), isTrue);
    await tester.tap(find.byKey(const ValueKey('composer-minimize')));
    await tester.pumpAndSettle();
    // The floating resume card has its own corners; it is not a window panel.
    final restore = find.byKey(const ValueKey('composer-restore'));
    expect(
      find.ancestor(of: restore, matching: find.byType(DCard)),
      findsNothing,
    );
    expect(
      buttonSurface(tester, of: restore).borderRadius,
      BorderRadius.circular(16),
    );
    expect(hasCorner(readerCard()), isFalse);
    await tester.tap(find.byKey(const ValueKey('composer-restore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-close')));
    await tester.pumpAndSettle();
    expect(hasCorner(readerCard()), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Dock exits full screen and restores each placement with the draft intact',
    (tester) async {
      final h = await _Harness.create(tester);
      final editor = tester.state(find.byType(ComposerEditor));
      final composer = h.shell.visibleComposer!;
      composer.text.text = 'Keep this draft and selection';
      composer.text.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 8,
      );
      for (final placement in [
        ComposerPlacement.left,
        ComposerPlacement.bottom,
        ComposerPlacement.right,
      ]) {
        h.presentation.dock(placement);
        await tester.pumpAndSettle();
        await _pickPosition(tester, ComposerPlacement.fullScreen);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(ComposerPanel)),
          const Size(1000, 700),
        );
        expect(
          find.byKey(const ValueKey('reader-list')).hitTestable(),
          findsNothing,
        );
        expect(tester.state(find.byType(ComposerEditor)), same(editor));
        expect(composer.raw, 'Keep this draft and selection');
        expect(
          composer.text.selection,
          const TextSelection(baseOffset: 2, extentOffset: 8),
        );
        await _pickPosition(tester, placement);
        await tester.pumpAndSettle();
        expect(
          h.presentation.preference.placement,
          placement,
          reason: placement.name,
        );
        expect(find.byType(DToggleGroup<ComposerPlacement>), findsNothing);
        expect(
          find.byKey(const ValueKey('reader-list')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.state(find.byType(ComposerEditor)), same(editor));
        expect(composer.raw, 'Keep this draft and selection');
        expect(
          composer.text.selection,
          const TextSelection(baseOffset: 2, extentOffset: 8),
        );
        await tester.tap(find.byKey(const ValueKey('composer-position')));
        await tester.pumpAndSettle();
        expect(find.byType(DToggleGroup<ComposerPlacement>), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.runAsync(composer.flushDraft);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final placement in [
    ComposerPlacement.left,
    ComposerPlacement.bottom,
    ComposerPlacement.right,
  ]) {
    testWidgets(
      'each sidebar destination restores $placement from full screen',
      (tester) async {
        final h = await _Harness.create(tester, includeSidebar: true);
        final composer = h.shell.visibleComposer!;
        final editor = tester.state(find.byType(ComposerEditor));
        composer.text.value = const TextEditingValue(
          text: 'Keep the draft while navigating',
          selection: TextSelection(baseOffset: 2, extentOffset: 8),
        );
        for (final destination in ['latest', 'messages']) {
          h.presentation.dock(placement);
          await tester.pumpAndSettle();
          await _pickPosition(tester, ComposerPlacement.fullScreen);
          await tester.pumpAndSettle();
          expect(
            h.presentation.preference.placement,
            ComposerPlacement.fullScreen,
          );
          expect(
            find.byKey(const ValueKey('reader-list')).hitTestable(),
            findsNothing,
          );

          await tester.tap(
            find.byWidgetPredicate(
              (widget) =>
                  widget is SidebarDestinationTile &&
                  widget.destination.id == destination,
            ),
          );
          await tester.pumpAndSettle();

          expect(h.presentation.preference.placement, placement);
          expect(h.shell.destinationId, destination, reason: placement.name);
          expect(
            find.byKey(const ValueKey('reader-list')).hitTestable(),
            findsOneWidget,
          );
          expect(find.byType(DToggleGroup<ComposerPlacement>), findsNothing);
          expect(tester.state(find.byType(ComposerEditor)), same(editor));
          expect(h.shell.visibleComposer, same(composer));
          expect(composer.raw, 'Keep the draft while navigating');
          expect(
            composer.text.selection,
            const TextSelection(baseOffset: 2, extentOffset: 8),
          );
          expect(composer.focus.hasFocus, isFalse);
          await tester.runAsync(composer.flushDraft);
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets('More reveals destinations before leaving full screen', (
    tester,
  ) async {
    final h = await _Harness.create(tester, includeSidebar: true);
    h.presentation.dock(ComposerPlacement.bottom);
    await tester.pumpAndSettle();
    await _pickPosition(tester, ComposerPlacement.fullScreen);
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(h.presentation.preference.placement, ComposerPlacement.fullScreen);
    await tester.tap(find.text('Groups'));
    await tester.pumpAndSettle();
    expect(h.presentation.preference.placement, ComposerPlacement.bottom);
    expect(h.shell.destinationId, 'groups');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sidebar navigation leaves a minimized composer minimized', (
    tester,
  ) async {
    final h = await _Harness.create(tester, includeSidebar: true);
    await _pickPosition(tester, ComposerPlacement.fullScreen);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-minimize')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is SidebarDestinationTile &&
            widget.destination.id == 'messages',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ComposerEditor).hitTestable(), findsNothing);
    expect(
      find.byKey(const ValueKey('composer-restore')).hitTestable(),
      findsOneWidget,
    );
    expect(h.shell.destinationId, 'messages');
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader position reports do not rebuild the editor', (
    tester,
  ) async {
    final harness = await _Harness.create(tester);
    final editor = tester.element(find.byType(ComposerEditor));
    final panel = tester.element(find.byType(ComposerPanel));
    final rebuilt = <Element>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      rebuilt.add(element);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    for (var frame = 0; frame < 10; frame++) {
      harness.shell.reportReaderContentBounds(
        Rect.fromLTWH(0, frame.toDouble(), 800, 600),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(rebuilt, isNot(contains(panel)));
    expect(rebuilt, isNot(contains(editor)));
    expect(harness.shell.visibleComposer!.focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (platform, foot, restingClearance) in [
    (TargetPlatform.iOS, 34.0, 23.0),
    (TargetPlatform.android, 48.0, 54.0),
  ]) {
    testWidgets('$platform composer action bar descends without a jump', (
      tester,
    ) async {
      final harness = await _Harness.create(
        tester,
        mobile: true,
        platform: platform,
        size: const Size(390, 800),
      );
      addTearDown(tester.view.reset);
      final ratio = tester.view.devicePixelRatio;
      tester.view.viewPadding = FakeViewPadding(bottom: foot * ratio);
      final toolbar = find.byType(DComposerActionBar);
      Future<double> toolbarBottomAt(double keyboard) async {
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard * ratio);
        tester.view.padding = FakeViewPadding(
          bottom: (foot - keyboard).clamp(0.0, foot) * ratio,
        );
        await tester.pump(const Duration(milliseconds: 16));
        return tester.getRect(toolbar).bottom;
      }

      final composer = harness.shell.visibleComposer!;
      expect(composer.focus.hasFocus, isTrue);
      var previousBottom = await toolbarBottomAt(330);
      expect(previousBottom, 800 - 330 - 6);

      composer.focus.unfocus();
      for (final keyboard in [180.0, 60.0, 36.0, 18.0, 8.0, 1.0, 0.0]) {
        final bottom = await toolbarBottomAt(keyboard);
        expect(
          bottom,
          greaterThanOrEqualTo(previousBottom),
          reason: 'toolbar moved back up with a $keyboard-point keyboard inset',
        );
        expect(bottom, lessThanOrEqualTo(800 - keyboard - 6));
        previousBottom = bottom;
      }
      expect(previousBottom, 800 - restingClearance);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({platform}));
  }

  testWidgets('mobile keyboard motion retains composer controls', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    addTearDown(tester.view.resetViewInsets);
    final composer = harness.shell.visibleComposer!;
    const source =
        'Before\n\n| Name | Value |\n| --- | --- |\n| Tea | One |\n\n```dart\nvoid main() {}\n```\n\nAfter';
    composer.text.value = const TextEditingValue(
      text: source,
      selection: TextSelection.collapsed(offset: 4),
    );
    await tester.pumpAndSettle();
    final category = tester.element(
      find.byKey(const ValueKey('composer-category-action')),
    );
    final editor = tester.element(find.byType(ComposerEditor));
    final rebuilt = <Element>[];
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      if (identical(element, category) || identical(element, editor)) {
        rebuilt.add(element);
      }
    };
    try {
      for (final inset in [60.0, 180.0, 330.0, 180.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: inset * tester.view.devicePixelRatio,
        );
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump();
      }
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(rebuilt, isEmpty);
    expect(composer.focus.hasFocus, isTrue);
    expect(composer.raw, source);
    expect(composer.text.selection, const TextSelection.collapsed(offset: 4));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('opening and revealing the composer focuses its editor', (
    tester,
  ) async {
    final readerFocus = FocusNode();
    addTearDown(readerFocus.dispose);
    final harness = await _Harness.create(tester, readerFocus: readerFocus);
    final composer = harness.shell.visibleComposer!;
    expect(composer.focus.hasFocus, isTrue);

    final frame = Completer<void>();
    final closing = harness.shell.saveComposerAndClose(
      composer,
      afterHide: () => frame.future,
    );
    final closeFailure = expectLater(closing, throwsStateError);
    await tester.pumpAndSettle();
    readerFocus.requestFocus();
    await tester.pump();
    expect(readerFocus.hasFocus, isTrue);

    frame.completeError(StateError('presentation cancelled'));
    await closeFailure;
    await tester.pumpAndSettle();
    expect(composer.focus.hasFocus, isTrue);

    readerFocus.requestFocus();
    await tester.pump();
    harness.presentation.resize(
      placement: ComposerPlacement.right,
      extent: 450,
      topic: true,
    );
    await tester.pumpAndSettle();
    expect(readerFocus.hasFocus, isTrue);
  });

  test('preferences restore dock sizes and adapt to available space', () async {
    final first = ComposerPresentationController();
    final second = ComposerPresentationController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.load();
    expect(first.preference.placement, ComposerPlacement.right);
    first.dock(ComposerPlacement.left);
    first.resize(placement: ComposerPlacement.left, extent: 480, topic: false);
    first.resize(
      placement: ComposerPlacement.bottom,
      extent: 350,
      topic: false,
    );
    await first.store.write(first.preference);
    await second.load();
    expect(second.preference.placement, ComposerPlacement.left);
    expect(second.preference.sideWidth, 480);
    expect(second.preference.replyHeight, 350);
    expect(
      second.effectivePlacement(mobile: false, width: 600),
      ComposerPlacement.bottom,
    );
    expect(
      second.effectivePlacement(mobile: false, width: 900),
      ComposerPlacement.left,
    );
    expect(
      second.effectivePlacement(mobile: true, width: 1200),
      ComposerPlacement.bottom,
    );
  });

  test(
    'corrupt dimensions and unknown placement restore all defaults',
    () async {
      final prefs = await SharedPreferences.getInstance();
      const valid = {
        'placement': 'left',
        'sideWidth': 760,
        'replyHeight': 350,
        'topicHeight': 480,
      };
      await prefs.setString(ComposerLayoutStore.storageKey, jsonEncode(valid));
      final accepted = await const ComposerLayoutStore().read();
      expect(
        (
          accepted.placement,
          accepted.sideWidth,
          accepted.replyHeight,
          accepted.topicHeight,
        ),
        (ComposerPlacement.left, 760, 350, 480),
      );
      for (final raw in [
        jsonEncode({...valid, 'placement': 'obsolete'}),
        '{invalid',
        for (final field in ['sideWidth', 'replyHeight', 'topicHeight'])
          for (final invalid in [0, -1, 'wide', null])
            jsonEncode({...valid, field: invalid}),
      ]) {
        await prefs.setString(ComposerLayoutStore.storageKey, raw);
        final restored = await const ComposerLayoutStore().read();
        expect(
          (
            restored.placement,
            restored.sideWidth,
            restored.replyHeight,
            restored.topicHeight,
          ),
          (ComposerPlacement.right, 420, 280, 380),
          reason: raw,
        );
      }
    },
  );

  testWidgets('restored draft keeps Cancel and save-and-close actions', (
    tester,
  ) async {
    final harness = await _Harness.create(tester);
    harness.shell.visibleComposer!.restore(
      const ComposerDraft(
        reply: 'Previously saved draft',
        title: 'A topic',
        action: ComposerDraft.createTopicAction,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-cancel')), findsOneWidget);
    expect(find.byTooltip('Save and close'), findsNWidgets(2));
  });

  for (final mobile in [false, true]) {
    testWidgets(
      'the close prompt can discard a saved draft (mobile: $mobile)',
      (tester) async {
        final harness = await _Harness.create(tester, mobile: mobile);
        final composer = harness.shell.visibleComposer!;
        composer.text.text = 'A saved topic draft';
        await tester.runAsync(composer.flushDraft);
        await tester.pumpAndSettle();
        composer.text.text = 'A saved topic draft with edits';
        await tester.pump();
        Future<void> openPrompt() async {
          await tester.tap(
            find.byKey(ValueKey(mobile ? 'composer-close' : 'composer-cancel')),
          );
          // Autosave can remain pending with the prompt open.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.byKey(
              ValueKey(
                mobile ? 'composer-close-sheet' : 'composer-discard-dialog',
              ),
            ),
            findsOneWidget,
          );
        }

        await openPrompt();
        await tester.tap(find.byKey(const ValueKey('composer-cancel-discard')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(composer.raw, 'A saved topic draft with edits');
        await openPrompt();
        await tester.tap(
          find.byKey(const ValueKey('composer-confirm-discard')),
        );
        await tester.pumpAndSettle();
        expect(harness.shell.visibleComposer, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'placement and minimization retain the same editor state and undo history',
    (tester) async {
      final harness = await _Harness.create(tester);
      final composer = harness.shell.visibleComposer!;
      final editor = find.byType(ComposerEditor);
      final state = tester.state(editor);
      final scrollState = tester.element(
        find.byKey(const ValueKey('reader-list')),
      );
      final panel = find.byType(ComposerPanel);
      expect(tester.getSize(panel).width, 420);
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(EditableText)),
        'First draft',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(EditableText)),
        'First draft with more',
      );
      await tester.pump(const Duration(milliseconds: 600));
      composer.text.selection = const TextSelection(
        baseOffset: 6,
        extentOffset: 11,
      );
      final selection = composer.text.selection;
      for (final placement in [
        ComposerPlacement.left,
        ComposerPlacement.bottom,
        ComposerPlacement.right,
      ]) {
        harness.presentation.dock(placement);
        await tester.pumpAndSettle();
        expect(identical(tester.state(editor), state), isTrue);
        expect(
          identical(
            tester.element(find.byKey(const ValueKey('reader-list'))),
            scrollState,
          ),
          isTrue,
        );
        expect(composer.text.selection, selection);
        final reader = tester.getRect(
          find.byKey(const ValueKey('reader-list')),
        );
        final frame = tester.getRect(panel);
        expect(reader.overlaps(frame), isFalse);
        if (placement == ComposerPlacement.left) {
          expect(frame.right, lessThanOrEqualTo(reader.left));
        }
        if (placement == ComposerPlacement.right) {
          expect(frame.left, greaterThanOrEqualTo(reader.right));
        }
        if (placement == ComposerPlacement.bottom) {
          expect(frame.top, greaterThanOrEqualTo(reader.bottom));
        }
      }
      await tester.tap(find.byKey(const ValueKey('composer-minimize')));
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      expect(find.byKey(const ValueKey('composer-restore')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('composer-restore')));
      await tester.pumpAndSettle();
      expect(identical(tester.state(editor), state), isTrue);
      expect(tester.getSize(panel).width, 420);
      expect(composer.text.selection, selection);
      composer.focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(composer.raw, 'First draft');
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('composer-minimize')));
      await tester.pump();
      expect(find.byTooltip('Save and close'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('composer-restore')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-close')));
      await tester.pumpAndSettle();
      if (find
          .byKey(const ValueKey('composer-confirm-save'))
          .evaluate()
          .isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('composer-confirm-save')));
        await tester.pumpAndSettle();
      }
      expect(composer.isDisposed, isTrue);
      expect(harness.shell.visibleComposer, isNull);
      final api = harness.shell.api.composerPersistence as FakeDiscourseApi;
      expect(
        ComposerDraft.decode(api.draftsSaved.last['data']! as String)?.reply,
        'First draft',
      );
      expect(api.userDraftsDeleted, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow windows use bottom and restore preferred side and width',
    (tester) async {
      final harness = await _Harness.create(tester);
      harness.presentation.dock(ComposerPlacement.left);
      harness.presentation.resize(
        placement: ComposerPlacement.left,
        extent: 470,
        topic: true,
      );
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(620, 700));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ComposerPanel)).width, 620);
      expect(harness.presentation.preference.placement, ComposerPlacement.left);
      expect(harness.presentation.preference.sideWidth, 470);
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ComposerPanel)).width, 470);
      expect(tester.takeException(), isNull);
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      'composer gutter stays open across dock positions in $direction',
      (tester) async {
        final harness = await _Harness.create(tester, direction: direction);
        for (final placement in [
          ComposerPlacement.left,
          ComposerPlacement.right,
          ComposerPlacement.bottom,
        ]) {
          harness.presentation.dock(placement);
          await tester.pumpAndSettle();
          final reader = find.byWidgetPredicate(
            (w) => w is DResizablePanel && w.id == 'reader',
          );
          final editor = find.byType(ComposerPanel);
          final editorState = tester.state(find.byType(ComposerEditor));
          double gap() {
            final r = tester.getRect(reader);
            final e = tester.getRect(find.byType(WorkspacePanel));
            return switch (placement) {
              ComposerPlacement.left => r.left + 5.5 - e.right,
              ComposerPlacement.right => e.left - (r.right - 5.5),
              _ => e.top - (r.bottom - 5.5),
            };
          }

          expect(gap(), 12, reason: placement.name);
          final before = tester.getSize(editor);
          final handle = find.descendant(
            of: find.byType(DResizableHandle),
            matching: find.byType(GestureDetector),
          );
          final grip = find.descendant(
            of: handle,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).borderRadius != null,
            ),
          );
          void expectCenteredGrip() {
            final r = tester.getRect(reader);
            final e = tester.getRect(find.byType(WorkspacePanel));
            final expected = switch (placement) {
              ComposerPlacement.left => (r.left + 5.5 + e.right) / 2,
              ComposerPlacement.right => (e.left + r.right - 5.5) / 2,
              _ => (e.top + r.bottom - 5.5) / 2,
            };
            final rect = tester.getRect(grip);
            expect(
              placement.isSide ? rect.center.dx : rect.center.dy,
              expected,
            );
            expect(tester.getRect(handle), rect);
          }

          expectCenteredGrip();
          await tester.dragFrom(
            tester.getCenter(handle),
            placement.isSide
                ? Offset(placement == ComposerPlacement.left ? 40 : -40, 0)
                : const Offset(0, -40),
          );
          await tester.pumpAndSettle();
          expect(gap(), 12, reason: placement.name);
          expect(
            placement.isSide
                ? tester.getSize(editor).width
                : tester.getSize(editor).height,
            greaterThan(placement.isSide ? before.width : before.height),
          );
          expectCenteredGrip();
          expect(tester.state(find.byType(ComposerEditor)), same(editorState));
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  for (final direction in TextDirection.values) {
    testWidgets('side dock leaves the reader scrollbar clickable: $direction', (
      tester,
    ) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final harness = await _Harness.create(
        tester,
        direction: direction,
        reader: DScrollBar(
          controller: scroll,
          child: ListView.builder(
            controller: scroll,
            itemCount: 100,
            itemExtent: 40,
            itemBuilder: (_, index) => Text('Message $index'),
          ),
        ),
      );
      final ltr = direction == TextDirection.ltr;
      harness.presentation.dock(
        ltr ? ComposerPlacement.right : ComposerPlacement.left,
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byType(ListView));
      final width = tester.getSize(find.byType(ComposerPanel)).width;
      final thumb = Offset(
        ltr ? viewport.right - 4 : viewport.left + 4,
        viewport.top + 10,
      );
      final drag = await tester.startGesture(
        thumb,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 60));
      await drag.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(tester.getSize(find.byType(ComposerPanel)).width, width);

      // Clicking the track must page the stream without resizing either pane.
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(thumb.dx, viewport.center.dy));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(tester.getSize(find.byType(ComposerPanel)).width, width);

      await tester.drag(
        find.byType(DResizableHandle),
        Offset(ltr ? -40 : 40, 0),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerPanel)).width,
        greaterThan(width),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('divider resizes and persists the composer width', (
    tester,
  ) async {
    final harness = await _Harness.create(tester);
    final before = tester.getSize(find.byType(ComposerPanel)).width;
    await tester.drag(find.byType(DResizableHandle), const Offset(-60, 0));
    await tester.pumpAndSettle();
    final after = tester.getSize(find.byType(ComposerPanel)).width;
    expect(after, greaterThan(before));
    expect(harness.presentation.preference.sideWidth, after);
    final stored = await const ComposerLayoutStore().read();
    expect(stored.sideWidth, after);
  });

  testWidgets(
    'A menu selects physical sides in RTL and has accessible icon names',
    (tester) async {
      final harness = await _Harness.create(
        tester,
        direction: TextDirection.rtl,
      );
      final semantics = tester.ensureSemantics();

      await tester.tap(find.byKey(const ValueKey('composer-position')));
      await tester.pumpAndSettle();
      expect(find.byType(DToggleGroup<ComposerPlacement>), findsOneWidget);
      expect(find.text('Save and close'), findsNothing);
      expect(find.byTooltip('Discard'), findsOneWidget);
      for (final placement in ComposerPlacement.values) {
        expect(find.byTooltip(placement.label), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Dock left'));
      await tester.pumpAndSettle();
      expect(harness.presentation.preference.placement, ComposerPlacement.left);
      final frame = tester.getRect(find.byType(ComposerPanel));
      final reader = tester.getRect(find.byKey(const ValueKey('reader-list')));
      expect(frame.right, lessThanOrEqualTo(reader.left));
      expect(find.byType(DToggleGroup<ComposerPlacement>), findsNothing);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'mobile hides placement and keeps submit above the visible keyboard',
    (tester) async {
      await _Harness.create(tester, mobile: true, size: const Size(390, 800));
      tester.view.viewInsets = FakeViewPadding(
        bottom: 330 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final frame = tester.getRect(find.byType(ComposerPanel));
      final sheet = tester.getRect(
        find.byKey(const ValueKey('composer-mobile-sheet')),
      );
      final handle = tester.getRect(
        find.byKey(const ValueKey('sheet-drag-handle')),
      );
      expect(
        sheet,
        const Rect.fromLTWH(0, DSpacing.sm, 390, 800 - DSpacing.sm),
      );
      expect(handle.size, const Size(36, 5));
      expect(handle.center.dx, sheet.center.dx);
      expect(handle.top, sheet.top + 8);
      expect(frame.top, sheet.top);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('composer-topic-title')))
            .overlaps(handle),
        isFalse,
      );
      expect(frame.bottom, sheet.bottom);
      expect(frame.width, sheet.width);
      final submit = tester.getRect(
        find.byKey(const ValueKey('composer-submit')),
      );
      final title = tester.getRect(
        find.byKey(const ValueKey('composer-topic-title')),
      );
      final taxonomy = tester.getRect(
        find.byKey(const ValueKey('composer-category-action')),
      );
      final toolbar = tester.getRect(
        find.byKey(const ValueKey('composer-toolbar-scroll')),
      );
      expect(submit.top, greaterThanOrEqualTo(toolbar.bottom));
      expect(taxonomy.top, greaterThan(title.bottom));
      expect(toolbar.contains(taxonomy.center), isTrue);
      expect(find.byTooltip('Create topic'), findsOneWidget);
      expect(find.text('Discard'), findsNothing);
      expect(
        tester.getRect(find.byKey(const ValueKey('composer-submit'))).bottom,
        lessThanOrEqualTo(470),
      );
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byType(ComposerEditor),
          matching: find.byType(EditableText),
        ),
      );
      expect(
        tester.getSize(find.byType(ComposerEditor)).height,
        closeTo(editable.renderEditable.preferredLineHeight, 1),
      );
      expect(find.byType(DToggleGroup<ComposerPlacement>), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('mobile X opens draft actions and Save draft closes safely', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.title.text = 'A topic to finish later';
    composer.text.text = 'Keep this draft when I close the sheet.';
    await tester.pumpAndSettle();
    final close = find.byKey(const ValueKey('composer-close'));
    expect(tester.widget<DButton>(close).shape, DButtonShape.pill);
    expect(tester.getSize(close).width, tester.getSize(close).height);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(harness.shell.visibleComposer, same(composer));
    expect(find.byKey(const ValueKey('composer-close-sheet')), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    await tester.tap(find.text('Save draft'));
    await tester.pumpAndSettle();
    expect(harness.shell.visibleComposer, isNull);
    final savedRequest =
        (harness.shell.api.composerPersistence as FakeDiscourseApi)
            .draftsSaved
            .last;
    expect(savedRequest['draftKey'], composer.target.draftKey);
    final saved = ComposerDraft.decode(savedRequest['data'] as String);
    expect(saved?.title, 'A topic to finish later');
    expect(saved?.reply, 'Keep this draft when I close the sheet.');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'iOS minimized composer waits over the bar and restores its draft',
    (tester) async {
      final bottom = 34.0 * tester.view.devicePixelRatio;
      tester.view.padding = FakeViewPadding(bottom: bottom);
      tester.view.viewPadding = FakeViewPadding(bottom: bottom);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final harness = await _Harness.create(
        tester,
        mobile: true,
        platform: TargetPlatform.iOS,
        size: const Size(390, 800),
      );
      final composer = harness.shell.visibleComposer!;
      final editor = tester.state(find.byType(ComposerEditor));
      composer.text.text = 'Keep the draft above the home indicator.';
      await tester.dragFrom(
        tester.getCenter(find.byKey(const ValueKey('composer-header'))),
        const Offset(0, 300),
      );
      await tester.pumpAndSettle();
      final restore = find.byKey(const ValueKey('composer-restore'));
      // 8 over the bar of places, which runs to the foot 86 tall.
      expect(tester.getRect(restore).bottom, closeTo(800 - 86 - 8, .01));
      expect(tester.getRect(restore).left, 6);
      expect(tester.getRect(restore).right, 390 - 6);
      expect(restore.hitTestable(), findsOneWidget);
      // Without the foot the bar is a capsule 6 off the edge, 62 tall, and
      // the draft keeps 8 over it.
      tester.view.padding = const FakeViewPadding();
      await tester.pumpAndSettle();
      expect(tester.getRect(restore).bottom, closeTo(800 - 6 - 62 - 8, .01));
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ComposerEditor)), same(editor));
      expect(composer.raw, 'Keep the draft above the home indicator.');
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('mobile keyboard and minimize preserve the draft and editor', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    final editor = tester.state(find.byType(ComposerEditor));
    final submit = find.byKey(const ValueKey('composer-submit'));
    expect(tester.widget<DButton>(submit).onPressed, isNull);
    composer.title.text = 'A topic with enough title text';
    composer.text.value = const TextEditingValue(
      text: 'A draft that survives keyboard changes.',
      selection: TextSelection.collapsed(offset: 7),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<DButton>(submit).onPressed, isNotNull);
    final frame = tester.getRect(find.byType(ComposerPanel));
    addTearDown(tester.view.resetViewInsets);
    for (final inset in [330.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(
        bottom: inset * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ComposerPanel)), frame);
      expect(tester.state(find.byType(ComposerEditor)), same(editor));
      expect(composer.text.selection.extentOffset, 7);
    }
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('composer-header'))),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('reader-list')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('composer-restore')));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(ComposerEditor)), same(editor));
    expect(composer.raw, 'A draft that survives keyboard changes.');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the mobile sheet stops painting the shell it covers', (
    tester,
  ) async {
    final repaint = ValueNotifier(0);
    addTearDown(repaint.dispose);
    var paints = 0;
    const readerKey = ValueKey('covered-reader');
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
      reader: CustomPaint(
        key: readerKey,
        painter: _CountingPainter(repaint, () => paints++),
        child: const SizedBox.expand(),
      ),
    );
    Future<bool> painted() async {
      final before = paints;
      repaint.value++;
      await tester.pump();
      return paints > before;
    }

    expect(await painted(), isFalse);
    final handle = tester.getCenter(
      find.byKey(const ValueKey('sheet-drag-handle')),
    );
    final reader = find.byKey(readerKey);
    final readerBounds = tester.getRect(reader);
    final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
    final restingTop = tester.getTopLeft(sheet).dy;
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(await painted(), isTrue);
    expect(tester.getRect(reader), readerBounds);
    final pulledTop = tester.getTopLeft(sheet).dy;
    expect(pulledTop, greaterThan(restingTop));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(tester.getRect(reader), readerBounds);
    expect(tester.getTopLeft(sheet).dy, greaterThan(pulledTop));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(await painted(), isFalse);

    final composer = harness.shell.visibleComposer!;
    composer.title.text = 'A topic with enough title text';
    composer.text.text = 'A draft that minimizes.';
    await tester.runAsync(composer.flushDraft);
    await tester.pumpAndSettle();
    await tester.dragFrom(handle, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-mobile-sheet')), findsNothing);
    expect(await painted(), isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final origin in ['handle', 'header', 'body', 'bottom']) {
      final keyboard = switch ((platform, origin)) {
        (TargetPlatform.iOS, 'handle' || 'body') ||
        (TargetPlatform.android, 'header' || 'bottom') => 300.0,
        _ => 0.0,
      };
      testWidgets(
        '$platform composer ${origin == 'bottom' ? 'keeps bottom overscroll open then swipes from the top' : 'swipes from $origin'} and minimizes (keyboard: $keyboard)',
        (tester) async {
          tester.view.physicalSize =
              const Size(390, 800) * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
          final harness = await _Harness.create(
            tester,
            mobile: true,
            platform: platform,
            size: const Size(390, 800),
          );
          tester.view.viewInsets = FakeViewPadding(
            bottom: keyboard * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
          final composer = harness.shell.visibleComposer!;
          composer.title.text = 'Keep my draft';
          final text = List.generate(
            60,
            (i) => 'Draft paragraph $i',
          ).join('\n');
          composer.text.value = TextEditingValue(
            text: text,
            selection: const TextSelection.collapsed(offset: 0),
          );
          await tester.runAsync(composer.flushDraft);
          await tester.pumpAndSettle();
          final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
          final scroll = tester.widget<CustomScrollView>(viewport).controller!;
          // The pinned header must drag the sheet even far into the draft.
          scroll.jumpTo(
            origin == 'bottom'
                ? scroll.position.maxScrollExtent
                : origin == 'header' || origin == 'handle'
                ? 400
                : 0,
          );
          await tester.pumpAndSettle();
          final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
          final editor = tester.state(find.byType(ComposerEditor));
          final top = tester.getTopLeft(sheet).dy;
          final api = harness.shell.api.composerPersistence as FakeDiscourseApi;
          final savesBeforeSwipe = api.draftsSaved.length;
          final start = origin == 'handle'
              ? tester.getCenter(
                  find.byKey(const ValueKey('sheet-drag-handle')),
                )
              : origin == 'header'
              ? tester.getCenter(find.byKey(const ValueKey('composer-header')))
              : origin == 'bottom'
              ? tester.getBottomLeft(viewport) + const Offset(80, -24)
              : tester.getTopLeft(viewport) + const Offset(80, 180);
          expect(
            tester
                .getRect(origin == 'handle' ? sheet : viewport)
                .contains(start),
            isTrue,
          );
          expect(start.dy, lessThan(800 - keyboard));
          var gesture = await tester.startGesture(start);
          if (origin == 'bottom') {
            // Scrolling past the bottom continues the editor scroll; only
            // a downward pull from its top edge dismisses the sheet.
            await gesture.moveBy(const Offset(0, -30));
            await gesture.moveBy(const Offset(0, -300));
            await tester.pump();
            expect(tester.getTopLeft(sheet).dy, closeTo(top, .01));
            await gesture.up();
            await tester.pumpAndSettle();
            expect(harness.shell.visibleComposer, same(composer));
            expect(sheet, findsOneWidget);

            scroll.jumpTo(0);
            await tester.pumpAndSettle();
            gesture = await tester.startGesture(
              tester.getTopLeft(viewport) + const Offset(80, 180),
            );
          }
          await gesture.moveBy(const Offset(0, 30));
          await gesture.moveBy(Offset(0, origin == 'header' ? 300 : 600));
          await tester.pump();
          expect(tester.getTopLeft(sheet).dy, greaterThan(top));
          if (origin == 'header' || origin == 'handle') {
            expect(scroll.offset, 400);
          }
          expect(find.text('Discard'), findsNothing);
          expect(find.text('Minimize'), findsNothing);
          expect(find.byKey(const ValueKey('composer-restore')), findsNothing);
          // Continue the gesture without snapping back or opening actions.
          await gesture.moveBy(const Offset(0, 30));
          await tester.pump();
          expect(tester.getTopLeft(sheet).dy, greaterThan(top));
          await gesture.up();
          await tester.pumpAndSettle();
          expect(harness.shell.visibleComposer, same(composer));
          expect(composer.closing, isFalse);
          expect(composer.isDisposed, isFalse);
          expect(composer.raw, text);
          expect(composer.text.selection.extentOffset, 0);
          expect(sheet, findsNothing);
          expect(api.draftsSaved.length, savesBeforeSwipe);
          expect(find.text('Discard'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('composer-restore')));
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(ComposerEditor)), same(editor));
          expect(composer.raw, text);
          expect(composer.title.text, 'Keep my draft');
          expect(composer.text.selection.extentOffset, 0);
          expect(sheet, findsOneWidget);
          expect(find.text('Discard'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('composer body scrolls normally until it reaches the top', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.text.text = List.generate(60, (i) => 'Paragraph $i').join('\n');
    await tester.pumpAndSettle();
    final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
    final scroll = tester.widget<CustomScrollView>(viewport).controller!;
    final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
    final bounds = tester.getRect(sheet);
    scroll.jumpTo(400);
    await tester.pumpAndSettle();
    await tester.drag(viewport, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(scroll.offset, inExclusiveRange(0, 400));
    expect(tester.getRect(sheet), bounds);
    expect(harness.shell.visibleComposer, same(composer));
    scroll.jumpTo(60);
    await tester.pumpAndSettle();
    await tester.drag(viewport, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(harness.shell.visibleComposer, same(composer));
    expect(sheet, findsNothing);
    expect(
      find.byKey(const ValueKey('composer-restore')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Discard'), findsNothing);
    expect(find.text('Minimize'), findsNothing);
    expect(find.text('Save draft'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'swiping an empty composer closes without saving it (reduced: $reducedMotion)',
      (tester) async {
        final harness = await _Harness.create(
          tester,
          mobile: true,
          reducedMotion: reducedMotion,
          size: const Size(390, 800),
        );
        final composer = harness.shell.visibleComposer!;
        final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
        await tester.dragFrom(
          tester.getCenter(find.byKey(const ValueKey('composer-header'))),
          const Offset(0, 300),
        );
        await tester.pumpAndSettle();
        expect(harness.shell.visibleComposer, isNull);
        expect(composer.isDisposed, isTrue);
        expect(sheet, findsNothing);
        expect(find.byKey(const ValueKey('composer-restore')), findsNothing);
        expect(
          find.byKey(const ValueKey('composer-discard-dialog')),
          findsNothing,
        );
        final api = harness.shell.api.composerPersistence as FakeDiscourseApi;
        expect(api.draftsSaved, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('each mobile close action discards an empty draft', (
    tester,
  ) async {
    for (final action in ['close', 'handle', 'swipe']) {
      for (final cleared in [false, true]) {
        final drafts = FakeDraftStore();
        final harness = await _Harness.create(
          tester,
          mobile: true,
          platform: TargetPlatform.android,
          size: const Size(390, 800),
          drafts: drafts,
        );
        final composer = harness.shell.visibleComposer!;
        final api = harness.shell.api.composerPersistence as FakeDiscourseApi;
        if (cleared) {
          composer.title.text = 'A saved topic';
          composer.text.text = 'A saved body';
          await tester.runAsync(composer.flushDraft);
          composer.captureDraftSavepoint();
        }
        final savedBefore = api.draftsSaved.length;
        composer.title.text = '  ';
        composer.text.text = ' \n\t ';
        await tester.pump();
        if (action == 'swipe' || action == 'handle') {
          await tester.dragFrom(
            tester.getCenter(
              find.byKey(
                ValueKey(
                  action == 'handle' ? 'sheet-drag-handle' : 'composer-header',
                ),
              ),
            ),
            const Offset(0, 300),
          );
        } else {
          await tester.tap(find.byKey(ValueKey('composer-$action')));
        }
        await tester.pumpAndSettle();
        expect(harness.shell.visibleComposer, isNull);
        expect(composer.isDisposed, isTrue);
        expect(find.byKey(const ValueKey('composer-restore')), findsNothing);
        expect(
          find.byKey(const ValueKey('composer-discard-dialog')),
          findsNothing,
        );
        expect(api.draftsSaved, hasLength(savedBefore));
        expect(drafts.saved, isEmpty, reason: "$action cleared=$cleared");
        expect(api.userDraftsDeleted.last.draftKey, composer.target.draftKey);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('a title-only draft still minimizes and restores', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.title.text = 'Keep this title';
    await tester.runAsync(composer.flushDraft);
    await tester.pump();
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('sheet-drag-handle'))),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(harness.shell.visibleComposer, same(composer));
    await tester.tap(find.byKey(const ValueKey('composer-restore')));
    await tester.pumpAndSettle();
    expect(composer.title.text, 'Keep this title');
    expect(composer.isDisposed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile close sheet slides up at its final height', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.text.text = 'Keep this draft';
    composer.focus.requestFocus();
    final ratio = tester.view.devicePixelRatio;
    tester.view.viewPadding = FakeViewPadding(bottom: 34 * ratio);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPadding);
    void setKeyboard(double inset) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset * ratio);
      tester.view.padding = FakeViewPadding(
        bottom: inset == 0 ? 34 * ratio : 0,
      );
    }

    setKeyboard(300);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-close')));
    await tester.pump();
    final sheet = find.byKey(const ValueKey('composer-close-sheet'));
    final frames = [tester.getRect(sheet)];
    for (final inset in [280.0, 160.0, 60.0, 25.0, 5.0, 0.0]) {
      setKeyboard(inset);
      await tester.pump(const Duration(milliseconds: 24));
      frames.add(tester.getRect(sheet));
    }
    await tester.pumpAndSettle();
    expect(composer.focus.hasFocus, isFalse);
    final settled = tester.getRect(sheet);
    expect(frames.first.top, greaterThan(settled.top));
    expect(settled.bottom, closeTo(800, .01));
    for (var i = 0; i < frames.length; i++) {
      expect(frames[i].height, closeTo(settled.height, .01));
      expect(frames[i].top, greaterThanOrEqualTo(settled.top - .01));
      if (i > 0) expect(frames[i].top, lessThanOrEqualTo(frames[i - 1].top));
    }

    await tester.tap(find.byKey(const ValueKey('composer-cancel-discard')));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(composer.focus.hasFocus, isTrue);
    expect(composer.raw, 'Keep this draft');
    await tester.runAsync(composer.flushDraft);
  });

  testWidgets('mobile upload menu slides up at its final height', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.focus.requestFocus();
    final ratio = tester.view.devicePixelRatio;
    tester.view.viewPadding = FakeViewPadding(bottom: 34 * ratio);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPadding);
    void setKeyboard(double inset) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset * ratio);
      tester.view.padding = FakeViewPadding(
        bottom: inset == 0 ? 34 * ratio : 0,
      );
    }

    // iOS reports the editor's keyboard as settled when the menu asks.
    const keyboard = MethodChannel('org.discourse.native/keyboard');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      keyboard,
      (call) async => call.method == 'keyboardReady' ? true : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        keyboard,
        null,
      ),
    );
    setKeyboard(300);
    await tester.pumpAndSettle();
    final upload = find.byKey(const ValueKey('composer-upload'));
    await tester.ensureVisible(upload);
    await tester.pumpAndSettle();
    await tester.tap(upload);
    final files = find.byKey(const ValueKey('composer-upload-files'));
    for (var i = 0; i < 4 && files.evaluate().isEmpty; i++) {
      await tester.pump();
    }
    final sheet = find.ancestor(
      of: files,
      matching: find.byType(DSheetContent),
    );
    final frames = [tester.getRect(sheet)];
    // The editor's keyboard starts hiding a couple of frames after the menu
    // takes focus, and takes 250ms.
    for (var ms = 16; ms <= 640; ms += 16) {
      if (ms == 32) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          keyboard.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('keyboardTransition', {
              'frame': {'x': 0.0, 'y': 800.0, 'width': 390.0, 'height': 0.0},
              'bottomInset': 0.0,
              'duration': .25,
              'elapsed': 0.0,
              'curve': 7,
            }),
          ),
          (_) {},
        );
      }
      final t = ((ms - 32) / 250).clamp(0.0, 1.0);
      setKeyboard(300 * (1 - Curves.easeInOut.transform(t)));
      await tester.pump(const Duration(milliseconds: 16));
      frames.add(tester.getRect(sheet));
    }
    await tester.pumpAndSettle();
    expect(composer.focus.hasFocus, isFalse);
    final settled = tester.getRect(sheet);
    expect(settled.bottom, closeTo(800, .01));
    for (var i = 0; i < frames.length; i++) {
      expect(
        frames[i].height,
        closeTo(settled.height, .01),
        reason: 'frame $i',
      );
      expect(
        frames[i].top,
        greaterThanOrEqualTo(settled.top - .01),
        reason: 'frame $i',
      );
      if (i > 0) {
        expect(
          frames[i].top,
          lessThanOrEqualTo(frames[i - 1].top + .01),
          reason: 'frame $i',
        );
      }
    }
  });

  testWidgets('mobile X isolates Discard in the close sheet', (tester) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
      textScale: 2,
    );
    final composer = harness.shell.visibleComposer!;
    composer.text.text = 'Keep the draft until an action is chosen';
    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('composer-close-sheet'));
    final cancel = find.byKey(const ValueKey('composer-cancel-discard'));
    final discard = find.byKey(const ValueKey('composer-confirm-discard'));
    Future<void> openSheet() async {
      await tester.tap(find.byKey(const ValueKey('composer-close')));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Close composer')),
        findsNothing,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Close composer')),
        matchesSemantics(label: 'Close composer', namesRoute: true),
      );
      expect(cancel.hitTestable(), findsOneWidget);
      expect(discard.hitTestable(), findsOneWidget);
    }

    await openSheet();
    final cancelBounds = tester.getRect(cancel);
    final discardBounds = tester.getRect(discard);
    expect(cancelBounds.height, greaterThanOrEqualTo(44));
    expect(discardBounds.height, greaterThanOrEqualTo(44));
    expect(discardBounds.top - cancelBounds.bottom, greaterThanOrEqualTo(32));
    await tester.tapAt(
      Offset(
        cancelBounds.center.dx,
        (cancelBounds.bottom + discardBounds.top) / 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(harness.shell.visibleComposer, same(composer));

    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(harness.shell.visibleComposer, same(composer));
    expect(composer.raw, 'Keep the draft until an action is chosen');

    await openSheet();
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.byKey(const ValueKey('composer-discard-dialog')), findsNothing);
    expect(harness.shell.visibleComposer, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial swipe cancellation keeps the composer and selection', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: 'Keep this text',
      selection: TextSelection.collapsed(offset: 4),
    );
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
    final bounds = tester.getRect(sheet);
    final editor = tester.state(find.byType(ComposerEditor));
    final shortSwipe = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('composer-header'))),
    );
    await shortSwipe.moveBy(const Offset(0, 30));
    await shortSwipe.moveBy(const Offset(0, 35));
    await tester.pump();
    expect(tester.getTopLeft(sheet).dy, greaterThan(bounds.top));
    await shortSwipe.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(sheet), bounds);
    expect(find.text('Discard'), findsNothing);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('composer-mobile-scroll'))),
    );
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(tester.getTopLeft(sheet).dy, greaterThan(bounds.top));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.getRect(sheet), bounds);
    expect(harness.shell.visibleComposer, same(composer));
    expect(tester.state(find.byType(ComposerEditor)), same(editor));
    expect(composer.text.selection.extentOffset, 4);
    expect(composer.raw, 'Keep this text');
    expect(find.text('Discard'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a swipe minimizes a composer during submission', (tester) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    composer.text.text = 'Keep the pending post';
    composer.beginSubmit();
    await tester.pump();
    final sheet = find.byKey(const ValueKey('composer-mobile-sheet'));
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('composer-header'))),
      const Offset(0, 300),
    );
    // Submission keeps an indeterminate progress indicator animating.
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(harness.shell.visibleComposer, same(composer));
    expect(sheet, findsNothing);
    expect(
      find.byKey(const ValueKey('composer-restore')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Discard'), findsNothing);
    expect(composer.isDisposed, isFalse);
    expect(composer.submitting, isTrue);
    expect(composer.raw, 'Keep the pending post');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  for (final keyboard in [0.0, 300.0]) {
    testWidgets(
      'picker focus and swipe preserve composer layout (keyboard: $keyboard)',
      (tester) async {
        final harness = await _Harness.create(
          tester,
          mobile: true,
          size: const Size(390, 800),
          categories: [
            for (var id = 1; id <= 11; id++)
              TopicCategory(
                id: id,
                name: 'Category $id',
                color: '0088CC',
                permission: 1,
              ),
          ],
        );
        final composer = harness.shell.visibleComposer!;
        composer.text.text = 'Keep the editor in place.';
        composer.focus.requestFocus();
        addTearDown(tester.view.resetViewInsets);
        void setKeyboard(double inset) {
          tester.view.viewInsets = FakeViewPadding(
            bottom: inset * tester.view.devicePixelRatio,
          );
        }

        setKeyboard(keyboard);
        await tester.pumpAndSettle();
        final panel = find.byType(ComposerPanel);
        final toolbar = find.byKey(const ValueKey('composer-toolbar-scroll'));
        final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
        final panelBounds = tester.getRect(panel);
        // The picker scales the sheet as a whole while it covers the composer.
        final host = tester.renderObject<RenderBox>(
          find.byKey(const ValueKey('composer-mobile-sheet')),
        );
        Rect layoutRect(Finder finder) {
          final box = tester.renderObject<RenderBox>(finder);
          return box.localToGlobal(Offset.zero, ancestor: host) & box.size;
        }

        final bounds = [
          layoutRect(panel),
          layoutRect(toolbar),
          layoutRect(viewport),
        ];
        void expectStill() {
          expect(layoutRect(panel), bounds[0]);
          expect(layoutRect(toolbar), bounds[1]);
          expect(layoutRect(viewport), bounds[2]);
        }

        await tester.tap(
          find.byKey(const ValueKey('composer-category-action')),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        final picker = find.byType(DSheetTitle);
        expect(picker, findsOneWidget);
        for (final inset in [0.0, 180.0, 330.0]) {
          setKeyboard(inset);
          await tester.pump(const Duration(milliseconds: 70));
          expectStill();
        }
        await tester.pumpAndSettle();
        for (final inset in [180.0, 0.0, 330.0]) {
          setKeyboard(inset);
          await tester.pumpAndSettle();
          expectStill();
          final surface = find
              .ancestor(of: picker, matching: find.byType(DSheetContent))
              .first;
          expect(tester.getBottomLeft(surface).dy, closeTo(800, 1));
          final search = find.descendant(
            of: surface,
            matching: find.byType(EditableText),
          );
          expect(search, findsOneWidget);
          expect(tester.getRect(search).bottom, lessThanOrEqualTo(800 - inset));
          expect(search.hitTestable(), findsOneWidget);
        }
        showDSheet<void>(
          context: tester.element(picker),
          side: DSheetSide.bottom,
          builder: (_, _) => const DSheetContent(
            side: DSheetSide.bottom,
            children: [
              DSheetHeader(
                children: [DSheetTitle(child: Text('Nested picker'))],
              ),
            ],
          ),
        ).ignore();
        await tester.pumpAndSettle();
        setKeyboard(210);
        await tester.pump();
        expectStill();
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        expect(find.text('Nested picker'), findsNothing);
        expectStill();
        final gesture = await tester.startGesture(tester.getCenter(picker));
        await gesture.moveBy(const Offset(0, 30));
        await gesture.moveBy(const Offset(0, 300));
        await tester.pump();
        expectStill();
        await gesture.up();
        await tester.pump();
        // The underlying route is current again before the sheet finishes
        // closing, while the keyboard is still handing focus back.
        setKeyboard(0);
        await tester.pump(const Duration(milliseconds: 60));
        expect(picker, findsOneWidget);
        expectStill();
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(picker, findsNothing);
        expectStill();
        expect(tester.getRect(panel), panelBounds);
        expect(composer.focus.hasFocus, isTrue);
        expect(composer.raw, 'Keep the editor in place.');

        // The keyboard may start coming back only after the picker is gone.
        if (keyboard > 0) {
          for (final inset in [60.0, 170.0, keyboard]) {
            setKeyboard(inset);
            await tester.pump(const Duration(milliseconds: 16));
            expectStill();
          }
        }

        // Once the picker is gone, real keyboard changes resize the composer.
        setKeyboard(keyboard == 0 ? 300 : 0);
        await tester.pumpAndSettle();
        expect(layoutRect(toolbar), isNot(bounds[1]));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('mobile overflow arrow scales with draft and viewport changes', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    final composer = harness.shell.visibleComposer!;
    final arrow = find.byKey(const ValueKey('composer-scroll-down'));
    final scale = find.byKey(const ValueKey('composer-scroll-down-scale'));
    final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
    double targetScale() => tester.widget<AnimatedScale>(scale).scale;
    expect(targetScale(), 0);
    expect(arrow.hitTestable(), findsNothing);

    composer.text.text = List.generate(60, (i) => 'Paragraph $i').join('\n');
    await tester.pumpAndSettle();
    expect(targetScale(), 1);
    expect(arrow.hitTestable(), findsOneWidget);
    expect(tester.widget<DButton>(arrow).shape, DButtonShape.pill);
    expect(tester.getSize(arrow).width, tester.getSize(arrow).height);
    expect(tester.widget<AnimatedScale>(scale).duration, isNot(Duration.zero));
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(targetScale(), 0);
    expect(arrow.hitTestable(), findsNothing);
    final scroll = tester.widget<CustomScrollView>(viewport).controller!;
    expect(scroll.position.extentAfter, closeTo(0, 2));

    await tester.drag(viewport, const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(targetScale(), 1);

    composer.text.text = 'Short draft';
    await tester.pumpAndSettle();
    expect(targetScale(), 0);
    composer.focus.unfocus();
    composer.text.value = TextEditingValue(
      text: List.generate(18, (i) => 'Line $i').join('\n'),
      selection: const TextSelection.collapsed(offset: 0),
    );
    await tester.pumpAndSettle();
    expect(targetScale(), 0);
    tester.view.viewInsets = FakeViewPadding(
      bottom: 330 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(targetScale(), 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('long mobile drafts keep caret above the pinned footer actions', (
    tester,
  ) async {
    final harness = await _Harness.create(
      tester,
      mobile: true,
      size: const Size(390, 800),
    );
    tester.view.viewInsets = FakeViewPadding(
      bottom: 330 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    final composer = harness.shell.visibleComposer!;
    composer.title.text = 'A long topic';
    final text = List.generate(
      60,
      (index) => 'Paragraph $index of this draft.',
    ).join('\n');
    composer.text.value = TextEditingValue(
      text: text,
      selection: const TextSelection.collapsed(offset: 0),
    );
    await tester.pumpAndSettle();
    final viewport = find.byKey(const ValueKey('composer-mobile-scroll'));
    final title = find.byKey(const ValueKey('composer-topic-title'));
    final titleField = tester.widget<EditableText>(
      find.descendant(of: title, matching: find.byType(EditableText)),
    );
    expect(titleField.style.fontSize, 22);
    expect(titleField.style.height, 1.25);
    final close = find.byKey(const ValueKey('composer-close'));
    final submit = find.byKey(const ValueKey('composer-submit'));
    final footer = find.byKey(const ValueKey('composer-footer'));
    final titleBefore = tester.getTopLeft(title);
    final fixed = [close, submit, footer];
    final bounds = fixed.map(tester.getRect).toList();
    await tester.drag(viewport, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title).dy, lessThan(titleBefore.dy - 100));
    for (var i = 0; i < fixed.length; i++) {
      expect(tester.getRect(fixed[i]), bounds[i]);
    }
    expect(close.hitTestable(), findsOneWidget);
    expect(submit.hitTestable(), findsOneWidget);
    final scrollbar = tester.widget<DScrollBar>(
      find.ancestor(of: viewport, matching: find.byType(DScrollBar)).first,
    );
    expect(scrollbar.showScrollbar, isFalse);
    final editable = find.descendant(
      of: find.byType(ComposerEditor),
      matching: find.byType(EditableText),
    );
    expect(
      tester
          .widget<EditableText>(editable)
          .scrollController!
          .position
          .maxScrollExtent,
      0,
    );
    await tester.showKeyboard(editable);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '$text\nLast line',
        selection: TextSelection.collapsed(offset: text.length + 10),
      ),
    );
    await tester.pumpAndSettle();
    final render = tester.state<EditableTextState>(editable).renderEditable;
    var caret = render.localToGlobal(
      render.getLocalRectForCaret(composer.text.selection.extent).bottomLeft,
    );
    expect(caret.dy, lessThan(tester.getTopLeft(footer).dy));
    expect(caret.dy, greaterThan(tester.getTopLeft(viewport).dy));
    tester.testTextInput.updateEditingValue(
      composer.text.value.copyWith(
        selection: const TextSelection.collapsed(offset: 0),
      ),
    );
    await tester.pumpAndSettle();
    caret = render.localToGlobal(
      render.getLocalRectForCaret(composer.text.selection.extent).topLeft,
    );
    expect(caret.dy, greaterThanOrEqualTo(tester.getTopLeft(viewport).dy));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'large text and a short keyboard viewport keep editing and submission reachable',
    (tester) async {
      await _Harness.create(
        tester,
        mobile: true,
        size: const Size(390, 650),
        textScale: 2,
      );
      tester.view.viewInsets = FakeViewPadding(
        bottom: 330 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey('composer-mobile-scroll')))
            .bottom,
        lessThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('composer-toolbar-scroll')))
              .top,
        ),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('composer-submit'))).bottom,
        lessThanOrEqualTo(320),
      );
      expect(
        tester.getSize(find.byType(ComposerEditor)).height,
        greaterThan(30),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _Harness {
  _Harness(this.shell, this.presentation);
  final ShellController shell;
  final ComposerPresentationController presentation;
  static Future<_Harness> create(
    WidgetTester tester, {
    bool mobile = false,
    bool reducedMotion = false,
    TargetPlatform? platform,
    bool includeSidebar = false,
    Size size = const Size(1000, 700),
    TextDirection direction = TextDirection.ltr,
    double textScale = 1,
    FocusNode? readerFocus,
    Widget? reader,
    double? windowCorner,
    FakeDraftStore? drafts,
    List<TopicCategory> categories = const [],
  }) async {
    const user = DiscourseUser(
      id: 7,
      username: 'sam',
      canCreateTopic: true,
      canSendPrivateMessages: true,
    );
    final shell = ShellController(
      instanceStore: FakeInstanceStore([
        instance('meta.discourse.org', user: user),
      ]),
      api: FakeDiscourseApi(
        user: user,
        feeds: const {'/latest.json': []},
        creatableFeedPaths: const {'/latest.json'},
        categoryList: categories,
      ),
      authenticator: FakeAuthenticator()
        ..keys['https://meta.discourse.org'] = 'key',
      drafts: drafts ?? FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updateStore: FakeUpdateStore(),
    );
    final presentation = ComposerPresentationController();
    addTearDown(shell.dispose);
    addTearDown(presentation.dispose);
    await shell.load();
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ShellScope(
        controller: shell,
        child: MaterialApp(
          theme: AppTheme.light.copyWith(
            platform:
                platform ??
                (mobile ? TargetPlatform.iOS : TargetPlatform.linux),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reducedMotion,
            ),
            child: DToaster(child: child!),
          ),
          home: DDirection(
            textDirection: direction,
            child: ComposerPresentationHost(
              controller: presentation,
              child: Scaffold(
                body: Row(
                  children: [
                    if (includeSidebar)
                      const SizedBox(width: 240, child: InstanceSidebar()),
                    Expanded(
                      child: WorkspacePanelCorner(
                        radius: windowCorner,
                        child: ComposerDock(
                          child: Focus(
                            focusNode: readerFocus,
                            autofocus: readerFocus != null,
                            child:
                                reader ??
                                ListView(
                                  key: const ValueKey('reader-list'),
                                  children: [
                                    for (var i = 0; i < 100; i++)
                                      Text('Post $i'),
                                  ],
                                ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await shell.openNewTopicFromSidebar();
    await tester.pumpAndSettle();
    return _Harness(shell, presentation);
  }
}

Future<void> _pickPosition(
  WidgetTester tester,
  ComposerPlacement placement,
) async {
  await tester.tap(find.byKey(const ValueKey('composer-position')));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip(placement.label));
  await tester.pumpAndSettle();
}

class _CountingPainter extends CustomPainter {
  _CountingPainter(Listenable repaint, this.onPaint) : super(repaint: repaint);

  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_CountingPainter oldDelegate) => false;
}
