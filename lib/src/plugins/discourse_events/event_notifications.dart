import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/l10n/strings.dart';

import 'event_data.dart';

abstract final class EventIcons {
  static const calendar = DIconData(
    'events-calendar',
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 2v6M17 2v6M3 11h18M7 15h3M14 15h3M7 18h3"/></svg>',
  );
}

const eventIconCatalog = PluginIconCatalog(
  owner: eventsPluginId,
  entries: {'events-calendar': EventIcons.calendar},
);
const eventNotificationTypes = [
  PluginNotificationType(
    id: PluginNotificationTypeId(owner: eventsPluginId, name: 'reminder'),
    wireType: NotificationWireType(27, 'event_reminder'),
    decode: _reminder,
  ),
  PluginNotificationType(
    id: PluginNotificationTypeId(owner: eventsPluginId, name: 'invitation'),
    wireType: NotificationWireType(28, 'event_invitation'),
    decode: _invitation,
  ),
];

String _title(DiscourseNotification row) =>
    eventText(row.data['event_name']) ??
    eventText(row.data['topic_title']) ??
    appL10n.anEvent;

ResolvedNotification? _reminder(
  String _,
  DiscourseNotification row,
  NamePolicy _,
) {
  if (row.typeId.value != 27) return null;
  // The reminder job puts the event's display title in topic_title.
  final title = eventText(row.data['topic_title']) ?? _title(row);
  final phrase = switch (row.data['message']) {
    'discourse_post_event.notifications.before_event_reminder' =>
      appL10n.isStartingSoon((title).toString()),
    'discourse_post_event.notifications.ongoing_event_reminder' =>
      appL10n.isHappeningNow((title).toString()),
    'discourse_post_event.notifications.after_event_reminder' =>
      appL10n.hasEnded((title).toString()),
    _ => appL10n.reminderFor((title).toString()),
  };
  // display_username on a reminder may identify the recipient, not an actor.
  return ResolvedNotification(
    presentation: NotificationPresentation(
      icon: EventIcons.calendar,
      phrase: phrase,
    ),
    path: notificationTopicPath(row),
  );
}

ResolvedNotification? _invitation(
  String _,
  DiscourseNotification row,
  NamePolicy names,
) {
  if (row.typeId.value != 28) return null;
  final username = eventText(row.data['display_username']);
  final predefined =
      row.data['message'] ==
      'discourse_post_event.notifications.invite_user_predefined_attendance_notification';
  // Core words the attendance phrase with the username whatever the policy.
  final actor = username == null || predefined
      ? username
      : names.actor(username: username, name: row.actingUserName);
  return ResolvedNotification(
    presentation: NotificationPresentation(
      icon: EventIcons.calendar,
      actor: actor,
      phrase: predefined
          ? actor == null
                ? appL10n.yourAttendanceWasSetFor((_title(row)).toString())
                : appL10n.setYourAttendanceAndInvitedYouTo(
                    (_title(row)).toString(),
                  )
          : actor == null
          ? appL10n.invitationTo((_title(row)).toString())
          : appL10n.invitedYouToEventnotifications((_title(row)).toString()),
    ),
    path: notificationTopicPath(row),
  );
}
