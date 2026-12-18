part of '../group_page.dart';

class _MembersSection extends StatefulWidget {
  const _MembersSection({
    required this.siteUrl,
    required this.page,
    required this.group,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.onOpenMember,
    required this.onLoadMore,
    required this.filter,
    required this.order,
    required this.ascending,
    required this.currentUserStaff,
    required this.mutating,
    required this.canInviteToForum,
    required this.onFilterChanged,
    required this.onSortChanged,
    required this.onSearchUsers,
    required this.onAddMembers,
    required this.onCreateInvite,
    required this.onMemberAction,
  });

  final String siteUrl;
  final GroupMembersPage? page;
  final Group group;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final void Function(BuildContext context, GroupMember member) onOpenMember;
  final VoidCallback? onLoadMore;
  final String filter;
  final String order;
  final bool ascending;
  final bool currentUserStaff;
  final bool mutating;
  final bool canInviteToForum;
  final ValueChanged<String>? onFilterChanged;
  final GroupMemberSortChanged? onSortChanged;
  final Future<List<FoundUser>> Function(String query)? onSearchUsers;
  final GroupAddMembers? onAddMembers;
  final GroupCreateInvite? onCreateInvite;
  final GroupMemberActionCallback? onMemberAction;

  @override
  State<_MembersSection> createState() => _MembersSectionState();
}

class _MembersSectionState extends State<_MembersSection> {
  late final GroupMemberFilterController controller;
  bool _loadMorePending = false;
  bool _askedThisGesture = false;
  final _scrollGestures = UserScrollGestures();

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (_scrollGestures.starts(notification)) {
      _loadMorePending = false;
      _askedThisGesture = false;
    }
    if (notification.metrics.extentAfter >=
        paginationPrefetchDistance(notification.metrics)) {
      if (!widget.loadingMore) _loadMorePending = false;
      return false;
    }
    final onLoadMore = widget.onLoadMore;
    final paging = ScrollPagingGate(
      hasMore: widget.hasMore,
      busy: _loadMorePending || widget.loading || widget.loadingMore,
      lastPageFailed: widget.error != null && _askedThisGesture,
    );
    if (paging.admits && onLoadMore != null) {
      _loadMorePending = true;
      _askedThisGesture = true;
      onLoadMore();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    controller = GroupMemberFilterController(
      filter: widget.filter,
      onFilterChanged: widget.onFilterChanged,
    );
  }

