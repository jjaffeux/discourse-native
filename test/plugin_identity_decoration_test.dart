import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/plugin_api/plugin_registry.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/shell/user_card_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/name_policy_shell.dart';

const _site = 'https://identity.example';
const _post = Post(
  id: 1,
  postNumber: 1,
  username: 'author',
  cooked: '<p>Body</p>',
);
const _card = UserCard(id: 1, username: 'author', name: 'Member');
const _owner = PluginId('identity-sample');
const _service = PluginServiceKey<String>(owner: _owner, name: 'message');
const _foreign = PluginServiceKey<String>(
  owner: PluginId('foreign'),
  name: 'message',
);

void main() {
  testWidgets('absent contributions leave identities unchanged', (
    tester,
  ) async {
    final shell = await _controller(_IdentityPlugin());
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      _host(
        shell,
        Builder(
          builder: (context) {
            expect(
              PluginRegistry.empty.postAuthorDecorations(context, _site, _post),
              isEmpty,
            );
            expect(
              PluginRegistry.empty.userCardIdentityDecorations(
                context,
                _site,
                _card,
              ),
              isEmpty,
            );
            return const UserCardHeader(siteUrl: _site, card: _card);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('author'), findsOneWidget);
    expect(find.text('Member'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'real shell lease forwards synchronous retirement and unsubscribe',
    () async {
      final plugin = _IdentityPlugin();
      final shell = await _controller(plugin);
      addTearDown(shell.dispose);
      final lease = plugin.requests!.capture(_site);
      var notifications = 0;
      lease.onRetire(() {
        expect(lease.isCurrent, isFalse);
        notifications++;
      });
      final detach = lease.onRetire(() => fail('detached observer called'));
      detach();
      shell.lifecycle.invalidate(_site);
      expect(notifications, 1);
      lease.onRetire(() => notifications++);
      expect(notifications, 2);
      expect(lease.commit(() => fail('retired commit')), isFalse);
    },
  );

  for (final mobile in [false, true]) {
    testWidgets('card identity scopes builders and widgets, mobile=$mobile', (
      tester,
    ) async {
      final plugin = _IdentityPlugin();
      final shell = await _controller(plugin);
      addTearDown(shell.dispose);
      await tester.pumpWidget(
        _host(
          shell,
          UserCardHeader(siteUrl: _site, card: _card, mobileSheet: mobile),
        ),
      );
      await tester.pumpAndSettle();
      expect(plugin.cardInput, (_site, _card));
      expect(find.text('card-owned'), findsOneWidget);
      await tester.tap(find.text('card-owned'));
      expect(plugin.activations, 1);
      expect(find.text('author'), findsOneWidget);
      final name = tester.getRect(find.text('author'));
      final decoration = tester.getRect(find.text('card-owned'));
      expect(decoration.left, greaterThan(name.right));
      expect(decoration.center.dy, closeTo(name.center.dy, 1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (config, shown) in [
    (const SiteConfig(), 'author'),
    (const SiteConfig(prioritizeUsernameInUx: false), 'author'),
    (
      const SiteConfig(prioritizeUsernameInUx: false, displayNameOnPosts: true),
      'Author Name',
    ),
  ]) {
    testWidgets(
      'post header names its author as ${config.namePolicy.name} does',
      (tester) async {
        final shell = await _controller(
          _IdentityPlugin(),
          siteConfig: config,
          post: const Post(
            id: 1,
            postNumber: 1,
            username: 'author',
            name: 'Author Name',
            cooked: '<p>Body</p>',
          ),
        );
        addTearDown(shell.dispose);
        await tester.pumpWidget(
          _host(
            shell,
            const TopicPostPresentation(siteUrl: _site, topicId: 7, postId: 1),
          ),
        );
        await tester.pumpAndSettle();
        final other = shown == 'author' ? 'Author Name' : 'author';
        expect(find.text(shown), findsOneWidget);
        expect(find.text(other), findsNothing);
      },
    );
  }

  for (final pluginReader in [false, true]) {
    for (final mobile in [false, true]) {
      testWidgets(
        'structural decoration slots reach reader=$pluginReader mobile=$mobile',
        (tester) async {
          final plugin = _IdentityPlugin(allPlacements: true);
          final shell = await _controller(plugin);
          addTearDown(shell.dispose);
          final child = pluginReader
              ? PluginTopicPost(
                  reader: _Reader(),
                  postId: 1,
                  layout: TopicPostLayout.compact,
                  authorBadges: const [DBadge.inline(child: Text('caller'))],
                )
              : const TopicPostPresentation(
                  siteUrl: _site,
                  topicId: 7,
                  postId: 1,
                  authorBadges: [DBadge.inline(child: Text('caller'))],
                );
          await tester.pumpWidget(_host(shell, child, mobile: mobile));
          await tester.pumpAndSettle();
          final name = tester.getRect(find.text('author'));
          expect(
            tester.getRect(find.text('before-owned')).right,
            lessThan(name.left),
          );
          expect(
            tester.getRect(find.text('post-owned')).left,
            greaterThan(name.right),
          );
          expect(find.text('caller'), findsOneWidget);
          expect(find.byTooltip('avatar-owned'), findsOneWidget);
          expect(
            tester.getRect(find.byTooltip('avatar-owned')).top,
            greaterThanOrEqualTo(
              tester.getRect(find.byType(DAvatar).first).bottom,
            ),
          );
          await tester.tap(find.byTooltip('avatar-owned'));
          expect(plugin.activations, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final pluginReader in [false, true]) {
    testWidgets(
      'shared post identity keeps caller badges and one contribution, pluginReader=$pluginReader',
      (tester) async {
        final plugin = _IdentityPlugin();
        final shell = await _controller(plugin);
        addTearDown(shell.dispose);
        final child = pluginReader
            ? PluginTopicPost(
                reader: _Reader(),
                postId: 1,
                layout: TopicPostLayout.compact,
                authorBadges: const [DBadge.inline(child: Text('caller'))],
              )
            : const TopicPostPresentation(
                siteUrl: _site,
                topicId: 7,
                postId: 1,
                authorBadges: [DBadge.inline(child: Text('caller'))],
              );
        await tester.pumpWidget(_host(shell, child));
        await tester.pumpAndSettle();
        expect(plugin.postInput, (_site, _post));
        expect(find.text('post-owned'), findsOneWidget);
        await tester.tap(find.text('post-owned'));
        expect(plugin.activations, 1);
        expect(find.text('caller'), findsOneWidget);
        expect(find.text('author'), findsOneWidget);
        expect(
          tester.getRect(find.text('post-owned')).left,
          greaterThan(tester.getRect(find.text('author')).right),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Widget _host(ShellController shell, Widget child, {bool mobile = false}) =>
    ShellScope(
      controller: shell,
      child: PluginScope(
        session: shell.pluginSession,
        registry: shell.plugins.registry,
        child: MaterialApp(
          theme: AppTheme.light.copyWith(
            platform: mobile ? TargetPlatform.iOS : TargetPlatform.macOS,
          ),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );

Future<ShellController> _controller(
  _IdentityPlugin plugin, {
  SiteConfig? siteConfig,
  Post post = _post,
}) async {
  final installed = PluginInstaller.install(
    PluginManifest([_IdentityModule(plugin)]),
  );
  addTearDown(installed.close);
  final shell = ShellController(
    plugins: installed,
    instanceStore: FakeInstanceStore([instance('identity.example')]),
    api: FakeDiscourseApi(
      siteConfigs: siteConfig == null ? const {} : {_site: siteConfig},
    ),
    authenticator: FakeAuthenticator(),
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    trackers: FakeSiteTracker.reset(),
    updateStore: FakeUpdateStore(),
  );
  await shell.load();
  shell.store.put(_site, const TopicDetail(id: 7, title: 'Topic', stream: [1]));
  shell.store.put(_site, post);
  shell.pushContent(
    ContentRoute.topic(topicId: 7, slug: 'topic', title: 'Topic'),
  );
  return shell;
}

final class _IdentityModule implements PluginModule {
  const _IdentityModule(this.plugin);
  final _IdentityPlugin plugin;
  @override
  PluginDescriptor get descriptor => const PluginDescriptor(id: _owner);
  @override
  void register(PluginRegistrar registrar) {
    registrar.addCapability(plugin);
    registrar.addSession((bindings, _) {
      plugin.requests = bindings.require(corePluginRequestPort);
      return PluginSessionContribution(
        lifecycle: _Lifecycle(),
        services: const [PluginService<Object>(_service, 'owned')],
      );
    }, requires: const [corePluginRequestPort]);
  }
}

final class _Lifecycle extends PluginSessionLifecycle {}

final class _IdentityPlugin
    implements
        SitePlugin,
        PostAuthorDecorationPlugin,
        UserCardIdentityDecorationPlugin {
  _IdentityPlugin({this.allPlacements = false});
  final bool allPlacements;
  PluginRequestHost? requests;
  int activations = 0;
  (String, Post)? postInput;
  (String, UserCard)? cardInput;
  @override
  String get name => _owner.value;
  void checkOwner(BuildContext context) {
    expect(PluginUiScope.ownerOf(context), _owner);
    expect(PluginUiScope.require(context, _service), 'owned');
    expect(() => PluginUiScope.require(context, _foreign), throwsStateError);
  }

  Widget decoration(String label, BuildContext callbackContext) => Builder(
    builder: (context) {
      checkOwner(context);
      return DButton(
        variant: DButtonVariant.inline,
        label: Text('$label-${PluginUiScope.require(context, _service)}'),
        onPressed: () {
          checkOwner(callbackContext);
          activations++;
        },
      );
    },
  );
  @override
  Listenable? postAuthorDecorationsListenable(
    BuildContext context,
    String siteUrl,
    Post post,
  ) {
    checkOwner(context);
    return null;
  }

  @override
  Listenable? userCardIdentityDecorationsListenable(
    BuildContext context,
    String siteUrl,
    UserCard user,
  ) {
    checkOwner(context);
    return null;
  }

  @override
  List<PostAuthorDecoration> postAuthorDecorations(
    BuildContext context,
    String siteUrl,
    Post post,
  ) {
    checkOwner(context);
    postInput = (siteUrl, post);
    return [
      PostAuthorDecoration(child: decoration('post', context)),
      if (allPlacements) ...[
        PostAuthorDecoration(
          placement: PostAuthorDecorationPlacement.beforeName,
          child: decoration('before', context),
        ),
        PostAuthorDecoration(
          placement: PostAuthorDecorationPlacement.afterAvatar,
          child: Builder(
            builder: (inner) {
              checkOwner(inner);
              return DButton.iconOnly(
                tooltip: 'avatar-owned',
                density: DButtonDensity.inlineMetadata,
                variant: DButtonVariant.inline,
                icon: const DIcon(DIcons.penToSquare),
                onPressed: () {
                  checkOwner(context);
                  activations++;
                },
              );
            },
          ),
        ),
      ],
    ];
  }

  @override
  List<Widget> userCardIdentityDecorations(
    BuildContext context,
    String siteUrl,
    UserCard user,
  ) {
    checkOwner(context);
    cardInput = (siteUrl, user);
    return [decoration('card', context)];
  }
}

final class _Reader implements PluginTopicReader {
  @override
  bool get isCurrent => true;
  @override
  String get siteUrl => _site;
  @override
  int get topicId => 7;
  @override
  Post? post(int id) => id == 1 ? _post : null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
