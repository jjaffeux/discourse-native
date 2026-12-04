import 'package:flutter/foundation.dart';

import 'bookmark.dart';
import 'json.dart';
import 'notification_type_counts.dart';
import 'plugin_data.dart';
import 'sidebar_tag.dart';
import 'user_status.dart';

@immutable
class DiscourseUser {
  const DiscourseUser({
    required this.username,
    this.id,
    this.name,
    this.avatarUrl,
    this.avatarTemplate,
    this.status,
    this.draftCount = 0,
    this.canCreateTopic = false,
    this.canCreateGroup = false,
    this.canChangePostOwner = false,
    this.admin = false,
    this.staff = false,
    this.trustLevel = 0,
    this.whisperer = false,
    this.canSendPrivateMessages = false,
    this.canInviteToForum = false,
    this.canReview = false,
    this.canUseDsaAccountEmail = false,
    this.groups = const [],
    this.messageGroupNames = const [],
    this.sidebarCategoryIds = const [],
    this.sidebarTags = const [],
    this.displaySidebarTags = false,
    this.unifiedNewEnabled = false,
    this.sidebarShowCountOfNewItems = false,
    this.likesNotificationsDisabled = false,
    this.trackedCategoryIds,
    this.watchedCategoryIds,
    this.watchedFirstPostCategoryIds,
    this.mutedCategoryIds,
    this.indirectlyMutedCategoryIds,
    this.mutedTagIds,
    this.doNotDisturbUntil,
    this.doNotDisturbChannelPosition,
    this.groupedUnreadNotifications = NotificationTypeCounts.unavailable,
    this.timezone,
    this.hidePresence,
    this.bookmarkAutoDeletePreference =
        BookmarkAutoDeletePreference.clearReminder,
    this.plugins = PluginData.none,
  });

  factory DiscourseUser.fromJson(
    Map<String, dynamic> json, {
    PluginDataDecoder extensions = const EmptyPluginDataDecoder(),
  }) => DiscourseUser(
    username: json['username'] as String,
    // Null in older snapshots forces the shell to refresh live counters.
    id: jsonIntOrNull(json['id']),
    name: json['name'] as String?,
    avatarUrl: json['avatarUrl'] as String?,
    avatarTemplate: json['avatarTemplate'] as String?,
    status: _storedStatus(json['status']),
    draftCount: jsonInt(json['draftCount']),
    canCreateTopic: json['canCreateTopic'] == true,
    canCreateGroup: json['canCreateGroup'] == true,
    canChangePostOwner: json['canChangePostOwner'] == true,
    admin: json['admin'] == true,
    staff: json['staff'] == true,
    trustLevel: jsonInt(json['trustLevel']),
    whisperer: json['whisperer'] == true,
    canSendPrivateMessages: json['canSendPrivateMessages'] == true,
    canInviteToForum: json['canInviteToForum'] == true,
    canReview: json['canReview'] == true,
    canUseDsaAccountEmail: json['canUseDsaAccountEmail'] == true,
    groups: List.unmodifiable(
      jsonArray(json['groups']).map(jsonText).whereType<String>(),
    ),
    messageGroupNames: List.unmodifiable(
      jsonArray(json['messageGroupNames']).map(jsonText).whereType<String>(),
    ),
    sidebarCategoryIds: List.unmodifiable([
      for (final value in jsonArray(json['sidebarCategoryIds']))
        ?jsonIntOrNull(value),
    ]),
    sidebarTags: List.unmodifiable([
      for (final value in jsonArray(json['sidebarTags']))
        ?SidebarTag.fromJson(value),
    ]),
    displaySidebarTags: json['displaySidebarTags'] == true,
    unifiedNewEnabled: json['unifiedNewEnabled'] == true,
    sidebarShowCountOfNewItems: json['sidebarShowCountOfNewItems'] == true,
    likesNotificationsDisabled: json['likesNotificationsDisabled'] == true,
    trackedCategoryIds: _storedCategoryIds(json, 'trackedCategoryIds'),
    watchedCategoryIds: _storedCategoryIds(json, 'watchedCategoryIds'),
    watchedFirstPostCategoryIds: _storedCategoryIds(
      json,
      'watchedFirstPostCategoryIds',
    ),
    mutedCategoryIds: _storedCategoryIds(json, 'mutedCategoryIds'),
    indirectlyMutedCategoryIds: _storedCategoryIds(
      json,
      'indirectlyMutedCategoryIds',
    ),
    mutedTagIds: _storedCategoryIds(json, 'mutedTagIds'),
    doNotDisturbUntil: jsonDate(json['doNotDisturbUntil']),
    doNotDisturbChannelPosition: jsonIntOrNull(
      json['doNotDisturbChannelPosition'],
    ),
    groupedUnreadNotifications: NotificationTypeCounts.fromWire(
      json['groupedUnreadNotifications'],
    ),
    timezone: json['timezone'] as String?,
    // Null distinguishes an old snapshot from a server-confirmed false.
    hidePresence: json['hidePresence'] as bool?,
    bookmarkAutoDeletePreference: BookmarkAutoDeletePreference.read(
      json['bookmarkAutoDeletePreference'],
    ),
    plugins: extensions.readStoredCurrentUser(json),
  );

