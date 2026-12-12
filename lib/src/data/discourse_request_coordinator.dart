import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:discourse_native/l10n/strings.dart';
import 'package:http/http.dart' as http;

import '../models/json.dart';
import 'connection_never_opened.dart';
import 'origin_cooldown.dart';
import 'origin_reachability.dart';
import 'origin_request_gate.dart';
import 'request_intent.dart';
import 'retry_after.dart';

/// Identity of one safe GET hop for in-flight request sharing.
///
/// Callers may share only the same representation and transport limits. The
/// header snapshot includes credentials so accounts stay isolated; it remains
/// process-local and is never logged. Redirects are checked by each caller
/// after the shared hop completes.
///
/// A caller that joins a shared hop sends nothing itself. The exchange runs
/// in its initiating caller's zone; each joiner receives the result in its own.
final class DiscourseGetRequestKey {
  DiscourseGetRequestKey(
    this.url, {
    required Map<String, String> headers,
    required this.timeout,
    required this.maxResponseBytes,
    this.session,
    this.authentication,
  }) : _headers = Map.unmodifiable({
         for (final entry in headers.entries)
           entry.key.toLowerCase(): entry.value,
       });

  final Uri url;
  final Object? session;
  final Object? authentication;
  final Map<String, String> _headers;
  final Duration timeout;
  final int maxResponseBytes;

  @override
  bool operator ==(Object other) =>
      other is DiscourseGetRequestKey &&
      other.url == url &&
      identical(other.session, session) &&
      identical(other.authentication, authentication) &&
      other.timeout == timeout &&
      other.maxResponseBytes == maxResponseBytes &&
      other._headers.length == _headers.length &&
      _headers.entries.every(
        (entry) => other._headers[entry.key] == entry.value,
      );

  @override
  int get hashCode => _hashCode;

