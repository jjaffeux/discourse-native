import 'dart:async';

import 'package:discourse_native/src/data/discourse_api.dart';
import 'package:discourse_native/src/data/discourse_request_coordinator.dart';
import 'package:discourse_native/src/data/discourse_transport.dart';
import 'package:discourse_native/src/data/http_transport.dart';
import 'package:discourse_native/src/data/live_channels.dart';
import 'package:discourse_native/src/data/origin_cooldown.dart';
import 'package:discourse_native/src/models/composer_upload.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/plugin_api/core_plugin_host.dart';
import 'package:discourse_native/src/plugins/chat/chat_api_client.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_preview.dart';
import 'package:discourse_native/src/plugins/chat/chat_send_coordinator.dart';
import 'package:discourse_native/src/plugins/chat/chat_stream_target.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';
import 'support/manual_scheduler.dart';

const _site = 'https://meta.discourse.org';

void main() {
  group('DefaultChatSendCoordinator', () {
    for (final target in <ChatStreamTarget>[
      const ChatChannelTarget(9),
      const ChatThreadTarget(channelId: 9, threadId: 12),
    ]) {
      test(
        'retries ${target.storageKey} only after cooldown with its original payload',
        () async {
          final scheduler = ManualScheduler();
          const refusal = WriteException(
            WriteFailure.rateLimited,
            statusCode: 429,
            retryAfter: Duration(seconds: 30),
          );
          final api = FakeDiscourseApi(chatSendFailure: refusal);
          final projection = _Projection()
            ..messageContext = (topicId: 10, postIds: [20]);
          final coordinator = DefaultChatSendCoordinator(
            api: api,
            requests: _Requests(),
            host: projection.host,
            cooldownFactory: () => OriginCooldown(
              clock: scheduler.now,
              timerFactory: scheduler.createTimer,
            ),
          );
          addTearDown(coordinator.dispose);
          final first = coordinator.sendMessage(
            _site,
            target,
            OutgoingChatMessage.text(
              '  original raw\n',
              uploads: const [
                ComposerUploadResult(
                  id: 51,
                  url: '/file.txt',
                  originalFilename: 'file.txt',
                  shortUrl: 'upload://file',
                ),
              ],
              replyTo: const ChatReplyTo(
                id: 7,
                excerpt: 'reply',
                userId: 8,
                username: 'sam',
              ),
            ),
          )!;
          expect(await first.settled, ChatSendResult.failed);
          expect(projection.staged.single.sendFailure, same(refusal));
          expect(projection.staged.single.retryWaiting, isTrue);
          expect(
            coordinator.retryMessage(_site, target, first.stagedId),
            isNull,
          );
          scheduler.advance(const Duration(seconds: 29));
          expect(
            coordinator.retryMessage(_site, target, first.stagedId),
            isNull,
          );
          expect(api.chatMessagesSent, hasLength(1));
          scheduler.advance(const Duration(seconds: 1));
          expect(projection.staged.single.retryWaiting, isFalse);
          expect(api.chatMessagesSent, hasLength(1));
          api.chatSendFailure = null;
          final gate = Completer<void>();
          api.chatSendGate = gate;
          final retry = coordinator.retryMessage(
            _site,
            target,
            first.stagedId,
          )!;
          expect(
            coordinator.retryMessage(_site, target, first.stagedId),
            isNull,
          );
          await Future<void>.delayed(Duration.zero);
          expect(api.chatMessagesSent, hasLength(2));
          final original = api.chatMessagesSent.first;
          final resent = api.chatMessagesSent.last;
          expect(
            [
              resent.siteUrl,
              resent.channelId,
              resent.threadId,
              resent.message,
              resent.inReplyToId,
              resent.stagedId,
              resent.clientCreatedAt,
              resent.contextTopicId,
              resent.contextPostIds,
              resent.uploadIds,
            ],
            [
              original.siteUrl,
              original.channelId,
              original.threadId,
              original.message,
              original.inReplyToId,
              original.stagedId,
              original.clientCreatedAt,
              original.contextTopicId,
              original.contextPostIds,
              original.uploadIds,
            ],
          );
          expect(
            projection.staged.single.delivery,
            ChatMessageDelivery.sending,
          );
          gate.complete();
          expect(await retry.settled, ChatSendResult.sent);
          expect(scheduler.activeTimerCount, 0);
        },
      );
    }

    test(
      'a repeated rate limit starts a new wait and an uncertain retry cannot be resent',
      () async {
        final scheduler = ManualScheduler();
        final api = FakeDiscourseApi(
          chatSendFailure: const WriteException(
            WriteFailure.rateLimited,
            retryAfter: Duration(seconds: 10),
          ),
        );
        final projection = _Projection();
        final coordinator = DefaultChatSendCoordinator(
          api: api,
          requests: _Requests(),
          host: projection.host,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.dispose);
        const target = ChatChannelTarget(9);
        final first = coordinator.sendMessage(
          _site,
          target,
          OutgoingChatMessage.text('hello'),
        )!;
        await first.settled;
        scheduler.advance(const Duration(seconds: 10));
        final retry = coordinator.retryMessage(_site, target, first.stagedId)!;
        expect(await retry.settled, ChatSendResult.failed);
        expect(projection.staged.single.retryWaiting, isTrue);
        expect(coordinator.retryMessage(_site, target, first.stagedId), isNull);
        scheduler.advance(const Duration(seconds: 10));
        expect(api.chatMessagesSent, hasLength(2));
        api.chatSendFailure = const WriteException(WriteFailure.unreachable);
        final uncertain = coordinator.retryMessage(
          _site,
          target,
          first.stagedId,
        )!;
        expect(await uncertain.settled, ChatSendResult.failed);
        expect(coordinator.retryMessage(_site, target, first.stagedId), isNull);
        expect(api.chatMessagesSent, hasLength(3));
        expect(scheduler.activeTimerCount, 0);
      },
    );

    test('a send that never reached the site can be retried at once', () async {
      final scheduler = ManualScheduler();
      const offline = WriteException(WriteFailure.unreachable, notSent: true);
      final api = FakeDiscourseApi(chatSendFailure: offline);
      final projection = _Projection();
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: _Requests(),
        host: projection.host,
        cooldownFactory: () => OriginCooldown(
          clock: scheduler.now,
          timerFactory: scheduler.createTimer,
        ),
      );
      addTearDown(coordinator.dispose);
      const target = ChatChannelTarget(9);
      final first = coordinator.sendMessage(
        _site,
        target,
        OutgoingChatMessage.text('hello'),
      )!;
      expect(await first.settled, ChatSendResult.failed);
      expect(projection.staged.single.sendFailure, same(offline));
      expect(projection.staged.single.retryWaiting, isFalse);
      expect(scheduler.activeTimerCount, 0);

      api.chatSendFailure = null;
      final retry = coordinator.retryMessage(_site, target, first.stagedId)!;
      expect(coordinator.retryMessage(_site, target, first.stagedId), isNull);
      expect(await retry.settled, ChatSendResult.sent);
      expect(api.chatMessagesSent.map((call) => call.stagedId), [
        first.stagedId,
        first.stagedId,
      ]);
    });

    test(
      'an unhinted rate limit that pauses the origin stays locked until it admits again',
      () async {
        final scheduler = ManualScheduler();
        final sends = <http.Request>[];
        final transport = DiscourseTransport(
          SafeHttpClient.owned(
            MockClient((request) async {
              sends.add(request);
              return sends.length == 1
                  ? http.Response('{}', 429)
                  : http.Response('{"message_id":5}', 200);
            }),
          ),
          const Duration(seconds: 1),
          1024,
          coordinator: DiscourseRequestCoordinator(
            defaultRateLimitCooldown: const Duration(seconds: 40),
            cooldownFactory: () => OriginCooldown(
              clock: scheduler.now,
              timerFactory: scheduler.createTimer,
            ),
          ),
        );
        addTearDown(transport.close);
        final projection = _Projection();
        final coordinator = DefaultChatSendCoordinator(
          api: ChatApiClient(DiscourseApi(transport: transport)),
          requests: _Requests(),
          host: projection.host,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.dispose);
        const target = ChatChannelTarget(9);
        final first = coordinator.sendMessage(
          _site,
          target,
          OutgoingChatMessage.text('hello'),
        )!;
        expect(await first.settled, ChatSendResult.failed);

        scheduler.advance(const Duration(seconds: 39));
        expect(projection.staged.single.retryWaiting, isTrue);
        expect(coordinator.retryMessage(_site, target, first.stagedId), isNull);

        scheduler.advance(const Duration(seconds: 1));
        expect(projection.staged.single.retryWaiting, isFalse);
        final retry = coordinator.retryMessage(_site, target, first.stagedId)!;
        expect(await retry.settled, ChatSendResult.sent);
        expect(sends, hasLength(2));
      },
    );

    test(
      'a refusal without retryAfter waits a second on its own stream',
      () async {
        final scheduler = ManualScheduler();
        final api = FakeDiscourseApi(
          chatSendFailure: const WriteException(WriteFailure.rateLimited),
        );
        final projection = _Projection();
        final coordinator = DefaultChatSendCoordinator(
          api: api,
          requests: _Requests(),
          host: projection.host,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.dispose);
        const target = ChatChannelTarget(9);
        final first = coordinator.sendMessage(
          _site,
          target,
          OutgoingChatMessage.text('hello'),
        )!;
        expect(await first.settled, ChatSendResult.failed);
        expect(projection.staged.single.retryWaiting, isTrue);
        expect(coordinator.retryMessage(_site, target, first.stagedId), isNull);

        scheduler.advance(const Duration(seconds: 1));
        api.chatSendFailure = null;
        expect(
          coordinator.retryMessage(
            _site,
            const ChatThreadTarget(channelId: 9, threadId: 12),
            first.stagedId,
          ),
          isNull,
        );
        final retry = coordinator.retryMessage(_site, target, first.stagedId)!;
        expect(await retry.settled, ChatSendResult.sent);
        expect(api.chatMessagesSent, hasLength(2));
      },
    );

    test('sends an upload-only message', () async {
      final api = FakeDiscourseApi();
      final projection = _Projection();
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: _Requests(),
        host: projection.host,
      );
      addTearDown(coordinator.dispose);

      final send = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text(
          ' \n',
          uploads: const [
            ComposerUploadResult(
              id: 51,
              url: '/file.txt',
              originalFilename: 'file.txt',
              shortUrl: 'upload://file',
            ),
          ],
        ),
      )!;

      expect(await send.settled, ChatSendResult.sent);
      expect(api.chatMessagesSent.single.uploadIds, [51]);
    });

    for (final retirement in ['channel', 'account', 'dispose']) {
      test('cancels retry cooldown on $retirement retirement', () async {
        final scheduler = ManualScheduler();
        final api = FakeDiscourseApi(
          chatSendFailure: const WriteException(
            WriteFailure.rateLimited,
            retryAfter: Duration(seconds: 30),
          ),
        );
        final projection = _Projection();
        final coordinator = DefaultChatSendCoordinator(
          api: api,
          requests: _Requests(),
          host: projection.host,
          cooldownFactory: () => OriginCooldown(
            clock: scheduler.now,
            timerFactory: scheduler.createTimer,
          ),
        );
        addTearDown(coordinator.dispose);
        const target = ChatChannelTarget(9);
        final send = coordinator.sendMessage(
          _site,
          target,
          OutgoingChatMessage.text('hello'),
        )!;
        await send.settled;
        expect(scheduler.activeTimerCount, 1);
        switch (retirement) {
          case 'channel':
            coordinator.cancelChannel(_site, 9);
          case 'account':
            coordinator.forget(_site);
          case 'dispose':
            coordinator.dispose();
        }
        expect(scheduler.activeTimerCount, 0);
        scheduler.advance(const Duration(minutes: 1));
        expect(coordinator.retryMessage(_site, target, send.stagedId), isNull);
        expect(api.chatMessagesSent, hasLength(1));
      });
    }

    test('does not retry a stale account lease after cooldown', () async {
      final api = FakeDiscourseApi(
        chatSendFailure: const WriteException(
          WriteFailure.rateLimited,
          retryAfter: Duration.zero,
        ),
      );
      final requests = _Requests();
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: requests,
        host: _Projection().host,
      );
      addTearDown(coordinator.dispose);
      const target = ChatChannelTarget(9);
      final send = coordinator.sendMessage(
        _site,
        target,
        OutgoingChatMessage.text('hello'),
      )!;
      await send.settled;
      requests.generation++;
      expect(coordinator.retryMessage(_site, target, send.stagedId), isNull);
      expect(api.chatMessagesSent, hasLength(1));
    });

    test('stages synchronously and pumps each stream in FIFO order', () async {
      final sendGate = Completer<void>();
      final api = FakeDiscourseApi(
        chatSendGate: sendGate,
        chatSentMessageId: 42,
      );
      final requests = _Requests();
      final projection = _Projection();
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: requests,
        host: projection.host,
        clock: () => DateTime.utc(2026, 5, 5, 10, 2),
      );
      addTearDown(coordinator.dispose);

      final first = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text('first'),
      )!;
      final second = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text('second'),
      )!;

      expect(projection.staged.map((message) => message.optimisticRaw), [
        'first',
        'second',
      ]);
      expect(projection.staged.map((message) => message.id), [-1, -2]);
      expect(first.stagedId, 'native-1777975320000000-0');
      expect(second.stagedId, 'native-1777975320000000-1');
      expect(api.chatMessagesSent, isEmpty);

      await Future<void>.delayed(Duration.zero);
      expect(api.chatMessagesSent.map((call) => call.message), ['first']);

      sendGate.complete();
      expect(await first.settled, ChatSendResult.sent);
      expect(await second.settled, ChatSendResult.sent);
      expect(api.chatMessagesSent.map((call) => call.message), [
        'first',
        'second',
      ]);
      expect(projection.sent.map((completion) => completion.stagedId), [
        first.stagedId,
        second.stagedId,
      ]);
    });

    test('pumps different stream queues concurrently', () async {
      final sendGate = Completer<void>();
      final api = FakeDiscourseApi(chatSendGate: sendGate);
      final projection = _Projection();
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: _Requests(),
        host: projection.host,
      );
      addTearDown(coordinator.dispose);

      final first = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text('nine'),
      )!;
      final second = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(10),
        OutgoingChatMessage.text('ten'),
      )!;
      await Future<void>.delayed(Duration.zero);

      expect(api.chatMessagesSent.map((call) => call.channelId).toSet(), {
        9,
        10,
      });

      sendGate.complete();
      expect(await first.settled, ChatSendResult.sent);
      expect(await second.settled, ChatSendResult.sent);
    });

    test(
      'every reentrant send boundary retires before the replacement can send',
      () async {
        for (final boundary in [
          'preview',
          'stage',
          'context',
          'subscribe',
          'markSent',
        ]) {
          final api = FakeDiscourseApi();
          final requests = _Requests();
          final projection = _Projection();
          final tracker = _LiveChannels();
          final replacementTracker = _LiveChannels();
          final coordinator = DefaultChatSendCoordinator(
            api: api,
            requests: requests,
            host: projection.host,
          );
          addTearDown(coordinator.dispose);
          coordinator.attachTracker(_site, tracker);
          void replaceAccount() {
            requests.generation++;
            coordinator.forget(_site);
            coordinator.attachTracker(_site, replacementTracker);
          }

          switch (boundary) {
            case 'preview':
              projection.onPreview = replaceAccount;
            case 'stage':
              projection.onStage = replaceAccount;
            case 'context':
              projection.onContext = replaceAccount;
            case 'subscribe':
              tracker.onSubscribe = replaceAccount;
            case 'markSent':
              projection.onMarkSent = replaceAccount;
          }
          final retired = coordinator.sendMessage(
            _site,
            const ChatChannelTarget(9),
            OutgoingChatMessage.text('retired intent'),
          );
          if (boundary == 'preview') {
            expect(retired, isNull);
            expect(projection.staged, isEmpty);
          } else {
            expect(await retired!.settled, ChatSendResult.cancelled);
          }
          expect(projection.sentNotifications, 0, reason: boundary);
          expect(tracker.hasListener('/chat/9'), isFalse);
          expect(replacementTracker.hasListener('/chat/9'), isFalse);
          expect(api.chatMessagesSent.length, boundary == 'markSent' ? 1 : 0);
          if (boundary != 'markSent') {
            expect(requests.credentialsStarted.isCompleted, isFalse);
          }
          projection.onPreview = null;
          projection.onStage = null;
          projection.onContext = null;
          projection.onMarkSent = null;
          final valid = coordinator.sendMessage(
            _site,
            const ChatChannelTarget(9),
            OutgoingChatMessage.text('replacement intent'),
          )!;
          expect(await valid.settled, ChatSendResult.sent);
          expect(api.chatMessagesSent.last.message, 'replacement intent');
          expect(projection.sentNotifications, 1);
          expect(replacementTracker.hasListener('/chat/9'), isTrue);
        }
      },
    );

    for (final retirement in [
      'invalidate',
      'forget',
      'cancelChannel',
      'dispose',
    ]) {
      test(
        'cancels staging on $retirement without reading credentials',
        () async {
          final api = FakeDiscourseApi();
          final requests = _Requests();
          final projection = _Projection();
          final tracker = _LiveChannels();
          final coordinator = DefaultChatSendCoordinator(
            api: api,
            requests: requests,
            host: projection.host,
          );
          addTearDown(coordinator.dispose);
          coordinator.attachTracker(_site, tracker);
          projection.onStage = () {
            switch (retirement) {
              case 'invalidate':
                requests.generation++;
              case 'forget':
                coordinator.forget(_site);
              case 'cancelChannel':
                coordinator.cancelChannel(_site, 9);
              case 'dispose':
                coordinator.dispose();
            }
          };
          final retired = coordinator.sendMessage(
            _site,
            const ChatChannelTarget(9),
            OutgoingChatMessage.text('retired intent'),
          )!;
          expect(await retired.settled, ChatSendResult.cancelled);
          expect(requests.credentialsStarted.isCompleted, isFalse);
          expect(api.chatMessagesSent, isEmpty);
          expect(tracker.hasListener('/chat/9'), isFalse);
        },
      );
    }

    test('captures topic context with each queued send', () async {
      final sendGate = Completer<void>();
      final api = FakeDiscourseApi(chatSendGate: sendGate);
      final projection = _Projection()
        ..messageContext = (topicId: 31, postIds: [101, 102, 103]);
      final coordinator = DefaultChatSendCoordinator(
        api: api,
        requests: _Requests(),
        host: projection.host,
      );
      addTearDown(coordinator.dispose);

      final first = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text('first'),
      )!;
      projection.messageContext = (topicId: 32, postIds: [201, 202]);
      final second = coordinator.sendMessage(
        _site,
        const ChatChannelTarget(9),
        OutgoingChatMessage.text('second'),
      )!;

      await Future<void>.delayed(Duration.zero);
      sendGate.complete();
      expect(await first.settled, ChatSendResult.sent);
      expect(await second.settled, ChatSendResult.sent);
      expect(api.chatMessagesSent.map((call) => call.contextTopicId), [31, 32]);
      expect(api.chatMessagesSent.map((call) => call.contextPostIds), [
        [101, 102, 103],
        [201, 202],
      ]);
    });

    test(
      'forget cancels the active credential wait and queued sends',
      () async {
        final credentialGate = Completer<void>();
        final requests = _Requests(credentialsGate: credentialGate);
        final api = FakeDiscourseApi();
        final coordinator = DefaultChatSendCoordinator(
          api: api,
          requests: requests,
          host: _Projection().host,
        );
        addTearDown(coordinator.dispose);

        final first = coordinator.sendMessage(
          _site,
          const ChatChannelTarget(9),
          OutgoingChatMessage.text('first'),
        )!;
        final second = coordinator.sendMessage(
          _site,
          const ChatChannelTarget(9),
          OutgoingChatMessage.text('second'),
        )!;
        await requests.credentialsStarted.future;

        coordinator.forget(_site);

        expect(await first.settled, ChatSendResult.cancelled);
        expect(await second.settled, ChatSendResult.cancelled);
        credentialGate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(api.chatMessagesSent, isEmpty);
      },
    );

    test(
      'correlates sent events and releases the temporary listener',
      () async {
        final api = FakeDiscourseApi(chatSentMessageId: 42);
        final projection = _Projection();
        final tracker = _LiveChannels();
        final coordinator = DefaultChatSendCoordinator(
          api: api,
          requests: _Requests(),
          host: projection.host,
        );
        addTearDown(coordinator.dispose);
        coordinator.attachTracker(_site, tracker);

        final sending = coordinator.sendMessage(
          _site,
          const ChatChannelTarget(9),
          OutgoingChatMessage.text('hello'),
        )!;
        final payload = <String, dynamic>{'id': 42};

        tracker.deliver('/chat/9', {
          'type': 'sent',
          'staged_id': sending.stagedId,
          'chat_message': payload,
        });

        expect(projection.reconciled, [
          (stagedId: sending.stagedId, payload: payload),
        ]);
        expect(tracker.hasListener('/chat/9'), isFalse);
        expect(await sending.settled, ChatSendResult.sent);
      },
    );
  });
}

