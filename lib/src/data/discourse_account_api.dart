import 'dart:async';

import 'package:discourse_native/l10n/strings.dart';
import 'package:http/http.dart' as http;

import '../models/bookmark.dart';
import '../models/bookmark_reminder.dart';
import '../models/discourse_model_codec.dart';
import '../models/discourse_user.dart';
import '../models/do_not_disturb.dart';
import '../models/json.dart';
import '../models/notification.dart';
import '../models/notification_totals.dart';
import '../models/sidebar.dart';
import '../models/topic_tracking_state.dart';
import '../models/user_activity.dart';
import '../models/user_card.dart';
import '../models/user_draft.dart';
import '../models/user_preferences.dart';
import '../models/user_profile.dart';
import '../models/user_summary.dart';
import 'discourse_transport.dart';
import 'json_decode.dart';
import 'sidebar_icon_loader.dart';
import 'site_lookup_failure.dart';
import 'write_failure.dart';

final class DiscourseAccountApi {
  DiscourseAccountApi(
    this._transport,
    this._models, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  final DiscourseTransport _transport;
  final DiscourseModelCodec _models;
  late final _sidebarIcons = SidebarIconLoader(_transport.get, _models.icons);
  static const int maximumRecentNotifications = 60;
  static const int maximumUserMenuBookmarkRows = 20;
  static const int maximumUserActivityPageSize = UserActivityPage.maximumItems;
  static const int maximumUserDraftPageSize = 30;

  Future<DiscourseUser> currentUser({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    final Map<String, dynamic> body;
    try {
      body = await _transport.getObject(
        Uri.parse('$siteUrl/session/current.json'),
        siteUrl: siteUrl,
        apiKey: apiKey,
        clientId: clientId,
      );
    } on SiteLookupException catch (error) {
      // Missing accounts return 404. Only the API key lookup before
      // `session#current` can return 403 with `invalid_access`.
      if (error.statusCode == 403 && error.errorType == 'invalid_access') {
        throw ApiKeyRejectedException(siteUrl);
      }
      rethrow;
    }
    final user = _requireUser(body['current_user'], siteUrl);
    if (jsonText(user['username']) == null) {
      throw SiteLookupException(SiteLookupFailure.notDiscourse, siteUrl);
    }
    return _models.currentUser(user, siteUrl);
  }

  Future<TopicTrackingState> topicTrackingState({
    required String siteUrl,
    required String apiKey,
    required String username,
    String? clientId,
  }) async {
    final response = await _transport.get(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username)}/topic-tracking-state.json',
      ),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    try {
      return await decodeAndProjectJsonHttpResponse(
        response,
        project: _topicTrackingStateProjection(
          appL10n.expectedATopicTrackingStateList,
        ),
      );
    } catch (error, stackTrace) {
      throw SiteLookupException(
        SiteLookupFailure.unreachable,
        siteUrl,
        cause: error,
        causeStackTrace: stackTrace,
      );
    }
  }

  Future<UserPreferences> loadUserPreferences({
    required String siteUrl,
    required String apiKey,
    required String username,
    String? clientId,
  }) async {
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/u/${Uri.encodeComponent(username)}.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    return _models.userPreferences(jsonObject(body['user']));
  }

