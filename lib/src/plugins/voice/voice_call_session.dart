part of 'voice_controller.dart';

enum _VoiceMediaSetting {
  muted,
  deafened,
  screenSharing;

  bool read(VoiceCallSnapshot call) => switch (this) {
    muted => call.muted,
    deafened => call.deafened,
    screenSharing => call.screenSharing,
  };

  VoiceCallSnapshot update(VoiceCallSnapshot call, bool value) =>
      switch (this) {
        muted => call.copyWith(muted: value),
        deafened => call.copyWith(deafened: value),
        screenSharing => call.copyWith(screenSharing: value),
      };
}

final class _VoiceMediaControl {
  _VoiceMediaControl(this.accepted);

  bool accepted;
  int _revision = 0;
  final Map<int, bool> _pending = {};

  bool get value => _pending.values.lastOrNull ?? accepted;
  int? get latestStop =>
      _pending.entries.where((entry) => !entry.value).lastOrNull?.key;
  bool owns(int revision) => _pending.containsKey(revision);
  bool isLatest(int revision) => _pending.keys.lastOrNull == revision;

  int begin(bool value) {
    final revision = ++_revision;
    _pending[revision] = value;
    return revision;
  }

  void settle(int revision, {required bool succeeded}) {
    final value = _pending.remove(revision)!;
    if (succeeded) {
      accepted = value;
      _pending.removeWhere((pending, _) => pending < revision);
    }
  }

  void accept(bool value, {int? through}) {
    accepted = value;
    _pending.removeWhere(
      (revision, _) => through == null || revision <= through,
    );
  }
}

final class _VoiceCallSession {
  _VoiceCallSession(
    this.manager,
    this.controller, {
    required this.siteUrl,
    required this.siteName,
    required this.requestedRoom,
    required this.siteSession,
  }) {
    _idleTracker = VoiceIdleTracker(
      thresholds: _activeIdleThresholds,
      onStateChanged: _onIdleStateChanged,
      onAutoMute: _onIdleAutoMute,
      onDisconnect: _onIdleDisconnect,
      clock: controller._idleClock,
      timerFactory: controller._timerFactory,
    );
  }

  final _VoiceCallManager manager;
  final VoiceController controller;
  final String siteUrl;
  final String siteName;
  final VoiceRoom requestedRoom;
  final Object siteSession;

  VoiceCallSnapshot? _call;
  VoiceMediaSession? _media;
  String? _participantSessionId;
  bool _serverJoinActive = false;
  VoiceSignalBatcher? _signals;
  int? _signalCursor;
  _VoiceMediaView? _mediaViewSeen;
  Future<void>? _mediaDisposal;
  Future<void>? _membershipLeave;
  Future<void>? _startOperation;
  Future<void>? _leaveOperation;

  bool? _notifyServerOnClose;
  bool _retired = false;
  final Completer<void> _retirement = Completer<void>();
  Timer? _heartbeat;
  Future<void>? _heartbeatRequest;
  bool _heartbeatPending = false;
  Future<void>? _stateSync;
  Timer? _stateRetry;
  bool _stateSyncPending = false;
  late final VoiceIdleTracker _idleTracker;
  VoiceIdleState _idleState = VoiceIdleState.active;
  final SerialOperationQueue _cameraOperations = SerialOperationQueue();
  int _cameraRevision = 0;
  ({VoiceMediaSession media, int revision, bool remember})? _startingCamera;
  _VoiceCameraRestore? _cameraRestore;
  final Map<int, Object> _participantVolumeRevisions = {};
  final Map<_VoiceMediaSetting, _VoiceMediaControl> _mediaControls = {};

  bool get isActive =>
      !_retired &&
      identical(manager.current, this) &&
      controller._isCurrentSiteSession(siteUrl, siteSession);
  bool get cameraStarting =>
      _startingCamera?.media == _call?.media &&
      _startingCamera != null &&
      _startingCamera?.revision == _cameraRevision;

  void invalidateCamera() => _cameraRevision++;
  void acknowledgeUnmute() => _idleTracker.wasAutoMuted = false;
  void claimParticipantVolume(int userId) =>
      _participantVolumeRevisions[userId] = Object();
  void dismissError() => _call = _call?.copyWith(clearError: true);
  void updateRoom(VoiceRoom Function(VoiceRoom) update) {
    final call = _call;
    if (call != null) _call = call.copyWith(room: update(call.room));
  }

  /// Clears the end of the site's wait, so the retry is not refused for
  /// arriving on it.
  static Duration _retryDelayAfter(WriteException error) =>
      error.retryWait + const Duration(milliseconds: 150);

  void retire() {
    if (_retired) return;
    _retired = true;
    _retirement.complete();
    invalidateCamera();
    _signals?.close();
    controller._roomDirectories[siteUrl]?.stopCallSignals(this);
    _heartbeat?.cancel();
    _heartbeat = null;
    _heartbeatPending = false;
    _stateRetry?.cancel();
    _stateRetry = null;
    _stateSyncPending = false;
    _idleTracker.stop();
    _idleState = VoiceIdleState.active;
  }

  Future<void> drainRequests() async {
    final state = _stateSync;
    final heartbeat = _heartbeatRequest;
    if (state != null) await state;
    if (heartbeat != null) await heartbeat;
  }

  Future<void> _leaveMembership({required String apiKey, String? clientId}) {
    final active = _membershipLeave;
    if (active != null) return active;
    if (_notifyServerOnClose == false) return Future<void>.value();
    final completion = Completer<void>();
    _membershipLeave = completion.future;
    unawaited(
      Future<void>.sync(
        () => controller.api.leave(
          siteUrl: siteUrl,
          roomId: requestedRoom.id,
          apiKey: apiKey,
          clientId: clientId,
          participantSessionId: _participantSessionId,
        ),
      ).then(completion.complete, onError: completion.completeError),
    );
    return completion.future;
  }

