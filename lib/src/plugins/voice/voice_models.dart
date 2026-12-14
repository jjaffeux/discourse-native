import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';

enum VoiceRoomType {
  open,
  stage;

  static VoiceRoomType parse(Object? value) => switch (value) {
    'stage' => VoiceRoomType.stage,
    _ => VoiceRoomType.open,
  };

  String get wireName => this == VoiceRoomType.stage ? 'stage' : 'open';
}

enum VoiceRole {
  participant,
  speaker,
  moderator;

  static VoiceRole parse(Object? value) => switch (value) {
    'speaker' => VoiceRole.speaker,
    'moderator' => VoiceRole.moderator,
    _ => VoiceRole.participant,
  };

  String get wireName => name;
}

enum VoiceQualityProfile {
  standard,
  high,
  maximum;

  static VoiceQualityProfile parse(Object? value) => switch (value) {
    'standard' => VoiceQualityProfile.standard,
    'high' => VoiceQualityProfile.high,
    'maximum' => VoiceQualityProfile.maximum,
    _ => VoiceQualityProfile.maximum,
  };

  String get wireName => name;
}

enum VoiceTransport {
  mesh,
  livekit;

  static VoiceTransport? parse(Object? value) => switch (value) {
    'mesh' => VoiceTransport.mesh,
    'livekit' => VoiceTransport.livekit,
    _ => null,
  };
}

enum VoiceIdleState {
  active,
  idle,
  afk;

  String get wireName => name;
}

@immutable
class VoiceParticipant {
  const VoiceParticipant({
    required this.id,
    required this.username,
    required this.role,
    this.name,
    this.avatarTemplate,
    this.muted = false,
    this.deafened = false,
    this.videoOn = false,
    this.screenSharing = false,
    this.recordingLocally = false,
    this.watchingVideo = false,
    this.idleState = VoiceIdleState.active,
    this.handRaisedAt,
    this.externalAgent = false,
    this.livekitIdentity,
    this.canPublishVideo,
    this.canScreenShare,
  });

  factory VoiceParticipant.fromJson(Map<String, dynamic> json) {
    final idle = jsonText(json['idle_state']);
    final canPublishVideo = json['can_publish_video'];
    final canScreenShare = json['can_screen_share'];
    return VoiceParticipant(
      id: jsonInt(json['id']),
      username: jsonText(json['username']) ?? '',
      name: jsonText(json['name']),
      avatarTemplate: jsonText(json['avatar_template']),
      role: VoiceRole.parse(json['role']),
      externalAgent: json['external_agent'] == true,
      livekitIdentity: jsonText(json['livekit_identity']),
      canPublishVideo: canPublishVideo is bool ? canPublishVideo : null,
      canScreenShare: canScreenShare is bool ? canScreenShare : null,
      muted: json['is_muted'] == true,
      deafened: json['is_deafened'] == true,
      videoOn: json['is_video_on'] == true,
      screenSharing: json['is_screen_sharing'] == true,
      recordingLocally: json['is_recording_locally'] == true,
      watchingVideo: json['watching_video'] == true,
      idleState: switch (idle) {
        'idle' => VoiceIdleState.idle,
        'afk' => VoiceIdleState.afk,
        _ => VoiceIdleState.active,
      },
      handRaisedAt: _voiceDate(json['hand_raised_at']),
    );
  }

  final int id;
  final String username;
  final String? name;
  final String? avatarTemplate;
  final VoiceRole role;
  final bool muted;
  final bool deafened;
  final bool videoOn;
  final bool screenSharing;
  final bool recordingLocally;
  final bool watchingVideo;
  final VoiceIdleState idleState;
  final DateTime? handRaisedAt;
  final bool externalAgent;
  final String? livekitIdentity;
  final bool? canPublishVideo;
  final bool? canScreenShare;

  bool get isAgent => externalAgent || id < 0;

  String avatarUrl(String siteUrl, {int size = 96}) =>
      resolveAvatarUrl(avatarTemplate, siteUrl, size: size) ?? '';
}

@immutable
class VoiceMembership {
  const VoiceMembership({
    required this.id,
    required this.roomId,
    required this.userId,
    required this.role,
    this.user,
  });

