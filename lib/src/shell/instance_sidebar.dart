import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/sidebar_section_store.dart';
import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../models/content_route.dart';
import '../models/discourse_instance.dart';
import '../models/group_route.dart';
import '../models/sidebar.dart';
import '../plugin_api/plugin_scope.dart';
import '../plugin_api/plugin_ui_scope.dart';
import '../plugin_api/site_plugin_api.dart';
import '../theme/app_theme.dart';
import 'adaptive_dialog_action.dart';
import 'avatar_image.dart';
import 'composer/presentation_scope.dart';
import 'emoji.dart';
import 'external_link.dart';
import 'forum_theme_surfaces.dart';
import 'instance_actions.dart';
import 'mobile_navigation.dart';
import 'open_link.dart';
import 'platform.dart';
import 'shell_controller.dart';
import 'shell_scope.dart';
import 'sidebar_taxonomy_editor.dart';
import 'site_url.dart';
import 'skeleton_fill.dart';

@immutable
final class _SidebarSnapshot {
  const _SidebarSnapshot({
    required this.siteUrl,
    required this.draftCount,
    required this.canCreateTopic,
    required this.sections,
    required this.navigationSections,
    required this.presentationToken,
    required this.navigationLoading,
  });

  final String? siteUrl;
  final int draftCount;
  final bool canCreateTopic;
  final List<SidebarSection> sections;
  final List<SidebarSection> navigationSections;
  final Object? presentationToken;
  final bool navigationLoading;

  @override
  bool operator ==(Object other) {
    if (other is! _SidebarSnapshot ||
        siteUrl != other.siteUrl ||
        draftCount != other.draftCount ||
        canCreateTopic != other.canCreateTopic ||
        !identical(presentationToken, other.presentationToken) ||
        navigationLoading != other.navigationLoading ||
        sections.length != other.sections.length ||
        navigationSections.length != other.navigationSections.length) {
      return false;
    }
    for (var index = 0; index < sections.length; index++) {
      if (!identical(sections[index], other.sections[index])) return false;
    }
    for (var index = 0; index < navigationSections.length; index++) {
      if (!identical(
        navigationSections[index],
        other.navigationSections[index],
      )) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    siteUrl,
    draftCount,
    canCreateTopic,
    identityHashCode(presentationToken),
    navigationLoading,
    Object.hashAll(sections.map(identityHashCode)),
    Object.hashAll(navigationSections.map(identityHashCode)),
  );
}

/// The destination the sidebar highlights. A row depends on its own id alone,
/// so a move redraws the row it leaves and the row it reaches.
class _SelectedDestination extends InheritedModel<String> {
  const _SelectedDestination({required this.id, required super.child});

  final String? id;

  static bool isSelected(BuildContext context, String destinationId) =>
      InheritedModel.inheritFrom<_SelectedDestination>(
        context,
        aspect: destinationId,
      )!.id ==
      destinationId;

  @override
  bool updateShouldNotify(_SelectedDestination oldWidget) => id != oldWidget.id;

  @override
  bool updateShouldNotifyDependent(
    _SelectedDestination oldWidget,
    Set<String> dependencies,
  ) => dependencies.contains(id) || dependencies.contains(oldWidget.id);
}

/// Everything the panel body reads from the plugin panels. A panel's
/// listenable also fires for each change to its tab's badge — Chat's fires for
/// every message in every followed channel — and only the tabs show that.
@immutable
final class _SidebarPanelShape {
  const _SidebarPanelShape(this.panels);

  final List<OwnedSidebarPanel> panels;

  static bool _sameShape(OwnedSidebarPanel a, OwnedSidebarPanel b) =>
      a.owner == b.owner &&
      listEquals(a.sectionOwners, b.sectionOwners) &&
      a.panel.label == b.panel.label &&
      a.panel.active == b.panel.active &&
      a.panel.selectedDestinationId == b.panel.selectedDestinationId &&
      (a.panel.mobileBuilder == null) == (b.panel.mobileBuilder == null) &&
      (a.panel.footerBuilder == null) == (b.panel.footerBuilder == null);

