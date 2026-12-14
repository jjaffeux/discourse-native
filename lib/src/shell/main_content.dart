import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../app_shortcuts.dart';
import '../foundation/frame_safe_notifier.dart';
import '../foundation/icons/d_icons.dart';
import '../models/bookmark.dart';
import '../models/category_feed.dart';
import '../models/content_route.dart';
import '../models/forum_workspace.dart';
import '../models/topic.dart';
import '../models/topic_feed.dart';
import '../models/topic_presentation.dart';
import '../plugin_api/plugin_registry.dart';
import '../plugin_api/plugin_scope.dart';
import '../plugin_api/plugin_ui_scope.dart';
import '../plugin_api/site_plugin_api.dart';
import '../theme/app_theme.dart';
import 'badges_host.dart';
import 'bookmark_list.dart';
import 'categories_page.dart';
import 'category_icon.dart';
import 'category_notifications.dart';
import 'content_navigation_controls.dart';
import 'content_page_contract.dart';
import 'content_reading_lane.dart';
import 'dashboard_host.dart';
import 'desktop_topic_page.dart';
import 'draft_list.dart';
import 'forum_about_host.dart';
import 'forum_about_page.dart';
import 'forum_search.dart';
import 'forum_settings_page.dart';
import 'forum_tab_scope.dart';
import 'forum_theme_surfaces.dart';
import 'group_pages_coordinator.dart';
import 'group_pages_host.dart';
import 'group_pages_port.dart';
import 'group_pages_shell_port.dart';
import 'keyboard_navigation.dart';
import 'message_create_button.dart';
import 'message_inbox_page.dart';
import 'message_inbox_title.dart';
import 'mobile_history_preview.dart';
import 'mobile_presentation.dart';
import 'open_link.dart';
import 'platform.dart';
import 'plugin_topic_reader.dart';
import 'preferences_page.dart';
import 'resizable_pane.dart';
import 'review_host.dart';
import 'search_words.dart';
import 'shell_controller.dart';
import 'shell_metrics.dart';
import 'shell_panel.dart';
import 'shell_scope.dart';
import 'site_url.dart';
import 'tags_page.dart';
import 'title_bar.dart';
import 'topic_create_button.dart';
import 'topic_list_actions.dart';
import 'topic_list_bottom_bar.dart';
import 'topic_list_navigation.dart';
import 'topic_list_view.dart';
import 'topic_presentation.dart';
import 'topic_presentation_controller.dart';
import 'topic_title.dart';
import 'topic_view.dart';
import 'trackpad_history_region.dart';
import 'user_activity.dart';
import 'user_menu_button.dart';
import 'user_profile_page.dart';
import 'user_summary.dart';
import 'users_page.dart';

part 'mobile_content_host.dart';

class MainContent extends StatefulWidget {
  const MainContent({super.key, required this.layout, this.registry});

  final ShellLayout layout;
  final PluginRegistry? registry;

  @override
  State<MainContent> createState() => _MainContentState();
}

class _MainContentState extends State<MainContent> {
  final _aboutPageKey = GlobalKey<ForumAboutPageState>();
  final _dashboardPageKey = GlobalKey<DashboardHostState>();
  final _reviewPageKey = GlobalKey<ReviewHostState>();
  final GroupPagesCoordinator _groupPages = GroupPagesCoordinator();
  VoidCallback? _unregisterRefresher;

  String? _refresherTabId;
  ShellController? _refresherController;
  (String?, String?, String)? _groupWordsIdentity;

  Widget _buildBody(
    BuildContext context,
    _MainContentSnapshot state,
    GroupPagesPort port,
  ) {
    final shell = ShellScope.read(context);
    final registry =
        widget.registry ??
        PluginScope.maybeOf(context)?.registry ??
        PluginRegistry.empty;
    final owner = (
      shell,
      state.siteUrl,
      shell.currentAccountIdentity,
      state.groupSessionIdentity,
      state.activeTabId,
    );
    return _MobileContentHost(
      owner: owner,
      layout: widget.layout,
      state: state,
      registry: registry,
      builder: (snapshot, key, {underlay, sheetEntry, covering}) =>
          _MainContentBody(
            key: key,
            layout: widget.layout,
            state: snapshot,
            registry: registry,
            groupPages: _groupPages,
            groupPagesPort: port,
            aboutPageKey: _aboutPageKey,
            dashboardPageKey: _dashboardPageKey,
            reviewPageKey: _reviewPageKey,
            sheetUnderlay: underlay,
            sheetEntry: sheetEntry,
            sheetCovering: covering,
          ),
    );
  }

  void _bindRefresher(ShellController shell, String? tabId) {
    if (identical(shell, _refresherController) && tabId == _refresherTabId) {
      return;
    }
    _unregisterRefresher?.call();
    _refresherController = shell;
    _refresherTabId = tabId;
    _unregisterRefresher = shell.registerContentRefresher(
      () =>
          _aboutPageKey.currentState?.refresh() ??
          _dashboardPageKey.currentState?.refresh() ??
          _reviewPageKey.currentState?.refresh() ??
          (_groupPages.page.isOwned
              ? _groupPages.requestLoad(refresh: true)
              : null),
      tabId: tabId,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ForumTabSelector<_MainContentSnapshot>(
      select: (shell, tab) => _MainContentSnapshot.from(shell, tab),
      builder: (context, state, _) {
        final shell = ShellScope.read(context);
        _bindRefresher(shell, state.activeTabId);
        final port = ShellGroupPagesPort(shell, tabId: state.activeTabId);
        final route = state.route;
        final document = shell.tabContext(state.activeTabId);
        _groupPages.bind(
          port,
          GroupPagesRouteSnapshot(
            owner: (
              siteUrl: state.siteUrl ?? '',
              accountIdentity: state.groupAccountIdentity ?? 'signed-out',
              sessionIdentity: state.groupSessionIdentity,
              tabId: state.activeTabId,
            ),
            routeId: route?.id ?? '',
            groupNamespace: _isGroupNamespace(route),
            route: route?.groupRoute,
            canPopContent: state.canPop,
          ),
        );
        final content = ListenableBuilder(
          listenable: shell.search,
          // A search notification can change only the words, and the page
          // reads those through SearchWords.
          child: _buildBody(context, state, port),
          builder: (context, body) {
            final words = state.siteUrl == null || route == null
                ? ''
                : shell.search.wordsFor(
                    state.siteUrl!,
                    state.activeTabId,
                    route.id,
                  );
            if (_groupPages.page.isOwned &&
                route?.groupRoute?.isDirectory == true &&
                _groupWordsIdentity !=
                    (state.siteUrl, state.activeTabId, words) &&
                _groupPages.replaceDirectoryQuery(
                  _groupPages.directoryQuery.copyWith(filter: words),
                )) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_groupPages.requestLoad(refresh: true));
              });
            }
            if (route?.groupRoute?.isDirectory == true) {
              _groupWordsIdentity = (state.siteUrl, state.activeTabId, words);
            }
            return SearchWords(
              query: words,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (words.isNotEmpty &&
                      (route == null ||
                          ContentPageContract.resolve(route).showSearchWords))
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: DButton(
                          label: Text(
                            words,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          icon: const DIcon(DIcons.xmark),
                          iconPosition: DButtonIconPosition.end,
                          shape: DButtonShape.pill,
                          variant: DButtonVariant.ghost,
                          size: DButtonSize.small,
                          onPressed: () {
                            shell.search.setPageWords(
                              state.siteUrl!,
                              state.activeTabId,
                              route!.id,
                              '',
                            );
                            if (route.isTopicList) shell.clearSearchWords();
                          },
                        ),
                      ),
                    ),
                  Expanded(child: body!),
                ],
              ),
            );
          },
        );
        if (!ContentNavigationControls.isSupported) return content;
        return TrackpadHistoryRegion(
          onBack: () => ContentNavigationControls.goBack(shell, document),
          onForward: document.handleForward,
          child: content,
        );
      },
    );
  }

  @override
  void dispose() {
    _unregisterRefresher?.call();
    _groupPages.dispose();
    super.dispose();
  }
}

