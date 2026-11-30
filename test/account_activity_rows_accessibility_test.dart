import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/notification_types.dart';
import 'package:discourse_native/src/shell/bookmark_list.dart';
import 'package:discourse_native/src/shell/notification_list.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'an unread notification is a named keyboard target at least 44 pixels tall',
    (tester) async {
      var opens = 0;
      await _pumpRow(
        tester,
        _row(
          const DiscourseNotification.test(
            id: 1,
            typeId: NotificationTypeId(2),
            title: 'A useful topic',
            data: {'display_username': 'sam'},
          ),
          onTap: () => opens++,
        ),
      );

      final target = find.byKey(const ValueKey('notification-row-1'));
      final semantics = find.byKey(const ValueKey('notification-row-1'));
      expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
      expect(
        tester.getSemantics(semantics),
        isSemantics(
          label: 'sam replied to A useful topic, unread',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(semantics),
        isSemantics(isFocusable: true, isFocused: true),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opens, 1);
    },
  );

  testWidgets(
    'a bookmark and its note form one keyboard target at least 44 pixels tall',
    (tester) async {
      var opens = 0;
      await _pumpRow(
        tester,
        BookmarkRow(
          bookmark: const Bookmark(
            id: 2,
            author: 'alice',
            title: 'Saved topic',
            name: 'Read this later',
          ),
          onTap: () => opens++,
        ),
      );

      final row = find.byType(BookmarkRow);
      final target = find.descendant(of: row, matching: find.byType(DItem));
      final semanticsTarget = find.byKey(const ValueKey('bookmark-row-2'));
      expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
      final semantics = tester.getSemantics(semanticsTarget);
      expect(
        semantics,
        isSemantics(
          label: 'alice, Saved topic, Note: Read this later',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      expect(
        semantics.getSemanticsData().tooltip,
        isEmpty,
        reason: 'the visual note tooltip is already part of the row name',
      );

      final focus = _focusTarget(tester, target);
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(opens, 1);
    },
  );
}

Future<void> _pumpRow(WidgetTester tester, Widget row) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 320, child: row),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

FocusNode _focusTarget(WidgetTester tester, Finder target) {
  expect(target, findsOneWidget);
  final focusChild = find
      .descendant(of: target, matching: find.byType(GestureDetector))
      .first;
  final focus = Focus.of(tester.element(focusChild));
  focus.requestFocus();
  return focus;
}

NotificationRow _row(
  DiscourseNotification notification, {
  required VoidCallback onTap,
}) => NotificationRow(
  siteUrl: 'https://meta.example',
  notification: notification,
  resolved: resolveCoreNotification(
    'https://meta.example',
    notification,
    NamePolicy.usernameFirst,
  ),
  onTap: onTap,
);
