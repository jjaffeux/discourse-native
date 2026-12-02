import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'voice_agent_invite.dart';
import 'voice_call_port.dart';
import 'voice_call_widget.dart';
import 'voice_controller.dart';

import 'voice_icons.dart';
import 'voice_incoming_call.dart';
import 'voice_join.dart';
import 'voice_media.dart';
import 'voice_models.dart';
import 'voice_reaction_widgets.dart';
import 'voice_room_editor.dart';
import 'voice_services.dart';
import 'voice_shell_service.dart';
import 'voice_video_handle.dart';

export 'voice_room_editor.dart' show showVoiceRoomEditor;

Future<void> showVoiceRoomChat(
  BuildContext context,
  VoiceController controller, {
  required String siteUrl,
  required int roomId,
}) => _showVoiceChat(context, controller, siteUrl: siteUrl, roomId: roomId);

class VoiceRoomView extends StatelessWidget {
  const VoiceRoomView({
    super.key,
    required this.roomId,
    this.controller,
    this.shell,
  });

  final int roomId;
  final VoiceController? controller;
  final VoiceShellService? shell;

  @override
  Widget build(BuildContext context) {
    final shell =
        this.shell ?? PluginUiScope.require(context, voiceShellService);
    final controller =
        this.controller ??
        (this.shell?.controller ??
            PluginUiScope.require(context, voiceControllerService));
    final site = shell.currentInstance;
    if (site == null) return const SizedBox.shrink();
    return _VoiceRoomControllerView(
      controller: controller,
      shell: shell,
      roomId: roomId,
      siteUrl: site.url,
      siteName: site.title,
    );
  }
}

typedef _VoiceRoomPresentation = ({
  VoiceRoom? room,
  VoiceCallSnapshot? call,
  bool cameraStarting,
  int? currentUserId,
  bool recordingEnabled,
  bool meshPrivacyWarningEnabled,
  bool autoStatusAvailable,
  String? inviteLink,
  String? error,
});

/// Selects room-wide state out of the controller's broad notification stream.
/// Media sessions still notify the controller for idle tracking and connection
/// recovery, while speaker and track-only events update participant tiles.
class _VoiceRoomControllerView extends StatefulWidget {
  const _VoiceRoomControllerView({
    required this.controller,
    required this.shell,
    required this.roomId,
    required this.siteUrl,
    required this.siteName,
  });

  final VoiceController controller;
  final VoiceShellService shell;
  final int roomId;
  final String siteUrl;
  final String siteName;

  @override
  State<_VoiceRoomControllerView> createState() =>
      _VoiceRoomControllerViewState();
}

class _VoiceRoomControllerViewState extends State<_VoiceRoomControllerView> {
  late _VoiceRoomPresentation _presentation;
  bool _pushToTalkHeld = false;

  @override
  void initState() {
    super.initState();
    _presentation = _select();
    widget.controller.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(_VoiceRoomControllerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _releasePushToTalk(oldWidget.controller);
      oldWidget.controller.removeListener(_controllerChanged);
      widget.controller.addListener(_controllerChanged);
    }
    _presentation = _select();
  }

  /// Mutes a push-to-talk hold whose Space release can no longer reach this
  /// room: focus left it, which on desktop includes the window deactivating,
  /// or the room closed.
  void _releasePushToTalk(VoiceController controller) {
    if (!_pushToTalkHeld) return;
    _pushToTalkHeld = false;
    // Muting notifies every listener synchronously, and a room can close while
    // the widget tree is locked.
    scheduleMicrotask(() => unawaited(controller.setMuted(true)));
  }

  _VoiceRoomPresentation _select() {
    final directoryRoom = widget.controller.room(widget.siteUrl, widget.roomId);
    if (directoryRoom == null) {
      return (
        room: null,
        call: null,
        cameraStarting: false,
        currentUserId: widget.shell.currentUserIdFor(widget.siteUrl),
        recordingEnabled: false,
        meshPrivacyWarningEnabled: widget.shell.meshPrivacyWarningEnabledFor(
          widget.siteUrl,
        ),
        autoStatusAvailable: widget.shell.autoStatusEnabledFor(widget.siteUrl),
        inviteLink: null,
        error: widget.controller.errorFor(widget.siteUrl),
      );
    }
    final heldCall = widget.controller.call;
    final call =
        heldCall?.siteUrl == widget.siteUrl &&
            heldCall?.room.id == directoryRoom.id
        ? heldCall
        : null;
    final room = call?.room ?? directoryRoom;
    return (
      room: room,
      call: call,
      cameraStarting: call != null && widget.controller.cameraStarting,
      currentUserId: widget.shell.currentUserIdFor(widget.siteUrl),
      recordingEnabled:
          call != null &&
          room.canManage &&
          call.media.transport == VoiceTransport.livekit &&
          widget.shell.recordingEnabledFor(widget.siteUrl),
      meshPrivacyWarningEnabled: widget.shell.meshPrivacyWarningEnabledFor(
        widget.siteUrl,
      ),
      autoStatusAvailable: widget.shell.autoStatusEnabledFor(widget.siteUrl),
      inviteLink: widget.shell.inviteLinkFor(widget.siteUrl, directoryRoom),
      error: call?.error ?? widget.controller.errorFor(widget.siteUrl),
    );
  }

  void _controllerChanged() {
    final next = _select();
    if (next == _presentation) return;
    setState(() => _presentation = next);
  }

  @override
  Widget build(BuildContext context) {
    final presentation = _presentation;
    final room = presentation.room;
    if (room == null) {
      return Center(child: Text(context.l10n.thisVoiceRoomIsUnavailable));
    }
    return Focus(
      autofocus: true,
      onFocusChange: (focused) {
        if (!focused) _releasePushToTalk(widget.controller);
      },
      onKeyEvent: (_, event) {
        if (!widget.controller.pushToTalkEnabled ||
            (!Platform.isMacOS && !Platform.isLinux) ||
            event.logicalKey != LogicalKeyboardKey.space) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) {
          _pushToTalkHeld = true;
          unawaited(widget.controller.setMuted(false));
        } else if (event is KeyUpEvent) {
          _pushToTalkHeld = false;
          unawaited(widget.controller.setMuted(true));
        }
        return KeyEventResult.handled;
      },
      child: VoiceRoomContent(
        controller: widget.controller,
        room: room,
        call: presentation.call,
        siteUrl: widget.siteUrl,
        siteName: widget.siteName,
        currentUserId: presentation.currentUserId,
        recordingEnabled: presentation.recordingEnabled,
        meshPrivacyWarningEnabled: presentation.meshPrivacyWarningEnabled,
        autoStatusAvailable: presentation.autoStatusAvailable,
        inviteLink: presentation.inviteLink,
        error: presentation.error,
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    _releasePushToTalk(widget.controller);
    super.dispose();
  }
}

class VoiceRoomContent extends StatefulWidget {
  const VoiceRoomContent({
    super.key,
    required this.controller,
    required this.room,
    required this.call,
    required this.siteUrl,
    required this.siteName,
    required this.currentUserId,
    required this.recordingEnabled,
    required this.error,
    this.meshPrivacyWarningEnabled = false,
    this.autoStatusAvailable = false,
    this.inviteLink,
    this.controllerResolver,
    this.ringingClock = DateTime.now,
  });

  final VoiceController controller;
  final VoiceRoom? room;
  final VoiceCallSnapshot? call;
  final String siteUrl;
  final String siteName;
  final int? currentUserId;
  final bool recordingEnabled;
  final String? error;
  final bool meshPrivacyWarningEnabled;
  final bool autoStatusAvailable;
  final String? inviteLink;
  final VoiceController Function()? controllerResolver;
  final DateTime Function() ringingClock;

  @override
  State<VoiceRoomContent> createState() => _VoiceRoomContentState();
}

enum _VoiceRoomLayout { auto, presentation, tiled }

class _VoiceRoomContentState extends State<VoiceRoomContent> {
  _VoiceRoomLayout _layout = _VoiceRoomLayout.auto;
  @override
  void initState() {
    super.initState();
    _startWatching(widget);
  }