bool _isGroupNamespace(ContentRoute? route) =>
    route?.destination is GroupDestination;

class _MainContentBody extends StatelessWidget {
  const _MainContentBody({
    super.key,
    required this.layout,
    required this.state,
    required this.registry,
    required this.groupPages,
    required this.groupPagesPort,
    required this.aboutPageKey,
    required this.dashboardPageKey,
    required this.reviewPageKey,
    this.sheetUnderlay,
    this.sheetEntry,
    this.sheetCovering,
  });

  final ShellLayout layout;
  final _MainContentSnapshot state;
  final PluginRegistry registry;
  final GroupPagesCoordinator groupPages;
  final GroupPagesPort groupPagesPort;
  final GlobalKey<ForumAboutPageState> aboutPageKey;
  final GlobalKey<DashboardHostState> dashboardPageKey;
  final GlobalKey<ReviewHostState> reviewPageKey;
  final Widget? sheetUnderlay;
  final Object? sheetEntry;
  final ValueNotifier<bool>? sheetCovering;

  @override
  Widget build(BuildContext context) => DPageHeaderHost.exclude(
    excluding: ForumTabScope.panelOf(context) == ForumPanel.secondary,
    child: Builder(builder: _buildPanel),
  );

  Widget _buildPanel(BuildContext context) {
    final theme = Theme.of(context);
    final panelScoped = ForumTabScope.panelOf(context) != null;
    final forumTabsEnabled =
        ShellScope.read(context).forumTabsEnabled && !panelScoped;

    final route = state.route;
    if (route == null) {
      return ColoredBox(
        color: ForumWindowBackground.surfaceColor(context, theme.shell.content),
      );
    }
    final pluginContent = registry.content(context, route);
    final presentation = route.destination is FeedDestination
        ? null
        : MobilePresentationScope.maybeOf(context);
    final pluginOwnsChrome =
        presentation?.ownsChrome(route) ??
        registry.ownsContentChrome(context, route);
    final sourceRoute = state.sourceRoute;
    if (pluginContent == null &&
        !pluginOwnsChrome &&
        sourceRoute != null &&
        (!sourceRoute.isMessages || state.isConnected)) {
      return Material(
        type:
            context.isTouch &&
                !ForumWindowBackground.isContinuous(context) &&
                !ForumWindowBackground.hasMobileSurface(context)
            ? MaterialType.canvas
            : MaterialType.transparency,
        color:
            context.isTouch &&
                !ForumWindowBackground.isContinuous(context) &&
                !ForumWindowBackground.hasMobileSurface(context)
            ? theme.shell.content
            : null,
        child: SafeArea(
          left: false,
          bottom: !ShellScope.read(context).mobileNavigationEnabled,
          child: Column(
            children: [
              Expanded(
                child: _TopicInboxWorkspace(
                  key: ValueKey(state.siteUrl),
                  layout: layout,
                  state: state,
                  sourceRoute: sourceRoute,
                  registry: registry,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final pageContract = ContentPageContract.resolve(route);
    final pageHeader = pageContract.headerFor(
      hasSite: state.siteUrl != null,
      connected: state.isConnected,
      touch: context.isTouch,
      canPop: state.canPop,
      mobileNavigation: ShellScope.read(context).mobileNavigationEnabled,
      nativeTitleBar: ShellTitleBar.isSupported && !layout.isCompact,
      pluginOwnsChrome: pluginOwnsChrome,
      pluginPageTitle: pluginContent == null
          ? null
          : registry.ownsContentPageTitle(context, route),
    );
    final usesTopicToolbar =
        !layout.isCompact &&
        !pluginOwnsChrome &&
        pluginContent == null &&
        !state.canPop &&
        route.categoryId == null &&
        registry.contentHeaderLeading(context, route) == null &&
        registry.contentHeaderTitleTrailing(context, route) == null &&
        registry.contentHeaderTitleAction(context, route) == null &&
        TopicListMode.fromRoute(route) != null;
    final topicListActions = usesTopicToolbar
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...registry.contentHeaderActions(context, route),
              if (state.siteUrl != null)
                ...registry.topicListHeaderActions(
                  context,
                  state.siteUrl!,
                  route,
                ),
              _TopicCreateAction(
                controller: ShellScope.read(context),
                compact: ShellTitleBar.isSupported,
                leadingPadding: false,
              ),
            ],
          )
        : null;
    final Key contentKey;
    if (groupPages.childIdentity case final childIdentity?) {
      contentKey = ValueKey<GroupPagesChildIdentity>(childIdentity);
    } else if (route.isMessages && pluginContent == null && !pluginOwnsChrome) {
      // Folder changes must retain focus in the shared message navigation.
      contentKey = ValueKey((state.siteUrl, state.activeTabId, 'messages'));
    } else {
      contentKey = ValueKey<(String?, String?, String, int?)>((
        state.siteUrl,
        state.activeTabId,
        route.id,
        route.postNumber,
      ));
    }

    final page = Material(
      type:
          context.isTouch &&
              !ForumWindowBackground.isContinuous(context) &&
              !ForumWindowBackground.hasMobileSurface(context)
          ? MaterialType.canvas
          : MaterialType.transparency,
      color:
          context.isTouch &&
              !ForumWindowBackground.isContinuous(context) &&
              !ForumWindowBackground.hasMobileSurface(context)
          ? theme.shell.content
          : null,
      child: SafeArea(
        left: false,
        bottom: !ShellScope.read(context).mobileNavigationEnabled,
        child: DPageSurface(
          border: false,
          borderRadius: WorkspacePanelCorner.borderRadiusOf(context),
          backgroundColor: ForumWindowBackground.panelColor(context),
          depth: DSurfaceDepth.rim,
          identity: contentKey,
          hideHeaderOnScroll: route.isTopic,
          framed: !context.isTouch && !panelScoped,
          limitContentSize: ContentSettingsScope.limitContentSizeOf(context),
          tabs: forumTabsEnabled ? const TopicPanelTabs() : null,
          header:
              pageHeader != PageHeader.none &&
                  !(usesTopicToolbar && ShellTitleBar.isSupported)
              ? _ContentHeader(
                  layout: layout,
                  route: route,
                  siteUrl: state.siteUrl,
                  canPop: state.canPop,
                  showCreateTopicAction:
                      context.isTouch &&
                      pluginContent == null &&
                      !usesTopicToolbar &&
                      !ShellScope.read(context).mobileNavigationEnabled,
                  searchOnly:
                      usesTopicToolbar || pageHeader == PageHeader.searchOnly,
                  isConnected: state.isConnected,
                  registry: registry,
                  groupPages: groupPages,
                )
              : null,
          child: KeyedSubtree(
            key: contentKey,
            child: _ContentViewport(
              layout: layout,
              route: route,
              siteUrl: state.siteUrl,
              isConnected: state.isConnected,
              canReply: state.canReply,
              bookmarkBusy: state.bookmarkBusy,
              registry: registry,
              pluginContent: pluginContent,
              categoryFeed: state.categoryFeed,
              groupPages: groupPages,
              groupPagesPort: groupPagesPort,
              aboutPageKey: aboutPageKey,
              dashboardPageKey: dashboardPageKey,
              reviewPageKey: reviewPageKey,
              topicListActions: topicListActions,
            ),
          ),
        ),
      ),
    );
    if ((presentation?.usesSheet(route) ??
            (route.isTopic || registry.usesMobilePageSheet(context, route))) &&
        sourceRoute == null &&
        ShellScope.read(context).mobileNavigationEnabled) {
      final controller = ShellScope.read(context);
      final currentEntry = controller.mobileNavigation.entryId;
      final entry = sheetEntry ?? currentEntry;
      // A panel root has no page to rebuild: it draws itself live behind
      // its sheets.
      DHistoryPagePreview? rebuildPrevious(Object previous) =>
          controller.mobileNavigation.adjacentVisit(previous)?.location == null
          ? null
          : buildMobileHistoryPreview(
              context,
              shell: controller,
              registry: registry,
              entry: previous,
              panelLabel: null,
            );
      return _MobilePageSheet(
        route: route,
        entry: entry,
        viewportKey: ValueKey((
          route.isTopic ? 'mobile-topic-sheet' : 'mobile-plugin-page-sheet',
          entry,
        )),
        reader: page,
        covering: sheetCovering,
        underlay:
            sheetUnderlay ??
            (entry == currentEntry
                ? DHistoryTransition.previousPageUnderlayOf(
                    context,
                    rebuild: rebuildPrevious,
                  )
                : null),
      );
    }
    if (!route.isTopic || sourceRoute == null) return page;
    // A panel reader replaces its list on screen, but the tab still holds that
    // list, so the reader keeps its topic sequence. The shortcuts sit above
    // the per-topic subtree so a held sequence key survives the topic change.
    return ReadingShortcuts(
      sequenceContext: (state.siteUrl, state.activeTabId, route),
      commands: {
        ReadingCommand.openNextTopic: () =>
            openAdjacentTopic(context, next: true, fromKeyboard: true),
        ReadingCommand.openPreviousTopic: () =>
            openAdjacentTopic(context, next: false, fromKeyboard: true),
      },
      child: page,
    );
  }
}

/// The list owns a stable subtree, including when a small window shows only
/// the reader. Opening a topic must not dispose its scroll or paging state.
class _TopicInboxWorkspace extends StatefulWidget {
  const _TopicInboxWorkspace({
    super.key,
    required this.layout,
    required this.state,
    required this.sourceRoute,
    required this.registry,
  });

  final ShellLayout layout;
  final _MainContentSnapshot state;
  final ContentRoute sourceRoute;
  final PluginRegistry registry;

  @override
  State<_TopicInboxWorkspace> createState() => _TopicInboxWorkspaceState();
}

class _TopicInboxWorkspaceState extends State<_TopicInboxWorkspace> {
  final _listPaneKey = GlobalKey();
  // A pane resize re-runs the workspace's layout builder at a new width. Each
  // pane is retained, in a [Builder] that holds its own inherited dependencies,
  // until something other than the live width selects a new one: the widget's
  // configuration or the layout decisions in [_paneInputs].
  Object? _paneInputs;
  Widget? _listPane;
  Widget? _readerPane;

  void _dropRetainedPanes() {
    _paneInputs = null;
    _listPane = null;
    _readerPane = null;
  }

  @override
  void didUpdateWidget(_TopicInboxWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_keepsListPane(oldWidget)) {
      _readerPane = null;
    } else {
      _dropRetainedPanes();
    }
  }

  /// A phone keeps its list beneath the topics opened from it. A change that
  /// only the reader reads leaves the list pane, and its rows, as they were.
  bool _keepsListPane(_TopicInboxWorkspace oldWidget) {
    final before = oldWidget.state;
    final after = widget.state;
    return ShellScope.read(context).mobileNavigationEnabled &&
        oldWidget.layout == widget.layout &&
        identical(oldWidget.registry, widget.registry) &&
        identical(oldWidget.sourceRoute, widget.sourceRoute) &&
        before.siteUrl == after.siteUrl &&
        before.activeTabId == after.activeTabId &&
        before.isConnected == after.isConnected;
  }

  final _listWidth = PanelWidthController(
    initialWidth: 325 + workspacePanelGap,
    // ResizablePane includes the gutter in its width.
    minimumWidth: 320 + workspacePanelGap,
  );

  @override
  void dispose() {
    _listWidth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReadingShortcuts(
    sequenceContext: (
      widget.state.siteUrl,
      widget.state.activeTabId,
      widget.state.route,
    ),
    commands: {
      ReadingCommand.openNextTopic: () =>
          openAdjacentTopic(context, next: true, fromKeyboard: true),
      ReadingCommand.openPreviousTopic: () =>
          openAdjacentTopic(context, next: false, fromKeyboard: true),
    },
    child: _buildWorkspace(context),
  );

  Widget _buildWorkspace(
    BuildContext context,
  ) => ValueListenableBuilder<double>(
    valueListenable: _listWidth,
    builder: (context, _, _) => DLayoutSelector<double>(
      select: (context, constraints) => constraints.maxWidth,
      builder: (context, width) {
        final controller = ShellScope.read(context);
        final layout = widget.layout;
        final state = widget.state;
        final sourceRoute = widget.sourceRoute;
        final registry = widget.registry;
        final topicOpen = state.route!.isTopic;
        final preferences = TopicPresentationPreferences.maybeControllerOf(
          context,
        );
        final wantsSplit = preferences?.preference != TopicPresentation.merged;
        final minimumTopicWidth = context.isTouch
            ? 520.0
            : TopicPresentationController.minimumReaderWidth;
        final split =
            !controller.mobileNavigationEnabled &&
            ForumTabScope.panelOf(context) == null &&
            topicOpen &&
            wantsSplit &&
            width >=
                (context.isTouch
                    ? 880
                    : _listWidth.minimumWidth + minimumTopicWidth);
        if (ForumTabScope.panelOf(context) == null) {
          controller.topicPanelsVisible = split;
        }
        final mobileSheet = controller.mobileNavigationEnabled && !split;
        final maximumListWidth = (width - minimumTopicWidth).clamp(
          _listWidth.minimumWidth,
          _listWidth.maximumWidth,
        );
        final listWidth = split
            ? _listWidth.effectiveWidth(maximum: maximumListWidth)
            : width;
        final buttonFontSize = DButton.fontSizeFor(DButtonSize.regular);
        final buttonTextScale =
            MediaQuery.textScalerOf(context).scale(buttonFontSize) /
            buttonFontSize;
        final listHidden = topicOpen && !split && !mobileSheet;
        // Touch screens draw no panel tabs.
        final listTabs =
            !context.isTouch &&
            ForumTabScope.panelOf(context) == null &&
            (!topicOpen || split);
        final paneInputs = (
          split,
          mobileSheet,
          maximumListWidth,
          context.isTouch && listWidth >= 440 * buttonTextScale,
          listHidden,
          listTabs,
          controller.mobileNavigationEnabled,
          controller.currentAccountIdentity,
        );
        if (_paneInputs != paneInputs) {
          _dropRetainedPanes();
          _paneInputs = paneInputs;
        }
        final listPane = _TopicListWidth(
          width: listWidth,
          child: _listPane ??= Builder(
            builder: (context) {
              final messages = sourceRoute.isMessages;
              final createAction = messages
                  ? const MessageCreateButton(showLabel: true)
                  : _TopicCreateAction(
                      controller: controller,
                      compact: true,
                      fromList: true,
                      leadingPadding: false,
                    );
              Widget buildHeading(BuildContext context, Widget? navigation) =>
                  Row(
                    key: const ValueKey('topic-list-heading'),
                    children: [
                      Expanded(
                        child: _TopicListHeadingTitle(
                          siteUrl: state.siteUrl,
                          categoryId: sourceRoute.categoryId,
                          pageTitle: sourceRoute.title,
                        ),
                      ),
                    ],
                  );
              final headingActionChildren = [
                ...registry.contentHeaderActions(context, sourceRoute),
                if (state.siteUrl != null && !messages)
                  ...registry.topicListHeaderActions(
                    context,
                    state.siteUrl!,
                    sourceRoute,
                  ),
                if (state.siteUrl != null &&
                    !messages &&
                    !controller.mobileNavigationEnabled)
                  _HalfTopicListWidth(
                    child: TopicListFilterMenu(
                      key: ValueKey((state.siteUrl, sourceRoute.id)),
                      siteUrl: state.siteUrl!,
                      query: controller.topicListFilterEditorQuery(sourceRoute),
                    ),
                  ),
              ];
              // An empty trailing slot would still be spaced from the controls
              // before it, holding the last of them off the edge.
              final headingActions = headingActionChildren.isEmpty
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: headingActionChildren,
                    );

              return ResizablePane(
                key: _listPaneKey,
                controller: _listWidth,
                resizeEnabled: split,
                edge: ResizablePaneEdge.trailing,
                resizeKey: 'inbox-list',
                semanticsLabel: messages
                    ? context.l10n.resizeMessageList
                    : context.l10n.resizeTopicList,
                maximumWidth: maximumListWidth,
                // The resize handle owns the list/reader boundary. When the
                // list fills the reader, the shell or composer owns its edge.
                dividerWidth: 1,
                gap: context.isTouch ? 0 : workspacePanelGap,
                child: _RetainedTopicListPane(
                  key: ValueKey((
                    state.siteUrl,
                    controller.currentAccountIdentity,
                    state.activeTabId,
                  )),
                  hidden: listHidden,
                  child: DPageSurface(
                    border: false,
                    borderRadius: WorkspacePanelCorner.borderRadiusOf(
                      context,
                      atRightEdge:
                          !split ||
                          Directionality.of(context) == TextDirection.rtl,
                    ),
                    backgroundColor: ForumWindowBackground.panelColor(context),
                    // A phone's list sits on the mobile panel fill.
                    scrollBackdrop: controller.mobileNavigationEnabled
                        ? ForumWindowBackground.panelColor(context)
                        : null,
                    depth: DSurfaceDepth.rim,
                    framed:
                        !context.isTouch &&
                        ForumTabScope.panelOf(context) == null,
                    limitContentSize: ContentSettingsScope.limitContentSizeOf(
                      context,
                    ),
                    tabs: listTabs ? const TopicPanelTabs() : null,
                    footer:
                        (controller.mobileNavigationEnabled || !context.isTouch)
                        ? null
                        : ForumTabSelector<bool>(
                            select: (shell, tab) {
                              final instance = shell.currentInstance;
                              final canCreate = messages
                                  ? instance?.isConnected == true &&
                                        instance
                                                ?.user
                                                ?.canSendPrivateMessages ==
                                            true
                                  : tab.canCreateTopicFromList;
                              final canWatchCategory =
                                  context.isTouch &&
                                  instance?.isConnected == true &&
                                  state.siteUrl != null &&
                                  sourceRoute.categoryId != null;
                              return canCreate || canWatchCategory;
                            },
                            builder: (context, hasLeading, _) =>
                                TopicListBottomBar(
                                  leading: !hasLeading
                                      ? null
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Flexible(child: createAction),
                                            if (context.isTouch &&
                                                state.isConnected &&
                                                state.siteUrl != null &&
                                                sourceRoute.categoryId !=
                                                    null) ...[
                                              const SizedBox(
                                                width: DSpacing.sm,
                                              ),
                                              CategoryNotificationLevelButton(
                                                siteUrl: state.siteUrl!,
                                                categoryId:
                                                    sourceRoute.categoryId!,
                                                showLabel:
                                                    listWidth >=
                                                    440 * buttonTextScale,
                                              ),
                                            ],
                                          ],
                                        ),
                                ),
                          ),
                    child: _FeedBackedContent(
                      route: sourceRoute,
                      inbox: true,
                      keepTopicOpen: split,
                      topicListActions: headingActions,
                      topicListHeadingBuilder: buildHeading,
                    ),
                  ),
                ),
              );
            },
          ),
        );
        final readerPane = !topicOpen
            ? null
            : _readerPane ??= Builder(
                builder: (context) => DPageSurface(
                  border: false,
                  borderRadius: WorkspacePanelCorner.borderRadiusOf(
                    context,
                    atRightEdge:
                        !split ||
                        Directionality.of(context) == TextDirection.ltr,
                  ),
                  backgroundColor: ForumWindowBackground.panelColor(context),
                  depth: DSurfaceDepth.rim,
                  framed:
                      !context.isTouch &&
                      ForumTabScope.panelOf(context) == null,
                  limitContentSize: ContentSettingsScope.limitContentSizeOf(
                    context,
                  ),
                  tabs: ForumTabScope.panelOf(context) == null
                      ? const TopicPanelTabs()
                      : null,
                  child: DesktopTopicPage(
                    sourceListVisible: split,
                    child: TopicReaderOutlet(
                      route: state.route!,
                      registry: registry,
                      ordinary: TopicView(
                        key: ValueKey(state.route!.topicId),
                        inbox: true,
                        keepTopicListOpen: split,
                        route: state.route!,
                        canReturnToSidebar: layout.isCompact,
                        canReply: state.canReply,
                        bookmarkBusy: state.bookmarkBusy,
                        isConnected: state.isConnected,
                        registry: registry,
                      ),
                    ),
                  ),
                ),
              );
        final retainedMobileSource =
            mobileSheet && Theme.of(context).platform == TargetPlatform.android;
        if (retainedMobileSource || mobileSheet && readerPane != null) {
          final entry = controller.mobileNavigation.entryId;
          final panelColor = ForumWindowBackground.panelColor(context);
          return _MobilePageSheet(
            route: state.route!,
            entry: entry,
            viewportKey: retainedMobileSource
                ? const ValueKey('mobile-topic-source-slot')
                : ValueKey(('mobile-topic-sheet', entry)),
            readerKey: retainedMobileSource
                ? ValueKey(('mobile-topic-reader', entry))
                : null,
            reader: readerPane,
            opaqueUnderlayCard:
                retainedMobileSource &&
                readerPane != null &&
                panelColor?.a == 1,
            underlay: retainedMobileSource
                ? DCard(
                    border: false,
                    spacing: 0,
                    borderRadius: readerPane == null
                        ? BorderRadius.zero
                        : DSheetViewport.pageBorderRadius(context),
                    backgroundColor: readerPane == null
                        ? Colors.transparent
                        : panelColor,
                    depth: readerPane == null ? null : DSurfaceDepth.panel,
                    clipBehavior: readerPane == null
                        ? Clip.none
                        : Clip.antiAlias,
                    child: Expanded(child: listPane),
                  )
                : DPageSurface(
                    border: false,
                    borderRadius: DSheetViewport.pageBorderRadius(context),
                    backgroundColor: panelColor,
                    depth: DSurfaceDepth.panel,
                    child: listPane,
                  ),
          );
        }
        return Stack(
          children: [
            PositionedDirectional(
              key: const ValueKey('inbox-topic-list-pane'),
              start: 0,
              top: 0,
              bottom: 0,
              width: listWidth,
              child: listPane,
            ),
            if (readerPane != null)
              PositionedDirectional(
                key: const ValueKey('inbox-topic-reader-pane'),
                start: split ? listWidth : 0,
                end: 0,
                top: 0,
                bottom: 0,
                child: readerPane,
              ),
          ],
        );
      },
    ),
  );
}

/// The list pane's live width, so a retained pane can follow it without
/// rebuilding.
class _TopicListWidth extends InheritedWidget {
  const _TopicListWidth({required this.width, required super.child});

  final double width;

  @override
  bool updateShouldNotify(_TopicListWidth oldWidget) =>
      width != oldWidget.width;
}

class _HalfTopicListWidth extends StatelessWidget {
  const _HalfTopicListWidth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth:
          context.dependOnInheritedWidgetOfExactType<_TopicListWidth>()!.width /
          2,
    ),
    child: child,
  );
}

