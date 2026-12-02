import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/action_transition_examples.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'each Action Transition example shows, replaces and hides actions',
    (tester) async {
      for (final example in actionTransitionExamples.examples) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                key: ValueKey(example.title),
                builder: example.builder,
              ),
            ),
          ),
        );
        final transition = find.byType(DActionTransition);
        final action = find.descendant(
          of: transition,
          matching: find.byType(DButton),
        );
        expect(action, findsOneWidget, reason: example.title);
        await tester.tap(find.text('Hide action'));
        await tester.pumpAndSettle();
        expect(action, findsNothing, reason: example.title);
        await tester.tap(find.text('Show New topic'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show Reply'));
        await tester.pumpAndSettle();
        expect(action, findsOneWidget, reason: example.title);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text('Reply'), findsOneWidget, reason: example.title);
        expect(tester.takeException(), isNull, reason: example.title);
      }
    },
  );
}
