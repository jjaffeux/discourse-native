import 'dart:convert';

import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';

const eventsPluginId = PluginId('discourse-events');
const eventPostKey = PluginDataKey<EventPostData>(
  owner: 'discourse-events',
  name: 'post',
);
const eventTopicKey = PluginDataKey<EventTopicData>(
  owner: 'discourse-events',
  name: 'topic',
);
const eventSettingsKey = PluginDataKey<EventSettings>(
  owner: 'discourse-events',
  name: 'settings',
);
const eventUserKey = PluginDataKey<EventUserPermissions>(
  owner: 'discourse-events',
  name: 'current-user',
);

Map<String, Object?>? eventObject(Object? value) => value is Map
    ? Map.unmodifiable({
        for (final entry in value.entries)
          if (entry.key case final String key) key: _freeze(entry.value),
      })
    : null;

Object? _freeze(Object? value) {
  if (value is Map) return eventObject(value);
  if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
  return value;
}

String? eventText(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
int? eventInt(Object? value) => value is int ? value : null;
int? _positive(Object? value) => switch (eventInt(value)) {
  final id? when id > 0 => id,
  _ => null,
};

/// The frozen wire snapshot preserves optional fields and distinguishes
/// withheld private data from empty data. Unknown fields survive decoding.
@immutable
final class PostEvent {
  const PostEvent._(this.id, this.topicId, this.fields);

  static PostEvent? decode(Object? value, {int? topicId}) {
    final fields = eventObject(value);
    final id = _positive(fields?['id']);
    if (fields == null || id == null) return null;
    final post = jsonObject(fields['post']);
    if (post['id'] != null && post['id'] != id) return null;
    final topic = jsonObject(post['topic']);
    return PostEvent._(id, _positive(topic['id']) ?? topicId, fields);
  }

  /// Event IDs are post IDs; the topic is a separate identifier.
  final int id;
  final int? topicId;
  final Map<String, Object?> fields;

  Map<String, Object?> get _post => jsonObject(fields['post']);
  String? text(String key) => eventText(fields[key]);
  bool flag(String key) => fields[key] == true;
  String get title =>
      text('name') ??
      eventText(jsonObject(_post['topic'])['title']) ??
      appL10n.event;
  String? get startsAt => text('starts_at');
  String? get endsAt => text('ends_at');
  String? get timezone => text('timezone');
  String? get recordingUrl => eventRecordingUrl(text('recording_url'));
  String? get recordingOnebox =>
      recordingUrl == null ? null : text('recording_onebox');
  String? get recurrence => text('recurrence');
  bool get recurring => recurrence != null && recurrence != 'none';
  bool get allDay => flag('all_day');
  bool get showLocalTime => flag('show_local_time');
  bool get canManage => flag('can_act_on_discourse_post_event');
  bool get canRespond =>
      flag('can_update_attendance') &&
      !flag('is_closed') &&
      !flag('is_expired') &&
      !flag('is_standalone');
  bool get public => flag('is_public') || text('status') == 'public';
  bool get private => flag('is_private') || text('status') == 'private';
  bool get displayInvitees => flag('should_display_invitees');
  EventInvitee? get watching => EventInvitee.decode(fields['watching_invitee']);
  Map<String, Object?>? get stats => eventObject(fields['stats']);
  EventPerson? get creator => EventPerson.decode(fields['creator']);
  List<EventInvitee> get sampleInvitees => _invitees(fields['sample_invitees']);
  String get topicPath =>
      eventText(_post['url']) ?? (topicId == null ? '/p/$id' : '/t/$topicId/1');
  bool canChoose(String status) =>
      canRespond &&
      (status != 'going' ||
          !flag('at_capacity') ||
          watching?.status == 'going');

  @override
  bool operator ==(Object other) =>
      other is PostEvent &&
      id == other.id &&
      topicId == other.topicId &&
      deepJsonEquals(fields, other.fields);
  @override
  int get hashCode => Object.hash(id, topicId, deepJsonHash(fields));
}

String? eventRecordingUrl(String? source) {
  if (source == null || source.trim().isEmpty) return null;
  final value = source.trim();
  if (value.length > 1000 || RegExp(r'[\s<>]').hasMatch(value)) return null;
  final uri = Uri.tryParse(
    RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(value)
        ? value
        : 'https://$value',
  );
  return uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri.toString()
      : null;
}

@immutable
final class EventPerson {
  const EventPerson({
    required this.username,
    this.id,
    this.name,
    this.avatarTemplate,
  });
  static EventPerson? decode(Object? value) {
    final fields = eventObject(value);
    final username = eventText(fields?['username']);
    return username == null
        ? null
        : EventPerson(
            username: username,
            id: _positive(fields?['id']),
            name: eventText(fields?['name']),
            avatarTemplate: eventText(fields?['avatar_template']),
          );
  }

  final int? id;
  final String username;
  final String? name;
  final String? avatarTemplate;
  String? avatarUrl(String siteUrl) =>
      resolveAvatarUrl(avatarTemplate, siteUrl, size: 80);
}

@immutable
final class EventInvitee {
  const EventInvitee({
    this.id,
    this.status,
    required this.recurring,
    required this.user,
  });
  static EventInvitee? decode(Object? value) {
    final fields = eventObject(value);
    final user = EventPerson.decode(fields?['user']);
    return user == null
        ? null
        : EventInvitee(
            id: _positive(fields?['id']),
            status: eventText(fields?['status']),
            recurring: fields?['recurring'] == true,
            user: user,
          );
  }

  final int? id;
  final String? status;
  final bool recurring;
  final EventPerson user;
}

List<EventInvitee> _invitees(Object? value) => List.unmodifiable([
  if (value is List)
    for (final item in value) ?EventInvitee.decode(item),
]);

@immutable
final class EventPostData {
  EventPostData({this.event, Map<int, PostEvent> oneboxes = const {}})
    : oneboxes = Map.unmodifiable(oneboxes);

  static EventPostData? decode(Map<String, dynamic> json) {
    final event = PostEvent.decode(
      json['event'],
      topicId: eventInt(json['topic_id']),
    );
    final oneboxes = <int, PostEvent>{};
    final entries = eventObject(json['event_oneboxes']);
    if (entries != null) {
      for (final entry in entries.entries) {
        final topicId = int.tryParse(entry.key);
        final event = PostEvent.decode(entry.value, topicId: topicId);
        if (topicId != null &&
            topicId > 0 &&
            event != null &&
            event.topicId == topicId) {
          oneboxes[topicId] = event;
        }
      }
    }
    return event == null && oneboxes.isEmpty
        ? null
        : EventPostData(event: event, oneboxes: oneboxes);
  }

  final PostEvent? event;
  final Map<int, PostEvent> oneboxes;
  @override
  bool operator ==(Object other) =>
      other is EventPostData &&
      event == other.event &&
      mapEquals(oneboxes, other.oneboxes);
  @override
  int get hashCode => Object.hash(
    event,
    Object.hashAllUnordered(
      oneboxes.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

@immutable
final class EventTopicData {
  const EventTopicData({
    required this.startsAt,
    this.endsAt,
    this.timezone,
    this.allDay = false,
    this.showLocalTime = false,
  });
  static EventTopicData? decode(Map<String, dynamic> json) {
    final start = eventText(json['event_starts_at']);
    return start == null
        ? null
        : EventTopicData(
            startsAt: start,
            endsAt: eventText(json['event_ends_at']),
            timezone: eventText(json['event_timezone']),
            allDay: json['event_all_day'] == true,
            showLocalTime: json['event_show_local_time'] == true,
          );
  }

  final String startsAt;
  final String? endsAt;
  final String? timezone;
  final bool allDay;
  final bool showLocalTime;
  @override
  bool operator ==(Object other) =>
      other is EventTopicData &&
      startsAt == other.startsAt &&
      endsAt == other.endsAt &&
      timezone == other.timezone &&
      allDay == other.allDay &&
      showLocalTime == other.showLocalTime;
  @override
  int get hashCode =>
      Object.hash(startsAt, endsAt, timezone, allDay, showLocalTime);
}

@immutable
final class EventSettings {
  const EventSettings({
    bool enabled = false,
    bool? eventsEnabled,
    bool? postEventEnabled,
    this.showUpcomingEvents = true,
    this.buttons = const ['going', 'interested', 'not_going'],
    this.displayTopicDate = true,
    this.customFields = const [],
    this.calendarView = EventCalendarView.month,
    this.calendarDisplay = 'auto',
    this.calendarColors = const [],
  }) : eventsEnabled = eventsEnabled ?? enabled,
       postEventEnabled = postEventEnabled ?? enabled;
  factory EventSettings.decode(Map<String, Object?> json) => EventSettings(
    eventsEnabled: json['discourse_events_enabled'] == true,
    postEventEnabled: json['discourse_post_event_enabled'] == true,
    showUpcomingEvents: json['sidebar_show_upcoming_events'] != false,
    buttons: List.unmodifiable(
      _settingList(
            json['event_participation_buttons'] ??
                appL10n.goingInterestedNotGoing,
          )
          .map((s) => s.replaceAll(' ', '_'))
          .where(eventResponseStatuses.contains),
    ),
    displayTopicDate: json['display_post_event_date_on_topic_title'] != false,
    customFields: _settingList(
      json['discourse_post_event_allowed_custom_fields'],
    ),
    calendarView:
        EventCalendarView.parse(
          json['calendar_upcoming_events_default_view'],
        ) ??
        EventCalendarView.month,
    calendarDisplay: switch (json['calendar_event_display']) {
      'block' => 'block',
      'list-item' => 'list-item',
      _ => 'auto',
    },
    calendarColors: _calendarColors(json['map_events_to_color']),
  );
  final bool eventsEnabled;
  final bool postEventEnabled;

  /// Post Event surfaces require both independent server settings.
  bool get enabled => eventsEnabled && postEventEnabled;
  final bool showUpcomingEvents;
  final List<String> buttons;
  final bool displayTopicDate;
  final List<String> customFields;
  final EventCalendarView calendarView;
  final String calendarDisplay;
  final List<Map<String, Object?>> calendarColors;
  @override
  bool operator ==(Object other) =>
      other is EventSettings &&
      eventsEnabled == other.eventsEnabled &&
      postEventEnabled == other.postEventEnabled &&
      showUpcomingEvents == other.showUpcomingEvents &&
      displayTopicDate == other.displayTopicDate &&
      listEquals(buttons, other.buttons) &&
      listEquals(customFields, other.customFields) &&
      calendarView == other.calendarView &&
      calendarDisplay == other.calendarDisplay &&
      deepJsonEquals(calendarColors, other.calendarColors);
  @override
  int get hashCode => Object.hash(
    eventsEnabled,
    postEventEnabled,
    showUpcomingEvents,
    displayTopicDate,
    Object.hashAll(buttons),
    Object.hashAll(customFields),
    calendarView,
    calendarDisplay,
    deepJsonHash(calendarColors),
  );
}

const eventResponseStatuses = ['going', 'interested', 'not_going'];

String eventLinkUrl(String value) =>
    RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(value)
    ? value
    : value.startsWith('//')
    ? 'https:$value'
    : 'https://$value';
List<String> _settingList(Object? value) => List.unmodifiable(
  (value is String
          ? value.split('|')
          : value is List
          ? value.whereType<String>()
          : <String>[])
      .where((s) => s.isNotEmpty),
);

@immutable
final class EventUserPermissions {
  const EventUserPermissions(this.canCreate);
  final bool canCreate;
  static EventUserPermissions? decode(Map<String, Object?> json) =>
      json['can_create_discourse_post_event'] is bool
      ? EventUserPermissions(json['can_create_discourse_post_event'] == true)
      : null;
  @override
  bool operator ==(Object other) =>
      other is EventUserPermissions && canCreate == other.canCreate;
  @override
  int get hashCode => canCreate.hashCode;
}

final class EventSettingsCodec
    extends PluginDataPersistenceCodec<EventSettings> {
  const EventSettingsCodec();
  @override
  PluginDataKey<EventSettings> get key => eventSettingsKey;
  @override
  EventSettings? decode(Object? value) => switch (eventObject(value)) {
    final fields? => EventSettings.decode(fields),
    _ => null,
  };
  @override
  Object encode(EventSettings value) => {
    'discourse_events_enabled': value.eventsEnabled,
    'discourse_post_event_enabled': value.postEventEnabled,
    'sidebar_show_upcoming_events': value.showUpcomingEvents,
    'event_participation_buttons': value.buttons,
    'display_post_event_date_on_topic_title': value.displayTopicDate,
    'discourse_post_event_allowed_custom_fields': value.customFields,
    'calendar_upcoming_events_default_view': value.calendarView.name,
    'calendar_event_display': value.calendarDisplay,
    'map_events_to_color': jsonEncode(value.calendarColors),
  };
}

enum EventCalendarView {
  day(),
  week(),
  month(),
  schedule(),
  year();

  const EventCalendarView();
  String get label => switch (this) {
    day => appL10n.day,
    week => appL10n.week,
    month => appL10n.month,
    schedule => appL10n.schedule,
    year => appL10n.year,
  };

  static EventCalendarView? parse(Object? value) => switch (value) {
    'day' || 'agendaDay' || 'timeGridDay' => day,
    'week' || 'agendaWeek' || 'timeGridWeek' => week,
    'month' || 'dayGridMonth' => month,
    'schedule' || 'listMonth' => schedule,
    'year' || 'listNextYear' || 'listYear' => year,
    _ => null,
  };
}

List<Map<String, Object?>> _calendarColors(Object? value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return const [];
    }
  }
  return List.unmodifiable([
    if (value is List)
      for (final entry in value) ?eventObject(entry),
  ]);
}

final class EventUserCodec
    extends PluginDataPersistenceCodec<EventUserPermissions> {
  const EventUserCodec();
  @override
  PluginDataKey<EventUserPermissions> get key => eventUserKey;
  @override
  EventUserPermissions? decode(Object? value) => switch (eventObject(value)) {
    final fields? => EventUserPermissions.decode(fields),
    _ => null,
  };
  @override
  Object encode(EventUserPermissions value) => {
    'can_create_discourse_post_event': value.canCreate,
  };
}

String eventResponseLabel(String? status) => switch (status) {
  'going' => appL10n.going,
  'interested' => appL10n.interested,
  'not_going' => appL10n.notGoing,
  _ => appL10n.invited,
};
