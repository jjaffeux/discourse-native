import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/site_appearance.dart';
import 'package:discourse_native/src/styleguide/styleguide_theme.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/button_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpMenu(
    WidgetTester tester, {
    Widget? child,
    TextDirection direction = TextDirection.ltr,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: Center(child: child ?? const _MenuHarness()),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a desktop menu preview stays open when pinned from its row', (
    tester,
  ) async {
    var activations = 0;
    await pumpMenu(
      tester,
      theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
      child: DDropdownMenu(
        hoverPreview: true,
        content: DDropdownMenuContent(
          children: [
            DDropdownMenuItem(
              closeOnSelect: false,
              onPressed: () => activations++,
              child: const Text('Preview action'),
            ),
          ],
        ),
        child: DDropdownMenuTrigger.button(label: const Text('Open')),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Open')));
    await tester.pumpAndSettle();
    final action = find.text('Preview action');
    expect(action, findsOneWidget);

    final row = tester.getCenter(action);
    await mouse.moveTo(row);
    await mouse.down(row);
    await mouse.up();
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 200));
    expect(activations, 1);
    expect(action, findsOneWidget);

    await mouse.down(Offset.zero);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(action, findsNothing);
  });

  testWidgets('an open menu follows a changed variant', (tester) async {
    final variant = ValueNotifier(DPopoverVariant.standard);
    addTearDown(variant.dispose);
    await pumpMenu(
      tester,
      child: ValueListenableBuilder(
        valueListenable: variant,
        builder: (context, value, _) => DDropdownMenu(
          content: DDropdownMenuContent(
            variant: value,
            children: const [
              DDropdownMenuItem(onPressed: _noop, child: Text('Action')),
            ],
          ),
          child: DDropdownMenuTrigger.button(label: const Text('Open')),
        ),
      ),
    );
    await open(tester);
    Color surface() => DTokens.of(tester.element(find.text('Action'))).surface;
    final standard = surface();

    variant.value = DPopoverVariant.timeline;
    await tester.pumpAndSettle();

    expect(surface(), isNot(standard));
  });

  testWidgets('forwards an explicit popup radius to the Native surface', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        content: const DDropdownMenuContent(
          cornerRadius: 12,
          children: [
            DDropdownMenuItem(onPressed: _noop, child: Text('Action')),
          ],
        ),
        child: DDropdownMenuTrigger.button(label: const Text('Open')),
      ),
    );
    await open(tester);

    expect(
      tester.widget<DPopoverContent>(find.byType(DPopoverContent)).cornerRadius,
      12,
    );
    expect(
      tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(DPopoverContent),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .any((box) => box.borderRadius == BorderRadius.circular(12)),
      isTrue,
    );
  });

  for (final dark in [false, true]) {
    testWidgets('closing dropdown clears expanded fill immediately ($dark)', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pumpMenu(
        tester,
        theme: (dark ? AppTheme.dark : AppTheme.light).copyWith(
          platform: TargetPlatform.macOS,
        ),
        child: DDropdownMenu(
          content: const DDropdownMenuContent(
            children: [
              DDropdownMenuItem(onPressed: _noop, child: Text('Action')),
            ],
          ),
          child: DDropdownMenuTrigger.button(
            label: const Text('Open'),

            focusNode: focus,
          ),
        ),
      );
      final trigger = find.byType(DButton);
      final restingFill = buttonSurface(tester, of: trigger).color;
      Color paintedFill() => tester
          .widgetList<DecoratedBox>(
            find.descendant(of: trigger, matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<DButtonDecoration>()
          .single
          .color;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> click(Offset position) async {
        await mouse.moveTo(position);
        await mouse.down(position);
        await mouse.up();
      }

      for (final dismissal in ['selection', 'outside', 'escape', 'trigger']) {
        for (var visit = 0; visit < 2; visit++) {
          if (dismissal == 'escape') {
            focus.requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            await click(tester.getCenter(trigger));
          }
          await mouse.moveTo(Offset.zero);
          await tester.pumpAndSettle();
          expect(tester.widget<DButton>(trigger).expanded, isTrue);

          switch (dismissal) {
            case 'selection':
              await click(tester.getCenter(find.text('Action')));
            case 'outside':
              await click(const Offset(10, 10));
            case 'escape':
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            case 'trigger':
              await mouse.moveTo(tester.getCenter(trigger));
              await tester.pumpAndSettle();
              await click(tester.getCenter(trigger));
          }
          await tester.pump();
          expect(tester.widget<DButton>(trigger).expanded, isFalse);
          final closedFill = buttonSurface(tester, of: trigger).color;
          if (dismissal != 'trigger') expect(closedFill, restingFill);
          for (final elapsed in [0, 16, 32, 75, 150]) {
            await tester.pump(Duration(milliseconds: elapsed));
            expect(
              paintedFill().toARGB32(),
              closedFill.toARGB32(),
              reason: '$dismissal frame +$elapsed ms, visit $visit',
            );
          }
          expect(find.text('Action'), findsNothing);
          if (dismissal != 'outside') expect(focus.hasFocus, isTrue);
        }
      }
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('separators paint visible full-width lines in $direction', (
      tester,
    ) async {
      final theme = ValueNotifier(AppTheme.light);
      addTearDown(theme.dispose);
      final capture = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: ValueListenableBuilder(
            valueListenable: theme,
            builder: (context, value, _) => MaterialApp(
              theme: value.copyWith(platform: TargetPlatform.macOS),
              home: Scaffold(
                body: Directionality(
                  textDirection: direction,
                  child: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                    ),
                    child: Center(
                      child: DDropdownMenu(
                        content: const DDropdownMenuContent(
                          width: 220,
                          children: [
                            DDropdownMenuItem(
                              onPressed: _noop,
                              child: Text('First'),
                            ),
                            DDropdownMenuSeparator(),
                            DDropdownMenuItem(
                              onPressed: _noop,
                              child: Text('Last'),
                            ),
                          ],
                        ),
                        child: DDropdownMenuTrigger.button(
                          label: const Text('Open'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await open(tester);
      final separator = find.byType(DDropdownMenuSeparator);
      for (final value in [
        AppTheme.light,
        AppTheme.dark,
        StyleguideTheme.forest.resolve(AppTheme.light),
        StyleguideTheme.plum.resolve(AppTheme.dark),
        for (final dark in [false, true])
          AppTheme.fromPalette(
            ResolvedSitePalette.fromJson({
              'primary': dark ? 0xFFDDDDDD : 0xFF222222,
              'secondary': dark ? 0xFF222222 : 0xFFFFFFFF,
              'tertiary': 0xFF0088CC,
              // Site content dividers can match the floating menu surface.
              'contentBorderColor': dark ? 0xFF303030 : 0xFFFFFFFF,
              'secondaryVeryHigh': dark ? 0xFF303030 : 0xFFFFFFFF,
            }),
          ),
      ]) {
        theme.value = value;
        await tester.pumpAndSettle();
        expect(separator, findsOneWidget);
        final line = find.descendant(
          of: separator,
          matching: find.byType(ColoredBox),
        );
        final lineRect = tester.getRect(line);
        final menuRect = tester.getRect(find.byType(DDropdownMenuContent));
        expect(lineRect.width, menuRect.width);
        expect(lineRect.left, menuRect.left);
        expect(lineRect.height, 1);
        expect(tester.getSize(separator).height, 9);
        final boundary =
            capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final pixels = (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            Color pixel(Offset point) {
              final local = boundary.globalToLocal(point) * 2;
              final index =
                  (local.dy.floor() * image.width + local.dx.floor()) * 4;
              return Color.fromARGB(
                data.getUint8(index + 3),
                data.getUint8(index),
                data.getUint8(index + 1),
                data.getUint8(index + 2),
              );
            }

            return [
              pixel(lineRect.center),
              pixel(Offset(lineRect.left + 2, lineRect.center.dy)),
              pixel(lineRect.center.translate(0, -2)),
            ];
          } finally {
            image.dispose();
          }
        }))!;
        expect(_contrast(pixels[0], pixels[2]), greaterThan(1.2));
        expect(pixels[1], pixels[0]);
        final tokens = DTokens.of(tester.element(separator));
        if (_contrast(tokens.border, tokens.surface) > 1.4) {
          expect(pixels[0], tokens.border);
        }
        expect(tester.takeException(), isNull);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(
        tester.binding.focusManager.primaryFocus?.debugLabel,
        contains('Last'),
      );
    });
  }

  testWidgets(
    'pointer opens, focuses first enabled item, selects and restores',
    (tester) async {
      await pumpMenu(tester);
      await open(tester);
      expect(find.text('Disabled API'), findsOneWidget);
      expect(
        tester.binding.focusManager.primaryFocus?.debugLabel,
        contains('Profile'),
      );

      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      expect(find.text('Billing selected'), findsOneWidget);
      expect(find.text('Disabled API'), findsNothing);
      expect(
        tester.binding.focusManager.primaryFocus?.debugLabel,
        contains('trigger'),
      );
    },
  );

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.fuchsia,
    TargetPlatform.macOS,
  ]) {
    testWidgets('initial row highlight and keyboard navigation on $platform', (
      tester,
    ) async {
      await pumpMenu(tester, theme: ThemeData(platform: platform));
      await open(tester);

      Color rowColor(String label) {
        final row = tester.widget<Container>(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Container && widget.decoration is BoxDecoration,
                ),
              )
              .first,
        );
        return (row.decoration! as BoxDecoration).color!;
      }

      expect(
        rowColor('Profile'),
        platform == TargetPlatform.macOS
            ? isNot(Colors.transparent)
            : Colors.transparent,
      );
      expect(rowColor('Billing'), Colors.transparent);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(rowColor('Profile'), Colors.transparent);
      expect(rowColor('Billing'), isNot(Colors.transparent));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Billing selected'), findsOneWidget);

      await open(tester);
      expect(
        rowColor('Profile'),
        platform == TargetPlatform.macOS
            ? isNot(Colors.transparent)
            : Colors.transparent,
      );
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      expect(find.text('Disabled API'), findsNothing);
    });
  }

  testWidgets('Return and Space open, and navigation skips disabled rows', (
    tester,
  ) async {
    await pumpMenu(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Profile'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Billing'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Support'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Profile'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Support'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Disabled API'), findsNothing);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('trigger'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Disabled API'), findsOneWidget);
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Profile'),
    );
  });

  testWidgets('live labels, enabled state and focus nodes retain row order', (
    tester,
  ) async {
    final revision = ValueNotifier(0);
    final first = FocusNode(debugLabel: 'First original');
    final replacement = FocusNode(debugLabel: 'First replacement');
    final second = FocusNode(debugLabel: 'Second');
    addTearDown(revision.dispose);
    addTearDown(first.dispose);
    addTearDown(replacement.dispose);
    addTearDown(second.dispose);
    await pumpMenu(
      tester,
      child: ValueListenableBuilder<int>(
        valueListenable: revision,
        builder: (context, value, _) => DDropdownMenu(
          content: DDropdownMenuContent(
            children: [
              DDropdownMenuItem(
                focusNode: value < 2 ? first : replacement,
                onPressed: value == 1 ? null : () {},
                child: Text('First $value'),
              ),
              DDropdownMenuItem(
                focusNode: second,
                onPressed: () {},
                child: const Text('Second'),
              ),
            ],
          ),
          child: DDropdownMenuTrigger(
            builder: (context, menu) => DButton(
              focusNode: menu.focusNode,
              label: const Text('Open'),
              onPressed: menu.toggle,
            ),
          ),
        ),
      ),
    );
    await open(tester);
    expect(first.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    revision.value = 1;
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(second.hasFocus, isTrue);

    revision.value = 2;
    await tester.pump();
    expect(second.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(replacement.hasFocus, isTrue);
    expect(first.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(second.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(replacement.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('First 2'), findsNothing);
    // Borrowed nodes remain usable after the menu is unmounted.
    await tester.pumpWidget(const SizedBox.shrink());
    replacement.requestFocus();
    expect(tester.takeException(), isNull);
  });

  Future<ValueNotifier<List<String>>> pumpKeyedRows(
    WidgetTester tester,
    List<String> initial,
  ) async {
    final rows = ValueNotifier(initial);
    addTearDown(rows.dispose);
    await pumpMenu(
      tester,
      child: ValueListenableBuilder<List<String>>(
        valueListenable: rows,
        builder: (context, labels, _) => DDropdownMenu(
          content: DDropdownMenuContent(
            children: [
              for (final label in labels)
                DDropdownMenuItem(
                  key: ValueKey(label),
                  onPressed: _noop,
                  child: Text(label),
                ),
            ],
          ),
          child: DDropdownMenuTrigger.button(label: const Text('Open')),
        ),
      ),
    );
    await open(tester);
    return rows;
  }

  String? focusedRow(WidgetTester tester) =>
      tester.binding.focusManager.primaryFocus?.debugLabel;

  testWidgets('a row mounted above open rows is navigated in screen order', (
    tester,
  ) async {
    final rows = await pumpKeyedRows(tester, ['Bravo', 'Charlie']);
    expect(focusedRow(tester), 'Dropdown item Bravo');

    // A refreshed list inserts a row above rows that registered first.
    rows.value = ['Alpha', 'Bravo', 'Charlie'];
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(focusedRow(tester), 'Dropdown item Alpha');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(focusedRow(tester), 'Dropdown item Charlie');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Alpha');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Bravo');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Charlie');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(focusedRow(tester), 'Dropdown item Bravo');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(focusedRow(tester), 'Dropdown item Alpha');
  });

  testWidgets('reordered rows are navigated in screen order', (tester) async {
    final rows = await pumpKeyedRows(tester, ['Alpha', 'Bravo', 'Charlie']);

    rows.value = ['Charlie', 'Alpha', 'Bravo'];
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(focusedRow(tester), 'Dropdown item Charlie');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Alpha');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Bravo');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Charlie');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(focusedRow(tester), 'Dropdown item Bravo');
  });

  testWidgets('typeahead cycles matches in screen order', (tester) async {
    final rows = await pumpKeyedRows(tester, ['Xray', 'Bravo 2', 'Bravo 3']);
    expect(focusedRow(tester), 'Dropdown item Xray');

    rows.value = ['Xray', 'Bravo 1', 'Bravo 2', 'Bravo 3'];
    await tester.pump();

    for (final expected in ['Bravo 1', 'Bravo 2', 'Bravo 3', 'Bravo 1']) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      expect(focusedRow(tester), 'Dropdown item $expected');
    }
  });

  testWidgets('a mounted submenu keeps its rows out of the parent order', (
    tester,
  ) async {
    await pumpMenu(tester, child: const _SubmenuHarness());
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.byType(DPopoverContent), findsNWidgets(2));
    expect(
      tester.getSize(find.byType(DPopoverContent).last).width,
      closeTo(96, 0.1),
    );

    BoxDecoration surfaceDecoration(Finder content) => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: content, matching: find.byType(DecoratedBox)),
        )
        .map((widget) => widget.decoration)
        .whereType<BoxDecoration>()
        .firstWhere(
          (decoration) => decoration.borderRadius == BorderRadius.circular(10),
        );
    final rootShadow = surfaceDecoration(find.byType(DPopoverContent).first);
    final submenuShadow = surfaceDecoration(find.byType(DPopoverContent).last);
    expect(rootShadow.boxShadow, isNull);
    expect(submenuShadow.boxShadow, isNull);

    expect(focusedRow(tester), 'Dropdown item Email');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(focusedRow(tester), 'Dropdown item Message');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(focusedRow(tester), 'Dropdown item Email');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    // The submenu is still mounted beneath its parent row while it closes.
    expect(find.text('Email'), findsOneWidget);
    expect(focusedRow(tester), 'Dropdown item Invite users');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(focusedRow(tester), 'Dropdown item Invite users');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(focusedRow(tester), 'Dropdown item Team');
    await tester.pumpAndSettle();
  });

  for (final autofocus in [true, false]) {
    testWidgets('deferred enabled items respect autofocus=$autofocus', (
      tester,
    ) async {
      final revision = ValueNotifier(0);
      final first = FocusNode(debugLabel: 'First');
      final second = FocusNode(debugLabel: 'Second');
      addTearDown(revision.dispose);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await pumpMenu(
        tester,
        child: DDropdownMenu(
          content: DDropdownMenuContent(
            autofocus: autofocus,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: revision,
                builder: (context, value, _) => DDropdownMenuGroup(
                  children: [
                    DDropdownMenuItem(
                      focusNode: first,
                      onPressed: value == 0 ? null : () {},
                      child: Text('First $value'),
                    ),
                    DDropdownMenuItem(
                      focusNode: second,
                      onPressed: value == 0 ? null : () {},
                      child: Text('Second $value'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          child: DDropdownMenuTrigger(
            builder: (context, state) => DButton(
              label: const Text('Open'),
              onPressed: state.toggle,
              focusNode: state.focusNode,
            ),
          ),
        ),
      );
      await open(tester);
      expect(first.hasFocus, isFalse);
      expect(second.hasFocus, isFalse);
      revision.value = 1;
      await tester.pumpAndSettle();
      expect(first.hasFocus, autofocus);
      if (autofocus) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      revision.value = 2;
      await tester.pumpAndSettle();
      expect(first.hasFocus, isFalse);
      expect(second.hasFocus, autofocus);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('re-enabled items leave focus where their action put it', (
    tester,
  ) async {
    final enabled = ValueNotifier(true);
    final editor = FocusNode(debugLabel: 'Editor');
    final files = FocusNode(debugLabel: 'Files');
    addTearDown(enabled.dispose);
    addTearDown(editor.dispose);
    addTearDown(files.dispose);
    await pumpMenu(
      tester,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Focus(focusNode: editor, child: const SizedBox.square(dimension: 8)),
          // The owner rebuilds the whole menu, as the composer's upload
          // button does while its picker is open.
          ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (context, value, _) => DDropdownMenu(
              content: DDropdownMenuContent(
                children: [
                  DDropdownMenuItem(
                    focusNode: files,
                    onPressed: value ? () {} : null,
                    child: const Text('Files'),
                  ),
                  DDropdownMenuItem(
                    onPressed: value ? () => enabled.value = false : null,
                    child: const Text('Photos'),
                  ),
                ],
              ),
              child: DDropdownMenuTrigger(
                builder: (context, state) => DButton(
                  label: const Text('Open'),
                  onPressed: state.toggle,
                  focusNode: state.focusNode,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    await open(tester);
    expect(files.hasFocus, isTrue);

    // An action disables the menu while it awaits a dialog, then refocuses
    // its editor and re-enables the items before the menu has finished
    // closing.
    await tester.tap(find.text('Photos'));
    await tester.pump();
    expect(files.hasFocus, isFalse);
    editor.requestFocus();
    enabled.value = true;
    await tester.pump();
    await tester.pump();
    expect(editor.hasFocus, isTrue);
    expect(files.hasFocus, isFalse);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('typeahead wraps from the active row', (tester) async {
    await pumpMenu(tester);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pump();
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Settings'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pump();
    expect(
      tester.binding.focusManager.primaryFocus?.debugLabel,
      contains('Support'),
    );
  });

  testWidgets(
    'fitting menu ignores scrolling, Space activates, and disabled rows stay inert',
    (tester) async {
      await pumpMenu(tester);
      await open(tester);
      expect(find.byType(DScrollViewport), findsNothing);
      expect(find.byType(DScrollBar), findsNothing);
      final initialTop = tester.getTopLeft(find.text('Profile')).dy;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.text('Profile')),
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Profile')).dy, initialTop);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('Profile selected'), findsOneWidget);

      await open(tester);
      await tester.tap(find.text('Disabled API'));
      await tester.pump();
      expect(find.text('Disabled API'), findsOneWidget);
      expect(find.text('Profile selected'), findsOneWidget);
    },
  );

  testWidgets('disabling a pressed row releases its pressed fill', (
    tester,
  ) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await pumpMenu(
      tester,
      child: ValueListenableBuilder<bool>(
        valueListenable: enabled,
        builder: (context, value, _) => DDropdownMenu(
          content: DDropdownMenuContent(
            children: [
              const DDropdownMenuItem(onPressed: _noop, child: Text('Profile')),
              DDropdownMenuItem(
                onPressed: value ? _noop : null,
                child: const Text('Billing'),
              ),
            ],
          ),
          child: DDropdownMenuTrigger.button(label: const Text('Open')),
        ),
      ),
    );
    await open(tester);
    Color? fill() =>
        (tester
                    .widget<Container>(
                      find
                          .ancestor(
                            of: find.text('Billing'),
                            matching: find.byWidgetPredicate(
                              (widget) =>
                                  widget is Container &&
                                  widget.decoration is BoxDecoration,
                            ),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    final resting = fill();

    final press = await tester.startGesture(
      tester.getCenter(find.text('Billing')),
    );
    await tester.pump();
    expect(fill(), isNot(resting));

    enabled.value = false;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await press.up();
    await tester.pump();
    enabled.value = true;
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(fill(), resting);
  });

  testWidgets('checkboxes and radio values are controlled and remain open', (
    tester,
  ) async {
    await pumpMenu(tester, child: const _ChoiceHarness());
    await open(tester);
    final uncheckedWidth = tester.getSize(find.text('Panel')).width;
    await tester.tap(find.text('Panel'));
    await tester.pump();
    expect(tester.getSize(find.text('Panel')).width, uncheckedWidth);
    expect(find.text('Panel: true'), findsOneWidget);
    expect(find.text('Top'), findsOneWidget);

    await tester.tap(find.text('Top'));
    await tester.pump();
    expect(find.text('Position: top'), findsOneWidget);
    expect(find.text('Bottom'), findsOneWidget);
  });

  testWidgets(
    'nested submenu opens directionally and deepest Escape closes first',
    (tester) async {
      await pumpMenu(tester, child: const _SubmenuHarness());
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(
        tester.binding.focusManager.primaryFocus?.debugLabel,
        contains('Invite users'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('Email'), findsOneWidget);
      expect(
        tester.binding.focusManager.primaryFocus?.debugLabel,
        contains('Email'),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Email'), findsNothing);
      expect(find.text('Invite users'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Invite users'), findsNothing);
    },
  );

  testWidgets('clicking a hover-open submenu keeps it open', (tester) async {
    await pumpMenu(tester, child: const _SubmenuHarness());
    await open(tester);
    final trigger = find.text('Invite users');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();

    await mouse.moveTo(tester.getCenter(trigger));
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsOneWidget);

    await mouse.down(tester.getCenter(trigger));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsOneWidget);
  });

  testWidgets('nested Escape wins over an ancestor shortcut', (tester) async {
    var ancestorEscapes = 0;
    await pumpMenu(
      tester,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            ancestorEscapes += 1;
          },
        },
        child: const _SubmenuHarness(),
      ),
    );
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsNothing);
    expect(find.text('Invite users'), findsOneWidget);
    expect(ancestorEscapes, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Invite users'), findsNothing);
    expect(ancestorEscapes, 0);
  });

  testWidgets('RTL mirrors submenu directional navigation', (tester) async {
    await pumpMenu(
      tester,
      direction: TextDirection.rtl,
      child: const _SubmenuHarness(),
    );
    await open(tester);
    final chevron = find.byWidgetPredicate(
      (widget) => widget is DIcon && widget.icon == DIcons.chevronLeft,
    );
    expect(chevron, findsOneWidget);
    expect(Directionality.of(tester.element(chevron)), TextDirection.rtl);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsNothing);
  });

  testWidgets(
    'active rows preserve neutral text and use a background highlight',
    (tester) async {
      const activeForeground = Color(0xFF006600);
      const restingForeground = Color(0xFF111111);
      const mutedForeground = Color(0xFF666666);
      final base = ThemeData.light().copyWith(platform: TargetPlatform.macOS);
      final colors = base.colorScheme.copyWith(
        onSurface: restingForeground,
        onSurfaceVariant: mutedForeground,
      );
      final theme = base.copyWith(
        colorScheme: colors,
        extensions: [
          DTokens(
            colors: colors,
            background: Colors.white,
            surface: Colors.white,
            muted: const Color(0xFFF5F5F5),
            border: const Color(0xFFE5E5E5),
            hover: const Color(0xFFEEEEEE),
            selected: const Color(0xFFEEEEEE),
            selectedForeground: activeForeground,
          ),
        ],
      );
      await pumpMenu(
        tester,
        theme: theme,
        child: const _ShortcutColorHarness(),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();

      expect(
        DefaultTextStyle.of(tester.element(find.text('Profile'))).style.color,
        restingForeground,
      );
      expect(
        tester.widget<Text>(find.text('⌘P')).style?.color,
        restingForeground,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        DefaultTextStyle.of(tester.element(find.text('Profile'))).style.color,
        restingForeground,
      );
      expect(
        tester.widget<Text>(find.text('⌘P')).style?.color,
        mutedForeground,
      );
    },
  );

  testWidgets('menu focus scrolls its popup without moving the host page', (
    tester,
  ) async {
    final pageScroll = ScrollController();
    addTearDown(pageScroll.dispose);
    await pumpMenu(
      tester,
      child: SingleChildScrollView(
        controller: pageScroll,
        child: Column(
          children: [
            const SizedBox(height: 150),
            SizedBox(
              width: 360,
              height: 360,
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => Center(
                    child: DDropdownMenu(
                      content: DDropdownMenuContent(
                        constraints: const BoxConstraints(maxHeight: 120),
                        children: [
                          for (var index = 0; index < 20; index++)
                            DDropdownMenuItem(
                              onPressed: () {},
                              child: Text('Command $index'),
                            ),
                        ],
                      ),
                      child: DDropdownMenuTrigger(
                        builder: (context, state) => DButton(
                          label: const Text('Open'),
                          onPressed: state.toggle,
                          focusNode: state.focusNode,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1000),
          ],
        ),
      ),
    );
    await open(tester);
    expect(pageScroll.offset, 0);
    expect(find.byType(DScrollViewport), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(pageScroll.offset, 0);
    final menuScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(DScrollViewport),
        matching: find.byType(Scrollable),
      ),
    );
    expect(menuScroll.position.pixels, greaterThan(0));
    final popup = tester.getRect(find.byType(DPopoverContent));
    final lastItem = tester.getRect(find.text('Command 19'));
    expect(lastItem.top, greaterThanOrEqualTo(popup.top));
    expect(lastItem.bottom, lessThanOrEqualTo(popup.bottom));
  });

  testWidgets('typeahead scrolls an overflowing menu to the matched row', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          constraints: const BoxConstraints(maxHeight: 120),
          children: [
            for (var index = 0; index < 19; index++)
              DDropdownMenuItem(onPressed: _noop, child: Text('Alpha $index')),
            const DDropdownMenuItem(onPressed: _noop, child: Text('Zulu')),
          ],
        ),
        child: DDropdownMenuTrigger.button(label: const Text('Open')),
      ),
    );
    await open(tester);
    expect(find.byType(DScrollViewport), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pumpAndSettle();
    expect(focusedRow(tester), 'Dropdown item Zulu');
    final viewport = tester.getRect(find.byType(DScrollViewport));
    final row = tester.getRect(find.text('Zulu'));
    expect(row.top, greaterThanOrEqualTo(viewport.top));
    expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets('an intrinsic menu clamps long labels and scrolls to focus', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          width: null,
          constraints: const BoxConstraints(
            minWidth: 220,
            maxWidth: 340,
            maxHeight: 120,
          ),
          children: [
            for (var index = 0; index < 8; index++)
              DDropdownMenuItem(onPressed: _noop, child: Text('Row $index')),
            const DDropdownMenuItem(
              onPressed: _noop,
              child: Text(
                'Long participant name that needs to be truncated in the menu',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        child: DDropdownMenuTrigger.button(label: const Text('Open')),
      ),
    );
    await open(tester);

    final popup = tester.getRect(find.byType(DPopoverContent));
    expect(popup.size, const Size(340, 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    final row = tester.getRect(find.byType(DDropdownMenuItem).last);
    expect(row.top, greaterThanOrEqualTo(popup.top));
    expect(row.bottom, lessThanOrEqualTo(popup.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'only an overflowing menu gains a draggable scrollbar and wheel input',
    (tester) async {
      await pumpMenu(
        tester,
        theme: ThemeData(platform: TargetPlatform.macOS),
        child: DDropdownMenu(
          content: DDropdownMenuContent(
            constraints: const BoxConstraints(maxHeight: 120),
            children: [
              for (var index = 0; index < 20; index++)
                DDropdownMenuItem(
                  onPressed: _noop,
                  child: Text('Scrollable command $index'),
                ),
            ],
          ),
          child: DDropdownMenuTrigger(
            builder: (context, state) => DButton(
              label: const Text('Open'),
              onPressed: state.toggle,
              focusNode: state.focusNode,
            ),
          ),
        ),
      );
      await open(tester);

      expect(find.byType(DScrollBar), findsOneWidget);
      expect(find.byType(DScrollViewport), findsOneWidget);
      final scrollbar = tester.widget<RawScrollbar>(
        find.byWidgetPredicate((widget) => widget is RawScrollbar),
      );
      expect(scrollbar.thumbVisibility, isTrue);
      expect(scrollbar.interactive, isTrue);
      final area = tester.getRect(find.byType(DScrollViewport));
      final initialTop = tester
          .getTopLeft(find.text('Scrollable command 0'))
          .dy;

      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: area.center,
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.text('Scrollable command 0')).dy,
        lessThan(initialTop),
      );
    },
  );

  for (final customBoundary in [false, true]) {
    for (final nested in [false, true]) {
      final initialKeyboardStates = switch ((customBoundary, nested)) {
        (true, true) => [false, true],
        (false, false) => [false],
        _ => [true],
      };
      for (final keyboardInitiallyVisible in initialKeyboardStates) {
        testWidgets(
          'iOS dropdown avoids consumed keyboard insets (custom boundary: $customBoundary, nested: $nested, initially visible: $keyboardInitiallyVisible)',
          (tester) async {
            tester.view.devicePixelRatio = 2;
            tester.view.physicalSize = const Size(800, 1600);
            addTearDown(tester.view.reset);
            if (keyboardInitiallyVisible) {
              tester.view.viewInsets = const FakeViewPadding(bottom: 600);
            }
            final menu = DDropdownMenu(
              content: DDropdownMenuContent(
                collisionBoundary: customBoundary
                    ? const Rect.fromLTWH(0, 0, 400, 800)
                    : null,
                children: [
                  for (var index = 0; index < 4; index++)
                    DDropdownMenuItem(
                      onPressed: _noop,
                      child: Text('Keyboard action $index'),
                    ),
                ],
              ),
              child: DDropdownMenuTrigger.button(label: const Text('Open')),
            );
            final body = Stack(
              children: [
                Positioned(top: nested ? 260 : 360, left: 20, child: menu),
              ],
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(platform: TargetPlatform.iOS),
                home: Scaffold(
                  body: nested
                      ? Padding(
                          padding: const EdgeInsets.only(top: 100),
                          child: Navigator(
                            onGenerateRoute: (_) =>
                                MaterialPageRoute<void>(builder: (_) => body),
                          ),
                        )
                      : body,
                ),
              ),
            );
            await open(tester);
            if (!keyboardInitiallyVisible) {
              expect(
                tester.getTopLeft(find.text('Keyboard action 0')).dy,
                greaterThan(tester.getBottomLeft(find.text('Open')).dy),
              );
              tester.view.viewInsets = const FakeViewPadding(bottom: 600);
              await tester.pumpAndSettle();
            }
            final trigger = tester.getRect(find.text('Open'));
            final last = tester.getRect(find.text('Keyboard action 3'));
            expect(last.bottom, lessThan(trigger.top));
            expect(last.bottom, lessThan(500));
            expect(tester.takeException(), isNull);

            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            expect(
              tester.getTopLeft(find.text('Keyboard action 0')).dy,
              greaterThan(tester.getBottomLeft(find.text('Open')).dy),
            );
          },
        );
      }
    }
  }

  testWidgets('collision-constrained menus scroll without an explicit height', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          children: [
            for (var index = 0; index < 14; index++)
              DDropdownMenuItem(
                onPressed: _noop,
                child: Text('Command $index'),
              ),
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton(
            label: const Text('Open'),
            onPressed: state.toggle,
            focusNode: state.focusNode,
          ),
        ),
      ),
    );
    await open(tester);
    expect(find.byType(DScrollViewport), findsOneWidget);
    final viewport = tester.getRect(find.byType(DScrollViewport));
    final firstTop = tester.getTopLeft(find.text('Command 0')).dy;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: viewport.center,
        scrollDelta: const Offset(0, 60),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Command 0')).dy, lessThan(firstTop));

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    final lastItem = tester.getRect(find.text('Command 13'));
    expect(lastItem.top, greaterThanOrEqualTo(viewport.top));
    expect(lastItem.bottom, lessThanOrEqualTo(viewport.bottom));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('pointer movement leaves exactly one row highlighted', (
    tester,
  ) async {
    await pumpMenu(tester);
    await open(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text('Billing')));
    await tester.pump();

    Color rowColor(String label) {
      final row = tester.widget<Container>(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Container && widget.decoration is BoxDecoration,
              ),
            )
            .first,
      );
      return (row.decoration! as BoxDecoration).color!;
    }

    expect(rowColor('Profile'), Colors.transparent);
    expect(rowColor('Billing'), isNot(Colors.transparent));

    await mouse.moveTo(tester.getCenter(find.text('Support')));
    await tester.pump();
    expect(rowColor('Support'), isNot(Colors.transparent));

    // Keyboard input takes over even while the mouse stays on another row.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, contains('Billing'));
    expect(rowColor('Billing'), isNot(Colors.transparent));
    expect(rowColor('Support'), Colors.transparent);

    await mouse.moveBy(const Offset(1, 0));
    await tester.pump();
    expect(rowColor('Support'), isNot(Colors.transparent));
    expect(rowColor('Billing'), Colors.transparent);

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(rowColor('Support'), Colors.transparent);
    expect(rowColor('Billing'), Colors.transparent);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(rowColor('Profile'), isNot(Colors.transparent));
  });

  testWidgets('hovering a partially visible row keeps scroll position', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          constraints: const BoxConstraints(maxHeight: 110),
          children: [
            for (var index = 0; index < 10; index++)
              DDropdownMenuItem(
                onPressed: _noop,
                child: Text('Hover command $index'),
              ),
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton(
            label: const Text('Open'),
            onPressed: state.toggle,
            focusNode: state.focusNode,
          ),
        ),
      ),
    );
    await open(tester);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(DScrollViewport),
        matching: find.byType(Scrollable),
      ),
    );
    final viewport = tester.getRect(find.byType(DScrollViewport));
    Finder row(int index) => find
        .ancestor(
          of: find.text('Hover command $index'),
          matching: find.byWidgetPredicate(
            (widget) => widget is MouseRegion && widget.onEnter != null,
          ),
        )
        .first;
    final partialRow = List.generate(10, (index) => row(index)).firstWhere((
      row,
    ) {
      final rect = tester.getRect(row);
      return rect.top < viewport.bottom && rect.bottom > viewport.bottom;
    });
    final partialRect = tester.getRect(partialRow);
    final initialOffset = scrollable.position.pixels;
    final initialFocus = FocusManager.instance.primaryFocus;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();

    await mouse.moveTo(Offset(partialRect.center.dx, viewport.bottom - 2));
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, initialOffset);
    expect(FocusManager.instance.primaryFocus, same(initialFocus));
    final visual = tester.widget<Container>(
      find
          .descendant(
            of: partialRow,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container && widget.decoration is BoxDecoration,
            ),
          )
          .first,
    );
    expect(
      (visual.decoration! as BoxDecoration).color,
      isNot(Colors.transparent),
    );
  });

  testWidgets('opening a sibling submenu closes the previous overlay', (
    tester,
  ) async {
    await pumpMenu(tester, child: const _SiblingSubmenuHarness());
    await open(tester);
    await tester.tap(find.text('Invite users'));
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsOneWidget);
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.text('Email'), findsNothing);
    expect(find.text('PDF'), findsOneWidget);
  });

  testWidgets('outside pointer dismisses without stealing outside focus', (
    tester,
  ) async {
    final outside = FocusNode(debugLabel: 'Outside');
    addTearDown(outside.dispose);
    await pumpMenu(
      tester,
      child: Stack(
        children: [
          const Center(child: _MenuHarness()),
          Align(
            alignment: Alignment.topLeft,
            child: Listener(
              onPointerDown: (_) => outside.requestFocus(),
              child: TextButton(
                focusNode: outside,
                onPressed: () {},
                child: const Text('Outside'),
              ),
            ),
          ),
        ],
      ),
    );
    await open(tester);
    await tester.tap(find.text('Outside'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Disabled API'), findsNothing);
    expect(outside.hasFocus, isTrue);
  });

  testWidgets('controlled state requests changes without mutating itself', (
    tester,
  ) async {
    final changes = <bool>[];
    await pumpMenu(
      tester,
      child: DDropdownMenu(
        open: false,
        onOpenChange: (open, _) => changes.add(open),
        content: const DDropdownMenuContent(
          children: [DDropdownMenuItem(onPressed: null, child: Text('Item'))],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton(
            label: const Text('Open'),
            onPressed: state.toggle,
            focusNode: state.focusNode,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(changes, [true]);
    expect(find.text('Item'), findsNothing);
  });

  testWidgets('lifecycle suspension dismisses an uncontrolled menu', (
    tester,
  ) async {
    await pumpMenu(tester);
    await open(tester);
    expect(find.text('Disabled API'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('Disabled API'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Disabled API'), findsNothing);
  });

  testWidgets('live theme and text scaling preserve open choice state', (
    tester,
  ) async {
    await tester.pumpWidget(const _LiveEnvironment());
    await tester.pump();
    await open(tester);
    await tester.tap(find.text('Panel'));
    await tester.pump();
    await tester.tap(find.text('Theme'));
    await tester.pump();
    expect(find.text('Panel: true'), findsOneWidget);
    expect(find.text('Panel'), findsOneWidget);
    await tester.tap(find.text('Scale'));
    await tester.pump();
    expect(find.text('Panel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('row geometry stays compact on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await pumpMenu(tester);
        await open(tester);
        final profile = tester.getRect(find.text('Profile').first);
        final billing = tester.getRect(find.text('Billing').first);
        expect(profile.height, closeTo(20, 0.1));
        expect(billing.top - profile.top, closeTo(33.5, 0.1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('desktop items retain the reference default cursor', (
    tester,
  ) async {
    await pumpMenu(tester);
    await open(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Profile').first));
    await tester.pump();

    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.basic,
    );
  });

  testWidgets('semantics expose popup, enabled, checked, and radio state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpMenu(tester, child: const _ChoiceHarness());
    await open(tester);
    expect(
      tester.getSemantics(find.text('Panel')),
      matchesSemantics(
        label: 'Panel',
        hasEnabledState: true,
        isEnabled: true,
        hasCheckedState: true,
        isChecked: false,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.text('Bottom')),
      matchesSemantics(
        label: 'Bottom',
        hasEnabledState: true,
        isEnabled: true,
        hasCheckedState: true,
        isChecked: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + 0.05;
  final b = second.computeLuminance() + 0.05;
  return a > b ? a / b : b / a;
}

class _MenuHarness extends StatefulWidget {
  const _MenuHarness();

  @override
  State<_MenuHarness> createState() => _MenuHarnessState();
}

class _MenuHarnessState extends State<_MenuHarness> {
  String _status = 'None';

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DDropdownMenu(
        content: DDropdownMenuContent(
          children: [
            for (final label in ['Profile', 'Billing', 'Settings', 'Support'])
              DDropdownMenuItem(
                onPressed: () => setState(() => _status = '$label selected'),
                child: Text(label),
              ),
            const DDropdownMenuItem(
              onPressed: null,
              child: Text('Disabled API'),
            ),
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton(
            label: const Text('Open'),
            variant: DButtonVariant.outline,
            hasPopup: true,
            expanded: state.open,
            focusNode: state.focusNode,
            onPressed: state.toggle,
          ),
        ),
      ),
      Text(_status),
    ],
  );
}

class _ChoiceHarness extends StatefulWidget {
  const _ChoiceHarness();

  @override
  State<_ChoiceHarness> createState() => _ChoiceHarnessState();
}

class _ChoiceHarnessState extends State<_ChoiceHarness> {
  bool _panel = false;
  String _position = 'bottom';

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DDropdownMenu(
        content: DDropdownMenuContent(
          children: [
            DDropdownMenuCheckboxItem(
              checked: _panel,
              onChanged: (value) => setState(() => _panel = value),
              child: const Text('Panel'),
            ),
            DDropdownMenuRadioGroup<String>(
              value: _position,
              onChanged: (value) => setState(() => _position = value),
              children: const [
                DDropdownMenuRadioItem(value: 'top', child: Text('Top')),
                DDropdownMenuRadioItem(value: 'bottom', child: Text('Bottom')),
              ],
            ),
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton(
            label: const Text('Open'),
            onPressed: state.toggle,
            focusNode: state.focusNode,
          ),
        ),
      ),
      Text('Panel: $_panel'),
      Text('Position: $_position'),
    ],
  );
}

class _SubmenuHarness extends StatelessWidget {
  const _SubmenuHarness();

  @override
  Widget build(BuildContext context) => DDropdownMenu(
    content: const DDropdownMenuContent(
      children: [
        DDropdownMenuItem(onPressed: _noop, child: Text('Team')),
        DDropdownMenuSub(
          trigger: Text('Invite users'),
          children: [
            DDropdownMenuItem(onPressed: _noop, child: Text('Email')),
            DDropdownMenuItem(onPressed: _noop, child: Text('Message')),
          ],
        ),
      ],
    ),
    child: DDropdownMenuTrigger(
      builder: (context, state) => DButton(
        label: const Text('Open'),
        onPressed: state.toggle,
        focusNode: state.focusNode,
      ),
    ),
  );
}

class _ShortcutColorHarness extends StatelessWidget {
  const _ShortcutColorHarness();

  @override
  Widget build(BuildContext context) => DDropdownMenu(
    content: const DDropdownMenuContent(
      children: [
        DDropdownMenuItem(
          onPressed: _noop,
          trailing: DDropdownMenuShortcut('⌘P'),
          child: Text('Profile'),
        ),
        DDropdownMenuItem(onPressed: _noop, child: Text('Billing')),
      ],
    ),
    child: DDropdownMenuTrigger(
      builder: (context, state) => DButton(
        label: const Text('Open'),
        onPressed: state.toggle,
        focusNode: state.focusNode,
      ),
    ),
  );
}

class _SiblingSubmenuHarness extends StatelessWidget {
  const _SiblingSubmenuHarness();

  @override
  Widget build(BuildContext context) => DDropdownMenu(
    content: const DDropdownMenuContent(
      children: [
        DDropdownMenuSub(
          trigger: Text('Invite users'),
          children: [DDropdownMenuItem(onPressed: _noop, child: Text('Email'))],
        ),
        DDropdownMenuSub(
          trigger: Text('Export'),
          children: [DDropdownMenuItem(onPressed: _noop, child: Text('PDF'))],
        ),
      ],
    ),
    child: DDropdownMenuTrigger(
      builder: (context, state) => DButton(
        label: const Text('Open'),
        onPressed: state.toggle,
        focusNode: state.focusNode,
      ),
    ),
  );
}

void _noop() {}

class _LiveEnvironment extends StatefulWidget {
  const _LiveEnvironment();

  @override
  State<_LiveEnvironment> createState() => _LiveEnvironmentState();
}

class _LiveEnvironmentState extends State<_LiveEnvironment> {
  bool _dark = false;
  bool _large = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: _dark ? ThemeData.dark() : ThemeData.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(_large ? 2 : 1)),
      child: child!,
    ),
    home: Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed: () => setState(() => _dark = !_dark),
            child: const Text('Theme'),
          ),
          TextButton(
            onPressed: () => setState(() => _large = !_large),
            child: const Text('Scale'),
          ),
          const _ChoiceHarness(),
        ],
      ),
    ),
  );
}
