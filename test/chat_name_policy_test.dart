import 'dart:async';

import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/plugin_ui_scope.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_search.dart';
import 'package:discourse_native/src/plugins/chat/chat_search_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';
import 'support/fakes.dart';

const _site = 'https://meta.discourse.org';
const _reader = DiscourseUser(id: 7, username: 'reader');

void main() {
  for (final (label, settings, shown) in [
    ('usernames first', <String, Object?>{}, 'sam'),
    (
      'names first except on what people wrote',
      {'prioritize_username_in_ux': false, 'display_name_on_posts': false},
      'sam',
    ),
    (
      'names first everywhere',
      {'prioritize_username_in_ux': false, 'display_name_on_posts': true},
      'Sam Saffron',
    ),
  ]) {
    testWidgets('a search hit names its author for a site with $label', (
      tester,
    ) async {
      final api = _api({_site: _config(settings)});
      await _pump(tester, api);
      await _search(tester);

      expect(find.text(shown, findRichText: true), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^$shown: ')), findsOneWidget);
      final other = shown == 'sam' ? 'Sam Saffron' : 'sam';
      expect(find.text(other, findRichText: true), findsNothing);
    });
  }

  testWidgets('a hit already on screen relabels when the site settings load', (
    tester,
  ) async {
    final gate = Completer<void>();
    final api = _api({
      _site: _config({
        'prioritize_username_in_ux': false,
        'display_name_on_posts': true,
      }),
    }, gate: gate);
    await _pump(tester, api);
    await _search(tester);
    expect(find.text('sam', findRichText: true), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Sam Saffron', findRichText: true), findsOneWidget);
    expect(find.text('sam', findRichText: true), findsNothing);
  });
}

SiteConfig _config(Map<String, Object?> settings) =>
    installedPlugins.models.siteConfig(settings, _site);

FakeDiscourseApi _api(
  Map<String, SiteConfig> configs, {
  Completer<void>? gate,
}) => FakeDiscourseApi(
  user: _reader,
  siteConfigs: configs,
  siteConfigGate: gate,
  chatSearchPagesByKey: {
    FakeDiscourseApi.chatSearchKey('deploy'): ChatSearchPage(
      hits: [
        ChatSearchHit(
          message: ChatMessage(
            id: 1,
            channelId: 9,
            cooked: '<p>deploy 1</p>',
            author: const ChatMessageAuthor(
              id: 2,
              username: 'sam',
              name: 'Sam Saffron',
            ),
            createdAt: DateTime.utc(2026, 8, 25, 10),
          ),
          channel: const ChatChannel(
            id: 9,
            title: 'Ops',
            kind: ChatChannelKind.category,
            threadingEnabled: true,
          ),
          excerpt: 'deploy 1',
        ),
      ],
    ),
  },
);

Future<void> _pump(WidgetTester tester, FakeDiscourseApi api) async {
  final controller = ShellController(
    plugins: installedPlugins,
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: _reader),
    ]),
    api: api,
    authenticator: FakeAuthenticator()..keys[_site] = 'key',
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
  );
  addTearDown(controller.dispose);
  await controller.load();
  await tester.pumpWidget(
    ShellScope(
      controller: controller,
      child: PluginUiScope.own(
        chatPluginId,
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: ChatSearchView(siteUrl: _site)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('chat-search-field')),
    'deploy',
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}
