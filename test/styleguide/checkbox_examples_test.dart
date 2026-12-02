import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/checkbox_examples.dart';
import 'package:discourse_native/src/styleguide/styleguide_theme.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'all Checkbox examples render real controls in all themes at 200% RTL',
    (tester) async {
      for (final palette in StyleguideTheme.values) {
        final theme = palette.resolve(AppTheme.light);
        for (final example in checkboxExamples.examples) {
          final reason = '${example.title} in ${palette.name}';
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(2),
                    disableAnimations: true,
                  ),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: SingleChildScrollView(
                      key: ValueKey(example.title),
                      child: SizedBox(
                        width: 360,
                        child: Builder(builder: example.builder),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(DCheckbox), findsWidgets, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
        }
      }
    },
  );
  testWidgets('table partial/all/none and form recovery work', (tester) async {
    Future<void> show(String title) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: checkboxExamples.examples
                .firstWhere((example) => example.title == title)
                .builder,
          ),
        ),
      ),
    );
    await show('Table selection');
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is DCheckbox && widget.semanticLabel == 'Select all people',
      ),
    );
    await tester.pump();
    expect(find.text('4 selected'), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is DCheckbox && widget.semanticLabel == 'Select all people',
      ),
    );
    await tester.pump();
    expect(find.text('0 selected'), findsOneWidget);
    await show('Validation and recovery');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Please accept the terms.'), findsOneWidget);
    await tester.tap(find.text('Accept terms and conditions'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Saved: true'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(find.text('Saved: true'), findsNothing);
  });
}