  @override
  bool operator ==(Object other) {
    if (other is! _SidebarPanelShape || other.panels.length != panels.length) {
      return false;
    }
    for (var index = 0; index < panels.length; index++) {
      if (!_sameShape(panels[index], other.panels[index])) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(panels.map((entry) => entry.owner));
}

/// What a plugin's sidebar panel contribution is read from.
Listenable _sidebarPanelChanges(BuildContext context) {
  final shell = ShellScope.read(context);
  return Listenable.merge([
    shell.accountActivity.totalsSelection(
      () => shell.currentTotals?.pluginCounters,
    ),
    ...PluginScope.of(context).registry.sidebarPanelListenables(context),
  ]);
}

/// The counts the core sections draw. The facade never announces totals, so
/// a row's own badge selector re-reads them when these rebuild the sections.
/// Unseen reviewables move with every flag on a forum and only the Review row
/// draws them, so that row follows them itself.
Object? _sidebarSectionCounts(ShellController shell) {
  final totals = shell.currentTotals;
  return (
    totals?.unreadPersonalMessages,
    totals?.topicTrackingSidebarCount,
    totals?.pluginCounters,
  );
}

/// What decides which panel a navigation returns the tabs to.
typedef _SidebarNavigation = ({
  String? siteUrl,
  String? tabId,
  String? contentId,
  PluginId? routedOwner,
});

const String _moreDestinationId = 'sidebar-more-destinations';
const String _lessDestinationId = 'sidebar-less-destinations';

SidebarDestination get _moreDestination => SidebarDestination(
  id: _moreDestinationId,
  label: appL10n.more,
  icon: DIcons.ellipsisVertical,
);

SidebarDestination get _lessDestination => SidebarDestination(
  id: _lessDestinationId,
  label: appL10n.less,
  icon: DIcons.chevronDown,
);

class MobileForumMenuSliver extends StatelessWidget {
  const MobileForumMenuSliver({
    super.key,
    required this.placeOf,
    required this.onNavigate,
  });

  final MobileTab Function(SidebarDestination) placeOf;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.of(context);
    final instance = shell.currentInstance;
    if (instance == null) return const SliverToBoxAdapter();
    final registry = PluginScope.of(context).registry;
    final site = instance.url;
    final taxonomy = [
      ?shell.categorySidebarSectionFor(site),
      ?shell.tagSidebarSectionFor(site),
    ];
    final selected = switch (shell.currentContent) {
      _ when shell.mobileNavigation.atRoot => null,
      null || ContentRoute(isTopic: true) => null,
      ContentRoute(isMessages: true) => 'messages',
      ContentRoute(groupRoute: != null) => 'groups',
      ContentRoute(isBadges: true) => 'badges',
      ContentRoute(isTopicListFilter: true) => shell.sidebarFilterDestinationId,
      final route => route.id,
    };

    Widget section(SidebarSection data) => _Section(
      key: ValueKey((site, data.id)),
      siteUrl: site,
      section: data,
      mobile: true,
      inSheet: true,
      store: shell.sidebarSections,
      isSelected: _SelectedDestination.isSelected,
      onNavigate: onNavigate,
      onSelect: (destination) {
        if (!shell.selectSidebarScopeDestination(destination)) {
          shell.selectMobileDestination(placeOf(destination), destination);
        }
      },
    );

    return _SelectedDestination(
      id: selected,
      child: SliverPadding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
        sliver: SliverMainAxisGroup(
          slivers: [
            ListenableBuilder(
              listenable: Listenable.merge(
                registry.communitySidebarListenables(context),
              ),
              builder: (context, _) => section(
                _places(
                  context,
                  instance,
                  registry.communitySidebarDestinations(context),
                ),
              ),
            ),
            _RestoredSidebarSections(
              siteUrl: site,
              sections: taxonomy,
              store: shell.sidebarSections,
              loading: shell.sidebarNavigationLoadingFor(site),
              child: SliverMainAxisGroup(
                slivers: [for (final data in taxonomy) section(data)],
              ),
            ),
            SliverToBoxAdapter(
              child: DItem(
                key: const ValueKey('mobile-forum-menu-shortcuts'),
                shape: DItemShape.menu,
                onPressed: () {
                  final destination = SidebarDestination(
                    id: CorePage.shortcuts.key,
                    label: context.l10n.shortcutsInstancesidebar,
                    icon: DNativeIcons.bolt,
                  );
                  onNavigate();
                  shell.selectMobileDestination(
                    placeOf(destination),
                    destination,
                  );
                },
                children: [
                  DItemMedia(
                    child: _forumMenuMark(
                      context,
                      const DIcon(DNativeIcons.bolt, size: 14),
                    ),
                  ),
                  DItemContent(
                    children: [
                      DItemTitle(
                        child: Text(context.l10n.shortcutsInstancesidebar),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  SidebarSection _places(
    BuildContext context,
    DiscourseInstance instance,
    List<SidebarDestination> plugins,
  ) {
    final community = instance.sections.first;
    final l10n = context.l10n;
    return SidebarSection(
      id: community.id,
      title: community.title,
      showHeader: false,
      collapsible: false,
      destinations: [
        ...community.destinations.where((item) => item.id != 'drafts'),
        for (final item in plugins)
          if (item.enabled &&
              item.mobileMenuPlacement == MobileMenuPlacement.primary)
            item,
      ],
      moreDestinations: [
        SidebarDestination(
          id: 'all-categories',
          label: l10n.categories,
          icon: DIcons.tag,
        ),
        ...community.moreDestinations.where((item) => item.id != 'admin'),
        if (instance.isConnected)
          SidebarDestination(
            id: 'user-bookmarks',
            label: l10n.bookmarks,
            icon: DIcons.bookmark,
          ),
        for (final item in plugins)
          if (item.enabled &&
              item.mobileMenuPlacement == MobileMenuPlacement.more)
            item,
        SidebarDestination(
          id: 'appearance',
          label: l10n.settings,
          icon: DIcons.gear,
        ),
        if (instance.isConnected)
          SidebarDestination(
            id: 'preferences',
            label: l10n.preferences,
            icon: DNativeIcons.sliders,
          ),
        if (instance.user?.staff == true) SidebarDestination.dashboard(),
      ],
    );
  }
}

class InstanceSidebar extends StatelessWidget {
  const InstanceSidebar({
    super.key,
    this.sectionStore,
    this.mobile = false,
    this.panelOwner,
    this.onNavigate,
    this.mobilePlaceOf,
    this.communityHeaderLeadingInset = 0,
    this.footer,
  });

  final SidebarSectionStore? sectionStore;

  /// Mobile panel roots use the dock; the drawer includes forum identity.
  final bool mobile;
  final String? panelOwner;
  final VoidCallback? onNavigate;

  /// The phone bar's place for a forum destination chosen in the drawer. The
  /// bar says which places a site offers; without it, pages open under Topics.
  final MobileTab Function(SidebarDestination destination)? mobilePlaceOf;

  // Window buttons only overlap the community header, above the navigation.
  final double communityHeaderLeadingInset;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    // Desktop navigation sits on the window ground beside the rail, so it
    // paints no surface of its own and cannot carry the darker sidebar
    // palette, whose foreground is only legible over that palette's surface.
    final navigation = _navigation(context);
    return mobile ? ForumSidebarTheme(child: navigation) : navigation;
  }

  String? _selectedDestinationId(ShellController controller) {
    // A mobile root must not highlight a retained, hidden document.
    if (mobile &&
        (!controller.mobileNavigationEnabled ||
            controller.mobileNavigation.atRoot)) {
      return null;
    }
    final currentContent = controller.currentContent;
    // The focused document owns the highlighted sidebar destination.
    var selectedDestinationId = controller.topicListTab?.rootDestinationId;
    if (currentContent?.groupRoute != null) {
      selectedDestinationId = 'groups';
    } else if (currentContent?.isBadges == true) {
      selectedDestinationId = 'badges';
    } else if (currentContent?.isAppearance == true ||
        currentContent?.isPreferences == true ||
        currentContent?.isPage(CorePage.categories) == true ||
        currentContent?.isPage(CorePage.bookmarks) == true ||
        currentContent?.isPage(CorePage.dashboard) == true) {
      selectedDestinationId = currentContent?.id;
    } else if (currentContent?.isPage(CorePage.review) == true) {
      selectedDestinationId = CorePage.review.key;
    } else if (currentContent?.isTopic == true &&
        selectedDestinationId == 'drafts') {
      // Reply drafts keep Drafts in their back stack, but the topic itself
      // is not the Drafts route.
      selectedDestinationId = null;
    }
    if (controller.sidebarFilterRoute != null) {
      selectedDestinationId = controller.sidebarFilterDestinationId;
    }
    return selectedDestinationId;
  }

  Widget _navigation(BuildContext context) => ShellSelector<_SidebarSnapshot>(
    select: (controller) {
      final instance = controller.currentInstance;
      final categorySection = instance == null
          ? null
          : controller.categorySidebarSectionFor(instance.url);
      final tagSection = instance == null
          ? null
          : controller.tagSidebarSectionFor(instance.url);
      return _SidebarSnapshot(
        siteUrl: instance?.url,
        draftCount: instance?.user?.draftCount ?? 0,
        canCreateTopic: instance?.user?.canCreateTopic ?? false,
        navigationLoading:
            instance != null &&
            controller.sidebarNavigationLoadingFor(instance.url),
        presentationToken: instance == null
            ? null
            : controller.presentationTokenFor(instance.url),
        sections: instance == null
            ? const <SidebarSection>[]
            : controller.sidebarSectionsFor(instance),
        navigationSections: [?categorySection, ?tagSection],
      );
    },
    builder: (context, sidebar, _) {
      final backgroundColor = mobile
          ? ForumWindowBackground.surfaceColor(
              context,
              DTokens.of(context).muted,
            )
          : Colors.transparent;
      if (sidebar.siteUrl == null) {
        return ColoredBox(color: backgroundColor);
      }
      return DSidebarProvider(
        mobileBreakpoint: 0,
        open: true,
        child: SafeArea(
          top: !mobile,
          bottom: !mobile,
          left: false,
          child: ShellSelector<String?>(
            select: _selectedDestinationId,
            builder: (context, selectedId, child) =>
                _SelectedDestination(id: selectedId, child: child!),
            child: _SidebarPanelBody(
              sidebar: sidebar,
              backgroundColor: backgroundColor,
              mobile: mobile,
              panelOwner: panelOwner,
              onNavigate: onNavigate,
              mobilePlaceOf: mobilePlaceOf,
              footer: footer,
              communityHeaderLeadingInset: communityHeaderLeadingInset,
              sectionStore:
                  sectionStore ?? ShellScope.read(context).sidebarSections,
            ),
          ),
        ),
      );
    },
  );
}

class _SidebarPanelBody extends StatefulWidget {
  const _SidebarPanelBody({
    required this.sidebar,
    required this.backgroundColor,
    required this.sectionStore,
    required this.mobile,
    required this.panelOwner,
    required this.onNavigate,
    required this.mobilePlaceOf,
    required this.communityHeaderLeadingInset,
    required this.footer,
  });

  final _SidebarSnapshot sidebar;
  final Color backgroundColor;
  final SidebarSectionStore sectionStore;
  final bool mobile;
  final String? panelOwner;
  final VoidCallback? onNavigate;
  final MobileTab Function(SidebarDestination destination)? mobilePlaceOf;
  final double communityHeaderLeadingInset;
  final Widget? footer;

  @override
  State<_SidebarPanelBody> createState() => _SidebarPanelBodyState();
}

class _SidebarPanelBodyState extends State<_SidebarPanelBody> {
  String? _selectedOwner;
  _SidebarNavigation? _navigation;
  bool _drawsPluginSections = false;
  ShellController? _controller;
  bool _navigationOpen = false;
  bool _rootShown = true;

  _SidebarSnapshot get sidebar => widget.sidebar;
  SidebarSectionStore get sectionStore => widget.sectionStore;

  bool _shortcuts = false;
  final _linkEdit = _SidebarLinkEditController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = ShellScope.read(context);
    if (identical(controller, _controller)) return;
    _controller?.removeListener(_shellChanged);
    _controller = controller..addListener(_shellChanged);
    _navigationOpen = controller.mobileNavigation.sidebarOpen;
  }

  OwnedSidebarPanel? _routedPanel(
    List<OwnedSidebarPanel> panels,
    ShellController controller,
  ) => panels.where((panel) {
    if (widget.mobile && controller.mobileNavigation.atRoot) {
      return panel.owner.value == controller.mobileNavigation.tab.panelOwner;
    }
    return panel.panel.active;
  }).firstOrNull;

  void _shellChanged() {
    _navigationVisibilityChanged();
    _followNavigation();
  }

  _SidebarNavigation _navigationTo(
    ShellController controller,
    OwnedSidebarPanel? routedPanel,
  ) => (
    siteUrl: sidebar.siteUrl,
    tabId: controller.activeTabId,
    contentId: controller.currentContent?.id,
    routedOwner: routedPanel?.owner,
  );

  bool _inForumPanel(List<OwnedSidebarPanel> panels, PluginId owner) =>
      !panels.any((candidate) => candidate.includesOwner(owner));

  /// Rebuilds for a navigation only when the panel tabs would move or plugin
  /// content might follow the route, as Chat's directories do. The forum's own
  /// sections read no route, and each row selects its own highlight. Recording
  /// the navigation keeps a later tab choice from being read as this one.
  void _followNavigation() {
    final controller = _controller!;
    final seen = _navigation;
    if (seen == null ||
        (seen.tabId == controller.activeTabId &&
            seen.contentId == controller.currentContent?.id)) {
      return;
    }
    final registry = PluginScope.of(context).registry;
    final panels = registry.sidebarPanels(context);
    final routedPanel = _routedPanel(panels, controller);
    if (widget.mobile && widget.panelOwner != null) {
      // A tab's root page follows the navigations that show it or leave it.
      // Between them it is out of sight and draws the same panel.
      final shown =
          controller.mobileNavigation.tab.panelOwner == widget.panelOwner;
      final wasShown = _rootShown;
      _rootShown = shown;
      if (!shown && !wasShown) {
        _navigation = _navigationTo(controller, routedPanel);
        return;
      }
    }
    final staysOnForum =
        routedPanel == null &&
        _selectedOwner == null &&
        !(widget.mobile && _shortcuts);
    if (!staysOnForum ||
        _drawsPluginSections ||
        registry
            .sidebarSections(
              context,
              includeOwner: (owner) => _inForumPanel(panels, owner),
            )
            .isNotEmpty) {
      setState(() {});
      return;
    }
    _navigation = _navigationTo(controller, null);
  }

  void _navigationVisibilityChanged() {
    final controller = _controller!;
    final open = controller.mobileNavigation.sidebarOpen;
    if (_navigationOpen == open) return;
    _navigationOpen = open;
    if (!widget.mobile ||
        widget.panelOwner != null ||
        !controller.mobileNavigationEnabled) {
      return;
    }
    final panels = PluginScope.of(context).registry.sidebarPanels(context);
    final owner = _routedPanel(panels, controller)?.owner.value;
    if (_selectedOwner == owner && !_shortcuts) return;
    // Reselect the foreground panel only when the retained preview differs.
    setState(() => _navigation = null);
  }

  @override
  void dispose() {
    _controller?.removeListener(_shellChanged);
    _linkEdit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only the tabs follow every panel notification. The body, including a
    // panel's footer and mobile root builders, is read again when the panels
    // change shape, when the forum's connection, user or config change, and
    // for the navigations [_followNavigation] lets through.
    return _SidebarPanelShapeSelector(
      listenable: _sidebarPanelChanges(context),
      builder: (context) => ShellSelector<Object?>(
        select: (controller) {
          final instance = controller.currentInstance;
          return instance == null
              ? null
              : (instance.isConnected, instance.user, instance.config);
        },
        builder: (context, state, _) => _buildPanel(context),
      ),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final controller = ShellScope.read(context);
    final registry = PluginScope.of(context).registry;
    final panels = registry.sidebarPanels(context);
    final routedPanel = _routedPanel(panels, controller);
    final navigation = _navigationTo(controller, routedPanel);
    if (_navigation != navigation) {
      _navigation = navigation;
      _selectedOwner = routedPanel?.owner.value;
      if (widget.mobile || routedPanel != null) _shortcuts = false;
    }
    final mobileRoot = widget.mobile && widget.panelOwner != null;
    if (mobileRoot) _selectedOwner = widget.panelOwner;
    final selectedPanel = panels
        .where((panel) => panel.owner.value == _selectedOwner)
        .firstOrNull;
    // A revoked capability immediately falls back to Forum.
    if (selectedPanel == null) _selectedOwner = null;
    final activePanel = selectedPanel;
    final showCoreSections = activePanel == null;
    final showShortcuts = showCoreSections && _shortcuts;

    if (activePanel?.panel.mobileBuilder case final builder? when mobileRoot) {
      return PluginUiScope.own(activePanel!.owner, Builder(builder: builder));
    }

    bool includePluginOwner(PluginId owner) {
      if (activePanel case final active?) return active.includesOwner(owner);
      return _inForumPanel(panels, owner);
    }

    final customSections = sidebarShortcutSections(
      sidebar.sections,
      communityId: widget.mobile ? 'mobile-shortcuts' : 'community-shortcuts',
    );
    final forumSections = [
      for (final section in sidebar.sections)
        if (section.id == 'community')
          SidebarSection(
            id: section.id,
            title: widget.mobile
                ? controller.currentInstance!.title
                : section.title,
            destinations: section.destinations,
            moreDestinations: [
              SidebarDestination(
                id: 'all-categories',
                label: context.l10n.categories,
                icon: DIcons.tag,
              ),
              ...section.moreDestinations.where(
                (destination) => destination.url == null,
              ),
              if (controller.currentInstance?.isConnected == true)
                SidebarDestination(
                  id: 'user-bookmarks',
                  label: context.l10n.bookmarks,
                  icon: DIcons.bookmark,
                ),
              SidebarDestination(
                id: 'appearance',
                label: context.l10n.interface,
                icon: DIcons.gear,
                onTap: () => controller.openForumSettings(sidebar.siteUrl!),
              ),
              if (controller.currentInstance?.isConnected == true)
                SidebarDestination(
                  id: 'preferences',
                  label: context.l10n.preferences,
                  icon: DNativeIcons.sliders,
                  onTap: () => controller.openPreferences(sidebar.siteUrl!),
                ),
              if (controller.currentInstance?.user?.staff == true)
                SidebarDestination.dashboard(),
              if (controller.currentInstance?.user?.reviews == true &&
                  !section.moreDestinations.any(
                    (destination) => destination.id == CorePage.review.key,
                  ))
                SidebarDestination.review(),
            ],
            showHeader: widget.mobile || section.showHeader,
            collapsible: widget.mobile || section.collapsible,
          )
        else if (!section.id.startsWith('custom-'))
          section,
    ];

    final panelSelection = selectedPanel?.panel.selectedDestinationId;
    final bool Function(BuildContext, String) pluginSelection = widget.mobile
        ? (_, _) => false
        : panelSelection == null
        ? _SelectedDestination.isSelected
        : (_, id) => id == panelSelection;

    final panelTabs = DSidebarHeader(
      child: _SidebarPanelTabs(
        selectedOwner: selectedPanel?.owner.value,
        shortcutsSelected: _shortcuts,
        onSelected: (owner) => setState(() {
          _shortcuts = owner == 'shortcuts';
          _selectedOwner = owner == 'forum' || _shortcuts ? null : owner;
        }),
      ),
    );
    final pluginSections =
        !showShortcuts && (!widget.mobile || !showCoreSections)
        ? registry.sidebarSections(context, includeOwner: includePluginOwner)
        : const <SidebarSection>[];
    _drawsPluginSections = pluginSections.isNotEmpty;
    final pinnedHeaders = [
      for (final section in pluginSections)
        if (section.pinnedHeaderBuilder case final builder?)
          Builder(builder: builder),
    ];

    return DSidebar(
      backgroundColor: widget.backgroundColor,
      width: double.infinity,
      collapsible: DSidebarCollapsible.none,
      semanticLabel: context.l10n.navigationInstancesidebar(
        (showShortcuts).toString(),
        ((showShortcuts) ? (context.l10n.shortcutsInstancesidebar) : '')
            .toString(),
        ((!(showShortcuts))
                ? (activePanel?.panel.label ?? context.l10n.forum)
                : '')
            .toString(),
      ),
      footer: widget.mobile && !mobileRoot
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [panelTabs, ?widget.footer],
            )
          : widget.footer ??
                switch (activePanel) {
                  final panel?
                      when !widget.mobile &&
                          panel.panel.footerBuilder != null =>
                    PluginUiScope.own(
                      panel.owner,
                      Builder(builder: panel.panel.footerBuilder!),
                    ),
                  _ => null,
                },
      header: mobileRoot
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.mobile) ...[
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: widget.communityHeaderLeadingInset,
                    ),
                    child: const _SidebarCommunityHeader(),
                  ),
                ],
                if (!widget.mobile) panelTabs,
              ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: DSidebarReorderScope(
              key: ValueKey(sidebar.siteUrl),
              child: DSidebarContent.slivers(
                key: widget.mobile
                    ? ValueKey((activePanel?.owner, showShortcuts))
                    : null,
                header: pinnedHeaders.isNotEmpty
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: pinnedHeaders,
                      )
                    : null,
                slivers: [
                  SliverPadding(
                    padding: widget.mobile
                        ? EdgeInsets.zero
                        : const EdgeInsets.only(top: 2, bottom: 8),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        if (showCoreSections)
                          _LoadingDestinationSelector(
                            controller: controller,
                            builder: (context, loadingDestinationId) => DShownListenableBuilder(
                              listenable: Listenable.merge([
                                _linkEdit,
                                controller.accountActivity.totalsSelection(
                                  () => _sidebarSectionCounts(controller),
                                ),
                                controller.draftList,
                                ...registry.communitySidebarListenables(
                                  context,
                                  includeOwner: includePluginOwner,
                                ),
                              ]),
                              builder: (context, _) => SliverMainAxisGroup(
                                slivers: [
                                  for (final (sections, loading) in [
                                    (
                                      showShortcuts
                                          ? customSections
                                          : forumSections,
                                      false,
                                    ),
                                    (
                                      showShortcuts
                                          ? <SidebarSection>[]
                                          : sidebar.navigationSections,
                                      sidebar.navigationLoading,
                                    ),
                                  ])
                                    _RestoredSidebarSections(
                                      siteUrl: sidebar.siteUrl!,
                                      sections: sections,
                                      store: sectionStore,
                                      loading: loading,
                                      child: SliverMainAxisGroup(
                                        slivers: [
                                          for (final section in sections)
                                            _Section(
                                              key: ValueKey((
                                                sidebar.siteUrl,
                                                section.id,
                                              )),
                                              siteUrl: sidebar.siteUrl!,
                                              section: section,
                                              mobile: widget.mobile,
                                              linkEdit: _linkEdit,
                                              appendedDestinations:
                                                  section.id == 'community'
                                                  ? [
                                                      ...registry
                                                          .communitySidebarDestinations(
                                                            context,
                                                            includeOwner:
                                                                includePluginOwner,
                                                          ),
                                                    ]
                                                  : const [],
                                              store: sectionStore,
                                              isSelected: _SelectedDestination
                                                  .isSelected,
                                              loadingDestinationId:
                                                  loadingDestinationId,
                                              onNavigate: widget.onNavigate,
                                              onSelect: (destination) {
                                                if (destination.id == 'admin') {
                                                  unawaited(
                                                    openExternalLink(
                                                      resolveSitePath(
                                                        sidebar.siteUrl!,
                                                        'admin',
                                                      ),
                                                    ),
                                                  );
                                                  return;
                                                }
                                                if (controller
                                                    .selectSidebarScopeDestination(
                                                      destination,
                                                    )) {
                                                  return;
                                                }
                                                final url = destination.url;
                                                if (url == null) {
                                                  if (widget.mobile) {
                                                    controller
                                                        .selectMobileDestination(
                                                          widget.mobilePlaceOf
                                                                  ?.call(
                                                                    destination,
                                                                  ) ??
                                                              MobileTab.topics,
                                                          destination,
                                                        );
                                                  } else {
                                                    controller
                                                        .selectDestination(
                                                          destination,
                                                        );
                                                  }
                                                } else {
                                                  unawaited(
                                                    openLink(
                                                      context,
                                                      url,
                                                      title: destination.label,
                                                      siteUrl: sidebar.siteUrl,
                                                    ),
                                                  );
                                                }
                                              },
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if ((!widget.mobile || !showCoreSections) &&
                            !showShortcuts)
                          DShownListenableBuilder(
                            listenable: Listenable.merge(
                              registry.sidebarListenables(
                                context,
                                includeOwner: includePluginOwner,
                              ),
                            ),
                            builder: (context, _) {
                              final sections = registry.sidebarSections(
                                context,
                                includeOwner: includePluginOwner,
                              );
                              return _RestoredSidebarSections(
                                siteUrl: sidebar.siteUrl!,
                                sections: sections,
                                store: sectionStore,
                                child: SliverMainAxisGroup(
                                  slivers: [
                                    for (final section in sections) ...[
                                      _Section(
                                        key: ValueKey((
                                          sidebar.siteUrl,
                                          section.id,
                                        )),
                                        siteUrl: sidebar.siteUrl!,
                                        section: section,
                                        mobile: widget.mobile,
                                        store: sectionStore,
                                        isSelected: pluginSelection,
                                        onNavigate: widget.onNavigate,
                                        onSelect: controller.selectDestination,
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rebuilds [builder] only when the destination refreshing over topics it
/// already shows changes, by the feed loading or the shell moving to another
/// feed. The feeds also publish every page they append and every viewport
/// they track, which leave that destination as it was.
class _LoadingDestinationSelector extends StatefulWidget {
  const _LoadingDestinationSelector({
    required this.controller,
    required this.builder,
  });

  final ShellController controller;
  final Widget Function(BuildContext context, String? loadingDestinationId)
  builder;

  @override
  State<_LoadingDestinationSelector> createState() =>
      _LoadingDestinationSelectorState();
}

class _LoadingDestinationSelectorState
    extends State<_LoadingDestinationSelector> {
  String? _destinationId;

  String? _read() => switch (widget.controller.currentFeed) {
    final feed? when feed.loading && feed.topicIds.isNotEmpty =>
      widget.controller.currentFeedId,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    widget.controller.topicFeeds.addListener(_changed);
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(_LoadingDestinationSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.topicFeeds.removeListener(_changed);
      oldWidget.controller.removeListener(_changed);
      widget.controller.topicFeeds.addListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  void _changed() {
    if (_read() != _destinationId) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _destinationId = _read();
    return widget.builder(context, _destinationId);
  }

  @override
  void dispose() {
    widget.controller.topicFeeds.removeListener(_changed);
    widget.controller.removeListener(_changed);
    super.dispose();
  }
}

/// Rebuilds [builder] only when the plugin panels change shape, not for each
/// notification that leaves them the same (see [_SidebarPanelShape]).
class _SidebarPanelShapeSelector extends StatefulWidget {
  const _SidebarPanelShapeSelector({
    required this.listenable,
    required this.builder,
  });

  final Listenable listenable;
  final WidgetBuilder builder;

  @override
  State<_SidebarPanelShapeSelector> createState() =>
      _SidebarPanelShapeSelectorState();
}

class _SidebarPanelShapeSelectorState
    extends State<_SidebarPanelShapeSelector> {
  _SidebarPanelShape? _shape;

  _SidebarPanelShape _read() => _SidebarPanelShape(
    PluginScope.of(context).registry.sidebarPanels(context),
  );

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(_SidebarPanelShapeSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.listenable, widget.listenable)) {
      oldWidget.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  void _changed() {
    if (_read() != _shape) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _shape = _read();
    return widget.builder(context);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }
}

class _SidebarPanelTabs extends StatelessWidget {
  const _SidebarPanelTabs({
    required this.selectedOwner,
    required this.shortcutsSelected,
    required this.onSelected,
  });

  final String? selectedOwner;
  final bool shortcutsSelected;
  final ValueChanged<String> onSelected;

  // The tabs read the panels for themselves, so a badge change redraws them
  // without the sections beneath.
  @override
  Widget build(BuildContext context) => DShownListenableBuilder(
    listenable: _sidebarPanelChanges(context),
    builder: (context, _) => _tabs(context),
  );

  Widget _tabs(BuildContext context) {
    final panels = PluginScope.of(context).registry.sidebarPanels(context);
    return DTabs<String>.controlled(
      key: const ValueKey('sidebar-panel-tabs'),
      value: shortcutsSelected ? 'shortcuts' : selectedOwner ?? 'forum',
      onChanged: (value) {
        if (value != null) onSelected(value);
      },
      children: [
        DTabList<String>(
          variant: DTabListVariant.defaultStyle,
          expandSelected: true,
          children: [
            DTabTrigger(
              key: const ValueKey('sidebar-panel-switch-main'),
              value: 'forum',
              icon: const DIcon(DIcons.layerGroup),
              selectedLabelOnly: true,
              semanticLabel: context.l10n.forum,
              child: Text(context.l10n.forum),
            ),
            for (final candidate in panels)
              if (candidate.panel.showSwitch)
                DTabTrigger(
                  key: ValueKey(
                    'sidebar-panel-switch-${candidate.owner.value}',
                  ),
                  value: candidate.owner.value,
                  icon: DIcon(candidate.panel.icon),
                  trailing: candidate.panel.badge,
                  selectedLabelOnly: true,
                  semanticLabel: candidate.panel.label,
                  child: Text(candidate.panel.label),
                ),
            DTabTrigger(
              key: const ValueKey('sidebar-panel-switch-shortcuts'),
              value: 'shortcuts',
              icon: const DIcon(DNativeIcons.bolt),
              selectedLabelOnly: true,
              semanticLabel: context.l10n.shortcutsInstancesidebar,
              child: Text(context.l10n.shortcutsInstancesidebar),
            ),
          ],
        ),
      ],
    );
  }
}

/// What the community header shows of the current forum, compared by the
/// fields drawn, so the shell's other changes leave the header, its menu and
/// its button as built.
@immutable
final class _CommunityHeaderSnapshot {
  const _CommunityHeaderSnapshot(this.current);

  final DiscourseInstance? current;

  (String, String, String?)? get _shown {
    final forum = current;
    return forum == null ? null : (forum.url, forum.title, forum.iconUrl);
  }

  @override
  bool operator ==(Object other) =>
      other is _CommunityHeaderSnapshot && _shown == other._shown;

  @override
  int get hashCode => _shown.hashCode;
}

class _SidebarCommunityHeader extends StatelessWidget {
  const _SidebarCommunityHeader();

  @override
  Widget build(BuildContext context) => ShellSelector<_CommunityHeaderSnapshot>(
    select: (shell) => _CommunityHeaderSnapshot(shell.currentInstance),
    builder: (context, snapshot, _) => _header(context, snapshot),
  );

  Future<void> _openInBrowser(
    BuildContext context,
    DiscourseInstance forum,
  ) async {
    final opened = await openExternalLink(forum.url);
    if (opened || !context.mounted) return;
    DToast.show(
      context,
      context.l10n.aboutLinkOpenFailed,
      type: DToastType.error,
    );
  }

  Widget _header(BuildContext context, _CommunityHeaderSnapshot snapshot) {
    final instance = snapshot.current;
    if (instance == null) return const SizedBox.shrink();
    final tokens = DTokens.of(context);
    final rowPadding = EdgeInsetsDirectional.symmetric(
      horizontal: 10,
      vertical: DControlStyle.menuVerticalInset(context),
    );
    const rowLabel = TextStyle(fontSize: DiscourseTypography.compact);
    return DSidebarHeader(
      child: Row(
        spacing: DSpacing.sm,
        children: [
          ForumIdentityHeader(
            name: instance.title,
            iconUrl: instance.iconUrl,
            monogram: instance.monogram,
            accentColor: instance.accentColor,
          ),
          Expanded(
            child: DDropdownMenu(
              // Moving between forums is the rail's job, so this holds only
              // what can be done to the forum you are in.
              content: DDropdownMenuContent(
                semanticLabel: context.l10n.forumActions,
                width: 220,
                highlightInitialFocus: false,
                children: [
                  DDropdownMenuItem(
                    padding: rowPadding,
                    leadingGap: 10,
                    leading: DIcon(
                      DIcons.upRightFromSquare,
                      size: 13,
                      color: tokens.mutedForeground,
                    ),
                    onPressed: () =>
                        unawaited(_openInBrowser(context, instance)),
                    child: Text(
                      context.l10n.openForumInBrowser,
                      style: rowLabel,
                    ),
                  ),
                  DDropdownMenuSeparator(
                    inset: true,
                    space: 11,
                    color: Color.lerp(
                      tokens.background,
                      tokens.foreground,
                      .12,
                    ),
                  ),
                  DDropdownMenuItem(
                    padding: rowPadding,
                    leadingGap: 10,
                    variant: DDropdownMenuItemVariant.destructive,
                    leading: const DIcon(DIcons.trashCan, size: 13),
                    onPressed: () =>
                        unawaited(confirmInstanceRemoval(context, instance)),
                    child: Text(context.l10n.removeForum, style: rowLabel),
                  ),
                ],
              ),
              child: DDropdownMenuTrigger(
                builder: (context, trigger) => DButton(
                  key: const ValueKey('sidebar-community-switcher'),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: DSpacing.sm,
                    children: [
                      Flexible(
                        child: Text(
                          instance.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: DTokens.of(context).foreground,
                          ),
                        ),
                      ),
                      const DIcon(DIcons.chevronDown, size: 12),
                    ],
                  ),
                  variant: DButtonVariant.inline,
                  alignment: AlignmentDirectional.centerStart,
                  focusNode: trigger.focusNode,
                  expanded: trigger.open,
                  hasPopup: true,
                  onPressed: trigger.toggle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Static forum artwork for the mobile header.
class ForumIdentityHeader extends StatelessWidget {
  const ForumIdentityHeader({
    super.key,
    required this.name,
    required this.iconUrl,
    required this.monogram,
    required this.accentColor,
    this.size = 32,
  });

  final double size;
  final String name;
  final String? iconUrl;
  final String monogram;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final fallbackForeground =
        ThemeData.estimateBrightnessForColor(accentColor) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return DAvatar.frame(
      key: const ValueKey('forum-identity-logo'),
      semanticLabel: name,
      border: false,
      borderRadius: BorderRadius.circular(size == 28 ? 8 : 6),
      child: AvatarImage(
        url: iconUrl,
        size: size,
        fit: BoxFit.contain,
        fallback: ColoredBox(
          color: accentColor,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                monogram,
                style: TextStyle(color: fallbackForeground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarLinkEdit {
  const _SidebarLinkEdit(this.siteUrl, this.destinations);
  final String siteUrl;
  final Map<SidebarSection, List<SidebarDestination>> destinations;
}

class _SidebarLinkEditController extends ValueNotifier<_SidebarLinkEdit?> {
  _SidebarLinkEditController() : super(null);
  bool _disposed = false;

  void finish(_SidebarLinkEdit edit) {
    if (!_disposed && identical(value, edit)) value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _Section extends StatefulWidget {
  const _Section({
    super.key,
    required this.siteUrl,
    required this.section,
    required this.mobile,
    required this.store,
    required this.isSelected,
    required this.onSelect,
    this.onNavigate,
    this.loadingDestinationId,
    this.linkEdit,
    this.inSheet = false,
    this.appendedDestinations = const [],
  });

  final String siteUrl;
  final SidebarSection section;
  final bool mobile;
  final _SidebarLinkEditController? linkEdit;
  final SidebarSectionStore store;

  /// Registers the caller for what it asks, so it redraws when the answer
  /// changes.
  final bool Function(BuildContext context, String destinationId) isSelected;
  final String? loadingDestinationId;
  final ValueChanged<SidebarDestination> onSelect;
  final VoidCallback? onNavigate;
  final bool inSheet;
  final List<SidebarDestination> appendedDestinations;

  @override
  State<_Section> createState() => _SectionState();
}

class _RestoredSidebarSections extends StatefulWidget {
  const _RestoredSidebarSections({
    required this.siteUrl,
    required this.sections,
    required this.store,
    required this.child,
    this.loading = false,
  });

  final String siteUrl;
  final List<SidebarSection> sections;
  final SidebarSectionStore store;
  final Widget child;
  final bool loading;

  @override
  State<_RestoredSidebarSections> createState() =>
      _RestoredSidebarSectionsState();
}

class _RestoredSidebarSectionsState extends State<_RestoredSidebarSections> {
  int _generation = 0;

  Iterable<SidebarSection> get _unrestored => widget.sections.where(
    (section) =>
        section.collapsible &&
        widget.store.collapsedFor(
              siteUrl: widget.siteUrl,
              sectionId: section.id,
            ) ==
            null,
  );

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void didUpdateWidget(_RestoredSidebarSections oldWidget) {
    super.didUpdateWidget(oldWidget);
    _restore();
  }

  void _restore() {
    final generation = ++_generation;
    final pending = [
      for (final section in _unrestored)
        widget.store.ensure(siteUrl: widget.siteUrl, sectionId: section.id),
    ];
    if (pending.isEmpty) return;
    unawaited(
      Future.wait(pending).then((_) {
        if (mounted && generation == _generation) setState(() {});
      }),
    );
  }

  @override
  Widget build(BuildContext context) => widget.loading || _unrestored.isNotEmpty
      ? const SliverToBoxAdapter(child: _SidebarLoadingSkeleton())
      : widget.child;
}

class _SidebarLoadingSkeleton extends StatelessWidget {
  const _SidebarLoadingSkeleton({this._semanticsLabel, this.rowCount = 8});

  final String? _semanticsLabel;
  String get semanticsLabel => _semanticsLabel ?? appL10n.loadingNavigation;
  final int rowCount;

  @override
  Widget build(BuildContext context) => DSkeletonRegion(
    expand: true,
    key: const ValueKey('sidebar-loading-skeleton'),
    semanticsLabel: semanticsLabel,
    color: skeletonFill(context, on: SkeletonSurface.panel),
    child: DSidebarMenu(
      children: [
        for (var row = 0; row < rowCount; row++)
          DSidebarMenuSkeleton(
            showIcon: true,
            widthFactor: row.isEven ? .7 : .55,
          ),
      ],
    ),
  );
}

class _SectionState extends State<_Section> {
  bool _collapsed = false;
  bool _moreOpen = false;
  String? _selectedMoreId;
  final FocusNode _moreFocus = FocusNode(debugLabel: 'sidebar more');
  final FocusNode _lessFocus = FocusNode(debugLabel: 'sidebar less');
  final FocusNode _firstMoreRowFocus = FocusNode(
    debugLabel: 'sidebar more row',
  );
  bool _reordering = false;
  List<SidebarDestination>? _pendingDestinations;

  bool get _busy =>
      _reordering || widget.linkEdit?.value?.siteUrl == widget.siteUrl;

  bool _canMove(DSidebarMove move) =>
      !_busy &&
      move.sourceId is SidebarSection &&
      move.targetId == widget.section &&
      ShellScope.read(context).canMoveSidebarLink(
        siteUrl: widget.siteUrl,
        source: move.sourceId as SidebarSection,
        target: widget.section,
        oldIndex: move.oldIndex,
        newIndex: move.newIndex,
      );

  Future<void> _move(DSidebarMove move) async {
    final edits = widget.linkEdit;
    if (edits == null || !_canMove(move)) return;
    final controller = ShellScope.read(context);
    final source = move.sourceId as SidebarSection;
    final target = widget.section;
    final siteUrl = widget.siteUrl;
    final sourceRows = source.destinations.toList();
    final moved = sourceRows.removeAt(move.oldIndex);
    final targetRows = target.destinations.toList()
      ..insert(move.newIndex, moved);
    final edit = _SidebarLinkEdit(siteUrl, {
      source: sourceRows,
      target: targetRows,
    });
    edits.value = edit;
    try {
      if (source.public || target.public) {
        final confirmed = await showDiscourseAlertDialog<bool>(
          context: context,
          title: Text(appL10n.movePublicLink),
          description: Text(
            appL10n.thisChangesAPublicSidebarSectionForEveryoneOnThisForum,
          ),
          cancelLabel: Text(appL10n.cancel),
          actionLabel: Text(appL10n.move),
          actionResult: true,
        );
        if (confirmed != true) return;
      }
      if (!mounted ||
          widget.siteUrl != siteUrl ||
          !identical(widget.section, target)) {
        return;
      }
      await controller.moveSidebarLink(
        siteUrl: siteUrl,
        source: source,
        target: target,
        oldIndex: move.oldIndex,
        newIndex: move.newIndex,
      );
    } catch (_) {
      if (mounted && widget.siteUrl == siteUrl) {
        DToast.show(
          context,
          appL10n.couldnTMoveLinkTryAgain,
          type: DToastType.error,
        );
      }
    } finally {
      edits.finish(edit);
    }
  }

  void _selectDestination(SidebarDestination destination) {
    final editing =
        destination.id == 'edit-sidebar-categories' ||
        destination.id == 'edit-sidebar-tags';
    if (!editing || !widget.inSheet) widget.onNavigate?.call();
    if (editing) {
      unawaited(
        showSidebarTaxonomyEditor(
          context: context,
          controller: ShellScope.read(context),
          siteUrl: widget.siteUrl,
          categories: destination.id == 'edit-sidebar-categories',
        ),
      );
      return;
    }
    ComposerPresentationScope.redockForNavigation(context);
    final onTap = destination.onTap;
    if (onTap != null) {
      onTap();
    } else {
      widget.onSelect(destination);
    }
  }

  Future<void> _saveTransient(SidebarDestination destination) async {
    final controller = ShellScope.read(context);
    final siteUrl = widget.siteUrl;
    final lease = controller.lifecycle.capture(siteUrl);
    final categoryId = destination.id.startsWith('category-')
        ? int.tryParse(destination.id.substring('category-'.length))
        : null;
    final saved = categoryId != null
        ? await controller.saveSidebarCategory(siteUrl, categoryId)
        : await controller.saveSidebarTag(siteUrl, destination.label);
    if (!saved && mounted && lease.isCurrent) {
      DToast.show(
        context,
        controller.preferences.stateFor(siteUrl)?.error ??
            context.l10n.couldnTUpdatePreferencesOn(
              controller.instanceFor(siteUrl)?.host ?? siteUrl,
            ),
        type: DToastType.error,
      );
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    if (_busy || newIndex == oldIndex || newIndex == oldIndex + 1) return;
    final controller = ShellScope.read(context);
    final section = widget.section;
    final siteUrl = widget.siteUrl;
    final destinations = section.destinations.toList();
    final moved = destinations.removeAt(oldIndex);
    destinations.insert(newIndex > oldIndex ? newIndex - 1 : newIndex, moved);
    final edit = _SidebarLinkEdit(siteUrl, {section: destinations});
    widget.linkEdit?.value = edit;
    // Keep the dropped order visible while confirming and saving. The
    // controller retains the saved order until the server accepts the change.
    setState(() {
      _reordering = true;
      _pendingDestinations = destinations;
    });
    try {
      if (section.public) {
        final confirmed = await showDiscourseAlertDialog<bool>(
          context: context,
          title: Text(appL10n.reorderPublicLinks),
          description: Text(
            appL10n.thisChangesTheSidebarLinkOrderForEveryoneOnThisForum,
          ),
          cancelLabel: Text(appL10n.cancel),
          actionLabel: Text(appL10n.reorder),
          actionResult: true,
        );
        if (confirmed != true) return;
      }
      if (!mounted ||
          widget.siteUrl != siteUrl ||
          !identical(widget.section, section)) {
        return;
      }
      await controller.reorderSidebarLinks(
        siteUrl: siteUrl,
        section: section,
        oldIndex: oldIndex,
        newIndex: newIndex,
      );
    } catch (_) {
      if (mounted && widget.siteUrl == siteUrl) {
        DToast.show(
          context,
          appL10n.couldnTReorderLinksTryAgain,
          type: DToastType.error,
        );
      }
    } finally {
      widget.linkEdit?.finish(edit);
      if (mounted) {
        setState(() {
          _reordering = false;
          _pendingDestinations = null;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _collapsed =
        widget.store.collapsedFor(
          siteUrl: widget.siteUrl,
          sectionId: widget.section.id,
        ) ??
        false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followSelectedMore();
  }

  @override
  void didUpdateWidget(_Section oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.siteUrl != widget.siteUrl ||
        oldWidget.section.id != widget.section.id) {
      _selectedMoreId = _readSelectedMore();
      _moreOpen = _selectedMore;
    } else {
      _followSelectedMore();
    }
    if (oldWidget.siteUrl != widget.siteUrl ||
        !identical(oldWidget.section, widget.section)) {
      _pendingDestinations = null;
    }
    if (oldWidget.siteUrl != widget.siteUrl ||
        oldWidget.section.id != widget.section.id ||
        oldWidget.section.collapsible != widget.section.collapsible ||
        !identical(oldWidget.store, widget.store)) {
      _collapsed =
          widget.store.collapsedFor(
            siteUrl: widget.siteUrl,
            sectionId: widget.section.id,
          ) ??
          false;
    }
  }

  @override
  void dispose() {
    _moreFocus.dispose();
    _lessFocus.dispose();
    _firstMoreRowFocus.dispose();
    super.dispose();
  }

  /// More and Less leave the tree when they are activated, and focus would go
  /// with them. Only a row the keyboard already held has primary focus here: a
  /// press has only asked for it, and must not draw a ring on the next row.
  void _setMoreOpen(bool open) {
    final follow = (open ? _moreFocus : _lessFocus).hasPrimaryFocus;
    setState(() => _moreOpen = open);
    if (!follow) return;
    final next = open ? _firstMoreRowFocus : _moreFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = next.context;
      if (!mounted || row == null) return;
      next.requestFocus();
      // Folding can leave More above a list scrolled down to Less.
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    });
  }

  void _setOpen(bool open) {
    final collapsed = !open;
    setState(() => _collapsed = collapsed);
    unawaited(
      widget.store.write(
        siteUrl: widget.siteUrl,
        sectionId: widget.section.id,
        collapsed: collapsed,
      ),
    );
  }

  bool get _selectedMore => _selectedMoreId != null;

  String? _readSelectedMore() {
    for (final destination in widget.section.moreDestinations) {
      if (widget.isSelected(context, destination.id)) return destination.id;
    }
    return null;
  }

  /// A dragged row is built in the overlay, outside the sidebar's selection,
  /// so its section reads the selection for it.
  BuildContext _selectionScope(BuildContext row) =>
      row.getInheritedWidgetOfExactType<_SelectedDestination>() == null
      ? context
      : row;

  /// A selection arriving under More opens it; one leaving closes nothing.
  void _followSelectedMore() {
    final selected = _readSelectedMore();
    if (!widget.inSheet && selected != null && selected != _selectedMoreId) {
      _moreOpen = true;
    }
    _selectedMoreId = selected;
  }

  Widget _destinationMenus(
    BuildContext context,
    SidebarSection section,
    bool canEdit,
  ) {
    final preview = widget.linkEdit?.value;
    final pending = preview?.siteUrl == widget.siteUrl
        ? preview?.destinations[section]
        : null;
    final destinations = <SidebarDestination>[
      ...canEdit
          ? pending ?? _pendingDestinations ?? section.destinations
          : section.destinations,
      ...widget.appendedDestinations,
      ..._moreOpen
          ? section.moreDestinations
          : section.moreDestinations.where(
              (destination) => destination.id == _selectedMoreId,
            ),
      if (section.moreDestinations.isNotEmpty)
        _moreOpen ? _lessDestination : _moreDestination,
    ];
    final runs = <List<SidebarDestination>>[];
    for (final destination in destinations) {
      if (runs.isEmpty || runs.last.first.indent != destination.indent) {
        runs.add([]);
      }
      runs.last.add(destination);
    }
    final scalable = MediaQuery.textScalerOf(context).scale(14) > 14;
    final menus = <Widget>[];
    for (final run in runs) {
      final depth = run.first.indent;
      final submenu = depth > 0;
      final indexes = {for (final (index, row) in run.indexed) row.id: index};
      final reorderable =
          !submenu &&
          runs.length == 1 &&
          destinations.length == section.destinations.length &&
          canEdit;
      final navigation = section.id == 'community';
      int? findIndex(Key key) =>
          key is ValueKey<String> ? indexes[key.value] : null;
      Widget rowBuilder(BuildContext context, int index) {
        final destination = run[index];
        if (destination.id == _moreDestinationId ||
            destination.id == _lessDestinationId) {
          final open = destination.id == _lessDestinationId;
          return _MoreDestinationsTile(
            navigation: navigation,
            open: open,
            focusNode: open ? _lessFocus : _moreFocus,
            onToggle: () => _setMoreOpen(!open),
          );
        }
        final quiet =
            widget.inSheet &&
            !navigation &&
            const {
              'all-tags',
              'all-categories',
              'edit-sidebar-tags',
              'edit-sidebar-categories',
            }.contains(destination.id);
        // Each row selects its own badge because reading a topic moves
        // tracking up to twice a second and rarely moves any badge with it.
        Widget badgedRow() => ShellSelector<SidebarBadge>(
          key: submenu ? ValueKey(destination.id) : null,
          select: (controller) => controller.sidebarBadgeFor(destination.id),
          builder: (context, badge, _) => SidebarDestinationTile(
            destination: destination,
            selected: widget.isSelected(
              _selectionScope(context),
              destination.id,
            ),
            navigation: navigation,
            loading: destination.id == widget.loadingDestinationId,
            badge: badge,
            quiet: quiet,
            forumMenu: widget.inSheet,
            iconSize: widget.inSheet
                ? (navigation ? 17 : 15)
                : section.id.startsWith('custom-')
                ? 12
                : 16,
            reorderable: reorderable,
            focusNode:
                destination.id == section.moreDestinations.firstOrNull?.id
                ? _firstMoreRowFocus
                : null,
            onSecondaryTap:
                (section.id == 'categories' || section.id == 'tags') &&
                    destination.trailingIcon == DIcons.plus
                ? () => unawaited(_saveTransient(destination))
                : null,
            onTap: () => _selectDestination(destination),
          ),
        );
        if (destination.id != SidebarDestination.reviewId) return badgedRow();
        final shell = ShellScope.read(context);
        return ListenableBuilder(
          listenable: shell.accountActivity.totalsSelection(
            () => shell.currentTotals?.unseenReviewables,
          ),
          builder: (context, _) => badgedRow(),
        );
      }

      final extent = scalable || widget.inSheet
          ? null
          : DSidebarMenuButton.rowHeightOf(context);
      Widget paddedRow(BuildContext context, int index) => Padding(
        key: ValueKey(run[index].id),
        padding: EdgeInsets.only(bottom: DSidebarMenuButton.rowGapOf(context)),
        child: widget.inSheet && index < run.length - 1
            ? Column(
                children: [
                  rowBuilder(context, index),
                  const DSeparator(indent: 10, endIndent: 10),
                ],
              )
            : rowBuilder(context, index),
      );
      final menu = submenu
          ? DSidebarMenuSub.sliverBuilder(
              depth: depth,
              itemCount: run.length,
              itemBuilder: rowBuilder,
              itemExtent: extent,
              findChildIndexCallback: findIndex,
            )
          : reorderable
          ? DSidebarReorderableMenu.sliverBuilder(
              itemCount: run.length,
              itemBuilder: paddedRow,
              itemExtent: extent == null
                  ? null
                  : extent + DSidebarMenuButton.rowGapOf(context),
              onReorder: _busy ? null : _reorder,
              sectionId: section,
              onMove: _busy ? null : _move,
              canMove: _canMove,
            )
          : DSidebarMenu.sliverBuilder(
              itemCount: run.length,
              itemBuilder: paddedRow,
              itemExtent: extent == null
                  ? null
                  : extent + DSidebarMenuButton.rowGapOf(context),
              findChildIndexCallback: findIndex,
            );
      menus.add(menu);
    }
    return SliverMainAxisGroup(slivers: menus);
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    // A headerless custom body owns its desktop insets across the sidebar.
    final padding =
        widget.mobile ||
            (!context.isTouch &&
                section.bodyBuilder != null &&
                !section.showHeader)
        ? EdgeInsets.zero
        : const EdgeInsets.symmetric(horizontal: 8);
    if (section.loading) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: padding,
          child: _SidebarLoadingSkeleton(
            semanticsLabel: context.l10n.loadingInstancesidebar(
              (section.title).toString(),
            ),
            rowCount: 4,
          ),
        ),
      );
    }
    final canEdit = ShellScope.read(
      context,
    ).canEditSidebarLinks(widget.siteUrl, section);
    // A section drawn by its own body never lays out its destinations.
    final content = switch (section.bodyBuilder) {
      final builder? => Builder(builder: builder),
      null => _destinationMenus(context, section, canEdit),
    };
    final header = _SectionHeader(
      section: section,
      collapsed: _collapsed,
      inSheet: widget.inSheet,
    );
    final sectionAction = section.actionAboveHeader && section.onAction != null
        ? Padding(
            padding: const EdgeInsets.only(bottom: DSpacing.sm),
            child: DButton(
              key: ValueKey('sidebar-section-action-${section.id}'),
              variant: DButtonVariant.primary,
              label: Text(section.actionLabel ?? section.title),
              icon: DIcon(section.actionIcon ?? DIcons.plus, size: 16),
              tooltip: section.actionLabel ?? section.title,
              shortcut: section.actionShortcut == null
                  ? null
                  : DShortcut(section.actionShortcut!),
              onPressed: section.onAction,
            ),
          )
        : null;
    final heading = section.showHeader
        ? Padding(
            padding: EdgeInsets.only(
              bottom: DSidebarMenuButton.rowGapOf(context),
            ),
            child: section.remoteId == null
                ? header
                : DSidebarDropTarget(
                    sectionId: section,
                    index: section.destinations.length,
                    append: true,
                    onMove: canEdit && !_busy ? _move : null,
                    canMove: _canMove,
                    child: header,
                  ),
          )
        : null;
    if (widget.inSheet) {
      if (heading == null) return content;
      return DCollapsible(
        open: !_collapsed,
        onOpenChange: _setOpen,
        child: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: heading,
              ),
            ),
            DCollapsibleContent.sliver(sliver: content),
          ],
        ),
      );
    }
    final group = DSidebarGroup.sliver(
      padding: padding,
      header: !context.isTouch && sectionAction != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [sectionAction, ?heading],
            )
          : heading,
      sliver: SliverMainAxisGroup(
        slivers: [
          if (context.isTouch && sectionAction != null)
            SliverToBoxAdapter(child: sectionAction),
          if (section.collapsible)
            DCollapsibleContent.sliver(sliver: content)
          else
            content,
          if (section.moreDestinations.isNotEmpty && !context.isTouch)
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
        ],
      ),
    );
    return section.collapsible
        ? DCollapsible(open: !_collapsed, onOpenChange: _setOpen, child: group)
        : group;
  }
}

class _MoreDestinationsTile extends StatelessWidget {
  const _MoreDestinationsTile({
    required this.open,
    required this.focusNode,
    required this.onToggle,
    required this.navigation,
  });

  /// Less, the quiet foot of the rows More gave way to, rather than More.
  final bool open;
  final FocusNode focusNode;
  final VoidCallback onToggle;
  final bool navigation;

  @override
  Widget build(BuildContext context) {
    final touch = context.isTouch;
    // Mockup --text-muted maps to --primary-medium.
    final quiet = Theme.of(context).discourse.whisper;
    return DSidebarMenuButton(
      key: const ValueKey('sidebar-more-toggle'),
      focusNode: focusNode,
      variant: navigation
          ? DSidebarMenuButtonVariant.navigation
          : DSidebarMenuButtonVariant.menu,
      size: DSidebarMenuButtonSize.regular,
      iconSize: touch ? 22 : 18,
      icon: Center(
        child: open
            ? RotatedBox(
                quarterTurns: 2,
                child: DIcon(
                  DIcons.chevronDown,
                  size: touch ? 13 : 11,
                  color: quiet,
                ),
              )
            : const DIcon(DIcons.ellipsisVertical, size: 16),
      ),
      expanded: open,
      onPressed: onToggle,
      child: open
          ? Text(
              context.l10n.less,
              style: TextStyle(fontSize: touch ? 14 : 12, color: quiet),
            )
          : Text(context.l10n.more),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.section,
    required this.collapsed,
    required this.inSheet,
  });
  final bool inSheet;
  final SidebarSection section;
  final bool collapsed;

  Widget _content(BuildContext context, DIconData icon, Widget label) {
    if (inSheet) return ExcludeSemantics(child: label);
    final instance = ShellScope.read(context).currentInstance;
    if (context.isTouch && icon != DIcons.arrowUp) {
      return Row(
        spacing: DSpacing.sm,
        children: [
          if (section.id == 'community' && instance != null)
            ForumIdentityHeader(
              size: 18,
              name: instance.title,
              iconUrl: instance.iconUrl,
              monogram: instance.monogram,
              accentColor: instance.accentColor,
            )
          else
            DIcon(section.id == 'tags' ? DIcons.tag : DIcons.folder, size: 16),
          Expanded(child: ExcludeSemantics(child: label)),
          DIcon(icon, size: 10),
        ],
      );
    }
    return Row(
      spacing: DSpacing.sm,
      children: [
        DIcon(
          icon,
          size: context.isTouch ? 22 : 18,
          color: DTokens.of(context).foreground.withValues(alpha: .7),
        ),
        Expanded(child: ExcludeSemantics(child: label)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final unreadDescription = section.unreadCount > 0
        ? context.l10n.unreadInstancesidebar(section.unreadCount)
        : '';
    final description = context.l10n.messageInstancesidebar(
      (collapsed).toString(),
      ((collapsed) ? (context.l10n.expand) : '').toString(),
      (section.title).toString(),
      (unreadDescription).toString(),
      ((!(collapsed)) ? (context.l10n.collapse) : '').toString(),
    );
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: DSpacing.xs,
      children: [
        Flexible(
          child: Text(
            section.title,
            maxLines: MediaQuery.textScalerOf(context).scale(14) > 14 ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (section.unreadCount > 0)
          DBadge(
            key: ValueKey('sidebar-section-unread-${section.id}'),
            size: DBadgeSize.compact,
            backgroundColor: Theme.of(context).discourse.success,
            foregroundColor: Theme.of(context).discourse.notificationForeground,
            child: Text(
              section.unreadCount > 99 ? '99+' : '${section.unreadCount}',
            ),
          ),
      ],
    );
    final expandIcon = Directionality.of(context) == TextDirection.rtl
        ? DIcons.chevronLeft
        : DIcons.chevronRight;
    final action =
        section.headerActionsBuilder != null ||
            (!section.actionAboveHeader && section.onAction != null)
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (section.headerActionsBuilder != null)
                section.headerActionsBuilder!(context),
              if (!section.actionAboveHeader && section.onAction != null)
                DTooltip(
                  message: section.actionLabel ?? section.title,
                  shortcut: section.actionShortcut == null
                      ? null
                      : DShortcut(section.actionShortcut!),
                  child: DSidebarMenuAction(
                    semanticLabel: section.actionLabel ?? section.title,
                    onPressed: section.onAction,
                    child: DIcon(section.actionIcon ?? DIcons.plus, size: 16),
                  ),
                ),
            ],
          )
        : null;
    final header = section.collapsible
        ? DCollapsibleTrigger(
            semanticLabel: description,
            child: DSidebarGroupLabel(
              child: _content(
                context,
                collapsed ? expandIcon : DIcons.chevronDown,
                label,
              ),
            ),
          )
        : DSidebarGroupLabel(child: label);
    return Row(
      children: [
        Expanded(child: header),
        ?action,
      ],
    );
  }
}

/// Shared destination presentation for forum navigation and appearance previews.
Widget _forumMenuMark(BuildContext context, Widget art) => DAvatar(
  dimension: 34,
  decorative: true,
  border: false,
  fallback: DAvatarFallback(
    backgroundColor: DTokens.of(context).raisedBackground,
    child: art,
  ),
);

class SidebarDestinationTile extends StatelessWidget {
  const SidebarDestinationTile({
    super.key,
    required this.destination,
    required this.selected,
    this.loading = false,
    required this.badge,
    this.navigation = false,
    this.iconSize = 16,
    this.quiet = false,
    this.forumMenu = false,
    this.reorderable = false,
    this.focusNode,
    required this.onTap,
    this.onSecondaryTap,
  });
  final SidebarDestination destination;
  final bool selected;
  final bool loading;
  final SidebarBadge badge;
  final bool navigation;
  final double iconSize;
  final bool quiet;
  final bool forumMenu;

  /// Whether a touch long press on this row starts a reordering drag, which
  /// the link context menu must then leave to the reorderable list.
  final bool reorderable;

  /// Borrowed; lets the section hand focus to this row.
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onSecondaryTap;

  Widget _prefixArt(BuildContext context) {
    final theme = Theme.of(context);
    final artSize = context.isTouch ? 22.0 : 18.0;

    if (loading) {
      return SizedBox.square(
        key: ValueKey('sidebar-destination-loading-${destination.id}'),
        dimension: 16.0,
        child: DSkeletonRegion(
          semanticsLabel: context.l10n.loadingInstancesidebarValue(
            (destination.label).toString(),
          ),
          color: skeletonFill(context, on: SkeletonSurface.row),
          child: const DSkeleton.circle(diameter: 16),
        ),
      );
    }

    if (destination.prefixBuilder case final builder?) {
      return builder(context, artSize);
    }

    if (destination.avatarUrl case final url?) {
      return DAvatar.frame(
        child: SizedBox(
          width: artSize,
          height: artSize,
          child: AvatarImage(
            url: url,
            size: artSize,
            fallback: ColoredBox(color: theme.shell.floating),
          ),
        ),
      );
    }

    if (destination.emoji case final emoji?) {
      final controller = ShellScope.read(context);
      final siteUrl = controller.currentInstance?.url;
      if (siteUrl != null) {
        return EmojiImage(
          url: controller.emojiUrlFor(siteUrl, emoji),
          size: 16.0,
          alt: ':$emoji:',
          style: theme.textTheme.labelSmall,
        );
      }
    }

    if (destination.color case final color?) {
      final size = context.isTouch ? 12.0 : 10.0;
      return Container(
        key: ValueKey('sidebar-prefix-${destination.id}'),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(size / 5),
        ),
      );
    }

    return DIcon(
      destination.icon,
      size: quiet ? 14 : iconSize,
      color: quiet ? theme.discourse.whisper : destination.iconColor,
    );
  }

  Widget _prefix(BuildContext context) {
    final art = _prefixArt(context);
    final badge = destination.prefixBadgeIcon;
    if (badge == null) return art;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        art,
        Positioned(top: -3, right: -3, child: DIcon(badge, size: 9)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final badge = destination.badge ?? this.badge;
    final trailingLabel = destination.trailingLabel;
    final action = onSecondaryTap ?? destination.onSecondaryTap;
    final description = destination.semanticDescription;
    final count = badge.isVisible && !badge.dot ? badge.count : null;
    final dotLabel = badge.urgent
        ? context.l10n.unreadMentions
        : context.l10n.unread;
    // The trailing texts sit beside the button, outside its node, so they are
    // spoken as part of its name instead: otherwise a screen reader stops on
    // a bare number before it reaches the destination the number belongs to.
    // The count wording matches the forum tab badges; the drafts count is
    // not unread activity, so it stays a plain number as in the user menu.
    final semanticDetails = [
      ?description,
      ?trailingLabel,
      if (count != null)
        destination.id == 'drafts'
            ? '$count'
            : context.l10n.messageInstancesidebarValue(
                count,
                ((count == 1) ? (context.l10n.unreadItem) : '').toString(),
                ((!(count == 1)) ? (context.l10n.unreadItems) : '').toString(),
              ),
    ];
    Widget tile = DSidebarMenuItem(
      badge: trailingLabel != null || count != null
          ? DSidebarMenuBadge(
              child: ExcludeSemantics(
                child: Wrap(
                  spacing: 4,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (trailingLabel != null)
                      Text(
                        trailingLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (count != null)
                      Text(
                        '$count',
                        // Mockup --text-muted maps to --primary-medium.
                        style: TextStyle(color: theme.discourse.whisper),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            )
          : null,
      action:
          destination.hoverActionBuilder?.call(context) ??
          (action == null
              ? null
              : DSidebarMenuAction(
                  semanticLabel: destination.trailingIcon == DIcons.plus
                      ? context.l10n.saveSidebarItem(destination.label)
                      : context.l10n.openInstancesidebar(destination.label),
                  onPressed: destination.enabled ? action : null,
                  child: DIcon(
                    destination.trailingIcon ?? DIcons.chevronRight,
                    size: 16,
                  ),
                )),
      child: DSidebarMenuButton(
        focusNode: focusNode,
        size: DSidebarMenuButtonSize.regular,
        isActive: selected,
        variant: navigation
            ? DSidebarMenuButtonVariant.navigation
            : DSidebarMenuButtonVariant.menu,
        onPressed: destination.enabled ? onTap : null,
        iconSize: forumMenu && !quiet ? 34 : (context.isTouch ? 22 : 18),
        icon: forumMenu && !quiet
            ? _forumMenuMark(context, _prefix(context))
            : Center(child: _prefix(context)),
        // A label replaces the row's own text semantics, dot included.
        semanticLabel: semanticDetails.isEmpty
            ? null
            : [
                destination.label,
                ...semanticDetails,
                if (badge.isVisible && badge.dot) dotLabel,
              ].join(', '),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                destination.label,
                style: quiet
                    ? TextStyle(fontSize: 14, color: theme.discourse.whisper)
                    : null,
                maxLines: MediaQuery.textScalerOf(context).scale(14) > 14
                    ? 2
                    : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (destination.labelSuffixBuilder case final builder?)
              builder(
                context,
                DControlStyle.fontSize(
                  DSidebarMenuButtonSize.regular,
                  context: context,
                ),
              ),
            if (badge.isVisible && badge.dot)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: DNotificationDot(
                  key: ValueKey('sidebar-badge-${destination.id}'),
                  semanticLabel: dotLabel,
                  color: badge.urgent
                      ? theme.discourse.success
                      : theme.discourse.unreadIndicator,
                ),
              ),
          ],
        ),
      ),
    );
    if (!destination.enabled) return tile;
    if (destination.contextMenuBuilder case final builder?) {
      tile = builder(context, tile);
    }
    if (destination.url case final url?) {
      return LinkTarget(
        url: url,
        title: destination.label,
        longPressEnabled: !reorderable,
        child: tile,
      );
    }
    if (destination.onTap != null) return tile;
    return LinkTarget.content(
      content: destination.id == 'groups'
          ? ContentRoute.group(const GroupRoute.directory())
          : ContentRoute.fromDestination(destination),
      longPressEnabled: !reorderable,
      child: tile,
    );
  }
}