  Future<void> disposeMedia() {
    final active = _mediaDisposal;
    if (active != null) return active;
    _signals?.close();
    _signalCursor = null;
    controller._roomDirectories[siteUrl]?.stopCallSignals(this);
    final media = _media;
    if (media == null) return Future<void>.value();
    final completion = Completer<void>();
    _mediaDisposal = completion.future;
    try {
      media.removeListener(_mediaChanged);
    } catch (_) {}
    unawaited(
      controller._runHandled(media.dispose).then((_) {
        if (!completion.isCompleted) completion.complete();
      }),
    );
    return completion.future;
  }

  Future<void> start() => _startOperation ??= _start();

  Future<void> _start() async {
    final room = requestedRoom;
    bool isCurrent() => isActive;
    // Push to talk and the saved devices are restored asynchronously; a join
    // that raced the restore would open the microphone of a user who chose to
    // speak only while holding Space.
    await Future.any<void>([
      controller._devicePreferencesLoaded,
      _retirement.future,
    ]);
    if (!isCurrent()) return;
    final credentials = await controller._requestCredentials(
      siteUrl,
      ifCurrent: isCurrent,
    );
    final userId = controller._userIdFor(siteUrl);
    if (credentials == null || userId == null || !isCurrent()) {
      return;
    }
    controller._setSiteError(siteUrl, null);
    final apiKey = credentials.apiKey!;
    final clientId = credentials.clientId;
    final invitedBy = controller._consumeInviteRef(siteUrl, room);
    VoiceMediaSession? media;
    try {
      late VoiceJoinResponse response;
      try {
        response = await credentials.run(
          () => controller.api.join(
            siteUrl: siteUrl,
            roomId: room.id,
            apiKey: apiKey,
            skipStatus: !controller._autoStatusEnabled,
            invitedBy: invitedBy,
            clientId: clientId,
          ),
        );
      } on WriteException catch (error) {
        if (error.failure != WriteFailure.rateLimited ||
            !error.canWaitInPlace) {
          rethrow;
        }

        // A 429 is the one write failure that is safe to retry: Discourse
        // rejected it before the room mutation ran. Native user API keys share
        // a site-wide request budget, so a room switch can legitimately land
        // behind ordinary app refreshes or WebRTC signaling. Leaving awaits this
        // start, so retirement must end the wait rather than outlast it.
        final elapsed = Completer<void>();
        final retry = Timer(_retryDelayAfter(error), elapsed.complete);
        await Future.any<void>([elapsed.future, _retirement.future]);
        retry.cancel();
        if (!isCurrent()) return;
        response = await credentials.run(
          () => controller.api.join(
            siteUrl: siteUrl,
            roomId: room.id,
            apiKey: apiKey,
            skipStatus: !controller._autoStatusEnabled,
            invitedBy: invitedBy,
            clientId: clientId,
          ),
        );
      }
      _participantSessionId = response.participantSessionId;
      _serverJoinActive = true;
      if (!isCurrent()) {
        await controller._runHandled(
          () => _leaveMembership(apiKey: apiKey, clientId: clientId),
        );
        _serverJoinActive = false;
        return;
      }

      final signalBatcher = _signals = VoiceSignalBatcher(
        batchDelay: controller.signalBatchDelay,
        sendBatch: (payload) async {
          await controller.api.signal(
            siteUrl: siteUrl,
            roomId: room.id,
            apiKey: apiKey,
            payload: payload,
            participantSessionId: _participantSessionId,
            clientId: clientId,
          );
        },
      );
      VoiceMediaSession? callbackMedia;
      bool mediaIsCurrent() =>
          isCurrent() &&
          callbackMedia != null &&
          identical(_call?.media, callbackMedia);
      media = controller.mediaFactory.create(
        join: response,
        localUserId: userId,
        sendSignal: (recipientId, event) async {
          if (!mediaIsCurrent()) return;
          await signalBatcher.send(recipientId, event);
        },
        refreshLiveKitCredentials: () async {
          final fallback = response.livekit;
          if (fallback == null) {
            throw StateError('LiveKit credentials are unavailable.');
          }
          if (!mediaIsCurrent()) return fallback;

          final refreshCredentials = await controller._requests.credentialsFor(
            siteUrl,
          );
          if (!mediaIsCurrent()) return fallback;
          final refreshed = await controller.api.livekitToken(
            siteUrl: siteUrl,
            roomId: room.id,
            apiKey: apiKey,
            clientId: refreshCredentials.clientId,
          );
          if (refreshed.participantSessionId case final renewed?) {
            _participantSessionId = renewed;
          }

          return mediaIsCurrent() ? refreshed : fallback;
        },
      );
      _media = media;
      callbackMedia = media;

      final joinedRoom = VoiceController._mergeRoom(
        controller.room(siteUrl, room.id) ?? room,
        response.room,
      );
      // Push to talk speaks only while Space is held, and a Mute pressed on
      // the answered system call stays on, so either joins muted even where
      // the room would let the user speak.
      final initiallyMuted =
          controller._pushToTalkEnabled ||
          controller._incoming.answeredCallMuted ||
          !VoiceController._canPublishAudio(
            joinedRoom,
            joinedRoom.participants,
            userId,
          );
      await media.setMuted(initiallyMuted);
      if (!isCurrent()) {
        await controller._runHandled(
          () => _leaveMembership(apiKey: apiKey, clientId: clientId),
        );
        _serverJoinActive = false;
        await disposeMedia();
        return;
      }
      _mediaViewSeen = VoiceController._mediaView(media);
      media.addListener(_mediaChanged);
      controller._incoming.roomJoined(siteUrl, room.id);
      final roomResponse = controller
          ._roomDirectory(siteUrl)
          .acceptWrite(response.room);
      _call = VoiceCallSnapshot(
        siteUrl: siteUrl,
        siteName: siteName,
        room: VoiceController._mergeRoom(
          controller.room(siteUrl, room.id) ?? room,
          roomResponse,
        ),
        status: VoiceCallStatus.joining,
        media: media,
        muted: initiallyMuted,
      );
      _restoreParticipantVolumes(_call!);

      controller._onCallSiteChanged();
      controller.attachTracker(siteUrl);
      controller._notifyCallChanged();
      if (!isCurrent()) return;

      await controller.systemCall.start(
        roomName: room.name,
        siteName: siteName,
      );

      if (!isCurrent()) return;

      final connection = media.connect();
      if (response.signalMessageBusLastId case final cursor?
          when response.transport == VoiceTransport.mesh && isCurrent()) {
        // Queue the initial peer roster before replay can deliver offers.
        _signalCursor = cursor;
        controller.attachTracker(siteUrl);
      }
      final microphoneFailure = await connection;

      if (!isCurrent()) return;
      if (microphoneFailure != null) {
        final muteControl = _mediaControls[_VoiceMediaSetting.muted];
        muteControl?.accepted = true;
        _call = _call?.copyWith(muted: muteControl?.value ?? true);
      }
      Future<void>? inputSelection;
      if (controller._audioInputDeviceId case final deviceId?) {
        inputSelection = controller._selectSavedAudioDevice(
          media: media,
          preference: VoiceDevicePreference.audioInput,
          choice: controller._devicePreferences.audioInput,
          deviceId: deviceId,
          selectDevice: media.selectAudioInput,
          isCurrent: isCurrent,
        );
      }

      // macOS has independent input and output devices. Mobile audio routing
      // can change both together, so keep its existing selection order.
      if (!Platform.isMacOS && inputSelection != null) {
        await inputSelection;
        inputSelection = null;
        if (!isCurrent()) return;
      }

      await Future.wait<void>([
        ?inputSelection,
        if (controller._audioOutputDeviceId case final deviceId?)
          controller._selectSavedAudioDevice(
            media: media,
            preference: VoiceDevicePreference.audioOutput,
            choice: controller._devicePreferences.audioOutput,
            deviceId: deviceId,
            selectDevice: media.selectAudioOutput,
            isCurrent: isCurrent,
          ),
      ]);
      if (!isCurrent()) return;
      _call = _call?.copyWith(
        status: VoiceCallStatus.connected,
        clearError: true,
      );

      final stateSync = _requestStateSync();
      // Send the native mute before awaiting the network so a later user
      // unmute cannot be overtaken by the initial setting.
      await Future.wait([
        stateSync,
        if (_call?.muted == true) controller.systemCall.setMuted(true),
      ]);
      if (!isCurrent()) return;
      await controller.systemCall.connected();

      if (!isCurrent()) return;
      _startHeartbeat();
      _idleTracker.start();

      controller._notifyCallChanged();
      _restorePreferredCamera();
      if (microphoneFailure != null) {
        controller._notify(microphoneFailure.toString());
      }
    } catch (error) {
      if (media != null) {
        await disposeMedia();
      }
      if (_serverJoinActive) {
        await controller._runHandled(
          () => _leaveMembership(apiKey: apiKey, clientId: clientId),
        );
      }
      if (!isCurrent()) return;

      // The answered system call fails with this join, and what was set on
      // it must not carry over to the next one.
      controller._incoming.retireAnswer();
      await controller._runHandled(controller.systemCall.failed);

      if (isCurrent()) {
        _call = null;
        if (_serverJoinActive) {
          controller._removeLocalParticipant(siteUrl, room.id);
        }
        controller._setSiteError(siteUrl, _joinFailureMessage(error, room));
        controller._onCallSiteChanged();
        controller._notifyCallChanged();
      }
    }
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeatPending = false;

    _scheduleHeartbeat();
  }

