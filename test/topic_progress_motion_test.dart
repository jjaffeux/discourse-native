import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' as fixture;
import 'support/fakes.dart';
import 'support/topic_post_list.dart';

final _progress = find.byKey(const ValueKey('topic-progress-button'));

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('captureTopicProgressMotion')) return;
  await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(390, 844);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '/private/tmp/topic-progress-motion-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
    scene.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.discourse.native/notification_opens');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => null));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('topic controls return at the bottom of recommendations', (
    tester,
  ) async {
    final shell = await fixture.pumpMobileShellFixture(
      tester,
      topic: topicPayload(
        id: 7,
        title: 'A discussion with recommendations',
        canCreatePost: true,
        posts: [
          for (var id = 1; id <= 3; id++)
            Post(
              id: id,
              postNumber: id,
              username: 'reader',
              cooked: List.filled(8, '<p>Reading the discussion.</p>').join(),
            ),
        ],
        recommendations: TopicRecommendations(
          sources: [
            TopicRecommendationSource(
              definition: coreSuggestedTopicRecommendationSource,
              topics: [
                for (var id = 1; id <= 12; id++)
                  Topic(
                    id: 100 + id,
                    title: 'Suggested discussion $id',
                    slug: 'suggested-$id',
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    shell.openTopic(
      const Topic(
        id: 7,
        title: 'A discussion with recommendations',
        slug: 'topic-7',
      ),
    );
    await tester.pumpAndSettle();
    final scroll = topicPostList(tester).controller!;
    final bookmark = find.byKey(const ValueKey('topic-header-bookmark-button'));
    final notifications = find.byKey(
      const ValueKey('topic-header-notification-button'),
    );
    expect(_progress.hitTestable(), findsOneWidget);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final bottom = scroll.offset;
    scroll.jumpTo(bottom - 100);
    await tester.pumpAndSettle();
    expect(_progress.hitTestable(), findsNothing);
    expect(bookmark.hitTestable(), findsNothing);
    expect(notifications.hitTestable(), findsNothing);

    scroll.position.pointerScroll(200);
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, 0);
    expect(_progress.hitTestable(), findsOneWidget);
    expect(bookmark.hitTestable(), findsOneWidget);
    expect(notifications.hitTestable(), findsOneWidget);
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.tap(_progress);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic-progress-author')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final foot in [0.0, 34.0]) {
    for (final reduced in [false, true]) {
      testWidgets('topic progress stays beside Reply during scrolling '
          '(flat, foot $foot, reduced motion: $reduced)', (tester) async {
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        tester.view.padding = FakeViewPadding(top: 44, bottom: foot);
        tester.view.viewPadding = FakeViewPadding(top: 44, bottom: foot);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        if (const bool.fromEnvironment('captureTopicProgressMotion')) {
          await tester.runAsync(() async {
            final manifest =
                jsonDecode(await rootBundle.loadString('FontManifest.json'))
                    as List;
            for (final entry in manifest.cast<Map<String, dynamic>>()) {
              final loader = FontLoader(entry['family'] as String);
              for (final face
                  in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
                loader.addFont(rootBundle.load(face['asset'] as String));
              }
              await loader.load();
            }
          });
        }
        final shell = await fixture.pumpMobileShellFixture(
          tester,
          topic: topicPayload(
            id: 7,
            title: 'A long discussion',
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
        await shell.forumSettings.setShared(
          shell.forumSettings.shared.copyWith(
            font: ForumFont.lato,
            interfaceFont: ForumFont.lato,
          ),
        );
        shell.openTopic(
          const Topic(id: 7, title: 'A long discussion', slug: 'topic-7'),
        );
        await tester.pumpAndSettle();
        final scrollable = find.descendant(
          of: topicPostListFinder(),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.maxScrollExtent, greaterThan(2000));
        position.jumpTo(1000);
        await tester.pumpAndSettle();
        final viewport = tester.getRect(find.byType(TopicView));
        final initial = tester.getRect(_progress);
        final captureName =
            'flat-${foot.toInt()}-${reduced ? 'reduced' : 'animated'}';
        await _capture(tester, '$captureName-expanded');

        Future<void> move(double delta, String name) async {
          await tester.pump(const Duration(milliseconds: 450));
          final before = position.pixels;
          position.pointerScroll(delta);
          await tester.pump();
          for (var frame = 0; frame < 50; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(tester.getRect(_progress), initial);
            expect(tester.getRect(find.byType(TopicView)), viewport);
            if (frame == 8) {
              await _capture(tester, '$captureName-$name-moving');
            }
          }
          await tester.pumpAndSettle();
          expect(position.pixels, closeTo(before + delta, .01));
          expect(_progress.hitTestable(), findsOneWidget);
        }

        await move(160, 'down');
        expect(find.byType(DMobileDock), findsNothing);
        final reply = tester.getRect(
          find.byKey(const ValueKey('mobile-topic-reply')),
        );
        expect(initial.center.dy, closeTo(reply.center.dy, .01));
        expect(reply.left - initial.right, closeTo(8, .01));
        expect(viewport.right - reply.right, closeTo(12, .01));
        expect(
          viewport.bottom - reply.bottom,
          closeTo(foot == 0 ? 12 : 30, .01),
        );
        await move(-160, 'up');
        expect(find.byType(DMobileDock), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }
}
