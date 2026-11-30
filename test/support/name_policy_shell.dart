import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// The two name settings that lead with a full name, for tests that need a
/// site whose names are shown first.
const namesFirstConfig = SiteConfig(
  prioritizeUsernameInUx: false,
  displayNameOnPosts: true,
);

const namesFirstExceptPostsConfig = SiteConfig(prioritizeUsernameInUx: false);

/// Names a policy in a test's description by the rules that lead with a full
/// name.
extension NamePolicyLabel on NamePolicy {
  String get name {
    final rules = [
      if (namesPeople) 'people',
      if (namesAuthors) 'authors',
      if (namesActors) 'actors',
    ];
    return rules.isEmpty ? 'usernameFirst' : 'names ${rules.join(', ')}';
  }
}

/// A loaded shell whose [site] has the given [config], defaulting to core's
/// usernames-first settings. [api] must answer [config] itself when given.
Future<ShellController> shellWithSiteConfig(
  WidgetTester tester, {
  String site = 'https://meta.example',
  SiteConfig config = const SiteConfig(),
  FakeDiscourseApi? api,
}) async {
  final shell = ShellController(
    instanceStore: FakeInstanceStore([instance(Uri.parse(site).host)]),
    api: api ?? FakeDiscourseApi(siteConfigs: {site: config}),
    authenticator: FakeAuthenticator(),
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
  );
  await shell.load();
  addTearDown(shell.dispose);
  return shell;
}

Widget namePolicyHost(ShellController shell, Widget child) => ShellScope(
  controller: shell,
  child: MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: child),
  ),
);