  void _scheduleHeartbeat() {
    _heartbeat?.cancel();
    if (controller._disposed ||
        _retired ||
        _call?.status != VoiceCallStatus.connected) {
      return;
    }
    _heartbeat = Timer(controller.heartbeatInterval, () {
      _heartbeat = null;
      unawaited(_requestHeartbeat());
    });
  }

  Future<void> _requestHeartbeat() {
    final active = _heartbeatRequest;
    if (active != null) {
      _heartbeatPending = true;
      return active;
    }

    _heartbeat?.cancel();
    _heartbeat = null;
    final completion = Completer<void>();
    final request = completion.future;
    _heartbeatRequest = request;
    completion.complete(
      _beat().whenComplete(() {
        if (!identical(_heartbeatRequest, request)) return;
        _heartbeatRequest = null;
        if (controller._disposed ||
            _retired ||
            _call?.status != VoiceCallStatus.connected) {
          return;
        }
        if (_heartbeatPending) {
          _heartbeatPending = false;
          unawaited(_requestHeartbeat());
        } else {
          _scheduleHeartbeat();
        }
      }),
    );
    return request;
  }

  Future<void> _beat() async {
    final call = _call;
    if (call == null || call.status != VoiceCallStatus.connected) return;
    final siteSession = controller._siteSession(call.siteUrl);
    bool isCurrent() =>
        controller._isCurrentCall(call, siteSession) &&
        _call?.status == VoiceCallStatus.connected;
    try {
      final credentials = await controller._keyRequestCredentials(
        call.siteUrl,
        ifCurrent: isCurrent,
      );
      if (credentials == null) {
        if (!isCurrent()) return;

        await close(notifyServer: false);
        return;
      }
      await credentials.run(
        () => controller.api.heartbeat(
          siteUrl: call.siteUrl,
          roomId: call.room.id,
          apiKey: credentials.apiKey!,
          idle: _idleState,
          participantSessionId: _participantSessionId,
        ),
      );
    } on WriteException catch (error) {
      if (!isCurrent()) return;
      if (VoiceController._isExpulsion(error)) {
        // The server no longer recognizes this session — it lapsed while the
        // app was cut off, the room was deleted, or access was revoked.
        // Every later beat would be refused the same way, and if nobody else
        // is in the room no roster broadcast will ever prune the local
        // user, so the call is unwound here the way the web client does.

        controller._setSiteError(
          call.siteUrl,
          error.errors.isNotEmpty
              ? error.errors.join('\n')
              : appL10n.yourCallSessionHasExpiredRejoinTheRoomToStartA,
        );
        await close(notifyServer: error.statusCode != HttpStatus.notFound);
        return;
      }
    } catch (_) {}
  }

