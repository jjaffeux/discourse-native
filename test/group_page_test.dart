import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/app_settings_store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/found_user.dart';
import 'package:discourse_native/src/models/group.dart';
import 'package:discourse_native/src/models/group_route.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/plugin_registry.dart';
import 'package:discourse_native/src/plugin_api/site_plugin_api.dart';
import 'package:discourse_native/src/shell/app_settings_controller.dart';
import 'package:discourse_native/src/shell/avatar_image.dart';
import 'package:discourse_native/src/shell/content_reading_lane.dart';
import 'package:discourse_native/src/shell/group_page.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/name_policy_shell.dart';
import 'support/native_ui_evidence.dart';
import 'support/page_scrollbar.dart';
import 'support/scroll_gestures.dart';

const _group = Group(
  id: 9,
  name: 'support',
  fullName: 'Support Team',
  userCount: 2,
  bioCooked: '<p>Helpful people.</p>',
  publicAdmission: true,
  publicExit: true,
  allowMembershipRequests: true,
  canSeeMembers: true,
  canAdminGroup: true,
  hasMessages: true,
  messageCount: 3,
  messageable: true,
);

const _detail = GroupDetail(group: _group);

const _member = GroupMember(
  id: 3,
  username: 'sam',
  name: 'Sam Example',
  owner: true,
);

void _ignoreMember(BuildContext context, GroupMember member) {}

