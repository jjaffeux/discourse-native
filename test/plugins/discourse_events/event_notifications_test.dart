import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/src/plugins/bundled_plugin_manifest.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

DiscourseNotification notification({
  int type = 27,
  Map<String, Object?> data = const {},
  int? topicId = 700,
  int? postNumber = 3,
  String slug = 'planning',
}) => DiscourseNotification.fromJson({
  'id': 42,
  'notification_type': type,
  'topic_id': topicId,
  'post_number': postNumber,
  'slug': slug,
  'data': data,
});

const _siteUrl = 'https://forum.example';

void main() {
  group('bundled events', () {
    late InstalledPlugins plugins;

    setUp(() {
      plugins = PluginInstaller.install(bundledPluginManifest);
      addTearDown(plugins.close);
    });

    test('owns reminder and invitation wire types', () {
      for (final (id, name) in [
        (27, 'event_reminder'),
        (28, 'event_invitation'),
      ]) {
        final definition = plugins.registry.notificationType(
          NotificationTypeId(id),
        )!;
        expect(definition.id.owner.value, 'discourse-events');
        expect(definition.wireType.wireName, name);
      }
    });

    for (final (phase, phrase) in [
      ('before', 'Planning is starting soon'),
      ('ongoing', 'Planning is happening now'),
      ('after', 'Planning has ended'),
    ]) {
      test('renders the upstream $phase reminder payload', () {
        final resolved = plugins.registry.resolveNotification(
          _siteUrl,
          notification(
            data: {
              'topic_title': 'Planning',
              'display_username': 'recipient',
              'message':
                  'discourse_post_event.notifications.${phase}_event_reminder',
            },
          ),
          NamePolicy.usernameFirst,
        );
        expect(resolved.presentation.phrase, phrase);
        expect(resolved.presentation.actor, isNull);
        expect(resolved.presentation.icon, EventIcons.calendar);
        expect(resolved.path, '/t/planning/700/3');
      });
    }

    test('reminder uses the server display title ahead of event_name', () {
      final resolved = plugins.registry.resolveNotification(
        _siteUrl,
        notification(
          data: {
            'topic_title': 'Planning',
            'event_name': 'Old name',
            'message':
                'discourse_post_event.notifications.before_event_reminder',
          },
        ),
        NamePolicy.usernameFirst,
      );
      expect(resolved.presentation.phrase, 'Planning is starting soon');
    });

    test('unknown messages have readable title fallbacks', () {
      for (final (data, title) in <(Map<String, Object?>, String)>[
        ({'topic_title': 'Planning'}, 'Planning'),
        ({'topic_title': '', 'event_name': 'Planning'}, 'Planning'),
        ({'topic_title': 123, 'event_name': false}, 'an event'),
        ({}, 'an event'),
      ]) {
        final resolved = plugins.registry.resolveNotification(
          _siteUrl,
          notification(data: {...data, 'message': 'future.reminder'}),
          NamePolicy.usernameFirst,
        );
        expect(resolved.presentation.phrase, 'Reminder for $title');
        expect(resolved.presentation.icon, EventIcons.calendar);
      }
    });

    test('invitations retain their actor and event name', () {
      final resolved = plugins.registry.resolveNotification(
        _siteUrl,
        notification(
          type: 28,
          data: {
            'topic_title': 'Discussion',
            'event_name': 'Planning',
            'display_username': 'sam',
          },
        ),
        NamePolicy.usernameFirst,
      );
      expect(resolved.presentation.actor, 'sam');
      expect(resolved.presentation.phrase, 'invited you to Planning');
      expect(resolved.presentation.icon, EventIcons.calendar);
      expect(resolved.path, '/t/planning/700/3');

      final attendance = plugins.registry.resolveNotification(
        _siteUrl,
        notification(
          type: 28,
          data: {
            'event_name': 'Planning',
            'display_username': 'sam',
            'message':
                'discourse_post_event.notifications.invite_user_predefined_attendance_notification',
          },
        ),
        NamePolicy.usernameFirst,
      );
      expect(attendance.presentation.actor, 'sam');
      expect(
        attendance.presentation.phrase,
        'set your attendance and invited you to Planning',
      );
    });

    test('an inviter is named as prioritize_full_name_in_ux asks', () {
      String? actor(NamePolicy names, {String? message}) => plugins.registry
          .resolveNotification(
            _siteUrl,
            DiscourseNotification.fromJson({
              'id': 42,
              'notification_type': 28,
              'topic_id': 700,
              'slug': 'planning',
              'acting_user_name': 'Sam Saffron',
              'data': {
                'event_name': 'Planning',
                'display_username': 'sam',
                'message': ?message,
              },
            }),
            names,
          )
          .presentation
          .actor;
      const names = NamePolicy(namesActors: true);

      expect(actor(NamePolicy.usernameFirst), 'sam');
      expect(actor(names), 'Sam Saffron');
      expect(
        actor(
          names,
          message:
              'discourse_post_event.notifications.invite_user_predefined_attendance_notification',
        ),
        'sam',
        reason: 'core words the attendance phrase with the username',
      );
    });

    test('routing requires a topic and tolerates absent slug and post', () {
      for (final type in [27, 28]) {
        expect(
          plugins.registry
              .resolveNotification(
                _siteUrl,
                notification(type: type, topicId: null),
                NamePolicy.usernameFirst,
              )
              .path,
          isNull,
        );
        expect(
          plugins.registry
              .resolveNotification(
                _siteUrl,
                notification(type: type, slug: '', postNumber: null),
                NamePolicy.usernameFirst,
              )
              .path,
          '/t/topic/700',
        );
      }
    });
  });
}
