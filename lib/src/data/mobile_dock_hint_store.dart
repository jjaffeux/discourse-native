import 'package:shared_preferences/shared_preferences.dart';

import 'preference_storage_scope.dart';
import 'serial_operation_queue.dart';

@PreferenceStorage.device('The mobile dock hint is shared by all forums.')
final class MobileDockHintStore {
  const MobileDockHintStore();

  // The old "seen" flag was set automatically, without a user choice.
  static const _key = 'discourse_native.mobile_dock_hint_dismissed';
  static final _operations = SerialOperationQueue();

  Future<bool> isDismissed() => _operations.run(
    owner: MobileDockHintStore,
    key: _key,
    operation: () async {
      try {
        final preferences = await SharedPreferences.getInstance();
        return preferences.get(_key) == true;
      } on Exception {
        return false;
      }
    },
  );

  Future<void> dismiss() => _operations.run(
    owner: MobileDockHintStore,
    key: _key,
    operation: () async {
      try {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setBool(_key, true);
      } on Exception {
        // A storage failure should not interrupt the dock.
      }
    },
  );
}
