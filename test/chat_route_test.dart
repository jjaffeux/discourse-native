import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('ChatRoute', () {
    test('round-trips the stable channel and thread identities', () {
      final channel = ChatRoute.channel(9);
      final thread = ChatRoute.thread(channelId: 9, threadId: 3);
      final settings = ChatRoute.info(channelId: 9);
      final members = ChatRoute.info(
        channelId: 9,
        tab: ChatChannelInfoTab.members,
      );

      expect(channel.routeId, 'chat-c-9');
      expect(ChatRoute.parse(channel.routeId), channel);
      expect(thread.routeId, 'chat-c-9-t-3');
      expect(ChatRoute.parse(thread.routeId), thread);
      expect(settings.routeId, 'chat-c-9-info-settings');
      expect(ChatRoute.parse(settings.routeId), settings);
      expect(members.routeId, 'chat-c-9-info-members');
      expect(ChatRoute.parse(members.routeId), members);
    });

    test('rejects aliases, prefixes, suffixes, and invalid IDs', () {
      for (final value in [
        '',
        'chat-c-',
        'chat-c-0',
        'chat-c-01',
        'chat-c--1',
        'chat-c-9-',
        'chat-c-9-t-',
        'chat-c-9-t-0',
        'chat-c-9-t-03',
        'chat-c-9-t-3-extra',
        'chat-c-9-info',
        'chat-c-9-info-other',
        'chat-c-9-info-members-extra',
        'prefix-chat-c-9',
        'chat-c-9999999999999999999999999999999999999999999',
      ]) {
        expect(ChatRoute.parse(value), isNull, reason: value);
      }
    });

    test('factories refuse zero and negative IDs', () {
      for (final id in [0, -1]) {
        expect(() => ChatRoute.channel(id), throwsArgumentError, reason: '$id');
        expect(
          () => ChatRoute.thread(channelId: id, threadId: 9),
          throwsArgumentError,
          reason: 'channel: $id',
        );
        expect(
          () => ChatRoute.thread(channelId: 9, threadId: id),
          throwsArgumentError,
          reason: 'thread: $id',
        );
        expect(
          () => ChatRoute.info(channelId: id),
          throwsArgumentError,
          reason: '$id',
        );
      }
    });
  });

  group('ChatRoute named routes', () {
    test('round-trips canonical positive thread-list channel IDs', () {
      for (final channelId in [1, 9, 9223372036854775807]) {
        final routeId = ChatRoute.channelThreadsRouteId(channelId);

        expect(routeId, 'chat-c-$channelId-threads');
        expect(ChatRoute.channelIdFromThreadsRoute(routeId), channelId);
        expect(ChatRoute.ownsRouteId(routeId), isTrue);
      }
    });

    test('rejects malformed thread-list route spellings', () {
      for (final routeId in [
        '',
        'chat-c--threads',
        'chat-c-0-threads',
        'chat-c-01-threads',
        'chat-c--1-threads',
        'chat-c-+1-threads',
        'chat-c-1.0-threads',
        'chat-c-1e3-threads',
        'chat-c-0x10-threads',
        'chat-c-١-threads',
        'chat-c- 9-threads',
        'chat-c-9 -threads',
        'chat-c-9-thread',
        'prefix-chat-c-9-threads',
        'chat-c-9-threads-extra',
        'chat-c-9-threads\n',
      ]) {
        expect(
          ChatRoute.channelIdFromThreadsRoute(routeId),
          isNull,
          reason: routeId,
        );
        expect(ChatRoute.ownsRouteId(routeId), isFalse, reason: routeId);
      }
      expect(ChatRoute.ownsRouteId(null), isFalse);
    });

    test('declines thread-list IDs above the integer range', () {
      const routeId = 'chat-c-9223372036854775808-threads';
      expect(ChatRoute.channelIdFromThreadsRoute(routeId), isNull);
      expect(ChatRoute.ownsRouteId(routeId), isFalse);
    });

    test('declines thread-list routes above the route length limit', () {
      const maximumDigits =
          ChatRoute.maximumRouteIdLength - 'chat-c--threads'.length;
      for (final digits in [maximumDigits + 1, 16384]) {
        final routeId = 'chat-c-${'9' * digits}-threads';
        expect(
          ChatRoute.channelIdFromThreadsRoute(routeId),
          isNull,
          reason: '$digits digits',
        );
        expect(
          ChatRoute.ownsRouteId(routeId),
          isFalse,
          reason: '$digits digits',
        );
      }
    });

    test('preserves ownership of the other Chat route spellings', () {
      for (final routeId in [
        'chat-c-9',
        'chat-c-9-t-3',
        'chat-c-9-info-settings',
        'chat-c-9-info-members',
        'chat-search',
        'chat-my-threads',
        'chat-browse',
        'chat-channels',
        'chat-starred',
        'chat-direct-messages',
      ]) {
        expect(ChatRoute.ownsRouteId(routeId), isTrue, reason: routeId);
        expect(
          ChatRoute.channelIdFromThreadsRoute(routeId),
          isNull,
          reason: routeId,
        );
      }
    });
  });

  group('ChatLink', () {
    test('reads a link under the forum\'s subfolder, and no other', () {
      final link = ChatLink.parse(
        'https://example.com/forum/chat/c/design/9/t/44',
        siteUrl: 'https://example.com/forum',
      );

      expect(link?.route.channelId, 9);
      expect(link?.route.threadId, 44);
      expect(
        ChatLink.parse(
          'https://example.com/chat/c/design/9',
          siteUrl: 'https://example.com/forum',
        ),
        isNull,
      );
      expect(
        ChatLink.parse(
          'https://example.com/chat/c/design/9',
          siteUrl: 'https://example.com',
        )?.route.channelId,
        9,
      );
    });

    test('parses channel and thread links with optional message anchors', () {
      final cases = <String, (ChatRoute, int?)>{
        'https://meta.discourse.org/chat/c/-/9': (ChatRoute.channel(9), null),
        'https://meta.discourse.org/chat/c/-/9/44': (ChatRoute.channel(9), 44),
        'https://meta.discourse.org/chat/c/bugs/9': (
          ChatRoute.channel(9),
          null,
        ),
        'https://meta.discourse.org/chat/c/-/9/t/3': (
          ChatRoute.thread(channelId: 9, threadId: 3),
          null,
        ),
        'https://meta.discourse.org/chat/c/-/9/t/3/44': (
          ChatRoute.thread(channelId: 9, threadId: 3),
          44,
        ),
        '/chat/c/-/9/t/3/44/?foo=bar#message': (
          ChatRoute.thread(channelId: 9, threadId: 3),
          44,
        ),
        '/chat/c/bugs/9/info/settings': (ChatRoute.info(channelId: 9), null),
        '/chat/c/bugs/9/info/members': (
          ChatRoute.info(channelId: 9, tab: ChatChannelInfoTab.members),
          null,
        ),
      };

      for (final entry in cases.entries) {
        final link = ChatLink.parse(entry.key);
        expect(link, isNotNull, reason: entry.key);
        expect(link!.route, entry.value.$1, reason: entry.key);
        expect(link.messageId, entry.value.$2, reason: entry.key);
      }
    });

    test('rejects nearby web routes instead of claiming them natively', () {
      for (final value in [
        '',
        '/chat',
        '/chat/c/-/0',
        '/chat/c/-/09',
        '/chat/c/-/9/0',
        '/chat/c/-/9/44/extra',
        '/chat/c/-/9/t',
        '/chat/c/-/9/t/0',
        '/chat/c/-/9/t/3/0',
        '/chat/c/-/9/t/3/44/extra',
        '/chat/c/-/9/info',
        '/chat/c/-/9/info/other',
        '/chat/c/-/9/info/members/extra',
        '/t/3/44',
        'ftp://meta.discourse.org/chat/c/-/9',
        'mailto:/chat/c/-/9',
        'https:/chat/c/-/9',
        'https://reader:secret@meta.discourse.org/chat/c/-/9',
      ]) {
        expect(ChatLink.parse(value), isNull, reason: value);
      }
    });

    test('enforces the navigation URL boundary', () {
      expect(ChatLink.parse('/chat/c/-/9?value=${'x' * 2048}'), isNull);
    });
  });

  group('ChatNavigationHandoff', () {
    test('keeps each destination tab separate and retires pending targets', () {
      final handoff = ChatNavigationHandoff();
      addTearDown(handoff.dispose);
      final requests = FakePluginRequestHost();
      const site = 'https://meta.discourse.org';
      final route = ChatRoute.channel(9);
      for (final (tabId, messageId) in [('first', 41), ('second', 42)]) {
        handoff.offer(
          ChatNavigationTarget(
            siteUrl: site,
            route: route,
            tabId: tabId,
            messageId: messageId,
            lease: requests.capture(site),
          ),
        );
      }

      expect(
        handoff.take(siteUrl: site, route: route, tabId: 'source'),
        isNull,
      );
      expect(
        handoff.take(siteUrl: site, route: route, tabId: 'first')?.messageId,
        41,
      );
      expect(handoff.value?.messageId, 42);
      requests.lifecycle.invalidate(site);
      expect(handoff.value, isNull);
      expect(
        handoff.take(siteUrl: site, route: route, tabId: 'second'),
        isNull,
      );
    });

    test('offers and consumes only the matching site and route', () {
      final handoff = ChatNavigationHandoff();
      addTearDown(handoff.dispose);
      final route = ChatRoute.thread(channelId: 9, threadId: 3);
      final target = ChatNavigationTarget(
        siteUrl: 'https://meta.discourse.org',
        route: route,
        messageId: 44,
      );

      handoff.offer(target);

      expect(
        handoff.take(siteUrl: 'https://other.example', route: route),
        isNull,
      );
      expect(handoff.value, same(target));
      expect(
        handoff.take(siteUrl: target.siteUrl, route: ChatRoute.channel(9)),
        isNull,
      );
      expect(handoff.take(siteUrl: target.siteUrl, route: route), same(target));
      expect(handoff.value, isNull);
    });

    test('taking a target does not re-enter listeners', () {
      final handoff = ChatNavigationHandoff();
      addTearDown(handoff.dispose);
      final route = ChatRoute.thread(channelId: 9, threadId: 3);
      var notifications = 0;
      handoff.addListener(() => notifications++);

      handoff.offer(
        ChatNavigationTarget(
          siteUrl: 'https://meta.discourse.org',
          route: route,
          messageId: 44,
        ),
      );
      expect(notifications, 1);

      expect(
        handoff.take(siteUrl: 'https://meta.discourse.org', route: route),
        isNotNull,
      );
      expect(notifications, 1);
    });
  });
}
