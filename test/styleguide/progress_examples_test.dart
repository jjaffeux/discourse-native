import 'dart:ui' show SemanticsRole;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/styleguide/examples/progress_examples.dart';
import 'package:discourse_native/src/styleguide/styleguide_theme.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'labeled progress shows the upload name and percent above the track',
    (tester) async {
      final example = progressExamples.examples.firstWhere(
        (example) => example.title == 'With label and value',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: Builder(builder: example.builder)),
        ),
      );

      final label = find.text('Upload progress');
      final value = find.text('56%');
      final track = find.byType(DProgressTrack);
      expect(label, findsOneWidget);
      expect(value, findsOneWidget);
      expect(tester.getTopLeft(label).dx, tester.getTopLeft(track).dx);
      expect(tester.getTopRight(value).dx, tester.getTopRight(track).dx);
      expect(
        tester.getBottomLeft(label).dy,
        lessThan(tester.getTopLeft(track).dy),
      );
      expect(
        tester.getBottomRight(value).dy,
        lessThan(tester.getTopRight(track).dy),
      );

      final data = tester
          .getSemantics(find.byType(DProgress))
          .getSemanticsData();
      expect(data.role, SemanticsRole.progressBar);
      expect(data.label, 'Upload progress');
      expect(data.value, '56');
    },
  );

  testWidgets('explicit parts stack label, track and value under the root', (
    tester,
  ) async {
    final example = progressExamples.examples.firstWhere(
      (example) => example.title == 'Explicit parts',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: Builder(builder: example.builder)),
      ),
    );

    final label = find.text('Processing attachments');
    final track = find.byType(DProgressTrack);
    final value = find.text('40%');
    expect(
      tester.getBottomLeft(label).dy,
      lessThan(tester.getTopLeft(track).dy),
    );
    expect(
      tester.getBottomLeft(track).dy,
      lessThan(tester.getTopLeft(value).dy),
    );

    final data = tester.getSemantics(find.byType(DProgress)).getSemanticsData();
    expect(data.label, 'Processing attachments');
    expect(data.value, '40');
  });

  testWidgets(
    'all progress compositions fit narrow scaled RTL and live palettes',
    (tester) async {
      for (final example in progressExamples.examples) {
        for (final theme in [
          AppTheme.light,
          AppTheme.dark,
          StyleguideTheme.forest.resolve(AppTheme.light),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    disableAnimations: true,
                    textScaler: TextScaler.linear(2),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: SingleChildScrollView(
                      child: SizedBox(
                        width: 216,
                        child: Builder(builder: example.builder),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: example.title);
        }
      }
    },
  );
  testWidgets(
    'controlled example responds to keyboard and retains value through theme changes',
    (tester) async {
      final example = progressExamples.examples.firstWhere(
        (e) => e.title == 'Controlled',
      );
      Future<void> pump(ThemeData theme) => tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: Builder(builder: example.builder)),
        ),
      );
      await pump(AppTheme.light);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('40%'), findsOneWidget);
      await pump(AppTheme.dark);
      await tester.pumpAndSettle();
      expect(find.text('40%'), findsOneWidget);
      await tester.tap(find.text('Unknown / resume'));
      await tester.pump();
      expect(find.text('—'), findsOneWidget);
      await tester.tap(find.text('Unknown / resume'));
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsOneWidget);
    },
  );
}
