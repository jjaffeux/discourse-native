import 'support/dependency_budget_checks.dart';

const _closureBudgets = <String, (int, int)>{
  'lib/src/data/discourse_transport.dart': (35, 0),
  'lib/src/data/discourse_plugin_transport.dart': (37, 0),
  'lib/src/data/site_message_bus_bootstrap.dart': (38, 0),
  'lib/src/data/instance_store.dart': (44, 0),
  'lib/src/plugins/chat/chat_composer_draft_session.dart': (220, 2),
  'lib/src/plugins/gifs/gif_picker_session_impl.dart': (186, 2),
  'lib/src/plugins/nested_replies/nested_replies_admin_controller.dart': (
    184,
    2,
  ),
  'lib/src/shell/header_preferences_controller.dart': (7, 0),
  'lib/src/shell/message_archive_transactions.dart': (133, 1),
  'lib/src/shell/topic_navigation_attempts.dart': (127, 1),
  'lib/src/shell/composer/slash_query.dart': (8, 0),
};

void main() => testDependencyBudgets(_closureBudgets);
