import 'support/dependency_budget_checks.dart';

const _closureBudgets = <String, (int, int)>{
  'lib/src/data/write_credential.dart': (7, 0),
  'lib/src/data/site_tracker.dart': (17, 0),
  'lib/src/data/sidebar_icon_loader.dart': (10, 0),
  'lib/src/data/current_user_reconciler.dart': (18, 0),
  'lib/src/plugins/discourse_math/math_settings.dart': (184, 2),
  'lib/src/plugins/discourse_math/math_source.dart': (185, 2),
  'lib/src/plugins/gamification/gamification_api.dart': (183, 2),
  'lib/src/plugins/gamification/gamification_controller.dart': (185, 2),
  'lib/src/plugins/gamification/gamification_labels.dart': (183, 2),
  'lib/src/models/youtube_video_data.dart': (3, 0),
  'lib/src/plugins/discourse_lazy_videos/lazy_youtube_parser.dart': (5, 0),
  'lib/src/shell/mobile_presentation.dart': (46, 1),
  'lib/src/shell/forum_access_state.dart': (120, 1),
  'lib/src/shell/composer/recipient_lookup.dart': (114, 0),
};

void main() => testDependencyBudgets(_closureBudgets);