/// Retains the hidden source list without reflowing it when the editor opens.
class _RetainedTopicListPane extends StatefulWidget {
  const _RetainedTopicListPane({
    super.key,
    required this.hidden,
    required this.child,
  });

  final bool hidden;
  final Widget child;

  @override
  State<_RetainedTopicListPane> createState() => _RetainedTopicListPaneState();
}

class _RetainedTopicListPaneState extends State<_RetainedTopicListPane> {
  Size? _visibleSize;
  Widget? _visibleChild;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Theme.of(context);
    MediaQuery.textScalerOf(context);
    DDirection.of(context);
    _visibleChild = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (!widget.hidden || _visibleChild == null) {
        _visibleSize = constraints.biggest;
        _visibleChild = widget.child;
      }
      return Offstage(
        offstage: widget.hidden,
        child: ExcludeFocus(
          excluding: widget.hidden,
          child: TickerMode(
            enabled: !widget.hidden,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: _visibleSize!.width,
              maxWidth: _visibleSize!.width,
              minHeight: _visibleSize!.height,
              maxHeight: _visibleSize!.height,
              child: _visibleChild,
            ),
          ),
        ),
      );
    },
  );
}

class _ContentViewport extends StatelessWidget {
  const _ContentViewport({
    required this.layout,
    required this.route,
    required this.siteUrl,
    required this.isConnected,
    required this.canReply,
    required this.bookmarkBusy,
    required this.registry,
    required this.pluginContent,
    required this.categoryFeed,
    required this.groupPages,
    required this.groupPagesPort,
    required this.aboutPageKey,
    required this.dashboardPageKey,
    required this.reviewPageKey,
    this.topicListActions,
  });

