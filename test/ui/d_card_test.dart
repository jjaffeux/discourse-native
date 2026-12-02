import 'dart:io';

import 'dart:ui' show ImageByteFormat, SemanticsAction;

import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
  double scale = 1,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme,
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 384, child: child),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a head tint is full down to its fade, then gone by its foot', (
    tester,
  ) async {
    const tint = Color(0xFF00AA00);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: const ColoredBox(
                color: Colors.white,
                child: SizedBox(
                  width: 100,
                  height: 160,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: DCardTint(
                      color: tint,
                      child: SizedBox(width: 100, height: 100),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pixels = await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData();
      image.dispose();
      return bytes!;
    });
    int green(int y) => pixels!.getUint8((y * 100 + 50) * 4 + 1);
    int red(int y) => pixels!.getUint8((y * 100 + 50) * 4);
    expect(red(2), 0, reason: 'full tint at the head');
    expect(red(58), 0, reason: 'still full just above the fade');
    expect(red(80), inExclusiveRange(0, 255), reason: 'fading');
    expect(red(99), greaterThan(240), reason: 'gone by the foot');
    expect(red(130), 255, reason: 'nothing below it');
    expect(green(2), greaterThan(160));
  });

  testWidgets('tone sheen fades from the top-right within the card outline', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      host(
        RepaintBoundary(
          key: key,
          child: const DCard(
            spacing: 0,
            backgroundColor: Colors.white,
            sheenColor: Colors.blue,
            borderColor: Colors.red,
            child: SizedBox(height: 160),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      int red(int x, int y) => bytes.getUint8((y * image.width + x) * 4);
      expect(red(350, 20), lessThan(red(30, 140)));
      final outline = (80 * image.width) * 4;
      expect(bytes.getUint8(outline + 1), (Colors.red.g * 255).round());
      final directory = Platform.environment['DASHBOARD_PREVIEW_DIR'];
      if (directory != null) {
        final output = File('$directory/card.png');
        await output.parent.create(recursive: true);
        await output.writeAsBytes(
          (await image.toByteData(
            format: ImageByteFormat.png,
          ))!.buffer.asUint8List(),
        );
      }
      image.dispose();
    });
  });

  testWidgets('custom outlines paint within each card’s bounds', (
    tester,
  ) async {
    const modes = ['solid', 'dashed', 'hidden'];
    final keys = {for (final mode in modes) mode: GlobalKey()};
    await tester.pumpWidget(
      host(
        Column(
          children: [
            for (final mode in modes)
              RepaintBoundary(
                key: keys[mode],
                child: DCard(
                  spacing: 0,
                  backgroundColor: Colors.white,
                  borderColor: Colors.red,
                  border: mode != 'hidden',
                  dashedBorder: mode == 'dashed',
                  child: const SizedBox(height: 40),
                ),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final mode in modes) {
      final card = find.descendant(
        of: find.byKey(keys[mode]!),
        matching: find.byType(DCard),
      );
      expect(tester.getSize(card), const Size(384, 40), reason: mode);
    }
    await tester.runAsync(() async {
      for (final mode in modes) {
        final boundary =
            keys[mode]!.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          var painted = 0;
          for (var x = 30; x < 354; x++) {
            if (bytes.getUint8(x * 4 + 1) < 100) painted++;
          }
          expect(painted, switch (mode) {
            'solid' => 324,
            'hidden' => 0,
            _ => allOf(greaterThan(0), lessThan(324)),
          }, reason: mode);
          final center = (20 * image.width + 192) * 4;
          expect(bytes.getUint8(center + 1), 255, reason: mode);
        } finally {
          image.dispose();
        }
      }
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('standard card radius stays fixed across site palettes', (
    tester,
  ) async {
    for (final radius in [0.0, 13.0]) {
      final base = ThemeData();
      await tester.pumpWidget(
        host(
          const DCard(child: Text('Panel')),
          theme: base.copyWith(
            extensions: [DTokens.fromTheme(base).copyWith(radius: radius)],
          ),
        ),
      );
      final card = find.byType(DCard);
      final material = tester.widget<Material>(
        find.descendant(of: card, matching: find.byType(Material)),
      );
      expect(material.borderRadius, BorderRadius.circular(DRadius.panel));
    }
  });

  testWidgets('per-corner radius keeps the outline and clipping together', (
    tester,
  ) async {
    const corners = BorderRadiusDirectional.only(
      topStart: Radius.circular(4),
      bottomEnd: Radius.circular(20),
    );
    for (final direction in TextDirection.values) {
      await tester.pumpWidget(
        host(
          const DCard(borderRadius: corners, child: SizedBox(height: 100)),
          direction: direction,
        ),
      );
      final card = find.byType(DCard);
      final material = tester.widget<Material>(
        find.descendant(of: card, matching: find.byType(Material)),
      );
      final border = tester.widget<DecoratedBox>(
        find.descendant(of: card, matching: find.byType(DecoratedBox)).first,
      );
      expect(material.borderRadius, corners.resolve(direction));
      expect(material.clipBehavior, Clip.antiAlias);
      expect(
        (border.decoration as BoxDecoration).borderRadius,
        corners.resolve(direction),
      );
    }
  });

  testWidgets(
    'capsule card groups actions without clipping their hit targets',
    (tester) async {
      var presses = 0;
      for (final direction in TextDirection.values) {
        await tester.pumpWidget(
          host(
            DCard(
              variant: DCardVariant.capsule,
              child: Row(
                children: [
                  DButton.iconOnly(
                    tooltip: 'Add',
                    icon: const Icon(Icons.add),
                    onPressed: () => presses++,
                  ),
                ],
              ),
            ),
            direction: direction,
            scale: 2,
            theme: ThemeData(platform: TargetPlatform.iOS),
          ),
        );
        final card = tester.getRect(find.byType(DCard));
        final button = tester.getRect(find.byType(DButton));
        expect(card.contains(button.topLeft), isTrue);
        expect(card.contains(button.bottomRight), isTrue);
        await tester.tap(find.byTooltip('Add'));
        expect(tester.takeException(), isNull);
      }
      expect(presses, 2);
    },
  );

  group('floating capsule', () {
    const captureKey = ValueKey('floating-capsule');

    Future<List<int>> paint(
      WidgetTester tester,
      DCardVariant variant, {
      bool highContrast = false,
      bool border = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: MediaQuery(
            data: MediaQueryData(highContrast: highContrast),
            child: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: captureKey,
                  child: SizedBox(
                    width: 200,
                    child: DCard(
                      variant: variant,
                      border: border,
                      spacing: 0,
                      child: const SizedBox(height: 44),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
          return bytes!.buffer.asUint8List().toList();
        } finally {
          image.dispose();
        }
      }))!;
    }

    for (final highContrast in [false, true]) {
      testWidgets(
        'keeps the capsule well (flat, high contrast $highContrast)',
        (tester) async {
          final floating = await paint(
            tester,
            DCardVariant.floatingCapsule,
            highContrast: highContrast,
          );

          final capsule = await paint(
            tester,
            DCardVariant.capsule,
            highContrast: highContrast,
          );
          expect(floating, capsule);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  testWidgets(
    'desktop footer palette matches CSS fill and hairline across themes',
    (tester) async {
      const captureKey = ValueKey('footer-colors');
      for (final palette in const [
        (
          background: Color(0xFF2D303E),
          foreground: Color(0xFFF2F2F2),
          fill: Color(0xFF373A47),
          line: Color(0xFF454754),
        ),
        (
          background: Color(0xFFFFFFFF),
          foreground: Color(0xFF222222),
          fill: Color(0xFFF4F4F4),
          line: Color(0xFFE4E4E4),
        ),
      ]) {
        final theme = ThemeData(
          colorScheme: ColorScheme.light(
            surface: palette.background,
            onSurface: palette.foreground,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) {
                final tokens = DTokens.of(context);
                return Center(
                  child: RepaintBoundary(
                    key: captureKey,
                    child: SizedBox(
                      width: 128,
                      height: 48,
                      child: DCardFooter(
                        rounded: true,
                        backgroundColor: tokens.footerBackground,
                        borderColor: tokens.footerBorder,
                        padding: EdgeInsets.zero,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final pixels = (await image.toByteData(
              format: ImageByteFormat.rawRgba,
            ))!;
            void expectColor(int x, int y, Color expected) {
              final offset = (y * image.width + x) * 4;
              final argb = expected.toARGB32();
              for (var channel = 0; channel < 3; channel++) {
                expect(
                  pixels.getUint8(offset + channel),
                  closeTo((argb >> (16 - channel * 8)) & 255, 1),
                );
              }
              expect(pixels.getUint8(offset + 3), 255);
            }

            expectColor(64, 24, palette.fill);
            expectColor(64, 0, palette.line);
          } finally {
            image.dispose();
          }
        });
      }
    },
  );

  testWidgets(
    'rounded footer clips opaque children and keeps its top outline',
    (tester) async {
      const captureKey = ValueKey('footer-capture');
      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(
              extensions: [
                DTokens.fromTheme(
                  theme,
                ).copyWith(border: const Color(0xFFFF0000)),
              ],
            ),
            home: const Center(
              child: RepaintBoundary(
                key: captureKey,
                child: ColoredBox(
                  color: Color(0xFF0000FF),
                  child: SizedBox(
                    width: 128,
                    height: 48,
                    child: DCardFooter(
                      rounded: true,
                      padding: EdgeInsets.zero,
                      child: ColoredBox(color: Color(0xFF00FFFF)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final pixels = (await image.toByteData(
              format: ImageByteFormat.rawRgba,
            ))!;
            int pixel(int x, int y) =>
                pixels.getUint32((y * image.width + x) * 4);
            expect(pixel(0, 0), 0x0000FFFF);
            expect(pixel(127, 0), 0x0000FFFF);
            expect(pixel(64, 0), 0xFF0000FF);
            expect(pixel(64, 24), 0x00FFFFFF);
            expect(pixel(0, 47), 0x00FFFFFF);
          } finally {
            image.dispose();
          }
        });
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'clipped edge-to-edge cards paint all four borders over content',
    (tester) async {
      const captureKey = ValueKey('card-border-capture');
      const border = Color(0xFFFF0000);
      const content = Color(0xFF00FFFF);
      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(
              extensions: [DTokens.fromTheme(theme).copyWith(border: border)],
            ),
            home: const Center(
              child: RepaintBoundary(
                key: captureKey,
                child: SizedBox(
                  width: 128,
                  height: 96,
                  child: ClipRect(
                    child: DCard(
                      spacing: 0,
                      child: Expanded(child: ColoredBox(color: content)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final pixels = (await image.toByteData(
              format: ImageByteFormat.rawRgba,
            ))!;
            int pixel(int x, int y) =>
                pixels.getUint32((y * image.width + x) * 4);
            for (final point in [(64, 0), (127, 48), (64, 95), (0, 48)]) {
              expect(
                pixel(point.$1, point.$2),
                0xFF0000FF,
                reason: 'Visible border at $point in ${theme.brightness}',
              );
            }
            expect(
              pixel(64, 48),
              0x00FFFFFF,
              reason: 'The outline does not tint the content',
            );
          } finally {
            image.dispose();
          }
        });
      }
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      'compact action reaches $direction end and title uses remaining width',
      (tester) async {
        await tester.pumpWidget(
          host(
            const DCard(
              children: [
                DCardHeader(
                  title: DCardTitle(
                    child: Text(
                      'A longer title that needs the remaining header width',
                      key: Key('title'),
                    ),
                  ),
                  description: DCardDescription(child: Text('Description')),
                  action: DCardAction(
                    child: SizedBox(key: Key('action'), width: 32, height: 20),
                  ),
                ),
              ],
            ),
            direction: direction,
          ),
        );
        final action = tester.getRect(find.byKey(const Key('action')));
        final title = tester.getRect(find.byKey(const Key('title')));
        expect(action.top, 16);
        if (direction == TextDirection.ltr) {
          expect(action.right, 368);
          expect(title.left, 16);
          expect(title.width, 316);
        } else {
          expect(action.left, 16);
          expect(title.right, 368);
          expect(title.width, 316);
        }
      },
    );
  }

  for (final inset in [12.0, 32.0]) {
    testWidgets(
      'shared $inset spacing reaches parts and footer has no extra bottom',
      (tester) async {
        for (final slot in [true, false]) {
          const footer = DCardFooter(
            child: SizedBox(key: Key('footer'), height: 10),
          );
          await tester.pumpWidget(
            host(
              DCard(
                spacing: inset,
                footer: slot ? footer : null,
                children: [
                  const DCardContent(
                    child: SizedBox(key: Key('content'), height: 10),
                  ),
                  if (!slot) footer,
                ],
              ),
            ),
          );
          final content = tester.getRect(find.byKey(const Key('content')));
          final foot = tester.getRect(find.byKey(const Key('footer')));
          final card = tester.getRect(find.byType(DCard));
          expect(content.left, inset);
          expect(content.top, inset);
          expect(foot.top, inset + 10 + inset + 1 + inset);
          expect(card.bottom - foot.bottom, inset);
        }
      },
    );
  }

  testWidgets(
    'palette spacing and direction changes retain editing focus and callbacks',
    (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      int count = 0;
      Widget card() => DCard(
        children: [
          DCardContent(
            child: Column(
              children: [
                TextField(controller: controller, focusNode: focus),
                DButton(
                  onPressed: () => count++,
                  label: const Text('Activate'),
                ),
              ],
            ),
          ),
        ],
      );
      await tester.pumpWidget(host(card()));
      await tester.enterText(find.byType(TextField), 'Retained draft');
      focus.requestFocus();
      await tester.pump();
      await tester.pumpWidget(
        host(card(), direction: TextDirection.rtl, theme: ThemeData.dark()),
      );
      await tester.pumpAndSettle();
      expect(controller.text, 'Retained draft');
      expect(focus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(count, 1);
      final material = tester.widget<Material>(
        find
            .descendant(of: find.byType(DCard), matching: find.byType(Material))
            .first,
      );
      expect(material.color, DTokens.fromTheme(ThemeData.dark()).background);
      await tester.pumpWidget(const SizedBox());
      expect(focus.hasFocus, isFalse);
      controller.text = 'Still caller owned';
    },
  );

  testWidgets('header action retains element and focus when reflowing', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    Widget card() => DCard(
      children: [
        DCardHeader(
          title: const DCardTitle(child: Text('A responsive header')),
          action: DCardAction(
            child: SizedBox(width: 100, child: TextField(focusNode: focus)),
          ),
        ),
      ],
    );
    await tester.pumpWidget(host(card()));
    await tester.enterText(find.byType(TextField), 'Draft');
    final element = tester.element(find.byType(TextField));
    await tester.pumpWidget(
      host(card(), scale: 2, direction: TextDirection.rtl),
    );
    await tester.pump();
    expect(tester.element(find.byType(TextField)), same(element));
    expect(find.text('Draft'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'narrow 200 percent RTL wraps action and passive card has no action semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        host(
          const SizedBox(
            width: 180,
            child: DCard(
              children: [
                DCardHeader(
                  title: DCardTitle(
                    child: Text('A title that wraps at large text'),
                  ),
                  action: DCardAction(child: Text('Action')),
                ),
                DCardContent(child: Text('Content')),
              ],
            ),
          ),
          direction: TextDirection.rtl,
          scale: 2,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.text('Action')).dy,
        greaterThan(
          tester
              .getBottomLeft(find.text('A title that wraps at large text'))
              .dy,
        ),
      );
      expect(
        tester
            .getSemantics(find.byType(DCard))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isFalse,
      );
      semantics.dispose();
    },
  );
}