  @override
  void didUpdateWidget(VoiceRoomContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller) &&
        oldWidget.siteUrl == widget.siteUrl &&
        oldWidget.room?.id == widget.room?.id) {
      return;
    }
    _stopWatching(oldWidget);
    _layout = _VoiceRoomLayout.auto;
    _startWatching(widget);
  }

  void _startWatching(VoiceRoomContent content) {
    if (content.room case final room?) {
      content.controller.watchRoomVideo(
        siteUrl: content.siteUrl,
        roomId: room.id,
      );
    }
  }

  void _stopWatching(VoiceRoomContent content) {
    if (content.room case final room?) {
      content.controller.stopWatchingRoomVideo(
        siteUrl: content.siteUrl,
        roomId: room.id,
      );
    }
  }

  @override
  void dispose() {
    _stopWatching(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final room = widget.room;
    if (room == null) {
      return Center(child: Text(context.l10n.thisVoiceRoomIsUnavailable));
    }
    final active = widget.call;
    // Leaving releases the call's media before the server confirms the leave,
    // so tiles stop reading and listening to it as soon as leaving starts.
    final media = active?.status == VoiceCallStatus.leaving
        ? null
        : active?.media;
    final siteUrl = widget.siteUrl;
    final siteName = widget.siteName;
    final currentUserId = widget.currentUserId;
    final recordingEnabled = widget.recordingEnabled;
    final controllerResolver = widget.controllerResolver;
    final error = widget.error;
    return Column(
      children: [
        if (error != null)
          DAlert(
            description: DAlertDescription(child: Text(error)),
            action: DAlertAction(
              child: DButton(
                onPressed: () => controller.dismissCallError(siteUrl),
                label: Text(context.l10n.dismiss),
                variant: DButtonVariant.ghost,
              ),
            ),
          ),
        if (room.isBeingRecorded) _RecordingBadge(room: room),
        if (active != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: DSpacing.md,
              runSpacing: DSpacing.sm,
              children: [
                DBadge(
                  variant: DBadgeVariant.secondary,
                  leading: DIcon(
                    active.status == VoiceCallStatus.connected
                        ? DIcons.circle
                        : DIcons.arrowsRotate,
                  ),
                  child: Text(
                    voiceCallStatusLabel(
                      context,
                      VoiceCallPresentationStatus.values.byName(
                        active.status.name,
                      ),
                    ),
                  ),
                ),
                DSelect<_VoiceRoomLayout>.controlled(
                  value: _layout,
                  initialValue: _VoiceRoomLayout.auto,
                  semanticLabel: context.l10n.voiceLayout,
                  onChanged: (value) =>
                      setState(() => _layout = value ?? _layout),
                  entries: [
                    for (final (value, label) in [
                      (_VoiceRoomLayout.auto, context.l10n.auto),
                      (
                        _VoiceRoomLayout.presentation,
                        context.l10n.voiceLayoutPresentation,
                      ),
                      (_VoiceRoomLayout.tiled, context.l10n.voiceLayoutTiled),
                    ])
                      DSelectOption(
                        value: value,
                        label: label,
                        child: Text(label),
                      ),
                  ],
                ),
                Text(
                  context.l10n.present(
                    siteName,
                    room.participants.length.toString(),
                  ),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        Expanded(
          child: VoiceReactionStage(
            controller: controller,
            siteUrl: siteUrl,
            roomId: room.id,
            child: VoiceRingingClock(
              room: room,
              clock: widget.ringingClock,
              builder: (context, ringing) => _VoiceRoomStage(
                room: room,
                active: active != null,
                layout: _layout,
                currentUserId: currentUserId,
                ringingTiles: [
                  for (final entry in ringing)
                    _RingingTile(
                      entry: entry,
                      siteUrl: siteUrl,
                      controller: controller,
                    ),
                ],
                tileBuilder: (participant) => _ParticipantTile(
                  key: ValueKey(('voice-participant', participant.id)),
                  controller: controller,
                  participant: participant,
                  siteUrl: siteUrl,
                  roomId: room.id,
                  media: media,
                  canManage: active?.room.canManage ?? false,
                  canKick:
                      active?.room.canManage == true &&
                      participant.id != currentUserId &&
                      participant.id != room.creatorId,
                  canAdjustLocally:
                      active != null && participant.id != currentUserId,
                  stageRoleChange: _stageRoleChange(
                    active,
                    participant,
                    currentUserId,
                  ),
                  controllerResolver: controllerResolver,
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: active == null || active.status == VoiceCallStatus.joining
                ? Wrap(
                    spacing: DSpacing.controlGap,
                    children: [
                      VoiceAgentInviteAction(
                        controller: controller,
                        siteUrl: siteUrl,
                        roomId: room.id,
                      ),
                      ListenableBuilder(
                        listenable: controller,
                        builder: (context, _) => DButton(
                          loading: controller.isJoining(siteUrl, room.id),
                          onPressed: () => joinVoiceRoom(
                            context,
                            controller: controller,
                            siteUrl: siteUrl,
                            siteName: siteName,
                            room: room,
                            meshPrivacyWarningEnabled:
                                widget.meshPrivacyWarningEnabled,
                          ),
                          icon: const DIcon(DIcons.microphoneLines),
                          label: Text(context.l10n.joinRoom),
                          variant: DButtonVariant.primary,
                        ),
                      ),
                    ],
                  )
                : _CallControls(
                    controller: controller,
                    call: active,
                    siteUrl: siteUrl,
                    currentUserId: currentUserId,
                    recordingEnabled: recordingEnabled,
                    autoStatusAvailable: widget.autoStatusAvailable,
                    inviteLink: widget.inviteLink,
                    controllerResolver: controllerResolver,
                  ),
          ),
        ),
      ],
    );
  }
}

/// The role a manager may move [participant] to from the tile menu, in a
/// stage room: listeners become speakers (which also approves a raised
/// hand), speakers go back to the listeners. Moderators and the local user
/// are managed elsewhere.
VoiceRole? _stageRoleChange(
  VoiceCallSnapshot? call,
  VoiceParticipant participant,
  int? currentUserId,
) {
  if (call == null ||
      !call.room.canManage ||
      call.room.type != VoiceRoomType.stage ||
      participant.id == currentUserId ||
      participant.isAgent) {
    return null;
  }
  return switch (participant.role) {
    VoiceRole.participant => VoiceRole.speaker,
    VoiceRole.speaker => VoiceRole.participant,
    VoiceRole.moderator => null,
  };
}

/// A tile for someone being rung who has not picked up: styled apart from
/// participant tiles so nobody mistakes them for present.
class _RingingTile extends StatelessWidget {
  const _RingingTile({
    required this.entry,
    required this.siteUrl,
    required this.controller,
  });
  final VoiceRingingEntry entry;
  final String siteUrl;
  final VoiceController controller;

  @override
  Widget build(BuildContext context) => PluginNamePolicyBuilder(
    siteConfig: controller.siteConfigListenableFor(siteUrl),
    builder: _tile,
  );

  Widget _tile(BuildContext context, NamePolicy policy) {
    final theme = Theme.of(context);
    final user = entry.user;
    final name = policy.person(username: user.username, name: user.name);
    return Semantics(
      label: context.l10n.calling(name.toString()),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            DAvatar.frame(
              child: SizedBox.square(
                dimension: 56,
                child: AvatarImage(
                  url: user.avatarUrl(siteUrl, size: 112),
                  size: 56,
                  fallback: ColoredBox(
                    color: theme.colorScheme.surfaceContainerHigh,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DIcon(
                  VoiceIcons.phone,
                  size: 14,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  context.l10n.callingVoiceroomview(name.toString()),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The room-wide "this call is being recorded" indicator. Drawn for
/// everyone looking at the room, not only for whoever can stop it.
class _RecordingBadge extends StatelessWidget {
  const _RecordingBadge({required this.room});
  final VoiceRoom room;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: DSpacing.sm),
    child: DTooltip(
      message: [
        if (room.recording?.active == true)
          room.recording?.startedByUsername == null
              ? context.l10n.thisCallIsBeingRecorded
              : context.l10n.recordingStartedBy(
                  room.recording!.startedByUsername!,
                ),
        for (final participant in room.participants)
          if (participant.recordingLocally)
            context.l10n.voiceLocalRecordingStarted(participant.username),
      ].join('\n'),
      child: DBadge(
        variant: DBadgeVariant.destructive,
        leading: const DIcon(DIcons.circle),
        child: Text(context.l10n.recording),
      ),
    ),
  );
}

class _EmptyRoom extends StatefulWidget {
  const _EmptyRoom({required this.room});
  final VoiceRoom room;

  @override
  State<_EmptyRoom> createState() => _EmptyRoomState();
}

class _EmptyRoomState extends State<_EmptyRoom> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final primary =
        PrimaryScrollController.shouldInherit(context, Axis.vertical)
        ? PrimaryScrollController.maybeOf(context)
        : null;
    final viewport = DScrollViewport(
      controller: primary ?? _scrollController,
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              const DEmptyMedia(
                variant: DEmptyMediaVariant.icon,
                child: DIcon(DIcons.microphoneLines),
              ),
              DEmptyTitle(context.l10n.nobodyIsInYet((room.name).toString())),
              // Preserve cooked markup ownership, including links and embedded content.
              if (room.cookedDescription case final cooked?)
                DEmptyDescription.child(child: CookedHtml(html: cooked))
              else if (room.description case final description?)
                DEmptyDescription(description),
            ],
          ),
        ],
      ),
    );
    return Center(
      child: primary == null
          ? viewport
          : PrimaryScrollController.none(child: viewport),
    );
  }
}

class _VoiceRoomStage extends StatelessWidget {
  const _VoiceRoomStage({
    required this.room,
    required this.active,
    required this.layout,
    required this.currentUserId,
    required this.ringingTiles,
    required this.tileBuilder,
  });

  final VoiceRoom room;
  final bool active;
  final _VoiceRoomLayout layout;
  final int? currentUserId;
  final List<Widget> ringingTiles;
  final Widget Function(VoiceParticipant) tileBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final participants = room.participants;
      final count = participants.length + ringingTiles.length;
      if (count == 0) return _EmptyRoom(room: room);
      final remoteShare = participants
          .where((p) => p.screenSharing && p.id != currentUserId)
          .firstOrNull;
      final presentation =
          active &&
          participants.isNotEmpty &&
          switch (layout) {
            _VoiceRoomLayout.auto =>
              remoteShare != null || room.type == VoiceRoomType.stage,
            _VoiceRoomLayout.presentation => true,
            _VoiceRoomLayout.tiled => false,
          };
      if (presentation) {
        final featured =
            remoteShare ??
            participants
                .where((p) => p.videoOn && p.id != currentUserId)
                .firstOrNull ??
            participants
                .where((p) => p.videoOn || p.screenSharing)
                .firstOrNull ??
            participants
                .where((p) => p.role != VoiceRole.participant)
                .firstOrNull ??
            participants.first;
        final others = [
          for (final participant in participants)
            if (participant.id != featured.id) tileBuilder(participant),
          ...ringingTiles,
        ];
        final wide = constraints.maxWidth >= 700;
        final featuredTile = tileBuilder(featured);
        return Padding(
          padding: const EdgeInsets.all(DSpacing.md),
          child: others.isEmpty
              ? featuredTile
              : Flex(
                  direction: wide ? Axis.horizontal : Axis.vertical,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: featuredTile),
                    SizedBox(
                      width: wide ? DSpacing.md : 0,
                      height: wide ? 0 : DSpacing.md,
                    ),
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: wide ? Axis.vertical : Axis.horizontal,
                        itemCount: others.length,
                        separatorBuilder: (_, _) => SizedBox(
                          width: wide ? 0 : DSpacing.md,
                          height: wide ? DSpacing.md : 0,
                        ),
                        itemBuilder: (context, index) => SizedBox(
                          width: wide ? null : 180,
                          height: wide ? 150 : null,
                          child: others[index],
                        ),
                      ),
                    ),
                  ],
                ),
        );
      }
      final columns = constraints.maxWidth >= 900
          ? math.min(3, count)
          : constraints.maxWidth >= 560 || count >= 3
          ? math.min(2, count)
          : 1;
      final rows = math.min(3, (count / columns).ceil());
      final stageHeight = math.max(
        140.0,
        (constraints.maxHeight - 24 - (rows - 1) * 12) / rows,
      );
      return GridView.builder(
        padding: const EdgeInsets.all(DSpacing.md),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: DSpacing.md,
          mainAxisSpacing: DSpacing.md,
          mainAxisExtent: active ? stageHeight : null,
          childAspectRatio: 16 / 10,
        ),
        itemCount: count,
        itemBuilder: (context, index) => index < participants.length
            ? tileBuilder(participants[index])
            : ringingTiles[index - participants.length],
      );
    },
  );
}

