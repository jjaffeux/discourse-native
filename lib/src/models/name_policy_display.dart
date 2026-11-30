import 'name_policy.dart';

extension NamePolicyDisplay on NamePolicy {
  /// [personSecondary] as a profile draws it: a username keeps its `@`, a
  /// distinct full name is shown as written.
  String? personSecondaryLine({required String username, String? name}) {
    final secondary = personSecondary(username: username, name: name);
    return secondary == username ? '@$username' : secondary;
  }
}