  factory VoiceMembership.fromJson(Map<String, dynamic> json) {
    final user = jsonObject(json['user']);
    return VoiceMembership(
      id: jsonInt(json['id']),
      roomId: jsonInt(json['room_id']),
      userId: jsonInt(json['user_id']),
      role: VoiceRole.parse(json['role_name'] ?? json['role']),
      user: user.isEmpty ? null : VoiceParticipant.fromJson(user),
    );
  }

  final int id;
  final int roomId;
  final int userId;
  final VoiceRole role;
  final VoiceParticipant? user;
}

/// How long a direct call rings before giving up. Mirrors the server's
/// `Voice::RoomInviter::RING_SECONDS`; ring payloads carry their own
/// `ring_seconds`, so this is the fallback and the cap for local timers.
const voiceRingDuration = Duration(seconds: 60);

/// Someone an ephemeral call room is still reaching out to: rung, and stamped
/// with when the ring went out so a client can stop showing them once it has
/// run out.
@immutable
class VoiceRingingEntry {
  const VoiceRingingEntry({required this.user, required this.notifiedAt});

  static VoiceRingingEntry? fromJson(Map<String, dynamic> json) {
    final user = jsonObject(json['user']);
    final notifiedAt = _voiceDate(json['notified_at']);
    if (user.isEmpty || notifiedAt == null) return null;
    final participant = VoiceParticipant.fromJson(user);
    if (participant.id <= 0) return null;
    return VoiceRingingEntry(user: participant, notifiedAt: notifiedAt);
  }

  final VoiceParticipant user;
  final DateTime notifiedAt;

  DateTime get expiresAt => notifiedAt.add(voiceRingDuration);

  bool isActiveAt(DateTime now) => now.isBefore(expiresAt);
}

/// A direct call ringing this user, as published on the per-user ring
/// channel when someone invites them into an ephemeral call room. Carries
/// its own window so a ring replayed from a message-bus backlog can be
/// discarded once it has run out.
@immutable
class VoiceIncomingCall {
  const VoiceIncomingCall({
    required this.roomId,
    required this.roomSlug,
    required this.roomName,
    required this.caller,
    required this.sentAt,
    this.ringDuration = voiceRingDuration,
  });

  static VoiceIncomingCall? fromJson(Map<String, dynamic> json) {
    final roomId = jsonIntOrNull(json['room_id']);
    final roomSlug = jsonText(json['room_slug']);
    final callerUsername = jsonText(json['caller_username']);
    final sentAt = _voiceDate(json['sent_at']);
    if (roomId == null ||
        roomId <= 0 ||
        roomSlug == null ||
        callerUsername == null ||
        !_discourseUsername.hasMatch(callerUsername) ||
        sentAt == null) {
      return null;
    }
    final ringSeconds = jsonIntOrNull(json['ring_seconds']);
    final callerName = jsonText(
      json['caller_name'],
    )?.replaceAll(_bidiControls, '').trim();
    return VoiceIncomingCall(
      roomId: roomId,
      roomSlug: roomSlug,
      roomName: jsonText(json['room_name']) ?? appL10n.voiceCall,
      caller: VoiceParticipant(
        id: jsonInt(json['caller_id']),
        username: callerUsername,
        name: callerName == null || callerName.isEmpty ? null : callerName,
        avatarTemplate: jsonText(json['caller_avatar_template']),
        role: VoiceRole.participant,
      ),
      sentAt: sentAt,
      ringDuration:
          ringSeconds == null ||
              ringSeconds <= 0 ||
              ringSeconds > voiceRingDuration.inSeconds
          ? voiceRingDuration
          : Duration(seconds: ringSeconds),
    );
  }

  /// The caller is identified to the system call UI by username, which the
  /// site validates, never by the free-form display name. Anything outside
  /// Discourse's username grammar (ASCII or Unicode, at most 60 characters)
  /// cannot be such a username.
  static final _discourseUsername = RegExp(
    r'^[\p{L}\p{M}\p{N}_.-]{1,60}$',
    unicode: true,
  );

