import 'dart:async';

import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';

import 'event_api.dart';
import 'event_data.dart';

const eventControllerKey = PluginServiceKey<EventController>(
  owner: eventsPluginId,
  name: 'controller',
);

/// One hydrated record and one subscription per site/event, shared by all
/// cards (including oneboxes). Cooked/post snapshots are seeds, not authority.
final class EventController extends FrameSafeNotifier
    implements PluginCurrentUserObserver, PluginTrackerAttachment {
  EventController({
    required this.api,
    required this.requests,
    required this.posts,
    required this.siteState,
    required this.accounts,
    required this.topics,
    required this.trackers,
    required this.zones,
  }) {
    zones.changes.addListener(_readerChanged);
  }

  final EventApi api;
  final PluginRequestHost requests;
  final PluginPostHost posts;
  final PluginSiteStateHost siteState;
  final PluginAccountConnectionHost accounts;
  final PluginTopicRefreshHost topics;
  final PluginTrackerReader trackers;
  final PluginTimezoneHost zones;
  final _entries = <(String, int), _EventEntry>{};
  final _upcoming = <String, List<PostEvent>>{};
  final _topicEvents = <(String, int), Future<PostEvent?>>{};
  final _topicEventLoads = <(String, int), Future<PostEvent?>>{};

  Future<PostEvent?> eventForTopic(String site, int topicId) {
    if (isDisposed || topicId <= 0 || !settings(site).enabled) {
      return Future.value();
    }
    final key = (site, topicId);
    if (_topicEventLoads[key] case final held?) return held;
    if (_topicEvents[key] case final held?) return held;
    final result = Completer<PostEvent?>();
    final future = result.future;
    _topicEventLoads[key] = future;
    final lease = requests.capture(site);
    final revision = accountRevision(site);
    bool current() =>
        lease.isCurrent &&
        isAccountCurrent(site, revision) &&
        identical(_topicEventLoads[key], future);
    unawaited(
      () async {
        try {
          final credentials = await requests.credentialsFor(site);
          if (!current()) return null;
          final event = await credentials.run(
            () => api.byTopic(site, topicId, credentials),
          );
          if (!current()) return null;
          if (_topicEvents.length >= 64) {
            final _ = _topicEvents.remove(_topicEvents.keys.first);
          }
          _topicEvents[key] = future;
          return event;
        } catch (_) {
          return null;
        } finally {
          if (identical(_topicEventLoads[key], future)) {
            final _ = _topicEventLoads.remove(key);
          }
        }
      }().then(result.complete),
    );
    return future;
  }

  List<PostEvent> cachedUpcoming(String site) => _upcoming[site] ?? const [];
  final _trackers = <String, PluginLiveChannelHandle>{};
  bool _foreground = true;
  int _foregroundRevision = 0;
  int get foregroundRevision => _foregroundRevision;
  final _accountRevisions = <String, int>{};
  int accountRevision(String site) => _accountRevisions[site] ?? 0;
  final _directoryRevisions = <String, int>{};
  int directoryRevision(String site) => _directoryRevisions[site] ?? 0;
  bool isAccountCurrent(String site, int revision) =>
      !isDisposed && accountRevision(site) == revision;

  EventSettings settings(String site) =>
      siteState.siteConfigFor(site).plugins.get(eventSettingsKey) ??
      const EventSettings();
  String? accountTimezone(String site) =>
      siteState.currentUserFor(site)?.timezone;

  /// Notifies when the reader's timezone changes or a site's account is
  /// refreshed or forgotten, and never for one event's load or write. Topic
  /// list titles draw from these rather than from any event, and a list of
  /// them can sit beside a post stream whose cards each load and answer theirs.
  Listenable get readerChanges => _readerChanges;
  final _readerChanges = _EventChanges();

  /// Recovery after a reset disables [useSeed] to hide personalized snapshot
  /// fields until hydration, including when joining another card's entry.
  EventHandle acquire(String site, PostEvent seed, {bool useSeed = true}) {
    if (isDisposed) throw StateError('The event controller is closed.');
    final key = (site, seed.id);
    final entry = _entries.putIfAbsent(key, () => _EventEntry(site, seed));
    entry.references++;
    final discardSeed = !useSeed && !entry.authoritative && entry.value != null;
    if (discardSeed) entry.value = null;
    _subscribe(entry);
    if (!entry.authoritative && !entry.reading) {
      unawaited(_refresh(entry));
    } else if (discardSeed) {
      _changed(entry);
    }
    return EventHandle._(this, entry);
  }

  bool _current(_EventEntry entry) =>
      !isDisposed && identical(_entries[(entry.site, entry.id)], entry);

  /// A card listens to its own entry, so one event loading or writing redraws
  /// that card alone rather than every card on screen. The controller still
  /// notifies for consumers that follow any event.
  void _changed(_EventEntry entry) => _changedAll([entry]);

  void _changedAll(Iterable<_EventEntry> entries) {
    for (final entry in entries.toList()) {
      entry.changes.changed();
    }
    notifySafely();
  }

  /// Every card draws its dates in the reader's timezone.
  void _readerChanged() {
    _readerChanges.changed();
    _changedAll(_entries.values);
  }

  void _release(_EventEntry entry) {
    if (--entry.references != 0) return;
    entry.subscription?.cancel();
    entry.subscription = null;
    entry.reconciling = false;
    entry.generation++;
    entry.changes.dispose();
    if (_current(entry)) _entries.remove((entry.site, entry.id));
  }

  void _subscribe(_EventEntry entry) {
    if (!_current(entry) ||
        !_foreground ||
        entry.subscription != null ||
        entry.topicId == null) {
      return;
    }
    final tracker = _trackers[entry.site] ?? trackers(entry.site);
    final subscription = tracker?.subscribe(
      '/discourse-post-event/${entry.topicId}',
      (data, _) {
        if (eventObject(data)?['id'] == entry.id) unawaited(_refresh(entry));
      },
    );
    if (_current(entry) && _foreground) {
      entry.subscription = subscription;
    } else {
      subscription?.cancel();
    }
  }

  void _sourceChanged(_EventEntry entry, PostEvent seed) {
    if (!_current(entry) || entry.source == seed) return;
    entry.source = seed;
    // In particular, an old topic GET must never roll a successful RSVP back.
    // Re-read the event endpoint when a post edit or core live reload changes it.
    unawaited(_refresh(entry));
  }

  Future<void> _refresh(_EventEntry entry) {
    if (!_current(entry)) return Future.value();
    if (entry.pending) {
      entry.dirty = true;
      return Future.value();
    }
    if (entry.reading) {
      entry.dirty = true;
      entry.generation++;
      return entry.readFuture!;
    }
    entry.reading = true;
    entry.readFuture = _readLoop(entry);
    _changed(entry);
    return entry.readFuture!;
  }

  Future<void> _readLoop(_EventEntry entry) async {
    do {
      entry.dirty = false;
      final generation = ++entry.generation;
      final lease = requests.capture(entry.site);
      bool current() =>
          _current(entry) && lease.isCurrent && generation == entry.generation;
      try {
        final credentials = await requests.credentialsFor(entry.site);
        if (!current()) continue;
        final value = await credentials.run(
          () => api.get(entry.site, entry.id, credentials),
        );
        if (!current()) continue;
        lease.commit(() {
          if (entry.topicId != value.topicId) {
            entry.subscription?.cancel();
            entry.subscription = null;
          }
          if (entry.value != value) {
            _directoryRevisions[entry.site] = directoryRevision(entry.site) + 1;
          }
          entry.value = value;
          entry.authoritative = true;
          entry.missing = false;
          entry.reconciling = false;
          entry.error = null;
          entry.topicId = value.topicId;
          _subscribe(entry);
        });
      } catch (error) {
        if (current()) {
          // A deleted event leaves the calendar through its next list read.
          if (!entry.missing &&
              error is SiteLookupException &&
              error.statusCode == 404) {
            entry.missing = true;
            _directoryRevisions[entry.site] = directoryRevision(entry.site) + 1;
          }
          entry.authoritative = false;
          entry.reconciling = false;
          // A denied/missing event must not retain a private roster or actions.
          entry.value = null;
          entry.error = eventError(error, reading: true);
        }
      }
    } while (_current(entry) && entry.dirty && !entry.pending);
    entry.reading = false;
    if (_current(entry)) _changed(entry);
  }

  Future<bool> _write(
    _EventEntry entry, {
    String? status,
    bool recurring = false,
    List<String>? invites,
  }) async {
    final event = entry.value;
    if (!_current(entry) ||
        entry.pending ||
        entry.reconciling ||
        !entry.authoritative ||
        event == null) {
      return false;
    }
    if (invites != null
        ? !event.canManage
        : status == null
        ? !(event.public && event.canRespond && event.watching?.id != null)
        : !event.canChoose(status)) {
      return false;
    }
    bool topicArchived() {
      final topicId = entry.topicId;
      return topicId != null && posts.topicArchived(entry.site, topicId);
    }

    if (!accounts.isConnected(entry.site) || topicArchived()) {
      return false;
    }
    final lease = requests.capture(entry.site);
    if (!posts.beginWrite(entry.site, entry.id)) return false;

    entry.pending = true;
    entry.generation++;
    entry.error = null;
    _changed(entry);
    String? failure;
    var mayHaveChanged = false;
    try {
      final credential = await requests.writeCredentialFor(entry.site);
      if (!_current(entry) || !lease.isCurrent) return false;
      if (credential.failure case final error?) throw error;
      final key = credential.credentials!.apiKey;
      if (key == null) throw const WriteException(WriteFailure.forbidden);
      final credentials = await requests.credentialsFor(entry.site);
      if (!_current(entry) || !lease.isCurrent) return false;
      if (topicArchived()) return false;
      if (credentials.apiKey == null) {
        throw const WriteException(WriteFailure.forbidden);
      }
      mayHaveChanged = true;
      if (invites != null) {
        await credentials.run(
          () => api.invite(
            entry.site,
            entry.id,
            invites,
            apiKey: credentials.apiKey!,
            clientId: credentials.clientId,
          ),
        );
      } else if (status == null) {
        await credentials.run(
          () => api.withdraw(
            entry.site,
            entry.id,
            event.watching!.id!,
            apiKey: credentials.apiKey!,
            clientId: credentials.clientId,
          ),
        );
      } else {
        await credentials.run(
          () => api.respond(
            entry.site,
            entry.id,
            apiKey: credentials.apiKey!,
            clientId: credentials.clientId,
            status: status,
            recurring: status == 'going' && event.recurring && recurring,
            inviteeId: event.watching?.id,
          ),
        );
      }
    } catch (error) {
      failure = eventError(error);
    } finally {
      // The host owns this lane; an obsolete account lease must never release
      // a newer account's lane with the same numeric post ID.
      lease.commit(() => posts.endWrite(entry.site, entry.id));
      final reread = _current(entry) && lease.isCurrent;
      // Until the re-read lands, `watching` can still lack the invitee this
      // write created or name the one it deleted; a command built from it would
      // POST a duplicate the server folds away, or PUT a deleted row.
      entry.reconciling = mayHaveChanged && reread;
      entry.pending = false;
      if (reread) {
        // Attendance also affects Watching/Tracking and server Chat membership.
        final affectedTopic = entry.topicId;
        if (mayHaveChanged && affectedTopic != null) {
          unawaited(
            Future.sync(
              () => topics.reloadTopic(entry.site, affectedTopic),
            ).catchError((Object _) {}),
          );
        }
        await _refresh(entry);
        if (_current(entry) && lease.isCurrent) {
          if (failure != null) entry.error = failure;
          _changed(entry);
          final refreshedTopic = entry.topicId;
          if (mayHaveChanged &&
              refreshedTopic != null &&
              refreshedTopic != affectedTopic) {
            unawaited(
              topics
                  .reloadTopic(entry.site, refreshedTopic)
                  .catchError((Object _) {}),
            );
          }
        }
      }
    }
    return failure == null &&
        _current(entry) &&
        lease.isCurrent &&
        entry.authoritative;
  }

  Future<List<EventInvitee>> participants(
    EventHandle handle, {
    String? filter,
    String? type,
  }) async {
    final entry = handle._entry;
    bool canRead() =>
        handle.authoritative && entry.value?.displayInvitees == true;
    if (!canRead()) {
      throw const WriteException(WriteFailure.forbidden);
    }
    final lease = requests.capture(entry.site);
    final credentials = await requests.credentialsFor(entry.site);
    if (!lease.isCurrent || !canRead()) {
      throw const WriteException(WriteFailure.forbidden);
    }
    final rows = await credentials.run(
      () => api.invitees(
        entry.site,
        entry.id,
        credentials,
        filter: filter,
        type: type,
      ),
    );
    if (!lease.isCurrent || !canRead()) {
      throw const WriteException(WriteFailure.forbidden);
    }
    return rows;
  }

  Future<List<PostEvent>> list(
    String site, {
    bool mine = false,
    String? search,
    DateTime? after,
    DateTime? before,
  }) async {
    final lease = requests.capture(site);
    final username = mine ? siteState.currentUserFor(site)?.username : null;
    if (mine && username == null) {
      throw const WriteException(WriteFailure.forbidden);
    }
    final credentials = await requests.credentialsFor(site);
    if (!lease.isCurrent) throw const WriteException(WriteFailure.forbidden);
    final rows = await credentials.run(
      () => api.list(
        site,
        credentials,
        attendingUser: username,
        search: search,
        upcoming: after == null,
        after: after,
        before: before,
        includeDetails: after == null,
        includeInterested: after == null,
      ),
    );
    if (!lease.isCurrent || isDisposed) {
      throw const WriteException(WriteFailure.forbidden);
    }
    if (!mine &&
        (search == null || search.isEmpty) &&
        after == null &&
        before == null) {
      _upcoming[site] = List.unmodifiable(rows);
      notifySafely();
    }
    return rows;
  }

  @override
  void pluginCurrentUserRefreshed(String siteUrl) {
    _topicEventLoads.removeWhere((key, _) => key.$1 == siteUrl);
    _topicEvents.removeWhere((key, _) => key.$1 == siteUrl);
    _upcoming.remove(siteUrl);
    _accountRevisions[siteUrl] = accountRevision(siteUrl) + 1;
    final entries = _entries.values.where((e) => e.site == siteUrl).toList();
    for (final entry in entries) {
      entry.authoritative = false;
      entry.value = null;
      entry.generation++;
      unawaited(_refresh(entry));
    }
    _readerChanges.changed();
    _changedAll(entries);
  }

  @override
  void attachPluginTracker(String siteUrl, PluginLiveChannelHandle channels) {
    _trackers[siteUrl] = channels;
    final entries = _entries.values.where((e) => e.site == siteUrl).toList();
    for (final entry in entries) {
      if (!_current(entry)) continue;
      final previous = entry.subscription;
      entry.subscription = null;
      previous?.cancel();
      if (!_current(entry)) continue;
      _subscribe(entry);
      unawaited(_refresh(entry));
    }
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      _foregroundRevision++;
      _topicEventLoads.clear();
      _topicEvents.clear();
      _readerChanges.changed();
    }
    for (final entry in _entries.values.toList()) {
      if (!_current(entry)) continue;
      if (foreground) {
        _subscribe(entry);
        unawaited(_refresh(entry));
      } else {
        final previous = entry.subscription;
        entry.subscription = null;
        previous?.cancel();
      }
    }
    notifySafely();
  }

  void forget(String site) {
    _topicEventLoads.removeWhere((key, _) => key.$1 == site);
    _topicEvents.removeWhere((key, _) => key.$1 == site);
    _upcoming.remove(site);
    _accountRevisions[site] = accountRevision(site) + 1;
    _trackers.remove(site);
    final entries = _entries.values.where((e) => e.site == site).toList();
    for (final entry in entries) {
      entry.subscription?.cancel();
      entry.subscription = null;
      entry.value = null;
      entry.authoritative = false;
      entry.reconciling = false;
      entry.generation++;
      _entries.remove((site, entry.id));
    }
    _readerChanges.changed();
    // Retained cards still hold these entries and must redraw as unavailable.
    _changedAll(entries);
  }

  @override
  void dispose() {
    zones.changes.removeListener(_readerChanged);
    for (final entry in _entries.values) {
      entry.subscription?.cancel();
    }
    _entries.clear();
    _topicEventLoads.clear();
    _topicEvents.clear();
    _trackers.clear();
    _readerChanges.dispose();
    super.dispose();
  }
}

