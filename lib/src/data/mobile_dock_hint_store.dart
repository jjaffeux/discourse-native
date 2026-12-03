import 'package:shared_preferences/shared_preferences.dart';

import 'preference_storage_scope.dart';
import 'serial_operation_queue.dart';

@PreferenceStorage.device('The mobile dock hint is shared by all forums.')
final class MobileDockHintStore {
  const MobileDockHintStore();

  static const _key = 'discourse_native.mobile_dock_hint_seen';
  static final _operations = SerialOperationQueue();

  /// Shows the first eligible hint and saves its dismissal across launches.
  Future<void> showOnce(bool Function() show) => _operations.run(
    owner: MobileDockHintStore,
    key: _key,
    operation: () async {
      final SharedPreferences preferences;
      try {
        preferences = await SharedPreferences.getInstance();
      } on Exception {
        return;
      }
      if (preferences.get(_key) == true || !show()) return;
      try {
        await preferences.setBool(_key, true);
      } on Exception {
        // A storage failure should not interrupt the dock.
      }
    },
  );
}
