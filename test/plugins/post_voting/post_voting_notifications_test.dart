import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/plugin_registry.dart';
import 'package:discourse_native/src/plugins/post_voting/post_voting_plugin.dart';
import 'package:flutter_test/flutter_test.dart';

const _siteUrl = 'https://forum.example';

void main() {
  final registry = PluginRegistry.validated(const [PostVotingPlugin()]);

  test('a commenter is named as prioritize_full_name_in_ux asks', () {
    final comment = DiscourseNotification.fromJson(const {
      'id': 9,
      'notification_type': 35,
      'topic_id': 7,
      'post_number': 2,
      'slug': 'a-question',
      'fancy_title': 'A question',
      'acting_user_name': 'Sam Saffron',
      'data': {'display_username': 'sam', 'post_voting_comment_id': 51},
    });
    String? actor(NamePolicy names) => registry
        .resolveNotification(_siteUrl, comment, names)
        .presentation
        .actor;

    expect(actor(NamePolicy.usernameFirst), 'sam');
    expect(actor(const NamePolicy(namesActors: true)), 'Sam Saffron');
    expect(
      registry
          .resolveNotification(_siteUrl, comment, NamePolicy.usernameFirst)
          .path,
      '/t/a-question/7/2#post-voting-comment-51',
    );
  });
}