  final String username;

  final int? id;

  final String? name;
  final String? avatarUrl;

  /// What [avatarUrl] was resolved from, with its `{size}` placeholder, so a
  /// picture this account replaces can be recognized at any size. Null in
  /// older snapshots.
  final String? avatarTemplate;
  final UserStatus? status;
  final int draftCount;

  final bool canCreateTopic;

  final bool canCreateGroup;

  final bool canChangePostOwner;

  final bool admin;

  final bool staff;

  final int trustLevel;

  /// Mirrors the eligibility check for the posts endpoint’s no-bump flag.
  bool get canSkipBump => staff || trustLevel >= 4;

  final bool whisperer;

  final bool canSendPrivateMessages;

  final bool canInviteToForum;

  final bool canReview;

  /// Staff always review; `can_review` also admits category moderators, and
  /// is absent from accounts stored before it was read.
  bool get reviews => staff || canReview;

  final bool canUseDsaAccountEmail;

  final List<String> groups;

  final List<String> messageGroupNames;

  final List<int> sidebarCategoryIds;

  final List<SidebarTag> sidebarTags;
  final bool displaySidebarTags;

  final bool unifiedNewEnabled;

  final bool sidebarShowCountOfNewItems;

  final bool likesNotificationsDisabled;

  final List<int>? trackedCategoryIds;
  final List<int>? watchedCategoryIds;
  final List<int>? watchedFirstPostCategoryIds;
  final List<int>? mutedCategoryIds;

  /// Resolved by the server so explicit child preferences override ancestors.
  final List<int>? indirectlyMutedCategoryIds;
  final List<int>? mutedTagIds;

  Set<int>? get followedCategoryIds {
    if (trackedCategoryIds == null ||
        watchedCategoryIds == null ||
        watchedFirstPostCategoryIds == null) {
      return null;
    }
    return {
      ...trackedCategoryIds!,
      ...watchedCategoryIds!,
      ...watchedFirstPostCategoryIds!,
    };
  }

  final DateTime? doNotDisturbUntil;

  final int? doNotDisturbChannelPosition;

  final NotificationTypeCounts groupedUnreadNotifications;

  final String? timezone;

  final bool? hidePresence;

  final BookmarkAutoDeletePreference bookmarkAutoDeletePreference;

  final PluginData plugins;