final class _Projection {
  final staged = <ChatMessage>[];
  final sent = <({String stagedId, int? serverId})>[];
  final reconciled = <({String stagedId, Object? payload})>[];
  final _unsettledTargets = <ChatStreamTarget>{};
  ChatMessageContext? messageContext;
  void Function()? onPreview;
  void Function()? onStage;
  void Function()? onContext;
  void Function()? onMarkSent;
  int sentNotifications = 0;

  late final host = ChatSendCoordinatorHost(
    outgoing: (_, _, stagedId) =>
        staged.where((m) => m.stagedId == stagedId).firstOrNull,
    setRetryState: (_, _, stagedId, {required sending, required waiting}) {
      final index = staged.indexWhere((m) => m.stagedId == stagedId);
      if (index < 0) return;
      final held = staged[index];
      staged[index] = held.withSendState(
        delivery: sending
            ? ChatMessageDelivery.sending
            : ChatMessageDelivery.failed,
        error: sending ? null : held.sendError,
        failure: sending ? null : held.sendFailure,
        retryWaiting: waiting,
      );
    },
    isDisposed: () => false,
    canSend: (_, _) => true,
    currentUserFor: (_) =>
        const DiscourseUser(id: 7, username: 'reader', staff: false),
    projectPreview: (_, message) {
      onPreview?.call();
      return SourceFallback(
        message.raw,
        ChatPreviewFallbackReason.internalFailure,
      );
    },
    stage: (_, target, message) {
      staged.add(message);
      _unsettledTargets.add(target);
      onStage?.call();
    },
    markSent: (_, _, stagedId, serverId) {
      sent.add((stagedId: stagedId, serverId: serverId));
      onMarkSent?.call();
    },
    markFailed: (_, target, stagedId, failure) {
      final index = staged.indexWhere((m) => m.stagedId == stagedId);
      staged[index] = staged[index].withSendState(
        delivery: ChatMessageDelivery.failed,
        failure: failure,
        error: failure.message,
      );
      _unsettledTargets.remove(target);
      return false;
    },
    onSent: (_, _) {
      sentNotifications++;
    },
    hasUnsettledMessages: (_, target) => _unsettledTargets.contains(target),
    reconcileSentEvent: (_, target, stagedId, payload) {
      reconciled.add((stagedId: stagedId, payload: payload));
      _unsettledTargets.remove(target);
    },
    messageContextFor: (_) {
      onContext?.call();
      return messageContext;
    },
  );
}