  /// Direction overrides and isolates let a display name reorder the text
  /// drawn around it.
  static final _bidiControls = RegExp(
    '[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );

  final int roomId;
  final String roomSlug;
  final String roomName;
  final VoiceParticipant caller;
  final DateTime sentAt;
  final Duration ringDuration;

  DateTime get expiresAt => sentAt.add(ringDuration);

  /// At most one window: a `sent_at` ahead of this device's clock still
  /// rings for no longer than [ringDuration] from the moment it is read.
  Duration remainingAt(DateTime now) {
    final remaining = expiresAt.difference(now);
    return remaining > ringDuration ? ringDuration : remaining;
  }

  /// Identifies one ring across replays: the same invite re-published from
  /// a backlog carries the same stamp.
  String get key =>
      '$roomId-${caller.username}-${sentAt.millisecondsSinceEpoch}';
}

/// Who an invite request reached. The server reports someone as invited
/// whenever it accepted the request for them, whether or not it notified
/// them — an inviter must not learn that they are muted.
@immutable
class VoiceInviteResult {
  const VoiceInviteResult({
    this.invitedUsernames = const [],
    this.skippedUsernames = const [],
  });

  factory VoiceInviteResult.fromJson(Map<String, dynamic> json) =>
      VoiceInviteResult(
        invitedUsernames: _usernames(json['invited_usernames']),
        skippedUsernames: _usernames(json['skipped_usernames']),
      );

  static List<String> _usernames(Object? value) => List.unmodifiable([
    if (value is List)
      for (final entry in value)
        if (entry is String && entry.isNotEmpty) entry,
  ]);

  final List<String> invitedUsernames;

  /// Named but refused: no access to voice, or unable to join this room.
  final List<String> skippedUsernames;
}

/// Someone the user has shared a room with recently — the shortlist an
/// invite dialog opens with.
@immutable
class VoiceInviteSuggestion {
  const VoiceInviteSuggestion({
    required this.user,
    this.totalSeconds = 0,
    this.lastTogetherAt,
  });

  static VoiceInviteSuggestion? fromJson(Map<String, dynamic> json) {
    final user = VoiceParticipant.fromJson(json);
    if (user.id <= 0 || user.username.isEmpty) return null;
    return VoiceInviteSuggestion(
      user: user,
      totalSeconds: jsonInt(json['total_seconds']),
      lastTogetherAt: _voiceDate(json['last_together_at']),
    );
  }

  final VoiceParticipant user;
  final int totalSeconds;
  final DateTime? lastTogetherAt;
}

@immutable
class VoiceRecording {
  const VoiceRecording({
    required this.active,
    this.startedAt,
    this.startedById,
    this.startedByUsername,
  });

  factory VoiceRecording.fromJson(Map<String, dynamic> json) => VoiceRecording(
    // Voice only serializes this object while recording is active. A
    // stopped recording is represented by a null `recording` value.
    active: json['active'] != false,
    startedAt: _voiceDate(json['started_at']),
    startedById:
        jsonIntOrNull(json['started_by_id']) ??
        jsonIntOrNull(jsonObject(json['started_by'])['id']),
    startedByUsername: jsonText(jsonObject(json['started_by'])['username']),
  );

  final bool active;
  final DateTime? startedAt;
  final int? startedById;
  final String? startedByUsername;
}

@immutable
class VoiceRoom {
  const VoiceRoom({
    required this.id,
    required this.name,
    required this.slug,
    required this.isPublic,
    required this.ephemeral,
    required this.type,
    required this.participants,
    this.description,
    this.cookedDescription,
    this.maxParticipants,
    this.memberCount = 0,
    this.messageBusLastId,
    this.creatorId,
    this.canManage = false,
    this.canDelete = false,
    this.videoEnabled = false,
    this.videoAllowed = false,
    bool? screenShareAllowed,
    this.chatAvailable = false,
    this.chatChannelId,
    this.chatIdleMinutes,
    this.livekitEnabled,
    this.maxQualityProfile = VoiceQualityProfile.maximum,
    this.membership,
    this.recording,
    this.descriptionExcerpt,
    this.canInvite = false,
    this.expectedTransport,
    this.ringing = const [],
    this._omittedUserFields = const {},
    // The public parameter keeps the legacy fallback private.
    // ignore: prefer_initializing_formals
  }) : _screenShareAllowed = screenShareAllowed;

