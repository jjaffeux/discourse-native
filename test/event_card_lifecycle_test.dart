import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_card.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_data.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/event_fixtures.dart';

void main() {
  const read = 'GET /discourse-post-event/events/42.json';
  const channel = '/discourse-post-event/700';
  late EventTestPorts ports;
  late Map<String, dynamic> current;
  late EventNavigation navigation;

  void resetPorts() {
    ports = EventTestPorts();
    current = eventJson(overrides: {'watching_invitee': watching()});
    ports.transport.responders[read] = (_) => {'event': current};
    navigation = EventNavigation(
      host: _Routes(),
      editor: PluginPostEditorHost(
        open: (_, _, {focusText, editReason}) => false,
      ),
      controller: ports.controller,
    );
  }

  setUp(resetPorts);
  tearDown(() => ports.close());

  Future<void> pumpCard(
    WidgetTester tester,
    PostEvent seed, {
    String site = eventSite,
    EventTestPorts? owner,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PostEventCard(
            site: site,
            event: seed,
            controller: (owner ?? ports).controller,
            navigation: navigation,
          ),
        ),
      ),
    ),
  );

  void forget() {
    ports.requests.forget(eventSite);
    ports.requests.apiKeys[eventSite] = 'replacement-key';
    ports.controller.forget(eventSite);
  }

  Finder attendanceMenu(bool withdraw) => find.byTooltip(
    withdraw ? 'Event actions' : 'Choose recurring attendance',
  );

  Finder attendanceChoice(bool withdraw) => find.widgetWithText(
    withdraw ? DDropdownMenuItem : DDropdownMenuCheckboxItem,
    withdraw ? 'Remove my response' : 'Every occurrence',
  );

  testWidgets(
    'each event ownership change retires both attendance menu actions',
    (tester) async {
      for (final replacement in [
        'event',
        'site',
        'controller',
        'account',
        'reconnect',
      ]) {
        for (final withdraw in [false, true]) {
          if (withdraw) {
            ports.close();
            resetPorts();
          }
          current = eventJson(
            overrides: {
              'is_public': true,
              'is_private': false,
              'watching_invitee': watching(),
            },
          );
          final seed = PostEvent.decode(current)!;
          await pumpCard(tester, seed);
          await tester.pumpAndSettle();
          final cardState = tester.state(find.byType(PostEventCard));
          final peer = ports.controller.acquire(eventSite, seed);
          addTearDown(peer.dispose);
          final menu = attendanceMenu(withdraw);
          final menuState = tester.state(menu);
          final choiceItem = attendanceChoice(withdraw);
          await tester.tap(menu);
          await tester.pumpAndSettle();
          expect(choiceItem, findsOneWidget);

          final nextPorts = replacement == 'controller'
              ? EventTestPorts()
              : ports;
          if (nextPorts != ports) addTearDown(nextPorts.close);
          final nextSite = replacement == 'site'
              ? 'https://other.example'
              : eventSite;
          final nextId = replacement == 'event' ? 43 : 42;
          final nextTopic = replacement == 'event' ? 701 : 700;
          final nextJson = {
            ...current,
            'id': nextId,
            'name': 'Replacement event',
            'watching_invitee': {...watching(), 'id': 84},
            'post': {
              'id': nextId,
              'topic': {'id': nextTopic, 'title': 'Replacement topic'},
            },
          };
          nextPorts
                  .transport
                  .responders['GET /discourse-post-event/events/$nextId.json'] =
              (_) => {'event': nextJson};
          if (replacement == 'account') {
            ports.requests.forget(eventSite);
            ports.requests.apiKeys[eventSite] = 'replacement-key';
            ports.controller.pluginCurrentUserRefreshed(eventSite);
          } else if (replacement == 'reconnect') {
            forget();
          }
          final nextSeed = PostEvent.decode(nextJson)!;
          final nextPeer = nextPorts.controller.acquire(nextSite, nextSeed);
          addTearDown(nextPeer.dispose);
          await nextPeer.refresh();
          await pumpCard(tester, nextSeed, site: nextSite, owner: nextPorts);
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(PostEventCard)), same(cardState));
          expect(tester.state(menu), same(menuState));
          expect(find.text('Replacement event'), findsOneWidget);

          await tester.tap(choiceItem);
          await tester.pumpAndSettle();
          expect(ports.transport.writes, isEmpty);
          expect(nextPorts.transport.writes, isEmpty, reason: replacement);
          expect(nextPeer.authoritative, isTrue);

          final method = withdraw ? 'DELETE' : 'PUT';
          final path = '/discourse-post-event/events/$nextId/invitees/84.json';
          nextPorts.transport.responses['$method $path'] = {};
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await tester.tap(choiceItem);
          await tester.pumpAndSettle();
          final request = nextPorts.transport.writes.single;
          expect(
            (request.method, request.siteUrl, request.path),
            (method, nextSite, path),
          );
          expect(request.apiKey, nextPorts.requests.apiKeys[nextSite]);
          expect(
            request.body,
            withdraw
                ? <String, Object?>{}
                : {
                    'invitee': {'status': 'going', 'recurring': true},
                  },
          );
          expect(nextPorts.posts.lanes, isEmpty);

          await tester.pumpWidget(const SizedBox.shrink());
          peer.dispose();
          expect(
            nextPorts.channels.subscriberCount(
              '/discourse-post-event/$nextTopic',
            ),
            1,
          );
          nextPeer.dispose();
          expect(ports.channels.channels, isEmpty);
          expect(nextPorts.channels.channels, isEmpty);
          expect(tester.takeException(), isNull);
        }
        ports.close();
        resetPorts();
      }
    },
  );

  for (final withdraw in [false, true]) {
    testWidgets(
      '${withdraw ? 'withdrawal' : 'recurring RSVP'} remains valid through a live update and an ordinary card rebuild',
      (tester) async {
        current = eventJson(
          overrides: {
            'is_public': true,
            'is_private': false,
            'watching_invitee': watching(),
          },
        );
        final seed = PostEvent.decode(current)!;
        await pumpCard(tester, seed);
        await tester.pumpAndSettle();
        final peer = ports.controller.acquire(eventSite, seed);
        addTearDown(peer.dispose);
        await tester.tap(attendanceMenu(withdraw));
        await tester.pumpAndSettle();

        current = {...current, 'name': 'Live update'};
        ports.channels.deliver(channel, {'id': 42});
        await peer.refresh();
        await pumpCard(tester, PostEvent.decode(current)!);
        await tester.pumpAndSettle();
        expect(find.text('Live update'), findsOneWidget);
        final method = withdraw ? 'DELETE' : 'PUT';
        const path = '/discourse-post-event/events/42/invitees/83.json';
        ports.transport.responders['$method $path'] = (_) {
          current = {
            ...current,
            'watching_invitee': withdraw ? null : watching(recurring: true),
          };
          return {};
        };

        await tester.tap(attendanceChoice(withdraw));
        await tester.pumpAndSettle();

        final request = ports.transport.writes.single;
        expect(
          (request.method, request.path, request.apiKey),
          (method, path, 'key'),
        );
        expect(
          request.body,
          withdraw
              ? <String, Object?>{}
              : {
                  'invitee': {'status': 'going', 'recurring': true},
                },
        );
        expect(peer.event!.watching?.recurring, withdraw ? null : true);
        expect(peer.error, isNull);
        expect(ports.posts.lanes, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(ports.channels.subscriberCount(channel), 1);
        peer.dispose();
        expect(ports.channels.channels, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'RSVP controls stay disabled until the post-write re-read lands',
    (tester) async {
      current = eventJson();
      await pumpCard(tester, PostEvent.decode(current)!);
      await tester.pumpAndSettle();
      const create = 'POST /discourse-post-event/events/42/invitees.json';
      final reread = Completer<Map<String, dynamic>>();
      ports.transport.responders[create] = (_) {
        current = {
          ...current,
          'watching_invitee': watching(status: 'interested'),
        };
        ports.transport.responders[read] = (_) => reread.future;
        return {'invitee': watching(status: 'interested')};
      };
      DToggle toggle(String label) =>
          tester.widget<DToggle>(find.widgetWithText(DToggle, label));
      DButton going() =>
          tester.widget<DButton>(find.widgetWithText(DButton, 'Going'));

      final reads = ports.transport.reads.length;
      await tester.tap(find.text('Interested'));
      await tester.pump();
      await tester.pump();
      expect(ports.transport.writes, hasLength(1));
      expect(ports.transport.reads, hasLength(reads + 1));
      expect(toggle('Interested').enabled, isFalse);
      expect(toggle('Not going').enabled, isFalse);
      expect(going().onPressed, isNull);
      expect(find.byType(DProgress), findsOneWidget);

      await tester.tap(find.text('Not going'), warnIfMissed: false);
      await tester.pump();
      expect(ports.transport.writes, hasLength(1));

      reread.complete({'event': current});
      await tester.pumpAndSettle();
      expect(toggle('Interested').pressed, isTrue);
      expect(toggle('Not going').enabled, isTrue);
      expect(going().onPressed, isNotNull);
      expect(find.byType(DProgress), findsNothing);
      expect(ports.transport.writes, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  // status.gjs changeWatchingInviteeStatus: choosing the status already held
  // leaves a public event, through invitees_controller.rb#destroy.
  testWidgets('tapping the answer already given takes it back', (tester) async {
    current = eventJson(
      overrides: {
        'status': 'public',
        'is_public': true,
        'is_private': false,
        'watching_invitee': watching(status: 'interested'),
      },
    );
    await pumpCard(tester, PostEvent.decode(current)!);
    await tester.pumpAndSettle();
    const path = '/discourse-post-event/events/42/invitees/83.json';
    ports.transport.responders['DELETE $path'] = (_) {
      current = {...current, 'watching_invitee': null};
      return {'success': 'OK'};
    };
    ports.transport.responders['PUT $path'] = (_) => {
      'invitee': watching(status: 'interested'),
    };

    await tester.tap(find.text('Interested'));
    await tester.pumpAndSettle();

    expect(ports.transport.writes.single.method, 'DELETE');
    expect(
      tester
          .widget<DToggle>(find.widgetWithText(DToggle, 'Interested'))
          .pressed,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('rebuild isolation', () {
    Map<String, dynamic> eventFor(int id, {String? name}) => eventJson(
      overrides: {
        'id': id,
        'name': name ?? 'Event $id',
        'watching_invitee': watching(),
        'post': {
          'id': id,
          'post_number': 1,
          'topic': {'id': 1000 + id, 'title': 'Topic $id'},
        },
      },
    );

    Future<void> pumpCards(WidgetTester tester, List<int> ids) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final id in ids)
                      PostEventCard(
                        key: ValueKey(id),
                        site: eventSite,
                        event: PostEvent.decode(eventFor(id))!,
                        controller: ports.controller,
                        navigation: navigation,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );

    /// Builds of each already-mounted card's [EventCard] from now on, keyed by
    /// event ID in the order the cards first rebuilt. `builtOnce` cannot tell
    /// a rebuild apart: the framework records it only while rebuilds print.
    Map<int, int> countRebuilds() {
      final rebuilds = <int, int>{};
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        previous?.call(element, builtOnce);
        if (element.widget case EventCard(:final event)) {
          rebuilds.update(event.id, (count) => count + 1, ifAbsent: () => 1);
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);
      return rebuilds;
    }

    testWidgets(
      'hydrating twenty cards rebuilds each card once, when its own event loads',
      (tester) async {
        final ids = [for (var id = 100; id < 120; id++) id];
        final loads = {for (final id in ids) id: Completer<Object?>()};
        for (final id in ids) {
          ports
              .transport
              .responders['GET /discourse-post-event/events/$id.json'] = (_) =>
              loads[id]!.future;
        }
        await pumpCards(tester, ids);
        await tester.pumpAndSettle();
        expect(ports.transport.reads.map((request) => request.path), [
          for (final id in ids) '/discourse-post-event/events/$id.json',
        ]);
        final rebuilds = countRebuilds();

        for (final (index, id) in ids.indexed) {
          loads[id]!.complete({'event': eventFor(id, name: 'Loaded $id')});
          await tester.pumpAndSettle();
          expect(find.text('Loaded $id'), findsOneWidget);
          expect(
            rebuilds.keys,
            ids.take(index + 1),
            reason: 'loading event $id must not redraw cards for other events',
          );
        }
        expect(rebuilds, {for (final id in ids) id: 1});
        await tester.pumpWidget(const SizedBox.shrink());
        expect(ports.channels.channels, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'an RSVP write and its re-read redraw the responding card alone',
      (tester) async {
        const ids = [100, 101];
        final events = {for (final id in ids) id: eventFor(id)};
        for (final id in ids) {
          ports
              .transport
              .responders['GET /discourse-post-event/events/$id.json'] = (_) =>
              {'event': events[id]};
        }
        await pumpCards(tester, ids);
        await tester.pumpAndSettle();
        final rebuilds = countRebuilds();
        const path = '/discourse-post-event/events/100/invitees/83.json';
        final write = Completer<Object?>();
        ports.transport.responders['PUT $path'] = (_) => write.future;
        Finder inCard(int id, Finder finder) =>
            find.descendant(of: find.byKey(ValueKey(id)), matching: finder);
        DToggle interested(int id) => tester.widget<DToggle>(
          inCard(id, find.widgetWithText(DToggle, 'Interested')),
        );

        await tester.tap(inCard(100, find.text('Interested')));
        await tester.pump();
        final request = ports.transport.writes.single;
        expect((request.method, request.path), ('PUT', path));
        expect(interested(100).enabled, isFalse);
        expect(inCard(100, find.byType(DProgress)), findsOneWidget);
        expect(interested(101).enabled, isTrue);
        expect(rebuilds.keys, [100]);

        events[100] = {
          ...events[100]!,
          'watching_invitee': watching(status: 'interested'),
        };
        write.complete({});
        await tester.pumpAndSettle();
        expect(interested(100).pressed, isTrue);
        expect(interested(100).enabled, isTrue);
        expect(find.byType(DProgress), findsNothing);
        expect(interested(101).pressed, isFalse);
        expect(rebuilds.keys, [100]);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a reader timezone change still redraws every card', (
      tester,
    ) async {
      const ids = [100, 101];
      ports.user = null;
      for (final id in ids) {
        ports
            .transport
            .responders['GET /discourse-post-event/events/$id.json'] = (_) => {
          'event': eventFor(id),
        };
      }
      await pumpCards(tester, ids);
      await tester.pumpAndSettle();
      expect(find.textContaining('(Etc/UTC)'), findsNWidgets(2));

      ports.environment.setDeviceTimezone('Europe/Paris');
      await tester.pumpAndSettle();
      expect(find.textContaining('(Etc/UTC)'), findsNothing);
      expect(find.textContaining('(Europe/Paris)'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'a retained card recovers from forget only with a fresh snapshot and shares its new entry',
    (tester) async {
      final seed = PostEvent.decode(current)!;
      await pumpCard(tester, seed);
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(PostEventCard));
      final oldCard = tester.widget<EventCard>(find.byType(EventCard));
      expect(find.text('9 going'), findsOneWidget);
      expect(ports.channels.subscriberCount(channel), 1);

      forget();
      await tester.pumpAndSettle();
      final readsBeforeRecovery = ports.transport.reads.length;
      expect(find.byType(EventUnavailableCard), findsOneWidget);
      expect(find.text('9 going'), findsNothing);
      expect(ports.channels.channels, isEmpty);

      await tester.tap(find.text('Refresh event'));
      await pumpCard(tester, seed);
      await tester.pumpAndSettle();
      expect(ports.transport.reads, hasLength(readsBeforeRecovery));
      expect(find.byType(EventUnavailableCard), findsOneWidget);

      // A newly decoded post snapshot can compare equal across accounts.
      final freshSeed = PostEvent.decode(current)!;
      expect(freshSeed, seed);
      expect(freshSeed, isNot(same(seed)));
      final hydration = Completer<Map<String, dynamic>>();
      ports.transport.responders[read] = (_) => hydration.future;
      await pumpCard(tester, freshSeed);
      await tester.pump();
      expect(tester.state(find.byType(PostEventCard)), same(state));
      expect(ports.transport.reads, hasLength(readsBeforeRecovery + 1));
      expect(ports.transport.reads.last.apiKey, 'replacement-key');
      expect(find.byType(EventUnavailableCard), findsOneWidget);
      expect(find.text('9 going'), findsNothing);
      expect(find.byTooltip('lee'), findsNothing);
      expect(ports.channels.subscriberCount(channel), 1);

      final peer = ports.controller.acquire(eventSite, freshSeed);
      addTearDown(peer.dispose);
      current = eventJson(
        overrides: {
          'name': 'Current account event',
          'watching_invitee': null,
          'should_display_invitees': false,
          'sample_invitees': null,
          'stats': null,
        },
      );
      hydration.complete({'event': current});
      await tester.pumpAndSettle();
      final card = tester.widget<EventCard>(find.byType(EventCard));
      expect(card.event, same(peer.event));
      expect(card.onRespond, isNotNull);
      expect(peer.authoritative, isTrue);
      expect(peer.event!.watching, isNull);
      expect(find.text('Current account event'), findsOneWidget);
      expect(find.text('9 going'), findsNothing);
      expect(ports.transport.reads, hasLength(readsBeforeRecovery + 1));

      // A menu callback captured before reset still belongs to the old account.
      oldCard.onRespond!('going', false);
      oldCard.onRetry!();
      await tester.pumpAndSettle();
      expect(ports.transport.writes, isEmpty);
      expect(ports.transport.reads, hasLength(readsBeforeRecovery + 1));

      // An ordinary rebuild keeps the shared owner and does not rehydrate.
      await pumpCard(tester, PostEvent.decode(freshSeed.fields)!);
      await tester.pumpAndSettle();
      expect(ports.transport.reads, hasLength(readsBeforeRecovery + 1));
      expect(ports.channels.subscriberCount(channel), 1);

      ports.transport.responders[read] = (_) => {'event': current};
      current = eventJson(overrides: {'name': 'Live update after recovery'});
      ports.channels.deliver(channel, {'id': 42});
      await tester.pumpAndSettle();
      expect(find.text('Live update after recovery'), findsOneWidget);
      expect(peer.event!.title, 'Live update after recovery');

      await tester.pumpWidget(const SizedBox.shrink());
      expect(ports.channels.subscriberCount(channel), 1);
      peer.dispose();
      peer.dispose();
      expect(ports.channels.channels, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'recovery hides an unhydrated seed even when another card acquired the new entry first',
    (tester) async {
      await pumpCard(tester, PostEvent.decode(current)!);
      await tester.pumpAndSettle();
      forget();

      final freshSeed = PostEvent.decode(current)!;
      final hydration = Completer<Map<String, dynamic>>();
      ports.transport.responders[read] = (_) => hydration.future;
      final peer = ports.controller.acquire(eventSite, freshSeed);
      addTearDown(peer.dispose);
      await pumpCard(tester, freshSeed);
      await tester.pump();
      expect(find.byType(EventUnavailableCard), findsOneWidget);
      expect(find.text('9 going'), findsNothing);
      expect(peer.event, isNull);
      expect(ports.transport.reads, hasLength(2));
      expect(ports.channels.subscriberCount(channel), 1);

      hydration.complete({
        'event': eventJson(overrides: {'name': 'Current account event'}),
      });
      await tester.pumpAndSettle();
      expect(find.text('Current account event'), findsOneWidget);
      expect(
        tester.widget<EventCard>(find.byType(EventCard)).event,
        same(peer.event),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(ports.channels.subscriberCount(channel), 1);
      peer.dispose();
      expect(ports.channels.channels, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'participants opened before forget stay unavailable after their card recovers',
    (tester) async {
      final seed = PostEvent.decode(current)!;
      ports
              .transport
              .responders['GET /discourse-post-event/events/42/invitees.json?filter'] =
          (_) => {
            'invitees': [watching()],
          };
      await pumpCard(tester, seed);
      await tester.pumpAndSettle();
      tester.widget<EventCard>(find.byType(EventCard)).onParticipants!();
      await tester.pumpAndSettle();
      expect(find.text('lee'), findsOneWidget);

      forget();
      await pumpCard(tester, PostEvent.decode(current)!);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EventCard>(find.byType(EventCard, skipOffstage: false))
            .onParticipants,
        isNotNull,
      );
      expect(find.text('lee'), findsNothing);
      expect(
        find.text('Participant details are no longer available.'),
        findsOneWidget,
      );
      final reads = ports.transport.reads.length;
      await tester.tap(find.widgetWithText(DTabTrigger<String>, 'Interested'));
      await tester.pumpAndSettle();
      expect(ports.transport.reads, hasLength(reads));
      expect(find.text('lee'), findsNothing);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(ports.channels.subscriberCount(channel), 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(ports.channels.channels, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'invitations opened before forget cannot send through a recovered card',
    (tester) async {
      await pumpCard(tester, PostEvent.decode(current)!);
      await tester.pumpAndSettle();
      tester.widget<EventCard>(find.byType(EventCard)).onInvite!();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'sam');

      forget();
      await pumpCard(tester, PostEvent.decode(current)!);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EventCard>(find.byType(EventCard, skipOffstage: false))
            .onInvite,
        isNotNull,
      );
      await tester.tap(find.text('Send invitations'));
      await tester.pumpAndSettle();
      expect(find.text('You can no longer manage this event.'), findsOneWidget);
      expect(ports.transport.writes, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ports.channels.subscriberCount(channel), 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(ports.channels.channels, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

final class _Routes implements PluginRouteNavigationHost {
  @override
  String? get activeTabId => null;

  @override
  final sites = const [
    PluginRouteSite(url: eventSite, title: 'Forum', isConnected: true),
  ];
  @override
  PluginRouteSite get currentSite => sites.single;
  @override
  ContentRoute? currentContent;
  @override
  void selectInstance(int index) {}
  @override
  bool pushContent(
    ContentRoute route, {
    String? siteUrl,
    PluginLinkOrigin origin = PluginLinkOrigin.direct,
    void Function()? onNavigated,
    void Function(String tabId)? onOpened,
  }) {
    if (siteUrl != null && currentSite.url != siteUrl) {
      final index = sites.indexWhere((site) => site.url == siteUrl);
      if (index < 0) return false;
      selectInstance(index);
    }
    currentContent = route;
    if (currentContent?.sameDestinationAs(route) == true) onNavigated?.call();
    return true;
  }

  @override
  void replaceCurrentContent(ContentRoute route) => currentContent = route;
  @override
  void openTopicPost({
    required String siteUrl,
    required int topicId,
    required int postNumber,
    bool highlight = false,
  }) {}
}
