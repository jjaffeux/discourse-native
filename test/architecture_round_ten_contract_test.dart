import 'support/dependency_budget_checks.dart';

const _closureBudgets = <String, (int, int)>{
  'lib/src/shell/group_pages_port.dart': (100, 0),
  'lib/src/plugins/gamification/gamification_models.dart': (182, 2),
  'lib/src/plugins/poll/poll_composer_parser.dart': (182, 2),
  'lib/src/plugins/local_dates/local_date_composer_parser.dart': (183, 2),
  'lib/src/plugins/chat/chat_stream.dart': (189, 2),
  'lib/src/plugins/chat/chat_composer_target.dart': (182, 2),
  'lib/src/plugins/boards/boards_controller.dart': (184, 2),
  'lib/src/plugins/chat/chat_shell_service.dart': (230, 2),
  'lib/src/shell/topic_list_cursor_coordinator.dart': (94, 0),
  'lib/src/plugins/chat/chat_message_body_staging.dart': (3, 2),
};

void main() => testDependencyBudgets(_closureBudgets);
