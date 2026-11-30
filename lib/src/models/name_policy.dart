/// Which of a person's two names a site shows first, from its
/// `prioritize_username_in_ux` and `display_name_on_posts` settings.
///
/// Core applies two rules. A person themselves (a user card, a list of people,
/// an assignee) leads with their full name unless the site prioritizes
/// usernames, as `prioritizeNameInUx` does. Something a person wrote (a post,
/// a quote, a chat message) also needs the site to show names on posts, as
/// `prioritizeNameFallback` does. Together the two settings leave three
/// policies. A site with `enable_names` off sends no names at all, so it
/// needs no case of its own.
enum NamePolicy {
  /// Core's default: the username leads everywhere.
  usernameFirst,

  /// People lead with their full name; authors on what they wrote keep their
  /// username.
  nameFirstExceptPosts,

  /// The full name leads everywhere.
  nameFirst;

  factory NamePolicy.of({
    required bool prioritizeUsernameInUx,
    required bool displayNameOnPosts,
  }) => switch ((prioritizeUsernameInUx, displayNameOnPosts)) {
    (true, _) => usernameFirst,
    (false, false) => nameFirstExceptPosts,
    (false, true) => nameFirst,
  };

  /// The label for a person: user cards, lists of people, assignees.
  String person({required String username, String? name}) =>
      this == usernameFirst ? username : _nameOr(username, name);

  /// The label for the author of a post, a quote, or a chat message.
  String author({required String username, String? name}) =>
      this == nameFirst ? _nameOr(username, name) : username;

  /// The identifier a profile shows under [person]: the username under a
  /// leading full name, or a distinct full name under a leading username.
  String? personSecondary({required String username, String? name}) {
    final fullName = _trimmed(name);
    if (fullName == null) return null;
    if (person(username: username, name: name) != username) return username;
    return fullName == username ? null : fullName;
  }

  static String _nameOr(String username, String? name) =>
      _trimmed(name) ?? username;

  static String? _trimmed(String? name) {
    final trimmed = name?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