  @override
  void didUpdateWidget(_MembersSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hasMore ||
        oldWidget.page?.members.length != widget.page?.members.length ||
        (oldWidget.loadingMore &&
            !widget.loadingMore &&
            widget.error == null) ||
        oldWidget.filter != widget.filter ||
        oldWidget.order != widget.order ||
        oldWidget.ascending != widget.ascending) {
      _loadMorePending = false;
    }
    controller.update(
      filter: widget.filter,
      onFilterChanged: widget.onFilterChanged,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _addMembers() async {
    if (widget.onAddMembers == null || widget.onSearchUsers == null) return;
    await showShellSheet<void>(
      context: context,
      title: appL10n.addMembers,
      dialogOnDesktop: true,
      desktopDialogConstraints: const BoxConstraints(
        maxWidth: 560,
        maxHeight: 640,
      ),
      builder: (_) => _AddGroupMembersSheet(
        siteUrl: widget.siteUrl,
        searchUsers: widget.onSearchUsers!,
        onAdd: widget.onAddMembers!,
      ),
    );
  }

  Future<void> _inviteMembers() => showShellSheet<void>(
    context: context,
    title: appL10n.inviteToGroup,
    dialogOnDesktop: true,
    builder: (_) => _InviteGroupSheet(
      siteUrl: widget.siteUrl,
      onCreate: widget.onCreateInvite!,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!widget.group.canSeeMembers) {
      return _GroupState(
        icon: DIcons.lock,
        title: context.l10n.thisGroupSMembersArePrivate,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MembersToolbar(
          controller: controller.searchController,
          canManage: widget.group.canManageMembers,
          canInvite: widget.canInviteToForum && widget.group.canManageMembers,
          mutating: widget.mutating,
          onSearch: controller.search,
          onAddMembers: widget.onAddMembers == null ? null : _addMembers,
          onInviteMembers: widget.onCreateInvite == null
              ? null
              : _inviteMembers,
        ),
        Expanded(child: _membersBody()),
      ],
    );
  }

  Widget _membersBody() {
    final page = widget.page;
    if (page == null) {
      if (widget.error != null) {
        return _GroupState(
          icon: DIcons.triangleExclamation,
          title: widget.error!,
        );
      }
      return _GroupSectionLoadingSkeleton(
        semanticsLabel: context.l10n.loadingDembed(
          context.l10n.membersChatchannelinfoview,
        ),
        showAvatar: true,
      );
    }
    if (page.members.isEmpty && !widget.loading) {
      return _GroupState(
        icon: widget.filter.isEmpty ? DIcons.users : DIcons.magnifyingGlass,
        title: widget.filter.isEmpty
            ? appL10n.thisGroupHasNoMembers
            : appL10n.noMembersMatch(widget.filter),
      );
    }
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final desktop =
            ContentReadingLane.breakpointWidthOf(
              context,
              constraints.maxWidth,
            ) >=
            760;
        final extra = widget.loadingMore ? 1 : 0;
        return ContentReadingLane(
          basePadding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          builder: (context, lane) => NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ListView.separated(
              key: const PageStorageKey('group-members-scroll'),
              padding: lane.padding,
              itemCount: page.members.length + extra + 1,
              separatorBuilder: (_, _) => desktop
                  ? DSeparator(space: 1, color: Theme.of(context).shell.divider)
                  : const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _MemberTableHeader(
                    order: widget.order,
                    ascending: widget.ascending,
                    desktop: desktop,
                    onSortChanged: widget.onSortChanged,
                  );
                }
                final memberIndex = index - 1;
                if (memberIndex == page.members.length) {
                  return const _MembersLoadingMoreRow();
                }
                final member = page.members[memberIndex];
                final actions = _MemberActions(
                  key: ValueKey((
                    widget.siteUrl,
                    widget.group.id,
                    widget.group.name,
                    member.id,
                    member.username,
                  )),
                  member: member,
                  group: widget.group,
                  currentUserStaff: widget.currentUserStaff,
                  mutating: widget.mutating,
                  onAction: widget.onMemberAction,
                );
                return desktop
                    ? _MemberTableRow(
                        siteUrl: widget.siteUrl,
                        member: member,
                        onTap: () => widget.onOpenMember(context, member),
                        actions: actions,
                      )
                    : _MemberCard(
                        siteUrl: widget.siteUrl,
                        member: member,
                        onTap: () => widget.onOpenMember(context, member),
                        actions: actions,
                      );
              },
            ),
          ),
        );
      },
    );
    return DScrollChromePagination(
      hasMore: widget.hasMore,
      loading: widget.loading || widget.loadingMore,
      child: content,
    );
  }
}

class _MembersLoadingMoreRow extends StatelessWidget {
  const _MembersLoadingMoreRow();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: context.l10n.loadingMoreMembers,
    child: const SizedBox.shrink(key: ValueKey('group-members-loading-more')),
  );
}

class _MembersToolbar extends StatelessWidget {
  const _MembersToolbar({
    required this.controller,
    required this.canManage,
    required this.canInvite,
    required this.mutating,
    required this.onSearch,
    required this.onAddMembers,
    required this.onInviteMembers,
  });