  VoiceIdleThresholds _activeIdleThresholds() {
    final call = _call;
    if (call == null) return VoiceController._defaultIdleThresholds('');
    try {
      return controller._idleThresholdsFor(call.siteUrl);
    } catch (error) {
      return VoiceController._defaultIdleThresholds(call.siteUrl);
    }
  }

  void _onIdleStateChanged(VoiceIdleState state, {required bool wasAutoMuted}) {
    if (controller._disposed) return;
    final call = _call;
    if (call == null || call.status == VoiceCallStatus.leaving) return;
    _idleState = state;

    final userId = controller._userIdFor(call.siteUrl);
    if (userId != null) {
      controller._roomEvents.updateRoom(
        call.siteUrl,
        call.room.id,
        (room) => room.withParticipants([
          for (final participant in room.participants)
            participant.id == userId
                ? participant._withState(idleState: state)
                : participant,
        ]),
      );
    }
    if (state == VoiceIdleState.active && wasAutoMuted && call.muted) {
      controller._notify(
        appL10n.youWereAutoMutedAfterBeingIdleUnmuteToKeepTalking,
      );
    }
    unawaited(_requestHeartbeat());
    controller._notifyCallChanged();
  }

  void _onIdleAutoMute() {
    final call = _call;
    if (controller._disposed ||
        call == null ||
        call.status == VoiceCallStatus.leaving) {
      return;
    }

    if (!call.muted) {
      controller._observe(() => _setMuted(true, syncSystem: true));
    }
  }

  void _onIdleDisconnect() {
    final call = _call;
    if (controller._disposed ||
        call == null ||
        call.status == VoiceCallStatus.leaving) {
      return;
    }

    controller._setSiteError(
      call.siteUrl,
      appL10n.youWereDisconnectedFromDueToInactivity(
        (call.room.name).toString(),
      ),
    );
    controller._observe(() => close(notifyServer: true));
  }

  void _userActed() {
    if (controller._disposed) return;
    _idleTracker.recordActivity();
  }

  Future<void> _setCameraEnabled(
    bool enabled, {
    String? deviceId,
    bool remember = false,
  }) async {
    final call = _call;
    if (controller._disposed ||
        call == null ||
        call.status == VoiceCallStatus.leaving) {
      return;
    }
    final revision = ++_cameraRevision;
    final userId = controller._userIdFor(call.siteUrl);
    final siteSession = controller._siteSession(call.siteUrl);
    bool isCurrent() =>
        controller._isCurrentCall(call, siteSession) &&
        (!enabled ||
            (revision == _cameraRevision &&
                userId != null &&
                _canPublishCamera(_call!, userId))) &&
        controller._userIdFor(call.siteUrl) == userId;
    // Turning off is deliberate even if capture or persistence is still pending.
    final saving = !enabled && remember && userId != null
        ? controller._rememberCamera(call.siteUrl, userId, false)
        : Future<void>.value();
    _startingCamera = enabled
        ? (media: call.media, revision: revision, remember: remember)
        : null;
    controller._notifyCallChanged();
    var applied = false;
    await _cameraOperations
        .run(
          owner: this,
          key: call.media,
          operation: () async {
            if (!isCurrent()) return;
            try {
              await call.media.setCameraEnabled(
                enabled,
                deviceId: deviceId ?? controller._cameraDeviceId,
                facing: deviceId == null ? controller._cameraFacing : null,
                shouldContinue: isCurrent,
              );
              if (!isCurrent()) {
                if (enabled) await call.media.setCameraEnabled(false);
                return;
              }
              applied = true;
              _call = _call!.copyWith(cameraEnabled: enabled);
              controller._notifyCallChanged();
            } catch (error) {
              if (isCurrent()) {
                _call = _call!.copyWith(
                  error: appL10n.theMediaSettingWasNotApplied,
                );
                controller._notifyCallChanged();
              }
            }
          },
        )
        .whenComplete(() => _finishStartingCamera(call.media, revision));
    // Stopping capture must never wait behind a slow preference or state write.
    if (applied && isCurrent()) {
      if (enabled && remember && userId != null) {
        await controller._rememberCamera(call.siteUrl, userId, true);
      }
      if (isCurrent()) await _requestStateSync();
    }
    await saving;
  }

  void _finishStartingCamera(VoiceMediaSession media, int revision) {
    if (_startingCamera?.media != media ||
        _startingCamera?.revision != revision) {
      return;
    }
    _startingCamera = null;
    if (!controller._disposed && identical(_call?.media, media)) {
      controller._notifyCallChanged();
    }
  }

  bool _canRestoreCamera(VoiceCallSnapshot call, int userId) {
    final current = _call;
    if (controller._disposed ||
        !controller._foreground ||
        current == null ||
        !identical(current.media, call.media) ||
        controller._userIdFor(call.siteUrl) != userId ||
        current.status != VoiceCallStatus.connected ||
        !controller._isWatching(current) ||
        current.cameraEnabled ||
        current.screenSharing) {
      return false;
    }
    return _canPublishCamera(current, userId);
  }

