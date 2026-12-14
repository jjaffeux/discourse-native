import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/bubble_examples.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(
    WidgetBuilder builder, {
    double width = 640,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: DToaster(
            child: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Builder(builder: builder),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('every frozen example renders narrow, scaled and RTL', (
    tester,
  ) async {
    for (final example in bubbleExamples.examples) {
      await tester.pumpWidget(
        host(
          example.builder,
          width: 280,
          scale: 2,
          direction: TextDirection.rtl,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: example.title);
    }
  });

  testWidgets('button and link examples run their real callbacks', (
    tester,
  ) async {
    final example = bubbleExamples.examples.singleWhere(
      (value) => value.title == 'Links and buttons',
    );
    await tester.pumpWidget(host(example.builder));

    await tester.ensureVisible(find.text('I forgot my password'));
    await tester.tap(find.text('I forgot my password'));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('bubble-action-result')))
          .data,
      'I forgot my password',
    );
    await tester.ensureVisible(find.text('Open the help center'));
    await tester.tap(find.text('Open the help center'));
    await tester.pump();
    expect(find.text('Help center link'), findsOneWidget);
  });

  testWidgets('disabled response is announced disabled and ignores taps', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final example = bubbleExamples.examples.singleWhere(
        (value) => value.title == 'Links and buttons',
      );
      await tester.pumpWidget(host(example.builder));

      expect(
        tester.getSemantics(find.bySemanticsLabel('Disabled response')),
        isSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
      await tester.ensureVisible(find.text('Disabled response'));
      await tester.tap(find.text('Disabled response'), warnIfMissed: false);
      await tester.pump();
      expect(find.text('No action selected'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('end-aligned bubbles sit at the end of their row', (
    tester,
  ) async {
    for (final (title, ends) in [
      ('Chat surfaces', ['An outgoing message']),
      (
        'Composition',
        ["Hey there! what's up?", 'Sure. Hit me with your best demo.'],
      ),
      (
        'Alignment and groups',
        [
          'You tell me!',
          'It worked yesterday. You broke it!',
          'Find the bug and fix it.',
          'تنعكس محاذاة النهاية مع اتجاه القراءة.',
        ],
      ),
      (
        'Links and buttons',
        [
          'I forgot my password',
          'I need help with my subscription',
          'Something else. Talk to a human.',
          'Open the help center',
        ],
      ),
      (
        'Reactions',
        [
          "I don't need tests, I know my code works.",
          'Tests passed on the first try.',
        ],
      ),
      ('Show more / Collapsible', ['The accessibility review found']),
      ('Tooltip', ['Yes, removed it from the registry.']),
      ('Popover', ['Run the build script.']),
      ('Narrow, scaled and RTL', ['هذه رسالة طويلة']),
    ]) {
      final example = bubbleExamples.examples.singleWhere(
        (value) => value.title == title,
      );
      await tester.pumpWidget(host(example.builder));
      for (final text in ends) {
        Finder around(Type type) => find
            .ancestor(
              of: find.textContaining(text),
              matching: find.byType(type),
            )
            .first;
        final row = tester.getRect(around(DBubble));
        final surface = tester.getRect(around(DBubbleContent));
        final rtl =
            Directionality.of(tester.element(around(DBubble))) ==
            TextDirection.rtl;
        expect(
          rtl ? surface.left : surface.right,
          moreOrLessEquals(rtl ? row.left : row.right),
          reason: text,
        );
      }
    }
  });

  testWidgets('reaction selection and error controls expose visible state', (
    tester,
  ) async {
    final example = bubbleExamples.examples.singleWhere(
      (value) => value.title == 'Reactions',
    );
    await tester.pumpWidget(host(example.builder));

    expect(find.text('👍 4 ✓'), findsOneWidget);
    await tester.ensureVisible(find.text('👍 4 ✓'));
    await tester.tap(find.text('👍 4 ✓'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('👍 3'), findsOneWidget);
    await tester.ensureVisible(find.text('Fail'));
    await tester.tap(find.text('Fail'));
    await tester.pump();
    expect(find.text('Reaction failed. Try again.'), findsOneWidget);
    expect(find.text('Retry !'), findsOneWidget);
  });

  testWidgets('collapsible example toggles complete long content', (
    tester,
  ) async {
    final example = bubbleExamples.examples.singleWhere(
      (value) => value.title == 'Show more / Collapsible',
    );
    await tester.pumpWidget(host(example.builder));

    expect(find.text('Show more'), findsOneWidget);
    await tester.tap(find.text('Show more'));
    await tester.pump();
    expect(find.text('Show less'), findsOneWidget);
    expect(
      find.textContaining('The dialog and drawer are fine'),
      findsOneWidget,
    );
  });

  testWidgets('prepared Popover composition opens real error details', (
    tester,
  ) async {
    final example = bubbleExamples.examples.singleWhere(
      (value) => value.title == 'Popover',
    );
    await tester.pumpWidget(host(example.builder));

    await tester.ensureVisible(find.byTooltip('Show error details'));
    await tester.tap(find.byTooltip('Show error details'));
    await tester.pumpAndSettle();
    expect(find.text('Command failed with exit code 1'), findsOneWidget);
    expect(find.textContaining('ENOENT:'), findsOneWidget);
  });
}
