import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/mixed_topic_scroll_fixture.dart';
import 'support/topic_post_list.dart';
import 'support/topic_scroll_fixture.dart';

void main({Size? shortTopicViewport}) {
  for (final inbox in [false, true]) {
    testWidgets('short topics keep the header visible (inbox: $inbox)', (
      tester,
    ) async {
      if (shortTopicViewport != null) {
        tester.view.physicalSize = shortTopicViewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      final controller = ShellController(
        instanceStore: FakeInstanceStore([instance('scroll.example')]),
        api: FakeDiscourseApi(
          topics: {
            7: topicPayload(
              id: 7,
              title: 'Short discussion',
              posts: [
                Post(
                  id: 1,
                  postNumber: 1,
                  username: 'reader',
                  cooked: List.filled(
                    12,
                    '<p>A paragraph in a short topic.</p>',
                  ).join(),
                ),
              ],
            ),
          },
        ),
        authenticator: FakeAuthenticator(),
        drafts: FakeDraftStore(),
        forumTabs: FakeForumTabStore(),
        trackers: FakeSiteTracker.reset(),
        updateStore: FakeUpdateStore(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      controller.pushContent(
        ContentRoute.topic(
          topicId: 7,
          slug: 'short',
          title: 'Short discussion',
        ),
      );
      await controller.loadTopic(7, 'short');
      await tester.pumpWidget(
        TopicScrollFixture(controller: controller, inbox: inbox),
      );
      await tester.pumpAndSettle();
      if (shortTopicViewport != null) {
        final position = topicPostList(tester).controller!.position;
        final documentExtent =
            position.viewportDimension +
            position.maxScrollExtent -
            position.minScrollExtent;
        final chromeExtent =
            shortTopicViewport.height - position.viewportDimension;
        tester.view.physicalSize = Size(
          shortTopicViewport.width,
          chromeExtent + documentExtent * .75,
        );
        await tester.pumpAndSettle();
      }
      final viewport = topicPostListFinder();
      final position = topicPostList(tester).controller!.position;
      final header = DPageSurface.headerGeometryOf(tester.element(viewport))!;
      final range = position.maxScrollExtent - position.minScrollExtent;
      expect(range, greaterThan(100));
      expect(range, lessThan(position.viewportDimension));
      for (final delta in [80.0, 80.0, -80.0]) {
        final before = position.pixels;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: topicReadingViewportRect(tester).center,
            scrollDelta: Offset(0, delta),
          ),
        );
        await tester.pumpAndSettle();
        expect(position.pixels, isNot(before));
        _expectFullyVisibleHeader(tester, header);
      }
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.all());

    testWidgets(
      'paging holds the post anchor while the header hides or reveals',
      (tester) async {
        for (final revealing in [false, true]) {
          final gate = Completer<void>();
          final controller = await mixedTopicScrollController(
            api: FakeDiscourseApi(postGate: gate, topics: {}, postsById: {}),
            firstLoaded: 61,
            initialPostNumber: 71,
          );
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            TopicScrollFixture(controller: controller, inbox: inbox),
          );
          for (var frame = 0; frame < 32; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          final viewport = topicPostListFinder();
          final post = find.byKey(const ValueKey(71));
          expect(post, findsOneWidget);
          final header = DPageSurface.headerGeometryOf(
            tester.element(viewport),
          )!;
          final viewportRect = tester.getRect(viewport);

          if (revealing) {
            await tester.sendEventToBinding(
              PointerScrollEvent(
                position: topicReadingViewportRect(tester).center,
                scrollDelta: const Offset(0, 80),
              ),
            );
            for (var frame = 0; frame < 32; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(header.visibleExtent, 0);
            await tester.pump(const Duration(milliseconds: 500));
          }
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: topicReadingViewportRect(tester).center,
              scrollDelta: Offset(0, revealing ? -100 : 40),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            header.visibleExtent,
            inExclusiveRange(0, header.naturalExtent),
          );
          final top = tester.getTopLeft(post).dy;
          final loading = controller.loadEarlierPosts();
          await tester.pump();
          gate.complete();
          await loading;
          for (var frame = 0; frame < 12; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(tester.getRect(viewport), viewportRect);
            expect(
              tester.getTopLeft(post).dy,
              closeTo(top, 1),
              reason: 'inbox=$inbox revealing=$revealing at frame $frame',
            );
          }
          await tester.pumpAndSettle();
          if (revealing) {
            if (inbox) expect(_compactHead, findsOneWidget);
            _expectFullyVisibleHeader(tester, header);
          } else {
            expect(header.visibleExtent, 0);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );
  }
}

final _compactHead = find.byKey(const ValueKey('topic-compact-head'));

void _expectFullyVisibleHeader(
  WidgetTester tester,
  DPageHeaderGeometry header,
) {
  final height = _compactHead.evaluate().isEmpty
      ? header.naturalExtent
      : tester.getSize(_compactHead).height;
  expect(header.visibleExtent, height);
}