  bool _canPublishCamera(VoiceCallSnapshot call, int userId) =>
      _canPublishVisualMedia(call, userId, screen: false);

  bool _canPublishVisualMedia(
    VoiceCallSnapshot call,
    int userId, {
    required bool screen,
  }) {
    final participant = call.room.participants
        .where((p) => p.id == userId)
        .firstOrNull;
    final entitled = screen
        ? call.room.screenShareAllowed && participant?.canScreenShare != false
        : call.room.videoAllowed && participant?.canPublishVideo != false;
    if (!entitled ||
        !call.room.videoEnabled ||
        !VoiceController._canPublishAudio(
          call.room,
          call.room.participants,
          userId,
        )) {
      return false;
    }
    final publishers = call.room.participants.where(
      (participant) =>
          participant.id != userId &&
          (participant.videoOn || participant.screenSharing),
    );
    return publishers.length < controller._videoMaxPublishersFor(call.siteUrl);
  }

  void _restorePreferredCamera() {
    if (controller._disposed) return;
    final call = _call;
    if (call == null) return;
    final pending = _cameraRestore;
    if (pending != null) {
      pending.again = true;
      return;
    }
    final userId = controller._userIdFor(call.siteUrl);
    if (userId == null || !_canRestoreCamera(call, userId)) return;
    final revision = _cameraRevision;
    final siteSession = controller._siteSession(call.siteUrl);
    bool isCurrent() =>
        revision == _cameraRevision &&
        controller._isCurrentCall(call, siteSession) &&
        _canRestoreCamera(call, userId);
    final preference = controller._cameraPreferences.putIfAbsent((
      call.siteUrl,
      userId,
    ), () => controller._readCameraPreference(call.siteUrl, userId));
    final restore = _VoiceCameraRestore();
    _cameraRestore = restore;
    unawaited(
      (() async {
            if (!await preference) return;
            await controller._devicePreferencesLoaded;
            if (!isCurrent()) return;
            await _cameraOperations
                .run(
                  owner: this,
                  key: call.media,
                  operation: () async {
                    if (!isCurrent()) return;
                    _startingCamera = (
                      media: call.media,
                      revision: revision,
                      remember: false,
                    );
                    controller._notifyCallChanged();
                    if (!isCurrent()) return;
                    await call.media.setCameraEnabled(
                      true,
                      deviceId: controller._cameraDeviceId,
                      facing: controller._cameraFacing,
                      shouldContinue: isCurrent,
                    );
                    if (!isCurrent()) {
                      await call.media.setCameraEnabled(false);
                      return;
                    }
                    _call = _call!.copyWith(cameraEnabled: true);
                    controller._notifyCallChanged();
                  },
                )
                .whenComplete(
                  () => _finishStartingCamera(call.media, revision),
                );
            if (controller._isCurrentCall(call, siteSession) &&
                revision == _cameraRevision) {
              await _requestStateSync();
            }
          })()
          .catchError((Object error, StackTrace stackTrace) {
            // An automatic attempt must leave the audio call usable without a modal.
          })
          .whenComplete(() {
            _cameraRestore = null;
            if (restore.again && identical(_call?.media, call.media)) {
              _restorePreferredCamera();
            }
          }),
    );
  }

  Future<void> _selectCamera(
    String? deviceId, {
    VoiceCameraFacing? facing,
  }) async {
    if (controller._disposed) return;
    final selection = controller._devicePreferences.camera.intent;
    final call = _call;
    final switchCamera = call != null && (call.cameraEnabled || cameraStarting);
    final remember = cameraStarting && _startingCamera!.remember;
    final revision = ++_cameraRevision;
    final userId = call == null ? null : controller._userIdFor(call.siteUrl);
    final siteSession = call == null
        ? null
        : controller._siteSession(call.siteUrl);
    bool isCurrent() =>
        call != null &&
        siteSession != null &&
        revision == _cameraRevision &&
        controller._isCurrentCall(call, siteSession) &&
        controller._userIdFor(call.siteUrl) == userId &&
        userId != null &&
        _canPublishCamera(_call!, userId);
    _startingCamera = switchCamera
        ? (media: call.media, revision: revision, remember: remember)
        : null;
    controller._notifyCallChanged();

    try {
      await (() async {
        if (deviceId != null) {
          await controller._runHandled(
            () => controller._preferences.writeDevice(
              VoiceDevicePreference.camera,
              deviceId,
            ),
          );
        }
        if (controller._disposed ||
            revision != _cameraRevision ||
            !controller._devicePreferences.camera.isCurrent(selection)) {
          return;
        }
        if (!switchCamera) {
          _restorePreferredCamera();
          return;
        }
        final media = call.media;
        var applied = false;
        await _cameraOperations.run(
          owner: this,
          key: media,
          operation: () async {
            if (!isCurrent()) return;
            await media.setCameraEnabled(false);
            if (!controller._isCurrentCall(call, siteSession!)) return;
            _call = _call!.copyWith(cameraEnabled: false);
            controller._notifyCallChanged();
            if (!isCurrent()) return;
            await media.setCameraEnabled(
              true,
              deviceId: deviceId,
              facing: facing,
              shouldContinue: isCurrent,
            );
            if (!isCurrent()) {
              await media.setCameraEnabled(false);
              return;
            }
            applied = true;
            _call = _call!.copyWith(cameraEnabled: true);
            controller._notifyCallChanged();
          },
        );
        if (applied && remember && isCurrent()) {
          await controller._rememberCamera(call.siteUrl, userId!, true);
        }
      })();
    } catch (_) {
      if (isCurrent()) {
        _call = _call!.copyWith(error: appL10n.theMediaSettingWasNotApplied);
        controller._notifyCallChanged();
      }
      rethrow;
    } finally {
      if (call != null) {
        _finishStartingCamera(call.media, revision);
        if (controller._isCurrentCall(call, siteSession!)) {
          unawaited(_requestStateSync());
        }
      }
    }
    if (!controller._disposed) controller._notifyCallChanged();
  }