  Map<String, dynamic> toJson({
    PluginDataDecoder extensions = const EmptyPluginDataDecoder(),
  }) {
    final pluginJson = extensions.writeStoredCurrentUser(plugins);
    return {
      'username': username,
      'id': id,
      'name': name,
      'avatarUrl': avatarUrl,
      'avatarTemplate': avatarTemplate,
      'status': status?.toJson(),
      'draftCount': draftCount,
      'canCreateTopic': canCreateTopic,
      'canCreateGroup': canCreateGroup,
      'canChangePostOwner': canChangePostOwner,
      'admin': admin,
      'staff': staff,
      'trustLevel': trustLevel,
      'whisperer': whisperer,
      'canSendPrivateMessages': canSendPrivateMessages,
      'canInviteToForum': canInviteToForum,
      'canReview': canReview,
      'canUseDsaAccountEmail': canUseDsaAccountEmail,
      'groups': groups,
      'messageGroupNames': messageGroupNames,
      'sidebarCategoryIds': sidebarCategoryIds,
      'sidebarTags': [for (final tag in sidebarTags) tag.toJson()],
      'displaySidebarTags': displaySidebarTags,
      'unifiedNewEnabled': unifiedNewEnabled,
      'sidebarShowCountOfNewItems': sidebarShowCountOfNewItems,
      'likesNotificationsDisabled': likesNotificationsDisabled,
      if (trackedCategoryIds != null) 'trackedCategoryIds': trackedCategoryIds,
      if (watchedCategoryIds != null) 'watchedCategoryIds': watchedCategoryIds,
      if (watchedFirstPostCategoryIds != null)
        'watchedFirstPostCategoryIds': watchedFirstPostCategoryIds,
      if (mutedCategoryIds != null) 'mutedCategoryIds': mutedCategoryIds,
      if (indirectlyMutedCategoryIds != null)
        'indirectlyMutedCategoryIds': indirectlyMutedCategoryIds,
      if (mutedTagIds != null) 'mutedTagIds': mutedTagIds,
      'doNotDisturbUntil': doNotDisturbUntil?.toIso8601String(),
      'doNotDisturbChannelPosition': doNotDisturbChannelPosition,
      'groupedUnreadNotifications': ?groupedUnreadNotifications.toJson(),
      'timezone': timezone,
      if (hidePresence != null) 'hidePresence': hidePresence,
      'bookmarkAutoDeletePreference': bookmarkAutoDeletePreference.wireValue,
      if (pluginJson.isNotEmpty) 'plugins': pluginJson,
    };
  }

  /// Replaces only category preferences, keeping live account state intact.
  DiscourseUser withCategoryNotificationPreferences({
    required List<int>? trackedCategoryIds,
    required List<int>? watchedCategoryIds,
    required List<int>? watchedFirstPostCategoryIds,
    required List<int>? mutedCategoryIds,
    required List<int>? indirectlyMutedCategoryIds,
  }) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withDraftCount(int draftCount) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withStatus(UserStatus? status) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withDoNotDisturbUntil(DateTime? until) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: until,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withGroupedUnreadNotifications(NotificationTypeCounts counts) =>
      DiscourseUser(
        username: username,
        id: id,
        name: name,
        avatarUrl: avatarUrl,
        avatarTemplate: avatarTemplate,
        status: status,
        draftCount: draftCount,
        canCreateTopic: canCreateTopic,
        canCreateGroup: canCreateGroup,
        canChangePostOwner: canChangePostOwner,
        admin: admin,
        staff: staff,
        trustLevel: trustLevel,
        whisperer: whisperer,
        canSendPrivateMessages: canSendPrivateMessages,
        canInviteToForum: canInviteToForum,
        canReview: canReview,
        canUseDsaAccountEmail: canUseDsaAccountEmail,
        groups: groups,
        messageGroupNames: messageGroupNames,
        sidebarCategoryIds: sidebarCategoryIds,
        sidebarTags: sidebarTags,
        displaySidebarTags: displaySidebarTags,
        unifiedNewEnabled: unifiedNewEnabled,
        sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
        likesNotificationsDisabled: likesNotificationsDisabled,
        trackedCategoryIds: trackedCategoryIds,
        watchedCategoryIds: watchedCategoryIds,
        watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
        mutedCategoryIds: mutedCategoryIds,
        indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
        mutedTagIds: mutedTagIds,
        doNotDisturbUntil: doNotDisturbUntil,
        doNotDisturbChannelPosition: doNotDisturbChannelPosition,
        groupedUnreadNotifications: counts,
        timezone: timezone,
        hidePresence: hidePresence,
        bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
        plugins: plugins,
      );

