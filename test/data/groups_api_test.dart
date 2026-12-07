import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/groups_api.dart';
import 'package:discourse_native/src/models/discourse_model_codec.dart';
import 'package:discourse_native/src/models/group.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const siteUrl = 'https://forum.example';

  group('directory, member, and topic reads', () {
    test(
      'directory is public and preserves each query dimension in both directions',
      () async {
        final transport = _RecordingTransport()
          ..getResponse = {
            'groups': [
              {'id': 1, 'name': 'team+ops', 'user_count': 3},
            ],
            'total_rows_groups': 1,
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        for (final (ascending, direction) in [
          (true, 'true'),
          (false, 'false'),
        ]) {
          transport.gets.clear();
          final directory = await api.directory(
            siteUrl: siteUrl,
            page: 2,
            filter: ' support ',
            type: 'my',
            order: 'user_count',
            ascending: ascending,
            username: 'sam',
          );

          final request = transport.gets.single;
          final directoryUri = Uri.parse(request.path);
          expect(directoryUri.path, '/groups.json');
          expect(directoryUri.queryParameters, {
            'page': '2',
            'filter': 'support',
            'type': 'my',
            'order': 'user_count',
            'asc': direction,
            'username': 'sam',
          });
          expect(request.apiKey, isNull);
          expect(directory.groups.single.name, 'team+ops');
        }
      },
    );

    test('detail encodes the group name and decodes visible groups', () async {
      final transport = _RecordingTransport()
        ..getResponse = {
          'group': {'id': 1, 'name': 'team+ops'},
          'extras': {
            'visible_group_names': ['team+ops'],
          },
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      final detail = await api.detail(
        siteUrl: siteUrl,
        groupName: 'team+ops',
        apiKey: 'secret',
      );

      expect(transport.gets.single.path, '/groups/team%2Bops.json');
      expect(detail.visibleGroupNames, ['team+ops']);
    });

    test(
      'members preserve every paging, ordering, and filter query in both directions',
      () async {
        final transport = _RecordingTransport()
          ..getResponse = {
            'members': [
              {'id': 2, 'username': 'sam'},
            ],
            'owners': <Map<String, Object?>>[],
            'meta': {'total': 1, 'limit': 25, 'offset': 50},
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        for (final (ascending, direction) in [
          (true, 'true'),
          (false, 'false'),
        ]) {
          transport.gets.clear();
          final members = await api.members(
            siteUrl: siteUrl,
            apiKey: 'secret',
            groupName: 'support',
            offset: 50,
            limit: 25,
            order: 'last_seen_at',
            ascending: ascending,
            filter: ' Sam ',
            includeCustomFields: true,
          );

          expect(Uri.parse(transport.gets.single.path).queryParameters, {
            'offset': '50',
            'limit': '25',
            'order': 'last_seen_at',
            'asc': direction,
            'filter': 'Sam',
            'include_custom_fields': 'true',
          });
          expect(members.members.single.username, 'sam');
        }
      },
    );

    test(
      'requesters set the discriminator and decode reasons in both directions',
      () async {
        final transport = _RecordingTransport()
          ..getResponse = {
            'members': [
              {'id': 3, 'username': 'lee', 'reason': 'Please'},
            ],
            'meta': {'total': 1, 'limit': 50, 'offset': 0},
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        for (final (ascending, direction) in [
          (true, 'true'),
          (false, 'false'),
        ]) {
          transport.gets.clear();
          final requesters = await api.requesters(
            siteUrl: siteUrl,
            apiKey: 'secret',
            groupName: 'support',
            ascending: ascending,
          );

          expect(Uri.parse(transport.gets.single.path).queryParameters, {
            'requesters': 'true',
            'offset': '0',
            'limit': '50',
            'asc': direction,
          });
          expect(requesters.requesters.single.reason, 'Please');
        }
      },
    );

    test('mentions maps its cursor and category filter exactly', () async {
      final transport = _RecordingTransport()
        ..getResponse = {
          'posts': [
            {
              'id': 5,
              'topic_id': 6,
              'post_number': 1,
              'topic_title': 'Hello',
              'topic_slug': 'hello',
              'excerpt': 'Body',
            },
          ],
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      final activity = await api.mentions(
        siteUrl: siteUrl,
        groupName: 'support',
        beforePostId: 42,
        categoryId: 4,
      );

      final activityUri = Uri.parse(transport.gets.single.path);
      expect(activityUri.path, '/groups/support/mentions.json');
      expect(activityUri.queryParameters, {
        'before_post_id': '42',
        'category_id': '4',
      });
      expect(activity.posts.single.id, 5);
    });

    test('logs maps every administrative filter exactly', () async {
      final transport = _RecordingTransport()
        ..getResponse = {
          'logs': [
            {'action': 'add_user_to_group'},
          ],
          'all_loaded': true,
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      final logs = await api.logs(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupName: 'support',
        offset: 25,
        action: 'add_user_to_group',
        actingUsername: 'admin',
        targetUsername: 'sam',
        subject: 'Support',
      );

      expect(Uri.parse(transport.gets.single.path).queryParameters, {
        'offset': '25',
        'filters[action]': 'add_user_to_group',
        'filters[acting_username]': 'admin',
        'filters[target_username]': 'sam',
        'filters[subject]': 'Support',
      });
      expect(logs.logs.single.action, 'add_user_to_group');
    });

    test(
      'topics encodes the group name and decodes through the model codec',
      () async {
        final transport = _RecordingTransport()
          ..getResponse = {
            'topic_list': {
              'topics': [
                {'id': 8, 'title': 'Team topic', 'slug': 'team-topic'},
              ],
            },
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        final topics = await api.topics(
          siteUrl: siteUrl,
          groupName: 'team+ops',
        );

        expect(transport.gets.single.path, '/topics/groups/team%2Bops.json');
        expect(topics.topics.single.id, 8);
      },
    );

    test('messages encodes its group and archived mailbox path', () async {
      final transport = _RecordingTransport()
        ..getResponse = {
          'topic_list': {'topics': <Map<String, Object?>>[]},
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.messages(
        siteUrl: siteUrl,
        apiKey: 'secret',
        username: 'sam',
        groupName: 'team+ops',
        archived: true,
      );

      expect(
        transport.gets.single.path,
        '/topics/private-messages-group/sam/team%2Bops/archive.json',
      );
    });

    test('topic-page cursors stay on the forum origin', () async {
      final transport = _RecordingTransport()
        ..getResponse = {
          'topic_list': {'topics': <Map<String, Object?>>[]},
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.topicPage(
        siteUrl: siteUrl,
        path: '/topics/groups/team+ops?page=1',
      );

      expect(transport.gets.single.path, '/topics/groups/team+ops.json?page=1');
      expect(
        () => api.topicPage(
          siteUrl: siteUrl,
          path: 'https://outside.example/topics.json',
        ),
        throwsArgumentError,
      );
    });

    test('permissions use the bare-array transport at the JSON path', () async {
      final transport = _RecordingTransport()
        ..listResponse = [
          {
            'permission_type': 1,
            'category': {'id': 4, 'name': 'Help', 'color': '0088CC'},
          },
        ];
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      final permissions = await api.permissions(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupName: 'support',
      );

      expect(transport.listGets.single.path, '/g/support/permissions.json');
      expect(permissions.single.type, GroupPermissionType.full);
      expect(permissions.single.category.name, 'Help');
    });

    for (final (visitor, apiKey) in [
      ('anonymous', null),
      ('authenticated', 'secret'),
    ]) {
      test('empty permissions load over HTTP for $visitor visitors', () async {
        final requests = <http.Request>[];
        final transport = DiscourseApi(
          client: MockClient((request) async {
            requests.add(request);
            // Core's check_xhr only allows JSON or AJAX GETs.
            return http.Response(
              request.url.path == '/g/support/permissions.json' ? '[]' : '',
              200,
            );
          }),
        );
        addTearDown(transport.close);
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        final permissions = await api.permissions(
          siteUrl: siteUrl,
          apiKey: apiKey,
          groupName: 'support',
        );

        expect(permissions, isEmpty);
        expect(requests.map((request) => (request.method, request.url)), [
          ('GET', Uri.parse('$siteUrl/g/support/permissions.json')),
        ]);
      });
    }
  });

  group('membership mutations', () {
    test('join and leave use the core group routes', () async {
      final transport = _RecordingTransport();
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.join(siteUrl: siteUrl, apiKey: 'secret', groupId: 7);
      await api.leave(siteUrl: siteUrl, apiKey: 'secret', groupId: 7);

      expect(transport.writes.map((write) => (write.method, write.path)), [
        ('PUT', '/groups/7/join.json'),
        ('DELETE', '/groups/7/leave.json'),
      ]);
      expect(transport.writes.map((write) => write.body), [
        <String, Object?>{},
        <String, Object?>{},
      ]);
    });

    test(
      'membership request preserves its reason and returns its route',
      () async {
        final transport = _RecordingTransport()
          ..writeResponse = {'relative_url': '/g/support/requests'};
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        final requestUrl = await api.requestMembership(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupName: 'support',
          reason: ' I can help ',
        );

        expect(requestUrl, '/g/support/requests');
        expect(transport.writes.single.body, {'reason': ' I can help '});
      },
    );

    test('notification level sends the selected level and user', () async {
      final transport = _RecordingTransport();
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.setNotificationLevel(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupName: 'support',
        notificationLevel: 3,
        userId: 2,
      );

      expect(transport.writes.single.body, {
        'notification_level': 3,
        'user_id': 2,
      });
    });

    test('member writes normalize additions and encode removal IDs', () async {
      final transport = _RecordingTransport()
        ..writeResponse = {
          'usernames': ['sam'],
          'emails': ['lee@example.com'],
          'skipped_usernames': ['missing'],
        };
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      final added = await api.addMembers(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupId: 7,
        usernames: const [' sam '],
        emails: const [' lee@example.com '],
        notifyUsers: false,
        skipEmail: true,
      );
      await api.removeMembers(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupId: 7,
        userIds: const [2, 3],
      );

      expect(added.usernames, ['sam']);
      expect(transport.writes.first.body, {
        'usernames': 'sam',
        'emails': 'lee@example.com',
        'notify_users': false,
        'skip_email': 'true',
      });
      expect(transport.writes.last.body, {'user_ids': '2,3'});
    });

    test('membership-request refusal sends the target user', () async {
      final transport = _RecordingTransport();
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.handleMembershipRequest(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupId: 7,
        userId: 4,
        accept: false,
      );

      expect(transport.writes.single.body, {'user_id': 4});
    });

    test(
      'group invitations support both email delivery and one-use links',
      () async {
        final transport = _RecordingTransport();
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        transport.writeResponse = {
          'id': 42,
          'email': 'lee@example.com',
          'expires_at': '2026-09-01T12:00:00.000Z',
        };
        final emailed = await api.createInvite(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          email: ' lee@example.com ',
          customMessage: ' Welcome ',
          expiresAt: DateTime.utc(2026, 9, 1, 12),
        );

        transport.writeResponse = {'id': 43, 'link': '/invites/abc'};
        final linked = await api.createInvite(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
        );

        expect(emailed.email, 'lee@example.com');
        expect(transport.writes.first.path, '/invites.json');
        expect(transport.writes.first.method, 'POST');
        expect(transport.writes.first.body, {
          'group_ids': '7',
          'email': 'lee@example.com',
          'custom_message': 'Welcome',
          'expires_at': '2026-09-01T12:00:00.000Z',
        });
        expect(linked.link, '/invites/abc');
        expect(transport.writes.last.body, {
          'group_ids': '7',
          'max_redemptions_allowed': 1,
        });
      },
    );

    for (final (description, message) in [
      ('1000 ASCII characters', 'a' * 1000),
      ('1000 astral characters', '😀' * 1000),
      ('1000 combining characters', 'e\u0301' * 500),
      (
        'multiline formatting',
        'Welcome!\n\n  Keep this indentation.\nThank you.',
      ),
    ]) {
      test('invitation preserves $description', () async {
        final transport = _RecordingTransport()
          ..writeResponse = {'id': 42, 'email': 'lee@example.com'};
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        await api.createInvite(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          email: 'lee@example.com',
          customMessage: ' $message ',
        );

        expect(transport.writes.single.body['custom_message'], message);
      });
    }

    for (final (description, message) in [
      ('ASCII', 'a' * 1001),
      ('astral', '😀' * 1001),
      ('combining', '${'e\u0301' * 500}e'),
      ('large input', 'a' * 100000),
    ]) {
      test(
        'invitation rejects overlimit $description messages locally',
        () async {
          final transport = _RecordingTransport();
          final api = GroupsApi(transport, const DiscourseModelCodec.core());

          await expectLater(
            api.createInvite(
              siteUrl: siteUrl,
              apiKey: 'secret',
              groupId: 7,
              email: 'lee@example.com',
              customMessage: message,
            ),
            throwsA(
              isA<ArgumentError>().having(
                (error) => error.message,
                'message',
                'Must be at most 1000 characters.',
              ),
            ),
          );
          expect(transport.writes, isEmpty);
        },
      );
    }

    test(
      'invitation omits blank messages and supports long link messages',
      () async {
        final transport = _RecordingTransport()
          ..writeResponse = {'id': 42, 'link': '/invites/abc'};
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        await api.createInvite(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          customMessage: ' \n\t ',
        );
        expect(transport.writes.single.body, {
          'group_ids': '7',
          'max_redemptions_allowed': 1,
        });

        final message = '😀' * 1000;
        final invite = await api.createInvite(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          customMessage: message,
        );
        expect(invite.link, '/invites/abc');
        expect(transport.writes.last.body, {
          'group_ids': '7',
          'max_redemptions_allowed': 1,
          'custom_message': message,
        });
      },
    );

    test(
      'validates group inputs without relaxing invite or query limits',
      () async {
        final transport = _RecordingTransport();
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        await expectLater(
          () => api.detail(siteUrl: siteUrl, groupName: '../admin'),
          throwsArgumentError,
        );
        await expectLater(
          () =>
              api.members(siteUrl: siteUrl, groupName: 'support', limit: 1001),
          throwsRangeError,
        );
        await expectLater(
          () => api.requestMembership(
            siteUrl: siteUrl,
            apiKey: 'secret',
            groupName: 'support',
            reason: ' ',
          ),
          throwsArgumentError,
        );

        await expectLater(
          api.createInvite(
            siteUrl: siteUrl,
            apiKey: 'secret',
            groupId: 7,
            email: 'a' * 256,
            customMessage: 'a' * 1000,
          ),
          throwsArgumentError,
        );
        await expectLater(
          api.directory(siteUrl: siteUrl, filter: 'a' * 256),
          throwsArgumentError,
        );
        expect(transport.writes, isEmpty);
        expect(transport.gets, isEmpty);
        expect(transport.listGets, isEmpty);
      },
    );
  });

  group('administrative mutations', () {
    test(
      'owner and primary-group writes use their exact admin contracts',
      () async {
        final transport = _RecordingTransport();
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        await api.addOwners(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          usernames: const ['sam'],
        );
        await api.removeOwners(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          usernames: const ['sam'],
        );
        await api.setPrimaryGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          usernames: const ['sam'],
          primary: false,
        );

        expect(transport.writes.map((write) => (write.method, write.path)), [
          ('PUT', '/groups/7/owners.json'),
          ('DELETE', '/admin/groups/7/owners.json'),
          ('PUT', '/admin/groups/7/primary.json'),
        ]);
        expect(transport.writes.map((write) => write.body), [
          <String, Object?>{'usernames': 'sam'},
          <String, Object?>{
            'group': {'usernames': 'sam'},
          },
          <String, Object?>{
            'group': {'usernames': 'sam'},
            'primary': 'false',
          },
        ]);
      },
    );

    test(
      'create and update send group values and decode their responses',
      () async {
        final transport = _RecordingTransport()
          ..writeResponse = {
            'basic_group': {'id': 8, 'name': 'new-group'},
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        final created = await api.createGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          values: const {'name': 'new-group'},
        );
        transport.writeResponse = {
          'group': {'id': 7, 'name': 'support', 'full_name': 'Support Team'},
        };
        final updated = await api.updateGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          values: const {'full_name': 'Support Team'},
          updateExistingUsers: true,
        );

        expect(created.name, 'new-group');
        expect(updated.returnedGroup?.fullName, 'Support Team');
        expect(updated.groupId, 7);
        expect(transport.writes.first.path, '/admin/groups.json');
        expect(transport.writes.first.body, {
          'group': {'name': 'new-group'},
        });
        expect(transport.writes.last.path, '/groups/7.json');
        expect(transport.writes.last.body, {
          'group': {'full_name': 'Support Team'},
          'update_existing_users': 'true',
        });
      },
    );

    test('update says no to existing users in a form core reads', () async {
      final transport = _RecordingTransport()
        ..writeResponse = {'success': 'OK'};
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      for (final answer in [false, null]) {
        await api.updateGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          values: const {'default_notification_level': 2},
          updateExistingUsers: answer,
        );
      }

      // Core takes a JSON false for a missing answer and asks again.
      expect(transport.writes.map((write) => write.body), [
        {
          'group': {'default_notification_level': 2},
          'update_existing_users': 'false',
        },
        {
          'group': {'default_notification_level': 2},
        },
      ]);
    });

    test(
      'real success-only response is an acknowledgment and ID show is canonical',
      () async {
        final requests = <http.Request>[];
        final transport = DiscourseApi(
          client: MockClient((request) async {
            requests.add(request);
            if (request.method == 'PUT') {
              return http.Response('{"success":"OK"}', 200);
            }
            return http.Response(
              '{"group":{"id":7,"name":"canonical"},'
              '"extras":{"visible_group_names":["staff"]}}',
              200,
            );
          }),
        );
        final api = GroupsApi(transport, const DiscourseModelCodec.core());
        final acknowledgment = await api.updateGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          clientId: 'client',
          groupId: 7,
          values: const {'name': ' requested '},
        );
        expect(acknowledgment.groupId, 7);
        expect(acknowledgment.returnedGroup, isNull);
        final detail = await api.detailById(
          siteUrl: siteUrl,
          apiKey: 'secret',
          clientId: 'client',
          groupId: 7,
        );
        expect(detail.group.name, 'canonical');
        expect(detail.visibleGroupNames, ['staff']);
        expect(requests.map((request) => request.url.path), [
          '/groups/7.json',
          '/groups/by-id/7.json',
        ]);
        for (final request in requests) {
          expect(request.headers['User-Api-Key'], 'secret');
          expect(request.headers['User-Api-Client-Id'], 'client');
        }
      },
    );

    test(
      'malformed group acknowledgments and identities fail decoding',
      () async {
        for (final response in <Map<String, dynamic>>[
          {},
          {'success': 'not-OK'},
          {
            'group': {'id': 8, 'name': 'other'},
          },
          {
            'group': {'id': 7, 'name': '../unsafe'},
          },
          {
            'group': {'id': 7, 'name': ''},
          },
        ]) {
          final transport = _RecordingTransport()..writeResponse = response;
          final api = GroupsApi(transport, const DiscourseModelCodec.core());
          await expectLater(
            api.updateGroup(
              siteUrl: siteUrl,
              apiKey: 'secret',
              groupId: 7,
              values: const {},
            ),
            throwsFormatException,
          );
          // Detail does not interpret acknowledgment flags.
          if (!response.containsKey('success')) {
            final transport = _RecordingTransport()..getResponse = response;
            final api = GroupsApi(transport, const DiscourseModelCodec.core());
            await expectLater(
              api.detailById(siteUrl: siteUrl, apiKey: 'secret', groupId: 7),
              throwsFormatException,
            );
          }
        }
      },
    );

    test(
      'explicit acknowledgment ignores an unusable optional group identity',
      () async {
        final transport = _RecordingTransport()
          ..writeResponse = {
            'success': 'OK',
            'group': {'id': 8, 'name': 'other'},
          };
        final api = GroupsApi(transport, const DiscourseModelCodec.core());
        final acknowledgment = await api.updateGroup(
          siteUrl: siteUrl,
          apiKey: 'secret',
          groupId: 7,
          values: const {},
        );
        expect(acknowledgment.groupId, 7);
        expect(acknowledgment.returnedGroup, isNull);
        await expectLater(
          api.detailById(siteUrl: siteUrl, groupId: 0),
          throwsRangeError,
        );
        expect(transport.gets, isEmpty);
      },
    );

    test('SMTP check sends every connection field', () async {
      final transport = _RecordingTransport();
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.testSmtpSettings(
        siteUrl: siteUrl,
        apiKey: 'secret',
        groupId: 7,
        smtpServer: 'smtp.example.com',
        smtpPort: 587,
        smtpSslMode: 1,
        emailUsername: 'group@example.com',
        emailPassword: 'secret',
        emailFromAlias: 'support',
      );

      expect(
        transport.writes.single.path,
        '/groups/7/test_email_settings.json',
      );
      expect(transport.writes.single.body, {
        'smtp_server': 'smtp.example.com',
        'smtp_port': 587,
        'smtp_ssl_mode': 1,
        'email_username': 'group@example.com',
        'email_password': 'secret',
        'email_from_alias': 'support',
      });
    });

    test(
      'automatic membership count trims domains and decodes the count',
      () async {
        final transport = _RecordingTransport()
          ..writeResponse = {'user_count': 12};
        final api = GroupsApi(transport, const DiscourseModelCodec.core());

        final count = await api.automaticMembershipCount(
          siteUrl: siteUrl,
          apiKey: 'secret',
          emailDomains: ' example.com ',
        );

        expect(count, 12);
        expect(
          transport.writes.single.path,
          '/admin/groups/automatic_membership_count.json',
        );
        expect(transport.writes.single.body, {
          'automatic_membership_email_domains': 'example.com',
        });
      },
    );

    test('delete uses the exact administrative group route', () async {
      final transport = _RecordingTransport();
      final api = GroupsApi(transport, const DiscourseModelCodec.core());

      await api.deleteGroup(siteUrl: siteUrl, apiKey: 'secret', groupId: 7);

      final write = transport.writes.single;
      expect((write.method, write.path), ('DELETE', '/admin/groups/7.json'));
      expect(write.body, isEmpty);
    });
  });
}

final class _RecordingTransport
    implements PluginApiTransport, PluginJsonListTransport {
  Map<String, dynamic> getResponse = const {};
  List<Map<String, dynamic>> listResponse = const [];
  Map<String, dynamic> writeResponse = const {};
  final List<({String path, String? apiKey})> gets = [];
  final List<({String path, String? apiKey})> listGets = [];
  final List<({String method, String path, Map<String, Object?> body})> writes =
      [];

  @override
  Future<Map<String, dynamic>> pluginGetJson({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) async {
    gets.add((path: path, apiKey: apiKey));
    return getResponse;
  }

  @override
  Future<List<Map<String, dynamic>>> pluginGetJsonList({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) async {
    listGets.add((path: path, apiKey: apiKey));
    return listResponse;
  }

  @override
  Future<Map<String, dynamic>> pluginWriteJson({
    required String siteUrl,
    required String path,
    required String method,
    required String apiKey,
    required Map<String, Object?> body,
    String? clientId,
  }) async {
    writes.add((method: method, path: path, body: body));
    return writeResponse;
  }
}