  void _restoreParticipantVolumes(VoiceCallSnapshot call) {
    final siteSession = controller._siteSession(call.siteUrl);
    final localUserId = controller._userIdFor(call.siteUrl);
    final revisions = _participantVolumeRevisions;
    for (final participant in call.room.participants) {
      final userId = participant.id;
      if (userId == localUserId || revisions.containsKey(userId)) continue;
      final revision = revisions[userId] = Object();
      controller._observe(() async {
        final volume = await controller.participantVolume(
          call.siteUrl,
          call.room.id,
          userId,
        );
        // The call may have been left or replaced during the read, and a
        // slider change made meanwhile is newer than what was saved.
        if (volume == 1 ||
            !controller._isCurrentCall(call, siteSession) ||
            !identical(_participantVolumeRevisions[userId], revision)) {
          return;
        }
        await call.media.setParticipantVolume(userId, volume);
      });
    }
  }

  Future<void> _updateMediaState({
    required _VoiceMediaSetting setting,
    required bool value,
    required Future<void> Function(VoiceCallSnapshot call) media,
    Future<void> Function(VoiceCallSnapshot current)? system,
  }) async {
    if (controller._disposed || !isActive) return;
    final call = _call;
    // A leaving call's media is already being released; a control that lands
    // meanwhile must not restart capture on it.
    if (call == null || call.status == VoiceCallStatus.leaving) return;
    bool isCurrent() =>
        !controller._disposed &&
        isActive &&
        identical(_call?.media, call.media) &&
        _call?.status != VoiceCallStatus.leaving;
    final control = _mediaControls.putIfAbsent(
      setting,
      () => _VoiceMediaControl(setting.read(call)),
    );
    final revision = control.begin(value);
    _call = setting.update(call, value);
    controller._notifyCallChanged();
    var succeeded = false;
    try {
      await media(call);
      succeeded = true;
    } catch (_) {}
    if (!isCurrent() || !control.owns(revision)) return;

    final reportFailure = !succeeded && control.isLatest(revision);
    control.settle(revision, succeeded: succeeded);
    final current = _call!;
    _call = setting.update(current, control.value);
    if (reportFailure) {
      _call = _call!.copyWith(error: appL10n.theMediaSettingWasNotApplied);
    }
    controller._notifyCallChanged();
    await _requestStateSync();
    if (!isCurrent() || system == null) return;
    try {
      await system(_call!);
    } catch (_) {}
  }

  Future<void> _requestStateSync() {
    _stateSyncPending = true;

    final active = _stateSync;
    if (active != null || _stateRetry != null) {
      return active ?? Future<void>.value();
    }

    final completion = Completer<void>();
    final operation = completion.future;
    _stateSync = operation;
    completion.complete(
      _drainStateSync().whenComplete(() {
        if (identical(_stateSync, operation)) _stateSync = null;
        if (_stateSyncPending && _stateRetry == null && !controller._disposed) {
          unawaited(_requestStateSync());
        }
      }),
    );
    return operation;
  }

  Future<void> _drainStateSync() async {
    while (_stateSyncPending && _stateRetry == null && !controller._disposed) {
      _stateSyncPending = false;
      final call = _call;
      if (call == null || call.status == VoiceCallStatus.leaving) return;
      final siteSession = controller._siteSession(call.siteUrl);
      bool isCurrent() => controller._isCurrentCall(call, siteSession);
      try {
        final credentials = await controller._keyRequestCredentials(
          call.siteUrl,
          ifCurrent: isCurrent,
        );
        if (credentials == null) return;
        await credentials.run(
          () => controller.api.state(
            siteUrl: call.siteUrl,
            roomId: call.room.id,
            apiKey: credentials.apiKey!,
            muted: call.muted,
            deafened: call.deafened,
            video: call.cameraEnabled,
            screen: call.screenSharing,
            watching: controller._isWatching(call),
            participantSessionId: _participantSessionId,
          ),
        );
      } on WriteException catch (error) {
        if (!isCurrent()) return;
        if (error.failure != WriteFailure.rateLimited) {
          return;
        }

        _stateSyncPending = true;
        _stateRetry = Timer(_retryDelayAfter(error), () {
          _stateRetry = null;
          if (!controller._disposed) unawaited(_requestStateSync());
        });
      } catch (error) {
        return;
      }
    }
  }