  late final int _hashCode = Object.hash(
    url,
    identityHashCode(session),
    identityHashCode(authentication),
    timeout,
    maxResponseBytes,
    Object.hashAllUnordered(
      _headers.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

/// Isolate long transfers from ordinary requests so uploads cannot block
/// topic reads or draft saves. Each lane owns its backlog and slots. A
/// site-wide 429 applies to both.
///
/// An origin can receive [maxConcurrentPerOrigin] ordinary requests plus
/// [maxConcurrentTransfersPerOrigin] transfers. Leave `maxConnectionsPerHost`
/// unset so the HTTP client cannot queue both lanes together.
///
/// Only shared GETs whose connection provably never opened are retried, once
/// after a short jittered delay. Never retry writes or transfers here.
final class DiscourseRequestCoordinator {
  DiscourseRequestCoordinator({
    this.maxConcurrentPerOrigin = 4,
    this.maxConcurrentTransfersPerOrigin = 2,
    this.maxQueuedPerOrigin = 64,
    this.defaultRateLimitCooldown = const Duration(seconds: 15),
    DateTime Function()? clock,
    OriginCooldown Function()? cooldownFactory,
    OriginReachability? reachability,
    Duration Function()? neverConnectedRetryDelay,
  }) : assert(maxConcurrentPerOrigin > 0),
       assert(maxConcurrentTransfersPerOrigin > 0),
       assert(maxQueuedPerOrigin > 0),
       assert(defaultRateLimitCooldown >= Duration.zero),
       _clock = clock ?? DateTime.now,
       reachability = reachability ?? OriginReachability(),
       _ownsReachability = reachability == null,
       _neverConnectedRetryDelay =
           neverConnectedRetryDelay ?? _jitteredRetryDelay,
       _gate = OriginRequestGate(
         maxConcurrentPerOrigin: maxConcurrentPerOrigin,
         maxQueuedPerOrigin: maxQueuedPerOrigin,
         cooldownPolicy: OriginRequestCooldownPolicy.wait,
         // A cold start warms four kinds of site metadata just before it
         // requests the first feed, which would otherwise queue behind them.
         interactiveSlotsPerOrigin: maxConcurrentPerOrigin > 1 ? 1 : 0,
         cooldownFactory: cooldownFactory,
       ),
       _transfers = OriginRequestGate(
         maxConcurrentPerOrigin: maxConcurrentTransfersPerOrigin,
         maxQueuedPerOrigin: maxQueuedPerOrigin,
         cooldownPolicy: OriginRequestCooldownPolicy.wait,
         cooldownFactory: cooldownFactory,
       );

  final int maxConcurrentPerOrigin;

  /// Uploads share one uplink, so more parallel transfers only divide it;
  /// this cap keeps a large batch from opening a connection per file.
  final int maxConcurrentTransfersPerOrigin;

  /// A slow or rate-limited site must not let refreshes and navigation retain
  /// an unlimited number of request closures, bodies, and completers. Active
  /// requests do not count toward this backlog limit, and each lane keeps its
  /// own backlog of this size.
  final int maxQueuedPerOrigin;
  final Duration defaultRateLimitCooldown;
  final DateTime Function() _clock;

  /// Fed by the outcome of every request this coordinator admits.
  final OriginReachability reachability;
  final bool _ownsReachability;
  final Duration Function() _neverConnectedRetryDelay;

  static final Random _retryJitter = Random();

  /// Long enough for a radio handover or a resumed interface to finish, short
  /// enough that the reader is still looking at the loading state.
  static Duration _jitteredRetryDelay() =>
      Duration(milliseconds: 400 + _retryJitter.nextInt(500));

  /// Whether [url]'s origin is waiting out a rate limit.
  bool isCoolingDown(Uri url) => _gate.isCoolingDown(url);

  final OriginRequestGate _gate;
  final OriginRequestGate _transfers;
  final Map<DiscourseGetRequestKey, _SharedGet> _gets = {};
  final Set<void Function(String origin)> _successObservers = {};

  /// Notify [observer] on every 2xx response until the returned callback runs.
  /// Observers run inside the request and should defer expensive work.
  void Function() onOriginSuccess(void Function(String origin) observer) {
    void registration(String origin) => observer(origin);
    _successObservers.add(registration);
    return () => _successObservers.remove(registration);
  }

  void _announceSuccess(String origin) {
    if (_successObservers.isEmpty) return;
    for (final observer in _successObservers.toList()) {
      try {
        observer(origin);
      } catch (_) {
        // The answered request must still reach its caller.
      }
    }
  }

  /// [transfer] routes a request whose body or response takes minutes to move
  /// into the transfer lane. Transfers are never shared, so [coalesce] is not
  /// accepted with it.
  Future<http.Response> run(
    Uri url,
    Future<http.Response> Function() send, {
    DiscourseGetRequestKey? coalesce,
    Future<void>? abortTrigger,
    bool transfer = false,
    RequestIntent? intent,
  }) {
    final source = intent ?? RequestIntent.current;
    assert(!transfer || coalesce == null);
    if (_gate.isClosed) {
      return Future.error(StateError('Request coordinator is closed.'));
    }

    if (coalesce case final key? when !transfer) {
      return runGet(
        url,
        (_) => send(),
        coalesce: key,
        abortTrigger: abortTrigger,
        intent: source,
      );
    }

    return _enqueue(
      transfer ? _transfers : _gate,
      url,
      send,
      source,
      abortTrigger: abortTrigger,
    );
  }

  /// Each caller owns a waiter; only the last departing waiter aborts HTTP.
  Future<http.Response> runGet(
    Uri url,
    Future<http.Response> Function(Future<void> abortTrigger) send, {
    required DiscourseGetRequestKey coalesce,
    Future<void>? abortTrigger,
    RequestIntent? intent,
  }) {
    final source = intent ?? RequestIntent.current;
    if (_gate.isClosed) {
      return Future.error(StateError('Request coordinator is closed.'));
    }
    var shared = _gets[coalesce];
    if (shared == null) {
      late final _SharedGet created;
      created = _SharedGet(url, () {
        if (identical(_gets[coalesce], created)) _gets.remove(coalesce);
      }, source);
      shared = created;
      _gets[coalesce] = shared;
      final result = shared.join(abortTrigger, source);
      unawaited(
        _sendShared(
          created,
          () => send(created.abort.future),
        ).then(created.complete, onError: created.fail),
      );
      return result;
    }
    return shared.join(abortTrigger, source);
  }

  /// The shared hop stays registered across the wait, so callers arriving
  /// meanwhile join the second attempt instead of starting their own. The
  /// first failure is not reported as the origin's state: one refused lookup
  /// that the retry recovers from is not an outage.
  Future<http.Response> _sendShared(
    _SharedGet shared,
    Future<http.Response> Function() send,
  ) async {
    final abort = shared.abort;
    try {
      return await _enqueue(
        _gate,
        shared.url,
        send,
        shared.intent,
        abortTrigger: abort.future,
        reportFailure: false,
      );
    } catch (error) {
      if (!connectionNeverOpened(error) || abort.isCompleted) rethrow;
      final waited = Completer<void>();
      final wait = Timer(_neverConnectedRetryDelay(), waited.complete);
      await Future.any<void>([waited.future, abort.future]);
      wait.cancel();
      if (abort.isCompleted || _gate.isClosed) rethrow;
    }
    return _enqueue(
      _gate,
      shared.url,
      send,
      shared.intent,
      abortTrigger: abort.future,
    );
  }

  Future<http.Response> _enqueue(
    OriginRequestGate lane,
    Uri url,
    Future<http.Response> Function() send,
    RequestIntent intent, {
    Future<void>? abortTrigger,
    bool reportFailure = true,
  }) => _translateGateErrors(
    lane.run(
      url,
      (lease) async {
        final dispatch = reachability.dispatched();
        final http.Response response;
        try {
          response = await send();
        } catch (error) {
          if (reportFailure) reachability.failed(url, error, dispatch);
          rethrow;
        }
        if (_originCooldownFrom(response) case final delay?) {
          lease.extendCooldown(delay);
          // A request-wide limiter counts the site's requests whichever lane
          // sent them, so the other lane must wait out the same delay.
          (identical(lane, _gate) ? _transfers : _gate).extendCooldown(
            url,
            delay,
          );
        }
        // After the cooldown is in place: what recovery re-drives must see
        // a site that answered only to ask to be left alone.
        reachability.succeeded(url, dispatch);
        if (response.statusCode >= 200 && response.statusCode < 300) {
          _announceSuccess(url.origin);
        }
        return response;
      },
      resolvePriority: () => intent.isInteractive
          ? OriginRequestPriority.interactive
          : OriginRequestPriority.normal,
      abortTrigger: abortTrigger,
    ),
    url,
  );

  Future<T> _translateGateErrors<T>(Future<T> operation, Uri url) async {
    try {
      return await operation;
    } on OriginRequestGateCancelledException {
      throw DiscourseQueuedRequestCancelledException(url);
    } on OriginRequestGateOverloadException catch (error) {
      throw DiscourseRequestOverloadException(error.origin, error.maxQueued);
    } on OriginRequestGateClosedException {
      throw StateError('Request coordinator is closed.');
    }
  }

  void close() {
    _gate.close();
    _transfers.close();
    _gets.clear();
    if (_ownsReachability) reachability.dispose();
    _successObservers.clear();
  }

  static const Duration maximumRetryAfter = Duration(hours: 1);

  /// A named IP or API key limit pauses the whole origin, as does an
  /// unrecognized 429 from a proxy or CDN. A known action limit, such as a
  /// daily like quota, applies only to its caller.
  static bool _pausesOrigin(http.Response response) {
    if (response.headers.containsKey('discourse-rate-limit-error-code')) {
      return true;
    }
    return !_refusesOnlyTheAction(response);
  }

  /// Action refusals are a sentence and a few fields; anything larger is not
  /// one, and is not worth decoding to find out.
  static const int _maxActionRefusalBytes = 16 * 1024;

  static bool _refusesOnlyTheAction(http.Response response) {
    if (response.bodyBytes.length > _maxActionRefusalBytes) return false;
    try {
      return switch (jsonDecode(response.body)) {
        // ApplicationController's rendering of RateLimiter::LimitExceeded.
        {'error_type': 'rate_limit'} => true,
        // Controllers that refuse with `failed_json`, such as search.
        {'failed': 'FAILED'} => true,
        _ => false,
      };
    } catch (_) {
      return false;
    }
  }

  /// The cooldown [response] puts on its origin, if it pauses it at all.
  Duration? _originCooldownFrom(http.Response response) =>
      response.statusCode == 429 && _pausesOrigin(response)
      ? explicitRetryAfter(response, now: _clock()) ?? defaultRateLimitCooldown
      : null;

  /// How long [response] tells its sender to hold: the origin cooldown it
  /// started, so a sender never unlocks into a silent wait at the gate, or else
  /// the delay the site named for this one action.
  Duration? retryAfterFor(http.Response response) =>
      _originCooldownFrom(response) ??
      explicitRetryAfter(response, now: _clock());

  /// The delay the site itself named, if any.
  static Duration? explicitRetryAfter(http.Response response, {DateTime? now}) {
    final headerDuration = parseRetryAfter(
      response.headers['retry-after'],
      maximum: maximumRetryAfter,
      now: now ?? DateTime.now(),
      serverDate: response.headers['date'],
    );
    if (headerDuration != null) return headerDuration;

    try {
      final body = jsonDecode(response.body);
      final extras = jsonObject(jsonObject(body)['extras']);
      return switch (extras['wait_seconds']) {
        final num seconds when seconds.isFinite && seconds >= 0 =>
          seconds >= maximumRetryAfter.inSeconds
              ? maximumRetryAfter
              : _safeRetryAfter(seconds.round()),
        final String seconds => _safeRetryAfter(int.tryParse(seconds)),
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  static Duration? _safeRetryAfter(int? seconds) {
    if (seconds == null || seconds < 0) return null;
    return Duration(seconds: seconds.clamp(0, maximumRetryAfter.inSeconds));
  }
}

final class DiscourseRequestOverloadException implements Exception {
  const DiscourseRequestOverloadException(this.origin, this.maxQueued);

  final String origin;
  final int maxQueued;

  @override
  String toString() => appL10n.requestBacklogForAlreadyContainsOperations(
    (origin).toString(),
    (maxQueued).toString(),
  );
}

/// The gate withdrew the request before its send callback could start.
final class DiscourseQueuedRequestCancelledException
    extends http.RequestAbortedException {
  DiscourseQueuedRequestCancelledException(super.uri);
}

final class _SharedGet {
  _SharedGet(this.url, this.remove, RequestIntent source)
    : intent = RequestIntentGroup(source);

  final RequestIntentGroup intent;
  final Uri url;
  final void Function() remove;
  final Completer<void> abort = Completer<void>();
  final Map<Object, ({Completer<http.Response> result, RequestIntent source})>
  _waiters = {};

  Future<http.Response> join(Future<void>? cancellation, RequestIntent source) {
    intent.join(source);
    final owner = Object();
    final result = Completer<http.Response>();
    _waiters[owner] = (result: result, source: source);
    unawaited(
      cancellation?.then((_) {
        final waiter = _waiters.remove(owner);
        if (waiter == null) return;
        if (!_waiters.values.any((held) => identical(held.source, source))) {
          intent.leave(source);
        }
        if (_waiters.isEmpty) {
          remove();
          abort.complete();
        }
        waiter.result.completeError(http.RequestAbortedException(url));
      }),
    );
    return result.future;
  }

  void complete(http.Response response) {
    remove();
    final waiters = _waiters.values.toList();
    _waiters.clear();
    for (final waiter in waiters) {
      intent.leave(waiter.source);
      waiter.result.complete(response);
    }
  }

  void fail(Object error, StackTrace stack) {
    remove();
    final waiters = _waiters.values.toList();
    _waiters.clear();
    for (final waiter in waiters) {
      intent.leave(waiter.source);
      waiter.result.completeError(error, stack);
    }
  }
}
