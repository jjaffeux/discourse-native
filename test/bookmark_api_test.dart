import 'dart:convert';

import 'package:discourse_native/src/data/discourse_account_api.dart';
import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/discourse_transport.dart';
import 'package:discourse_native/src/models/bookmark.dart';
import 'package:discourse_native/src/models/discourse_model_codec.dart';
import 'package:discourse_native/src/plugins/chat/chat_bookmark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final now = DateTime.utc(2026, 4, 15, 12);
  test(
    'bookmark updates preserve unchanged reminders and reject invalid edits',
    () async {
      final requests = <http.Request>[];
      final transport = DiscourseTransport.create(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            request.method == 'POST' ? '{"id":81}' : '{}',
            200,
          );
        }),
      );
      addTearDown(transport.close);
      final api = DiscourseAccountApi(
        transport,
        const DiscourseModelCodec.core(),
        clock: () => now,
      );
      for (final reminder in [
        now.subtract(const Duration(days: 1)),
        now,
        DateTime.utc(2036, 4, 15, 12, 0, 0, 0, 1),
      ]) {
        await api.updateBookmark(
          siteUrl: 'https://forum.example',
          apiKey: 'secret',
          bookmarkId: 81,
          name: 'Updated note',
          reminderAt: reminder.toLocal(),
          originalReminderAt: reminder,
          autoDeletePreference: BookmarkAutoDeletePreference.onOwnerReply,
        );
        expect(requests, hasLength(1));
        expect(requests.single.method, 'PUT');
        expect(jsonDecode(requests.single.body), {
          'name': 'Updated note',
          'reminder_at': reminder.toIso8601String(),
          'auto_delete_preference': 2,
        });
        await expectLater(
          api.updateBookmark(
            siteUrl: 'https://forum.example',
            apiKey: 'secret',
            bookmarkId: 81,
            name: List.filled(101, '🧵').join(),
            reminderAt: reminder,
            originalReminderAt: reminder,
            autoDeletePreference: BookmarkAutoDeletePreference.never,
          ),
          throwsA(
            isA<WriteException>().having((error) => error.errors, 'errors', [
              'Bookmark notes must be 100 characters or fewer.',
            ]),
          ),
        );
        expect(requests, hasLength(1));

        for (final create in [true, if (reminder == now) false]) {
          requests.clear();
          final write = create
              ? api.createBookmark(
                  siteUrl: 'https://forum.example',
                  apiKey: 'secret',
                  targetType: BookmarkTargetType.post,
                  targetId: 44,
                  reminderAt: reminder,
                )
              : api.updateBookmark(
                  siteUrl: 'https://forum.example',
                  apiKey: 'secret',
                  bookmarkId: 81,
                  reminderAt: reminder,
                  originalReminderAt: now.add(const Duration(days: 1)),
                  autoDeletePreference: BookmarkAutoDeletePreference.never,
                );
          await expectLater(
            write,
            throwsA(
              isA<WriteException>().having(
                (error) => error.failure,
                'failure',
                WriteFailure.validation,
              ),
            ),
          );
          expect(requests, isEmpty);
        }
      }
    },
  );

  test('bookmark facade forwards the stored reminder for note edits', () async {
    final requests = <http.Request>[];
    final api = DiscourseApi(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.close);
    final reminder = DateTime.utc(2000, 1, 1);
    await api.updateBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      bookmarkId: 81,
      name: 'Updated note',
      reminderAt: reminder,
      originalReminderAt: reminder.toLocal(),
      autoDeletePreference: BookmarkAutoDeletePreference.never,
    );
    expect(requests, hasLength(1));
    expect(jsonDecode(requests.single.body), {
      'name': 'Updated note',
      'reminder_at': reminder.toIso8601String(),
      'auto_delete_preference': 0,
    });
    await api.updateBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      bookmarkId: 81,
      originalReminderAt: reminder,
      autoDeletePreference: BookmarkAutoDeletePreference.never,
    );
    expect(jsonDecode(requests.last.body), {'auto_delete_preference': 0});
    final nextReminder = DateTime.now().toUtc().add(const Duration(days: 1));
    await api.updateBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      bookmarkId: 81,
      reminderAt: nextReminder,
      originalReminderAt: reminder,
      autoDeletePreference: BookmarkAutoDeletePreference.never,
    );
    expect(requests, hasLength(3));
    expect(
      (jsonDecode(requests.last.body) as Map)['reminder_at'],
      nextReminder.toIso8601String(),
    );
  });

  test('bookmark write preflight honors the UTC calendar boundary', () async {
    var clockTime = now;
    final requests = <http.Request>[];
    final transport = DiscourseTransport.create(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          request.method == 'POST' ? '{"id":81}' : '{}',
          200,
        );
      }),
    );
    addTearDown(transport.close);
    final api = DiscourseAccountApi(
      transport,
      const DiscourseModelCodec.core(),
      clock: () => clockTime,
    );
    final scenarios = [
      (
        label: 'leap-day exact boundary',
        checkUpdate: false,
        now: DateTime.utc(2024, 2, 29, 12, 30, 40, 123, 456),
        reminder: DateTime.utc(2034, 2, 28, 12, 30, 40, 123, 456),
        valid: true,
      ),
      (
        label: 'leap-day one microsecond beyond boundary',
        checkUpdate: true,
        now: DateTime.utc(2024, 2, 29, 12, 30, 40, 123, 456),
        reminder: DateTime.utc(2034, 2, 28, 12, 30, 40, 123, 457),
        valid: false,
      ),
      (
        label: 'leap-day normalized March 1',
        checkUpdate: false,
        now: DateTime.utc(2024, 2, 29, 12),
        reminder: DateTime.utc(2034, 3, 1, 12),
        valid: false,
      ),
      (
        label: 'ordinary exact boundary',
        checkUpdate: false,
        now: DateTime.utc(2026, 4, 15, 12),
        reminder: DateTime.utc(2036, 4, 15, 12),
        valid: true,
      ),
      (
        label: 'ordinary one microsecond beyond boundary',
        checkUpdate: false,
        now: DateTime.utc(2026, 4, 15, 12),
        reminder: DateTime.utc(2036, 4, 15, 12, 0, 0, 0, 1),
        valid: false,
      ),
      (
        label: 'offset reminder at exact UTC boundary',
        checkUpdate: true,
        now: DateTime.utc(2024, 2, 29, 12),
        reminder: DateTime.parse('2034-02-28T14:00:00+02:00'),
        valid: true,
      ),
    ];

    for (final create in [true, false]) {
      for (final scenario in scenarios) {
        // Creation covers the shared calendar validator; edits also pin
        // rejection and UTC serialization at their own boundary.
        if (!create && !scenario.checkUpdate) continue;
        clockTime = scenario.now;
        requests.clear();
        final reason = '${create ? 'create' : 'update'} at ${scenario.label}';
        final write = create
            ? api.createBookmark(
                siteUrl: 'https://forum.example',
                apiKey: 'secret',
                targetType: BookmarkTargetType.post,
                targetId: 44,
                reminderAt: scenario.reminder,
              )
            : api.updateBookmark(
                siteUrl: 'https://forum.example',
                apiKey: 'secret',
                bookmarkId: 81,
                reminderAt: scenario.reminder,
                autoDeletePreference:
                    BookmarkAutoDeletePreference.clearReminder,
              );
        if (scenario.valid) {
          await write;
          expect(requests, hasLength(1), reason: reason);
          expect(requests.single.method, create ? 'POST' : 'PUT');
          expect(requests.single.headers['User-Api-Key'], 'secret');
          final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
          expect(
            body['reminder_at'],
            scenario.reminder.toUtc().toIso8601String(),
          );
        } else {
          await expectLater(
            write,
            throwsA(
              isA<WriteException>()
                  .having(
                    (error) => error.failure,
                    'failure',
                    WriteFailure.validation,
                  )
                  .having((error) => error.errors, 'errors', [
                    'Bookmark reminders cannot be more than 10 years away.',
                  ]),
            ),
          );
          expect(requests, isEmpty, reason: reason);
        }
      }
    }
  });

  test('pinned reminder clear uses the core bulk operation', () async {
    final requests = <http.Request>[];
    final api = DiscourseApi(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('{"bookmark_ids":[81]}', 200);
      }),
    );
    addTearDown(api.close);
    await api.clearPinnedBookmarkReminder(
      siteUrl: 'https://meta.example',
      apiKey: 'key',
      bookmarkId: 81,
    );
    expect(requests.single.method, 'PUT');
    expect(requests.single.url.path, '/bookmarks/bulk.json');
    expect(jsonDecode(requests.single.body), {
      'bookmark_ids': [81],
      'operation': {'type': 'clear_reminder'},
    });
  });

  test('bookmark writes use core routes and UTC wire fields', () async {
    final requests = <http.Request>[];
    final api = DiscourseApi(
      client: MockClient((request) async {
        requests.add(request);
        return switch ((request.method, request.url.path)) {
          ('POST', '/bookmarks.json') => http.Response('{"id":81}', 200),
          ('DELETE', '/bookmarks/81.json') => http.Response(
            '{"topic_bookmarked":true}',
            200,
          ),
          _ => http.Response('{}', 200),
        };
      }),
    );

    final id = await api.createBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      targetType: BookmarkTargetType.post,
      targetId: 44,
      name: 'Read this',
      reminderAt: DateTime.parse('2030-01-02T04:04:05+01:00'),
      autoDeletePreference: BookmarkAutoDeletePreference.whenReminderSent,
    );
    await api.updateBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      bookmarkId: id,
      autoDeletePreference: BookmarkAutoDeletePreference.clearReminder,
    );
    final topicBookmarked = await api.deleteBookmark(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      bookmarkId: id,
      targetType: BookmarkTargetType.post,
    );
    await api.deleteTopicBookmarks(
      siteUrl: 'https://forum.example',
      apiKey: 'secret',
      topicId: 7,
    );

    expect(id, 81);
    expect(topicBookmarked, isTrue);
    expect(requests.map((request) => request.method), [
      'POST',
      'PUT',
      'DELETE',
      'PUT',
    ]);
    expect(requests.map((request) => request.url.path), [
      '/bookmarks.json',
      '/bookmarks/81.json',
      '/bookmarks/81.json',
      '/t/7/remove_bookmarks',
    ]);
    expect(requests.first.headers['User-Api-Key'], 'secret');
    expect(jsonDecode(requests.first.body), {
      'bookmarkable_id': 44,
      'bookmarkable_type': 'Post',
      'name': 'Read this',
      'reminder_at': '2030-01-02T03:04:05.000Z',
      'auto_delete_preference': 1,
    });
    expect(jsonDecode(requests[1].body), {'auto_delete_preference': 3});
  });

  test(
    'bookmark writes reject invalid local drafts before transport',
    () async {
      var requests = 0;
      final api = DiscourseApi(
        client: MockClient((_) async {
          requests++;
          return http.Response('{}', 200);
        }),
      );

      await expectLater(
        api.createBookmark(
          siteUrl: 'https://forum.example',
          apiKey: 'secret',
          targetType: BookmarkTargetType.topic,
          targetId: 0,
        ),
        throwsRangeError,
      );
      await expectLater(
        api.createBookmark(
          siteUrl: 'https://forum.example',
          apiKey: 'secret',
          targetType: BookmarkTargetType.topic,
          targetId: 7,
          name: List.filled(101, 'x').join(),
        ),
        throwsA(
          isA<WriteException>().having(
            (error) => error.failure,
            'failure',
            WriteFailure.validation,
          ),
        ),
      );
      await expectLater(
        api.updateBookmark(
          siteUrl: 'https://forum.example',
          apiKey: 'secret',
          bookmarkId: 1,
          reminderAt: DateTime.now().subtract(const Duration(minutes: 1)),
          autoDeletePreference: BookmarkAutoDeletePreference.never,
        ),
        throwsA(isA<WriteException>()),
      );
      await expectLater(
        api.updateBookmark(
          siteUrl: 'https://forum.example',
          apiKey: 'secret',
          bookmarkId: 1,
          reminderAt: DateTime.now().toUtc().add(const Duration(days: 3654)),
          autoDeletePreference: BookmarkAutoDeletePreference.never,
        ),
        throwsA(
          isA<WriteException>().having(
            (error) => error.failure,
            'failure',
            WriteFailure.validation,
          ),
        ),
      );
      expect(requests, 0);
    },
  );

  test('bookmark creation and update count Unicode scalar values', () async {
    final requests = <http.Request>[];
    final api = DiscourseApi(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          request.method == 'POST' ? '{"id":81}' : '{}',
          200,
        );
      }),
    );
    addTearDown(api.close);
    for (final create in [true, false]) {
      requests.clear();
      Future<void> write(String note) async {
        if (create) {
          await api.createBookmark(
            siteUrl: 'https://forum.example',
            apiKey: 'synthetic-key',
            targetType: BookmarkTargetType.post,
            targetId: 44,
            name: note,
          );
        } else {
          await api.updateBookmark(
            siteUrl: 'https://forum.example',
            apiKey: 'synthetic-key',
            bookmarkId: 81,
            name: note,
            autoDeletePreference: BookmarkAutoDeletePreference.never,
          );
        }
      }

      for (final note in [
        List.filled(100, '🧵').join(),
        List.filled(50, 'e\u0301').join(),
      ]) {
        await write(note);
        expect(
          (jsonDecode(requests.last.body) as Map<String, dynamic>)['name'],
          note,
        );
      }
      for (final note in [
        List.filled(101, '🧵').join(),
        List.filled(51, 'e\u0301').join(),
      ]) {
        await expectLater(
          write(note),
          throwsA(
            isA<WriteException>().having(
              (error) => error.failure,
              'failure',
              WriteFailure.validation,
            ),
          ),
        );
      }
      expect(requests, hasLength(2));
    }
  });

  test('a malformed delete success is ambiguous', () async {
    final api = DiscourseApi(
      client: MockClient((_) async => http.Response('{"success":true}', 200)),
    );

    await expectLater(
      api.deleteBookmark(
        siteUrl: 'https://forum.example',
        apiKey: 'secret',
        bookmarkId: 81,
        targetType: BookmarkTargetType.post,
      ),
      throwsA(
        isA<WriteException>().having(
          (error) => error.failure,
          'failure',
          WriteFailure.unreachable,
        ),
      ),
    );
  });

  test(
    'chat message creation uses its registered type and deletion needs no topic metadata',
    () async {
      final requests = <http.Request>[];
      final api = DiscourseApi(
        client: MockClient((request) async {
          requests.add(request);
          return request.method == 'POST'
              ? http.Response('{"id":91}', 200)
              : http.Response('{"success":"OK"}', 200);
        }),
      );

      final id = await api.createBookmark(
        siteUrl: 'https://forum.example',
        apiKey: 'secret',
        targetType: chatMessageBookmarkTarget,
        targetId: 42,
      );
      final topicBookmarked = await api.deleteBookmark(
        siteUrl: 'https://forum.example',
        apiKey: 'secret',
        bookmarkId: id,
        targetType: chatMessageBookmarkTarget,
      );

      expect(id, 91);
      expect(jsonDecode(requests.first.body), {
        'bookmarkable_id': 42,
        'bookmarkable_type': 'Chat::Message',
      });
      expect(topicBookmarked, isNull);
    },
  );
}