  void _mediaChanged() {
    if (controller._disposed) return;
    final call = _call;
    if (call != null) {
      final seen = _mediaViewSeen;
      final view = VoiceController._mediaView(call.media);
      _mediaViewSeen = view;
      if (!call.muted &&
          call.media.speakingParticipantIds.contains(
            controller._userIdFor(call.siteUrl),
          )) {
        _idleTracker.recordVoiceActivity();
      }
      var updated = call;
      final status = switch (view.connectionState) {
        VoiceMediaConnectionState.connected => VoiceCallStatus.connected,
        VoiceMediaConnectionState.reconnecting => VoiceCallStatus.reconnecting,
        VoiceMediaConnectionState.failed => VoiceCallStatus.failed,
      };
      // Only a call that has already settled takes its status from the media
      // layer. A join reaches `connected` at the end of its own sequence —
      // after the state sync, the saved devices and the platform call — and
      // the transports notify from inside `connect()`, so letting media
      // promote a `joining` call would announce the call before any of that
      // ran and would lift the guard that keeps a roster published before
      // join.json committed from tearing the call down.
      if ((status != call.status ||
              (status == VoiceCallStatus.failed &&
                  !identical(
                    seen?.connectionFailure,
                    view.connectionFailure,
                  ))) &&
          call.status != VoiceCallStatus.leaving &&
          call.status != VoiceCallStatus.joining) {
        updated = updated.copyWith(
          status: status,
          error: status == VoiceCallStatus.failed
              ? failureText(
                  view.connectionFailure,
                  fallback: appL10n.theMediaConnectionCouldNotBeRestored,
                )
              : null,
          clearError:
              status == VoiceCallStatus.connected ||
              status == VoiceCallStatus.reconnecting,
        );
      }
      final screenControl = _mediaControls[_VoiceMediaSetting.screenSharing];
      final screenShareEnded =
          updated.status != VoiceCallStatus.leaving &&
          (updated.screenSharing || screenControl?.accepted == true) &&
          !view.screenSharing &&
          (seen?.screenSharing == true || screenControl?.accepted == true);
      if (screenShareEnded) {
        screenControl?.accept(false, through: screenControl.latestStop);
        updated = updated.copyWith(
          screenSharing: screenControl?.value ?? false,
        );
      }
      _call = updated;
      final endedMessage = switch (view.connectionFailure) {
        final WriteException error when error.statusCode == HttpStatus.gone =>
          error.message,
        VoiceCallContinuedElsewhere() =>
          appL10n.thisCallContinuedOnAnotherDeviceOrWindow,
        _ => null,
      };
      if (endedMessage != null && updated.status == VoiceCallStatus.failed) {
        // The instance ended or moved to a newer connection, so teardown must
        // not leave a failed call owning capture or send a leave that would
        // land on its replacement. The room's existing error surface explains
        // why the user needs to rejoin.
        controller._setSiteError(call.siteUrl, endedMessage);
        controller._observe(() => close(notifyServer: false));
        return;
      }
      // A heartbeat that fires while the call is away from connected declines
      // to reschedule itself, so a recovered connection must restart the chain
      // or server presence expires and the roster prunes the local user.
      if (updated.status == VoiceCallStatus.connected &&
          call.status != VoiceCallStatus.connected) {
        _startHeartbeat();
        _restorePreferredCamera();
      }
      if (screenShareEnded) {
        unawaited(_requestStateSync());
        _restorePreferredCamera();
      }
      // Speaking, connection-quality and remote-track events arrive several
      // times a second for as long as a call lasts. This controller drives
      // the sidebar, the chat inbox and the call port, none of which reads
      // them; participant tiles listen to the media session for those. Only
      // a changed call, or media state read through it, is worth a redraw.
      if (!identical(updated, call) ||
          seen == null ||
          !VoiceController._sameMediaView(seen, view)) {
        controller._notifyCallChanged();
      }
    }
  }

  void _refreshCallRoom(String siteUrl, VoiceRoom incoming) {
    final call = _call;
    if (call == null ||
        call.siteUrl != siteUrl ||
        call.room.id != incoming.id) {
      return;
    }
    final room =
        VoiceController._mergeRoom(
          call.room,
          incoming,
          preserveRecording: true,
        ).copyWith(
          participants: call.room.participants,
          ringing: call.room.ringing,
        );
    final userId = controller._userIdFor(siteUrl);
    final couldPublishAudio =
        userId == null ||
        VoiceController._canPublishAudio(
          call.room,
          call.room.participants,
          userId,
        );
    final canPublishAudio =
        userId == null ||
        VoiceController._canPublishAudio(room, room.participants, userId);
    final stopsCamera =
        (!canPublishAudio || !room.videoEnabled || !room.videoAllowed) &&
        call.cameraEnabled;
    final stopsScreen =
        (!canPublishAudio || !room.videoEnabled || !room.screenShareAllowed) &&
        call.screenSharing;
    if (!canPublishAudio) {
      _mediaControls[_VoiceMediaSetting.muted]?.accept(true);
    }
    _call = call.copyWith(room: room, muted: canPublishAudio ? null : true);
    if (canPublishAudio != couldPublishAudio) {
      controller._observe(() async {
        // The call already shows a demoted speaker muted, so silence the
        // microphone first; the publishing change can wait behind queued
        // media work.
        if (!canPublishAudio) {
          await controller._runHandled(() => call.media.setMuted(true));
        }
        await controller._runHandled(
          () => call.media.setAudioPublishingAllowed(canPublishAudio),
        );
      });
    }
    if (stopsCamera || stopsScreen) {
      controller._observe(() async {
        if (stopsCamera) await _setCameraEnabled(false);
        if (stopsScreen) await _setScreenSharing(false);
      });
      controller._notify(appL10n.videoWasTurnedOffInThisRoom);
    }
  }

  Future<void> _setMuted(bool muted, {required bool syncSystem}) =>
      _updateMediaState(
        setting: _VoiceMediaSetting.muted,
        value: muted,
        media: (call) => call.media.setMuted(muted),
        system: syncSystem
            ? (current) => controller.systemCall.setMuted(current.muted)
            : null,
      );

  Future<void> _setDeafened(bool deafened) => _updateMediaState(
    setting: _VoiceMediaSetting.deafened,
    value: deafened,
    media: (call) => call.media.setDeafened(deafened),
  );

  Future<void> _setScreenSharing(bool enabled) async {
    final call = _call;
    final userId = call == null ? null : controller._userIdFor(call.siteUrl);
    if (enabled &&
        (call == null ||
            userId == null ||
            !_canPublishVisualMedia(call, userId, screen: true))) {
      return;
    }
    _cameraRevision++;
    await _updateMediaState(
      setting: _VoiceMediaSetting.screenSharing,
      value: enabled,
      media: (call) => call.media.setScreenShareEnabled(enabled),
    );
    if (!enabled) _restorePreferredCamera();
  }