  static const _userFields = {
    'can_manage',
    'can_delete',
    'video_allowed',
    'screen_share_allowed',
    'can_invite',
    'membership',
    'chat_available',
    'chat_channel_id',
    'chat_idle_minutes',
    'livekit_enabled',
  };
  static const _unchanged = Object();

  // Shared broadcasts omit these fields. Keep that distinction through
  // parsing and roster copies until the payload is merged with held state.
  final Set<String> _omittedUserFields;

  factory VoiceRoom.fromJson(Map<String, dynamic> json) => VoiceRoom(
    id: jsonInt(json['id']),
    name: jsonText(json['name']) ?? appL10n.voiceRoom,
    slug: jsonText(json['slug']) ?? '',
    description: switch (json['description']) {
      final String raw => raw,
      _ => null,
    },
    cookedDescription: jsonText(json['cooked_description']),
    descriptionExcerpt: jsonText(json['description_excerpt']),
    isPublic: json['public'] == true,
    ephemeral: json['ephemeral'] == true,
    type: VoiceRoomType.parse(json['room_type']),
    maxParticipants: jsonIntOrNull(json['max_participants']),
    memberCount: jsonInt(json['member_count']),
    messageBusLastId: jsonIntOrNull(json['message_bus_last_id']),
    participants: canonicalVoiceParticipants([
      for (final entry in jsonObjects(json['active_participants']))
        VoiceParticipant.fromJson(entry),
    ]),
    creatorId: jsonIntOrNull(json['creator_id']),
    canManage: json['can_manage'] == true,
    canDelete: json['can_delete'] == true,
    canInvite: json['can_invite'] == true,
    expectedTransport: VoiceTransport.parse(json['expected_transport']),
    ringing: List.unmodifiable([
      for (final entry in jsonObjects(json['ringing']))
        ?VoiceRingingEntry.fromJson(entry),
    ]),
    videoEnabled: json['video_enabled'] == true,
    videoAllowed: json['video_allowed'] == true,
    screenShareAllowed: json.containsKey('screen_share_allowed')
        ? json['screen_share_allowed'] == true
        : null,
    chatAvailable: json['chat_available'] == true,
    chatChannelId: jsonIntOrNull(json['chat_channel_id']),
    chatIdleMinutes: jsonIntOrNull(json['chat_idle_minutes']),
    livekitEnabled: json['livekit_enabled'] != null
        ? json['livekit_enabled'] == true
        : null,
    maxQualityProfile: VoiceQualityProfile.parse(json['max_quality_profile']),
    membership: jsonObject(json['membership']).isEmpty
        ? null
        : VoiceMembership.fromJson(jsonObject(json['membership'])),
    recording: jsonObject(json['recording']).isEmpty
        ? null
        : VoiceRecording.fromJson(jsonObject(json['recording'])),
    omittedUserFields: Set.unmodifiable(
      _userFields.where((field) => !json.containsKey(field)),
    ),
  );

  final int id;
  final String name;
  final String slug;
  final String? description;
  final String? cookedDescription;
  final bool isPublic;
  final bool ephemeral;
  final VoiceRoomType type;
  final int? maxParticipants;
  final int memberCount;
  final int? messageBusLastId;
  final List<VoiceParticipant> participants;
  final int? creatorId;
  final bool canManage;
  final bool canDelete;
  final bool videoEnabled;
  final bool videoAllowed;
  final bool? _screenShareAllowed;

  /// Older servers grant camera and screen sharing through one permission.
  bool get screenShareAllowed => _screenShareAllowed ?? videoAllowed;
  final bool chatAvailable;
  final int? chatChannelId;
  final int? chatIdleMinutes;
  final bool? livekitEnabled;
  final VoiceQualityProfile maxQualityProfile;
  final VoiceMembership? membership;
  final VoiceRecording? recording;
  final String? descriptionExcerpt;
  final bool canInvite;

