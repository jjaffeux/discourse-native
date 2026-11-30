part of '../group_page.dart';

class _ActivitySection extends StatelessWidget {
  const _ActivitySection({
    required this.route,
    required this.group,
    required this.page,
    required this.topicFeed,
    required this.mentionsEnabled,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.onSelect,
    required this.onOpenPost,
    required this.onLoadMore,
  });

  final GroupRoute route;
  final Group group;
  final GroupActivityPage? page;
  final Widget? topicFeed;
  final bool mentionsEnabled;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final ValueChanged<GroupRoute> onSelect;
  final ValueChanged<GroupActivityPost>? onOpenPost;
  final VoidCallback? onLoadMore;

  String get selected =>
      route.subsection ??
      (group.canSeeMembers ? GroupRoute.posts : GroupRoute.mentions);

  @override
  Widget build(BuildContext context) {
    final options = <_Subtab>[
      if (group.canSeeMembers) _Subtab(GroupRoute.posts, context.l10n.posts),
      if (group.canSeeMembers) _Subtab(GroupRoute.topics, context.l10n.topics),
      if (mentionsEnabled) _Subtab(GroupRoute.mentions, context.l10n.mentions),
    ];
    if (options.isEmpty) {
      return _activityContent(selected);
    }
    final selectedSubsection = options.any((option) => option.value == selected)
        ? selected
        : options.first.value;

    void select(String subsection) => onSelect(
      GroupRoute.detail(
        group.name,
        section: GroupRoute.activity,
        subsection: subsection,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final content = _activityContent(selectedSubsection);
        if (ContentReadingLane.breakpointWidthOf(
              context,
              constraints.maxWidth,
            ) >=
            _groupDesktopBreakpoint) {
          return ContentReadingLaneWithSidebar(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sidebarWidth: 191,
            sidebar: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 190,
                  child: _SubsectionSidebar(
                    key: const ValueKey('group-activity-sidebar'),
                    title: context.l10n.groupActivity,
                    selected: selectedSubsection,
                    options: options,
                    iconFor: _activityIcon,
                    onSelect: select,
                  ),
                ),
                DSeparator(
                  orientation: Axis.vertical,
                  space: 1,
                  color: Theme.of(context).shell.divider,
                ),
              ],
            ),
            child: content,
          );
        }
        return Column(
          children: [
            _MobileSubsectionPicker(
              key: const ValueKey('group-activity-picker'),
              title: context.l10n.groupActivity,
              selected: selectedSubsection,
              options: options,
              iconFor: _activityIcon,
              sheetOptionKeyPrefix: 'group-activity-sheet',
              currentSectionKey: 'group-activity-current-section',
              onSelect: select,
            ),
            Expanded(child: content),
          ],
        );
      },
    );
  }

  Widget _activityContent(String subsection) {
    if (subsection == GroupRoute.topics) {
      return topicFeed ??
          _GroupState(
            icon: DIcons.list,
            title: appL10n.topicsAreNotAvailableYet,
          );
    }
    return _ActivityRows(
      page: page,
      kind: subsection == GroupRoute.mentions ? 'mentions' : 'posts',
      loading: loading,
      loadingMore: loadingMore,
      hasMore: hasMore,
      error: error,
      onOpenPost: onOpenPost,
      onLoadMore: onLoadMore,
    );
  }
}

DIconData _activityIcon(String subsection) => switch (subsection) {
  GroupRoute.posts => DIcons.comment,
  GroupRoute.topics => DIcons.list,
  GroupRoute.mentions => DIcons.at,
  _ => DIcons.comment,
};

class _ActivityRows extends StatelessWidget {
  const _ActivityRows({
    required this.page,
    required this.kind,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.onOpenPost,
    required this.onLoadMore,
  });

  final GroupActivityPage? page;
  final String kind;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final ValueChanged<GroupActivityPost>? onOpenPost;
  final VoidCallback? onLoadMore;

