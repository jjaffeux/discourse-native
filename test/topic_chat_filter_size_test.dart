import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sidebar_filter_parity_test.dart' as topics;
import 'support/shell_test_harness.dart' show phone;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'topic filters use the mockup\'s 48-point controls on $platform',
      (tester) async {
        await topics.fixture(tester, size: phone);
        for (final key in [
          'topic-list-feed-menu',
          'topic-list-category-filter',
          'topic-list-tag-filter',
        ]) {
          expect(
            tester.getSize(find.byKey(ValueKey(key))).height,
            48,
            reason: key,
          );
        }
        final latest = find.descendant(
          of: find.byKey(const ValueKey('topic-list-feed-menu')),
          matching: find.text('Latest'),
        );
        expect(DefaultTextStyle.of(tester.element(latest)).style.fontSize, 14);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
