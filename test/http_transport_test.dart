import 'dart:async';

import 'package:discourse_native/src/data/http_transport.dart';
import 'package:discourse_native/src/data/http_url_safety.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('a failed abort signal releases a bounded response body', () async {
    final abort = Completer<Object>();
    var cancellations = 0;
    final body = StreamController<List<int>>(
      onCancel: () {
        cancellations++;
      },
    );
    addTearDown(body.close);
    final timers = <_ManualTimer>[];
    final result = _withManualTimers(
      timers,
      () => readBoundedHttpBody(
        body.stream,
        maxBytes: 10,
        timeout: const Duration(seconds: 1),
        timeoutError: TimeoutException('deadline'),
        abortError: abort.future,
      ),
    );
    final error = StateError('abort failed');
    final failure = expectLater(result, throwsA(same(error)));
    abort.completeError(error);
    await Future<void>.delayed(Duration.zero);
    if (timers.single.isActive) timers.single.fire();
    await failure;
    expect(cancellations, 1);
    expect(timers.single.isActive, isFalse);
  });

  group('requireSafeHttpUrl', () {
    test('accepts HTTPS', () {
      final url = Uri.parse('https://forum.example/path');

      expect(requireSafeHttpUrl(url), same(url));
    });

    test('accepts HTTP loopback forms', () {
      for (final value in [
        'http://localhost:4200',
        'http://dev.localhost:4200',
        'http://LOCALHOST.:4200',
        'http://DEV.LOCALHOST.:4200',
        'http://127.0.0.0:4200',
        'http://127.0.0.1:4200',
        'http://127.255.255.254:4200',
        'http://127.255.255.255:4200',
        'http://[::1]:4200',
      ]) {
        final url = Uri.parse(value);
        expect(requireSafeHttpUrl(url), same(url), reason: value);
      }
    });

    test('rejects remote and malformed HTTP hosts', () {
      for (final value in [
        'http://forum.example',
        'http://192.168.1.2',
        'http://127.0.0.999',
        'http://127.0.0',
        'http://0127.0.0.1',
        'http://00127.0.0.1',
        'http://0x7f.0.0.1',
        'http://+127.0.0.1',
        'http://127.0.0.01',
        'http://127.0.0.1.',
      ]) {
        expect(
          () => requireSafeHttpUrl(Uri.parse(value)),
          throwsA(isA<UnsafeHttpTransportException>()),
          reason: value,
        );
      }
    });

    test('rejects URLs without an authority and host', () {
      for (final value in [
        'https:relative/path',
        'https:///missing-host',
        'http:localhost/path',
      ]) {
        expect(
          () => requireSafeHttpUrl(Uri.parse(value)),
          throwsA(isA<UnsafeHttpTransportException>()),
          reason: value,
        );
      }
    });

    test('rejects out-of-range ports', () {
      for (final value in [
        'https://forum.example:0/path',
        'https://forum.example:65536/path',
      ]) {
        expect(
          () => requireSafeHttpUrl(Uri.parse(value)),
          throwsA(isA<UnsafeHttpTransportException>()),
          reason: value,
        );
      }
    });

    test('rejects credentials on otherwise safe origins', () {
      for (final value in [
        'https://reader@forum.example/path',
        'https://reader:password@forum.example/path',
        'http://reader:password@localhost:4200/path',
      ]) {
        expect(
          () => requireSafeHttpUrl(Uri.parse(value)),
          throwsA(isA<UnsafeHttpTransportException>()),
          reason: value,
        );
      }
    });

    test('does not retain rejected credentials or query values', () {
      final rejected = Uri.parse(
        'https://reader:password@forum.example/path?api_key=secret&view=full#private',
      );

      UnsafeHttpTransportException? failure;
      try {
        requireSafeHttpUrl(rejected);
      } on UnsafeHttpTransportException catch (error) {
        failure = error;
      }

      expect(failure, isNotNull);
      expect(
        failure!.url,
        Uri.parse('https://forum.example/path?api_key&view'),
      );
      expect(failure.toString(), isNot(contains('reader')));
      expect(failure.toString(), isNot(contains('password')));
      expect(failure.toString(), isNot(contains('secret')));
      expect(failure.toString(), isNot(contains('private')));
    });
  });

  group('resolveSafeHttpRedirect', () {
    test('resolves a relative location against its source', () {
      expect(
        resolveSafeHttpRedirect(
          Uri.parse('https://forum.example/old/path'),
          '../new/path',
        ),
        Uri.parse('https://forum.example/new/path'),
      );
    });

    test('rejects an HTTPS downgrade, including to loopback', () {
      expect(
        () => resolveSafeHttpRedirect(
          Uri.parse('https://forum.example/path'),
          'http://localhost:4200/path',
        ),
        throwsA(isA<UnsafeHttpTransportException>()),
      );
    });

    test('rejects a redirect location containing credentials', () {
      expect(
        () => resolveSafeHttpRedirect(
          Uri.parse('https://forum.example/old/path'),
          'https://reader:password@forum.example/new/path',
        ),
        throwsA(isA<UnsafeHttpTransportException>()),
      );
    });
  });

  group('SafeHttpClient', () {
    test('rejects each unsafe request before delegation', () async {
      final delegated = <Uri>[];
      final client = SafeHttpClient.owned(
        _Client((request) async {
          delegated.add(request.url);
          return _response(request);
        }),
      );
      addTearDown(client.close);

      for (final url in [
        for (final host in [
          '0127.0.0.1',
          '00127.0.0.1',
          '0x7f.0.0.1',
          '+127.0.0.1',
          '127.00.0.1',
          '127.0.0.01',
          '127.0x0.0.1',
          '127.0.0.+1',
          '127.0.0.1.',
          '127.1',
          '2130706433',
        ])
          'http://$host/',
        'http://forum.example/',
        'https://reader:password@forum.example/path',
      ]) {
        await expectLater(
          () => client.send(http.Request('GET', Uri.parse(url))),
          throwsA(isA<UnsafeHttpTransportException>()),
          reason: url,
        );

        expect(delegated, isEmpty, reason: url);
      }
    });

    test('delegates canonical HTTP loopback requests', () async {
      final delegated = <Uri>[];
      final client = SafeHttpClient.owned(
        _Client((request) async {
          delegated.add(request.url);
          return _response(request);
        }),
      );
      addTearDown(client.close);
      final urls = [
        Uri.parse('http://127.0.0.0:4200/'),
        Uri.parse('http://127.255.255.255:4200/'),
        Uri.parse('http://DEV.LOCALHOST.:4200/'),
        Uri.parse('http://[::1]:4200/'),
      ];

      for (final url in urls) {
        await client.get(url);
      }

      expect(delegated, urls);
    });

    test('refuses automatic redirects at the request boundary', () async {
      late bool followRedirects;
      final client = SafeHttpClient.owned(
        _Client((request) async {
          followRedirects = request.followRedirects;
          return _response(request, statusCode: 302);
        }),
      );
      addTearDown(client.close);

      await client.send(http.Request('GET', Uri.https('forum.example', '/')));

      expect(followRedirects, isFalse);
    });

    test('closes owned clients but leaves borrowed clients open', () {
      var ownedCloses = 0;
      var borrowedCloses = 0;
      final owned = SafeHttpClient.owned(
        _Client(
          (request) async => _response(request),
          onClose: () => ownedCloses += 1,
        ),
      );
      final borrowed = SafeHttpClient.borrowed(
        _Client(
          (request) async => _response(request),
          onClose: () => borrowedCloses += 1,
        ),
      );

      owned.close();
      borrowed.close();

      expect(ownedCloses, 1);
      expect(borrowedCloses, 0);
    });
  });

  group('sendBoundedHttpRequest', () {
    test('preserves response metadata and body', () async {
      final request = http.Request('GET', Uri.https('forum.example', '/data'));
      final response = await sendBoundedHttpRequest(
        _Client(
          (request) async => http.StreamedResponse(
            Stream.value([1, 2, 3]),
            201,
            request: request,
            headers: {'content-type': 'application/octet-stream'},
            reasonPhrase: 'Created',
          ),
        ),
        request,
        timeout: const Duration(seconds: 1),
        maxBodyBytes: 10,
      );

      expect(response.bodyBytes, [1, 2, 3]);
      expect(response.statusCode, 201);
      expect(response.reasonPhrase, 'Created');
      expect(response.request, same(request));
    });

    test('rejects a declared oversized body before reading it', () async {
      var listened = false;
      var cancelled = false;
      final body = StreamController<List<int>>(
        onListen: () => listened = true,
        onCancel: () => cancelled = true,
      );
      addTearDown(body.close);
      final request = http.Request('GET', Uri.https('forum.example', '/data'));

      await expectLater(
        sendBoundedHttpRequest(
          _Client(
            (request) async => http.StreamedResponse(
              body.stream,
              200,
              request: request,
              contentLength: 11,
            ),
          ),
          request,
          timeout: const Duration(seconds: 1),
          maxBodyBytes: 10,
        ),
        throwsA(isA<HttpResponseTooLargeException>()),
      );

      expect(listened, isTrue);
      expect(cancelled, isTrue);
    });

    test('cancels a body once received bytes exceed the limit', () async {
      var cancelled = false;
      late StreamController<List<int>> body;
      body = StreamController<List<int>>(
        onListen: () {
          body.add([1, 2, 3]);
          body.add([4, 5, 6]);
        },
        onCancel: () => cancelled = true,
      );
      addTearDown(body.close);
      final request = http.Request('GET', Uri.https('forum.example', '/data'));

      await expectLater(
        sendBoundedHttpRequest(
          _Client(
            (request) async =>
                http.StreamedResponse(body.stream, 200, request: request),
          ),
          request,
          timeout: const Duration(seconds: 1),
          maxBodyBytes: 5,
        ),
        throwsA(isA<HttpResponseTooLargeException>()),
      );

      expect(cancelled, isTrue);
    });

    test(
      'a synchronous send failure still observes a late abort error',
      () async {
        final abort = Completer<void>();
        final sendError = StateError('send failed');
        final result = sendBoundedHttpRequest(
          _Client((_) => throw sendError),
          http.AbortableRequest(
            'GET',
            Uri.https('forum.example', '/data'),
            abortTrigger: abort.future,
          ),
          timeout: const Duration(seconds: 1),
          maxBodyBytes: 10,
        );
        await expectLater(result, throwsA(same(sendError)));

        abort.completeError(StateError('abort failed'));
        await Future<void>.delayed(Duration.zero);
      },
    );

    test('caller cancellation releases a response that arrives late', () async {
      final abort = Completer<void>();
      final headers = Completer<http.StreamedResponse>();
      final bodyCancelled = Completer<void>();
      final body = StreamController<List<int>>(
        onCancel: bodyCancelled.complete,
      );
      addTearDown(body.close);
      final timers = <_ManualTimer>[];
      final result = _withManualTimers(
        timers,
        () => sendBoundedHttpRequest(
          _Client((_) => headers.future),
          http.AbortableRequest(
            'GET',
            Uri.https('forum.example', '/data'),
            abortTrigger: abort.future,
          ),
          timeout: const Duration(seconds: 1),
          maxBodyBytes: 10,
        ),
      );
      final failure = expectLater(
        result,
        throwsA(isA<http.RequestAbortedException>()),
      );
      abort.complete();
      await Future<void>.delayed(Duration.zero);
      if (timers.single.isActive) timers.single.fire();
      headers.complete(http.StreamedResponse(body.stream, 200));
      await failure;
      await _expectSignal(bodyCancelled, reason: 'late body was not cancelled');
    });

    test(
      'caller cancellation stops a body even if the client ignores it',
      () async {
        final abort = Completer<void>();
        final started = Completer<void>();
        var cancellations = 0;
        final body = StreamController<List<int>>(
          onListen: started.complete,
          onCancel: () => cancellations++,
        );
        addTearDown(body.close);
        final timers = <_ManualTimer>[];
        final result = _withManualTimers(
          timers,
          () => sendBoundedHttpRequest(
            _Client((_) async => http.StreamedResponse(body.stream, 200)),
            http.AbortableRequest(
              'GET',
              Uri.https('forum.example', '/data'),
              abortTrigger: abort.future,
            ),
            timeout: const Duration(seconds: 1),
            maxBodyBytes: 10,
          ),
        );
        final failure = expectLater(
          result,
          throwsA(isA<http.RequestAbortedException>()),
        );
        await started.future;
        abort.complete();
        await Future<void>.delayed(Duration.zero);
        for (final timer in timers.where((timer) => timer.isActive)) {
          timer.fire();
        }
        await failure;
        expect(cancellations, 1);
      },
    );

    test('the deadline covers a body that never finishes', () async {
      var cancelled = false;
      final bodyStarted = Completer<void>();
      final bodyCancelled = Completer<void>();
      final body = StreamController<List<int>>(
        onListen: bodyStarted.complete,
        onCancel: () {
          cancelled = true;
          bodyCancelled.complete();
        },
      );
      addTearDown(body.close);
      final request = http.Request('GET', Uri.https('forum.example', '/data'));
      final timers = <_ManualTimer>[];

      final result = _withManualTimers(
        timers,
        () => sendBoundedHttpRequest(
          _Client(
            (request) async =>
                http.StreamedResponse(body.stream, 200, request: request),
          ),
          request,
          timeout: const Duration(milliseconds: 100),
          maxBodyBytes: 10,
        ),
      );
      await _expectSignal(
        bodyStarted,
        reason: 'the bounded request never started reading its response body',
      );

      final timesOut = expectLater(result, throwsA(isA<TimeoutException>()));
      final bodyDeadline = timers.singleWhere((timer) => timer.isActive);
      expect(bodyDeadline.delay, greaterThan(Duration.zero));
      expect(
        bodyDeadline.delay,
        lessThanOrEqualTo(const Duration(milliseconds: 100)),
      );
      bodyDeadline.fire();
      await timesOut;
      await _expectSignal(
        bodyCancelled,
        reason: 'timing out the response did not cancel its body stream',
      );

      expect(cancelled, isTrue);
    });

    test(
      'cancels a response whose headers arrive after the deadline',
      () async {
        var cancelled = false;
        final headers = Completer<http.StreamedResponse>();
        final bodyCancelled = Completer<void>();
        final body = StreamController<List<int>>(
          onCancel: () {
            cancelled = true;
            bodyCancelled.complete();
          },
        );
        addTearDown(body.close);
        final request = http.Request(
          'GET',
          Uri.https('forum.example', '/data'),
        );
        final timers = <_ManualTimer>[];

        final result = _withManualTimers(
          timers,
          () => sendBoundedHttpRequest(
            _Client((request) => headers.future),
            request,
            timeout: const Duration(milliseconds: 100),
            maxBodyBytes: 10,
          ),
        );
        final timesOut = expectLater(result, throwsA(isA<TimeoutException>()));
        expect(timers.single.delay, const Duration(milliseconds: 100));
        timers.single.fire();
        await timesOut;

        headers.complete(http.StreamedResponse(body.stream, 200));
        await _expectSignal(
          bodyCancelled,
          reason: 'a response arriving after the deadline was not cancelled',
        );

        expect(cancelled, isTrue);
      },
    );

    test(
      'the deadline aborts a multipart upload that is still sending',
      () async {
        final file = http.MultipartFile(
          'file',
          const Stream<List<int>>.empty(),
          0,
          filename: 'photo.png',
        );
        final request =
            http.MultipartRequest(
                'POST',
                Uri.https('forum.example', '/uploads.json'),
              )
              ..fields['upload_type'] = 'composer'
              ..files.add(file)
              ..headers['user-api-key'] = 'key';
        final aborted = Completer<void>();
        late http.BaseRequest sent;
        final timers = <_ManualTimer>[];

        final result = _withManualTimers(
          timers,
          () => sendBoundedHttpRequest(
            _Client((request) async {
              sent = request;
              await switch (request) {
                http.Abortable(:final abortTrigger?) => abortTrigger,
                _ => Completer<void>().future,
              };
              aborted.complete();
              throw http.RequestAbortedException(request.url);
            }),
            request,
            timeout: const Duration(minutes: 5),
            maxBodyBytes: 10,
          ),
        );
        final timesOut = expectLater(result, throwsA(isA<TimeoutException>()));
        expect(timers.single.delay, const Duration(minutes: 5));
        timers.single.fire();
        await timesOut;
        await _expectSignal(
          aborted,
          reason: 'the deadline left the multipart body streaming',
        );

        expect(
          sent,
          isA<http.MultipartRequest>()
              .having((sent) => sent.fields, 'fields', {
                'upload_type': 'composer',
              })
              .having((sent) => sent.files, 'files', [same(file)])
              .having((sent) => sent.headers['user-api-key'], 'API key', 'key'),
        );
      },
    );
  });
}

Future<void> _expectSignal(
  Completer<void> signal, {
  required String reason,
}) async {
  for (var turn = 0; turn < 20 && !signal.isCompleted; turn += 1) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(signal.isCompleted, isTrue, reason: reason);
}

T _withManualTimers<T>(List<_ManualTimer> timers, T Function() body) =>
    runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = _ManualTimer(duration, zone.bindCallback(callback));
          timers.add(timer);
          return timer;
        },
      ),
    );

final class _ManualTimer implements Timer {
  _ManualTimer(this.delay, this._callback);

  final Duration delay;
  final void Function() _callback;
  bool _active = true;
  int _tick = 0;

  void fire() {
    if (!_active) return;
    _active = false;
    _tick = 1;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;
}

final class _Client extends http.BaseClient {
  _Client(this._send, {this.onClose});

  final Future<http.StreamedResponse> Function(http.BaseRequest request) _send;
  final void Function()? onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _send(request);

  @override
  void close() => onClose?.call();
}

http.StreamedResponse _response(
  http.BaseRequest request, {
  int statusCode = 200,
}) => http.StreamedResponse(
  const Stream<List<int>>.empty(),
  statusCode,
  request: request,
);