void main() {
  for (final (section, subsection, scrollKey) in [
    (GroupRoute.activity, GroupRoute.posts, 'group-activity-posts-scroll'),
    (GroupRoute.manage, GroupRoute.profile, 'group-manage-profile-scroll'),
  ]) {
    testWidgets('$section keeps its scrollbar at the page edge', (
      tester,
    ) async {
      final settings = AppSettingsController(
        store: AppSettingsStore(persistence: MemoryAppSettingsPersistence()),
      );
      addTearDown(settings.dispose);
      await _pump(
        tester,
        ContentSettingsScope(
          controller: settings,
          child: GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail(
              'support',
              section: section,
              subsection: subsection,
            ),
            registry: PluginRegistry.empty,
            data: GroupPageData(
              detail: _detail,

              activity: GroupActivityPage(
                posts: [
                  for (var id = 1; id <= 40; id++)
                    GroupActivityPost(
                      id: id,
                      topicId: id,
                      postNumber: 1,
                      topicTitle: 'Activity $id',
                      topicSlug: 'activity-$id',
                      excerpt: 'Group activity excerpt $id',
                    ),
                ],
              ),
            ),
            onOpenMember: _ignoreMember,
          ),
        ),
        size: const Size(1600, 550),
      );
      for (final alignment in [false, true]) {
        await settings.setLimitContentSize(alignment);
        await tester.pumpAndSettle();
        final left = alignment ? 387.5 : 16.0;
        expect(
          tester.getRect(find.byKey(ValueKey('group-$section-sidebar'))).left,
          left,
        );
        await expectPageEdgeScrolling(
          tester,
          viewport: find.byKey(PageStorageKey(scrollKey)),
          right: 1600,
        );
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
  }

  for (final (width, limitedWidth) in [
    (1400.0, 825.0),
    (700.0, 668.0),
    (390.0, 358.0),
  ]) {
    testWidgets(
      'group header, tabs, and member controls share the content lane at width $width',
      (tester) async {
        final settings = AppSettingsController(
          store: AppSettingsStore(persistence: MemoryAppSettingsPersistence()),
        );
        addTearDown(settings.dispose);
        var route = GroupRoute.detail('support');
        late StateSetter update;
        await _pump(
          tester,
          ContentSettingsScope(
            controller: settings,
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return GroupPage(
                  siteUrl: 'https://meta.discourse.org',
                  route: route,
                  registry: PluginRegistry.empty,
                  data: const GroupPageData(
                    detail: _detail,
                    members: GroupMembersPage(members: [_member], total: 1),
                    activity: GroupActivityPage(),
                    canInviteToForum: true,
                    isAdmin: true,
                  ),
                  onOpenMember: _ignoreMember,
                  onDeleteGroup: () async => true,
                );
              },
            ),
          ),
          size: Size(width, 900),
        );

        for (final alignment in [false, true]) {
          await settings.setLimitContentSize(alignment);
          update(() => route = GroupRoute.detail('support'));
          await tester.pump();
          final contentWidth = alignment ? limitedWidth : width - 32;
          final left = (width - contentWidth) / 2;
          final right = left + contentWidth;
          expect(tester.getTopLeft(find.text('Support Team')).dx, left);
          final primaryTabs = tester.getRect(
            find.byKey(const ValueKey('group-primary-tabs')),
          );
          expect(primaryTabs.left, left);
          expect(primaryTabs.width, contentWidth);
          final groupActions = tester.getRect(
            find.byKey(const ValueKey('group-actions')),
          );
          expect(groupActions.right, right);
          // Header actions answer exactly where they are painted, at the
          // kit's platform size, with no touch band around them.
          for (final (key, size) in [
            ('group-join', DControlSize.regular),
            ('group-actions', DControlSize.small),
          ]) {
            final control = find.byKey(ValueKey(key));
            final bounds = tester.getRect(control);
            expect(
              bounds,
              tester.getRect(
                find.descendant(
                  of: control,
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget is DecoratedBox &&
                        widget.decoration is DButtonDecoration,
                  ),
                ),
              ),
              reason: key,
            );
            expect(
              bounds.height,
              DControlStyle.height(size, context: tester.element(control)),
              reason: key,
            );
          }
          final deleteGroup = find.text('Delete group');
          for (final outside in [
            groupActions.centerLeft - const Offset(1, 0),
            groupActions.centerRight + const Offset(1, 0),
            groupActions.topCenter - const Offset(0, 1),
            groupActions.bottomCenter + const Offset(0, 1),
          ]) {
            await tester.tapAt(outside);
            await tester.pumpAndSettle();
            expect(
              deleteGroup,
              findsNothing,
              reason: 'Tap outside $groupActions at $outside',
            );
          }
          await tester.tapAt(groupActions.topLeft + const Offset(1, 1));
          await tester.pumpAndSettle();
          expect(deleteGroup, findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(deleteGroup, findsNothing);
          final searchPill = find.ancestor(
            of: find.byKey(const ValueKey('group-member-search')),
            matching: find.byType(DInputGroup),
          );
          final search = tester.getRect(searchPill);
          final invite = tester.getRect(
            find.byKey(const ValueKey('invite-group-members')),
          );
          expect(search.left, left);
          if (contentWidth >= 600) {
            expect(invite.right, right);
            expect(invite.center.dy, search.center.dy);
          } else {
            expect(search.width, contentWidth);
            expect(invite.right, lessThanOrEqualTo(right));
          }
          expect(
            tester
                .getSize(
                  find.byKey(const PageStorageKey('group-members-scroll')),
                )
                .width,
            width,
          );
          if (width >= 760) {
            final divider = tester.getRect(find.byType(DSeparator).first);
            expect(divider.left, left);
            expect(divider.width, contentWidth);
          }

          update(
            () => route = GroupRoute.detail(
              'support',
              section: GroupRoute.activity,
              subsection: GroupRoute.posts,
            ),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('group-secondary-tabs')),
            findsNothing,
          );
          if (width >= 720) {
            final activitySidebar = tester.getRect(
              find.byKey(const ValueKey('group-activity-sidebar')),
            );
            expect(activitySidebar.left, left);
            expect(activitySidebar.width, 190);
            expect(
              find.byKey(const ValueKey('group-activity-picker')),
              findsNothing,
            );
          } else {
            expect(
              find.byKey(const ValueKey('group-activity-sidebar')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('group-activity-picker')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        }
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        if (width <= 700) TargetPlatform.iOS,
      }),
    );
  }

  // Group::ALIAS_LEVELS, Group.visibility_levels and NotificationLevels are
  // three different numberings of the same small integers.
  Future<void> pumpManageSection(
    WidgetTester tester,
    String subsection,
    Group group,
  ) => _pump(
    tester,
    GroupPage(
      siteUrl: 'https://meta.discourse.org',
      route: GroupRoute.detail(
        'support',
        section: GroupRoute.manage,
        subsection: subsection,
      ),
      registry: PluginRegistry.empty,
      data: GroupPageData(detail: GroupDetail(group: group)),
      onOpenMember: _ignoreMember,
    ),
  );

  Group manageGroup({
    int visibility = 0,
    int membersVisibility = 0,
    int mentionable = 0,
    int messageable = 0,
    int defaultNotification = 0,
  }) => Group(
    id: 9,
    name: 'support',
    canSeeMembers: true,
    canAdminGroup: true,
    visibilityLevel: visibility,
    membersVisibilityLevel: membersVisibility,
    mentionableLevel: mentionable,
    messageableLevel: messageable,
    defaultNotificationLevel: defaultNotification,
  );

  testWidgets(
    'each group interaction level shows the correct mention and message label',
    (tester) async {
      for (final (level, label) in [
        (0, 'Nobody'),
        (1, 'Only admins'),
        (2, 'Only moderators and admins'),
        (3, 'Only group members, moderators and admins'),
        (4, 'Only group owners, moderators and admins'),
        (99, 'Everyone'),
      ]) {
        await pumpManageSection(
          tester,
          GroupRoute.interaction,
          manageGroup(mentionable: level, messageable: level),
        );

        expect(find.text(label), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('each group visibility level shows the correct label', (
    tester,
  ) async {
    for (final (level, label) in [
      (0, 'Everyone'),
      (1, 'Logged-in users'),
      (2, 'Group owners, members and moderators'),
      (3, 'Group owners and moderators'),
      (4, 'Group owners'),
    ]) {
      await pumpManageSection(
        tester,
        GroupRoute.membership,
        manageGroup(visibility: level, membersVisibility: level),
      );

      expect(find.text(label), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('each group notification level shows the correct label', (
    tester,
  ) async {
    for (final (level, label) in [
      (0, 'Muted'),
      (1, 'Normal'),
      (2, 'Tracking'),
      (3, 'Watching'),
      (4, 'Watching First Post'),
    ]) {
      await pumpManageSection(
        tester,
        GroupRoute.interaction,
        manageGroup(defaultNotification: level),
      );

      expect(find.text(label), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final (config, first, second) in [
    (const SiteConfig(), 'sam', 'Sam Example'),
    (namesFirstExceptPostsConfig, 'Sam Example', '@sam'),
  ]) {
    testWidgets('members are named as ${config.namePolicy.name} does', (
      tester,
    ) async {
      final shell = await shellWithSiteConfig(
        tester,
        site: 'https://meta.discourse.org',
        config: config,
      );
      await _pump(
        tester,
        ShellScope(
          controller: shell,
          child: GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: const GroupPageData(
              detail: _detail,
              members: GroupMembersPage(members: [_member], total: 1),
            ),
            onOpenMember: (_, _) {},
          ),
        ),
      );

      expect(find.text(first), findsOneWidget);
      expect(find.text(second), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(first)).dy,
        lessThan(tester.getTopLeft(find.text(second)).dy),
      );
    });
  }

  testWidgets('header actions and capability-gated primary tabs are native', (
    tester,
  ) async {
    GroupMembershipAction? membership;
    GroupMember? openedMember;
    GroupRoute? selected;
    var messaged = false;

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('support'),
        registry: PluginRegistry.empty,
        data: const GroupPageData(
          detail: _detail,
          members: GroupMembersPage(members: [_member], total: 1),
          canSendPrivateMessages: true,
          isAdmin: true,
        ),
        onMembershipAction: (action) async => membership = action,
        onMessageGroup: () => messaged = true,
        onOpenMember: (_, member) => openedMember = member,
        onSelectRoute: (route) => selected = route,
      ),
    );

    expect(find.text('Support Team'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-flair')), findsNothing);
    expect(find.text('Sam Example'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-join')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-tab-requests')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-tab-messages')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-tab-manage')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-tab-permissions')), findsOneWidget);
    expect(find.text('2 members'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('group-tab-members')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('group-join')));
    await tester.pump();
    expect(membership, GroupMembershipAction.join);

    await tester.tap(find.byKey(const ValueKey('group-message')));
    expect(messaged, isTrue);

    await tester.tap(find.text('Sam Example'));
    expect(openedMember, _member);

    await tester.tap(find.byKey(const ValueKey('group-tab-activity')));
    expect(selected?.section, GroupRoute.activity);
    expect(selected?.subsection, GroupRoute.posts);
    expect(tester.takeException(), isNull);
  });

  testWidgets('members load the next page automatically near the list end', (
    tester,
  ) async {
    final members = List.generate(
      24,
      (index) => GroupMember(
        id: index + 1,
        username: 'member${index + 1}',
        name: 'Member ${index + 1}',
      ),
    );
    late StateSetter update;
    var loadingMore = false;
    var loadMoreCalls = 0;

    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: GroupPageData(
              detail: _detail,
              members: GroupMembersPage(members: members, total: 48),
              loadingMore: loadingMore,
              hasMore: true,
            ),
            onOpenMember: _ignoreMember,
            onLoadMore: () {
              loadMoreCalls += 1;
              update(() => loadingMore = true);
            },
          );
        },
      ),
      size: const Size(390, 600),
    );

    const loadMoreButton = ValueKey('group-load-more');
    const loadingIndicator = ValueKey('group-members-loading-more');
    final membersList = find.byKey(
      const PageStorageKey('group-members-scroll'),
    );
    expect(find.byKey(loadMoreButton), findsNothing);
    expect(find.byKey(loadingIndicator), findsNothing);
    expect(loadMoreCalls, 0);

    await tester.drag(membersList, const Offset(0, -2400));
    await tester.pump();

    expect(loadMoreCalls, 1);
    expect(find.byKey(loadMoreButton), findsNothing);
    await tester.drag(membersList, const Offset(0, -1000));
    await tester.pump();

    expect(loadMoreCalls, 1);
    expect(find.byKey(loadingIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed member page is asked for once per drag', (
    tester,
  ) async {
    final members = List.generate(
      80,
      (index) => GroupMember(
        id: index + 1,
        username: 'member${index + 1}',
        name: 'Member ${index + 1}',
      ),
    );
    late StateSetter update;
    var loadingMore = false;
    String? sectionError;
    var loadMoreCalls = 0;

    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: GroupPageData(
              detail: _detail,
              members: GroupMembersPage(members: members, total: 160),
              loadingMore: loadingMore,
              hasMore: true,
              sectionError: sectionError,
            ),
            onOpenMember: _ignoreMember,
            onLoadMore: () {
              loadMoreCalls += 1;
              update(() => loadingMore = true);
            },
          );
        },
      ),
      size: const Size(390, 600),
    );
    final membersList = find.byKey(
      const PageStorageKey('group-members-scroll'),
    );

    // Each reversal crosses the prefetch distance, leaving the edge and
    // returning to it within the one drag.
    Future<int> requestsDuringDrag() async {
      final before = loadMoreCalls;
      await dragOnceThroughUpdates(
        tester,
        membersList,
        reach: -20000,
        travel: 2000,
        afterUpdate: () {
          if (loadingMore) {
            update(() {
              loadingMore = false;
              sectionError = 'Members could not be loaded.';
            });
          }
        },
      );
      return loadMoreCalls - before;
    }

    // The first failure moves the list under its banner and remounts it, so
    // only the later drags pin what one mounted list remembers.
    expect(
      [
        await requestsDuringDrag(),
        await requestsDuringDrag(),
        await requestsDuringDrag(),
      ],
      [1, 1, 1],
    );
    expect(tester.takeException(), isNull);
  });

  for (final (description, error, message) in [
    (
      'shows core’s empty state when no categories are associated',
      null,
      'There are no categories associated with this group.',
    ),
    (
      'shows a loading failure when the permissions request fails',
      "Couldn't load group permissions.",
      "Couldn't load group permissions.",
    ),
  ]) {
    testWidgets('permissions $description', (tester) async {
      await _pump(
        tester,
        GroupPage(
          siteUrl: 'https://meta.discourse.org',
          route: GroupRoute.detail('support', section: GroupRoute.permissions),
          registry: PluginRegistry.empty,
          data: GroupPageData(detail: _detail, sectionError: error),
          onOpenMember: _ignoreMember,
        ),
      );

      expect(find.text(message), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('permissions use configured category icons', (tester) async {
    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('support', section: GroupRoute.permissions),
        registry: PluginRegistry.empty,
        data: const GroupPageData(
          detail: _detail,

          permissions: [
            GroupPermission(
              category: TopicCategory(
                id: 5,
                name: 'General',
                color: '3498DB',
                styleType: 'icon',
                icon: 'folder-open',
              ),
              type: GroupPermissionType.readOnly,
            ),
          ],
        ),
        onOpenMember: _ignoreMember,
      ),
    );

    final tile = find.widgetWithText(DItem, 'General');
    expect(tile, findsOneWidget);
    expect(
      find.descendant(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) => widget is DIcon && widget.icon == DIcons.folderOpen,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) => widget is DIcon && widget.icon == DIcons.lock,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('empty group activity follows a continuation and offers retry', (
    tester,
  ) async {
    var requests = 0;
    Widget page({String? error}) => GroupPage(
      siteUrl: 'https://meta.discourse.org',
      route: GroupRoute.detail(
        'support',
        section: GroupRoute.activity,
        subsection: GroupRoute.posts,
      ),
      registry: PluginRegistry.empty,
      onOpenMember: _ignoreMember,
      data: GroupPageData(
        detail: _detail,
        activity: const GroupActivityPage(),
        hasMore: true,
        sectionError: error,
      ),
      onLoadMore: () => requests++,
    );

    await _pump(tester, page());
    expect(requests, 1);
    expect(find.text('Load more'), findsNothing);

    await _pump(tester, page(error: 'Could not load the next page.'));
    expect(requests, 1);
    await tester.tap(find.text('Try again'));
    expect(requests, 2);
  });

  testWidgets('activity, messages and requests expose their native subtabs', (
    tester,
  ) async {
    GroupRoute? selected;
    GroupRequestAction? requestAction;

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail(
          'support',
          section: GroupRoute.activity,
          subsection: GroupRoute.posts,
        ),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: _detail,
          activity: GroupActivityPage(
            posts: [
              GroupActivityPost(
                id: 8,
                topicId: 4,
                postNumber: 2,
                topicTitle: 'Native groups',
                topicSlug: 'native-groups',
                excerpt: '<p>A helpful update</p>',
                username: 'sam',
              ),
            ],
          ),
          canSendPrivateMessages: true,
        ),
        topicFeed: const Text('Topic feed slot'),
        onSelectRoute: (route) => selected = route,
      ),
    );

    expect(find.text('Native groups'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-subtab-topics')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-subtab-mentions')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('group-subtab-topics')));
    expect(selected?.subsection, GroupRoute.topics);

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('support', section: GroupRoute.requests),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: _detail,
          requesters: GroupRequestersPage(
            requesters: [
              GroupRequester(id: 12, username: 'lee', reason: 'I can help'),
            ],
            total: 1,
          ),
        ),
        onRequestAction: (requester, action) async => requestAction = action,
      ),
    );
    expect(find.text('I can help'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('accept-lee')));
    await tester.pump();
    expect(requestAction, GroupRequestAction.accept);

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail(
          'support',
          section: GroupRoute.messages,
          subsection: GroupRoute.archive,
        ),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: _detail,
          canSendPrivateMessages: true,
        ),
        messageFeed: const Text('Message feed slot'),
      ),
    );
    expect(find.text('Message feed slot'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('group-messages-sidebar')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('group-secondary-tabs')), findsNothing);
  });

  testWidgets('message navigation adapts and changes the active mailbox', (
    tester,
  ) async {
    var route = GroupRoute.detail(
      'support',
      section: GroupRoute.messages,
      subsection: GroupRoute.inbox,
    );

    Widget page() => StatefulBuilder(
      builder: (context, setState) => GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: route,
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: _detail,
          canSendPrivateMessages: true,
        ),
        messageFeed: Center(child: Text('${route.subsection} message feed')),
        onSelectRoute: (selected) => setState(() => route = selected),
      ),
    );

    await _pump(tester, page());

    expect(
      find.byKey(const ValueKey('group-messages-sidebar')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('group-messages-picker')), findsNothing);
    expect(find.text('inbox message feed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('group-subtab-archive')));
    await tester.pump();

    expect(route.subsection, GroupRoute.archive);
    expect(find.text('archive message feed'), findsOneWidget);

    await _pump(tester, page(), size: const Size(390, 900));

    expect(find.byKey(const ValueKey('group-messages-sidebar')), findsNothing);
    expect(find.byKey(const ValueKey('group-messages-picker')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('group-messages-current-section')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('group-messages-picker')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('group-messages-sheet-inbox')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('group-messages-sheet-inbox')));
    await tester.pumpAndSettle();

    expect(route.subsection, GroupRoute.inbox);
    expect(find.text('inbox message feed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('activity navigation adapts from a sidebar to a mobile sheet', (
    tester,
  ) async {
    var route = GroupRoute.detail(
      'support',
      section: GroupRoute.activity,
      subsection: GroupRoute.posts,
    );
    late StateSetter update;

    Widget page() => StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        return GroupPage(
          siteUrl: 'https://meta.discourse.org',
          route: route,
          registry: PluginRegistry.empty,
          onOpenMember: _ignoreMember,
          data: const GroupPageData(
            detail: _detail,
            activity: GroupActivityPage(),
          ),
          topicFeed: const Center(child: Text('Topic feed slot')),
          onSelectRoute: (selected) => update(() => route = selected),
        );
      },
    );

    await _pump(tester, page());

    expect(
      find.byKey(const ValueKey('group-activity-sidebar')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('group-activity-picker')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('group-subtab-topics')));
    await tester.pump();
    expect(route.subsection, GroupRoute.topics);
    expect(find.text('Topic feed slot'), findsOneWidget);

    await _pump(tester, page(), size: const Size(390, 900));

    expect(find.byKey(const ValueKey('group-activity-sidebar')), findsNothing);
    expect(find.byKey(const ValueKey('group-activity-picker')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('group-activity-current-section')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('group-activity-picker')));
    await tester.pumpAndSettle();
    expect(find.text('Group activity'), findsWidgets);
    expect(
      find.byKey(const ValueKey('group-activity-sheet-posts')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('group-activity-sheet-mentions')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('group-activity-sheet-mentions')),
    );
    await tester.pumpAndSettle();

    expect(route.subsection, GroupRoute.mentions);
    expect(find.text('No mentions yet.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Every member write on an automatic group is refused: `can_edit_group?`
  // answers false for it (lib/guardian/group_guardian.rb), and the web hides
  // these controls (controllers/group/index.js canManageGroup).
  testWidgets('an admin gets no member writes on an automatic group', (
    tester,
  ) async {
    const trustLevel = Group(
      id: 11,
      name: 'trust_level_1',
      automatic: true,
      userCount: 1,
      canSeeMembers: true,
      canAdminGroup: true,
    );

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('trust_level_1'),
        registry: PluginRegistry.empty,
        data: const GroupPageData(
          detail: GroupDetail(group: trustLevel),
          members: GroupMembersPage(
            members: [GroupMember(id: 3, username: 'sam')],
            total: 1,
          ),
          currentUserStaff: true,
          isAdmin: true,
        ),
        onSearchUsers: (_) async => const [],
        onAddMembers: (usernames, emails) async =>
            GroupMembershipMutationResult(usernames: usernames),
        onMemberAction: (_, _) async => true,
        onOpenMember: _ignoreMember,
      ),
      size: const Size(1180, 900),
    );

    expect(find.text('sam'), findsWidgets);
    expect(find.byKey(const ValueKey('add-group-members')), findsNothing);
    expect(find.byKey(const ValueKey('manage-member-sam')), findsNothing);
  });

  // Inviting into a group passes that group to can_invite_to_forum?, which
  // requires can_edit_group? on it (lib/guardian/invite_guardian.rb).
  testWidgets('a member who cannot edit the group is not offered its invites', (
    tester,
  ) async {
    const publicGroup = Group(
      id: 12,
      name: 'makers',
      userCount: 1,
      canSeeMembers: true,
      isGroupUser: true,
    );

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('makers'),
        registry: PluginRegistry.empty,
        data: const GroupPageData(
          detail: GroupDetail(group: publicGroup),
          members: GroupMembersPage(
            members: [GroupMember(id: 3, username: 'sam')],
            total: 1,
          ),
          canInviteToForum: true,
        ),
        onCreateInvite: ({email, customMessage}) async =>
            const GroupInvite(id: 8, link: '/invites/native'),
        onOpenMember: _ignoreMember,
      ),
      size: const Size(1180, 900),
    );

    expect(find.text('sam'), findsWidgets);
    expect(find.byKey(const ValueKey('invite-group-members')), findsNothing);
  });

  testWidgets('member parity tools expose metadata and management actions', (
    tester,
  ) async {
    String? filtered;
    GroupMemberAction? memberAction;
    List<String>? addedUsernames;
    final userSearch = Completer<List<FoundUser>>();
    final member = GroupMember(
      id: 3,
      username: 'sam',
      name: 'Sam Example',
      owner: true,
      addedAt: DateTime(2023, 2, 16),
      lastPostedAt: DateTime.now().subtract(const Duration(days: 3)),
      lastSeenAt: DateTime.now().subtract(const Duration(hours: 13)),
    );

    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail('support'),
        registry: PluginRegistry.empty,
        data: GroupPageData(
          detail: const GroupDetail(
            group: _group,
            visibleGroupNames: ['support', 'design'],
          ),
          members: GroupMembersPage(members: [member], total: 1),
          canInviteToForum: true,
          currentUserStaff: true,
        ),
        onMemberFilterChanged: (value) => filtered = value,
        onMemberSortChanged: (_, _) {},
        onSearchUsers: (_) => userSearch.future,
        onAddMembers: (usernames, emails) async {
          addedUsernames = usernames;
          return GroupMembershipMutationResult(usernames: usernames);
        },
        onCreateInvite: ({email, customMessage}) async =>
            const GroupInvite(id: 8, link: '/invites/native'),
        onMemberAction: (_, action) async {
          memberAction = action;
          return true;
        },
        onOpenMember: _ignoreMember,
      ),
      size: const Size(1180, 900),
    );

    expect(find.text('Added'), findsOneWidget);
    expect(find.text('Last post'), findsOneWidget);
    expect(find.text('Last seen'), findsOneWidget);
    expect(find.textContaining('Feb 16'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-group-members')), findsOneWidget);
    expect(find.byKey(const ValueKey('invite-group-members')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-switcher')), findsNothing);
    final search = tester.getRect(
      find.byKey(const ValueKey('group-member-search')),
    );
    for (final key in ['add-group-members', 'invite-group-members']) {
      final action = tester.getRect(find.byKey(ValueKey(key)));
      expect(action.center.dy, closeTo(search.center.dy, 1));
      expect(action.left, greaterThan(search.right));
    }

    final memberSearch = find.byKey(const ValueKey('group-member-search'));
    final addMembers = find.byKey(const ValueKey('add-group-members'));
    final inviteMembers = find.byKey(const ValueKey('invite-group-members'));
    await tester.tap(memberSearch);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_primaryFocusIsWithin(addMembers), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_primaryFocusIsWithin(inviteMembers), isTrue);

    await tester.enterText(memberSearch, 'sam');
    await tester.pump(const Duration(milliseconds: 310));
    expect(filtered, 'sam');

    await tester.tap(find.byKey(const ValueKey('add-group-members')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('add-members-search')),
      'lee',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('Searching…'), findsNothing);
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    expect(find.byType(DSkeleton), findsWidgets);
    userSearch.complete(const [
      FoundUser(username: 'lee', name: 'Lee Example'),
    ]);
    await tester.pumpAndSettle();
    expect(find.byType(DSkeletonRegion), findsNothing);
    await tester.tap(find.byKey(const ValueKey('add-user-lee')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('add-members-search')).last);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('submit-add-members')),
    );
    await tester.tap(find.byKey(const ValueKey('submit-add-members')));
    await tester.pumpAndSettle();
    expect(addedUsernames, ['lee']);

    await tester.tap(find.byKey(const ValueKey('invite-group-members')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-group-invite')));
    await tester.pumpAndSettle();
    expect(
      find.text('https://meta.discourse.org/invites/native'),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const ValueKey('sheet-drag-handle')),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('manage-member-sam')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make primary group'));
    await tester.pumpAndSettle();
    expect(memberAction, GroupMemberAction.makePrimary);
    expect(tester.takeException(), isNull);
  });

  for (final width in [1180.0, 390.0]) {
    testWidgets('member headers sort and reverse each column at width $width', (
      tester,
    ) async {
      var order = 'last_seen_at';
      var ascending = false;
      final changes = <(String, bool)>[];
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: GroupPageData(
              detail: _detail,
              members: const GroupMembersPage(members: [_member], total: 1),
              memberOrder: order,
              memberAscending: ascending,
              canInviteToForum: true,
            ),
            onMemberSortChanged: (value, direction) => setState(() {
              changes.add((value, direction));
              order = value;
              ascending = direction;
            }),
            onOpenMember: _ignoreMember,
          ),
        ),
        size: Size(width, 900),
      );

      expect(find.byKey(const ValueKey('group-member-sort')), findsNothing);
      expect(
        find.byKey(const ValueKey('group-member-sort-direction')),
        findsNothing,
      );
      for (final (column, direction) in [
        ('last_seen_at', true),
        ('last_seen_at', false),
        ('username_lower', true),
        ('username_lower', false),
        ('added_at', false),
        ('added_at', true),
        ('last_posted_at', false),
        ('last_posted_at', true),
      ]) {
        final header = find.byKey(ValueKey('group-member-sort-$column'));
        await tester.tap(header);
        await tester.pump();
        expect(changes.removeLast(), (column, direction));
        expect(changes, isEmpty);
        expect(
          tester.getSemantics(header).value,
          direction ? 'Sorted ascending' : 'Sorted descending',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'header renders configured flair icons and site-relative images',
    (tester) async {
      for (final group in const [
        Group(id: 9, name: 'support', flairIcon: 'star', flairColor: 'ff0000'),
        Group(id: 9, name: 'support', flairUrl: 'star'),
        Group(id: 9, name: 'support', flairUrl: 'uploads/group.png'),
      ]) {
        await _pump(
          tester,
          GroupPage(
            siteUrl: 'https://meta.discourse.org/forum',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: GroupPageData(detail: GroupDetail(group: group)),
            onOpenMember: _ignoreMember,
          ),
        );
        final flair = find.byKey(const ValueKey('group-flair'));
        expect(flair, findsOneWidget);
        if (group.flairUrl == 'uploads/group.png') {
          final avatar = tester.widget<AvatarImage>(
            find.descendant(of: flair, matching: find.byType(AvatarImage)),
          );
          expect(
            avatar.url,
            'https://meta.discourse.org/forum/uploads/group.png',
          );
          expect(avatar.fit, BoxFit.contain);
        } else {
          final icon = tester.widget<DIcon>(
            find.descendant(of: flair, matching: find.byType(DIcon)),
          );
          expect(icon.icon, DIcons.star);
          if (group.flairColor != null) {
            expect(icon.color, const Color(0xFFFF0000));
          }
        }
        expect(find.text('S'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final config in [
    (
      name: 'desktop-light',
      size: const Size(1000, 820),
      scale: 1.0,
      theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
    ),
    (
      name: 'mobile-dark-glass-200',
      size: const Size(390, 844),
      scale: 2.0,
      theme: AppTheme.dark.copyWith(platform: TargetPlatform.iOS),
    ),
  ]) {
    testWidgets(
      'admin deletion requires an exact group-name confirmation on ${config.name}',
      (tester) async {
        var deleted = false;
        await _pump(
          tester,
          GroupPage(
            siteUrl: 'https://meta.discourse.org',
            route: GroupRoute.detail('support'),
            registry: PluginRegistry.empty,
            data: const GroupPageData(
              detail: _detail,
              members: GroupMembersPage(members: [_member], total: 1),
              isAdmin: true,
            ),
            onDeleteGroup: () async {
              deleted = true;
              return true;
            },
            onOpenMember: _ignoreMember,
          ),
          size: config.size,
          theme: config.theme,
          scale: config.scale,
        );

        expect(find.text('More'), findsNothing);
        expect(find.text('Group settings'), findsNothing);
        expect(find.text('Delete group'), findsNothing);
        final trigger = find.byKey(const ValueKey('group-actions'));
        final triggerFocus = tester.widget<DButton>(trigger).focusNode!;
        triggerFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.byType(DDropdownMenuContent), findsOneWidget);
        expect(tester.widget<DButton>(trigger).expanded, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(DDropdownMenuContent), findsNothing);
        expect(triggerFocus.hasFocus, isTrue);
        expect(deleted, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DButton>(
                find.byKey(const ValueKey('confirm-delete-group')),
              )
              .onPressed,
          isNull,
        );
        await captureNativeUi(
          tester,
          'group-confirmation-${config.name}-disabled',
        );
        await tester.enterText(
          find.byKey(const ValueKey('group-delete-confirmation')),
          'support',
        );
        await tester.pump();
        await captureNativeUi(
          tester,
          'group-confirmation-${config.name}-enabled',
        );
        await tester.tap(find.byKey(const ValueKey('confirm-delete-group')));
        await tester.pumpAndSettle();

        expect(deleted, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('all manage subtabs are present and tag changes are submitted', (
    tester,
  ) async {
    GroupManageUpdate? saved;
    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail(
          'support',
          section: GroupRoute.manage,
          subsection: GroupRoute.tags,
        ),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: _detail,
          smtpEnabled: true,
          taggingEnabled: true,
          isAdmin: true,
        ),
        onSaveManage: (update) async {
          saved = update;
          return const GroupWriteAccepted<void>(null);
        },
      ),
    );

    for (final label in [
      'Profile',
      'Membership',
      'Interaction',
      'Email',
      'Categories',
      'Tags',
      'Logs',
    ]) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.enterText(
      find.byKey(const ValueKey('group-field-watching_tags')),
      'flutter, native',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('save-group-tags')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-group-tags')));
    await tester.pump();

    expect(saved?.subsection, GroupRoute.tags);
    expect(saved?.values['watching_tags'], ['flutter', 'native']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manage navigation adapts from a sidebar to a mobile sheet', (
    tester,
  ) async {
    var route = GroupRoute.detail(
      'support',
      section: GroupRoute.manage,
      subsection: GroupRoute.tags,
    );
    late StateSetter update;

    Widget page() => StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        return GroupPage(
          siteUrl: 'https://meta.discourse.org',
          route: route,
          registry: PluginRegistry.empty,
          onOpenMember: _ignoreMember,
          data: const GroupPageData(detail: _detail, taggingEnabled: true),
          onSelectRoute: (selected) => update(() => route = selected),
          onSaveManage: (_) async => const GroupWriteAccepted<void>(null),
        );
      },
    );

    await _pump(tester, page());

    expect(find.byKey(const ValueKey('group-manage-sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-manage-picker')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('group-subtab-profile')));
    await tester.pump();
    expect(route.subsection, GroupRoute.profile);

    await _pump(tester, page(), size: const Size(390, 900));

    expect(find.byKey(const ValueKey('group-manage-sidebar')), findsNothing);
    expect(find.byKey(const ValueKey('group-manage-picker')), findsOneWidget);
    expect(find.text('2 members'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('group-tab-members')),
        matching: find.byType(DIcon),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('group-tab-members')),
        matching: find.text('2'),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('group-manage-picker')));
    await tester.pumpAndSettle();
    expect(find.text('Group settings'), findsWidgets);
    expect(
      find.byKey(const ValueKey('group-manage-sheet-membership')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('group-manage-sheet-profile')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('group-manage-sheet-membership')),
    );
    await tester.pumpAndSettle();

    expect(route.subsection, GroupRoute.membership);
    expect(
      find.byKey(const ValueKey('group-manage-current-section')),
      findsOneWidget,
    );
    expect(find.text('Membership'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('manage controls honor group and site capabilities', (
    tester,
  ) async {
    const automaticGroup = Group(
      id: 10,
      name: 'trust-level-1',
      automatic: true,
      canAdminGroup: true,
    );
    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail(
          'trust-level-1',
          section: GroupRoute.manage,
          subsection: GroupRoute.profile,
        ),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(
          detail: GroupDetail(group: automaticGroup),
          smtpEnabled: true,
          taggingEnabled: false,
        ),
        onSaveManage: (_) async => const GroupWriteAccepted<void>(null),
      ),
    );

    expect(find.text('Profile'), findsNWidgets(2));
    expect(find.text('Interaction'), findsOneWidget);
    expect(find.text('Categories'), findsOneWidget);
    expect(find.text('Logs'), findsOneWidget);
    expect(find.text('Membership'), findsNothing);
    expect(find.text('Email'), findsNothing);
    expect(find.text('Tags'), findsNothing);
    expect(
      tester
          .widget<DInput>(find.byKey(const ValueKey('group-field-name')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<DButton>(find.byKey(const ValueKey('save-group-profile')))
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'profile form keeps input focus and renders controller validation',
    (tester) async {
      var submissions = 0;
      await _pump(
        tester,
        GroupPage(
          siteUrl: 'https://meta.discourse.org',
          route: GroupRoute.detail(
            'support',
            section: GroupRoute.manage,
            subsection: GroupRoute.profile,
          ),
          registry: PluginRegistry.empty,
          onOpenMember: _ignoreMember,
          data: const GroupPageData(detail: _detail, currentUserStaff: true),
          onSaveManage: (_) async {
            submissions += 1;
            return const GroupWriteAccepted<void>(null);
          },
        ),
      );
      final nameField = find.byKey(const ValueKey('group-field-name'));
      final saveButton = find.byKey(const ValueKey('save-group-profile'));
      final formList = find.byKey(
        const PageStorageKey('group-manage-profile-scroll'),
      );

      await tester.tap(nameField);
      await tester.enterText(nameField, '');
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: nameField,
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );

      await tester.drag(formList, const Offset(0, -500));
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pump();
      expect(find.text('Enter a group name.'), findsOneWidget);
      expect(submissions, 0);

      await tester.enterText(nameField, 'community-support');
      await tester.pump();
      expect(find.text('Enter a group name.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('profile form tabs through fields before the sidebar', (
    tester,
  ) async {
    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.detail(
          'support',
          section: GroupRoute.manage,
          subsection: GroupRoute.profile,
        ),
        registry: PluginRegistry.empty,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(detail: _detail, currentUserStaff: true),
        onSaveManage: (_) async => const GroupWriteAccepted<void>(null),
      ),
    );

    final name = find.byKey(const ValueKey('group-field-name'));
    final fullName = find.byKey(const ValueKey('group-field-full_name'));
    final bio = find.byKey(const ValueKey('group-field-bio_raw'));

    bool hasFocus(Finder field) => tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus;

    await tester.tap(name);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    expect(hasFocus(fullName), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    expect(hasFocus(bio), isTrue);
  });

  testWidgets('plugin tabs and plugin-owned content render through registry', (
    tester,
  ) async {
    final registry = PluginRegistry.validated(const [_ExampleGroupPlugin()]);
    GroupRoute? selected;
    await _pump(
      tester,
      GroupPage(
        siteUrl: 'https://meta.discourse.org',
        route: GroupRoute.plugin(
          groupName: 'support',
          owner: 'example',
          section: 'insights',
        ),
        registry: registry,
        onOpenMember: _ignoreMember,
        data: const GroupPageData(detail: _detail),
        onSelectRoute: (route) => selected = route,
      ),
    );

    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('Plugin group content'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('group-tab-members')));
    expect(selected?.section, GroupRoute.members);
  });
}

final class _ExampleGroupPlugin implements SitePlugin, GroupTabPlugin {
  const _ExampleGroupPlugin();

  @override
  String get name => 'example';

  @override
  PluginGroupTab? groupTab(PluginGroupContext group) => const PluginGroupTab(
    section: 'insights',
    label: 'Insights',
    icon: DIcons.star,
    count: 2,
  );

  @override
  Widget? groupContent(BuildContext context, PluginGroupContext group) =>
      const Center(child: Text('Plugin group content'));

  @override
  Listenable? groupListenable(BuildContext context, PluginGroupContext group) =>
      null;
}

bool _primaryFocusIsWithin(Finder finder) {
  final focusedContext = FocusManager.instance.primaryFocus?.context;
  if (focusedContext == null) return false;
  final targets = finder.evaluate().toSet();
  if (targets.contains(focusedContext)) return true;
  var matches = false;
  focusedContext.visitAncestorElements((ancestor) {
    if (!targets.contains(ancestor)) return true;
    matches = true;
    return false;
  });
  return matches;
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(1000, 820),
  ThemeData? theme,
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await prepareNativeUiEvidence(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light,
      builder: (context, child) => nativeUiEvidenceBuilder(
        context,
        MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump();
}
