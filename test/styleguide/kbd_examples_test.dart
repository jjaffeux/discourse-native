import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/styleguide/examples/kbd_examples.dart';
import 'package:discourse_native/src/styleguide/styleguide_theme.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/finders.dart';

void main() {
  testWidgets('kbd examples fit narrow and wide previews at 200 percent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final palette in [StyleguideTheme.light, StyleguideTheme.plum]) {
      final theme = palette.resolve(AppTheme.light);
      for (final width in [240.0, 360.0, 900.0]) {
        tester.view.physicalSize = Size(width, 1000);
        for (final direction in TextDirection.values) {
          for (final example in kbdExamples.examples) {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                      disableAnimations: true,
                    ),
                    child: DDirection(
                      textDirection: direction,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(DSpacing.lg),
                        child: Builder(builder: example.builder),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: '${palette.name} ${example.title}: $width, $direction',
            );
          }
        }
      }
    }
  });

  testWidgets('platform rows use their own notation on any desktop host', (
    tester,
  ) async {
    final example = kbdExamples.examples.singleWhere(
      (example) => example.title == 'Platform modifiers and named keys',
    );
    for (final host in [TargetPlatform.linux, TargetPlatform.macOS]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light.copyWith(platform: host),
          home: Scaffold(body: Builder(builder: example.builder)),
        ),
      );
      List<String?> keycaps(String row) => tester
          .widgetList<DKbd>(
            find.descendant(
              of: find
                  .ancestor(of: find.text(row), matching: find.byType(Wrap))
                  .first,
              matching: find.byType(DKbd),
            ),
          )
          .map((kbd) => kbd.label)
          .toList();
      expect(keycaps('macOS'), ['⌃', '⌥', '⇧', '⌘', '←'], reason: host.name);
      expect(keycaps('linux'), [
        'Ctrl',
        'Alt',
        'Shift',
        'Meta',
        '←',
      ], reason: host.name);
    }
  });

  testWidgets(
    'small outline buttons carry keycaps at their inline ends and activate by pointer and keyboard',
    (tester) async {
      final theme = ValueNotifier(
        AppTheme.light.copyWith(platform: TargetPlatform.macOS),
      );
      addTearDown(theme.dispose);
      final semantics = tester.ensureSemantics();
      try {
        await _pumpLive(tester, theme, const KbdActionSample());
        final buttons = tester
            .widgetList<DButton>(find.byType(DButton))
            .toList();
        expect(buttons, hasLength(2));
        for (final button in buttons) {
          expect(button.variant, DButtonVariant.outline);
          expect(button.size, DButtonSize.small);
          expect(button.iconPosition, DButtonIconPosition.end);
        }
        final accept = find.widgetWithText(DButton, 'Accept');
        final enter = find.descendant(
          of: accept,
          matching: find.widgetWithText(DKbd, '⏎'),
        );
        final cancel = find.widgetWithText(DButton, 'Cancel');
        final escape = find.descendant(
          of: cancel,
          matching: find.widgetWithText(DKbd, 'Esc'),
        );
        expect(enter, findsOneWidget);
        expect(escape, findsOneWidget);
        final label = tester.getRect(find.text('Accept'));
        final cap = tester.getRect(enter);
        final surface = tester.getRect(
          find.descendant(of: accept, matching: find.byType(FilledButton)),
        );
        expect(cap.left, greaterThan(label.right));
        expect(cap.right, lessThan(surface.right));
        expect(cap.height, 20);
        expect(
          tester.getSemantics(find.bySemanticsLabel('Accept, Enter')),
          isSemantics(label: 'Accept, Enter', isButton: true),
        );
        expect(
          tester.getSemantics(find.bySemanticsLabel('Cancel, Escape')),
          isSemantics(label: 'Cancel, Escape', isButton: true),
        );
        await tester.tap(accept);
        await tester.pump();
        expect(find.text('Accepted.'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.text('Cancelled.'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'button-group tooltips show keycaps with the live tint and run their shortcuts',
    (tester) async {
      final theme = ValueNotifier(
        AppTheme.light.copyWith(platform: TargetPlatform.macOS),
      );
      addTearDown(theme.dispose);
      final semantics = tester.ensureSemantics();
      try {
        await _pumpLive(tester, theme, const KbdTooltipSample());
        expect(
          find.descendant(
            of: find.byType(DButtonGroup),
            matching: find.byType(DButton),
          ),
          findsNWidgets(2),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(find.text('Save')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Save Changes'), findsOneWidget);
        final hint = find.descendant(
          of: find.byType(DShortcutKeycaps),
          matching: find.widgetWithText(DKbd, 'S'),
        );
        expect(hint, findsOneWidget);
        for (final palette in [
          StyleguideTheme.light,
          StyleguideTheme.dark,
          StyleguideTheme.forest,
          StyleguideTheme.plum,
        ]) {
          theme.value = palette
              .resolve(AppTheme.light)
              .copyWith(platform: TargetPlatform.macOS);
          await tester.pumpAndSettle();
          expect(find.text('Save Changes'), findsOneWidget);
          final tokens = theme.value.extension<DTokens>()!;
          final foreground = tokens.foreground;
          final surface = tester.widget<AnimatedContainer>(
            find.descendant(of: hint, matching: find.byType(AnimatedContainer)),
          );
          expect((surface.decoration! as BoxDecoration).color, tokens.muted);
          final label = tester.widget<AnimatedDefaultTextStyle>(
            find.descendant(
              of: hint,
              matching: find.byType(AnimatedDefaultTextStyle),
            ),
          );
          expect(label.style.color, foreground);
        }
        await mouse.moveTo(const Offset(790, 590));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Save Changes'), findsNothing);
        await mouse.moveTo(tester.getCenter(find.text('Print')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Print Document'), findsOneWidget);
        expect(find.widgetWithText(DKbd, 'Ctrl'), findsOneWidget);
        expect(find.widgetWithText(DKbd, 'P'), findsOneWidget);
        await mouse.moveTo(const Offset(790, 590));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pump();
        expect(find.text('Saved changes.'), findsOneWidget);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(find.text('Printed document.'), findsOneWidget);
        // Long press uses the same overlay and can outlive the touch release.
        await tester.longPress(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Save Changes'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'a clipped tooltip group scrolls by keyboard and keeps its shortcuts',
    (tester) async {
      final theme = ValueNotifier(
        AppTheme.light.copyWith(platform: TargetPlatform.macOS),
      );
      addTearDown(theme.dispose);
      await _pumpLive(
        tester,
        theme,
        const Align(
          alignment: AlignmentDirectional.topStart,
          child: SizedBox(width: 116, child: KbdTooltipSample()),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = find.descendant(
        of: find.byType(KbdTooltipSample),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(viewport).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('Printed document.'), findsOneWidget);
    },
  );

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      '${platform.name} search chord focuses the grouped input and preserves query through live theme and direction',
      (tester) async {
        final theme = ValueNotifier(
          AppTheme.light.copyWith(platform: platform),
        );
        final rtl = ValueNotifier(false);
        addTearDown(theme.dispose);
        addTearDown(rtl.dispose);
        await _pumpLive(
          tester,
          theme,
          ValueListenableBuilder(
            valueListenable: rtl,
            builder: (_, value, child) => DDirection(
              textDirection: value ? TextDirection.rtl : TextDirection.ltr,
              child: child!,
            ),
            child: const KbdInputSample(),
          ),
        );
        final apple = platform != TargetPlatform.linux;
        final addon = find.descendant(
          of: find.byType(DInputGroupAddon).last,
          matching: find.byType(DKbd),
        );
        final mobile = platform == TargetPlatform.iOS;
        expect(addon, mobile ? findsNothing : findsNWidgets(2));
        expect(
          find.descendant(of: addon, matching: find.text(apple ? '⌘' : 'Ctrl')),
          mobile ? findsNothing : findsOneWidget,
        );
        expect(
          find.descendant(of: addon, matching: find.text('K')),
          mobile ? findsNothing : findsOneWidget,
        );
        expect(find.dIcon(DIcons.magnifyingGlass), findsOneWidget);
        expect(tester.getSize(find.byType(DInputGroup)).width, 320);
        final input = tester
            .widget<DInputGroupInput>(find.byType(DInputGroupInput))
            .focusNode!;
        expect(input.hasFocus, isFalse);
        final modifier = apple
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(input.hasFocus, isTrue);
        await tester.enterText(find.byType(EditableText), 'community');
        theme.value = StyleguideTheme.plum
            .resolve(AppTheme.light)
            .copyWith(platform: platform);
        rtl.value = true;
        await tester.pumpAndSettle();
        expect(input.hasFocus, isTrue);
        expect(find.text('Query: community'), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          'community',
        );
        if (!mobile) {
          expect(
            Directionality.of(tester.element(find.byType(DKbd).first)),
            TextDirection.rtl,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _pumpLive(
  WidgetTester tester,
  ValueNotifier<ThemeData> theme,
  Widget child,
) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: ValueListenableBuilder(
        valueListenable: theme,
        builder: (_, value, child) => Theme(data: value, child: child!),
        child: SingleChildScrollView(child: child),
      ),
    ),
  ),
);
