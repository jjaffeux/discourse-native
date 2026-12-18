import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'chat_channel.dart';
import 'chat_channel_actions.dart';
import 'chat_channel_editor.dart';
import 'chat_channel_members_session.dart';
import 'chat_channel_status.dart';
import 'chat_controller.dart';
import 'chat_name_policy_builder.dart';
import 'chat_plugin_data.dart';
import 'chat_route.dart';
import 'chat_shell_service.dart';
import 'chat_user_avatar.dart';

class ChatChannelInfoView extends StatelessWidget {
  const ChatChannelInfoView({
    super.key,
    required this.siteUrl,
    required this.channelId,
    required this.tab,
    required this.chat,
  });

  final String siteUrl;
  final int channelId;
  final ChatChannelInfoTab tab;
  final ChatController chat;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ChatChannel?>(
      valueListenable: chat.channelRef(siteUrl, channelId),
      builder: (context, channel, _) {
        if (channel == null) {
          return Center(
            child: Text(context.l10n.thisChannelIsNoLongerAvailable),
          );
        }

        if (tab == ChatChannelInfoTab.members &&
            channel.status != ChatChannelStatus.open) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            PluginUiScope.require(
              context,
              chatShellService,
            ).openChannelInfo(siteUrl: siteUrl, channelId: channelId);
          });
          return const SizedBox.shrink();
        }

        return Column(
          children: [
            if (channel.status == ChatChannelStatus.open)
              _ChannelInfoTabs(
                siteUrl: siteUrl,
                channel: channel,
                selected: tab,
              ),
            Expanded(
              child: switch (tab) {
                ChatChannelInfoTab.settings => _ChannelSettings(
                  siteUrl: siteUrl,
                  channelId: channelId,
                  chat: chat,
                ),
                ChatChannelInfoTab.members => _ChannelMembers(
                  siteUrl: siteUrl,
                  channelId: channelId,
                  membershipsCount: channel.membershipsCount,
                  chat: chat,
                ),
              },
            ),
          ],
        );
      },
    );
  }
}

class _ChannelInfoTabs extends StatelessWidget {
  const _ChannelInfoTabs({
    required this.siteUrl,
    required this.channel,
    required this.selected,
  });