  /// The server's best guess at the transport a join would resolve to right
  /// now; the pin set at join stays authoritative. Only used to warn about a
  /// peer-to-peer room's IP exposure before joining.
  final VoiceTransport? expectedTransport;

  /// Only ephemeral call rooms carry this. Entries are never pruned here: the
  /// display filters out people already present and rings that have run out.
  final List<VoiceRingingEntry> ringing;

  bool get isBeingRecorded =>
      recording?.active == true || participants.any((p) => p.recordingLocally);

  /// People this call is still reaching out to at [now]: rung, not present,
  /// and within the ring window.
  List<VoiceRingingEntry> activeRingingAt(DateTime now) {
    if (!ephemeral || ringing.isEmpty) return const [];
    final present = {for (final participant in participants) participant.id};
    return List.unmodifiable([
      for (final entry in ringing)
        if (!present.contains(entry.user.id) && entry.isActiveAt(now)) entry,
    ]);
  }

  VoiceRoom copyWith({
    int? messageBusLastId,
    List<VoiceParticipant>? participants,
    bool? canManage,
    bool? canDelete,
    bool? videoAllowed,
    Object? screenShareAllowed = _unchanged,
    bool? canInvite,
    bool? chatAvailable,
    Object? chatChannelId = _unchanged,
    Object? chatIdleMinutes = _unchanged,
    Object? livekitEnabled = _unchanged,
    Object? membership = _unchanged,
    VoiceRecording? recording,
    bool clearRecording = false,
    List<VoiceRingingEntry>? ringing,
  }) => VoiceRoom(
    id: id,
    name: name,
    slug: slug,
    description: description,
    cookedDescription: cookedDescription,
    isPublic: isPublic,
    ephemeral: ephemeral,
    type: type,
    maxParticipants: maxParticipants,
    memberCount: memberCount,
    messageBusLastId: messageBusLastId ?? this.messageBusLastId,
    participants: participants ?? this.participants,
    creatorId: creatorId,
    canManage: canManage ?? this.canManage,
    canDelete: canDelete ?? this.canDelete,
    videoEnabled: videoEnabled,
    videoAllowed: videoAllowed ?? this.videoAllowed,
    screenShareAllowed: identical(screenShareAllowed, _unchanged)
        ? _screenShareAllowed
        : screenShareAllowed as bool?,
    chatAvailable: chatAvailable ?? this.chatAvailable,
    chatChannelId: identical(chatChannelId, _unchanged)
        ? this.chatChannelId
        : chatChannelId as int?,
    chatIdleMinutes: identical(chatIdleMinutes, _unchanged)
        ? this.chatIdleMinutes
        : chatIdleMinutes as int?,
    livekitEnabled: identical(livekitEnabled, _unchanged)
        ? this.livekitEnabled
        : livekitEnabled as bool?,
    maxQualityProfile: maxQualityProfile,
    membership: identical(membership, _unchanged)
        ? this.membership
        : membership as VoiceMembership?,
    recording: clearRecording ? null : (recording ?? this.recording),
    descriptionExcerpt: descriptionExcerpt,
    canInvite: canInvite ?? this.canInvite,
    expectedTransport: expectedTransport,
    ringing: ringing ?? this.ringing,
    omittedUserFields: Set.unmodifiable(
      _omittedUserFields.difference({
        if (canManage != null) 'can_manage',
        if (canDelete != null) 'can_delete',
        if (videoAllowed != null) 'video_allowed',
        if (!identical(screenShareAllowed, _unchanged)) 'screen_share_allowed',
        if (canInvite != null) 'can_invite',
        if (chatAvailable != null) 'chat_available',
        if (!identical(chatChannelId, _unchanged)) 'chat_channel_id',
        if (!identical(chatIdleMinutes, _unchanged)) 'chat_idle_minutes',
        if (!identical(livekitEnabled, _unchanged)) 'livekit_enabled',
        if (!identical(membership, _unchanged)) 'membership',
      }),
    ),
  );