class _ParticipantTile extends StatefulWidget {
  const _ParticipantTile({
    super.key,
    required this.controller,
    required this.participant,
    required this.siteUrl,
    required this.roomId,
    required this.media,
    required this.canManage,
    required this.canKick,
    required this.canAdjustLocally,
    this.stageRoleChange,
    this.controllerResolver,
  });

  final VoiceController controller;
  final VoiceParticipant participant;
  final String siteUrl;
  final int roomId;
  final VoiceMediaSession? media;
  final bool canManage;
  final bool canKick;
  final bool canAdjustLocally;
  final VoiceRole? stageRoleChange;
  final VoiceController Function()? controllerResolver;

  @override
  State<_ParticipantTile> createState() => _ParticipantTileState();
}

class _ParticipantTileState extends State<_ParticipantTile> {
  VoiceVideoHandle? _videoTrack;
  bool _speaking = false;

  @override
  void initState() {
    super.initState();
    widget.media?.addListener(_mediaChanged);
    _readMedia();
  }

  @override
  void didUpdateWidget(_ParticipantTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.media, widget.media)) {
      oldWidget.media?.removeListener(_mediaChanged);
      widget.media?.addListener(_mediaChanged);
    }
    _readMedia();
  }

  void _readMedia() {
    _videoTrack = widget.media?.videoTrackFor(widget.participant.id);
    _speaking =
        widget.media?.speakingParticipantIds.contains(widget.participant.id) ??
        false;
  }

  void _mediaChanged() {
    final videoTrack = widget.media?.videoTrackFor(widget.participant.id);
    final speaking =
        widget.media?.speakingParticipantIds.contains(widget.participant.id) ??
        false;
    if (identical(videoTrack, _videoTrack) && speaking == _speaking) return;
    setState(() {
      _videoTrack = videoTrack;
      _speaking = speaking;
    });
  }

  @override
  Widget build(BuildContext context) => PluginNamePolicyBuilder(
    siteConfig: widget.controller.siteConfigListenableFor(widget.siteUrl),
    builder: _tile,
  );

  Widget _tile(BuildContext context, NamePolicy policy) {
    final controller = widget.controller;
    final participant = widget.participant;
    final name = policy.person(
      username: participant.username,
      name: participant.name,
    );
    final siteUrl = widget.siteUrl;
    final roomId = widget.roomId;
    final videoTrack = _videoTrack;
    final speaking = _speaking;
    final canManage = widget.canManage;
    final canKick = widget.canKick;
    final canAdjustLocally = widget.canAdjustLocally;
    final stageRoleChange = widget.stageRoleChange;
    final controllerResolver = widget.controllerResolver;
    final theme = Theme.of(context);
    return Semantics(
      label: [
        name,
        if (speaking) 'speaking',
        if (participant.muted) 'muted',
        if (participant.handRaisedAt != null) context.l10n.handRaised,
      ].join(', '),
      child: DCard(
        spacing: 0,
        backgroundColor: DTokens.of(context).muted,
        child: Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (videoTrack != null)
                VoiceVideoSurface(track: videoTrack)
              else
                Center(
                  child: DAvatar.frame(
                    child: SizedBox.square(
                      dimension: 72,
                      child: AvatarImage(
                        url: participant.avatarUrl(siteUrl, size: 144),
                        size: 72,
                        fallback: ColoredBox(
                          color: theme.colorScheme.surfaceContainerHigh,
                        ),
                      ),
                    ),
                  ),
                ),
              PositionedDirectional(
                bottom: DSpacing.sm,
                start: DSpacing.sm,
                end: DSpacing.sm,
                child: DCard(
                  spacing: DSpacing.xs,
                  variant: DCardVariant.capsule,
                  backgroundColor: DTokens.of(
                    context,
                  ).surface.withValues(alpha: .94),
                  child: Row(
                    children: [
                      if (speaking) ...[
                        DTooltip(
                          message: context.l10n.voiceSpeaking,
                          child: DIcon(
                            DIcons.microphoneLines,
                            color: DTokens.of(context).primary,
                          ),
                        ),
                        const SizedBox(width: DSpacing.xs),
                      ],
                      Expanded(
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                      if (canManage && participant.handRaisedAt != null)
                        const Padding(
                          padding: EdgeInsets.only(left: DSpacing.xs),
                          child: Text('✋'),
                        ),
                      if (participant.muted)
                        const Padding(
                          padding: EdgeInsets.only(left: DSpacing.xs),
                          child: DIcon(DIcons.microphoneSlash),
                        ),
                    ],
                  ),
                ),
              ),
              if (canAdjustLocally)
                Align(
                  alignment: Alignment.topRight,
                  child: Builder(
                    builder: (menuContext) {
                      Future<void> onSelect(Object? action) async {
                        if (action == 'kick') {
                          await controller.kick(participant.id);
                        }
                        if (action == 'dismiss') {
                          await controller.requestToSpeak(
                            userId: participant.id,
                            raised: false,
                          );
                        }
                        if (action == 'role' && stageRoleChange != null) {
                          await controller.setParticipantRole(
                            participant.id,
                            stageRoleChange,
                          );
                        }
                        if (action == 'volume' && context.mounted) {
                          await _showParticipantVolume(
                            context,
                            controller,
                            participant.id,
                          );
                        }
                        if (action == 'flag' && context.mounted) {
                          await _showParticipantFlag(
                            context,
                            controller,
                            participant,
                            siteUrl: siteUrl,
                            roomId: roomId,
                            controllerResolver: controllerResolver,
                          );
                        }
                      }

                      return Semantics(
                        container: true,
                        explicitChildNodes: true,
                        child: DDropdownMenu(
                          content: DDropdownMenuContent(
                            semanticLabel: context.l10n.participantActions,
                            width: 280,
                            children: [
                              DDropdownMenuItem(
                                onPressed: () => onSelect('volume'),
                                child: Text(context.l10n.localVolume),
                              ),
                              DDropdownMenuItem(
                                onPressed: () => onSelect('flag'),
                                child: Text(context.l10n.notifyModerators),
                              ),
                              if (stageRoleChange case final role?)
                                DDropdownMenuItem(
                                  onPressed: () => onSelect('role'),
                                  child: Text(
                                    role == VoiceRole.speaker
                                        ? context.l10n.makeSpeaker
                                        : context.l10n.moveToListeners,
                                  ),
                                ),
                              if (canManage && participant.handRaisedAt != null)
                                DDropdownMenuItem(
                                  onPressed: () => onSelect('dismiss'),
                                  child: Text(context.l10n.dismissRaisedHand),
                                ),
                              if (canKick)
                                DDropdownMenuItem(
                                  onPressed: () => onSelect('kick'),
                                  variant: DDropdownMenuItemVariant.destructive,
                                  child: Text(context.l10n.removeFromRoom),
                                ),
                            ],
                          ),
                          child: DDropdownMenuTrigger(
                            builder: (triggerContext, state) =>
                                DButton.iconOnly(
                                  tooltip: context.l10n.participantActions,
                                  variant: DButtonVariant.secondary,
                                  icon: const DIcon(DIcons.ellipsis, size: 16),
                                  focusNode: state.focusNode,
                                  hasPopup: true,
                                  expanded: state.open,
                                  onPressed: state.toggle,
                                ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.media?.removeListener(_mediaChanged);
    super.dispose();
  }
}

class _CallControls extends StatefulWidget {
  const _CallControls({
    required this.controller,
    required this.call,
    required this.siteUrl,
    required this.currentUserId,
    required this.recordingEnabled,
    this.autoStatusAvailable = false,
    this.inviteLink,
    this.controllerResolver,
  });
  final VoiceController controller;
  final VoiceCallSnapshot call;
  final String siteUrl;
  final int? currentUserId;
  final bool recordingEnabled;
  final bool autoStatusAvailable;
  final String? inviteLink;
  final VoiceController Function()? controllerResolver;

  @override
  State<_CallControls> createState() => _CallControlsState();
}

class _CallControlsState extends State<_CallControls> {
  final _options = DPopoverController();

  @override
  void dispose() {
    _options.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final call = widget.call;
    final siteUrl = widget.siteUrl;
    final currentUserId = widget.currentUserId;
    final recordingEnabled = widget.recordingEnabled;
    final autoStatusAvailable = widget.autoStatusAvailable;
    final inviteLink = widget.inviteLink;
    final controllerResolver = widget.controllerResolver;
    Widget option({
      required String label,
      required DIconData icon,
      required bool? selected,
      required VoidCallback onPressed,
    }) {
      if (!context.isTouch) {
        return VoiceToolbarControl(
          label: label,
          icon: icon,
          selected: selected,
          onPressed: onPressed,
        );
      }
      return DButton(
        label: Text(label),
        tooltip: label,
        icon: DIcon(icon),
        variant: selected == true
            ? DButtonVariant.primary
            : DButtonVariant.secondary,
        onPressed: () {
          _options.close();
          onPressed();
        },
      );
    }

    final me = call.room.participants
        .where((participant) => participant.id == currentUserId)
        .firstOrNull;
    final role = me?.role ?? call.room.membership?.role;
    final canPublish =
        call.room.type != VoiceRoomType.stage ||
        role == VoiceRole.moderator ||
        role == VoiceRole.speaker;
    final canPublishVideo =
        canPublish &&
        call.room.videoEnabled &&
        call.room.videoAllowed &&
        me?.canPublishVideo != false;
    final cameraOn = call.cameraEnabled || controller.cameraStarting;
    final canShare =
        (Platform.isMacOS || Platform.isLinux) &&
        canPublish &&
        call.room.videoEnabled &&
        call.room.screenShareAllowed &&
        me?.canScreenShare != false;
    final secondary = <Widget>[
      if (context.isTouch && canPublishVideo && cameraOn && !call.screenSharing)
        DButton.iconOnly(
          onPressed: controller.cameraStarting
              ? null
              : () {
                  _options.close();
                  unawaited(controller.switchCamera());
                },
          variant: DButtonVariant.secondary,
          tooltip: context.l10n.switchCamera,
          icon: const DIcon(DIcons.arrowsRotate),
        ),
      if (canShare)
        option(
          label: call.screenSharing
              ? context.l10n.stopSharing
              : context.l10n.shareScreen,
          icon: DIcons.display,
          selected: call.screenSharing,
          onPressed: () => controller.setScreenSharing(!call.screenSharing),
        ),
      if (call.room.type == VoiceRoomType.stage &&
          role == VoiceRole.participant)
        option(
          label: me?.handRaisedAt == null
              ? context.l10n.raiseHand
              : context.l10n.lowerHand,
          icon: DIcons.hand,
          selected: me?.handRaisedAt != null,
          onPressed: () =>
              controller.requestToSpeak(raised: me?.handRaisedAt == null),
        ),
      VoiceAgentInviteAction(
        controller: controller,
        siteUrl: siteUrl,
        roomId: call.room.id,
      ),
      if (call.room.canInvite)
        option(
          label: context.l10n.invitePeople,
          icon: DIcons.userPlus,
          selected: null,
          onPressed: () => _showVoiceInvite(
            context,
            controller,
            siteUrl: siteUrl,
            room: call.room,
            inviteLink: inviteLink,
          ),
        ),
      if (call.room.chatAvailable)
        option(
          label: context.l10n.roomChat,
          icon: DIcons.comment,
          selected: null,
          onPressed: () => _showVoiceChat(
            context,
            controller,
            siteUrl: siteUrl,
            roomId: call.room.id,
          ),
        ),
      if (call.room.canManage &&
          call.media.transport == VoiceTransport.livekit &&
          recordingEnabled)
        option(
          label: call.room.recording?.active == true
              ? context.l10n.stopRecording
              : context.l10n.startRecording,
          icon: DIcons.circle,
          selected: call.room.recording?.active == true,
          onPressed: () => _confirmRecording(
            context,
            controller,
            siteUrl: call.siteUrl,
            roomId: call.room.id,
            active: call.room.recording?.active == true,
            controllerResolver: controllerResolver,
          ),
        ),
      option(
        label: context.l10n.mediaSettings,
        icon: DIcons.gear,
        selected: null,
        onPressed: () => _showMediaSettings(
          context,
          controller,
          autoStatusAvailable: autoStatusAvailable,
        ),
      ),
      if (call.room.canManage)
        option(
          label: context.l10n.editRoom,
          icon: DIcons.gear,
          selected: null,
          onPressed: () => showVoiceRoomEditor(
            context,
            siteUrl: siteUrl,
            room: call.room,
            // A dialog can outlive the plugin session that opened it when
            // the root app is replaced. Resolve at save time; the explicit
            // controller remains the fallback for standalone widget hosts.
            controllerResolver: () =>
                _resolveController(context, controller, controllerResolver),
          ),
        ),
      if (call.room.canManage)
        option(
          label: context.l10n.manageMembers,
          icon: DIcons.users,
          selected: null,
          onPressed: () => _showVoiceMembers(
            context,
            controller,
            siteUrl: siteUrl,
            room: call.room,
          ),
        ),
    ];
    final primary = <Widget>[
      VoiceCallReactionButton(controller: controller),
      if (canPublish)
        VoiceToolbarControl(
          label: call.muted ? context.l10n.unmute : context.l10n.mute,
          icon: call.muted ? DIcons.microphoneSlash : DIcons.microphoneLines,
          selected: call.muted,
          onPressed: () => controller.setMuted(!call.muted),
        ),
      if (canPublishVideo)
        VoiceToolbarControl(
          label: cameraOn ? context.l10n.cameraOff : context.l10n.cameraOn,
          icon: cameraOn ? DIcons.videoSlash : DIcons.video,
          selected: cameraOn,
          onPressed: () => controller.setCameraEnabled(!cameraOn),
        ),
      VoiceToolbarControl(
        label: call.deafened ? context.l10n.listen : context.l10n.deafen,
        icon: DIcons.earListen,
        selected: call.deafened,
        onPressed: () => controller.setDeafened(!call.deafened),
      ),
      if (context.isTouch)
        DPopover(
          controller: _options,
          sheetOnMobile: true,
          content: DPopoverContent(
            semanticLabel: context.l10n.moreOptions,
            child: Wrap(
              spacing: DSpacing.controlGap,
              runSpacing: DSpacing.controlGap,
              children: secondary,
            ),
          ),
          child: DPopoverTrigger(
            builder: (context, state) => DButton.iconOnly(
              tooltip: context.l10n.moreOptions,
              icon: const DIcon(DIcons.ellipsis),
              variant: DButtonVariant.secondary,
              focusNode: state.focusNode,
              expanded: state.open,
              onPressed: state.toggle,
            ),
          ),
        )
      else
        ...secondary,
      if (context.isTouch)
        DButton.iconOnly(
          onPressed: controller.leave,
          tooltip: context.l10n.leaveRoom,
          icon: const DIcon(DIcons.phoneSlash),
          variant: DButtonVariant.destructive,
        )
      else
        DButton(
          onPressed: controller.leave,
          label: Text(context.l10n.leaveRoom),
          icon: const DIcon(DIcons.phoneSlash),
          variant: DButtonVariant.destructive,
        ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          call.deafened
              ? context.l10n.voiceSoundOff
              : call.muted
              ? context.l10n.voiceMicrophoneMuted
              : context.l10n.voiceMicrophoneOn,
          style: Theme.of(context).textTheme.labelSmall,
        ),
        const SizedBox(height: DSpacing.md),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: DSpacing.controlGap,
          runSpacing: DSpacing.controlGap,
          children: primary,
        ),
      ],
    );
  }
}

/// A Voice toolbar action that preserves controlled toggle state when present.
///
/// This remains plugin-owned: callers outside Voice should use [DToggle] or
/// [DButton] directly. It is public within this library so the isolated review
/// harness can mount the exact production adapter without network/media state.
class VoiceToolbarControl extends StatelessWidget {
  const VoiceToolbarControl({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final DIconData icon;

  /// Null identifies a momentary action; non-null values are controlled
  /// independent toggle state owned by the voice controller.
  final bool? selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => selected == null
      ? DButton.iconOnly(
          onPressed: onPressed,
          variant: DButtonVariant.secondary,
          tooltip: label,
          icon: DIcon(icon),
        )
      : DTooltip(
          message: label,
          excludeFromSemantics: true,
          child: DToggle.iconOnly(
            variant: DToggleVariant.outline,
            pressed: selected,
            onPressedChanged: (_) => onPressed(),
            semanticLabel: label,
            icon: DIcon(icon),
          ),
        );
}

class VoiceVideoSurface extends StatelessWidget {
  const VoiceVideoSurface({super.key, required this.track});
  final VoiceVideoHandle track;

  @override
  Widget build(BuildContext context) => track.buildSurface();
}

Future<void> _showVoiceRoomForm({
  required BuildContext context,
  required String title,
  required Widget Function(BuildContext, DDialogController<void>) builder,
}) {
  if (context.isTouch) {
    return showDSheet<void>(
      context: context,
      useRootNavigator: true,
      side: DSheetSide.bottom,
      inset: true,
      fillAvailableHeight: true,
      builder: (context, sheet) => DSheetContent(
        side: DSheetSide.bottom,
        semanticLabel: title,
        showCloseButton: false,
        topBottomMaxHeightFactor: 1,
        scrollWholeSheet: false,
        children: [Expanded(child: builder(context, sheet))],
      ),
    );
  }
  return showDDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: builder,
  );
}

class _VoiceRoomFormLayout extends StatelessWidget {
  const _VoiceRoomFormLayout({
    required this.title,
    required this.child,
    required this.actions,
    this.maxWidth = 520,
    this.scrollBody = true,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final double maxWidth;
  final bool scrollBody;

  @override
  Widget build(BuildContext context) {
    if (context.isTouch) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ComposerSheetHeader(title: title),
          Expanded(
            child: scrollBody
                ? DSheetBody(
                    padding: const EdgeInsets.fromLTRB(
                      DSpacing.lg,
                      0,
                      DSpacing.lg,
                      DSpacing.lg,
                    ),
                    child: child,
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(
                      DSpacing.lg,
                      0,
                      DSpacing.lg,
                      DSpacing.lg,
                    ),
                    child: child,
                  ),
          ),
          const DSeparator(),
          DSheetFooter(children: actions),
        ],
      );
    }
    return DDialogContent(
      showCloseButton: false,
      maxWidth: maxWidth,
      semanticLabel: title,
      children: [
        DDialogHeader(children: [DDialogTitle(child: Text(title))]),
        if (scrollBody)
          DDialogScrollArea(maxHeightFactor: .65, child: child)
        else
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .65,
            ),
            child: child,
          ),
        DDialogFooter(children: actions),
      ],
    );
  }
}

Future<void> _showVoiceInvite(
  BuildContext context,
  VoiceController controller, {
  required String siteUrl,
  required VoiceRoom room,
  required String? inviteLink,
}) async {
  final invitation = controller.userInvitation(siteUrl, room.id);
  try {
    await _showVoiceRoomForm(
      context: context,
      title: context.l10n.inviteTo(room.name),
      builder: (context, dialog) => _VoiceInviteDialog(
        invitation: invitation,
        siteUrl: siteUrl,
        room: room,
        inviteLink: inviteLink,
        dialog: dialog,
      ),
    );
  } finally {
    invitation.retire();
  }
}

class _VoiceInviteDialog extends StatefulWidget {
  const _VoiceInviteDialog({
    required this.invitation,
    required this.siteUrl,
    required this.room,
    required this.inviteLink,
    required this.dialog,
  });

  final VoiceUserInvitationSession invitation;
  final String siteUrl;
  final VoiceRoom room;
  final String? inviteLink;
  final DDialogController<void> dialog;

  @override
  State<_VoiceInviteDialog> createState() => _VoiceInviteDialogState();
}

class _VoiceInviteDialogState extends State<_VoiceInviteDialog> {
  final TextEditingController _username = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(widget.invitation.loadSuggestions());
  }

  Future<bool> _invite(List<String> usernames) async {
    final outcome = await widget.invitation.submit(usernames);
    if (!mounted || !widget.invitation.isCurrent) return false;
    switch (outcome) {
      case VoiceUserInvitationAccepted(:final result):
        if (result.invitedUsernames.isNotEmpty) {
          final count = result.invitedUsernames.length;
          DToast.show(
            context,
            count == 1
                ? appL10n.inviteSent
                : appL10n.invitesSent((count).toString()),
            type: DToastType.success,
          );
        }
        if (result.skippedUsernames.isNotEmpty) {
          DToast.show(
            context,
            appL10n.canTBeInvitedBecauseTheyDonTHaveAccessTo(
              (result.skippedUsernames.map((name) => '@$name').join(', '))
                  .toString(),
            ),
            type: DToastType.warning,
          );
        }
        return true;
      case VoiceUserInvitationRefused(:final error):
        DToast.show(
          context,
          failureText(error, fallback: appL10n.couldnTSendTheInvite),
          type: DToastType.error,
        );
        return false;
      case VoiceUserInvitationStatus():
        return false;
    }
  }

  Future<void> _inviteTyped() async {
    final typed = _username.text;
    // Cleared only once sent, and never over a name typed since.
    if (await _invite([typed]) && mounted && _username.text == typed) {
      _username.clear();
    }
  }

  @override
  void dispose() {
    widget.invitation.dispose();
    _username.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.invitation, builder: _buildForm);

  Widget _buildForm(BuildContext context, Widget? _) {
    final suggestions = widget.invitation.suggestions;
    final link = widget.inviteLink;
    final available = widget.invitation.available;
    final mobile = context.isTouch;
    final username = DInput(
      controller: _username,
      autofocus: !mobile,
      labelText: context.l10n.inviteByName,
      hintText: context.l10n.usernameLowercase,
      onSubmitted: (_) => unawaited(_inviteTyped()),
    );
    final send = DButton(
      onPressed: available ? _inviteTyped : null,
      icon: const DIcon(DIcons.paperPlane),
      label: Text(context.l10n.sendInvite),
      variant: DButtonVariant.primary,
      expanded: mobile,
      loading: widget.invitation.sending,
    );
    return _VoiceRoomFormLayout(
      title: context.l10n.inviteTo(widget.room.name),
      actions: [
        if (mobile) send,
        DButton(
          onPressed: widget.dialog.close,
          label: Text(context.l10n.done),
          variant: mobile ? DButtonVariant.secondary : DButtonVariant.primary,
          expanded: mobile,
        ),
      ],
      scrollBody: false,
      child: CustomScrollView(
        primary: false,
        shrinkWrap: true,
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mobile)
                  username
                else
                  Row(
                    children: [
                      Expanded(child: username),
                      const SizedBox(width: DSpacing.sm),
                      send,
                    ],
                  ),
                if (suggestions != null && suggestions.isNotEmpty) ...[
                  const SizedBox(height: DSpacing.lg),
                  Text(context.l10n.peopleYouVeSharedThisRoomWith),
                ],
              ],
            ),
          ),
          if (suggestions != null)
            SliverList.builder(
              itemCount: suggestions.length,
              itemBuilder: (context, index) {
                final suggestion = suggestions[index];
                return DItem(
                  children: [
                    DItemMedia(
                      variant: DItemMediaVariant.avatar,
                      child: DAvatar.frame(
                        child: SizedBox.square(
                          dimension: 36,
                          child: AvatarImage(
                            url: suggestion.user.avatarUrl(
                              widget.siteUrl,
                              size: 72,
                            ),
                            size: 36,
                            fallback: ColoredBox(
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHigh,
                            ),
                          ),
                        ),
                      ),
                    ),
                    DItemContent(
                      children: [
                        DItemTitle(child: Text(suggestion.user.username)),
                        DItemDescription(
                          child: Text(
                            context.l10n.togetherRecently(
                              _timeTogether(suggestion.totalSeconds),
                            ),
                          ),
                        ),
                      ],
                    ),
                    DItemActions(
                      children: [
                        if (widget.invitation.invitedUsernames.contains(
                          suggestion.user.username,
                        ))
                          Text(context.l10n.invited)
                        else
                          DButton(
                            onPressed: available
                                ? () => _invite([suggestion.user.username])
                                : null,
                            label: Text(context.l10n.invite),
                            variant: DButtonVariant.secondary,
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          if (link != null)
            SliverToBoxAdapter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: DSpacing.lg),
                  Text(context.l10n.orShareAnInviteLink),
                  const SizedBox(height: DSpacing.xs),
                  Flex(
                    direction: mobile ? Axis.vertical : Axis.horizontal,
                    crossAxisAlignment: mobile
                        ? CrossAxisAlignment.stretch
                        : CrossAxisAlignment.center,
                    children: [
                      if (mobile)
                        SelectableText(link)
                      else
                        Expanded(child: SelectableText(link)),
                      const SizedBox(width: DSpacing.sm, height: DSpacing.sm),
                      DButton(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: link));
                          if (context.mounted) {
                            DToast.show(
                              context,
                              context.l10n.linkCopiedToClipboard,
                              type: DToastType.success,
                            );
                          }
                        },
                        icon: const DIcon(DIcons.copy),
                        label: Text(context.l10n.copy),
                        variant: DButtonVariant.secondary,
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _timeTogether(int seconds) {
    if (seconds >= 3600) return '${(seconds / 3600).round()}h';
    if (seconds >= 60) return '${(seconds / 60).round()}m';
    return '${seconds}s';
  }
}

Future<void> _showParticipantVolume(
  BuildContext context,
  VoiceController controller,
  int participantId,
) async {
  final call = controller.call;
  if (call == null) return;
  final ownsAccount = controller.captureSiteSession(call.siteUrl);
  bool ownsCall() =>
      ownsAccount() &&
      controller.call?.siteUrl == call.siteUrl &&
      controller.call?.room.id == call.room.id;
  var volume = await controller.participantVolume(
    call.siteUrl,
    call.room.id,
    participantId,
  );
  if (!context.mounted || !ownsCall()) return;
  await showDDialog<void>(
    context: context,
    builder: (context, dialog) => StatefulBuilder(
      builder: (context, setState) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => DDialogContent(
          showCloseButton: false,
          semanticLabel: context.l10n.participantVolumeVoiceroomview,
          children: [
            DDialogHeader(
              children: [
                DDialogTitle(
                  child: Text(context.l10n.participantVolumeVoiceroomview),
                ),
              ],
            ),
            VoiceParticipantVolumeSlider(
              value: volume,
              onChanged: ownsCall()
                  ? (value) {
                      if (!ownsCall()) return;
                      setState(() => volume = value);
                      unawaited(
                        controller.setParticipantVolume(
                          call.siteUrl,
                          call.room.id,
                          participantId,
                          value,
                        ),
                      );
                    }
                  : null,
            ),
            DDialogFooter(
              children: [
                DButton(
                  onPressed: dialog.close,
                  label: Text(context.l10n.done),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showMediaSettings(
  BuildContext context,
  VoiceController controller, {
  bool autoStatusAvailable = false,
}) async {
  final devices = await controller.mediaDevices();
  if (!context.mounted) return;
  final inputs = devices
      .where((device) => device.kind == 'audioinput')
      .toList();
  final outputs = devices
      .where((device) => device.kind == 'audiooutput')
      .toList();
  final cameras = devices
      .where((device) => device.kind == 'videoinput')
      .toList();
  var input = _heldDevice(controller.audioInputDeviceId, inputs);
  var output = _heldDevice(controller.audioOutputDeviceId, outputs);
  var camera = _heldDevice(controller.cameraDeviceId, cameras);
  var pushToTalk = controller.pushToTalkEnabled;
  var autoStatus = controller.autoStatusEnabled;
  var testing = false;
  final ownerContext = context;
  await _showVoiceRoomForm(
    context: context,
    title: context.l10n.mediaSettings,
    builder: (context, dialog) => StatefulBuilder(
      builder: (context, setState) {
        final mobile = context.isTouch;
        final testMicrophone = DButton(
          variant: DButtonVariant.secondary,
          expanded: mobile,
          onPressed: testing
              ? null
              : () async {
                  if (testing) return;
                  setState(() => testing = true);
                  try {
                    final available = await probeVoiceMicrophone(
                      deviceId: input,
                    );
                    if (ownerContext.mounted &&
                        context.mounted &&
                        ModalRoute.of(context)?.isCurrent == true) {
                      DToast.show(
                        context,
                        available
                            ? appL10n.microphoneIsAvailable
                            : appL10n.couldnTTestTheMicrophonePleaseTryAgain,
                        type: available ? DToastType.success : DToastType.error,
                      );
                    }
                  } finally {
                    if (ownerContext.mounted &&
                        context.mounted &&
                        ModalRoute.of(context)?.isActive == true) {
                      setState(() => testing = false);
                    }
                  }
                },
          icon: const DIcon(DIcons.microphoneLines),
          label: Text(appL10n.testMicrophone),
          loading: testing,
          loadingLabel: Text(appL10n.testing),
        );
        return _VoiceRoomFormLayout(
          title: context.l10n.mediaSettings,
          maxWidth: 480,
          actions: [
            if (mobile) testMicrophone,
            DButton(
              onPressed: dialog.close,
              label: Text(context.l10n.done),
              variant: DButtonVariant.primary,
              expanded: mobile,
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: DSpacing.lg,
            children: [
              _DevicePicker(
                label: appL10n.microphone,
                devices: inputs,
                value: input,
                onChanged: (value) async {
                  if (value == null) return;
                  setState(() => input = value);
                  await controller.selectAudioInput(value);
                },
              ),
              _DevicePicker(
                label: appL10n.speaker,
                devices: outputs,
                value: output,
                onChanged: (value) async {
                  if (value == null) return;
                  setState(() => output = value);
                  await controller.selectAudioOutput(value);
                },
              ),
              _DevicePicker(
                label: appL10n.camera,
                devices: cameras,
                value: camera,
                onChanged: (value) async {
                  if (value == null) return;
                  setState(() => camera = value);
                  await controller.selectCamera(value);
                },
              ),
              if (!mobile && (Platform.isMacOS || Platform.isLinux))
                DSwitchTile(
                  value: pushToTalk,
                  title: DLabel(child: Text(appL10n.pushToTalk)),
                  subtitle: Text(appL10n.holdSpaceWhileTheRoomIsFocused),
                  onChanged: (value) async {
                    setState(() => pushToTalk = value);
                    await controller.setPushToTalkEnabled(value);
                  },
                ),
              if (autoStatusAvailable)
                DSwitchTile(
                  value: autoStatus,
                  title: DLabel(child: Text(appL10n.showMyStatusWhileInACall)),
                  subtitle: Text(appL10n.setsYourUserStatusToTheRoomYouAreIn),
                  onChanged: (value) async {
                    setState(() => autoStatus = value);
                    await controller.setAutoStatusEnabled(value);
                  },
                ),
              DItem(
                padding: EdgeInsets.zero,
                children: [
                  DItemContent(
                    children: [
                      DItemTitle(child: Text(appL10n.nativeNoiseSuppression)),
                      DItemDescription(
                        child: Text(
                          appL10n
                              .echoCancellationNoiseSuppressionAndAutomaticGainControlAreActive,
                        ),
                      ),
                    ],
                  ),
                  const DIcon(DIcons.check, size: 18),
                ],
              ),
              if (!mobile) testMicrophone,
            ],
          ),
        );
      },
    ),
  );
}

String? _heldDevice(String? held, List<rtc.MediaDeviceInfo> devices) =>
    devices.any((device) => device.deviceId == held)
    ? held
    : devices.firstOrNull?.deviceId;

class _DevicePicker extends StatelessWidget {
  const _DevicePicker({
    required this.label,
    required this.devices,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<rtc.MediaDeviceInfo> devices;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DSelect<String>.controlled(
    isExpanded: true,
    value: value,
    label: Text(label),
    onChanged: devices.isEmpty ? null : onChanged,
    entries: [
      for (final device in devices)
        DSelectOption(
          value: device.deviceId,
          label: device.label.isEmpty
              ? context.l10n.messageDefaultVoiceroomview((label).toString())
              : device.label,
          child: Text(
            device.label.isEmpty
                ? context.l10n.messageDefaultVoiceroomview((label).toString())
                : device.label,
          ),
        ),
    ],
    initialValue: value,
    enabled: devices.isNotEmpty,
  );
}

Future<void> _showParticipantFlag(
  BuildContext context,
  VoiceController controller,
  VoiceParticipant participant, {
  required String siteUrl,
  required int roomId,
  VoiceController Function()? controllerResolver,
}) async {
  final ownsAccount = controller.captureSiteSession(siteUrl);
  final message = await showDDialog<String>(
    context: context,
    builder: (context, dialog) => _ParticipantFlagDialog(
      username: participant.username,
      onClose: dialog.close,
    ),
  );
  if (message == null || message.trim().isEmpty || !context.mounted) return;
  final current = _resolveController(context, controller, controllerResolver);
  final call = current.call;
  if (!ownsAccount() || call?.siteUrl != siteUrl || call?.room.id != roomId) {
    return;
  }
  final sent = await current.flagParticipant(participant.id, message);
  if (!sent && context.mounted) {
    DToast.show(
      context,
      appL10n.moderatorNotificationIsUnavailable,
      type: DToastType.error,
    );
  }
}

class _ParticipantFlagDialog extends StatefulWidget {
  const _ParticipantFlagDialog({required this.username, required this.onClose});

  final String username;
  final ValueChanged<String?> onClose;

  @override
  State<_ParticipantFlagDialog> createState() => _ParticipantFlagDialogState();
}

class _ParticipantFlagDialogState extends State<_ParticipantFlagDialog> {
  final TextEditingController _message = TextEditingController();

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DDialogContent(
    maxWidth: 528,
    semanticLabel: context.l10n.notifyModeratorsAbout(widget.username),
    showCloseButton: false,
    children: [
      DDialogHeader(
        children: [
          DDialogTitle(
            child: Text(context.l10n.notifyModeratorsAbout(widget.username)),
          ),
        ],
      ),
      DTextarea(
        controller: _message,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        labelText: context.l10n.whatShouldModeratorsKnow,
      ),
      DDialogFooter(
        children: [
          DButton(
            onPressed: () => widget.onClose(null),
            label: Text(context.l10n.cancel),
            variant: DButtonVariant.outline,
          ),
          DButton(
            onPressed: () => widget.onClose(_message.text),
            label: Text(context.l10n.notify),
            variant: DButtonVariant.primary,
          ),
        ],
      ),
    ],
  );
}

Future<void> _confirmRecording(
  BuildContext context,
  VoiceController controller, {
  required String siteUrl,
  required int roomId,
  required bool active,
  VoiceController Function()? controllerResolver,
}) async {
  final ownsAccount = controller.captureSiteSession(siteUrl);
  final confirmed = await showDiscourseAlertDialog<bool>(
    context: context,
    title: Text(
      active
          ? appL10n.stopRecordingVoiceroomview
          : appL10n.startRecordingVoiceroomview,
    ),
    description: Text(
      active
          ? appL10n.theCurrentRoomRecordingWillStop
          : appL10n.everyParticipantWillSeeThatThisRoomIsBeingRecorded,
    ),
    cancelLabel: Text(appL10n.cancel),
    actionLabel: Text(active ? appL10n.stop : appL10n.start),
    cancelResult: false,
    actionResult: true,
    actionVariant: active ? DButtonVariant.destructive : DButtonVariant.primary,
  );
  if (confirmed == true && context.mounted) {
    final current = _resolveController(context, controller, controllerResolver);
    final call = current.call;
    if (!ownsAccount() || call?.siteUrl != siteUrl || call?.room.id != roomId) {
      return;
    }
    await current.setRecording(!active);
  }
}

VoiceController _resolveController(
  BuildContext context,
  VoiceController fallback,
  VoiceController Function()? resolver,
) =>
    resolver?.call() ??
    PluginUiScope.maybe(context, voiceControllerService) ??
    fallback;

Future<void> _showVoiceChat(
  BuildContext context,
  VoiceController controller, {
  required String siteUrl,
  required int roomId,
}) async {
  unawaited(controller.openChat(siteUrl, roomId));
  try {
    await showDSheet<void>(
      context: context,
      side: DSheetSide.bottom,
      builder: (context, _) => DSheetContent(
        side: DSheetSide.bottom,
        topBottomMaxHeightFactor: .85,
        semanticLabel: appL10n.roomChat,
        children: [
          DSheetHeader(children: [DSheetTitle(child: Text(appL10n.roomChat))]),
          _VoiceChatSheet(
            controller: controller,
            siteUrl: siteUrl,
            roomId: roomId,
          ),
        ],
      ),
    );
  } finally {
    controller.closeChat(siteUrl, roomId);
  }
}

class _VoiceChatSheet extends StatefulWidget {
  const _VoiceChatSheet({
    required this.controller,
    required this.siteUrl,
    required this.roomId,
  });

  final VoiceController controller;
  final String siteUrl;
  final int roomId;

  @override
  State<_VoiceChatSheet> createState() => _VoiceChatSheetState();
}

class _VoiceChatSheetState extends State<_VoiceChatSheet> {
  final TextEditingController _composer = TextEditingController();

  /// Spans this sheet's whole send, including the credential read the
  /// controller awaits before it reports the room chat as sending.
  bool _sending = false;

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  VoiceChatSnapshot? get _chat =>
      widget.controller.chat(widget.siteUrl, widget.roomId);

  Future<void> _send() async {
    final text = _composer.text;
    if (_sending || (_chat?.sending ?? false) || text.trim().isEmpty) return;
    // Cleared up front so the next message can be written while this one is
    // in flight. A failed send hands its text back only to an empty
    // composer, never over what was typed since.
    _composer.clear();
    setState(() => _sending = true);
    await widget.controller.sendChatMessage(
      widget.siteUrl,
      widget.roomId,
      text,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (_chat?.error != null && _composer.text.isEmpty) {
      _composer.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) {
                final chat = _chat;
                return Column(
                  children: [
                    if (chat?.error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: DSpacing.sm),
                        child: DAlert(
                          variant: DAlertVariant.destructive,
                          description: DAlertDescription(child: Text(error)),
                        ),
                      ),
                    Expanded(child: _messages(chat)),
                  ],
                );
              },
            ),
          ),
          Row(
            children: [
              Expanded(
                child: DTextarea(
                  controller: _composer,
                  minLines: 1,
                  maxLines: 4,
                  hintText: context.l10n.messageTheRoom,
                ),
              ),
              ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => DButton.iconOnly(
                  onPressed: _send,
                  loading: _sending || (_chat?.sending ?? false),
                  variant: DButtonVariant.primary,
                  tooltip: context.l10n.sendMessage,
                  icon: const DIcon(DIcons.paperPlane),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _loadOlder() =>
      widget.controller.loadOlderChat(widget.siteUrl, widget.roomId);

  Widget _messages(VoiceChatSnapshot? chat) {
    if (chat == null) return const SizedBox.shrink();
    if (chat.messages.isEmpty) {
      // Lists draw no loading indicator, and a failure is told by the alert
      // rather than read as an empty room.
      return chat.loading || chat.error != null
          ? const SizedBox.shrink()
          : Center(child: Text(appL10n.noMessagesYetVoiceroomview));
    }
    return ListView.builder(
      reverse: true,
      itemCount: chat.messages.length + (chat.canLoadMorePast ? 1 : 0),
      itemBuilder: (context, index) {
        if (chat.canLoadMorePast && index == chat.messages.length) {
          return ScrollPageTrigger(
            enabled: !chat.loading && chat.error == null,
            onLoad: () => unawaited(_loadOlder()),
            child: chat.error == null
                ? const SizedBox.shrink()
                : Center(
                    child: DButton(
                      onPressed: chat.loading ? null : _loadOlder,
                      label: Text(context.l10n.tryAgain),
                      variant: DButtonVariant.link,
                    ),
                  ),
          );
        }
        final message = chat.messages[chat.messages.length - 1 - index];
        return DItem(
          children: [
            DItemContent(
              children: [
                DItemTitle(
                  child: PluginNamePolicyBuilder(
                    siteConfig: widget.controller.siteConfigListenableFor(
                      widget.siteUrl,
                    ),
                    builder: (context, policy) => Text(
                      policy.author(
                        username: message.author.username,
                        name: message.author.name,
                      ),
                    ),
                  ),
                ),
                DItemDescription(
                  child: CookedHtml(
                    html: message.cooked,
                    siteUrl: widget.siteUrl,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

Future<void> _showVoiceMembers(
  BuildContext context,
  VoiceController controller, {
  required String siteUrl,
  required VoiceRoom room,
}) async {
  final result = await controller.openMembershipEditor(siteUrl, room.id);
  switch (result) {
    case VoiceMembershipOpenFailure():
      if (context.mounted && result.isCurrent) {
        DToast.show(
          context,
          appL10n.couldnTLoadTheRoomSMembers,
          type: DToastType.error,
        );
      }
    case VoiceMembershipOpened(:final editor):
      if (!context.mounted || !editor.isCurrent) {
        editor.dispose();
        return;
      }
      try {
        await showDDialog<void>(
          context: context,
          useRootNavigator: true,
          builder: (context, dialog) => _VoiceMembersDialog(
            editor: editor,
            room: room,
            dialog: dialog,
            controller: controller,
            siteUrl: siteUrl,
          ),
        );
      } finally {
        editor.retire();
      }
  }
}

class _VoiceMembersDialog extends StatefulWidget {
  const _VoiceMembersDialog({
    required this.editor,
    required this.room,
    required this.dialog,
    required this.controller,
    required this.siteUrl,
  });

  final VoiceController controller;
  final String siteUrl;
  final VoiceMembershipEditor editor;
  final VoiceRoom room;
  final DDialogController<void> dialog;

  @override
  State<_VoiceMembersDialog> createState() => _VoiceMembersDialogState();
}

class _VoiceMembersDialogState extends State<_VoiceMembersDialog> {
  final TextEditingController _username = TextEditingController();
  VoiceRole _newRole = VoiceRole.participant;

  @override
  void initState() {
    super.initState();
    widget.editor.addListener(_onEditorChanged);
  }

  void _onEditorChanged() => setState(() {});

  @override
  void dispose() {
    widget.editor.removeListener(_onEditorChanged);
    widget.editor.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _updateMember(VoiceMembership membership, VoiceRole role) =>
      _showResult(widget.editor.changeRole(membership.id, role));

  Future<void> _removeMember(VoiceMembership membership) =>
      _showResult(widget.editor.remove(membership.id));

  Future<void> _addMember() async {
    final typed = _username.text;
    final value = typed.trim();
    if (value.isEmpty) return;
    await _showResult(
      widget.editor.add(
        value,
        _newRole,
        onAccepted: () {
          if (_username.text == typed) _username.clear();
        },
      ),
    );
  }

  Future<void> _showResult(Future<VoiceMembershipEditResult> operation) async {
    final result = await operation;
    if (!mounted || !widget.editor.isCurrent) return;
    final message = switch (result) {
      VoiceMembershipEditRefused(:final message) => message,
      VoiceMembershipEditStatus.refreshFailed =>
        appL10n.couldnTRefreshTheRoomSMembers,
      VoiceMembershipEditStatus.accepted ||
      VoiceMembershipEditStatus.busy ||
      VoiceMembershipEditStatus.retired => null,
    };
    if (message != null) DToast.show(context, message, type: DToastType.error);
  }

  @override
  Widget build(BuildContext context) {
    final available = widget.editor.available;
    return DDialogContent(
      showCloseButton: false,
      maxWidth: 560,
      semanticLabel: context.l10n.membersOf(widget.room.name),
      children: [
        DDialogHeader(
          children: [
            DDialogTitle(child: Text(context.l10n.membersOf(widget.room.name))),
          ],
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .5,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: widget.editor.memberships.length,
            itemBuilder: (context, index) {
              final membership = widget.editor.memberships[index];
              return DItem(
                children: [
                  DItemContent(
                    children: [
                      DItemTitle(
                        child: PluginNamePolicyBuilder(
                          siteConfig: widget.controller.siteConfigListenableFor(
                            widget.siteUrl,
                          ),
                          builder: (context, policy) =>
                              Text(switch (membership.user) {
                                final user? => policy.person(
                                  username: user.username,
                                  name: user.name,
                                ),
                                null => context.l10n.user(
                                  membership.userId.toString(),
                                ),
                              }),
                        ),
                      ),
                      DItemDescription(child: Text(membership.role.name)),
                    ],
                  ),
                  DItemActions(
                    children: [
                      DDropdownMenu(
                        content: DDropdownMenuContent(
                          semanticLabel: context.l10n.changeRole,
                          width: 280,
                          children: [
                            for (final role in VoiceRole.values)
                              DDropdownMenuItem(
                                onPressed: () =>
                                    _updateMember(membership, role),
                                child: Text(role.name),
                              ),
                          ],
                        ),
                        child: DDropdownMenuTrigger(
                          builder: (triggerContext, state) => DButton.iconOnly(
                            tooltip: context.l10n.changeRole,
                            variant: DButtonVariant.ghost,
                            icon: const DIcon(DIcons.ellipsisVertical),
                            focusNode: state.focusNode,
                            hasPopup: true,
                            expanded: state.open,
                            onPressed: available ? state.toggle : null,
                          ),
                        ),
                      ),
                      if (membership.userId != widget.room.creatorId)
                        DButton.iconOnly(
                          onPressed: available
                              ? () => _removeMember(membership)
                              : null,
                          variant: DButtonVariant.ghost,
                          tooltip: context.l10n.removeMember,
                          icon: const DIcon(DIcons.trashCan),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        const DSeparator(),
        Row(
          children: [
            Expanded(
              child: DInput(
                controller: _username,
                labelText: context.l10n.username,
              ),
            ),
            const SizedBox(width: DSpacing.sm),
            SizedBox(
              width: 120,
              child: DSelect<VoiceRole>.controlled(
                isExpanded: true,
                value: _newRole,
                onChanged: (value) =>
                    setState(() => _newRole = value ?? _newRole),
                entries: [
                  for (final role in VoiceRole.values)
                    DSelectOption(
                      value: role,
                      label: role.name,
                      child: Text(role.name),
                    ),
                ],
                initialValue: _newRole,
              ),
            ),
            DButton.iconOnly(
              onPressed: available ? _addMember : null,
              variant: DButtonVariant.secondary,
              tooltip: context.l10n.addMember,
              icon: const DIcon(DIcons.userPlus),
            ),
          ],
        ),
        DDialogFooter(
          children: [
            DButton(
              onPressed: widget.dialog.close,
              label: Text(context.l10n.done),
            ),
          ],
        ),
      ],
    );
  }
}

/// Local participant-volume input; persistence and call ownership stay in the caller.
class VoiceParticipantVolumeSlider extends StatelessWidget {
  const VoiceParticipantVolumeSlider({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final double value;
  final ValueChanged<double>? onChanged;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 280,
    height: 48,
    child: DSlider(
      value: value,
      max: 1,
      step: 0.1,
      semanticLabel: context.l10n.participantVolumeVoiceroomview,
      semanticFormatterCallback: (value) => '${(value * 100).round()}%',
      onChanged: onChanged,
    ),
  );
}