  final TextEditingController controller;
  final bool canManage;
  final bool canInvite;
  final bool mutating;
  final ValueChanged<String> onSearch;
  final VoidCallback? onAddMembers;
  final VoidCallback? onInviteMembers;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: WidgetOrderTraversalPolicy(),
    child: ContentReadingLaneBox(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final search = DInputGroup(
            variant: DInputGroupVariant.quiet,
            size: DControlSize.filter,
            children: [
              DInput(
                key: const ValueKey('group-member-search'),
                controller: controller,
                onChanged: onSearch,
                hintText: context.l10n.searchMembers,
              ),
              const DInputGroupAddon(child: DIcon(DIcons.magnifyingGlass)),
            ],
          );
          final actions = [
            if (canManage)
              DButton(
                key: const ValueKey('add-group-members'),
                icon: const DIcon(DIcons.userPlus),
                label: Text(context.l10n.addMembers),
                loading: mutating,
                onPressed: onAddMembers,
              ),
            if (canInvite)
              DButton(
                key: const ValueKey('invite-group-members'),
                icon: const DIcon(DIcons.paperPlane),
                label: Text(context.l10n.invite),
                onPressed: onInviteMembers,
              ),
          ];
          if (actions.isEmpty) return search;
          if (ContentReadingLane.breakpointWidthOf(
                context,
                constraints.maxWidth,
              ) <
              600) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                search,
                const SizedBox(height: 8),
                Wrap(
                  spacing: DSpacing.controlGap,
                  runSpacing: 8,
                  children: actions,
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: search),
              for (final action in actions) ...[
                const SizedBox(width: DSpacing.controlGap),
                action,
              ],
            ],
          );
        },
      ),
    ),
  );
}

class _MemberTableHeader extends StatelessWidget {
  const _MemberTableHeader({
    required this.order,
    required this.ascending,
    required this.desktop,
    required this.onSortChanged,
  });

  final String order;
  final bool ascending;
  final bool desktop;
  final GroupMemberSortChanged? onSortChanged;

  @override
  Widget build(BuildContext context) {
    final columns = [
      for (final (value, label) in [
        ('username_lower', context.l10n.member),
        ('added_at', context.l10n.added),
        ('last_posted_at', context.l10n.lastPost),
        ('last_seen_at', context.l10n.lastSeen),
      ])
        _MemberSortHeader(
          value: value,
          label: label,
          selected: order == value,
          ascending: ascending,
          onPressed: onSortChanged == null
              ? null
              : () => onSortChanged!(
                  value,
                  order == value ? !ascending : value == 'username_lower',
                ),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: desktop
          ? Row(
              children: [
                Expanded(flex: 5, child: columns[0]),
                Expanded(flex: 2, child: columns[1]),
                Expanded(flex: 2, child: columns[2]),
                Expanded(flex: 2, child: columns[3]),
                const SizedBox(width: 48),
              ],
            )
          : Wrap(spacing: 16, children: columns),
    );
  }
}

class _MemberSortHeader extends StatelessWidget {
  const _MemberSortHeader({
    required this.value,
    required this.label,
    required this.selected,
    required this.ascending,
    required this.onPressed,
  });