  /// Preserves only user-specific fields omitted from this payload. Supplied
  /// false and null values are authoritative, including permission revocations.
  VoiceRoom mergeUserFields(VoiceRoom? held) {
    if (held == null || held.id != id) return this;
    return copyWith(
      canManage: _omittedUserFields.contains('can_manage')
          ? held.canManage
          : canManage,
      canDelete: _omittedUserFields.contains('can_delete')
          ? held.canDelete
          : canDelete,
      videoAllowed: _omittedUserFields.contains('video_allowed')
          ? held.videoAllowed
          : videoAllowed,
      screenShareAllowed: _omittedUserFields.contains('screen_share_allowed')
          ? held._screenShareAllowed
          : _screenShareAllowed,
      canInvite: _omittedUserFields.contains('can_invite')
          ? held.canInvite
          : canInvite,
      membership: _omittedUserFields.contains('membership')
          ? held.membership
          : membership,
      chatAvailable: _omittedUserFields.contains('chat_available')
          ? held.chatAvailable
          : chatAvailable,
      chatChannelId: _omittedUserFields.contains('chat_channel_id')
          ? held.chatChannelId
          : chatChannelId,
      chatIdleMinutes: _omittedUserFields.contains('chat_idle_minutes')
          ? held.chatIdleMinutes
          : chatIdleMinutes,
      livekitEnabled: _omittedUserFields.contains('livekit_enabled')
          ? held.livekitEnabled
          : livekitEnabled,
    );
  }

  /// This room's shared fields with the user-specific ones [source]
  /// supplies: the reverse of [mergeUserFields], for a read that a newer
  /// broadcast overtook but that is still the only carrier of these.
  VoiceRoom withUserFieldsFrom(VoiceRoom source) {
    if (source.id != id) return this;
    bool supplied(String field) => !source._omittedUserFields.contains(field);
    return copyWith(
      canManage: supplied('can_manage') ? source.canManage : null,
      canDelete: supplied('can_delete') ? source.canDelete : null,
      videoAllowed: supplied('video_allowed') ? source.videoAllowed : null,
      screenShareAllowed: supplied('screen_share_allowed')
          ? source._screenShareAllowed
          : _unchanged,
      canInvite: supplied('can_invite') ? source.canInvite : null,
      chatAvailable: supplied('chat_available') ? source.chatAvailable : null,
      chatChannelId: supplied('chat_channel_id')
          ? source.chatChannelId
          : _unchanged,
      chatIdleMinutes: supplied('chat_idle_minutes')
          ? source.chatIdleMinutes
          : _unchanged,
      livekitEnabled: supplied('livekit_enabled')
          ? source.livekitEnabled
          : _unchanged,
      membership: supplied('membership') ? source.membership : _unchanged,
    );
  }

  VoiceRoom withParticipants(List<VoiceParticipant> value) =>
      copyWith(participants: canonicalVoiceParticipants(value));

  VoiceRoom withRecording(VoiceRecording? value) =>
      copyWith(recording: value, clearRecording: value == null);

