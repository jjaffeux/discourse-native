import 'package:discourse_native/src/plugins/chat/chat_stream_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_viewport_transitions.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = (siteUrl: 'https://one.example', target: ChatChannelTarget(9));
const _thread = (
  siteUrl: 'https://one.example',
  target: ChatThreadTarget(channelId: 9, threadId: 3),
);

ChatViewportWindow _window({
  ChatViewportRoute route = _channel,
  List<int> ids = const [1, 2, 3],
  Set<int> ownMessageIds = const {},
  int fetches = 1,
  bool atPresent = true,
  bool canLoadMoreFuture = false,
  int foregroundResyncs = 0,
  bool revalidating = false,
}) => ChatViewportWindow(
  revision: Object(),
  route: route,
  fetches: fetches,
  messageIds: ids,
  isOwnMessage: ownMessageIds.contains,
  atPresent: atPresent,
  canLoadMoreFuture: canLoadMoreFuture,
  foregroundResyncs: foregroundResyncs,
  revalidating: revalidating,
);

void main() {
  test('initial landing prefers explicit navigation to last read', () {
    final owner = ChatViewportTransitions();
    final window = _window();
    expect(owner.needsAnchor(window.anchor), isTrue);
    expect(
      owner.beginAnchor(
        window.anchor,
        anchorMessageId: 2,
        lastReadOnOpen: 1,
        newestId: 3,
      ),
      (messageId: 2, seenId: 2),
    );
    expect(owner.needsAnchor(window.anchor), isFalse);
    expect(owner.anchoring, isTrue);
    final landing = owner.beginLanding();
    expect(owner.settleLanding(landing), isTrue);
    expect(owner.anchoring, isFalse);
    expect(owner.needsAnchor(_window(fetches: 2).anchor), isTrue);
  });

  test('latest and empty windows land at the present without a row target', () {
    final owner = ChatViewportTransitions();
    for (final newest in [3, null]) {
      expect(
        owner.beginAnchor(
          _window().anchor,
          anchorMessageId: null,
          lastReadOnOpen: newest,
          newestId: newest,
        ),
        (messageId: null, seenId: newest),
      );
    }
  });

  test('only same-fetch live growth while away counts unseen arrivals', () {
    final owner = ChatViewportTransitions();
    final previous = _window();
    final current = _window(ids: [2, 3, 4, 5]);
    final change = owner.observeWindow(
      previous,
      current,
      followLiveEdge: false,
    );
    expect(change.holdArrival, isTrue);
    expect(change.forwardAnchorId, isNull);
    expect(owner.presentState(7), (away: true, pendingCount: 9));
    owner.observePresent(atPresent: true, distanceFromPresent: 40);
    expect(owner.presentState(0), (away: true, pendingCount: 2));
    owner.observePresent(atPresent: true, distanceFromPresent: 0);
    expect(owner.presentState(0), (away: false, pendingCount: 0));
    expect(
      owner
          .observeWindow(
            current,
            _window(ids: [3, 4, 5, 6]),
            followLiveEdge: true,
          )
          .holdArrival,
      isFalse,
    );
  });

  test(
    'bounded windows count arrivals even when the old newest is evicted',
    () {
      final owner = ChatViewportTransitions();
      owner.observeWindow(
        _window(),
        _window(ids: [4, 5, 6]),
        followLiveEdge: false,
      );
      expect(owner.presentState(0).pendingCount, 3);
    },
  );

  test('own arrivals hold position without prompting a jump', () {
    final owner = ChatViewportTransitions();
    final mine = _window(ids: [2, 3, 4], ownMessageIds: {4});
    final change = owner.observeWindow(_window(), mine, followLiveEdge: false);
    expect(change.holdArrival, isTrue);
    expect(owner.presentState(0), (away: false, pendingCount: 0));

    owner.observeWindow(
      mine,
      _window(ids: [5, 6, 7], ownMessageIds: {5, 7}),
      followLiveEdge: false,
    );
    expect(owner.presentState(0), (away: true, pendingCount: 1));
  });

  test('forward history pages retain the prior newest without live counts', () {
    final owner = ChatViewportTransitions();
    final old = _window(atPresent: false, canLoadMoreFuture: true);
    final page = _window(ids: [1, 2, 3, 4, 5]);
    final change = owner.observeWindow(old, page, followLiveEdge: false);
    expect(change.forwardAnchorId, 3);
    expect(change.holdArrival, isFalse);
    expect(owner.presentState(0).pendingCount, 0);
    final landing = owner.beginForwardPage();
    expect(owner.isCurrentLanding(landing), isTrue);
    owner.observeWindow(
      page,
      _window(ids: [1, 2, 3, 4, 5]),
      followLiveEdge: false,
    );
    expect(owner.isCurrentLanding(landing), isFalse);
    expect(owner.anchoring, isFalse);
  });

  test('replacement fetches neither count live arrivals nor retain a page', () {
    final owner = ChatViewportTransitions();
    final change = owner.observeWindow(
      _window(canLoadMoreFuture: true),
      _window(fetches: 2, ids: [40, 41]),
      followLiveEdge: false,
    );
    expect(change.forwardAnchorId, isNull);
    expect(change.holdArrival, isFalse);
    expect(owner.presentState(0).pendingCount, 0);
  });

  test('foreground catchup pages retain the reader without live counts', () {
    final owner = ChatViewportTransitions();
    final change = owner.observeWindow(
      _window(
        atPresent: false,
        canLoadMoreFuture: true,
        foregroundResyncs: 1,
        revalidating: true,
      ),
      _window(ids: [1, 2, 3, 4, 5], foregroundResyncs: 1),
      followLiveEdge: false,
    );
    expect(change.holdArrival, isTrue);
    expect(change.forwardAnchorId, isNull);
    expect(owner.presentState(0).pendingCount, 0);
  });

  test('repeated foreground catchups survive coalesced request states', () {
    final owner = ChatViewportTransitions();
    for (var generation = 1; generation <= 2; generation++) {
      final change = owner.observeWindow(
        _window(ids: [generation + 1], foregroundResyncs: generation - 1),
        _window(
          ids: [generation + 1, generation + 2],
          foregroundResyncs: generation,
        ),
        followLiveEdge: false,
      );
      expect(change.holdArrival, isTrue);
      expect(change.forwardAnchorId, isNull);
      expect(owner.presentState(0).pendingCount, 0);
    }
  });

  test(
    'live growth after catchup follows the live edge and counts while away',
    () {
      final owner = ChatViewportTransitions();
      final previous = _window(foregroundResyncs: 1);
      final current = _window(ids: [1, 2, 3, 4], foregroundResyncs: 1);
      final atEdge = owner.observeWindow(
        previous,
        current,
        followLiveEdge: true,
      );
      expect(atEdge.holdArrival, isFalse);
      expect(atEdge.forwardAnchorId, isNull);

      final away = owner.observeWindow(
        current,
        _window(ids: [1, 2, 3, 4, 5], foregroundResyncs: 1),
        followLiveEdge: false,
      );
      expect(away.holdArrival, isTrue);
      expect(owner.presentState(0).pendingCount, 1);
    },
  );

  test('a replacement fetch resets foreground catchup positioning', () {
    final owner = ChatViewportTransitions();
    final replacement = _window(fetches: 2, ids: [40, 41]);
    final change = owner.observeWindow(
      _window(foregroundResyncs: 2, canLoadMoreFuture: true),
      replacement,
      followLiveEdge: false,
    );
    expect(change.holdArrival, isFalse);
    expect(change.forwardAnchorId, isNull);
    expect(owner.needsAnchor(replacement.anchor), isTrue);
  });

  test('ordinary paging after catchup keeps the history landing policy', () {
    final owner = ChatViewportTransitions();
    final change = owner.observeWindow(
      _window(atPresent: false, canLoadMoreFuture: true, foregroundResyncs: 2),
      _window(ids: [1, 2, 3, 4], foregroundResyncs: 2),
      followLiveEdge: false,
    );
    expect(change.holdArrival, isFalse);
    expect(change.forwardAnchorId, 3);
  });

  test('thread and site transitions retire arrival and day holds', () {
    for (final route in [
      _thread,
      (siteUrl: 'https://two.example', target: const ChatChannelTarget(9)),
    ]) {
      final owner = ChatViewportTransitions();
      final old = _window();
      owner.observeWindow(
        old,
        _window(ids: [1, 2, 3, 4]),
        followLiveEdge: false,
      );
      final arrival = owner.beginArrivalHold();
      final day = owner.beginDayJump();
      final change = owner.observeWindow(
        old,
        _window(route: route),
        followLiveEdge: false,
      );
      expect(change.changedRoute, isTrue);
      expect(owner.isCurrentArrival(arrival), isFalse);
      expect(owner.isCurrentDayJump(day), isFalse);
      expect(owner.presentState(0), (away: false, pendingCount: 0));
      expect(owner.needsAnchor(_window(route: route).anchor), isTrue);
    }
  });

  test(
    'intervening scroll cancels an arrival but day paging keeps its lease',
    () {
      final owner = ChatViewportTransitions();
      final arrival = owner.beginArrivalHold();
      final day = owner.beginDayJump();
      owner.cancelArrivalHold();
      owner.observeWindow(
        _window(),
        _window(ids: [0, 1, 2, 3]),
        followLiveEdge: false,
      );
      expect(owner.isCurrentArrival(arrival), isFalse);
      expect(owner.isCurrentDayJump(day), isTrue);
      final nextArrival = owner.beginArrivalHold();
      expect(owner.isCurrentArrival(arrival), isFalse);
      expect(owner.isCurrentArrival(nextArrival), isTrue);
      owner.beginDayJump();
      expect(owner.isCurrentDayJump(day), isFalse);
    },
  );
  test('route replacement retires deferred boundary correction', () {
    final owner = ChatViewportTransitions();
    final boundary = owner.beginBoundaryJump();
    owner.observeWindow(
      _window(),
      _window(route: _thread),
      followLiveEdge: false,
    );
    expect(owner.isCurrentBoundaryJump(boundary), isFalse);
  });

  test('two landings in one fetch have separate cancellation identities', () {
    final owner = ChatViewportTransitions();
    final first = owner.beginLanding();
    final second = owner.beginLanding();
    expect(owner.isCurrentLanding(first), isFalse);
    expect(owner.isCurrentLanding(second), isTrue);
    expect(owner.settleLanding(first), isFalse);
    expect(owner.anchoring, isTrue);
    expect(owner.settleLanding(second), isTrue);
  });
  test(
    'replacement fetch cancels day navigation but history paging does not',
    () {
      final owner = ChatViewportTransitions();
      final old = _window();
      final day = owner.beginDayJump();
      owner.observeWindow(
        old,
        _window(ids: [0, 1, 2, 3]),
        followLiveEdge: false,
      );
      expect(owner.isCurrentDayJump(day), isTrue);
      owner.observeWindow(old, _window(fetches: 2), followLiveEdge: false);
      expect(owner.isCurrentDayJump(day), isFalse);
    },
  );
  test('retirement cancels every deferred operation', () {
    final owner = ChatViewportTransitions();
    final landing = owner.beginLanding();
    final arrival = owner.beginArrivalHold();
    final day = owner.beginDayJump();
    final boundary = owner.beginBoundaryJump();
    owner.retire();
    expect(owner.isCurrentLanding(landing), isFalse);
    expect(owner.isCurrentArrival(arrival), isFalse);
    expect(owner.isCurrentDayJump(day), isFalse);
    expect(owner.isCurrentBoundaryJump(boundary), isFalse);
    expect(owner.anchoring, isFalse);
  });
}