final class _EventEntry {
  _EventEntry(this.site, PostEvent seed)
    : id = seed.id,
      topicId = seed.topicId,
      value = seed,
      source = seed;
  final String site;
  final int id;
  int? topicId;
  PostEvent? value;
  PostEvent source;
  int references = 0;
  int generation = 0;
  bool authoritative = false;
  bool missing = false;
  bool pending = false;

  /// A write may have changed the server record and no read has landed since.
  bool reconciling = false;
  bool reading = false;
  bool dirty = false;
  String? error;
  Future<void>? readFuture;
  PluginLiveChannelSubscription? subscription;

  /// Lives as long as a handle references this entry, including after a
  /// forget has dropped it from the controller.
  final changes = _EventChanges();
}

final class _EventChanges extends FrameSafeNotifier {
  void changed() => notifySafely();
}

final class EventHandle {
  EventHandle._(this.controller, this._entry);
  final EventController controller;
  final _EventEntry _entry;
  bool _released = false;
  String get site => _entry.site;
  PostEvent? get event => _entry.value;

  /// Notifies when this event's record, load or write state changes, and when
  /// the reader's timezone or this site's account does. Shared by every handle
  /// on the same entry; the controller itself also notifies for any event.
  Listenable get changes => _entry.changes;

  /// Covers the post-write re-read too, when [event] may predate the write.
  bool get pending => _entry.pending || _entry.reconciling;
  bool get loading => _entry.reading;
  bool get isCurrent => !_released && controller._current(_entry);
  bool get authoritative => _entry.authoritative && isCurrent;
  String? get error => _entry.error;
  void updateSource(PostEvent seed) {
    if (isCurrent) controller._sourceChanged(_entry, seed);
  }

  Future<void> refresh() =>
      isCurrent ? controller._refresh(_entry) : Future.value();

  // Releasing this reference denies new commands, but an admitted write still
  // belongs to the shared entry and its account lease while peers retain it.
  Future<void> respond(String status, {bool recurring = false}) => isCurrent
      ? controller._write(_entry, status: status, recurring: recurring)
      : Future.value();
  Future<void> withdraw() =>
      isCurrent ? controller._write(_entry) : Future.value();
  Future<bool> invite(List<String> usernames) => isCurrent
      ? controller._write(_entry, invites: usernames)
      : Future.value(false);
  void dispose() {
    if (_released) return;
    _released = true;
    controller._release(_entry);
  }
}

String eventError(Object error, {bool reading = false}) => failureText(
  error,
  fallback: reading
      ? appL10n.unableToLoadThisEventTryAgain
      : appL10n.unableToConfirmTheChangeTheEventHasBeenRefreshedCheck,
);