  /// Records that someone started ringing [entry]'s user. A repeat ring for
  /// the same user replaces their entry, restarting the ring window.
  VoiceRoom withRinging(VoiceRingingEntry entry) => copyWith(
    ringing: List.unmodifiable([
      for (final held in ringing)
        if (held.user.id != entry.user.id) held,
      entry,
    ]),
  );
}

/// Participant broadcasts arrive in arbitrary database order, so every list
/// that reaches the UI is normalized to one canonical order — otherwise
/// sidebar rows and tiles reshuffle on each broadcast. Mirrors the web
/// client's `sortParticipants`: username, then id.
List<VoiceParticipant> canonicalVoiceParticipants(
  Iterable<VoiceParticipant> participants,
) {
  final sorted = participants.toList()
    ..sort((a, b) {
      final byName = a.username.toLowerCase().compareTo(
        b.username.toLowerCase(),
      );
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  return List.unmodifiable(sorted);
}

@immutable
class VoiceDirectory {
  const VoiceDirectory({
    required this.rooms,
    required this.canCreateRoom,
    this.messageBusLastId,
  });

  factory VoiceDirectory.fromJson(Map<String, dynamic> json) => VoiceDirectory(
    rooms: List.unmodifiable([
      for (final room in jsonObjects(json['rooms'])) VoiceRoom.fromJson(room),
    ]),
    canCreateRoom: json['can_create_room'] == true,
    messageBusLastId: jsonIntOrNull(json['index_message_bus_last_id']),
  );

  final List<VoiceRoom> rooms;
  final bool canCreateRoom;
  final int? messageBusLastId;
}

@immutable
class VoiceIceServer {
  const VoiceIceServer({required this.urls, this.username, this.credential});

  factory VoiceIceServer.fromJson(Map<String, dynamic> json) {
    final rawUrls = json['urls'];
    return VoiceIceServer(
      urls: List.unmodifiable(
        rawUrls is List
            ? rawUrls.whereType<String>()
            : rawUrls is String
            ? [rawUrls]
            : const <String>[],
      ),
      username: jsonText(json['username']),
      credential: jsonText(json['credential']),
    );
  }

  final List<String> urls;
  final String? username;
  final String? credential;
}

@immutable
class VoiceIceConfiguration {
  const VoiceIceConfiguration({required this.servers, required this.relayOnly});

  factory VoiceIceConfiguration.fromJson(Map<String, dynamic> json) =>
      VoiceIceConfiguration(
        servers: List.unmodifiable([
          for (final server in jsonObjects(json['servers']))
            VoiceIceServer.fromJson(server),
        ]),
        relayOnly: json['transport_policy'] == 'relay',
      );

  final List<VoiceIceServer> servers;
  final bool relayOnly;
}

@immutable
class VoiceLiveKitCredentials {
  const VoiceLiveKitCredentials({
    required this.url,
    required this.token,
    this.participantSessionId,
  });

  factory VoiceLiveKitCredentials.fromJson(Map<String, dynamic> json) =>
      VoiceLiveKitCredentials(
        url: jsonText(json['url']) ?? '',
        token: jsonText(json['token']) ?? '',
        participantSessionId: jsonText(json['participant_session_id']),
      );

  final String url;
  final String token;
  final String? participantSessionId;
}

@immutable
class VoiceJoinResponse {
  const VoiceJoinResponse({
    required this.transport,
    required this.ice,
    required this.room,
    this.participantSessionId,
    this.signalMessageBusLastId,
    this.livekit,
  });

  factory VoiceJoinResponse.fromJson(Map<String, dynamic> json) {
    final transport = VoiceTransport.parse(json['transport']);
    if (transport == null) {
      throw FormatException(appL10n.unsupportedVoiceTransport);
    }
    final roomJson = jsonObject(json['room']);
    if (roomJson.isEmpty) throw FormatException(appL10n.missingVoiceRoom);
    final livekitJson = jsonObject(json['livekit']);
    return VoiceJoinResponse(
      transport: transport,
      ice: VoiceIceConfiguration.fromJson(jsonObject(json['ice'])),
      room: VoiceRoom.fromJson(roomJson),
      participantSessionId: jsonText(json['participant_session_id']),
      signalMessageBusLastId: jsonIntOrNull(json['signal_message_bus_last_id']),
      livekit: livekitJson.isEmpty
          ? null
          : VoiceLiveKitCredentials.fromJson(livekitJson),
    );
  }

  final VoiceTransport transport;
  final VoiceIceConfiguration ice;
  final VoiceRoom room;
  final String? participantSessionId;
  final int? signalMessageBusLastId;
  final VoiceLiveKitCredentials? livekit;
}

@immutable
class VoiceChatSession {
  const VoiceChatSession({this.channelId, this.threadId});

  factory VoiceChatSession.fromJson(Map<String, dynamic> json) =>
      VoiceChatSession(
        channelId: jsonIntOrNull(json['channel_id']),
        threadId: jsonIntOrNull(json['thread_id']),
      );

  final int? channelId;
  final int? threadId;
}

@immutable
class VoiceRoomDraft {
  const VoiceRoomDraft({
    required this.name,
    required this.isPublic,
    required this.type,
    this.description,
    this.maxParticipants,
    this.videoEnabled = false,
    this.chatChannelId,
    this.chatIdleMinutes,
    this.livekitEnabled,
    this.maxQualityProfile,
  });

  final String name;
  final String? description;
  final bool isPublic;
  final VoiceRoomType type;
  final int? maxParticipants;
  final bool videoEnabled;
  final int? chatChannelId;
  final int? chatIdleMinutes;
  final bool? livekitEnabled;
  final VoiceQualityProfile? maxQualityProfile;

  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'public': isPublic,
    'room_type': type.wireName,
    'max_participants': maxParticipants,
    'video_enabled': videoEnabled,
    'chat_channel_id': chatChannelId,
    'chat_idle_minutes': chatIdleMinutes,
    'livekit_enabled': livekitEnabled,
    'max_quality_profile': maxQualityProfile?.wireName,
  };
}

// DateTime supports 100,000,000 days on either side of the epoch. Bound
// seconds before multiplication, which can overflow even for finite values.
const _maximumVoiceDateSeconds = 100000000 * Duration.secondsPerDay;

DateTime? _voiceDate(Object? value) => switch (value) {
  final num seconds
      when seconds.isFinite &&
          seconds >= -_maximumVoiceDateSeconds &&
          seconds <= _maximumVoiceDateSeconds =>
    DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round(), isUtc: true),
  _ => jsonDate(value),
};

sealed class VoiceRoomEvent {
  const VoiceRoomEvent();

