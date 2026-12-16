import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/plugins/poll/poll_composer_editor.dart';
import 'package:discourse_native/src/plugins/poll/poll_composer_parser.dart';
import 'package:discourse_native/src/plugins/poll/poll_composer_sheet.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Completer<PollComposerSheetAction?>> openSheet(
    WidgetTester tester,
    PollComposerDraft draft, {
    TargetPlatform platform = TargetPlatform.android,
    bool isStaff = false,
    bool isPublished = false,
    int? voterCount,
    bool Function()? isCurrent,
  }) async {
    final result = Completer<PollComposerSheetAction?>();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark.copyWith(platform: platform),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                result.complete(
                  await showPollComposerSheet(
                    context: context,
                    draft: draft,
                    maximumOptions: 20,
                    isStaff: isStaff,
                    isPublished: isPublished,
                    voterCount: voterCount,
                    isCurrent: isCurrent,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return result;
  }

  Finder field(String label) => find.byWidgetPredicate(
    (widget) =>
        (widget is DInput && widget.labelText == label) ||
        (widget is TextField && widget.decoration?.labelText == label),
    description: 'TextField labelled $label',
  );

  Future<void> tapSheetAction(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('adaptive presentation', () {
    testWidgets('uses a modal on desktop', (tester) async {
      final draft = PollComposerDraft.newPoll(
        name: 'poll',
        defaultPublic: false,
      );

      final desktopResult = await openSheet(
        tester,
        draft,
        platform: TargetPlatform.macOS,
      );
      final semantics = tester.ensureSemantics();
      try {
        expect(
          tester
              .getSemantics(find.text('Add poll'))
              .getSemanticsData()
              .headingLevel,
          1,
        );
      } finally {
        semantics.dispose();
      }
      expect(find.byType(DDialogContent), findsOneWidget);
      expect(find.byType(DSheetContent), findsNothing);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(await desktopResult.future, isNull);
    });

    testWidgets('uses a sheet on touch platforms', (tester) async {
      await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: false),
      );

      expect(find.byType(DDialogContent), findsNothing);
      expect(find.byType(DSheetContent), findsOneWidget);
      expect(find.byType(PollComposerSheet), findsOneWidget);
    });

    testWidgets('centers the option actions beside each phone input', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: true),
        platform: TargetPlatform.iOS,
      );

      for (final index in [0, 1]) {
        final editor = find.descendant(
          of: field('Option ${index + 1}'),
          matching: find.byType(EditableText),
        );
        final inputCenter = tester.getCenter(editor).dy;
        for (final label in [
          'Move option up',
          'Move option down',
          'Remove option',
        ]) {
          final buttonCenter = tester
              .getCenter(find.byTooltip(label).at(index))
              .dy;
          expect(
            buttonCenter,
            closeTo(inputCenter, 1),
            reason: '$label for option ${index + 1}',
          );
        }
      }
    });
  });

  group('new poll creation', () {
    testWidgets('creates a regular poll through the sheet', (tester) async {
      final result = await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: true),
      );

      expect(find.text('Add poll'), findsOneWidget);
      await tester.enterText(field('Title (optional)'), 'Lunch');
      await tester.enterText(field('Option 1'), 'Soup');
      await tester.enterText(field('Option 2'), 'Salad');
      await tapSheetAction(tester, 'Apply');

      final action = await result.future;
      expect(action?.type, PollComposerSheetActionType.apply);
      expect(action?.draft?.title, 'Lunch');
      expect(action?.draft?.options, ['Soup', 'Salad']);
      expect(action?.draft?.publicVoters, isTrue);
    });

    testWidgets('shows validation without closing the sheet', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await openSheet(
          tester,
          PollComposerDraft.newPoll(name: 'poll', defaultPublic: false),
        );
        await tester.enterText(field('Option 1'), 'Same');
        await tester.enterText(field('Option 2'), 'Same');
        await tapSheetAction(tester, 'Apply');

        final error = find.byKey(const ValueKey('poll-sheet-error'));
        expect(error, findsOneWidget);
        expect(
          tester.getSemantics(error),
          isSemantics(
            label: 'Poll options must be unique.',
            isLiveRegion: true,
          ),
        );
        expect(find.text('Add poll'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('requires a date and time for automatic close', (tester) async {
      await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: false),
      );
      await tester.enterText(field('Option 1'), 'A');
      await tester.enterText(field('Option 2'), 'B');
      final automaticClose = find.text('Automatic close');
      await tester.ensureVisible(automaticClose);
      await tester.pumpAndSettle();
      await tester.tap(automaticClose);
      await tester.pumpAndSettle();
      await tapSheetAction(tester, 'Apply');

      expect(
        find.text('Automatic close needs a date and time.'),
        findsOneWidget,
      );
    });

    testWidgets('writes an offset-less close time as local time', (
      tester,
    ) async {
      final result = await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: false),
      );
      await tester.enterText(field('Option 1'), 'A');
      await tester.enterText(field('Option 2'), 'B');
      final automaticClose = find.text('Automatic close');
      await tester.ensureVisible(automaticClose);
      await tester.pumpAndSettle();
      await tester.tap(automaticClose);
      await tester.pumpAndSettle();
      await tester.enterText(field('Close date and time'), '2026-08-30T18:00');
      await tapSheetAction(tester, 'Apply');
      final action = await result.future;

      final close = parsePollComposerBlocks(
        action!.draft!.serialize(),
      ).single.attribute('close')!;
      final written = DateTime.parse(close);
      expect(written.isUtc, isTrue, reason: '$close carries no offset');
      expect(written.isAtSameMomentAs(DateTime(2026, 8, 30, 18)), isTrue);
    });
  });

  group('existing poll editing', () {
    for (final changed in [false, true]) {
      testWidgets(
        '${changed ? 'validates a changed' : 'preserves an untouched'} legacy overflowing close',
        (tester) async {
          const source =
              '[poll close=" 2027-01-32T12:00Z "]\n* A\n* B\n[/poll]';
          final result = await openSheet(
            tester,
            PollComposerDraft.fromBlock(parsePollComposerBlocks(source).single),
          );
          await tester.enterText(field('Title (optional)'), 'Lunch');
          if (changed) {
            await tester.enterText(
              field('Close date and time'),
              '2027-01-30T25:61Z',
            );
          }
          await tapSheetAction(tester, 'Apply');

          if (changed) {
            expect(result.isCompleted, isFalse);
            expect(
              find.text(
                'Automatic close must be a valid ISO-8601 date and time.',
              ),
              findsOneWidget,
            );
            await tester.drag(find.byType(DSheetTitle), const Offset(0, 400));
            await tester.pumpAndSettle();
            expect(await result.future, isNull);
          } else {
            final action = await result.future;
            expect(action?.draft?.title, 'Lunch');
            expect(
              action?.draft?.serialize(),
              contains('close=" 2027-01-32T12:00Z "'),
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('preserves an untouched close value exactly', (tester) async {
      const source =
          '[poll close=" 2026-08-30T18:00:00Z "]\n'
          '* A\n'
          '* B\n'
          '[/poll]';
      final result = await openSheet(
        tester,
        PollComposerDraft.fromBlock(parsePollComposerBlocks(source).single),
      );

      await tapSheetAction(tester, 'Apply');
      final action = await result.future;

      expect(action?.draft?.close, ' 2026-08-30T18:00:00Z ');
      expect(action?.draft?.serialize(), source);
    });

    testWidgets('edits and reorders a multiple-choice poll', (tester) async {
      final result = await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: false).copyWith(
          type: ComposerPollType.multiple,
          options: ['A', 'B', 'C'],
          minimum: 1,
          maximum: 2,
        ),
      );

      await tester.tap(find.byTooltip('Move option down').first);
      await tester.pump();
      final removeLast = find.byTooltip('Remove option').last;
      await tester.ensureVisible(removeLast);
      await tester.pumpAndSettle();
      await tester.tap(removeLast);
      await tester.pump();
      await tapSheetAction(tester, 'Apply');

      final action = await result.future;
      expect(action?.draft?.type, ComposerPollType.multiple);
      expect(action?.draft?.options, ['B', 'A']);
      expect(action?.draft?.minimum, 1);
      expect(action?.draft?.maximum, 2);
    });

    testWidgets('updates a number poll from its inclusive range fields', (
      tester,
    ) async {
      final result = await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: true).copyWith(
          type: ComposerPollType.number,
          minimum: 0,
          maximum: 10,
          step: 2,
        ),
      );

      await tester.enterText(field('Minimum'), '2');
      await tester.enterText(field('Maximum'), '8');
      await tester.enterText(field('Step'), '2');
      await tapSheetAction(tester, 'Apply');

      final action = await result.future;
      expect(action?.draft?.type, ComposerPollType.number);
      expect(action?.draft?.minimum, 2);
      expect(action?.draft?.maximum, 8);
      expect(action?.draft?.step, 2);
    });
  });

  group('editor safety and removal', () {
    testWidgets('leaves a stale composer unchanged with an explanation', (
      tester,
    ) async {
      await openSheet(
        tester,
        PollComposerDraft.newPoll(name: 'poll', defaultPublic: false),
        isCurrent: () => false,
      );
      await tester.enterText(field('Option 1'), 'A');
      await tester.enterText(field('Option 2'), 'B');
      await tapSheetAction(tester, 'Apply');

      expect(
        find.text(
          'The composer changed while this poll was open. Nothing was changed.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps ranked choice locked and explains why', (tester) async {
      const source =
          '[poll type=ranked_choice]\n'
          '* A\n'
          '* B\n'
          '[/poll]';
      await openSheet(
        tester,
        PollComposerDraft.fromBlock(parsePollComposerBlocks(source).single),
      );

      expect(find.text('Ranked choice'), findsOneWidget);
      await tester.tap(find.text('Ranked choice'));
      await tester.pumpAndSettle();
      expect(find.byType(DPopoverContent), findsNothing);
      expect(
        find.textContaining('Ranked-choice polls keep their type'),
        findsOneWidget,
      );
    });

    testWidgets('confirms published removal with the voter count', (
      tester,
    ) async {
      const source = '[poll]\n* A\n* B\n[/poll]';
      final result = await openSheet(
        tester,
        PollComposerDraft.fromBlock(parsePollComposerBlocks(source).single),
        isPublished: true,
        voterCount: 12,
      );
      await tapSheetAction(tester, 'Remove');

      expect(find.textContaining('12 voters'), findsOneWidget);
      await tester.tap(find.text('Remove poll'));
      await tester.pumpAndSettle();
      expect((await result.future)?.type, PollComposerSheetActionType.remove);
    });
  });
}
