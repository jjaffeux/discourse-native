import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/shell/notification_list.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/name_policy_shell.dart';

const _site = 'https://meta.example';

void main() {
  for (final (config, actor) in [
    (const SiteConfig(), 'sam'),
    (
      const SiteConfig(prioritizeUsernameInUx: false, displayNameOnPosts: true),
      'sam',
    ),
    (const SiteConfig(prioritizeFullNameInUx: true), 'Sam Reader'),
  ]) {
    testWidgets(
      'the menu names who notified as ${config.namePolicy.name} does',
      (tester) async {
        final api = FakeDiscourseApi(
          siteConfigs: {_site: config},
          user: const DiscourseUser(username: 'reader'),
          notificationList: [
            DiscourseNotification.fromJson(const {
              'id': 1,
              'notification_type': 2,
              'fancy_title': 'A topic',
              'acting_user_name': 'Sam Reader',
              'data': {'display_username': 'sam'},
            }),
          ],
        );
        final authenticator = FakeAuthenticator()..keys[_site] = 'api-key';
        final shell = ShellController(
          instanceStore: FakeInstanceStore([
            instance(
              'meta.example',
            ).copyWith(user: const DiscourseUser(username: 'reader')),
          ]),
          api: api,
          authenticator: authenticator,
          drafts: FakeDraftStore(),
          trackers: FakeSiteTracker.reset(),
          updater: FakeUpdater(),
          updateStore: FakeUpdateStore(),
        );
        await shell.load();
        addTearDown(shell.dispose);

        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: NotificationSection(siteUrl: _site, onOpened: () {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.bySemanticsLabel(RegExp('^$actor replied to A topic')),
          findsOneWidget,
        );
      },
    );
  }
}