final class _Requests implements PluginRequestHost {
  _Requests({this.credentialsGate});

  final Completer<void>? credentialsGate;
  final credentialsStarted = Completer<void>();
  int generation = 0;

  @override
  PluginSiteLease capture(String siteUrl) => _Lease(this, generation);

  @override
  Future<PluginRequestCredentials> credentialsFor(String siteUrl) async {
    if (!credentialsStarted.isCompleted) credentialsStarted.complete();
    await credentialsGate?.future;
    return const PluginRequestCredentials(apiKey: 'key', clientId: 'client');
  }

  @override
  Future<PluginWriteCredential> writeCredentialFor(String siteUrl) async => (
    credentials: const PluginRequestCredentials(apiKey: 'key', clientId: ''),
    failure: null,
  );
}

final class _Lease implements PluginSiteLease {
  const _Lease(this.requests, this.generation);

  final _Requests requests;
  final int generation;

  @override
  bool get isCurrent => requests.generation == generation;

  @override
  bool commit(void Function() mutation) {
    if (!isCurrent) return false;
    mutation();
    return true;
  }

  @override
  void Function() onRetire(void Function() observer) {
    if (!isCurrent) observer();
    return () {};
  }
}

final class _LiveChannels implements PluginLiveChannelHandle {
  void Function()? onSubscribe;
  final _listeners =
      <String, List<void Function(Object? data, int messageId)>>{};

  @override
  PluginLiveChannelSubscription subscribe(
    String channel,
    void Function(Object? data, int messageId) onMessage, {
    int? lastId,
  }) {
    (_listeners[channel] ??= []).add(onMessage);
    onSubscribe?.call();
    return _LiveSubscription(() => _listeners[channel]?.remove(onMessage));
  }

  void deliver(String channel, Object? data) {
    for (final listener in List.of(
      _listeners[channel] ?? const <void Function(Object?, int)>[],
    )) {
      listener(data, 1);
    }
  }

  bool hasListener(String channel) => _listeners[channel]?.isNotEmpty ?? false;
}

final class _LiveSubscription implements PluginLiveChannelSubscription {
  _LiveSubscription(this._cancel);

  final void Function() _cancel;
  bool _cancelled = false;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancel();
  }
}