  final String value;
  final String label;
  final bool selected;
  final bool ascending;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    key: ValueKey('group-member-sort-$value'),
    header: true,
    button: true,
    enabled: onPressed != null,
    value: selected
        ? (ascending
              ? context.l10n.sortedAscendingGroupmembersview
              : context.l10n.sortedDescendingGroupmembersview)
        : null,
    child: DTooltip(
      message: context.l10n.sortBy(label),
      child: DItem(
        size: DItemSize.sm,
        onPressed: onPressed,
        children: [
          DItemContent(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 6),
                    RotatedBox(
                      quarterTurns: ascending ? 0 : 2,
                      child: const DIcon(DIcons.arrowUp, size: 12),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _MemberTableRow extends StatelessWidget {
  const _MemberTableRow({
    required this.siteUrl,
    required this.member,
    required this.onTap,
    required this.actions,
  });

  final String siteUrl;
  final GroupMember member;
  final VoidCallback onTap;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: DItem(
      size: DItemSize.sm,
      onPressed: onTap,
      children: [
        DItemContent(
          children: [
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _MemberIdentity(siteUrl: siteUrl, member: member),
                ),
                Expanded(flex: 2, child: _MemberDate(value: member.addedAt)),
                Expanded(
                  flex: 2,
                  child: _MemberRelativeDate(value: member.lastPostedAt),
                ),
                Expanded(
                  flex: 2,
                  child: _MemberRelativeDate(value: member.lastSeenAt),
                ),
                SizedBox(width: 48, child: actions),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    required this.siteUrl,
    required this.member,
    required this.onTap,
    required this.actions,
  });

  final String siteUrl;
  final GroupMember member;
  final VoidCallback onTap;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: double.infinity,
      child: DCard(
        spacing: 0,
        child: DItem(
          size: DItemSize.sm,
          onPressed: onTap,
          children: [
            DItemContent(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _MemberIdentity(
                        siteUrl: siteUrl,
                        member: member,
                        mobile: true,
                      ),
                    ),
                    actions,
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _MemberIdentity extends StatelessWidget {
  const _MemberIdentity({
    required this.siteUrl,
    required this.member,
    this.mobile = false,
  });

  final String siteUrl;
  final GroupMember member;
  final bool mobile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        DAvatar.frame(
          child: AvatarImage(
            url: member.avatarUrl,
            size: 42,
            fallback: DAvatarFallback(
              child: Text(
                member.username.characters.firstOrNull?.toUpperCase() ?? '?',
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: NamePolicyBuilder(
            siteUrl: siteUrl,
            builder: (context, policy) {
              final secondary = policy.personSecondary(
                username: member.username,
                name: member.name,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        policy.person(
                          username: member.username,
                          name: member.name,
                        ),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (member.owner)
                        _MemberBadge(label: context.l10n.owner)
                      else if (member.primary)
                        _MemberBadge(label: context.l10n.primary),
                    ],
                  ),
                  if (secondary != null)
                    Text(
                      secondary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (member.title case final title?)
                    Text(title, style: theme.textTheme.bodySmall),
                  if (mobile) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        _MobileMemberFact(
                          label: context.l10n.added,
                          value: member.addedAt,
                        ),
                        _MobileMemberFact(
                          label: context.l10n.posted,
                          value: member.lastPostedAt,
                          relative: true,
                        ),
                        _MobileMemberFact(
                          label: context.l10n.seen,
                          value: member.lastSeenAt,
                          relative: true,
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MemberBadge extends StatelessWidget {
  const _MemberBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) =>
      DBadge(variant: DBadgeVariant.secondary, child: Text(label));
}

class _MobileMemberFact extends StatelessWidget {
  const _MobileMemberFact({
    required this.label,
    required this.value,
    this.relative = false,
  });

  final String label;
  final DateTime? value;
  final bool relative;

  @override
  Widget build(BuildContext context) {
    Widget fact(String text) => Text(
      '$label: $text',
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    return switch (value) {
      null => fact('—'),
      final value when relative => RelativeTimeBuilder(
        when: value,
        builder: (context, age) => fact(age),
      ),
      final value => fact(_dateText(context, value)),
    };
  }
}

class _MemberDate extends StatelessWidget {
  const _MemberDate({required this.value});

  final DateTime? value;

  @override
  Widget build(BuildContext context) => Text(
    value == null ? '—' : _dateText(context, value!),
    style: Theme.of(context).textTheme.bodyMedium,
  );
}

class _MemberRelativeDate extends StatelessWidget {
  const _MemberRelativeDate({required this.value});

  final DateTime? value;

  @override
  Widget build(BuildContext context) {
    if (value == null) return const Text('—');
    return DTooltip(
      message: _dateTimeText(context, value!),
      child: RelativeTimeText(
        value!,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

String _dateText(BuildContext context, DateTime value) =>
    MaterialLocalizations.of(context).formatMediumDate(value.toLocal());

String _dateTimeText(BuildContext context, DateTime value) {
  final local = value.toLocal();
  return '${MaterialLocalizations.of(context).formatMediumDate(local)} '
      '${clockTimeLabel(context, local)}';
}

class _MemberActions extends StatelessWidget {
  const _MemberActions({
    super.key,
    required this.member,
    required this.group,
    required this.currentUserStaff,
    required this.mutating,
    required this.onAction,
  });

  final GroupMember member;
  final Group group;
  final bool currentUserStaff;
  final bool mutating;
  final GroupMemberActionCallback? onAction;

  List<GroupMemberAction> get actions => [
    if (group.canManageMembers) ...[
      if (group.canAdminGroup || (group.canEditGroup && !member.owner))
        member.owner
            ? GroupMemberAction.removeOwner
            : GroupMemberAction.makeOwner,
      if (currentUserStaff)
        member.primary
            ? GroupMemberAction.removePrimary
            : GroupMemberAction.makePrimary,
      GroupMemberAction.remove,
    ],
  ];

  Future<void> _run(BuildContext context, GroupMemberAction action) async {
    if (action == GroupMemberAction.remove) {
      final confirmed = await showDiscourseAlertDialog<bool>(
        context: context,
        title: Text(appL10n.removeGroupmembersview(member.username)),
        description: Text(
          appL10n.thisMemberWillLoseAccessGrantedBy(group.label),
        ),
        cancelLabel: Text(appL10n.cancel),
        actionLabel: Text(appL10n.removeMember),
        cancelResult: false,
        actionResult: true,
        actionVariant: DButtonVariant.destructive,
      );
      if (confirmed != true || !context.mounted) return;
    }
    final saved = await onAction?.call(member, action) ?? false;
    if (context.mounted && !saved) {
      DToast.show(
        context,
        appL10n.theMemberCouldNotBeUpdated,
        type: DToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final availableActions = actions;
    if (availableActions.isEmpty || onAction == null) {
      return const SizedBox.shrink();
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: DDropdownMenu(
        content: DDropdownMenuContent(
          semanticLabel: context.l10n.manageGroupmembersview(member.username),
          align: DPopoverAlign.end,
          width: 224,
          children: [
            for (final (index, action) in availableActions.indexed) ...[
              if (action == GroupMemberAction.remove && index > 0)
                const DDropdownMenuSeparator(),
              DDropdownMenuItem(
                leading: DIcon(switch (action) {
                  GroupMemberAction.makeOwner ||
                  GroupMemberAction.removeOwner => DIcons.certificate,
                  GroupMemberAction.makePrimary ||
                  GroupMemberAction.removePrimary => DIcons.star,
                  GroupMemberAction.remove => DIcons.trashCan,
                }),
                variant: action == GroupMemberAction.remove
                    ? DDropdownMenuItemVariant.destructive
                    : DDropdownMenuItemVariant.standard,
                onPressed: mutating
                    ? null
                    : () => unawaited(_run(context, action)),
                child: Text(switch (action) {
                  GroupMemberAction.makeOwner => context.l10n.makeOwner,
                  GroupMemberAction.removeOwner => context.l10n.removeAsOwner,
                  GroupMemberAction.makePrimary =>
                    context.l10n.makePrimaryGroup,
                  GroupMemberAction.removePrimary =>
                    context.l10n.removeAsPrimaryGroup,
                  GroupMemberAction.remove => context.l10n.removeFromGroup,
                }),
              ),
            ],
          ],
        ),
        child: DDropdownMenuTrigger(
          builder: (context, state) => DButton.iconOnly(
            key: ValueKey('manage-member-${member.username}'),
            size: DButtonSize.small,
            icon: const DIcon(DIcons.wrench),
            tooltip: context.l10n.manageGroupmembersview(member.username),
            focusNode: state.focusNode,
            hasPopup: true,
            expanded: state.open,
            onPressed: mutating ? null : state.toggle,
          ),
        ),
      ),
    );
  }
}

class _AddGroupMembersSheet extends StatefulWidget {
  const _AddGroupMembersSheet({
    required this.siteUrl,
    required this.searchUsers,
    required this.onAdd,
  });

  final String siteUrl;
  final Future<List<FoundUser>> Function(String query) searchUsers;
  final GroupAddMembers onAdd;

  @override
  State<_AddGroupMembersSheet> createState() => _AddGroupMembersSheetState();
}

class _AddGroupMembersSheetState extends State<_AddGroupMembersSheet> {
  late final GroupMemberAdditionController controller;
  bool _rejectedSelection = false;

  @override
  void initState() {
    super.initState();
    controller = GroupMemberAdditionController(
      searchUsers: widget.searchUsers,
      addMembers: widget.onAdd,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (await controller.save() && mounted) DDialogClose.close<void>(context);
  }

  List<_GroupMemberChoice> _selectedChoices() => [
    for (final username in controller.selectedUsernames)
      _GroupMemberChoice.user(
        controller.results
                .where((user) => user.username == username)
                .firstOrNull ??
            FoundUser(username: username, avatarUrl: ''),
      ),
    for (final email in controller.selectedEmails)
      _GroupMemberChoice.email(email),
  ];

  void _selectionChanged(List<_GroupMemberChoice> choices) {
    final usernames = choices
        .where((choice) => choice.username != null)
        .map((choice) => choice.username!)
        // The combobox can deliver its previous options before the rebuild
        // for a query edit. Keep existing chips, but admit new usernames only
        // from the controller's current search results.
        .where(
          (username) =>
              controller.selectedUsernames.contains(username) ||
              controller.results.any((user) => user.username == username),
        )
        .toSet();
    final emails = choices
        .where((choice) => choice.email != null)
        .map((choice) => choice.email!)
        .where(
          (email) =>
              controller.selectedEmails.contains(email) ||
              (controller.queryIsEmail && email == controller.normalizedEmail),
        )
        .toSet();
    _rejectedSelection = choices.length != usernames.length + emails.length;
    for (final username in {...controller.selectedUsernames, ...usernames}) {
      controller.toggleUsername(
        username,
        selected: usernames.contains(username),
      );
    }
    for (final email in {...controller.selectedEmails, ...emails}) {
      controller.toggleEmail(email, selected: emails.contains(email));
    }
  }

  void _queryChanged(String query, DComboboxChangeReason reason) {
    // A rejected old option must not clear the replacement query or cancel
    // its lookup when the combobox resets text after a selection attempt.
    final rejectedReset =
        _rejectedSelection &&
        query.isEmpty &&
        (reason == DComboboxChangeReason.keyboard ||
            reason == DComboboxChangeReason.itemPress);
    _rejectedSelection = false;
    if (!rejectedReset) controller.search(query);
  }

  @override
  Widget build(BuildContext context) => NamePolicyBuilder(
    siteUrl: widget.siteUrl,
    builder: (context, policy) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final email = controller.normalizedEmail;
        final choices = <_GroupMemberChoice>[
          if (controller.queryIsEmail) _GroupMemberChoice.email(email),
          for (final user in controller.results) _GroupMemberChoice.user(user),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DCombobox<_GroupMemberChoice>.multipleControlled(
              value: _selectedChoices(),
              query: controller.query,
              options: [
                for (final choice in choices)
                  DComboboxOption(
                    value: choice,
                    label: choice.labelFor(policy),
                    searchText: choice.searchText,
                    itemKey: ValueKey(
                      choice.email == null
                          ? 'add-user-${choice.username}'
                          : 'add-email-${choice.email}',
                    ),
                  ),
              ],
              equals: (left, right) => left.id == right.id,
              itemToStringLabel: (choice) => choice.labelFor(policy),
              filterLocally: false,
              closeOnSelect: false,
              enabled: !controller.saving,
              onQueryChanged: _queryChanged,
              onValuesChanged: (values, _) => _selectionChanged(values),
              anchor: DComboboxChips<_GroupMemberChoice>(
                input: DComboboxChipsInput<_GroupMemberChoice>(
                  key: const ValueKey('add-members-search'),
                  placeholder: context.l10n.usernameOrEmailAddress,
                  autofocus: true,
                ),
              ),
              content: DComboboxContent(
                semanticLabel: context.l10n.matchingUsersAndEmailAddress,
                children: [
                  DComboboxEmpty<_GroupMemberChoice>(
                    child: controller.searching
                        ? DSkeletonRegion(
                            semanticsLabel: context.l10n.searching,
                            color: skeletonFill(
                              context,
                              on: SkeletonSurface.floating,
                            ),
                            child: Column(
                              children: [
                                for (var index = 0; index < 3; index++)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      vertical: DSpacing.sm,
                                    ),
                                    child: Row(
                                      spacing: DSpacing.sm,
                                      children: [
                                        DSkeleton.circle(diameter: 28),
                                        Expanded(child: DSkeleton(height: 16)),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : Text(
                            controller.query.trim().length < 2
                                ? context.l10n.typeAtLeastTwoCharacters
                                : context.l10n.noMatchingUsers,
                          ),
                  ),
                  DComboboxList<_GroupMemberChoice>(
                    itemBuilder: (context, option) {
                      final choice = option.value;
                      if (choice.email case final email?) {
                        return Row(
                          children: [
                            const DIcon(DIcons.envelope, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(email),
                                  Text(
                                    context.l10n.addByEmailAddress,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }
                      final user = choice.user!;
                      return Row(
                        children: [
                          DAvatar.frame(
                            child: AvatarImage(
                              url: user.avatarUrl,
                              size: 28,
                              fallback: DAvatarFallback(
                                child: Text(
                                  user.username.characters.firstOrNull
                                          ?.toUpperCase() ??
                                      '?',
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  policy.person(
                                    username: user.username,
                                    name: user.name,
                                  ),
                                ),
                                if (policy.personSecondary(
                                      username: user.username,
                                      name: user.name,
                                    )
                                    case final secondary?)
                                  Text(
                                    secondary,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (controller.error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 14),
            DButton(
              key: const ValueKey('submit-add-members'),
              label: Text(
                controller.selectionCount == 1
                    ? context.l10n.addMember
                    : context.l10n.addMembers,
              ),
              variant: DButtonVariant.primary,
              loading: controller.saving,
              onPressed: controller.canSave ? _save : null,
            ),
          ],
        );
      },
    ),
  );
}

@immutable
class _GroupMemberChoice {
  const _GroupMemberChoice.user(this.user) : email = null;
  const _GroupMemberChoice.email(this.email) : user = null;

  final FoundUser? user;
  final String? email;

  String get id => email == null ? 'user:${user!.username}' : 'email:$email';
  String labelFor(NamePolicy policy) =>
      email ??
      switch (policy.person(username: user!.username, name: user!.name)) {
        final person when person == user!.username => '@$person',
        final person => person,
      };
  String get searchText => email ?? '${user!.name ?? ''} ${user!.username}';
  String? get username => user?.username;
}

class _InviteGroupSheet extends StatefulWidget {
  const _InviteGroupSheet({required this.siteUrl, required this.onCreate});

  final String siteUrl;
  final GroupCreateInvite onCreate;

  @override
  State<_InviteGroupSheet> createState() => _InviteGroupSheetState();
}

class _InviteGroupSheetState extends State<_InviteGroupSheet> {
  late final GroupInviteController controller;

  @override
  void initState() {
    super.initState();
    controller = GroupInviteController(
      siteUrl: widget.siteUrl,
      createInvite: widget.onCreate,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final normalizedEmail = controller.email.text.trim();
    final result = await controller.create();
    if (!mounted || result != GroupInviteSubmission.sent) return;
    DDialogClose.close<void>(context);
    DToast.show(
      context,
      appL10n.invitationSentTo(normalizedEmail),
      type: DToastType.success,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.enterAnEmailToSendAnInvitationOrLeaveItBlank,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        DInput(
          key: const ValueKey('group-invite-email'),
          controller: controller.email,
          keyboardType: TextInputType.emailAddress,
          labelText: context.l10n.emailOptional,
        ),
        if (controller.hasEmail) ...[
          const SizedBox(height: 10),
          DTextarea(
            key: const ValueKey('group-invite-message'),
            controller: controller.message,
            minLines: 2,
            maxLines: 5,
            labelText: context.l10n.messageOptional,
          ),
        ],
        if (controller.link case final link?) ...[
          const SizedBox(height: 12),
          SelectableText(link),
          const SizedBox(height: 8),
          DButton(
            key: const ValueKey('copy-group-invite'),
            icon: const DIcon(DIcons.copy),
            label: Text(context.l10n.copyInviteLink),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (context.mounted) {
                DToast.show(
                  context,
                  context.l10n.inviteLinkCopied,
                  type: DToastType.success,
                );
              }
            },
          ),
        ],
        if (controller.error case final error?) ...[
          const SizedBox(height: 8),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (controller.link == null) ...[
          const SizedBox(height: 14),
          DButton(
            key: const ValueKey('create-group-invite'),
            icon: const DIcon(DIcons.paperPlane),
            label: Text(
              controller.hasEmail
                  ? context.l10n.sendInvite
                  : context.l10n.createLink,
            ),
            variant: DButtonVariant.primary,
            loading: controller.saving,
            onPressed: _create,
          ),
        ],
      ],
    ),
  );
}