  final ShellLayout layout;
  final ContentRoute route;
  final String? siteUrl;
  final bool isConnected;
  final bool canReply;
  final bool bookmarkBusy;
  final PluginRegistry registry;
  final Widget? pluginContent;
  final CategoryFeed? categoryFeed;
  final GroupPagesCoordinator groupPages;
  final GroupPagesPort groupPagesPort;
  final GlobalKey<ForumAboutPageState> aboutPageKey;
  final GlobalKey<DashboardHostState> dashboardPageKey;
  final GlobalKey<ReviewHostState> reviewPageKey;
  final Widget? topicListActions;

  @override
  Widget build(BuildContext context) {
    final fallback =
        pluginContent ??
        _FeedBackedContent(route: route, topicListActions: topicListActions);
    final site = siteUrl;
    return switch (route.destination) {
      TopicDestination() => DesktopTopicPage(
        child: TopicReaderOutlet(
          route: route,
          registry: registry,
          ordinary: TopicView(
            inbox: true,
            canReturnToSidebar: layout.isCompact,
            route: route,
            canReply: canReply,
            bookmarkBusy: bookmarkBusy,
            isConnected: isConnected,
            registry: registry,
          ),
        ),
      ),
      MessagesDestination() when !isConnected =>
        const _SignedOutMessagesState(),
      PageDestination(:final page, :final username, :final reviewableId) =>
        site == null
            ? fallback
            : switch (page) {
                CorePage.dashboard => DashboardHost(
                  key: dashboardPageKey,
                  siteUrl: site,
                ),
                CorePage.review => ReviewHost(
                  key: reviewPageKey,
                  siteUrl: site,
                  reviewableId: reviewableId,
                ),
                CorePage.drafts => DraftListView(siteUrl: site),
                CorePage.summary => UserSummaryView(siteUrl: site),
                CorePage.bookmarks =>
                  isConnected
                      ? BookmarkSection(
                          siteUrl: site,
                          onOpened: () {},
                          page: true,
                        )
                      : fallback,
                CorePage.appearance => ForumSettingsPage(siteUrl: site),
                CorePage.forumAbout => ForumAboutHost(
                  siteUrl: site,
                  pageKey: aboutPageKey,
                ),
                CorePage.preferences => PreferencesPage(siteUrl: site),
                CorePage.activity => UserActivityView(
                  key: ObjectKey(route),
                  siteUrl: site,
                  username: username,
                  title: route.title,
                ),
                CorePage.profile => UserProfilePage(
                  key: ObjectKey(route),
                  siteUrl: site,
                  username: username!,
                  title: route.title,
                ),
                CorePage.users => UsersDirectoryHost(siteUrl: site),
                CorePage.categories =>
                  categoryFeed == null
                      ? fallback
                      : CategoriesPage(siteUrl: site, feed: categoryFeed!),
                CorePage.tags => TagsPage(siteUrl: site),
                CorePage.search => const ForumSearch.page(),
              },
      BadgeDestination(:final route) =>
        site == null ? fallback : BadgesHost(siteUrl: site, route: route),
      GroupDestination() =>
        site == null || !groupPages.page.isOwned
            ? fallback
            : GroupPagesHost(
                coordinator: groupPages,
                port: groupPagesPort,
                registry: registry,
              ),
      FeedDestination() ||
      MessagesDestination() ||
      ExtensionDestination() => fallback,
    };
  }
}