  static VoiceRoomEvent? fromJson(Map<String, dynamic> json) =>
      switch (jsonText(json['type'])) {
        'participants' => VoiceParticipantsEvent(
          canonicalVoiceParticipants([
            for (final participant in jsonObjects(json['participants']))
              VoiceParticipant.fromJson(participant),
          ]),
          resumingIds: {
            for (final value in jsonArray(json['resuming_ids']))
              if (jsonIntOrNull(value) case final id? when id > 0) id,
          },
        ),
        'kicked' => const VoiceKickedEvent(),
        'role_change' => VoiceRoleChangedEvent(
          userId: jsonInt(json['user_id']),
          role: VoiceRole.parse(json['role']),
        ),
        'hand_raise' => VoiceHandRaiseEvent(
          userId: jsonInt(json['user_id']),
          raised: json['raised'] == true,
          raisedAt: _voiceDate(json['raised_at']),
          reason: jsonText(json['reason']),
        ),
        'ringing' => switch (VoiceRingingEntry.fromJson(json)) {
          final entry? => VoiceRingingEvent(entry),
          null => null,
        },
        'recording' => VoiceRecordingEvent(
          recording: jsonObject(json['recording']).isEmpty
              ? null
              : VoiceRecording.fromJson(jsonObject(json['recording'])),
        ),
        _ => null,
      };
}

final class VoiceParticipantsEvent extends VoiceRoomEvent {
  const VoiceParticipantsEvent(
    this.participants, {
    this.resumingIds = const {},
  });
  final List<VoiceParticipant> participants;
  final Set<int> resumingIds;
}

final class VoiceKickedEvent extends VoiceRoomEvent {
  const VoiceKickedEvent();
}

final class VoiceRoleChangedEvent extends VoiceRoomEvent {
  const VoiceRoleChangedEvent({required this.userId, required this.role});
  final int userId;
  final VoiceRole role;
}

final class VoiceHandRaiseEvent extends VoiceRoomEvent {
  const VoiceHandRaiseEvent({
    required this.userId,
    required this.raised,
    this.raisedAt,
    this.reason,
  });
  final int userId;
  final bool raised;

  /// Queue position is first-come: the server stamps a raise with when it was
  /// first recorded, so a client can order the queue without a roster.
  final DateTime? raisedAt;

  /// `raised`, `withdrawn` (own hand lowered) or `dismissed` (by a manager).
  final String? reason;
}

/// Someone in an ephemeral call room started ringing a user.
final class VoiceRingingEvent extends VoiceRoomEvent {
  const VoiceRingingEvent(this.entry);
  final VoiceRingingEntry entry;
}

final class VoiceRecordingEvent extends VoiceRoomEvent {
  const VoiceRecordingEvent({required this.recording});
  final VoiceRecording? recording;
}