  Future<UserPreferences> updateUserPreferences({
    required String siteUrl,
    required String apiKey,
    required String username,
    required UserPreferences fallback,
    required Map<String, Object?> values,
    String? clientId,
  }) async {
    _validateUserPreferenceValues(values);
    final body = await _transport.write(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username.toLowerCase())}.json',
      ),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: values,
    );
    return _models.userPreferences(
      jsonObject(body['user']),
      fallback: fallback,
    );
  }

  Future<List<SidebarSection>> customSidebarSections({
    required String siteUrl,
    String? apiKey,
    String? clientId,
  }) async {
    final authenticated = apiKey != null;
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/${authenticated ? 'sidebar_sections' : 'site'}.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    try {
      final values =
          body[authenticated
              ? 'sidebar_sections'
              : 'anonymous_sidebar_sections'];
      return await _sidebarIcons.load(values, siteUrl);
    } catch (error, stackTrace) {
      throw SiteLookupException(
        SiteLookupFailure.unreachable,
        siteUrl,
        cause: error,
        causeStackTrace: stackTrace,
      );
    }
  }

  Future<SidebarSection> reorderSidebarLinks({
    required String siteUrl,
    required String apiKey,
    required int sectionId,
    required List<int> linksOrder,
    String? clientId,
  }) async {
    final body = await _transport.write(
      Uri.parse('$siteUrl/sidebar_sections/$sectionId/reorder.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {'links_order': linksOrder},
    );
    final sections = await _sidebarIcons.load([
      body['sidebar_section'],
    ], siteUrl);
    final section = sections.singleOrNull;
    if (section == null || section.remoteId != sectionId) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return section;
  }

  Future<List<SidebarSection>> moveSidebarLink({
    required String siteUrl,
    required String apiKey,
    required int sourceSectionId,
    required int targetSectionId,
    required int linkId,
    required int position,
    String? clientId,
  }) async {
    final body = await _transport.write(
      Uri.parse('$siteUrl/sidebar_sections/$sourceSectionId/move_link.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {
        'link_id': linkId,
        'target_section_id': targetSectionId,
        'position': position,
      },
    );
    final sections = await _sidebarIcons.load(
      body['sidebar_sections'],
      siteUrl,
    );
    if (sections.length != 2 ||
        sections
                .where((section) => section.remoteId == sourceSectionId)
                .length !=
            1 ||
        sections
                .where((section) => section.remoteId == targetSectionId)
                .length !=
            1) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return sections;
  }

  Future<NotificationTotals> notificationTotals({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/notifications/totals.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    return _models.notificationTotals(body);
  }

  Future<List<DiscourseNotification>> notifications({
    required String siteUrl,
    required String apiKey,
    int limit = 30,
    List<NotificationTypeName> filterByTypes = const [],
    bool background = false,
    String? clientId,
  }) async {
    if (limit < 1 || limit > maximumRecentNotifications) {
      throw RangeError.range(limit, 1, maximumRecentNotifications, 'limit');
    }
    final url = Uri.parse('$siteUrl/notifications.json').replace(
      queryParameters: {
        'recent': 'true',
        'limit': '$limit',
        if (filterByTypes.isNotEmpty) ...{
          'filter_by_types': filterByTypes.map((type) => type.value).join(','),
          'silent': 'true',
        } else if (!background)
          'bump_last_seen_reviewable': 'true',
      },
    );
    final body = await _transport.getObject(
      url,
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    return List.unmodifiable([
      for (final entry in jsonObjects(body['notifications']).take(limit))
        DiscourseNotification.fromJson(entry),
    ]);
  }

  Future<BookmarkPayload> bookmarks({
    required String siteUrl,
    required String apiKey,
    required String username,
    String? clientId,
  }) async {
    final body = await _transport.getObject(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username)}/user-menu-bookmarks.json',
      ),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    // Core gives this menu route one twenty-row budget, with due reminders
    // first. Keep that boundary locally too: a broken serializer response must
    // not turn opening the user menu into an arbitrary eager list build.
    final reminderEntries = jsonObjects(
      body['notifications'],
    ).take(maximumUserMenuBookmarkRows).toList(growable: false);
    final bookmarkBudget = maximumUserMenuBookmarkRows - reminderEntries.length;

    return (
      reminders: List<DiscourseNotification>.unmodifiable([
        for (final entry in reminderEntries)
          DiscourseNotification.fromJson(entry),
      ]),
      bookmarks: List<Bookmark>.unmodifiable([
        for (final entry in jsonObjects(body['bookmarks']).take(bookmarkBudget))
          Bookmark.fromJson(entry),
      ]),
    );
  }

  /// The complete list, one core page at a time. Unlike the menu's route it
  /// has no reminder envelope: a bookmark whose reminder is due is simply one
  /// of the rows, where core's ordering puts it near the top.
  Future<BookmarkListPage> bookmarkListPage({
    required String siteUrl,
    required String apiKey,
    required String username,
    int page = 0,
    String? clientId,
  }) async {
    if (page < 0) {
      throw RangeError.value(page, 'page', 'Must not be negative.');
    }
    final url = Uri.parse(
      '$siteUrl/u/${Uri.encodeComponent(username)}/bookmarks.json',
    ).replace(queryParameters: {'page': '$page'});
    final body = await _transport.getObject(
      url,
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    return BookmarkListPage.fromJson(body);
  }

  Future<UserActivityPage> userActivity({
    required String siteUrl,
    required String apiKey,
    required String username,
    int offset = 0,
    int limit = 30,
    String? clientId,
  }) async {
    if (offset < 0) {
      throw RangeError.value(offset, 'offset', 'Must not be negative.');
    }
    if (limit < 1 || limit > maximumUserActivityPageSize) {
      throw RangeError.range(limit, 1, maximumUserActivityPageSize, 'limit');
    }
    final url = Uri.parse('$siteUrl/user_actions.json').replace(
      queryParameters: {
        'offset': '$offset',
        'username': username,
        'filter':
            '${UserActivityItem.topicActionType},'
            '${UserActivityItem.replyActionType},'
            '${UserActivityItem.likeActionType}',
        'limit': '$limit',
      },
    );
    final body = await _transport.getObject(
      url,
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    return UserActivityPage.fromJson(body, siteUrl, limit: limit);
  }

  Future<int> createBookmark({
    required String siteUrl,
    required String apiKey,
    required BookmarkTargetType targetType,
    required int targetId,
    String? name,
    DateTime? reminderAt,
    BookmarkAutoDeletePreference? autoDeletePreference,
    String? clientId,
  }) async {
    _requirePositiveId(targetId, 'targetId');
    _validateBookmarkDraft(name: name, reminderAt: reminderAt);
    final body = await _transport.write(
      Uri.parse('$siteUrl/bookmarks.json'),
      siteUrl: siteUrl,
      method: 'POST',
      apiKey: apiKey,
      clientId: clientId,
      body: {
        'bookmarkable_id': targetId,
        'bookmarkable_type': targetType.wireName,
        'name': name,
        'reminder_at': reminderAt?.toUtc().toIso8601String(),
        'auto_delete_preference': autoDeletePreference?.wireValue,
      },
    );
    final id = jsonIntOrNull(body['id']);
    if (id == null || id <= 0) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return id;
  }

  Future<void> updateBookmark({
    required String siteUrl,
    required String apiKey,
    required int bookmarkId,
    String? name,
    DateTime? reminderAt,
    DateTime? originalReminderAt,
    required BookmarkAutoDeletePreference autoDeletePreference,
    String? clientId,
  }) async {
    _requirePositiveId(bookmarkId, 'bookmarkId');
    _validateBookmarkDraft(
      name: name,
      reminderAt: reminderAt,
      originalReminderAt: originalReminderAt,
    );
    await _transport.write(
      Uri.parse('$siteUrl/bookmarks/$bookmarkId.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {
        'name': name,
        'reminder_at': reminderAt?.toUtc().toIso8601String(),
        'auto_delete_preference': autoDeletePreference.wireValue,
      },
    );
  }

  Future<void> clearPinnedBookmarkReminder({
    required String siteUrl,
    required String apiKey,
    required int bookmarkId,
    String? clientId,
  }) async {
    _requirePositiveId(bookmarkId, 'bookmarkId');
    final body = await _transport.write(
      Uri.parse('$siteUrl/bookmarks/bulk.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {
        'bookmark_ids': [bookmarkId],
        'operation': {'type': 'clear_reminder'},
      },
    );
    final changed = body['bookmark_ids'];
    if (changed is! List || !changed.contains(bookmarkId)) {
      throw const WriteException(WriteFailure.unreachable);
    }
  }

  Future<bool?> deleteBookmark({
    required String siteUrl,
    required String apiKey,
    required int bookmarkId,
    required BookmarkTargetType targetType,
    String? clientId,
  }) async {
    _requirePositiveId(bookmarkId, 'bookmarkId');
    final body = await _transport.write(
      Uri.parse('$siteUrl/bookmarks/$bookmarkId.json'),
      siteUrl: siteUrl,
      method: 'DELETE',
      apiKey: apiKey,
      clientId: clientId,
      body: const {},
    );
    final topicBookmarked = body['topic_bookmarked'];
    if (targetType.updatesTopicBookmarkState && topicBookmarked is! bool) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return topicBookmarked is bool ? topicBookmarked : null;
  }

  Future<void> deleteTopicBookmarks({
    required String siteUrl,
    required String apiKey,
    required int topicId,
    String? clientId,
  }) async {
    _requirePositiveId(topicId, 'topicId');
    await _transport.write(
      Uri.parse('$siteUrl/t/$topicId/remove_bookmarks'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: const {},
    );
  }

  Future<void> markNotificationRead({
    required String siteUrl,
    required String apiKey,
    required int id,
    String? clientId,
  }) async {
    _requirePositiveId(id, 'id');
    await _transport.write(
      Uri.parse('$siteUrl/notifications/mark-read.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {'id': id},
    );
  }

  Future<void> markNotificationsRead({
    required String siteUrl,
    required String apiKey,
    required List<NotificationTypeName> types,
    String? clientId,
  }) async {
    if (types.isEmpty) {
      throw ArgumentError.value(types, 'types', 'Must not be empty');
    }
    await _transport.write(
      Uri.parse('$siteUrl/notifications/mark-read.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {'dismiss_types': types.map((type) => type.value).join(',')},
    );
  }

  Future<UserCard> userCard({
    required String siteUrl,
    required String username,
    String? apiKey,
    String? clientId,
  }) async {
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/u/${Uri.encodeComponent(username)}/card.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    final user = _requireUser(body['user'], siteUrl);
    return _models.userCard(user, siteUrl, payload: body);
  }

  Future<UserProfile> userProfile({
    required String siteUrl,
    required String username,
    String? apiKey,
    String? clientId,
  }) async {
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/u/${Uri.encodeComponent(username)}.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    final user = _requireUser(body['user'], siteUrl);
    return UserProfile.fromJson(
      user,
      siteUrl,
      extensions: _models.extensions,
      payload: body,
    );
  }

  Future<void> setUserStatus({
    required String siteUrl,
    required String apiKey,
    required String description,
    required String emoji,
    DateTime? endsAt,
    String? clientId,
  }) async {
    final normalizedDescription = description.trim();
    final normalizedEmoji = emoji
        .trim()
        .replaceFirst(RegExp(r'^:'), '')
        .replaceFirst(RegExp(r':$'), '');
    if (normalizedDescription.isEmpty ||
        normalizedDescription.runes.length > 100) {
      throw ArgumentError.value(
        description,
        'description',
        'must contain between 1 and 100 characters',
      );
    }
    if (normalizedEmoji.isEmpty || normalizedEmoji.length > 100) {
      throw ArgumentError.value(emoji, 'emoji', 'must name one emoji');
    }
    await _transport.write(
      Uri.parse('$siteUrl/user-status.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {
        'description': normalizedDescription,
        'emoji': normalizedEmoji,
        if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
      },
    );
  }

  Future<void> clearUserStatus({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse('$siteUrl/user-status.json'),
      siteUrl: siteUrl,
      method: 'DELETE',
      apiKey: apiKey,
      clientId: clientId,
      body: const {},
    );
  }

  Future<DateTime> enterDoNotDisturb({
    required String siteUrl,
    required String apiKey,
    required DoNotDisturbDuration duration,
    String? clientId,
  }) async {
    final body = await _transport.write(
      Uri.parse('$siteUrl/do-not-disturb.json'),
      siteUrl: siteUrl,
      method: 'POST',
      apiKey: apiKey,
      clientId: clientId,
      body: {'duration': duration.wireValue},
    );
    final endsAt = jsonDate(body['ends_at']);
    if (endsAt == null) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return endsAt.toUtc();
  }

  Future<void> leaveDoNotDisturb({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse('$siteUrl/do-not-disturb.json'),
      siteUrl: siteUrl,
      method: 'DELETE',
      apiKey: apiKey,
      clientId: clientId,
      body: const {},
    );
  }

  Future<void> updateHidePresence({
    required String siteUrl,
    required String apiKey,
    required String username,
    required bool hidePresence,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse('$siteUrl/u/${Uri.encodeComponent(username)}.json'),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {'hide_presence': hidePresence},
    );
  }

  Future<void> pickAvatar({
    required String siteUrl,
    required String apiKey,
    required String username,
    required int? uploadId,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username.toLowerCase())}'
        '/preferences/avatar/pick',
      ),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      // Core treats a missing type as "system" and ignores an upload with it.
      body: uploadId == null
          ? const {'type': 'system'}
          : {'upload_id': uploadId, 'type': 'custom'},
    );
  }

  Future<void> revokeAuthToken({
    required String siteUrl,
    required String apiKey,
    required String username,
    required int tokenId,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username.toLowerCase())}'
        '/preferences/revoke-auth-token',
      ),
      siteUrl: siteUrl,
      method: 'POST',
      apiKey: apiKey,
      clientId: clientId,
      // Core signs every session out when no id is sent. The id is required
      // here so that can never be asked for by leaving a value out.
      body: {'token_id': tokenId},
    );
  }

  Future<void> requestEmailChange({
    required String siteUrl,
    required String apiKey,
    required String username,
    required String email,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username.toLowerCase())}'
        '/preferences/email',
      ),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      body: {'email': email},
    );
  }

  Future<void> setUserNotificationLevel({
    required String siteUrl,
    required String apiKey,
    required String username,
    required DateTime? ignoredUntil,
    String? clientId,
  }) async {
    await _transport.write(
      Uri.parse(
        '$siteUrl/u/${Uri.encodeComponent(username.toLowerCase())}'
        '/notification_level.json',
      ),
      siteUrl: siteUrl,
      method: 'PUT',
      apiKey: apiKey,
      clientId: clientId,
      // Core parses `expiring_at` as a date and has no ignore without one.
      body: ignoredUntil == null
          ? const {'notification_level': 'normal'}
          : {
              'notification_level': 'ignore',
              'expiring_at': ignoredUntil.toUtc().toIso8601String(),
            },
    );
  }

  Future<UserDraftPage> userDrafts({
    required String siteUrl,
    required String apiKey,
    int offset = 0,
    int limit = 30,
    String? clientId,
  }) async {
    if (offset < 0) {
      throw RangeError.value(offset, 'offset', 'Must not be negative.');
    }
    if (limit < 1 || limit > maximumUserDraftPageSize) {
      throw RangeError.range(limit, 1, maximumUserDraftPageSize, 'limit');
    }
    final url = Uri.parse(
      '$siteUrl/drafts.json',
    ).replace(queryParameters: {'offset': '$offset', 'limit': '$limit'});
    final response = await _transport.get(
      url,
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    try {
      return await decodeAndProjectJsonHttpResponse(
        response,
        project: _userDraftPageProjection(
          limit: limit,
          invalidRootMessage: appL10n.expectedAJSONObject,
        ),
        backgroundThreshold: 0,
      );
    } catch (error, stackTrace) {
      throw SiteLookupException(
        SiteLookupFailure.unreachable,
        siteUrl,
        cause: error,
        causeStackTrace: stackTrace,
      );
    }
  }

  Future<void> deleteUserDraft({
    required String siteUrl,
    required String apiKey,
    required String draftKey,
    required int sequence,
    String? clientId,
  }) async {
    final encoded = Uri.encodeComponent(draftKey);
    await _transport.write(
      Uri.parse('$siteUrl/drafts/$encoded.json?sequence=$sequence'),
      siteUrl: siteUrl,
      method: 'DELETE',
      apiKey: apiKey,
      clientId: clientId,
      body: const {},
    );
  }

  Future<UserSummary> userSummary({
    required String siteUrl,
    required String apiKey,
    required String username,
    String? clientId,
  }) async {
    final encoded = Uri.encodeComponent(username);
    final body = await _transport.getObject(
      Uri.parse('$siteUrl/u/$encoded/summary.json'),
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );
    return UserSummary.fromJson(body, siteUrl);
  }

  Future<void> revokeApiKey({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async {
    // Discourse only answers a refused key in JSON when the request asks for
    // it; otherwise the refusal is a plain-text 403 like any proxy's.
    final response = await _transport.sendAuthenticated(
      http.Request('POST', Uri.parse('$siteUrl/user-api-key/revoke'))
        ..headers['Accept'] = 'application/json',
      siteUrl: siteUrl,
      apiKey: apiKey,
      clientId: clientId,
    );

    // A key Discourse no longer accepts (revoked, expired, unknown, or owned by
    // a suspended or deactivated user) is refused with `invalid_access` before
    // the action runs. Nothing sent with that key can revoke it any more, and
    // failing here would leave the forum impossible to remove.
    if (response.statusCode == 403 &&
        DiscourseTransport.decodeObjectOrEmpty(response.body)['error_type'] ==
            'invalid_access') {
      return;
    }

    // Every other non-2xx response is a failed revocation, including a missing
    // route, a redirect, or a 403 from something other than Discourse.
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SiteLookupException(
        SiteLookupFailure.unreachable,
        siteUrl,
        statusCode: response.statusCode,
      );
    }
  }

  void _validateUserPreferenceValues(Map<String, Object?> values) {
    final unsupported = values.keys.where(
      (key) =>
          !UserPreferences.coreFields.contains(key) &&
          !_models.extensions.userPreferenceFields.contains(key),
    );
    if (unsupported.isNotEmpty) {
      throw ArgumentError.value(
        unsupported.first,
        'values',
        'Unsupported user preference field',
      );
    }
  }

  void _validateBookmarkDraft({
    required String? name,
    required DateTime? reminderAt,
    DateTime? originalReminderAt,
  }) {
    // Core validates Ruby string length, which counts Unicode scalar values.
    if (name != null && name.runes.length > 100) {
      throw WriteException(
        WriteFailure.validation,
        errors: [appL10n.bookmarkNotesMustBe100CharactersOrFewer],
      );
    }
    if (reminderAt == null ||
        (originalReminderAt != null &&
            reminderAt.isAtSameMomentAs(originalReminderAt))) {
      return;
    }
    final now = _clock().toUtc();
    final reminder = reminderAt.toUtc();
    if (!reminder.isAfter(now)) {
      throw WriteException(
        WriteFailure.validation,
        errors: [appL10n.bookmarkRemindersMustBeInTheFuture],
      );
    }
    final maximum = BookmarkReminderCalculator.maximumReminderAt(now: now);
    if (reminder.isAfter(maximum)) {
      throw WriteException(
        WriteFailure.validation,
        errors: [appL10n.bookmarkRemindersCannotBeMoreThan10YearsAway],
      );
    }
  }

  static Map<String, dynamic> _requireUser(Object? value, String siteUrl) {
    if (value is Map<String, dynamic>) return value;
    throw SiteLookupException(SiteLookupFailure.notDiscourse, siteUrl);
  }

  static void _requirePositiveId(int value, String name) {
    if (value <= 0) throw RangeError.value(value, name, 'Must be positive.');
  }
}

TopicTrackingState Function(Object?) _topicTrackingStateProjection(
  String invalidRootMessage,
) => (decoded) {
  if (decoded is! List<dynamic>) {
    throw FormatException(invalidRootMessage);
  }
  return TopicTrackingState.fromJson(decoded);
};

UserDraftPage Function(Object?) _userDraftPageProjection({
  required int limit,
  required String invalidRootMessage,
}) => (decoded) {
  if (decoded is! Map<String, dynamic>) {
    throw FormatException(invalidRootMessage);
  }
  final rawRows = jsonArray(
    decoded['drafts'],
  ).take(limit).toList(growable: false);
  return UserDraftPage(
    rawItemCount: rawRows.length,
    drafts: List.unmodifiable(
      jsonObjects(
        rawRows,
      ).map(UserDraft.fromJson).where((draft) => draft.key.isNotEmpty),
    ),
  );
};