  void receiveParticipants(
    String siteUrl,
    int roomId,
    List<VoiceParticipant> participants, {
    Set<int> resumingIds = const {},
  }) {
    final call = _call;
    if (call != null && call.siteUrl == siteUrl && call.room.id == roomId) {
      final userId = controller._userIdFor(siteUrl);
      // Only mesh media depends on keeping a lapsed peer's connection, but on
      // either transport a lapsed local user is still in the call: its next
      // heartbeat or LiveKit token request restores presence.
      final resumable = call.media.transport == VoiceTransport.mesh
          ? resumingIds
          : resumingIds.intersection({?userId});
      final receivedIds = {
        for (final participant in participants) participant.id,
      };
      final effectiveParticipants = canonicalVoiceParticipants([
        ...participants,
        for (final held in call.room.participants)
          if (resumable.contains(held.id) && !receivedIds.contains(held.id))
            held,
      ]);
      // Room subscriptions are cursored from the directory load, not from the
      // join response, so a roster published before join.json committed can
      // still be delivered while the join settles. The local user's absence
      // from such a roster is not evidence of removal until the call has
      // connected.
      if (call.status != VoiceCallStatus.leaving &&
          call.status != VoiceCallStatus.joining &&
          userId != null &&
          !receivedIds.contains(userId) &&
          !resumable.contains(userId)) {
        controller._observe(
          () => close(notifyServer: false, clearImmediately: true),
        );
        return;
      }
      var canPublishAudio = true;
      if (userId != null) {
        canPublishAudio = VoiceController._canPublishAudio(
          call.room,
          effectiveParticipants,
          userId,
        );
      }
      if (!canPublishAudio) {
        _mediaControls[_VoiceMediaSetting.muted]?.accept(true);
      }
      _call = call.copyWith(
        room: call.room.withParticipants(effectiveParticipants),
        muted: canPublishAudio ? null : true,
      );
      final current = _call!;
      final stopCamera =
          current.cameraEnabled &&
          userId != null &&
          !_canPublishCamera(current, userId);
      final stopScreen =
          current.screenSharing &&
          userId != null &&
          !_canPublishVisualMedia(current, userId, screen: true);
      _restoreParticipantVolumes(current);
      controller._observe(() async {
        if (userId != null) {
          // The call already shows a demoted speaker muted, so silence the
          // microphone first; the publishing change can wait behind queued
          // media work.
          if (!canPublishAudio) {
            await controller._runHandled(() => call.media.setMuted(true));
          }
          await controller._runHandled(
            () => call.media.setAudioPublishingAllowed(canPublishAudio),
          );
        }
        if (stopCamera) await _setCameraEnabled(false);
        if (stopScreen) await _setScreenSharing(false);
        await controller._runHandled(
          () => call.media is MeshVoiceMediaSession
              ? (call.media as MeshVoiceMediaSession).syncParticipants(
                  effectiveParticipants,
                  resumingIds: resumable,
                )
              : call.media.syncParticipants(participants),
        );
      });
    }
    controller._notifyCallChanged();
  }

  Future<void> close({
    required bool notifyServer,

    bool clearImmediately = false,
  }) {
    controller._incoming.retireAnswer();
    final active = _leaveOperation;
    final call = _call;
    if (active != null) {
      if (clearImmediately &&
          call != null &&
          identical(_call?.media, call.media)) {
        _call = null;
        controller._onCallSiteChanged();
        if (!controller._disposed) controller._notifyCallChanged();
      }
      return active;
    }

    final completion = Completer<void>();
    final operation = completion.future;

    _leaveOperation = operation;
    _notifyServerOnClose = notifyServer;
    retire();
    if (call == null) {
      unawaited(_finishUnpublishedClose(completion));
      return operation;
    }

    _call = clearImmediately
        ? null
        : call.copyWith(status: VoiceCallStatus.leaving);
    // A delayed roster broadcast must not leave our avatar beside Join room.
    controller._removeLocalParticipant(call.siteUrl, call.room.id);

    if (clearImmediately) controller._onCallSiteChanged();
    if (!controller._disposed) controller._notifyCallChanged();
    unawaited(
      _finishLeave(
        call,
        notifyServer: notifyServer,

        operation: operation,
        completion: completion,
      ),
    );
    return operation;
  }

  Future<void> _finishUnpublishedClose(Completer<void> completion) async {
    final mediaDisposal = disposeMedia();
    try {
      final start = _startOperation;
      if (start != null) {
        await controller._runHandled(() => start);
      }
      await mediaDisposal;
      await disposeMedia();
    } finally {
      if (!completion.isCompleted) completion.complete();
      manager.release(this);
    }
  }

  Future<void> _finishLeave(
    VoiceCallSnapshot call, {
    required bool notifyServer,

    required Future<void> operation,
    required Completer<void> completion,
  }) async {
    try {
      final mediaDisposal = disposeMedia();
      if (notifyServer) {
        try {
          final credentials = await controller._requestCredentials(
            call.siteUrl,
          );
          if (credentials != null) {
            await _leaveMembership(apiKey: credentials.apiKey!);
          } else {}
        } catch (_) {}
      } else {}

      await mediaDisposal;

      await controller._runHandled(controller.systemCall.end);
    } catch (_) {
    } finally {
      if (identical(_call?.media, call.media)) {
        _call = null;
        try {
          controller._onCallSiteChanged();
        } catch (_) {}
      }

      if (!controller._disposed) {
        try {
          controller._notifyCallChanged();
        } catch (_) {}
      }
      if (!completion.isCompleted) completion.complete();
      manager.release(this);
    }
  }
}
