import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/ui/foundation/control_artwork.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' as fixture;
import 'support/button_surface.dart';
import 'support/fakes.dart';
import 'support/topic_post_list.dart';

void main() {
  testWidgets(
    'folded topic footer spreads its actions across one safe-area row',
    (tester) async {
      for (final foot in [0.0, 48.0]) {
        tester.view.padding = FakeViewPadding(top: 24, bottom: foot);
        tester.view.viewPadding = FakeViewPadding(top: 24, bottom: foot);
        addTearDown(tester.view.reset);
        final shell = await fixture.pumpMobileShellFixture(
          tester,
          topic: topicPayload(
            id: 7,
            title: 'Reading a discussion',
            canCreatePost: true,
            posts: [
              for (var id = 1; id <= 80; id++)
                Post(
                  id: id,
                  postNumber: id,
                  username: 'reader',
                  cooked: '<p>Post $id discusses reading and navigation.</p>',
                ),
            ],
          ),
        );
        shell.openTopic(
          const Topic(id: 7, title: 'Reading a discussion', slug: 'reading'),
        );
        await tester.pumpAndSettle();
        final scroll = topicPostList(tester).controller!;
        scroll.jumpTo(1000);
        await tester.pumpAndSettle();
        scroll.position.pointerScroll(160);
        await tester.pumpAndSettle();
        expect(
          tester.widget<DMobileDock>(find.byType(DMobileDock)).collapsed,
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('mobile-dock-reveal')).hitTestable(),
          findsNothing,
        );
        final keys = [
          'topic-header-bookmark-button',
          'topic-header-notification-button',
          'topic-more-actions',
          'topic-progress-button',
          'mobile-topic-reply',
        ];
        final bounds = keys.map((key) {
          final control = find.byKey(ValueKey(key));
          expect(control.hitTestable(), findsOneWidget);
          return tester.getRect(
            find.descendant(
              of: control,
              matching: find.byType(DControlArtwork),
            ),
          );
        }).toList();
        final [bookmark, bell, more, progress, reply] = bounds;
        final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(bookmark.left, 12);
        expect(bell.left, bookmark.right);
        expect(more.left - bell.right, 8);
        expect(progress.left - more.right, greaterThan(8));
        expect(reply.left - progress.right, 8);
        expect(reply.right, screen.width - 12);
        // Android reserves its system navigation inset outside the reader.
        final bottomInset = defaultTargetPlatform == TargetPlatform.android
            ? foot + 12
            : (foot == 0 ? 12 : 30);
        expect(screen.height - reply.bottom, bottomInset);
        for (final rect in bounds) {
          expect(rect.height, 50);
          expect(rect.center.dy, reply.center.dy);
        }
        final replyButton = find.byKey(const ValueKey('mobile-topic-reply'));
        expect(
          buttonSurface(tester, of: replyButton).color,
          DTokens.of(tester.element(replyButton)).primary,
        );
        await tester.tap(replyButton);
        await tester.pumpAndSettle();
        expect(shell.visibleComposer, isNotNull);
        expect(shell.currentContent?.topicId, 7);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
