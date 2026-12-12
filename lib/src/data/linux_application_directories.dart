import 'dart:io';

import '../foundation/private_file_permissions.dart';
import 'linux_preferences_store.dart';

/// Restricts both Linux data directories and any existing preferences file to
/// the owner. Older builds used the default umask, which could expose usernames
/// and private message titles to other local users.
///
/// Attempt both directories before reporting the first failure.
Future<void> restrictLinuxApplicationDirectories({
  bool? isLinux,
  required Future<Directory> Function() supportDirectory,
  required Future<Directory> Function() cacheDirectory,
}) async {
  if (!(isLinux ?? Platform.isLinux)) return;
  await Future.wait([
    () async {
      final support = await supportDirectory();
      await ensurePrivateDirectory(support);
      final preferences = linuxPreferencesFile(support);
      if (await preferences.exists()) restrictPrivateFile(preferences);
    }(),
    () async {
      await ensurePrivateDirectory(await cacheDirectory());
    }(),
  ]);
}
