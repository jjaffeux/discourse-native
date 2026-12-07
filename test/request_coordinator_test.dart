import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:discourse_native/src/data/discourse_request_coordinator.dart';
import 'package:discourse_native/src/data/media_request_coordinator.dart';
import 'package:discourse_native/src/data/origin_cooldown.dart';
import 'package:discourse_native/src/data/request_intent.dart';
import 'package:fake_async/fake_async.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/manual_scheduler.dart';

void main() {
  test('GET identity keys do not inherit mutable domain hash codes', () {
    final session = _MutableIdentity();
    final authentication = _MutableIdentity();
    DiscourseGetRequestKey key() => DiscourseGetRequestKey(
      Uri.parse('https://forum.example/topic.json'),
      headers: const {'User-Api-Key': 'key'},
      timeout: const Duration(seconds: 10),
      maxResponseBytes: 100,
      session: session,
      authentication: authentication,
    );
    final original = key();
    final requests = {original: 'in flight'};
    session.revision++;
    authentication.revision++;
    final successor = key();
    expect(successor, original);
    expect(requests[successor], 'in flight');
  });

  test(
    'full safe GET backlog promotes only the joined exchange and preserves zones',
    () async {
      final coordinator = DiscourseRequestCoordinator(
        maxConcurrentPerOrigin: 1,
        maxQueuedPerOrigin: 3,
      );
      addTearDown(coordinator.close);
      final origin = Uri.parse('https://forum.example');
      final blocker = Completer<http.Response>();
      final active = coordinator.run(
        origin.resolve('/active'),
        () => blocker.future,
      );
      final order = <String>[];
      final source = RequestIntent.background();
      final zoneKey = Object();
      Future<http.Response> send(String name, {DiscourseGetRequestKey? key}) =>
          coordinator.run(origin.resolve('/$name'), () async {
            order.add('$name:${Zone.current[zoneKey]}');
            return http.Response(name, 200);
          }, coalesce: key);
      final key = DiscourseGetRequestKey(
        origin.resolve('/shared'),
        headers: const {'user-api-key': 'secret'},
        timeout: const Duration(seconds: 10),
        maxResponseBytes: 100,
      );
      final sibling = source.run(() => send('sibling'));
      final original = runZoned(
        () => source.run(() => send('shared', key: key)),
        zoneValues: {zoneKey: 'sender'},
      );
      final navigation = send('navigation');
      final joined = runZoned(() async {
        final result = await send('shared', key: key);
        expect(Zone.current[zoneKey], 'waiter');
        return result;
      }, zoneValues: {zoneKey: 'waiter'});
      expect(source.isInteractive, isFalse);
      expect(order, isEmpty);
      blocker.complete(http.Response('active', 200));
      await Future.wait([active, sibling, original, navigation, joined]);
      expect(order, ['shared:sender', 'navigation:null', 'sibling:null']);
      expect(await joined, same(await original));
    },
  );

  test('a joined background source can promote after joining', () async {
    final coordinator = DiscourseRequestCoordinator(maxConcurrentPerOrigin: 1);
    addTearDown(coordinator.close);
    final origin = Uri.parse('https://forum.example');
    final blocker = Completer<http.Response>();
    final active = coordinator.run(origin, () => blocker.future);
    final order = <String>[];
    final source = RequestIntent.background();
    final joiningSource = RequestIntent.background();
    final key = DiscourseGetRequestKey(
      origin.resolve('/shared'),
      headers: const {},
      timeout: const Duration(seconds: 10),
      maxResponseBytes: 100,
    );
    Future<http.Response> send(String name, {DiscourseGetRequestKey? key}) =>
        coordinator.run(origin.resolve('/$name'), () async {
          order.add(name);
          return http.Response(name, 200);
        }, coalesce: key);
    final sibling = source.run(() => send('sibling'));
    final original = source.run(() => send('shared', key: key));
    final joined = joiningSource.run(() => send('shared', key: key));
    joiningSource.promote();
    blocker.complete(http.Response('', 200));
    await Future.wait([active, sibling, original, joined]);
    expect(order, ['shared', 'sibling']);
    expect(source.isInteractive, isFalse);
  });

  const cooldownCases = [
    (
      name: 'without a Date header',
      headers: {'retry-after': 'Mon, 24 Aug 2026 12:00:30 GMT'},
      clockSkew: Duration.zero,
    ),
    (
      name: 'with the device clock 5 minutes ahead',
      headers: {
        'date': 'Mon, 24 Aug 2026 12:00:00 GMT',
        'retry-after': 'Mon, 24 Aug 2026 12:00:30 GMT',
      },
      clockSkew: Duration(minutes: 5),
    ),
    (
      name: 'with the device clock 5 minutes behind',
      headers: {
        'date': 'Mon, 24 Aug 2026 12:00:00 GMT',
        'retry-after': 'Mon, 24 Aug 2026 12:00:30 GMT',
      },
      clockSkew: Duration(minutes: -5),
    ),
    (
      name: 'with an invalid Date header',
      headers: {
        'date': 'not a date',
        'retry-after': 'Mon, 24 Aug 2026 12:00:30 GMT',
      },
      clockSkew: Duration.zero,
    ),
    (
      name: 'with numeric Retry-After and a skewed Date header',
      headers: {'date': 'Mon, 24 Aug 2026 12:00:00 GMT', 'retry-after': '30'},
      clockSkew: Duration(minutes: 5),
    ),
  ];

  group('MediaRequestCoordinator', () {
    test('a zero Retry-After preserves already queued work', () async {
      final scheduler = ManualScheduler();
      final coordinator = MediaRequestCoordinator(
        maxConcurrentPerOrigin: 1,
        cooldownFactory: () => OriginCooldown(
          clock: scheduler.now,
          timerFactory: scheduler.createTimer,
        ),
      );
      addTearDown(coordinator.close);
      final origin = Uri.parse('https://media.example');

      final active = await coordinator.acquire(origin.resolve('/active'));
      var queuedWasGranted = false;
      final queued = coordinator.acquire(origin.resolve('/queued')).then((
        lease,
      ) {
        queuedWasGranted = true;
        return lease;
      });

      active.rateLimited({'retry-after': '0'});
      expect(scheduler.activeTimerCount, 0);
      expect(queuedWasGranted, isFalse);

      active.release();
      final queuedLease = await queued;
      expect(queuedWasGranted, isTrue);
      queuedLease.release();
    });

    test('cooldown expiry follows the injected monotonic clock', () async {
      final scheduler = ManualScheduler();
      final coordinator = MediaRequestCoordinator(
        defaultRateLimitCooldown: const Duration(minutes: 1),
        cooldownFactory: () => OriginCooldown(
          clock: scheduler.now,
          timerFactory: scheduler.createTimer,
        ),
      );
      addTearDown(coordinator.close);
      final url = Uri.parse('https://media.example/avatar.png');

      final active = await coordinator.acquire(url);
      active.rateLimited(const {});
      active.release();

      await expectLater(
        coordinator.acquire(url),
        throwsA(
          isA<MediaOriginRateLimitedException>().having(
            (error) => error.retryAfter,
            'retryAfter',
            const Duration(minutes: 1),
          ),
        ),
      );
      scheduler.advance(const Duration(seconds: 59));
      await expectLater(
        coordinator.acquire(url),
        throwsA(
          isA<MediaOriginRateLimitedException>().having(
            (error) => error.retryAfter,
            'retryAfter',
            const Duration(seconds: 1),
          ),
        ),
      );

      scheduler.advance(const Duration(seconds: 1));
      expect(scheduler.activeTimerCount, 0);
      final afterCooldown = await coordinator.acquire(url);
      afterCooldown.release();
    });

    test(
      'media cooldown pauses the originating and related requests',
      () async {
        for (final scenario in cooldownCases) {
          final scheduler = ManualScheduler();
          var now = DateTime.utc(2026, 8, 24, 12).add(scenario.clockSkew);
          final coordinator = MediaRequestCoordinator(
            clock: () => now,
            cooldownFactory: () => OriginCooldown(
              clock: scheduler.now,
              timerFactory: scheduler.createTimer,
            ),
          );
          addTearDown(coordinator.close);
          final cdn = Uri.parse('https://cdn.example/avatar.png');
          final forum = Uri.parse('https://forum.example/users/1');
          final active = await coordinator.acquire(cdn, relatedUrl: forum);

          active.rateLimited(scenario.headers);
          active.release();

          now = now.add(const Duration(days: 1));
          for (final url in [cdn, forum]) {
            await expectLater(
              coordinator.acquire(url),
              throwsA(
                isA<MediaOriginRateLimitedException>()
                    .having((error) => error.origin, 'origin', url.origin)
                    .having(
                      (error) => error.retryAfter,
                      'retryAfter',
                      const Duration(seconds: 30),
                    ),
              ),
            );
          }

          now = now.subtract(const Duration(days: 2));
          scheduler.advance(const Duration(seconds: 30));
          for (final url in [cdn, forum]) {
            final afterCooldown = await coordinator.acquire(url);
            afterCooldown.release();
          }
          expect(scheduler.activeTimerCount, 0, reason: scenario.name);
        }
      },
    );

    test('close rejects queued work and makes an active lease inert', () async {
      final scheduler = ManualScheduler();
      final coordinator = MediaRequestCoordinator(
        maxConcurrentPerOrigin: 1,
        cooldownFactory: () => OriginCooldown(
          clock: scheduler.now,
          timerFactory: scheduler.createTimer,
        ),
      );
      final origin = Uri.parse('https://media.example');
      final active = await coordinator.acquire(origin.resolve('/active'));
      final queued = coordinator.acquire(origin.resolve('/queued'));
      final queuedRejection = expectLater(queued, throwsA(isA<StateError>()));

      coordinator.close();
      await queuedRejection;
      active.rateLimited({'retry-after': '3600'});
      active.release();

      expect(scheduler.activeTimerCount, 0);
      await expectLater(
        coordinator.acquire(origin.resolve('/later')),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('DiscourseRequestCoordinator', () {
    test('only a successful answer is announced for its origin', () async {
      final coordinator = DiscourseRequestCoordinator();
      addTearDown(coordinator.close);
      final answered = <String>[];
      final detach = coordinator.onOriginSuccess(answered.add);
      coordinator.onOriginSuccess((_) => throw StateError('observer'));
      Future<http.Response> send(String url, int status) => coordinator.run(
        Uri.parse(url),
        () async => http.Response('', status),
      );

      expect((await send('https://one.example/a', 200)).statusCode, 200);
      await send('https://one.example/b', 500);
      await send('https://one.example/c', 404);
      await expectLater(
        coordinator.run(
          Uri.parse('https://one.example/d'),
          () => throw const SocketException('offline'),
        ),
        throwsA(isA<SocketException>()),
      );
      await send('https://two.example/sub/e', 204);
      expect(answered, ['https://one.example', 'https://two.example']);

      detach();
      await send('https://one.example/f', 200);
      expect(answered, hasLength(2));
    });

    test(
      'shares immutable headers regardless of name case and order',
      () async {
        final coordinator = DiscourseRequestCoordinator();
        addTearDown(coordinator.close);
        final url = Uri.https('forum.example', '/site.json');
        final response = Completer<http.Response>();
        var sends = 0;

        Future<http.Response> read(Map<String, String> headers) =>
            coordinator.run(
              url,
              () {
                sends++;
                return response.future;
              },
              coalesce: DiscourseGetRequestKey(
                url,
                headers: headers,
                timeout: const Duration(seconds: 10),
                maxResponseBytes: 1024,
              ),
            );

        final headers = {
          'Accept': 'application/json',
          'User-Api-Key': 'secret',
        };
        final first = read(headers);
        headers['Accept'] = 'text/html';
        final repeated = read({
          'user-api-key': 'secret',
          'accept': 'application/json',
        });
        final buffered = http.Response('{}', 200);
        response.complete(buffered);

        expect(await first, same(buffered));
        expect(await repeated, same(buffered));
        expect(sends, 1);
        await read({'Accept': 'application/json', 'User-Api-Key': 'secret'});
        expect(sends, 2);
      },
    );

    test('queued API requests honor each rate-limit cooldown', () async {
      for (final scenario in cooldownCases) {
        final scheduler = ManualScheduler();
        var now = DateTime.utc(2026, 8, 24, 12).add(scenario.clockSkew);
        final coordinator = DiscourseRequestCoordinator(
          clock: () => now,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.close);
        final origin = Uri.parse('https://forum.example');
        await coordinator.run(
          origin,
          () async => http.Response(
            '{"extras":{"wait_seconds":42}}',
            429,
            headers: scenario.headers,
          ),
        );
        var sent = false;
        final queued = coordinator.run(origin.resolve('/queued'), () async {
          sent = true;
          return http.Response('{}', 200);
        });

        now = now.add(const Duration(days: 1));
        scheduler.advance(const Duration(seconds: 29));
        expect(sent, isFalse);
        now = now.subtract(const Duration(days: 2));
        scheduler.advance(const Duration(seconds: 1));
        expect(sent, isTrue);
        expect((await queued).statusCode, 200);
        expect(scheduler.activeTimerCount, 0, reason: scenario.name);
      }
    });

    for (final refusal in [
      (
        name: 'an exhausted daily like allowance',
        // ApplicationController's rendering of PostAction's one-day
        // `create_like` limiter, which names no request-wide error code.
        headers: {'retry-after': '68400', 'content-type': 'application/json'},
        body: jsonEncode({
          'errors': [
            "You've reached the maximum number of likes. Try again in 19 hours.",
          ],
          'error_type': 'rate_limit',
          'extras': {'wait_seconds': 68400, 'time_left': '19 hours'},
        }),
      ),
      (
        name: 'a spent search budget',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'failed': 'FAILED',
          'message':
              "You've performed this action too many times, please try "
              'again later.',
        }),
      ),
    ]) {
      test('${refusal.name} leaves queued work free to go', () async {
        final scheduler = ManualScheduler();
        final coordinator = DiscourseRequestCoordinator(
          maxConcurrentPerOrigin: 1,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.close);
        final origin = Uri.parse('https://forum.example');
        final refusalResponse = Completer<http.Response>();
        final refused = coordinator.run(
          origin.resolve('/post_actions'),
          () => refusalResponse.future,
        );
        var sent = false;
        final queued = coordinator.run(
          origin.resolve('/latest.json'),
          () async {
            sent = true;
            return http.Response('{}', 200);
          },
        );
        expect(sent, isFalse);

        refusalResponse.complete(
          http.Response(refusal.body, 429, headers: refusal.headers),
        );

        expect((await refused).statusCode, 429);
        await pumpEventQueue();
        expect(sent, isTrue);
        expect((await queued).statusCode, 200);
        expect(scheduler.activeTimerCount, 0);
      });
    }

    for (final limit in [
      (
        name: "the user API key's per-minute limiter",
        // ApplicationController adds the header whenever the limiter it
        // rescued names an error code; only request-wide limiters do.
        headers: {
          'retry-after': '60',
          'content-type': 'application/json',
          'discourse-rate-limit-error-code': 'user_api_key_limiter_60_secs',
        },
        body: jsonEncode({
          'errors': [
            "You've performed this action too many times. Please wait 60 "
                'seconds before trying again.',
          ],
          'error_type': 'rate_limit',
          'extras': {'wait_seconds': 60, 'time_left': '60 seconds'},
        }),
      ),
      (
        name: "the request tracker's per-IP limiter",
        headers: {
          'retry-after': '60',
          'content-type': 'text/plain',
          'discourse-rate-limit-error-code': 'ip_60_secs_limit',
        },
        body:
            "Slow down, you're making too many requests.\n"
            'Please retry again in 60 seconds.\n'
            'Error code: ip_60_secs_limit.\n',
      ),
      (
        name: 'a body too large to be an action refusal',
        headers: {'retry-after': '60'},
        body: jsonEncode({
          'error_type': 'rate_limit',
          'errors': ['x' * (16 * 1024)],
        }),
      ),
    ]) {
      test('${limit.name} holds queued work for its delay', () async {
        final scheduler = ManualScheduler();
        final coordinator = DiscourseRequestCoordinator(
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.close);
        final origin = Uri.parse('https://forum.example');
        await coordinator.run(
          origin.resolve('/latest.json'),
          () async => http.Response(limit.body, 429, headers: limit.headers),
        );
        var sent = false;
        final queued = coordinator.run(origin.resolve('/queued'), () async {
          sent = true;
          return http.Response('{}', 200);
        });

        scheduler.advance(const Duration(seconds: 59));
        expect(sent, isFalse);
        scheduler.advance(const Duration(seconds: 1));
        expect(sent, isTrue);
        expect((await queued).statusCode, 200);
        expect(scheduler.activeTimerCount, 0);
      });
    }

    test('an elapsed server HTTP date overrides a longer body delay', () {
      final now = DateTime.utc(2026, 8, 24, 12);
      final response = http.Response(
        '{"extras":{"wait_seconds":42}}',
        429,
        headers: {
          'date': HttpDate.format(now),
          'retry-after': HttpDate.format(
            now.subtract(const Duration(minutes: 1)),
          ),
        },
      );

      expect(
        DiscourseRequestCoordinator.explicitRetryAfter(
          response,
          now: now.subtract(const Duration(minutes: 5)),
        ),
        Duration.zero,
      );
    });

    test('each unreadable Retry-After value uses the response body delay', () {
      for (final header in [
        null,
        '',
        '-1',
        'not a date',
        'Wed, 24 NotAMonth 2026 12:00:00 GMT',
      ]) {
        expect(
          DiscourseRequestCoordinator.explicitRetryAfter(
            http.Response(
              '{"extras":{"wait_seconds":42}}',
              429,
              headers: {
                'date': 'Mon, 24 Aug 2026 12:00:00 GMT',
                'retry-after': ?header,
              },
            ),
          ),
          const Duration(seconds: 42),
          reason: "$header",
        );
      }
    });

    test('honors an HTTP-date Retry-After before the body delay', () {
      final response = http.Response(
        '{"extras":{"wait_seconds":5}}',
        429,
        headers: {'retry-after': HttpDate.format(DateTime.utc(9999))},
      );

      expect(
        DiscourseRequestCoordinator.explicitRetryAfter(response),
        const Duration(hours: 1),
      );
    });

    test('a shorter later 429 cannot reduce an origin cooldown', () async {
      final scheduler = ManualScheduler();
      final coordinator = DiscourseRequestCoordinator(
        maxConcurrentPerOrigin: 2,
        cooldownFactory: () => OriginCooldown(
          clock: scheduler.now,
          timerFactory: scheduler.createTimer,
        ),
      );
      addTearDown(coordinator.close);
      final origin = Uri.parse('https://forum.example');
      final firstResponse = Completer<http.Response>();
      final secondResponse = Completer<http.Response>();
      var sends = 0;

      final first = coordinator.run(origin.resolve('/first'), () {
        sends++;
        return firstResponse.future;
      });
      final second = coordinator.run(origin.resolve('/second'), () {
        sends++;
        return secondResponse.future;
      });
      expect(sends, 2);

      firstResponse.complete(
        http.Response('{}', 429, headers: {'retry-after': '60'}),
      );
      expect((await first).statusCode, 429);
      scheduler.advance(const Duration(seconds: 10));
      secondResponse.complete(
        http.Response('{}', 429, headers: {'retry-after': '5'}),
      );
      expect((await second).statusCode, 429);
      // One wake per lane; the shorter delay re-armed neither.
      expect(scheduler.activeTimerCount, 2);

      final queued = coordinator.run(origin.resolve('/queued'), () async {
        sends++;
        return http.Response('{}', 200);
      });
      expect(sends, 2);
      scheduler.advance(const Duration(seconds: 49));
      expect(sends, 2);

      scheduler.advance(const Duration(seconds: 1));
      expect((await queued).statusCode, 200);
      expect(sends, 3);
      expect(scheduler.activeTimerCount, 0);
    });

    for (final lane in _lanes) {
      test('close rejects queued work in the ${lane.name} lane but preserves '
          'an in-flight result', () async {
        final scheduler = ManualScheduler();
        final coordinator = DiscourseRequestCoordinator(
          maxConcurrentPerOrigin: 1,
          maxConcurrentTransfersPerOrigin: 1,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        final origin = Uri.parse('https://forum.example');
        final activeResponse = Completer<http.Response>();
        var sends = 0;
        final active = coordinator.run(origin.resolve('/active'), () {
          sends++;
          return activeResponse.future;
        }, transfer: lane.transfer);
        final queued = coordinator.run(origin.resolve('/queued'), () async {
          sends++;
          return http.Response('{}', 200);
        }, transfer: lane.transfer);
        final queuedRejection = expectLater(queued, throwsA(isA<StateError>()));

        coordinator.close();
        await queuedRejection;
        activeResponse.complete(
          http.Response('{}', 429, headers: {'retry-after': '3600'}),
        );

        expect((await active).statusCode, 429);
        expect(sends, 1);
        expect(scheduler.activeTimerCount, 0);
        await expectLater(
          coordinator.run(
            origin.resolve('/later'),
            () async => http.Response('{}', 200),
            transfer: lane.transfer,
          ),
          throwsA(isA<StateError>()),
        );
      });
    }

    test('transfers and ordinary requests hold separate slots', () async {
      final coordinator = DiscourseRequestCoordinator(
        maxConcurrentPerOrigin: 1,
        maxConcurrentTransfersPerOrigin: 2,
      );
      addTearDown(coordinator.close);
      final origin = Uri.parse('https://forum.example');
      final started = <String>[];
      final responses = <String, Completer<http.Response>>{};
      Future<http.Response> run(String path, {bool transfer = false}) =>
          coordinator.run(origin.resolve(path), () {
            started.add(path);
            return (responses[path] = Completer()).future;
          }, transfer: transfer);

      final uploads = [
        for (final path in ['/upload-1', '/upload-2', '/upload-3'])
          run(path, transfer: true),
      ];
      expect(started, ['/upload-1', '/upload-2']);

      // A photo batch on a slow uplink must not hold back opening a topic.
      final topic = run('/t/42.json');
      final feed = run('/latest.json');
      expect(started, ['/upload-1', '/upload-2', '/t/42.json']);

      // A freed transfer slot admits the next transfer, not the waiting read,
      // and a busy ordinary lane does not hold that transfer back.
      responses['/upload-1']!.complete(http.Response('{}', 200));
      await pumpEventQueue();
      expect(started, ['/upload-1', '/upload-2', '/t/42.json', '/upload-3']);

      responses['/t/42.json']!.complete(http.Response('{}', 200));
      await pumpEventQueue();
      expect(started.last, '/latest.json');

      for (final path in ['/upload-2', '/upload-3', '/latest.json']) {
        responses[path]!.complete(http.Response('{}', 200));
      }
      await Future.wait([...uploads, topic, feed]);
    });

    for (final limited in _lanes) {
      test(
        'a request-wide 429 in the ${limited.name} lane pauses both lanes',
        () async {
          final scheduler = ManualScheduler();
          final coordinator = DiscourseRequestCoordinator(
            cooldownFactory: () => OriginCooldown(
              clock: scheduler.now,
              timerFactory: scheduler.createTimer,
            ),
          );
          addTearDown(coordinator.close);
          final origin = Uri.parse('https://forum.example');
          await coordinator.run(
            origin.resolve('/limited'),
            () async => http.Response(
              'Slow down, too many requests from this IP address.',
              429,
              headers: {
                'retry-after': '60',
                'discourse-rate-limit-error-code': 'ip_60_secs_limit',
              },
            ),
            transfer: limited.transfer,
          );

          final sent = <String>[];
          final queued = [
            for (final lane in _lanes)
              coordinator.run(origin.resolve('/queued'), () async {
                sent.add(lane.name);
                return http.Response('{}', 200);
              }, transfer: lane.transfer),
          ];
          scheduler.advance(const Duration(seconds: 59));
          expect(sent, isEmpty);
          scheduler.advance(const Duration(seconds: 1));
          expect(sent, unorderedEquals(_lanes.map((lane) => lane.name)));
          await Future.wait(queued);
          expect(scheduler.activeTimerCount, 0);
        },
      );

      test(
        'an action refusal in the ${limited.name} lane pauses neither lane',
        () async {
          final scheduler = ManualScheduler();
          final coordinator = DiscourseRequestCoordinator(
            cooldownFactory: () => OriginCooldown(
              clock: scheduler.now,
              timerFactory: scheduler.createTimer,
            ),
          );
          addTearDown(coordinator.close);
          final origin = Uri.parse('https://forum.example');
          final refused = await coordinator.run(
            origin.resolve('/refused'),
            () async => http.Response(
              jsonEncode({
                'errors': ["You've performed this action too many times."],
                'error_type': 'rate_limit',
                'extras': {'wait_seconds': 60, 'time_left': '1 minute'},
              }),
              429,
              headers: {'retry-after': '60'},
            ),
            transfer: limited.transfer,
          );
          expect(refused.statusCode, 429);

          final sent = <String>[];
          final queued = [
            for (final lane in _lanes)
              coordinator.run(origin.resolve('/queued'), () async {
                sent.add(lane.name);
                return http.Response('{}', 200);
              }, transfer: lane.transfer),
          ];
          expect(sent, _lanes.map((lane) => lane.name));
          await Future.wait(queued);
          expect(scheduler.activeTimerCount, 0);
        },
      );
    }
  });

  group('a shared GET whose connection never opened', () {
    final url = Uri.parse('https://forum.example/latest.json');
    const neverConnected = SocketException(
      "Failed host lookup: 'forum.example'",
    );
    DiscourseGetRequestKey key() => DiscourseGetRequestKey(
      url,
      headers: const {},
      timeout: const Duration(seconds: 10),
      maxResponseBytes: 100,
    );

    test('is sent once more and answers with the second result', () async {
      final coordinator = DiscourseRequestCoordinator(
        neverConnectedRetryDelay: () => Duration.zero,
      );
      addTearDown(coordinator.close);
      var sends = 0;

      final response = await coordinator.runGet(url, (_) async {
        if (++sends == 1) throw neverConnected;
        return http.Response('second', 200);
      }, coalesce: key());

      expect(response.body, 'second');
      expect(sends, 2);
      expect(coordinator.reachability.isUrlReachable(url), isTrue);
    });

    test('a recovered retry never reports the origin unreachable', () async {
      final coordinator = DiscourseRequestCoordinator(
        neverConnectedRetryDelay: () => Duration.zero,
      );
      addTearDown(coordinator.close);
      var changes = 0;
      coordinator.reachability.addListener(() => changes++);
      var sends = 0;

      await coordinator.runGet(url, (_) async {
        if (++sends == 1) throw neverConnected;
        return http.Response('', 200);
      }, coalesce: key());

      expect(changes, 0);
    });

    test('is not sent a third time, and then marks the origin', () async {
      final coordinator = DiscourseRequestCoordinator(
        neverConnectedRetryDelay: () => Duration.zero,
      );
      addTearDown(coordinator.close);
      var sends = 0;

      await expectLater(
        coordinator.runGet(url, (_) async {
          sends++;
          throw neverConnected;
        }, coalesce: key()),
        throwsA(isA<SocketException>()),
      );

      expect(sends, 2);
      expect(coordinator.reachability.isUrlReachable(url), isFalse);
    });

    test('waits out its delay before the second send', () {
      fakeAsync((async) {
        final coordinator = DiscourseRequestCoordinator(
          neverConnectedRetryDelay: () => const Duration(milliseconds: 600),
        );
        var sends = 0;
        http.Response? response;
        unawaited(
          coordinator
              .runGet(url, (_) async {
                if (++sends == 1) throw neverConnected;
                return http.Response('', 200);
              }, coalesce: key())
              .then((value) => response = value),
        );

        async.elapse(const Duration(milliseconds: 599));
        expect(sends, 1);
        async.elapse(const Duration(milliseconds: 1));
        expect(sends, 2);
        expect(response, isNotNull);
        coordinator.close();
      });
    });

    test('the default delay is jittered inside a sub-second window', () {
      fakeAsync((async) {
        final coordinator = DiscourseRequestCoordinator();
        var sends = 0;
        unawaited(
          coordinator.runGet(url, (_) async {
            if (++sends == 1) throw neverConnected;
            return http.Response('', 200);
          }, coalesce: key()),
        );

        async.elapse(const Duration(milliseconds: 399));
        expect(sends, 1);
        async.elapse(const Duration(milliseconds: 501));
        expect(sends, 2);
        coordinator.close();
      });
    });

    test('a caller arriving during the wait joins the second send', () {
      fakeAsync((async) {
        final coordinator = DiscourseRequestCoordinator(
          neverConnectedRetryDelay: () => const Duration(milliseconds: 600),
        );
        var sends = 0;
        Future<http.Response> send() => coordinator.runGet(url, (_) async {
          if (++sends == 1) throw neverConnected;
          return http.Response('shared', 200);
        }, coalesce: key());
        final bodies = <String>[];
        unawaited(send().then((response) => bodies.add(response.body)));
        async.elapse(const Duration(milliseconds: 300));
        unawaited(send().then((response) => bodies.add(response.body)));
        async.elapse(const Duration(milliseconds: 300));

        expect(sends, 2);
        expect(bodies, ['shared', 'shared']);
        coordinator.close();
      });
    });

    test('is not sent again once its only caller has left', () {
      fakeAsync((async) {
        final coordinator = DiscourseRequestCoordinator(
          neverConnectedRetryDelay: () => const Duration(milliseconds: 600),
        );
        final abort = Completer<void>();
        var sends = 0;
        Object? failure;
        unawaited(
          coordinator
              .runGet(
                url,
                (_) async {
                  sends++;
                  throw neverConnected;
                },
                coalesce: key(),
                abortTrigger: abort.future,
              )
              .then<void>((_) {}, onError: (Object error) => failure = error),
        );
        async.elapse(const Duration(milliseconds: 100));
        abort.complete();
        async.elapse(const Duration(seconds: 2));

        expect(sends, 1);
        expect(failure, isA<http.RequestAbortedException>());
        coordinator.close();
      });
    });

    test('waits behind a rate limit like any other request', () {
      fakeAsync((async) {
        final coordinator = DiscourseRequestCoordinator(
          neverConnectedRetryDelay: () => const Duration(milliseconds: 100),
          defaultRateLimitCooldown: const Duration(seconds: 15),
          cooldownFactory: () => OriginCooldown(clock: () => async.elapsed),
        );
        var sends = 0;
        unawaited(
          coordinator.runGet(url, (_) async {
            if (++sends == 1) throw neverConnected;
            return http.Response('', 200);
          }, coalesce: key()),
        );
        async.flushMicrotasks();
        unawaited(
          coordinator.run(
            url.resolve('/limited'),
            () async => http.Response('', 429),
          ),
        );
        async.elapse(const Duration(seconds: 14));
        expect(sends, 1);
        expect(coordinator.isCoolingDown(url), isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(sends, 2);
        expect(coordinator.isCoolingDown(url), isFalse);
        coordinator.close();
      });
    });

    for (final (name, error) in <(String, Object)>[
      ('a timeout', TimeoutException('slow')),
      ('a reset', const SocketException('Connection reset by peer')),
      ('a failed handshake', const HandshakeException('bad certificate')),
    ]) {
      test('$name is never sent again', () async {
        final coordinator = DiscourseRequestCoordinator(
          neverConnectedRetryDelay: () => Duration.zero,
        );
        addTearDown(coordinator.close);
        var sends = 0;

        await expectLater(
          coordinator.runGet(url, (_) async {
            sends++;
            throw error;
          }, coalesce: key()),
          throwsA(same(error)),
        );

        expect(sends, 1);
      });
    }

    for (final lane in _lanes) {
      test(
        '${lane.name} requests outside the GET path are sent once',
        () async {
          final coordinator = DiscourseRequestCoordinator(
            neverConnectedRetryDelay: () => Duration.zero,
          );
          addTearDown(coordinator.close);
          var sends = 0;

          await expectLater(
            coordinator.run(url, () async {
              sends++;
              throw neverConnected;
            }, transfer: lane.transfer),
            throwsA(isA<SocketException>()),
          );
          await pumpEventQueue();

          expect(sends, 1);
        },
      );
    }
  });
}

const _lanes = [
  (name: 'ordinary', transfer: false),
  (name: 'transfer', transfer: true),
];

final class _MutableIdentity {
  int revision = 0;

  @override
  int get hashCode => revision;

  @override
  bool operator ==(Object other) => identical(this, other);
}