  DiscourseUser withMutedTagIds(List<int>? mutedTagIds) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withPreferences({
    List<int>? sidebarCategoryIds,
    List<SidebarTag>? sidebarTags,
    String? timezone,
    bool? likesNotificationsDisabled,
    BookmarkAutoDeletePreference? bookmarkAutoDeletePreference,
  }) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds ?? this.sidebarCategoryIds,
    sidebarTags: sidebarTags ?? this.sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled:
        likesNotificationsDisabled ?? this.likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone ?? this.timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference:
        bookmarkAutoDeletePreference ?? this.bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withHidePresence(bool? hidePresence) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: plugins,
  );

  DiscourseUser withPlugins(PluginData value) => DiscourseUser(
    username: username,
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    avatarTemplate: avatarTemplate,
    status: status,
    draftCount: draftCount,
    canCreateTopic: canCreateTopic,
    canCreateGroup: canCreateGroup,
    canChangePostOwner: canChangePostOwner,
    admin: admin,
    staff: staff,
    trustLevel: trustLevel,
    whisperer: whisperer,
    canSendPrivateMessages: canSendPrivateMessages,
    canInviteToForum: canInviteToForum,
    canReview: canReview,
    canUseDsaAccountEmail: canUseDsaAccountEmail,
    groups: groups,
    messageGroupNames: messageGroupNames,
    sidebarCategoryIds: sidebarCategoryIds,
    sidebarTags: sidebarTags,
    displaySidebarTags: displaySidebarTags,
    unifiedNewEnabled: unifiedNewEnabled,
    sidebarShowCountOfNewItems: sidebarShowCountOfNewItems,
    likesNotificationsDisabled: likesNotificationsDisabled,
    trackedCategoryIds: trackedCategoryIds,
    watchedCategoryIds: watchedCategoryIds,
    watchedFirstPostCategoryIds: watchedFirstPostCategoryIds,
    mutedCategoryIds: mutedCategoryIds,
    indirectlyMutedCategoryIds: indirectlyMutedCategoryIds,
    mutedTagIds: mutedTagIds,
    doNotDisturbUntil: doNotDisturbUntil,
    doNotDisturbChannelPosition: doNotDisturbChannelPosition,
    groupedUnreadNotifications: groupedUnreadNotifications,
    timezone: timezone,
    hidePresence: hidePresence,
    bookmarkAutoDeletePreference: bookmarkAutoDeletePreference,
    plugins: value,
  );

  @override
  bool operator ==(Object other) =>
      other is DiscourseUser &&
      other.username == username &&
      other.id == id &&
      other.name == name &&
      other.avatarUrl == avatarUrl &&
      other.avatarTemplate == avatarTemplate &&
      other.status == status &&
      other.draftCount == draftCount &&
      other.canCreateTopic == canCreateTopic &&
      other.canCreateGroup == canCreateGroup &&
      other.canChangePostOwner == canChangePostOwner &&
      other.admin == admin &&
      other.staff == staff &&
      other.whisperer == whisperer &&
      other.canSendPrivateMessages == canSendPrivateMessages &&
      other.canInviteToForum == canInviteToForum &&
      other.canReview == canReview &&
      other.canUseDsaAccountEmail == canUseDsaAccountEmail &&
      listEquals(other.groups, groups) &&
      listEquals(other.messageGroupNames, messageGroupNames) &&
      listEquals(other.sidebarCategoryIds, sidebarCategoryIds) &&
      listEquals(other.sidebarTags, sidebarTags) &&
      other.displaySidebarTags == displaySidebarTags &&
      other.unifiedNewEnabled == unifiedNewEnabled &&
      other.sidebarShowCountOfNewItems == sidebarShowCountOfNewItems &&
      other.likesNotificationsDisabled == likesNotificationsDisabled &&
      listEquals(other.trackedCategoryIds, trackedCategoryIds) &&
      listEquals(other.watchedCategoryIds, watchedCategoryIds) &&
      listEquals(
        other.watchedFirstPostCategoryIds,
        watchedFirstPostCategoryIds,
      ) &&
      listEquals(other.mutedCategoryIds, mutedCategoryIds) &&
      listEquals(
        other.indirectlyMutedCategoryIds,
        indirectlyMutedCategoryIds,
      ) &&
      listEquals(other.mutedTagIds, mutedTagIds) &&
      other.doNotDisturbUntil == doNotDisturbUntil &&
      other.doNotDisturbChannelPosition == doNotDisturbChannelPosition &&
      other.groupedUnreadNotifications == groupedUnreadNotifications &&
      other.timezone == timezone &&
      other.hidePresence == hidePresence &&
      other.bookmarkAutoDeletePreference == bookmarkAutoDeletePreference &&
      other.plugins == plugins;

  @override
  int get hashCode => Object.hashAll([
    username,
    id,
    name,
    avatarUrl,
    avatarTemplate,
    status,
    draftCount,
    canCreateTopic,
    canCreateGroup,
    canChangePostOwner,
    admin,
    staff,
    whisperer,
    canSendPrivateMessages,
    canInviteToForum,
    canReview,
    canUseDsaAccountEmail,
    Object.hashAll(groups),
    Object.hashAll(messageGroupNames),
    Object.hashAll(sidebarCategoryIds),
    Object.hashAll(sidebarTags),
    displaySidebarTags,
    unifiedNewEnabled,
    sidebarShowCountOfNewItems,
    likesNotificationsDisabled,
    Object.hashAll(trackedCategoryIds ?? const <int>[]),
    Object.hashAll(watchedCategoryIds ?? const <int>[]),
    Object.hashAll(watchedFirstPostCategoryIds ?? const <int>[]),
    Object.hashAll(mutedCategoryIds ?? const <int>[]),
    Object.hashAll(indirectlyMutedCategoryIds ?? const <int>[]),
    Object.hashAll(mutedTagIds ?? const <int>[]),
    doNotDisturbUntil,
    doNotDisturbChannelPosition,
    groupedUnreadNotifications,
    timezone,
    hidePresence,
    bookmarkAutoDeletePreference,
    plugins,
  ]);
}

extension CurrentUserSnapshotReconciliation on DiscourseUser {
  /// A stored snapshot without an ID can only match an incoming user by name.
  bool isSameAccountAs(DiscourseUser incoming) => id != null
      ? incoming.id != null && id == incoming.id
      : username.toLowerCase() == incoming.username.toLowerCase();

  DiscourseUser preservingUnknownPluginsFrom(DiscourseUser? held) =>
      held == null || !held.isSameAccountAs(this)
      ? this
      : withPlugins(plugins.preservingUnknownFrom(held.plugins));
}

List<int>? _storedCategoryIds(Map<String, dynamic> json, String key) {
  if (!json.containsKey(key)) return null;
  return List.unmodifiable([
    for (final value in jsonArray(json[key])) ?jsonIntOrNull(value),
  ]);
}

UserStatus? _storedStatus(Object? value) {
  if (value is! Map) return null;
  try {
    final json = Map<String, dynamic>.from(value);
    return UserStatus.fromJson({
      'description': json['description'],
      'emoji': json['emoji'],
      'ends_at': json['endsAt'],
      'message_bus_last_id': json['messageBusLastId'],
    });
  } catch (_) {
    return null;
  }
}
