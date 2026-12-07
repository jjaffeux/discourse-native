import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/component_examples.dart';
import 'package:discourse_native/src/styleguide/examples/input_examples.dart';
import 'package:discourse_native/src/styleguide/styleguide_theme.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Input examples fit narrow RTL at 200% across palettes', (
    tester,
  ) async {
    expect(componentExamples['input'], same(inputExamples));
    expect(inputExamples.examples, hasLength(13));
    for (final palette in [StyleguideTheme.forest, StyleguideTheme.plum]) {
      for (final example in inputExamples.examples) {
        await tester.pumpWidget(
          MaterialApp(
            theme: palette.resolve(AppTheme.light),
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Center(
                    child: SizedBox(
                      width: 320,
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Builder(
                            key: ValueKey(example.title),
                            builder: example.builder,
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
        await tester.pumpAndSettle();
        expect(
          find.byType(DInput).evaluate().isNotEmpty ||
              find.byType(DFileInput).evaluate().isNotEmpty,
          isTrue,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '${palette.name}: ${example.title}',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });
  testWidgets(
    'form edits and reset baseline survive grid reflow and live palette changes',
    (tester) async {
      double width = 600;
      ThemeData theme = AppTheme.light;
      late StateSetter update;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: const SingleChildScrollView(
                      child: InputFormExample(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'Keep my edit');
      final controller = tester
          .widget<TextField>(find.byType(TextField).first)
          .controller;
      update(() {
        width = 300;
        theme = AppTheme.dark;
      });
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller,
        same(controller),
      );
      expect(controller!.text, 'Keep my edit');
      update(() => width = 600);
      await tester.pumpAndSettle();
      expect(controller.text, 'Keep my edit');
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(controller.text, isEmpty);
    },
  );

  testWidgets(
    'example validates required fields then saves and resets independent local values',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(child: InputFormExample()),
          ),
        ),
      );
      await tester.tap(find.text('Submit'));
      await tester.pump();
      expect(find.text('Enter your name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(0), 'Jordan');
      await tester.enterText(
        find.byType(TextField).at(1),
        'jordan@example.com',
      );
      await tester.tap(find.text('Submit'));
      await tester.pump();
      expect(find.text('Saved Jordan · jordan@example.com'), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(find.text('Form reset'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
    },
  );
}
