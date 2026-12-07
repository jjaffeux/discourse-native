import 'dart:async';

import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/post_mutation_outcome.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/post_notice_editor.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/phone_sheet.dart';
import 'support/shell_test_harness.dart';

const _siteA = 'https://meta.discourse.org';
const _siteB = 'https://team.discourse.org';
const _staff = DiscourseUser(id: 9, username: 'moderator', staff: true);

void main() {
  for (final delete in [false, true]) {
    final action = delete ? 'delete' : 'save';

    testWidgets('$action stays on the opening forum after navigation', (
      tester,
    ) async {
      final api = _NoticeApi();
      final controller = await _openEditor(tester, api);
      final otherPost = api.postFor(_siteB);
      controller.openTopicPost(siteUrl: _siteB, topicId: 9, postNumber: 1);
      await tester.pumpAndSettle();
      expect(controller.currentInstance?.url, _siteB);
      expect(controller.currentTopic?.stream, contains(1));
      expect(find.byKey(const ValueKey('post-notice-dialog')), findsOneWidget);

      await _submit(tester, delete: delete);

      expect(api.writes, [
        (
          siteUrl: _siteA,
          apiKey: 'a-key',
          postId: 1,
          notice: delete ? null : 'Updated notice',
        ),
      ]);
      expect(api.refreshes, [(siteUrl: _siteA, topicId: 7)]);
      expect(controller.store.read<Post>(_siteB, 1), same(otherPost));
      expect(
        controller.store.read<Post>(_siteA, 1)?.notice?.raw,
        delete ? isNull : 'Updated notice',
      );
      expect(find.byKey(const ValueKey('post-notice-dialog')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('$action rejects an editor opened before reconnecting', (
      tester,
    ) async {
      final api = _NoticeApi();
      final controller = await _openEditor(tester, api);
      await controller.disconnectCurrentInstance();
      await controller.connectCurrentInstance();
      controller.openTopicPost(siteUrl: _siteA, topicId: 7, postNumber: 1);
      await tester.pumpAndSettle();
      expect(controller.currentInstance?.isConnected, isTrue);
      expect(controller.currentInstance?.user?.id, 10);
      expect(controller.currentTopic?.canEditStaffNotes, isTrue);
      expect(find.byKey(const ValueKey('post-notice-dialog')), findsOneWidget);

      await _submit(tester, delete: delete);

      expect(api.writes, isEmpty);
      expect(api.refreshes, isEmpty);
      expect(
        find.text(
          'Your connection changed. Reopen the post notice and try again.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('post-notice-dialog')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      '$action checks the original notice permissions and membership',
      (tester) async {
        for (final change in [
          'permission',
          'topic membership',
          'stored post',
        ]) {
          final api = _NoticeApi();
          final controller = await _openEditor(tester, api);
          controller.openTopicPost(siteUrl: _siteB, topicId: 9, postNumber: 1);
          await tester.pumpAndSettle();
          switch (change) {
            case 'permission':
              controller.store.put(
                _siteA,
                topicPayload(id: 7, posts: [api.postFor(_siteA)]).detail,
              );
            case 'topic membership':
              controller.store.update<TopicDetail>(
                _siteA,
                7,
                (topic) => topic.withoutPostId(1),
              );
            case 'stored post':
              controller.store.remove<Post>(_siteA, 1);
          }
          expect(controller.currentTopic?.canEditStaffNotes, isTrue);
          expect(controller.currentTopic?.stream, contains(1));

          await _submit(tester, delete: delete);

          expect(api.writes, isEmpty, reason: change);
          expect(api.refreshes, isEmpty);
          expect(
            find.text('This post notice can no longer be edited.'),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('post-notice-dialog')),
            findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('$action compares the current stored notice', (tester) async {
      final api = _NoticeApi();
      final controller = await _openEditor(tester, api);
      controller.store.put(
        _siteA,
        api
            .postFor(_siteA)
            .copyWith(
              notice: delete
                  ? null
                  : const PostNotice(type: 'custom', raw: 'Updated notice'),
              clearNotice: delete,
            ),
      );

      await _submit(tester, delete: delete);

      expect(api.writes, isEmpty);
      expect(api.refreshes, isEmpty);
      expect(find.byKey(const ValueKey('post-notice-dialog')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  for (final reconnect in [false, true]) {
    testWidgets(
      'save rechecks ${reconnect ? 'the account' : 'permission'} after credentials',
      (tester) async {
        final api = _NoticeApi();
        final auth = _GatedAuthenticator();
        final controller = await _openEditor(tester, api, authenticator: auth);
        final credential = Completer<String?>();
        auth.nextRead = credential;
        await _pressSubmit(tester, delete: false);
        expect(auth.nextRead, isNull);

        if (reconnect) {
          await controller.disconnectCurrentInstance();
          await controller.connectCurrentInstance();
          controller.openTopicPost(siteUrl: _siteA, topicId: 7, postNumber: 1);
          expect(controller.currentInstance?.user?.id, 10);
        } else {
          controller.store.put(
            _siteA,
            topicPayload(id: 7, posts: [api.postFor(_siteA)]).detail,
          );
        }
        credential.complete(reconnect ? 'api-key' : 'a-key');
        await tester.pumpAndSettle();

        expect(api.writes, isEmpty);
        expect(api.refreshes, isEmpty);
        expect(
          find.text(
            reconnect
                ? 'Your connection changed. Reopen the post notice and try again.'
                : 'This post notice can no longer be edited.',
          ),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('an unchanged notice remains a no-op while the post is locked', (
    tester,
  ) async {
    final api = _NoticeApi();
    final auth = _GatedAuthenticator();
    final controller = await _openEditor(tester, api, authenticator: auth);
    final target = controller.capturePostNoticeTarget(
      siteUrl: _siteA,
      topicId: 7,
      postId: 1,
    );
    final original = api.postFor(_siteA).notice!.raw;
    final credential = Completer<String?>();
    auth.nextRead = credential;
    final writing = controller.setPostNotice(target, 'New notice');
    await tester.pump();
    expect(auth.nextRead, isNull);
    expect(controller.postWriteInFlight(1, siteUrl: _siteA), isTrue);
    expect(
      await controller.setPostNotice(target, original),
      isA<PostMutationNoChange>(),
    );
    expect(api.writes, isEmpty);
    credential.complete('a-key');
    expect(await writing, isA<PostMutationAccepted>());
    expect(api.writes.single.notice, 'New notice');
    expect(controller.postWriteInFlight(1, siteUrl: _siteA), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'notice writes recheck a matching raw value after credential lookup',
    (tester) async {
      final api = _NoticeApi();
      final auth = _GatedAuthenticator();
      final controller = await _openEditor(tester, api, authenticator: auth);
      final target = controller.capturePostNoticeTarget(
        siteUrl: _siteA,
        topicId: 7,
        postId: 1,
      );
      const desired = '    A notice with raw whitespace\n';
      final credential = Completer<String?>();
      auth.nextRead = credential;
      final writing = controller.setPostNotice(target, desired);
      await tester.pump();
      expect(auth.nextRead, isNull);
      controller.store.update<Post>(
        _siteA,
        1,
        (post) => post.copyWith(
          notice: const PostNotice(type: 'custom', raw: desired),
        ),
      );
      credential.complete('a-key');
      expect(await writing, isA<PostMutationNoChange>());
      expect(api.writes, isEmpty);
      expect(api.refreshes, isEmpty);
      expect(controller.postWriteInFlight(1, siteUrl: _siteA), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a phone edits the notice in its sheet above the keyboard', (
    tester,
  ) async {
    final api = _NoticeApi();
    await pumpShell(
      tester,
      phone,
      api: api,
      instances: [
        instance('meta.discourse.org', title: 'Meta').copyWith(user: _staff),
      ],
      authenticator: FakeAuthenticator()..keys[_siteA] = 'a-key',
    );
    await tester.tap(topicListTitle('A real topic'));
    await tester.pumpAndSettle();
    final context = tester.element(primaryMainContent);
    unawaited(
      showPostNoticeEditor(
        context: context,
        controller: ShellScope.read(context),
        siteUrl: _siteA,
        topicId: 7,
        post: api.postFor(_siteA),
      ),
    );
    await tester.pumpAndSettle();
    expectPhoneSheet(tester, title: 'Change post notice');
    expect(
      find.text('This staff notice will be shown above the post.'),
      findsOneWidget,
    );

    await raiseKeyboard(tester);
    final text = find.byKey(const ValueKey('post-notice-text'));
    expect(_focusWithin(text), isTrue);
    expect(tester.getRect(text).bottom, lessThanOrEqualTo(844 - 300));
    expect(
      tester.getRect(find.byKey(const ValueKey('post-notice-save'))).bottom,
      lessThanOrEqualTo(844 - 300),
    );

    await _submit(tester, delete: false);
    expect(api.writes.single.notice, 'Updated notice');
    expect(phoneSheet('Change post notice'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

bool _focusWithin(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  return focused != null &&
      find
          .descendant(
            of: finder,
            matching: find.byElementPredicate((e) => identical(e, focused)),
          )
          .evaluate()
          .isNotEmpty;
}

Future<ShellController> _openEditor(
  WidgetTester tester,
  _NoticeApi api, {
  FakeAuthenticator? authenticator,
}) async {
  await pumpShell(
    tester,
    desktop,
    api: api,
    instances: [
      instance('meta.discourse.org', title: 'Meta').copyWith(user: _staff),
      instance('team.discourse.org', title: 'Team').copyWith(user: _staff),
    ],
    authenticator: (authenticator ?? FakeAuthenticator())
      ..keys[_siteA] = 'a-key'
      ..keys[_siteB] = 'b-key',
  );
  await tester.tap(topicListTitle('A real topic'));
  await tester.pumpAndSettle();
  final controller = ShellScope.read(tester.element(primaryMainContent));
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  try {
    await mouse.moveTo(tester.getCenter(renderedText('Noticeable body')));
    await tester.pumpAndSettle();
    await tapPostAction(tester, 'Change or remove the staff notice');
    await tester.pumpAndSettle();
  } finally {
    await mouse.removePointer();
  }
  return controller;
}

Future<void> _submit(WidgetTester tester, {required bool delete}) async {
  await _pressSubmit(tester, delete: delete);
  await tester.pumpAndSettle();
}

Future<void> _pressSubmit(WidgetTester tester, {required bool delete}) async {
  if (!delete) {
    await tester.enterText(
      find.byKey(const ValueKey('post-notice-text')),
      'Updated notice',
    );
    await tester.pump();
  }
  await tester.tap(
    find.byKey(ValueKey('post-notice-${delete ? 'delete' : 'save'}')),
  );
  await tester.pump();
}

class _GatedAuthenticator extends FakeAuthenticator {
  Completer<String?>? nextRead;

  @override
  Future<String?> apiKeyFor(String siteUrl) {
    final held = nextRead;
    if (held == null) return super.apiKeyFor(siteUrl);
    nextRead = null;
    return held.future;
  }
}

class _NoticeApi extends FakeDiscourseApi {
  _NoticeApi()
    : super(
        user: _staff,
        feeds: const {
          '/latest.json': [Topic(id: 7, title: 'A real topic', slug: 'topic')],
        },
      );

  final _posts = <String, Post>{
    for (final site in [_siteA, _siteB])
      site: Post(
        id: 1,
        postNumber: 1,
        userId: 7,
        username: 'author',
        cooked: '<p>Noticeable body</p>',
        notice: PostNotice(type: 'custom', raw: 'Original notice on $site'),
      ),
  };
  final writes =
      <({String siteUrl, String apiKey, int postId, String? notice})>[];
  final refreshes = <({String siteUrl, int topicId})>[];

  Post postFor(String siteUrl) => _posts[siteUrl]!;

  @override
  Future<DiscourseUser> currentUser({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async => apiKey == 'api-key'
      ? const DiscourseUser(id: 10, username: 'replacement', staff: true)
      : _staff;

  @override
  Future<TopicPayload> topic({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    bool summary = false,
    String? apiKey,
    String? clientId,
    Future<void>? abortTrigger,
  }) async => topicPayload(
    id: id,
    title: 'A real topic',
    posts: [postFor(siteUrl)],
    canEditStaffNotes: true,
  );

  @override
  Future<void> updatePostNotice({
    required String siteUrl,
    required String apiKey,
    required int postId,
    String? notice,
    String? clientId,
  }) async {
    writes.add((
      siteUrl: siteUrl,
      apiKey: apiKey,
      postId: postId,
      notice: notice,
    ));
    _posts[siteUrl] = postFor(siteUrl).copyWith(
      notice: notice == null ? null : PostNotice(type: 'custom', raw: notice),
      clearNotice: notice == null,
    );
  }

  @override
  Future<List<Post>> posts({
    required String siteUrl,
    required int topicId,
    required List<int> ids,
    bool includeRaw = false,
    String? apiKey,
    String? clientId,
  }) async {
    refreshes.add((siteUrl: siteUrl, topicId: topicId));
    return [postFor(siteUrl)];
  }
}