  @override
  Widget build(BuildContext context) {
    if (page == null) {
      if (error != null) {
        return _GroupState(icon: DIcons.triangleExclamation, title: error!);
      }
      return _GroupSectionLoadingSkeleton(
        semanticsLabel: context.l10n.loadingDembed(
          kind == 'mentions' ? context.l10n.mentions : context.l10n.posts,
        ),
      );
    }
    if (page!.posts.isEmpty &&
        !loading &&
        !loadingMore &&
        !hasMore &&
        error == null) {
      return _GroupState(
        icon: DIcons.comment,
        title: context.l10n.noYet((kind).toString()),
      );
    }
    final content = ContentReadingLane(
      basePadding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      builder: (context, lane) => ListView.separated(
        key: PageStorageKey('group-activity-$kind-scroll'),
        padding: lane.padding,
        itemCount:
            page!.posts.length +
            (hasMore || loadingMore || error != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == page!.posts.length) {
            return _GroupPageFooter(
              loading: loading || loadingMore,
              error: error,
              hasMore: hasMore,
              onLoadMore: onLoadMore,
            );
          }
          final post = page!.posts[index];
          return Center(
            child: SizedBox(
              width: double.infinity,
              child: DCard(
                spacing: 0,
                child: DItem(
                  size: DItemSize.sm,
                  onPressed: () => onOpenPost?.call(post),
                  children: [
                    DItemContent(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              post.topicTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              post.plainExcerpt,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 9),
                            Row(
                              children: [
                                if (post.username case final username?)
                                  Expanded(
                                    child: Text(
                                      '@$username',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  )
                                else
                                  const Spacer(),
                                Text(
                                  '#${post.postNumber}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(width: 5),
                                const DIcon(DIcons.chevronRight, size: 13),
                              ],
                            ),
                          ],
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
    );
    return DScrollChromePagination(
      hasMore: hasMore,
      loading: loading || loadingMore,
      child: content,
    );
  }
}

class _RequestsSection extends StatelessWidget {
  const _RequestsSection({
    required this.siteUrl,
    required this.page,
    required this.loading,
    required this.loadingMore,
    required this.mutating,
    required this.error,
    required this.onAction,
    required this.onLoadMore,
    required this.hasMore,
  });

  final String siteUrl;
  final GroupRequestersPage? page;
  final bool loading;
  final bool loadingMore;
  final bool mutating;
  final String? error;
  final Future<void> Function(GroupRequester, GroupRequestAction)? onAction;
  final VoidCallback? onLoadMore;
  final bool hasMore;

  @override
  Widget build(BuildContext context) {
    if (page == null) {
      if (error != null) {
        return _GroupState(icon: DIcons.triangleExclamation, title: error!);
      }
      return _GroupSectionLoadingSkeleton(
        semanticsLabel: context.l10n.loadingDembed(context.l10n.requests),
      );
    }
    if (page!.requesters.isEmpty &&
        !loading &&
        !loadingMore &&
        !hasMore &&
        error == null) {
      return _GroupState(
        icon: DIcons.userPlus,
        title: context.l10n.thereAreNoPendingMembershipRequests,
      );
    }
    return ContentReadingLane(
      basePadding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      builder: (context, lane) => ListView.separated(
        key: const PageStorageKey('group-requests-scroll'),
        padding: lane.padding,
        itemCount:
            page!.requesters.length +
            (hasMore || loadingMore || error != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == page!.requesters.length) {
            return _GroupPageFooter(
              loading: loading || loadingMore,
              error: error,
              hasMore: hasMore,
              onLoadMore: onLoadMore,
            );
          }
          final requester = page!.requesters[index];
          return Center(
            child: SizedBox(
              width: double.infinity,
              child: DCard(
                spacing: 0,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NamePolicyBuilder(
                        siteUrl: siteUrl,
                        builder: (context, policy) {
                          final secondary = policy.personSecondaryLine(
                            username: requester.username,
                            name: requester.name,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                policy.person(
                                  username: requester.username,
                                  name: requester.name,
                                ),
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              if (secondary != null) Text(secondary),
                            ],
                          );
                        },
                      ),
                      if (requester.reason case final reason?
                          when reason.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(reason),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: DSpacing.controlGap,
                        children: [
                          DButton(
                            key: ValueKey('accept-${requester.username}'),
                            label: Text(context.l10n.accept),
                            variant: DButtonVariant.primary,
                            size: DButtonSize.small,
                            onPressed: mutating || onAction == null
                                ? null
                                : () => unawaited(
                                    onAction!(
                                      requester,
                                      GroupRequestAction.accept,
                                    ),
                                  ),
                          ),
                          DButton(
                            key: ValueKey('deny-${requester.username}'),
                            label: Text(context.l10n.deny),
                            variant: DButtonVariant.destructive,
                            size: DButtonSize.small,
                            onPressed: mutating || onAction == null
                                ? null
                                : () => unawaited(
                                    onAction!(
                                      requester,
                                      GroupRequestAction.deny,
                                    ),
                                  ),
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
      ),
    );
  }
}

class _MessagesSection extends StatelessWidget {
  const _MessagesSection({
    required this.route,
    required this.group,
    required this.content,
    required this.onSelect,
  });

  final GroupRoute route;
  final Group group;
  final Widget? content;
  final ValueChanged<GroupRoute> onSelect;

  @override
  Widget build(BuildContext context) {
    final options = [
      _Subtab(GroupRoute.inbox, context.l10n.inbox),
      _Subtab(GroupRoute.archive, context.l10n.archive),
    ];
    final selected = options.any((option) => option.value == route.subsection)
        ? route.subsection!
        : GroupRoute.inbox;

    void select(String subsection) => onSelect(
      GroupRoute.detail(
        group.name,
        section: GroupRoute.messages,
        subsection: subsection,
      ),
    );

    final messageContent =
        content ??
        _GroupState(
          icon: DIcons.envelope,
          title: context.l10n.messagesAreNotAvailableYet,
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (ContentReadingLane.breakpointWidthOf(
              context,
              constraints.maxWidth,
            ) >=
            _groupDesktopBreakpoint) {
          return ContentReadingLaneWithSidebar(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sidebarWidth: 191,
            sidebar: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 190,
                  child: _SubsectionSidebar(
                    key: const ValueKey('group-messages-sidebar'),
                    title: context.l10n.groupMessages,
                    selected: selected,
                    options: options,
                    iconFor: _messageIcon,
                    onSelect: select,
                  ),
                ),
                DSeparator(
                  orientation: Axis.vertical,
                  space: 1,
                  color: Theme.of(context).shell.divider,
                ),
              ],
            ),
            child: messageContent,
          );
        }
        return Column(
          children: [
            _MobileSubsectionPicker(
              key: const ValueKey('group-messages-picker'),
              title: context.l10n.groupMessages,
              selected: selected,
              options: options,
              iconFor: _messageIcon,
              sheetOptionKeyPrefix: 'group-messages-sheet',
              currentSectionKey: 'group-messages-current-section',
              onSelect: select,
            ),
            Expanded(child: messageContent),
          ],
        );
      },
    );
  }
}

DIconData _messageIcon(String subsection) => switch (subsection) {
  GroupRoute.inbox => DIcons.inbox,
  GroupRoute.archive => DIcons.folder,
  _ => DIcons.envelope,
};

class _PermissionsSection extends StatelessWidget {
  const _PermissionsSection({
    required this.siteUrl,
    required this.permissions,
    required this.loading,
    required this.error,
  });

  final String siteUrl;
  final List<GroupPermission> permissions;
  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    if (permissions.isEmpty && loading) {
      return _GroupSectionLoadingSkeleton(
        semanticsLabel: context.l10n.loadingDembed(context.l10n.permissions),
      );
    }
    if (permissions.isEmpty && error != null) {
      return _GroupState(icon: DIcons.triangleExclamation, title: error!);
    }
    if (permissions.isEmpty) {
      return _GroupState(
        icon: DIcons.certificate,
        title: context.l10n.thereAreNoCategoriesAssociatedWithThisGroup,
      );
    }
    return ContentReadingLane(
      basePadding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      builder: (context, lane) => ListView.separated(
        key: const PageStorageKey('group-permissions-scroll'),
        padding: lane.padding,
        itemCount: permissions.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final permission = permissions[index];
          final label = switch (permission.type) {
            GroupPermissionType.full => context.l10n.createReplyAndSee,
            GroupPermissionType.createPost => context.l10n.replyAndSee,
            GroupPermissionType.readOnly => context.l10n.seeGroupactivityview,
            GroupPermissionType.unknown => context.l10n.customAccess,
          };
          return Center(
            child: SizedBox(
              width: double.infinity,
              child: DItem(
                variant: DItemVariant.muted,
                children: [
                  DItemMedia(
                    child: CategoryIcon(
                      category: permission.category,
                      siteUrl: siteUrl,
                      size: 17,
                      squareSize: 12,
                    ),
                  ),
                  DItemContent(
                    children: [
                      DItemTitle(child: Text(permission.category.name)),
                      DItemDescription(child: Text(label)),
                    ],
                  ),
                  const DItemActions(children: [DIcon(DIcons.lock, size: 15)]),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