class _FeedBackedContent extends StatelessWidget {
  const _FeedBackedContent({
    required this.route,
    this.topicListActions,
    this.topicListHeadingBuilder,
    this.inbox = false,
    this.keepTopicOpen = false,
  });

  final ContentRoute route;
  final Widget? topicListActions;
  final TopicListHeadingBuilder? topicListHeadingBuilder;
  final bool inbox;
  final bool keepTopicOpen;

  @override
  Widget build(BuildContext context) {
    final controller = ShellScope.read(context);
    // Every page a feed appends publishes a new feed. The navigation above
    // the list depends only on the route, so it stays outside the selector
    // instead of rebuilding its tabs, filters and tooltips with each page.
    final content = _TopicFeedSelector<TopicFeed?>(
      controller: controller,
      select: (controller, tab) => tab.currentFeed,
      builder: (context, feed, _) {
        if (route.isMessages) {
          return MessageInboxPage(
            feed: feed ?? const TopicFeed(),
            actions: topicListActions,
            keepTopicOpen: keepTopicOpen,
          );
        }
        if (feed == null && route.feedPath == null && !route.isTopicList) {
          return const _ContentNotFound();
        }
        // Forum settings and tab hydration can resolve the route before its
        // first feed request starts. A missing feed is still loading here.
        return TopicListView(
          feed: feed ?? const TopicFeed.loading(),
          inbox: inbox,
        );
      },
    );
    if (TopicListMode.fromRoute(route) != null || route.isTopicListFilter) {
      return TopicListNavigation(
        keepTopicOpen: keepTopicOpen,
        trailing: topicListActions,
        headingBuilder: topicListHeadingBuilder,
        child: content,
      );
    }
    return content;
  }
}

