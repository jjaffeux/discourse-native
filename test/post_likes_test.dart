import 'dart:async';

import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/post_likers.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/shell/post_likes.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/name_policy_shell.dart';

const _siteUrl = 'https://meta.example';

void main() {
  for (final (config, shown, hidden) in [
    (const SiteConfig(), 'sam', 'Sam Saffron'),
    (namesFirstExceptPostsConfig, 'Sam Saffron', 'sam'),
  ]) {
    testWidgets('likers are named as ${config.namePolicy.name} does', (
      tester,
    ) async {
      final shell = await shellWithSiteConfig(
        tester,
        site: _siteUrl,
        config: config,
        api: FakeDiscourseApi(
          siteConfigs: {_siteUrl: config},
          likersById: const {
            1: [PostLiker(id: 2, username: 'sam', name: 'Sam Saffron')],
          },
        ),
      );
      await tester.pumpWidget(
        namePolicyHost(
          shell,
          const Align(
            alignment: Alignment.topLeft,
            child: PostLikes(
              siteUrl: _siteUrl,
              post: Post(
                id: 1,
                postNumber: 1,
                username: 'author',
                cooked: '<p>Post body</p>',
                likeCount: 1,
                canLike: false,
                canUnlike: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();

      expect(find.text(shown), findsOneWidget);
      expect(find.text(hidden), findsNothing);
    });
  }

  testWidgets('a failed likers panel loads again when it is reopened', (
    tester,
  ) async {
    final api = _LikersApi();
    final controller = ShellController(
      instanceStore: FakeInstanceStore([instance('meta.example')]),
      api: api,
      authenticator: FakeAuthenticator(),
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
    );
    await controller.load();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: PostLikes(
                siteUrl: _siteUrl,
                post: Post(
                  id: 1,
                  postNumber: 1,
                  username: 'author',
                  cooked: '<p>Post body</p>',
                  likeCount: 2,
                  canLike: false,
                  canUnlike: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    const failure = "Couldn't load who liked this.";

    await tester.tap(find.text('2'));
    await tester.pump();
    api.responses.single.completeError(StateError('Unavailable'));
    await tester.pumpAndSettle();
    expect(find.text(failure), findsOneWidget);

    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(find.text(failure), findsNothing);

    await tester.tap(find.text('2'));
    await tester.pump();
    expect(api.responses, hasLength(2));
    expect(find.text(failure), findsNothing);
    api.responses.last.complete(
      const PostLikers(
        postId: 1,
        likers: [PostLiker(id: 2, username: 'sam', name: 'Sam Saffron')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('sam'), findsOneWidget);
    expect(find.text('and 1 other'), findsOneWidget);
    expect(find.text(failure), findsNothing);
  });

  testWidgets('an open likers panel refreshes after a like during loading', (
    tester,
  ) async {
    const reader = DiscourseUser(id: 7, username: 'reader');
    const post = Post(
      id: 1,
      postNumber: 1,
      username: 'author',
      cooked: '<p>Post body</p>',
      likeCount: 1,
      canLike: true,
    );
    final api = _LikersApi();
    final controller = ShellController(
      instanceStore: FakeInstanceStore([
        instance('meta.example').copyWith(user: reader),
      ]),
      api: api,
      authenticator: FakeAuthenticator()..keys[_siteUrl] = 'api-key',
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
      updater: FakeUpdater(),
      updateStore: FakeUpdateStore(),
    );
    addTearDown(controller.dispose);
    await controller.load();
    controller.store.put(_siteUrl, post);
    await tester.pumpWidget(
      namePolicyHost(
        controller,
        Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder(
            valueListenable: controller.store.ref<Post>(_siteUrl, post.id),
            builder: (_, current, _) =>
                PostLikes(siteUrl: _siteUrl, post: current!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(api.responses, hasLength(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(api.liked, [post.id]);
    expect(find.text('2'), findsOneWidget);

    const originalLiker = PostLiker(id: 2, username: 'sam');
    api.responses.first.complete(
      const PostLikers(postId: 1, likers: [originalLiker]),
    );
    await tester.pumpAndSettle();
    expect(find.text('sam'), findsNothing);

    api.responses.last.complete(
      const PostLikers(
        postId: 1,
        likers: [
          originalLiker,
          PostLiker(id: 7, username: 'reader'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('sam'), findsOneWidget);
    expect(find.text('reader'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

final class _LikersApi extends FakeDiscourseApi {
  final responses = <Completer<PostLikers>>[];

  @override
  Future<PostLikers> postLikers({
    required String siteUrl,
    required int postId,
    int limit = 25,
    String? apiKey,
    String? clientId,
  }) {
    final response = Completer<PostLikers>();
    responses.add(response);
    return response.future;
  }
}
