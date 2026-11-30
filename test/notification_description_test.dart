import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/notification.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/plugin_api/notification_types.dart';
import 'package:flutter_test/flutter_test.dart';

NotificationPresentation describe(
  NotificationWireType type, {
  String? actor = 'sam',
  String title = 'Better image handling',
  int count = 0,
  String? badgeName,
  String? groupName,
  Map<String, Object?> data = const {},
}) {
  final resolved = resolveCoreNotification(
    _siteUrl,
    DiscourseNotification.fromJson({
      'id': 1,
      'notification_type': type.wireId,
      'fancy_title': title,
      'data': <String, Object?>{
        'display_username': ?actor,
        'count': count,
        'badge_name': ?badgeName,
        'group_name': ?groupName,
        ...data,
      },
    }),
    NamePolicy.usernameFirst,
  );
  return resolved.presentation;
}

String line(NotificationPresentation description) => description.actor == null
    ? description.phrase
    : '${description.actor} ${description.phrase}';

const _siteUrl = 'https://forum.example';

void main() {
  test(
    'menu copy separates action and subject and retains server identity',
    () {
      final notification = DiscourseNotification.fromJson(const {
        'id': 1,
        'notification_type': 2,
        'fancy_title': 'A &amp; B',
        'acting_user_name': 'Sam Reader',
        'acting_user_avatar_template':
            '/user_avatar/forum.example/sam/{size}/1.png',
        'data': {'display_username': 'sam'},
      });
      final presentation = resolveCoreNotification(
        _siteUrl,
        notification,
        NamePolicy.usernameFirst,
      ).presentation;
      expect(presentation.actor, 'sam');
      expect(presentation.menuPhrase, 'replied to');
      expect(presentation.subject, 'A & B');
      expect(
        presentation.avatarUrl,
        'https://forum.example/user_avatar/forum.example/sam/90/1.png',
      );
      expect(line(presentation), 'sam replied to A & B');
      expect(
        notification.asRead().actingUserAvatarTemplate,
        notification.actingUserAvatarTemplate,
      );
    },
  );

  test(
    'the actor is named as prioritize_full_name_in_ux asks, as core does',
    () {
      final notification = DiscourseNotification.fromJson(const {
        'id': 1,
        'notification_type': 2,
        'fancy_title': 'A topic',
        'acting_user_name': 'Sam Reader',
        'data': {'display_username': 'sam'},
      });
      String? actor(NamePolicy names) => resolveCoreNotification(
        _siteUrl,
        notification,
        names,
      ).presentation.actor;

      expect(actor(NamePolicy.usernameFirst), 'sam');
      expect(
        actor(const NamePolicy(namesPeople: true, namesAuthors: true)),
        'sam',
        reason: 'the other two settings leave notifications alone',
      );
      expect(actor(const NamePolicy(namesActors: true)), 'Sam Reader');
    },
  );

  test('a row without a username keeps the name it carries', () {
    final presentation = resolveCoreNotification(
      _siteUrl,
      DiscourseNotification.fromJson(const {
        'id': 1,
        'notification_type': 2,
        'fancy_title': 'A topic',
        'acting_user_name': 'Sam Reader',
        'data': <String, Object?>{},
      }),
      NamePolicy.usernameFirst,
    ).presentation;
    expect(presentation.actor, 'Sam Reader');
  });

  test('grouped replies use their count and a glyph instead of an actor', () {
    final presentation = describe(CoreNotificationTypes.posted, count: 4);
    expect(presentation.menuLead, '4 replies');
    expect(presentation.menuPhrase, 'posted in');
    expect(presentation.subject, 'Better image handling');
    expect(presentation.avatarUrl, isNull);
  });

  test(
    'server consolidated replies and localized collapsed labels are groups',
    () {
      final consolidated = describe(
        CoreNotificationTypes.replied,
        data: const {'consolidated_count': 3, 'reply_to_post_number': 1},
      );
      expect(consolidated.menuLead, '3 replies');
      expect(consolidated.menuPhrase, 'posted in');
      expect(consolidated.avatarUrl, isNull);
      final legacy = describe(
        CoreNotificationTypes.posted,
        actor: '3 réponses',
        data: const {'original_username': 'sam'},
      );
      expect(legacy.menuLead, '3 réponses');
      expect(legacy.menuPhrase, 'posted in');
      expect(legacy.avatarUrl, isNull);
      final ordinary = describe(
        CoreNotificationTypes.posted,
        data: const {'original_username': 'sam'},
      );
      expect(ordinary.menuLead, isNull);
      expect(ordinary.actor, 'sam');
    },
  );

  test('unknown notification types never interpret type-owned actor data', () {
    final presentation = fallbackNotification(
      const DiscourseNotification.test(
        id: 1,
        typeId: NotificationTypeId(999),
        title: 'Custom subject',
        data: {'display_username': 'sam', 'avatar_template': '/private.png'},
      ),
    ).presentation;
    expect(presentation.actor, isNull);
    expect(presentation.avatarUrl, isNull);
    expect(presentation.phrase, 'Custom subject');
  });

  group('core notification wording', () {
    test('names who did it and what they did', () {
      expect(
        line(describe(CoreNotificationTypes.replied)),
        'sam replied to Better image handling',
      );
      expect(
        line(describe(CoreNotificationTypes.liked)),
        'sam liked your post in Better image handling',
      );
      expect(
        line(describe(CoreNotificationTypes.mentioned)),
        'sam mentioned you in Better image handling',
      );
      expect(
        line(
          describe(CoreNotificationTypes.privateMessage, title: 'Daily Log'),
        ),
        'sam sent you Daily Log',
      );
    });

    test('counts consolidated core notifications', () {
      expect(
        line(describe(CoreNotificationTypes.likedConsolidated, count: 5)),
        'sam liked 5 of your posts',
      );
      expect(
        line(
          describe(
            CoreNotificationTypes.groupMessageSummary,
            count: 1,
            groupName: 'support',
          ),
        ),
        '1 message in your support inbox',
      );
    });

    test('a like several people gave names who else liked it', () {
      final two = describe(
        CoreNotificationTypes.liked,
        count: 2,
        data: const {'username2': 'alex'},
      );
      expect(two.actor, 'sam, alex');
      expect(line(two), 'sam, alex liked your post in Better image handling');
      expect(
        describe(
          CoreNotificationTypes.liked,
          count: 3,
          data: const {'username2': 'alex'},
        ).actor,
        'sam and 2 others',
      );
      expect(
        describe(CoreNotificationTypes.liked, count: 1).actor,
        'sam',
        reason: 'a single like names only its liker',
      );
    });

    test('a like several people gave names both likers by the policy', () {
      NotificationPresentation liked(NamePolicy names) =>
          resolveCoreNotification(
            _siteUrl,
            DiscourseNotification.fromJson(const {
              'id': 1,
              'notification_type': 5,
              'fancy_title': 'Better image handling',
              'data': {
                'display_username': 'sam',
                'display_name': 'Sam Saffron',
                'username2': 'alex',
                'name2': 'Alex Example',
                'count': 2,
              },
            }),
            names,
          ).presentation;

      expect(liked(NamePolicy.usernameFirst).actor, 'sam, alex');
      expect(
        liked(const NamePolicy(namesActors: true)).actor,
        'Sam Saffron, Alex Example',
      );
    });

    test('core notifications without actors stand on their own', () {
      final badge = describe(
        CoreNotificationTypes.grantedBadge,
        badgeName: 'Nice Reply',
      );

      expect(badge.actor, isNull);
      expect(line(badge), 'You earned the Nice Reply badge');
      expect(
        line(describe(CoreNotificationTypes.newFeatures)),
        'New features are available',
      );
      expect(
        line(describe(CoreNotificationTypes.bookmarkReminder)),
        'Reminder: Better image handling',
      );
      expect(
        line(
          describe(
            CoreNotificationTypes.bookmarkReminder,
            title: '',
            data: const {
              'title': 'Chat message in #general',
              'bookmarkable_url': '/chat/c/general/3/456',
            },
          ),
        ),
        'Reminder: Chat message in #general',
        reason: 'a chat message bookmark has no topic to name',
      );
    });

    test('describes upcoming changes from their notification payload', () {
      expect(
        line(
          describe(
            CoreNotificationTypes.upcomingChangeAvailable,
            data: const {
              'upcoming_change_humanized_names': ['Experimental sidebar'],
              'count': 1,
            },
          ),
        ),
        "'Experimental sidebar' is available for preview",
      );
      expect(
        line(
          describe(
            CoreNotificationTypes.upcomingChangeAutomaticallyPromoted,
            data: const {
              'upcoming_change_humanized_names': [
                'Experimental sidebar',
                'New composer',
              ],
              'count': 2,
            },
          ),
        ),
        "'Experimental sidebar' and 'New composer' were automatically enabled",
      );
      expect(
        line(
          describe(
            CoreNotificationTypes.upcomingChangeAvailable,
            data: const {
              'upcoming_change_humanized_names': ['Experimental sidebar'],
              'count': 4,
            },
          ),
        ),
        "'Experimental sidebar' and 3 more changes are available for preview",
      );
    });

    test('a renamed topic is named by its current title', () {
      const sentTitle = {'topic_title': 'Image handling draft'};

      final reply = describe(CoreNotificationTypes.replied, data: sentTitle);
      expect(reply.subject, 'Better image handling');
      expect(line(reply), 'sam replied to Better image handling');
      expect(
        line(describe(CoreNotificationTypes.bookmarkReminder, data: sentTitle)),
        'Reminder: Better image handling',
      );
      expect(
        line(
          describe(CoreNotificationTypes.replied, title: '', data: sentTitle),
        ),
        'sam replied to Image handling draft',
        reason: 'without a topic on the envelope the sent title remains',
      );
    });

    test('a missing actor uses a safe subject', () {
      expect(
        line(describe(CoreNotificationTypes.replied, actor: null)),
        'Someone replied to Better image handling',
      );
    });
  });

  test('core icons match Discourse', () {
    expect(describe(CoreNotificationTypes.replied).icon, DIcons.reply);
    expect(describe(CoreNotificationTypes.liked).icon, DIcons.heart);
    expect(describe(CoreNotificationTypes.mentioned).icon, DIcons.at);
    expect(describe(CoreNotificationTypes.quoted).icon, DIcons.quoteRight);
    for (final type in [
      CoreNotificationTypes.posted,
      CoreNotificationTypes.watchingFirstPost,
      CoreNotificationTypes.watchingCategoryOrTag,
    ]) {
      expect(
        describe(type).icon,
        DIcons.discourseBellExclamation,
        reason: 'unexpected icon for ${type.wireName}',
      );
    }
    expect(
      describe(CoreNotificationTypes.grantedBadge).icon,
      DIcons.certificate,
    );
    expect(describe(CoreNotificationTypes.linked).icon, DIcons.link);
    expect(
      describe(CoreNotificationTypes.upcomingChangeAvailable).icon,
      DIcons.flask,
    );
    expect(
      describe(CoreNotificationTypes.upcomingChangeAutomaticallyPromoted).icon,
      DIcons.discourseFlaskCheck,
    );
  });

  test('every declared core type has exactly one decoder registration', () {
    expect(
      coreNotificationTypes.map((definition) => definition.wireType),
      CoreNotificationTypes.values,
    );
  });
}