class _ContentHeader extends StatelessWidget {
  const _ContentHeader({
    required this.layout,
    required this.route,
    required this.siteUrl,
    required this.canPop,
    required this.showCreateTopicAction,
    required this.isConnected,
    required this.registry,
    required this.groupPages,
    this.searchOnly = false,
  });

  final ShellLayout layout;
  final ContentRoute route;
  final String? siteUrl;
  final bool canPop;
  final bool showCreateTopicAction;
  final bool isConnected;
  final PluginRegistry registry;
  final GroupPagesCoordinator groupPages;
  final bool searchOnly;

  static const _searchSlotKey = ValueKey('content-header-search-slot');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ShellScope.read(context);
    final contentHeader = registry.contentHeaderActions(context, route);
    final contentHeaderLeading = registry.contentHeaderLeading(context, route);
    final contentHeaderTitleTrailing = registry.contentHeaderTitleTrailing(
      context,
      route,
    );
    final contentHeaderTitleAction = registry.contentHeaderTitleAction(
      context,
      route,
    );
    final groupBackIntent = groupPages.page.isOwned
        ? groupPages.backIntent(
            canReturnToSidebar:
                layout.isCompact && !controller.mobileNavigationEnabled,
          )
        : null;
    final showBack = groupBackIntent != null
        ? groupBackIntent != GroupPagesBackIntent.none
        : (!controller.mobileNavigationEnabled && layout.isCompact) || canPop;

    return Container(
      key: const ValueKey('content-header'),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final carriesSearch =
              !controller.mobileNavigationEnabled &&
              !ShellTitleBar.isSupported &&
              !(layout.isCompact && !isConnected);
          final showRouteIdentity =
              !searchOnly &&
              ((route.isMessages && isConnected) ||
                  !carriesSearch ||
                  constraints.maxWidth >= 620);
          final searchWidth = constraints.maxWidth >= 800 ? 360.0 : 260.0;
          // Only the plain title below stacks a second line. The groups count
          // keeps its line while it loads so the header does not jump.
          final stacksSubtitle =
              showRouteIdentity &&
              !(route.isMessages && isConnected) &&
              !(route.categoryId != null && siteUrl != null) &&
              contentHeaderTitleAction == null &&
              ((route.isGroups && siteUrl != null) || route.subtitle != null);

          final header = Row(
            children: [
              if (showBack)
                DButton.iconOnly(
                  size: contentHeaderTitleAction != null
                      ? DButtonSize.large
                      : DButtonSize.regular,
                  onPressed: () {
                    if (groupBackIntent != null) {
                      groupPages.handleBack(
                        canReturnToSidebar:
                            layout.isCompact &&
                            !controller.mobileNavigationEnabled,
                      );
                    } else {
                      controller.handleBack(
                        canReturnToSidebar: layout.isCompact,
                      );
                    }
                  },
                  icon: const DIcon(DIcons.arrowLeft),
                  tooltip: context.l10n.back,
                  variant: DButtonVariant.ghost,
                )
              else
                const SizedBox(width: 8),
              if (showRouteIdentity &&
                  (contentHeaderTitleAction == null ||
                      (route.categoryId != null && siteUrl != null)))
                if (contentHeaderLeading case final leading?)
                  Padding(
                    key: const ValueKey('content-header-leading'),
                    padding: const EdgeInsets.only(right: 8),
                    child: leading,
                  )
                else if (route.categoryId != null && siteUrl != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _CategoryHeaderIcon(
                      siteUrl: siteUrl!,
                      categoryId: route.categoryId!,
                      fallbackColor: route.color,
                      fallbackIcon: route.icon,
                    ),
                  )
                else if (route.color case final color?)
                  Container(
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: DIcon(
                      route.icon,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              if (showRouteIdentity)
                Expanded(
                  child: route.isMessages && isConnected
                      ? MessageInboxTitle(trailing: contentHeaderTitleTrailing)
                      : route.categoryId != null && siteUrl != null
                      ? _CategoryHeaderIdentity(
                          route: route,
                          siteUrl: siteUrl!,
                          trailing: contentHeaderTitleTrailing,
                          titleAction: contentHeaderTitleAction,
                        )
                      : contentHeaderTitleAction != null
                      ? Row(
                          children: [
                            Flexible(
                              child: DButton(
                                key: const ValueKey(
                                  'content-header-title-action',
                                ),
                                onPressed: contentHeaderTitleAction,
                                size: DButtonSize.large,
                                variant: DButtonVariant.ghost,
                                semanticLabel: context.l10n
                                    .openDetailsMaincontent(
                                      route.title.toString(),
                                    ),
                                icon: contentHeaderLeading == null
                                    ? DIcon(route.icon)
                                    : KeyedSubtree(
                                        key: const ValueKey(
                                          'content-header-leading',
                                        ),
                                        child: contentHeaderLeading,
                                      ),
                                label: Text(route.title),
                              ),
                            ),
                            ?contentHeaderTitleTrailing,
                          ],
                        )
                      : Semantics(
                          button: contentHeaderTitleAction != null,
                          label: contentHeaderTitleAction == null
                              ? null
                              : context.l10n.openDetailsMaincontent(
                                  route.title.toString(),
                                ),
                          child: DItem(
                            size: DItemSize.artwork,
                            key: contentHeaderTitleAction == null
                                ? null
                                : const ValueKey('content-header-title-action'),
                            onPressed: contentHeaderTitleAction,
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        fit: FlexFit.loose,
                                        child: route.isTopic && siteUrl != null
                                            ? TopicTitle(
                                                route.title,
                                                siteUrl: siteUrl!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              )
                                            : Text(
                                                route.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                      ),
                                      ?contentHeaderTitleTrailing,
                                    ],
                                  ),
                                  if (route.isGroups && siteUrl != null)
                                    _GroupsDirectoryCount(siteUrl: siteUrl!)
                                  else if (route.subtitle case final subtitle?)
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                )
              else if (carriesSearch)
                const Expanded(
                  key: _searchSlotKey,
                  child: ForumSearch(dense: true),
                ),
              if (carriesSearch &&
                  showRouteIdentity &&
                  constraints.maxWidth >= 620) ...[
                SizedBox(
                  key: _searchSlotKey,
                  width: searchWidth,
                  child: const ForumSearch(dense: true),
                ),
                const SizedBox(width: 4),
              ],
              if (!searchOnly) ...contentHeader,
              if (isConnected &&
                  siteUrl != null &&
                  route.categoryId != null &&
                  !route.isTopicListFilter)
                CategoryNotificationLevelButton(
                  siteUrl: siteUrl!,
                  categoryId: route.categoryId!,
                  quiet: true,
                ),
              if (ContentPageContract.resolve(route).allowsTopicCreation &&
                  showCreateTopicAction)
                _TopicCreateAction(controller: controller),
              if (!controller.mobileNavigationEnabled &&
                  ShellTitleBar.columnsCarryUserMenu) ...[
                ...registry.shellHeaderActions(
                  context,
                  surface: PluginHeaderSurface.content,
                  compact: layout.isCompact,
                  ringColor: theme.shell.content,
                ),
                UserMenuButton(
                  ringColor: theme.shell.content,
                  presentation: UserMenuPresentation.notifications,
                ),
              ],
            ],
          );
          return SizedBox(
            height: shellHeaderHeightFor(context, subtitle: stacksSubtitle),
            child: header,
          );
        },
      ),
    );
  }
}

