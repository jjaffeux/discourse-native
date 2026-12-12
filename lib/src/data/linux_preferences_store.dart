import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:discourse_native/l10n/strings.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../foundation/private_file_document.dart';

/// Keep the filename used by `shared_preferences_linux` for existing installs.
File linuxPreferencesFile(Directory support) =>
    File('${support.path}/shared_preferences.json');

/// Keeps the plugin's JSON format and `flutter.` key prefix. Every mutation
/// rereads the file under a cross-process lock, then atomically replaces it
/// with an owner-only file. This protects other processes' edits and leaves
/// the previous document intact if a save is interrupted.
///
/// A damaged document is set aside, reported once and read as empty so the
/// app can still start.
final class LinuxPreferencesStore extends SharedPreferencesStorePlatform {
  LinuxPreferencesStore({required this._file});

  /// Replaces the plugin the Flutter tool registered. It must run before the
  /// first `SharedPreferences.getInstance`, which caches what it read.
  static void install({required PrivateFileResolver file, bool? isLinux}) {
    if (!(isLinux ?? Platform.isLinux)) return;
    SharedPreferencesStorePlatform.instance = LinuxPreferencesStore(file: file);
  }

  static const String _defaultPrefix = 'flutter.';

  final PrivateFileResolver _file;
  Future<File>? _location;

  /// Cache the last document in both forms. Frequent tab anchor saves can
  /// reuse the unchanged input when comparing it to the updated document.
  ({String text, Map<String, Object> preferences})? _known;

  late final PrivateFileDocument<Map<String, Object>> _document =
      PrivateFileDocument(
        target: _target,
        empty: () => <String, Object>{},
        decode: _decode,
        encode: _encode,
        setAsideUndecodable: (_) {},
      );

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(
    GetAllParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    final filter = _snapshotFilter(parameters.filter);
    return _document.read(
      (preferences) => PrivateFileResult({
        for (final MapEntry(:key, :value) in preferences.entries)
          if (_matches(filter, key))
            key: value is List<String> ? List.of(value) : value,
      }),
    );
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    // The caller keeps its list and may change it before this write runs.
    final saved = value is List ? List<String>.of(value.cast()) : value;
    return _commit((preferences) => preferences[key] = saved);
  }

  @override
  Future<bool> remove(String key) =>
      _commit((preferences) => preferences.remove(key));

  @override
  Future<bool> clear() => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) {
    final filter = _snapshotFilter(parameters.filter);
    return _commit(
      (preferences) =>
          preferences.removeWhere((key, _) => _matches(filter, key)),
    );
  }

  static PreferencesFilter _snapshotFilter(PreferencesFilter filter) =>
      PreferencesFilter(
        prefix: filter.prefix,
        allowList: filter.allowList == null
            ? null
            : Set.unmodifiable(filter.allowList!),
      );

  /// Callers expect the plugin's `false` result for refused saves.
  Future<bool> _commit(
    void Function(Map<String, Object> preferences) change,
  ) async {
    try {
      await _document.update((preferences) {
        change(preferences);
        return PrivateFileResult.done;
      });
      return true;
    } on Exception {
      return false;
    }
  }

  /// Shared while pending so operations reach the document's queue in the
  /// order they were issued; forgotten on failure so a later one can retry.
  Future<File> _target() {
    if (_location case final location?) return location;
    final location = _locate();
    _location = location;
    unawaited(
      location.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_location, location)) _location = null;
        },
      ),
    );
    return location;
  }

  Future<File> _locate() async => _file();

  static bool _matches(PreferencesFilter filter, String key) =>
      key.startsWith(filter.prefix) &&
      (filter.allowList?.contains(key) ?? true);

  /// Discard unsupported values before a typed preferences getter sees them.
  Map<String, Object> _decode(String text) {
    final known = _known;
    if (known != null && known.text == text) return Map.of(known.preferences);
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, Object?>) {
      throw FormatException(appL10n.preferencesAreNotAJSONObject);
    }
    final preferences = {
      for (final MapEntry(:key, :value) in decoded.entries)
        key: ?_storedValue(value),
    };
    _known = (text: text, preferences: Map.of(preferences));
    return preferences;
  }

  /// Lists are never changed in place, so the remembered copy may share them.
  String _encode(Map<String, Object> preferences) {
    final known = _known;
    if (known != null && _holdSameValues(known.preferences, preferences)) {
      return known.text;
    }
    final text = jsonEncode(preferences);
    _known = (text: text, preferences: Map.of(preferences));
    return text;
  }

  /// Identity distinguishes `1` from `1.0` while matching shared list values.
  static bool _holdSameValues(Map<String, Object> a, Map<String, Object> b) =>
      a.length == b.length &&
      a.entries.every((entry) => identical(b[entry.key], entry.value));

  static Object? _storedValue(Object? value) => switch (value) {
    bool() || int() || double() || String() => value,
    List() when value.every((item) => item is String) => List<String>.of(
      value.cast(),
    ),
    _ => null,
  };
}