  final String siteUrl;
  final ChatChannel channel;
  final ChatChannelInfoTab selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final leadingSpace = constraints.maxWidth <= 740 ? 8.0 : 22.0;
            return ConstrainedBox(
              key: const ValueKey('chat-channel-info-tabs'),
              constraints: const BoxConstraints(minHeight: 58),
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: leadingSpace),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DTabs<ChatChannelInfoTab>.controlled(
                    value: selected,
                    onChanged: (tab) {
                      if (tab == null || tab == selected) return;
                      PluginUiScope.require(
                        context,
                        chatShellService,
                      ).openChannelInfo(
                        siteUrl: siteUrl,
                        channelId: channel.id,
                        tab: tab,
                      );
                    },
                    children: [
                      DTabList<ChatChannelInfoTab>(
                        variant: DTabListVariant.line,
                        size: DControlSize.large,
                        children: [
                          DTabTrigger(
                            key: const ValueKey(
                              'chat-channel-info-settings-tab',
                            ),
                            value: ChatChannelInfoTab.settings,
                            child: Text(context.l10n.settings),
                          ),
                          DTabTrigger(
                            key: const ValueKey(
                              'chat-channel-info-members-tab',
                            ),
                            value: ChatChannelInfoTab.members,
                            child: Text(
                              channel.isCategoryChannel
                                  ? context.l10n.members(
                                      channel.membershipsCount.toString(),
                                    )
                                  : context.l10n.membersChatchannelinfoview,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ChannelSettings extends StatelessWidget {
  const _ChannelSettings({
    required this.siteUrl,
    required this.channelId,
    required this.chat,
  });

  final String siteUrl;
  final int channelId;
  final ChatController chat;

  void _notice(BuildContext context, String message) {
    DToast.show(context, message, type: DToastType.error);
  }

  Future<void> _changeNotifications(
    BuildContext context, {
    bool? muted,
    DateTime? mutedUntil,
    ChatChannelNotificationLevel? notificationLevel,
  }) async {
    final error = await chat.updateChannelNotifications(
      siteUrl,
      channelId,
      muted: muted,
      mutedUntil: mutedUntil,
      notificationLevel: notificationLevel,
    );
    if (error != null && context.mounted) _notice(context, error);
  }

  Future<void> _toggleThreading(BuildContext context, bool enabled) async {
    final error = await chat.updateChannelThreading(
      siteUrl,
      channelId,
      enabled,
    );
    if (error != null && context.mounted) _notice(context, error);
  }

  Future<void> _leave(BuildContext context, ChatChannel channel) async {
    final error = await chat.updateChannelFollowing(siteUrl, channel, false);
    if (!context.mounted) return;
    if (error != null) {
      _notice(context, error);
      return;
    }
    PluginUiScope.require(context, chatShellService).openBrowseChannels();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ChatChannel?>(
      valueListenable: chat.channelRef(siteUrl, channelId),
      builder: (context, channel, _) {
        if (channel == null) {
          return Center(
            child: Text(context.l10n.thisChannelIsNoLongerAvailable),
          );
        }
        final canEdit = chat.canEditChannelMetadata(siteUrl, channelId);
        final canChangeStatus = chat.canChangeChannelStatus(siteUrl, channelId);
        final config = chat.siteConfigFor(siteUrl);

        return ListenableBuilder(
          listenable: chat,
          builder: (context, _) {
            final notificationBusy = chat.channelNotificationWriteInFlight(
              siteUrl,
              channelId,
            );
            final settingsBusy = chat.channelSettingsWriteInFlight(
              siteUrl,
              channelId,
            );
            final followingBusy = chat.channelFollowWriteInFlight(
              siteUrl,
              channelId,
            );
            final membership = channel.membership;

            return ContentReadingLane(
              basePadding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
              builder: (context, lane) => ListView(
                key: const ValueKey('chat-channel-settings'),
                padding: lane.padding,
                children: [
                  Align(
                    alignment: lane.alignment,
                    child: ConstrainedBox(
                      key: const ValueKey('chat-channel-settings-lane-content'),
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _ChannelSummary(
                            channel: channel,
                            onOpenChannel: channel.isCategoryChannel
                                ? () => PluginUiScope.require(
                                    context,
                                    chatShellService,
                                  ).openChannel(channel.id)
                                : null,
                            onEdit: canEdit
                                ? () => unawaited(
                                    showChatChannelDetailsEditor(
                                      context: context,
                                      chat: chat,
                                      siteUrl: siteUrl,
                                      channel: channel,
                                    ),
                                  )
                                : null,
                          ),
                          if (channel.status == ChatChannelStatus.open &&
                              membership.following)
                            _InfoSection(
                              title: context.l10n.yourNotifications,
                              children: [
                                _InfoRow(
                                  label: context.l10n.muteChannel,
                                  description: context
                                      .l10n
                                      .hideUnreadIndicatorsAndStopChannelNotifications,
                                  action: DSwitch(
                                    key: const ValueKey(
                                      'chat-channel-muted-setting',
                                    ),
                                    semanticLabel: context.l10n.muteChannel,
                                    value: membership.muted,
                                    onChanged: notificationBusy
                                        ? null
                                        : (muted) => unawaited(
                                            _changeNotifications(
                                              context,
                                              muted: muted,
                                            ),
                                          ),
                                  ),
                                ),
                                if (membership.supportsTimedMute)
                                  _InfoRow(
                                    label: context.l10n.timedMute,
                                    description:
                                        switch (membership.mutedUntil) {
                                          final until? => context.l10n.until(
                                            MaterialLocalizations.of(
                                              context,
                                            ).formatMediumDate(until.toLocal()),
                                            MaterialLocalizations.of(
                                              context,
                                            ).formatTimeOfDay(
                                              TimeOfDay.fromDateTime(
                                                until.toLocal(),
                                              ),
                                            ),
                                          ),
                                          null => null,
                                        },
                                    action: chatTimedMuteMenu(
                                      busy: notificationBusy,
                                      onSelect: (duration) => unawaited(
                                        _changeNotifications(
                                          context,
                                          muted: true,
                                          mutedUntil: DateTime.now().add(
                                            duration.duration,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (!membership.muted)
                                  _InfoRow(
                                    label: context.l10n.pushNotifications,
                                    description: context
                                        .l10n
                                        .chooseWhichActivityShouldReachThisDevice,
                                    action: SizedBox(
                                      width: 170,
                                      child:
                                          DSelect<
                                            ChatChannelNotificationLevel
                                          >.controlled(
                                            size: DControlSize.preference,
                                            isExpanded: true,
                                            key: const ValueKey(
                                              'chat-channel-notification-setting',
                                            ),
                                            value: membership.notificationLevel,
                                            onChanged: notificationBusy
                                                ? null
                                                : (level) {
                                                    if (level != null) {
                                                      unawaited(
                                                        _changeNotifications(
                                                          context,
                                                          notificationLevel:
                                                              level,
                                                        ),
                                                      );
                                                    }
                                                  },
                                            entries: [
                                              DSelectOption(
                                                value:
                                                    ChatChannelNotificationLevel
                                                        .never,
                                                label: context.l10n.never,
                                                child: Text(context.l10n.never),
                                              ),
                                              DSelectOption(
                                                value:
                                                    ChatChannelNotificationLevel
                                                        .mention,
                                                label:
                                                    context.l10n.mentionsOnly,
                                                child: Text(
                                                  context.l10n.mentionsOnly,
                                                ),
                                              ),
                                              DSelectOption(
                                                value:
                                                    ChatChannelNotificationLevel
                                                        .always,
                                                label: context.l10n.allActivity,
                                                child: Text(
                                                  context.l10n.allActivity,
                                                ),
                                              ),
                                            ],
                                            initialValue:
                                                membership.notificationLevel,
                                            enabled: !notificationBusy,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          if (channel.status == ChatChannelStatus.open &&
                              canEdit)
                            _InfoSection(
                              title: context.l10n.conversation,
                              children: [
                                _InfoRow(
                                  label: context.l10n.threadedReplies,
                                  description: context
                                      .l10n
                                      .repliesOpenAsSeparateConversationsAlongsideTheMainChannel,
                                  action: DSwitch(
                                    key: const ValueKey(
                                      'chat-channel-threading-switch',
                                    ),
                                    semanticLabel: context.l10n.enableThreads,
                                    value: channel.threadingEnabled,
                                    onChanged: settingsBusy
                                        ? null
                                        : (enabled) => unawaited(
                                            _toggleThreading(context, enabled),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          _InfoSection(
                            title: context.l10n.channelInformation,
                            children: [
                              if (channel.isCategoryChannel)
                                _InfoRow(
                                  label: context.l10n.category,
                                  description: context
                                      .l10n
                                      .controlsVisibilityAndMembershipRules,
                                  action: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (channel.categoryColor
                                          case final color?) ...[
                                        Container(
                                          width: 12,
                                          height: 12,
                                          decoration: BoxDecoration(
                                            color: color,
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      if (channel.readRestricted) ...[
                                        const DIcon(DIcons.lock, size: 14),
                                        const SizedBox(width: 4),
                                      ],
                                      Text(
                                        channel.categoryName ??
                                            channel.slug ??
                                            context.l10n.category,
                                      ),
                                    ],
                                  ),
                                ),
                              _InfoRow(
                                label: context.l10n.messageHistory,
                                description: context
                                    .l10n
                                    .messagesAreRemovedAfterTheRetentionPeriod,
                                action: Text(
                                  _retentionLabel(
                                    channel.isDirectMessage
                                        ? config
                                              .chatSettings
                                              .directMessageRetentionDays
                                        : config
                                              .chatSettings
                                              .channelRetentionDays,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (canChangeStatus)
                            _InfoSection(
                              title: context.l10n.channelManagement,
                              children: [
                                _InfoRow(
                                  label:
                                      channel.status == ChatChannelStatus.closed
                                      ? context.l10n.channelIsClosed
                                      : context.l10n.channelIsOpen,
                                  description:
                                      channel.status == ChatChannelStatus.closed
                                      ? context
                                            .l10n
                                            .openingLetsMembersPostInThisChannelAgain
                                      : context
                                            .l10n
                                            .closingPreventsNonStaffMembersFromPosting,
                                  action: DButton(
                                    key: const ValueKey(
                                      'chat-channel-toggle-status',
                                    ),
                                    label: Text(
                                      channel.status == ChatChannelStatus.closed
                                          ? context.l10n.openChannel
                                          : context.l10n.closeChannel,
                                    ),
                                    onPressed: () => unawaited(
                                      showChatChannelStatusDialog(
                                        context: context,
                                        chat: chat,
                                        siteUrl: siteUrl,
                                        channel: channel,
                                      ),
                                    ),
                                    variant: DButtonVariant.outline,
                                    size: DButtonSize.small,
                                  ),
                                ),
                              ],
                            ),
                          if (membership.following && channel.isCategoryChannel)
                            _InfoSection(
                              title: context.l10n.leaveThisChannel,
                              children: [
                                _InfoRow(
                                  value: Text(
                                    context.l10n
                                        .removeFromYourSidebarAndStopFollowingItsConversations(
                                          channel.title,
                                        ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                  action: DButton(
                                    key: const ValueKey('chat-channel-leave'),
                                    label: Text(context.l10n.leaveChannel),
                                    onPressed: () =>
                                        unawaited(_leave(context, channel)),
                                    icon: const DIcon(DIcons.rightFromBracket),
                                    variant: DButtonVariant.outline,
                                    size: DButtonSize.small,
                                    loading: followingBusy,
                                    loadingLabel: Text(context.l10n.leaving),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static String _retentionLabel(int days) =>
      days > 0 ? countLabel(days, CountNoun.day) : appL10n.forever;
}

class _ChannelSummary extends StatelessWidget {
  const _ChannelSummary({
    required this.channel,
    this.onOpenChannel,
    this.onEdit,
  });

  final ChatChannel channel;
  final VoidCallback? onOpenChannel;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final identity = Row(
      key: const ValueKey('chat-channel-summary-identity'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: DIcon(
              DIcons.comment,
              size: 18,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DText(
                channel.title,
                variant: DTextVariant.h4,
                headingLevel: 1,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              if (channel.isCategoryChannel) ...[
                const SizedBox(height: 2),
                DText(
                  channel.description ??
                      context.l10n.tellPeopleWhatThisChannelIsAbout,
                  variant: DTextVariant.muted,
                ),
                const SizedBox(height: 4),
                DItem(
                  size: DItemSize.sm,
                  key: const ValueKey('chat-channel-settings-channel-link'),
                  onPressed: onOpenChannel,
                  children: [
                    DItemContent(
                      children: [
                        Text(
                          '/chat/c/${channel.slug ?? '-'}/${channel.id}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );

    Widget editButton() => DButton(
      key: const ValueKey('chat-channel-edit-details'),
      label: Text(context.l10n.editDetails),
      onPressed: onEdit,
      icon: const DIcon(DIcons.pencil),
      variant: DButtonVariant.outline,
      size: DButtonSize.small,
    );

    return Padding(
      key: const ValueKey('chat-channel-summary'),
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 22),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (onEdit == null) return identity;
          final width = ContentReadingLane.breakpointWidthOf(
            context,
            constraints.maxWidth,
          );
          if (width < 480) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                identity,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerLeft, child: editButton()),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: identity),
              const SizedBox(width: 16),
              editButton(),
            ],
          );
        },
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  const _InfoSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 24),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) DSeparator(space: 1, color: theme.dividerColor),
            children[index],
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({this.label, this.description, this.value, this.action})
    : assert(label != null || value != null);

  final String? label;
  final String? description;
  final Widget? value;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child:
                  value ??
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (description case final description?) ...[
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
            ),
            if (action case final action?) ...[
              const SizedBox(width: 16),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

class _ChannelMembers extends StatefulWidget {
  const _ChannelMembers({
    required this.siteUrl,
    required this.channelId,
    required this.membershipsCount,
    required this.chat,
  });

  final String siteUrl;
  final int channelId;
  final int membershipsCount;
  final ChatController chat;

  @override
  State<_ChannelMembers> createState() => _ChannelMembersState();
}

class _ChannelMembersState extends State<_ChannelMembers> {
  late final ChatChannelMembersSession _session;
  ChatShellService? _shell;
  VoidCallback? _unregisterRefresher;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = PluginUiScope.require(context, chatShellService);
    if (!identical(_shell, shell)) {
      _shell = shell;
      _registerRefresher();
    }
  }

  void _registerRefresher() {
    final shell = _shell;
    if (shell == null) return;
    _unregisterRefresher?.call();
    _unregisterRefresher = shell.registerRouteRefresher(
      widget.siteUrl,
      ChatRoute.info(
        channelId: widget.channelId,
        tab: ChatChannelInfoTab.members,
      ).routeId,
      _session.refresh,
    );
  }

  @override
  void initState() {
    super.initState();
    _session = ChatChannelMembersSession(
      chat: widget.chat,
      siteUrl: widget.siteUrl,
      channelId: widget.channelId,
      membershipsCount: widget.membershipsCount,
    )..addListener(_membersChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_session.refresh());
    });
  }

  @override
  void didUpdateWidget(covariant _ChannelMembers oldWidget) {
    super.didUpdateWidget(oldWidget);
    _session.bind(
      chat: widget.chat,
      siteUrl: widget.siteUrl,
      channelId: widget.channelId,
      membershipsCount: widget.membershipsCount,
    );
    if (!identical(oldWidget.chat, widget.chat) ||
        oldWidget.siteUrl != widget.siteUrl ||
        oldWidget.channelId != widget.channelId) {
      _registerRefresher();
    }
  }

  @override
  void dispose() {
    _unregisterRefresher?.call();
    _session.dispose();
    super.dispose();
  }

  void _membersChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ContentReadingLane(
      basePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      builder: (context, lane) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: lane.padding.left,
              top: lane.padding.top,
              right: lane.padding.right,
            ),
            child: Align(
              alignment: lane.alignment,
              child: ConstrainedBox(
                key: const ValueKey('chat-channel-member-filter-lane-content'),
                constraints: const BoxConstraints(maxWidth: 760),
                child: DInputGroup(
                  variant: DInputGroupVariant.quiet,
                  size: DControlSize.filter,
                  children: [
                    DInput(
                      key: const ValueKey('chat-channel-member-filter'),
                      autofocus: true,
                      onChanged: _session.filterChanged,
                      textInputAction: TextInputAction.search,
                      hintText: context.l10n.filterMembers,
                    ),
                    const DInputGroupAddon(
                      child: DIcon(DIcons.magnifyingGlass),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(child: _memberList(lane)),
        ],
      ),
    );
  }

  Widget _memberList(ContentReadingLaneGeometry lane) {
    if (!_session.loaded && _session.loading) {
      return const SizedBox.shrink();
    }
    if (_session.error case final error?
        when _session.members.isEmpty && _session.nextOffset == 0) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            DButton(
              label: Text(appL10n.retry),
              onPressed: () => unawaited(_session.retry()),
            ),
          ],
        ),
      );
    }
    final hasFooter =
        _session.loading || _session.canLoadMore || _session.error != null;
    if (_session.members.isEmpty && !hasFooter) {
      return Center(
        child: Text(
          _session.filter.isEmpty ? appL10n.noMembers : appL10n.noMembersFound,
        ),
      );
    }
    final content = ListView.builder(
      key: const ValueKey('chat-channel-member-list'),
      padding: EdgeInsets.only(
        left: lane.padding.left,
        right: lane.padding.right,
      ),
      itemCount: _session.members.length + (hasFooter ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _session.members.length) {
          final error = _session.error;
          if (error == null && !_session.loading) {
            return ScrollPageTrigger(
              enabled: _session.canPrefetch,
              onLoad: () => unawaited(_session.loadMore(prefetch: true)),
              child: const SizedBox.shrink(),
            );
          }
          return Align(
            alignment: lane.alignment,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _session.loading
                    ? const SizedBox.shrink()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(error!, textAlign: TextAlign.center),
                          const SizedBox(height: 8),
                          DButton(
                            label: Text(appL10n.retry),
                            onPressed: () => unawaited(_session.retry()),
                          ),
                        ],
                      ),
              ),
            ),
          );
        }
        final member = _session.members[index];
        return ChatNamePolicyBuilder(
          siteUrl: widget.siteUrl,
          builder: (context, policy) => Align(
            alignment: lane.alignment,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: UserCardTarget(
                username: member.username,
                siteUrl: widget.siteUrl,
                child: DItem(
                  key: ValueKey('chat-channel-member-${member.id}'),
                  padding: EdgeInsets.zero,
                  children: [
                    DItemMedia(
                      child: ChatUserAvatar(
                        siteUrl: widget.siteUrl,
                        userId: member.id,
                        url: member.avatarUrl,
                        size: 36,
                        fallback: const DIcon(DIcons.user),
                      ),
                    ),
                    DItemContent(
                      children: [
                        DItemTitle(
                          child: Text(
                            policy.person(
                              username: member.username,
                              name: member.name,
                            ),
                          ),
                        ),
                        if (policy.personSecondary(
                              username: member.username,
                              name: member.name,
                            )
                            case final detail?)
                          DItemDescription(child: Text(detail)),
                      ],
                    ),
                    DItemActions(
                      children: [
                        UserStatusMessage(
                          siteUrl: widget.siteUrl,
                          userId: member.id,
                          status: member.status,
                          showDescription: true,
                          size: 16,
                          style: Theme.of(context).textTheme.bodySmall,
                          descriptionMaxWidth: 120,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    return DScrollChromePagination(
      hasMore: _session.canLoadMore,
      loading: _session.loading,
      child: content,
    );
  }
}