class _TopicListHeadingTitle extends StatelessWidget {
  const _TopicListHeadingTitle({
    required this.siteUrl,
    required this.categoryId,
    required this.pageTitle,
  });

  final String? siteUrl;
  final int? categoryId;
  final String pageTitle;

  @override
  Widget build(BuildContext context) {
    Widget title(String name) => Text(
      name,
      key: const ValueKey('topic-list-title'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    final categoryId = this.categoryId;
    if (categoryId == null) {
      return ForumTabSelector<TopicListMode?>(
        select: (shell, tab) => tab.currentTopicListMode,
        builder: (context, mode, _) => title(
          mode == null
              ? pageTitle
              : context.l10n.topicsMaincontent(
                  (TopicFeedMenu.label(mode)).toString(),
                ),
        ),
      );
    }
    final siteUrl = this.siteUrl;
    if (siteUrl == null) return title(context.l10n.category);
    return ValueListenableBuilder<TopicCategory?>(
      valueListenable: ShellScope.read(
        context,
      ).categoryRef(siteUrl, categoryId),
      builder: (context, category, _) =>
          title(category?.name ?? context.l10n.category),
    );
  }
}

class _CategoryHeaderIcon extends StatelessWidget {
  const _CategoryHeaderIcon({
    required this.siteUrl,
    required this.categoryId,
    required this.fallbackColor,
    required this.fallbackIcon,
  });

  final String siteUrl;
  final int categoryId;
  final Color? fallbackColor;
  final DIconData fallbackIcon;

  @override
  Widget build(BuildContext context) => ShellSelector<TopicCategory?>(
    select: (controller) =>
        controller.categoryFor(categoryId, siteUrl: siteUrl),
    builder: (context, category, _) {
      if (category != null) {
        return CategoryIcon(
          key: const ValueKey('content-header-category-icon'),
          category: category,
          siteUrl: siteUrl,
          size: 18,
          squareSize: 12,
        );
      }
      final fallbackColor = this.fallbackColor;
      return fallbackColor == null
          ? DIcon(fallbackIcon, size: 18)
          : CategorySquare(color: fallbackColor, size: 12);
    },
  );
}

class _CategoryHeaderIdentity extends StatelessWidget {
  const _CategoryHeaderIdentity({
    required this.route,
    required this.siteUrl,
    required this.trailing,
    required this.titleAction,
  });

  final ContentRoute route;
  final String siteUrl;
  final Widget? trailing;
  final VoidCallback? titleAction;

  @override
  Widget build(BuildContext context) => ShellSelector<TopicCategory?>(
    select: (controller) {
      final category = controller.categoryFor(
        route.categoryId,
        siteUrl: siteUrl,
      );
      return controller.categoryFor(
        category?.parentCategoryId,
        siteUrl: siteUrl,
      );
    },
    builder: (context, parent, _) {
      if (parent == null) {
        return _CategoryHeaderTitle(
          route: route,
          trailing: trailing,
          titleAction: titleAction,
        );
      }

      final controller = ShellScope.read(context);
      final theme = Theme.of(context);
      return Row(
        children: [
          Flexible(
            child: LinkTarget(
              url: resolveSiteRootPath(siteUrl, '/c/${parent.id}'),
              title: parent.name,
              siteUrl: siteUrl,
              child: DItem(
                key: const ValueKey('content-header-parent-category'),
                fitContent: true,
                size: DItemSize.artwork,
                highlightOnInteraction: false,
                link: true,
                onPressed: () =>
                    controller.openCategory(parent, siteUrl: siteUrl),
                semanticLabel: context.l10n.parentCategory(
                  parent.name.toString(),
                ),
                children: [
                  ExcludeSemantics(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CategoryIcon(
                          key: const ValueKey(
                            'content-header-parent-category-icon',
                          ),
                          category: parent,
                          siteUrl: siteUrl,
                          size: 15,
                          squareSize: 10,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            parent.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        DIcon(
                          DIcons.chevronRight,
                          size: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            flex: 2,
            child: _CategoryHeaderTitle(
              route: route,
              trailing: trailing,
              titleAction: titleAction,
            ),
          ),
        ],
      );
    },
  );
}

class _CategoryHeaderTitle extends StatelessWidget {
  const _CategoryHeaderTitle({
    required this.route,
    required this.trailing,
    this.titleAction,
  });

  final ContentRoute route;
  final Widget? trailing;
  final VoidCallback? titleAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = Row(
      children: [
        Flexible(
          fit: FlexFit.loose,
          child: Text(
            route.title,
            key: const ValueKey('content-header-category-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        ?trailing,
      ],
    );
    if (titleAction == null) return title;

    return Semantics(
      button: true,
      label: context.l10n.openDetailsMaincontent(route.title.toString()),
      child: DItem(
        size: DItemSize.sm,
        key: const ValueKey('content-header-title-action'),
        onPressed: titleAction,
        children: [
          DItemContent(children: [title]),
        ],
      ),
    );
  }
}

class _GroupsDirectoryCount extends StatelessWidget {
  const _GroupsDirectoryCount({required this.siteUrl});

  final String siteUrl;

  @override
  Widget build(BuildContext context) {
    final groups = ShellScope.read(context).groups;
    return ListenableBuilder(
      listenable: groups,
      builder: (context, _) {
        final state = groups.presentedDirectoryState(siteUrl);
        if (state == null || !state.loaded) return const SizedBox.shrink();
        final count = state.totalRows;
        return Text(
          key: const ValueKey('groups-header-count'),
          count == 1
              ? context.l10n.message1Group
              : context.l10n.groupsMaincontent((count).toString()),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
      },
    );
  }
}

class _TopicCreateAction extends StatelessWidget {
  const _TopicCreateAction({
    required this.controller,
    this.compact = false,
    this.leadingPadding = true,
    this.fromList = false,
  });

  final ShellController controller;
  final bool compact;
  final bool leadingPadding;
  final bool fromList;

  @override
  Widget build(BuildContext context) => _TopicFeedSelector<bool>(
    controller: controller,
    select: (controller, tab) =>
        fromList ? tab.canCreateTopicFromList : tab.canCreateTopicHere,
    builder: (context, canCreateTopic, _) => canCreateTopic
        ? Padding(
            padding: EdgeInsets.only(left: leadingPadding ? 8 : 0),
            child: TopicCreateButton(
              compact: compact,
              onPressed: () => unawaited(
                fromList
                    ? controller.openNewTopicFromList()
                    : controller.openNewTopic(),
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}

class _TopicFeedSelector<T> extends StatefulWidget {
  const _TopicFeedSelector({
    required this.controller,
    required this.select,
    required this.builder,
    this.child,
  });

  final ShellController controller;
  final T Function(ShellController controller, ShellTabContext tab) select;
  final ValueWidgetBuilder<T> builder;
  final Widget? child;

  @override
  State<_TopicFeedSelector<T>> createState() => _TopicFeedSelectorState<T>();
}

class _TopicFeedSelectorState<T> extends State<_TopicFeedSelector<T>> {
  late T _value;
  String? _tabId;
  ContentRoute? _sourceRoute;

  T _read() => widget.select(widget.controller, _tab());

  ShellTabContext _tab() {
    final tab = _panelScoped
        ? widget.controller.tabContext(_tabId)
        : widget.controller.focusedTabContext;
    return _sourceRoute == null ? tab : tab.atContent(_sourceRoute!);
  }

  bool _panelScoped = false;

  @override
  void initState() {
    super.initState();
    widget.controller.topicFeeds.addListener(_select);
    widget.controller.topicReadChanges.addListener(_select);
    widget.controller.addListener(_select);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _panelScoped =
        context.getInheritedWidgetOfExactType<ForumTabScope>() != null;
    _tabId = ForumTabScope.idOf(context);
    _sourceRoute = ForumContentScope.routeOf(context);
    _value = _read();
  }

  @override
  void didUpdateWidget(_TopicFeedSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.topicFeeds.removeListener(_select);
      oldWidget.controller.topicReadChanges.removeListener(_select);
      oldWidget.controller.removeListener(_select);
      widget.controller.topicFeeds.addListener(_select);
      widget.controller.topicReadChanges.addListener(_select);
      widget.controller.addListener(_select);
    }
    _value = _read();
  }

  void _select() {
    final next = _read();
    if (next == _value) return;
    setState(() => _value = next);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _value, widget.child);

  @override
  void dispose() {
    widget.controller.topicFeeds.removeListener(_select);
    widget.controller.topicReadChanges.removeListener(_select);
    widget.controller.removeListener(_select);
    super.dispose();
  }
}

class _SignedOutMessagesState extends StatelessWidget {
  const _SignedOutMessagesState();

  @override
  Widget build(BuildContext context) =>
      ShellSelector<({bool connecting, String? error})>(
        select: (controller) =>
            (connecting: controller.connecting, error: controller.connectError),
        builder: (context, state, _) {
          final theme = Theme.of(context);
          final controller = ShellScope.read(context);

          return Center(
            child: SingleChildScrollView(
              child: DEmpty(
                children: [
                  DEmptyHeader(
                    children: [
                      const DEmptyMedia(
                        variant: DEmptyMediaVariant.icon,
                        child: DIcon(DIcons.lock),
                      ),
                      DEmptyTitle(context.l10n.signInToViewYourMessages),
                      DEmptyDescription(
                        context
                            .l10n
                            .privateMessagesAreTiedToYourForumAccountAndArenT,
                      ),
                    ],
                  ),
                  if (state.error case final error?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  DEmptyContent(
                    children: [
                      DButton(
                        key: const ValueKey('messages-sign-in'),
                        label: Text(context.l10n.signIn),
                        onPressed: () =>
                            unawaited(controller.connectCurrentInstance()),
                        icon: const DIcon(DIcons.user),
                        variant: DButtonVariant.primary,
                        loading: state.connecting,
                        loadingLabel: Text(context.l10n.signingIn),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
}

class _ContentNotFound extends StatelessWidget {
  const _ContentNotFound();

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              DEmptyTitle(context.l10n.notFound),
              DEmptyDescription(context.l10n.theRequestedPageCouldNotBeFound),
            ],
          ),
        ],
      ),
    ),
  );
}

class _MainContentSnapshot {
  const _MainContentSnapshot({
    required this.siteUrl,
    required this.activeTabId,
    required this.route,
    required this.sourceRoute,
    required this.previousRoute,
    required this.canPop,
    required this.canReply,
    required this.bookmarkBusy,
    required this.isConnected,
    required this.categoryFeed,
    required this.groupAccountIdentity,
    required this.groupSessionIdentity,
  });

  factory _MainContentSnapshot.from(
    ShellController controller,
    ShellTabContext tab,
  ) {
    return _MainContentSnapshot.forRoute(
      controller,
      tab,
      tab.currentContent,
      previousRoute: controller.mobileNavigationEnabled
          ? controller.mobileNavigation.previousLocation?.contentStack.last
          : null,
    );
  }

  factory _MainContentSnapshot.forRoute(
    ShellController controller,
    ShellTabContext tab,
    ContentRoute? route, {
    required ContentRoute? previousRoute,
  }) {
    final document = route == null ? null : tab.atContent(route);
    final source = document?.topicListContent;
    return _MainContentSnapshot(
      siteUrl: controller.currentInstance?.url,
      activeTabId: tab.activeTabId,
      route: route,
      sourceRoute:
          controller.mobileNavigationEnabled &&
              route?.isTopic == true &&
              (source == null ||
                  previousRoute?.sameDestinationAs(source) != true)
          ? null
          : source,
      previousRoute: previousRoute,
      canPop: document?.canPopContent ?? false,
      canReply: document?.canReplyHere ?? false,
      bookmarkBusy: switch ((
        controller.currentInstance?.url,
        document?.currentTopic,
      )) {
        (final siteUrl?, final topic?) => controller.bookmarkWriteInFlight(
          siteUrl: siteUrl,
          topicId: topic.id,
          targetType: BookmarkTargetType.topic,
          targetId: topic.id,
        ),
        _ => false,
      },
      isConnected: controller.currentInstance?.isConnected == true,
      categoryFeed: switch ((
        route?.destination,
        controller.currentInstance?.url,
      )) {
        (PageDestination(page: CorePage.categories), final siteUrl?) =>
          controller.categoryFeedFor(siteUrl),
        _ => null,
      },
      groupAccountIdentity: _isGroupNamespace(route)
          ? controller.currentAccountIdentity
          : null,
      groupSessionIdentity: controller.lifecycle
          .capture(controller.currentInstance?.url ?? '')
          .session,
    );
  }

  final String? siteUrl;
  final String? activeTabId;
  final ContentRoute? route;
  final ContentRoute? sourceRoute;
  final ContentRoute? previousRoute;
  final bool canPop;
  final bool canReply;
  final bool bookmarkBusy;
  final bool isConnected;
  final CategoryFeed? categoryFeed;
  final String? groupAccountIdentity;
  final Object groupSessionIdentity;

  @override
  bool operator ==(Object other) =>
      other is _MainContentSnapshot &&
      siteUrl == other.siteUrl &&
      activeTabId == other.activeTabId &&
      identical(route, other.route) &&
      identical(sourceRoute, other.sourceRoute) &&
      identical(previousRoute, other.previousRoute) &&
      canPop == other.canPop &&
      canReply == other.canReply &&
      bookmarkBusy == other.bookmarkBusy &&
      isConnected == other.isConnected &&
      identical(categoryFeed, other.categoryFeed) &&
      groupAccountIdentity == other.groupAccountIdentity &&
      identical(groupSessionIdentity, other.groupSessionIdentity);

  @override
  int get hashCode => Object.hash(
    siteUrl,
    activeTabId,
    identityHashCode(route),
    identityHashCode(sourceRoute),
    identityHashCode(previousRoute),
    canPop,
    canReply,
    bookmarkBusy,
    isConnected,
    identityHashCode(categoryFeed),
    groupAccountIdentity,
    identityHashCode(groupSessionIdentity),
  );
}
