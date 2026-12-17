import 'package:discourse_native/l10n/strings.dart';
import 'package:discourse_plugin_api/discourse_plugin_api.dart';
import 'package:flutter/foundation.dart';

import '../foundation/uri_path.dart';
import 'json.dart';
import 'notification.dart';

@immutable
final class BookmarkTargetType {
  const BookmarkTargetType({
    required this.owner,
    required this.name,
    required this.wireName,
    required this.refreshLabel,
    this.updatesTopicBookmarkState = false,
  });

  static const post = BookmarkTargetType(
    owner: PluginId('core'),
    name: 'post',
    wireName: 'Post',
    refreshLabel: 'topic',
    updatesTopicBookmarkState: true,
  );
  static const topic = BookmarkTargetType(
    owner: PluginId('core'),
    name: 'topic',
    wireName: 'Topic',
    refreshLabel: 'topic',
    updatesTopicBookmarkState: true,
  );

  final PluginId owner;
  final String name;
  final String wireName;
  final String refreshLabel;
  final bool updatesTopicBookmarkState;

  String get id => '${owner.value}/$name';

  static BookmarkTargetType? read(Object? value) {
    for (final type in const [post, topic]) {
      if (value == type.wireName) return type;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is BookmarkTargetType &&
      other.owner == owner &&
      other.name == name &&
      other.wireName == wireName &&
      other.refreshLabel == refreshLabel &&
      other.updatesTopicBookmarkState == updatesTopicBookmarkState;

  @override
  int get hashCode => Object.hash(
    owner,
    name,
    wireName,
    refreshLabel,
    updatesTopicBookmarkState,
  );

  @override
  String toString() => id;
}

enum BookmarkAutoDeletePreference {
  never(0),
  whenReminderSent(1),
  onOwnerReply(2),
  clearReminder(3);

  const BookmarkAutoDeletePreference(this.wireValue);

  final int wireValue;

  String get label => switch (this) {
    never => appL10n.keepBookmark,
    whenReminderSent => appL10n.deleteAfterTheReminder,
    onOwnerReply => appL10n.deleteOnceIReply,
    clearReminder => appL10n.keepBookmarkAndClearReminder,
  };

  static BookmarkAutoDeletePreference read(
    Object? value, {
    BookmarkAutoDeletePreference fallback = clearReminder,
  }) {
    final wire = jsonIntOrNull(value);
    for (final preference in values) {
      if (preference.wireValue == wire) return preference;
    }
    return fallback;
  }
}

@immutable
class Bookmark {
  const Bookmark({
    required this.id,
    this.bookmarkableId,
    this.bookmarkableType,
    this.postNumber,
    this.categoryId,
    this.title = '',
    this.name,
    this.author,
    this.path,
    this.reminderAt,
    this.pinned = false,
    this.autoDeletePreference = BookmarkAutoDeletePreference.clearReminder,
  });

  factory Bookmark.fromJson(Map<String, dynamic> json) {
    final user = jsonObject(json['user']);

    return Bookmark(
      id: jsonInt(json['id']),
      bookmarkableId: jsonIntOrNull(json['bookmarkable_id']),
      bookmarkableType: jsonText(json['bookmarkable_type']),
      // The topic view serializes a post bookmark's `post_number`; the user
      // menu's list serializer names the same number `linked_post_number`.
      postNumber:
          jsonIntOrNull(json['post_number']) ??
          jsonIntOrNull(json['linked_post_number']),
      categoryId: jsonIntOrNull(json['category_id']),
      title: jsonTitle(
        json['title'],
        json['fancy_title'],
        localized: json['fancy_title_localized'],
      ),
      name: jsonText(json['name']),
      author: jsonText(user['username']),
      path: _path(json['bookmarkable_url']),
      reminderAt: jsonDate(json['reminder_at']),
      pinned: json['pinned'] == true,
      autoDeletePreference: BookmarkAutoDeletePreference.read(
        json['auto_delete_preference'],
      ),
    );
  }

  static Bookmark? fromPostJson(Map<String, dynamic> json) {
    if (json['bookmarked'] != true) return null;
    final bookmarkId = jsonIntOrNull(json['bookmark_id']);
    final postId = jsonIntOrNull(json['id']);
    if (bookmarkId == null || bookmarkId <= 0 || postId == null) return null;
    return Bookmark(
      id: bookmarkId,
      bookmarkableId: postId,
      bookmarkableType: BookmarkTargetType.post.wireName,
      postNumber: jsonIntOrNull(json['post_number']),
      name: jsonText(json['bookmark_name']),
      reminderAt: jsonDate(json['bookmark_reminder_at']),
      autoDeletePreference: BookmarkAutoDeletePreference.read(
        json['bookmark_auto_delete_preference'],
      ),
    );
  }

  static String? _path(Object? value) {
    final url = jsonText(value);
    if (url == null) return null;

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return url;
    if (tryUriPathSegments(uri)?.firstOrNull != 't') return url;

    final path = StringBuffer(uri.path);
    if (uri.hasQuery) path.write('?${uri.query}');
    if (uri.hasFragment) path.write('#${uri.fragment}');
    return path.toString();
  }

  final int id;

  final int? bookmarkableId;
  final String? bookmarkableType;
  final int? postNumber;
  final int? categoryId;

  BookmarkTargetType? get coreTargetType =>
      BookmarkTargetType.read(bookmarkableType);

  final String title;

  final String? name;

  final String? author;

  final String? path;

  final DateTime? reminderAt;
  final bool pinned;

  /// A reminder expires at its scheduled instant, regardless of display zone.
  bool reminderExpiredAt(DateTime now) =>
      reminderAt != null && !reminderAt!.isAfter(now);

  final BookmarkAutoDeletePreference autoDeletePreference;

  Bookmark copyWith({
    String? name,
    bool clearName = false,
    DateTime? reminderAt,
    bool clearReminder = false,
    BookmarkAutoDeletePreference? autoDeletePreference,
    bool? pinned,
  }) => Bookmark(
    id: id,
    bookmarkableId: bookmarkableId,
    bookmarkableType: bookmarkableType,
    postNumber: postNumber,
    categoryId: categoryId,
    title: title,
    name: clearName ? null : (name ?? this.name),
    author: author,
    path: path,
    reminderAt: clearReminder ? null : (reminderAt ?? this.reminderAt),
    pinned: pinned ?? this.pinned,
    autoDeletePreference: autoDeletePreference ?? this.autoDeletePreference,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Bookmark &&
          other.id == id &&
          other.bookmarkableId == bookmarkableId &&
          other.bookmarkableType == bookmarkableType &&
          other.postNumber == postNumber &&
          other.categoryId == categoryId &&
          other.title == title &&
          other.name == name &&
          other.author == author &&
          other.path == path &&
          other.reminderAt == reminderAt &&
          other.pinned == pinned &&
          other.autoDeletePreference == autoDeletePreference;

  @override
  int get hashCode => Object.hash(
    id,
    bookmarkableId,
    bookmarkableType,
    postNumber,
    categoryId,
    title,
    name,
    author,
    path,
    reminderAt,
    pinned,
    autoDeletePreference,
  );
}

typedef BookmarkPayload = ({
  List<DiscourseNotification> reminders,
  List<Bookmark> bookmarks,
});

/// One page of `/u/{username}/bookmarks.json`, the paged list behind the web
/// client's bookmarks page.
@immutable
class BookmarkListPage {
  const BookmarkListPage({this.bookmarks = const [], this.hasMore = false});

  factory BookmarkListPage.fromJson(Map<String, dynamic> json) {
    // A page with nothing on it is answered as a bare `{"bookmarks": []}`,
    // without the `user_bookmark_list` root and without a next-page link.
    final list = jsonObject(json['user_bookmark_list']);
    return BookmarkListPage(
      // The page size is the server's. Cutting a page short here would skip
      // whatever lay past the cut: the next page starts after core's own
      // page, not after what was kept.
      bookmarks: List.unmodifiable([
        for (final entry in jsonObjects(list['bookmarks']))
          if (Bookmark.fromJson(entry) case final bookmark when bookmark.id > 0)
            bookmark,
      ]),
      // Core only writes `more_bookmarks_url` while rows remain past this
      // page; its presence, not the row count, is what says so.
      hasMore: jsonText(list['more_bookmarks_url']) != null,
    );
  }

  final List<Bookmark> bookmarks;
  final bool hasMore;
}
