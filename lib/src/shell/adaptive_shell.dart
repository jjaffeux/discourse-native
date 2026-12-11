import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show AppExitType;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_shortcuts.dart';

import '../data/mobile_dock_hint_store.dart';
import '../data/sidebar_width_store.dart';

import '../foundation/icons/d_icons.dart';
import '../models/bookmark.dart';
import '../models/content_route.dart';
import '../plugin_api/plugin_scope.dart';
import '../theme/app_theme.dart';
import 'account_menu_scope.dart';
import 'bookmark_ui.dart';
import 'composer/panel.dart';
import 'composer/presentation.dart';
import 'composer/presentation_scope.dart';
import 'content_navigation_controls.dart';
import 'desktop_navigation.dart';
import 'desktop_panels.dart';

import 'desktop_panels_layout.dart';
import 'empty_state.dart';
import 'forum_theme_surfaces.dart';
import 'instance_actions.dart';
import 'instance_rail.dart';
import 'instance_sidebar.dart';
import 'keyboard_navigation.dart';
import 'keyboard_shortcuts_help.dart';
import 'main_content.dart';
import 'mobile_dock_panel_scope.dart';
import 'mobile_shell.dart';
import 'network_status_banner.dart';
import 'platform.dart';
import 'reader_content_bounds.dart';
import 'resizable_pane.dart';
import 'shell_controller.dart';
import 'shell_metrics.dart';
import 'shell_panel.dart';
import 'shell_scope.dart';
import 'shell_search_controller.dart';
import 'skeleton_fill.dart';
import 'title_bar.dart';
import 'topic_presentation.dart';
import 'user_menu_button.dart';
import 'user_menu_message.dart';

typedef _ForumBoundarySnapshot = ({
  String? privateForumTitle,
  String? unavailableForumTitle,
  bool connecting,
  bool retrying,
  String? error,
});

class AdaptiveShell extends StatefulWidget {
  const AdaptiveShell({super.key});

  static const double railWidth = 53;
  static const double compactRailWidth = 53;

  /// The mockup's sidebar transition.
  static const sidebarRevealDuration = Duration(milliseconds: 220);
  static const double sidebarWidth = 208 + workspacePanelGap;
  // ResizablePane includes the gutter in its width.
  static const double sidebarMinWidth = 200 + workspacePanelGap;
  static const double mainContentMinWidth = 320;

  @override
  State<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends State<AdaptiveShell> {
  static const SidebarWidthStore _sidebarWidthStore = SidebarWidthStore();
  late final PanelWidthController _sidebarWidth;
  // A forum's gate replaces the forum shell while it is
  // shown. The sidebar and panel layouts belong to the window, so they are
  // held here to be found as they were when a forum comes back. Unlike the
  // widths above, they are not persisted.
  final _sidebarExpanded = ValueNotifier<bool?>(null);
  final _panelsLayout = DesktopPanelsLayout();
  VoidCallback? _cancelPendingReply;

  @override
  void initState() {
    super.initState();
    _sidebarWidth = PanelWidthController(
      initialWidth: AdaptiveShell.sidebarWidth,
      minimumWidth: AdaptiveShell.sidebarMinWidth,
      readWidth: _sidebarWidthStore.read,
      writeWidth: _sidebarWidthStore.write,
    );
    HardwareKeyboard.instance.addHandler(_handleShortcut);
  }

  @override
  void dispose() {
    _cancelPendingReply?.call();
    HardwareKeyboard.instance.removeHandler(_handleShortcut);

    _sidebarWidth.dispose();
    _sidebarExpanded.dispose();
    _panelsLayout.dispose();
    super.dispose();
  }

  bool _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    // A dialog, sheet or picker above the shell owns the keyboard: a shortcut
    // must neither act on the shell underneath it nor be swallowed on its way
    // to the modal. Focus alone cannot tell, because a modal whose content
    // takes no focus leaves primary focus on a scope node.
    if (Navigator.of(context).canPop()) return false;
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    final focusedRoute = focusedContext == null
        ? null
        : ModalRoute.of(focusedContext);
    if (focusedRoute is PopupRoute &&
        focusedRoute.settings is! ReadingRouteSettings) {
      return false;
    }

    final keyboard = HardwareKeyboard.instance;
    final controller = ShellScope.read(context);
    if (refreshTabShortcutForPlatform(
      defaultTargetPlatform,
    ).accepts(event, keyboard)) {
      if (!controller.canRefreshCurrentTab) return false;
      unawaited(controller.refreshCurrentTab());
      return true;
    }
    final backShortcut = contentBackShortcutForPlatform(defaultTargetPlatform);
    if (backShortcut.accepts(event, keyboard)) {
      if (_focusOwnsHistoryShortcut(backShortcut)) return false;
      return controller.rootMode == ShellRootMode.forum &&
          controller.canPopContent &&
          controller.handleBack(canReturnToSidebar: false);
    }
    final forwardShortcut = contentForwardShortcutForPlatform(
      defaultTargetPlatform,
    );
    if (forwardShortcut.accepts(event, keyboard)) {
      if (_focusOwnsHistoryShortcut(forwardShortcut)) return false;
      return controller.handleForward();
    }
    if (newTopicShortcut.accepts(event, keyboard)) {
      if (controller.rootMode != ShellRootMode.forum ||
          !controller.canCreateTopicFromSidebar ||
          _formControlHasFocus) {
        return false;
      }
      unawaited(controller.openNewTopicFromSidebar());
      return true;
    }

    if (topicReplyShortcut.accepts(event, keyboard)) {
      if (controller.rootMode != ShellRootMode.forum ||
          controller.currentContent?.isTopic != true ||
          _formControlHasFocus) {
        return false;
      }
      if (controller.canReplyHere) {
        controller.openReply();
        return true;
      }
      if (controller.currentTopic == null && controller.currentTopicLoading) {
        _replyWhenLoaded(controller);
        return true;
      }
      return false;
    }

    if (topicBookmarkShortcut.accepts(event, keyboard)) {
      final instance = controller.currentInstance;
      final topic = controller.currentTopic;
      if (controller.rootMode != ShellRootMode.forum ||
          controller.currentContent?.isTopic != true ||
          instance == null ||
          instance.user == null ||
          topic == null ||
          _formControlHasFocus ||
          controller.bookmarkWriteInFlight(
            siteUrl: instance.url,
            topicId: topic.id,
            targetType: BookmarkTargetType.topic,
            targetId: topic.id,
          )) {
        return false;
      }
      unawaited(
        showTopicBookmarkMenu(
          context: context,
          controller: controller,
          siteUrl: instance.url,
          topic: topic,
        ),
      );
      return true;
    }

    if (const CharacterActivator('/').accepts(event, keyboard) &&
        controller.rootMode == ShellRootMode.forum &&
        (controller.currentContent?.isTopic == true ||
            controller.currentContent?.isTopicList == true) &&
        !_formControlHasFocus) {
      controller.search.requestFocus(mode: SearchFocusMode.contextual);
      return true;
    }

    for (final mode in SearchFocusMode.values) {
      if (searchShortcutForPlatform(
        defaultTargetPlatform,
        contextual: mode == SearchFocusMode.contextual,
      ).accepts(event, keyboard)) {
        if (controller.rootMode != ShellRootMode.forum) return false;
        controller.search.requestFocus(mode: mode);
        return true;
      }
    }

    final usesMetaModifier = defaultTargetPlatform == TargetPlatform.macOS;
    final modifierPressed = usesMetaModifier
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    if (!modifierPressed) return false;

    final secondaryModifierPressed = usesMetaModifier
        ? keyboard.isControlPressed
        : keyboard.isMetaPressed;
    if (keyboard.isAltPressed || secondaryModifierPressed) return false;

    if (keyboard.isShiftPressed) {
      if (event.logicalKey == LogicalKeyboardKey.keyT) {
        return _reopenClosedTab(controller);
      }
      return false;
    }

    if (_handleSidebarActionShortcut(event, keyboard, controller)) return true;

    if (event.logicalKey == LogicalKeyboardKey.keyT) {
      return _openTab(controller);
    }
    if (event.logicalKey == LogicalKeyboardKey.keyW) {
      if (_focusOwnsCloseShortcut) return false;
      return _closeCurrentTab(controller);
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return _selectAdjacentTab(controller, -1);
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      return _selectAdjacentTab(controller, 1);
    }

    final shortcutIndex = forumSwitchShortcutKeys.indexOf(event.logicalKey);
    if (shortcutIndex < 0 || !controller.forumTabsEnabled) return false;

    final forumIndex = shortcutIndex;
    if (forumIndex >= controller.instances.length) {
      return false;
    }
    controller.selectInstance(forumIndex);
    return true;
  }

  void _replyWhenLoaded(ShellController controller) {
    _cancelPendingReply?.call();
    final route = controller.currentContent;
    final site = controller.currentInstance?.url;
    final tab = controller.activeTabId;
    final composer = controller.visibleComposer;
    late final VoidCallback listener;
    void cancel() {
      controller.removeListener(listener);
      _cancelPendingReply = null;
    }

    bool stillCurrent() =>
        mounted &&
        controller.rootMode == ShellRootMode.forum &&
        controller.currentContent?.destination.identity ==
            route?.destination.identity &&
        controller.currentInstance?.url == site &&
        controller.activeTabId == tab &&
        identical(controller.visibleComposer, composer);

    listener = () {
      if (!stillCurrent()) {
        cancel();
        return;
      }
      if (controller.currentTopicLoading) return;
      cancel();
      // Loading notifies listeners while the reader is rebuilding. Open the
      // editor after that frame, only if the original topic still owns input.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!stillCurrent() ||
            !controller.canReplyHere ||
            Navigator.of(context).canPop() ||
            _formControlHasFocus) {
          return;
        }
        final focusedContext = FocusManager.instance.primaryFocus?.context;
        final focusedRoute = focusedContext == null
            ? null
            : ModalRoute.of(focusedContext);
        if (focusedRoute is PopupRoute &&
            focusedRoute.settings is! ReadingRouteSettings) {
          return;
        }
        controller.openReply();
      });
    };
    _cancelPendingReply = cancel;
    controller.addListener(listener);
  }

  bool _openTab(ShellController controller) {
    if (!controller.forumTabsEnabled) return false;
    if (!controller.canCreateTab) return false;
    controller.createTab();
    return true;
  }

  bool _closeCurrentTab(ShellController controller) {
    if (!controller.forumTabsEnabled) return false;
    final tabCount = controller.tabsForCurrentForum.length;
    if (tabCount == 1) {
      unawaited(
        ServicesBinding.instance.exitApplication(AppExitType.cancelable),
      );
      return true;
    }

    final activeTabId = controller.activeTabId;
    if (activeTabId == null) return false;
    controller.closeTab(activeTabId);
    return true;
  }

  bool _handleSidebarActionShortcut(
    KeyEvent event,
    HardwareKeyboard keyboard,
    ShellController controller,
  ) {
    if (controller.rootMode != ShellRootMode.forum) return false;

    for (final section in PluginScope.of(
      context,
    ).registry.sidebarSections(context)) {
      final shortcut = section.actionShortcut;
      final action = section.onAction;
      if (shortcut?.accepts(event, keyboard) == true && action != null) {
        action();
        return true;
      }
    }
    return false;
  }

  bool _reopenClosedTab(ShellController controller) {
    if (!controller.forumTabsEnabled) return false;
    return controller.reopenClosedTab();
  }

  bool _selectAdjacentTab(ShellController controller, int offset) {
    if (!controller.forumTabsEnabled || _formControlHasFocus) return false;

    final tabs = controller.tabsForCurrentForum
        .where((tab) => tab.panel == controller.activeTab?.panel)
        .map((tab) => tab.id)
        .toList();
    final activeTabId = controller.activeTabId;
    if (tabs.length < 2 || activeTabId == null) return false;

    final activeIndex = tabs.indexOf(activeTabId);
    if (activeIndex < 0) return false;
    final targetId = tabs[(activeIndex + offset) % tabs.length];
    controller.selectTab(targetId);
    return true;
  }

  // App commands follow the active topic, including when focus is on a nested
  // Navigator's scope. Editable controls still own their keyboard input.
  bool get _formControlHasFocus =>
      !navigationShortcutsAllowed(context, matchFocusRoute: false);

  // Off macOS the history chords are Alt+Arrow, which text fields also bind
  // to caret movement. Handlers here run before the focus tree, not instead
  // of it, so claiming the chord would move the caret and leave the page in
  // one keystroke.
  bool _focusOwnsHistoryShortcut(SingleActivator shortcut) =>
      shortcut.alt && _formControlHasFocus;

  // The composer binds the close chord to closing itself. Handlers here run
  // before the focus tree, not instead of it, so claiming the chord as well
  // would also close the tab under the composer, or quit the app when that
  // tab is the last one.
  bool get _focusOwnsCloseShortcut {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    // A detached focus cannot be searched (see navigationShortcutsAllowed),
    // and closing the tab, or the app, on a guess is the worse failure.
    if (!focusContext.mounted ||
        (focusContext is Element &&
            focusContext.renderObject?.attached != true)) {
      return true;
    }
    return focusContext.findAncestorWidgetOfExactType<ComposerPanel>() != null;
  }

  @override
  Widget build(BuildContext context) {
    return ReadingShortcuts(
      commands: {
        ReadingCommand.back: () {
          final controller = ShellScope.read(context);
          if (controller.rootMode != ShellRootMode.forum) return false;
          final handled = controller.handleBack(
            canReturnToSidebar: ShellLayout.forWidth(
              MediaQuery.sizeOf(context).width,
            ).isCompact,
          );
          if (handled) FocusManager.instance.primaryFocus?.unfocus();
          return handled;
        },
        ReadingCommand.help: () {
          unawaited(showKeyboardShortcuts(context));
          return true;
        },
      },
      child: TopicPresentationPreferences(
        child: AccountMenuScope(
          child: ComposerPresentationHost(
            panelsLayout: _panelsLayout,
            child: NetworkStatusBanner(child: _buildShell(context)),
          ),
        ),
      ),
    );
  }

  Widget _buildShell(BuildContext context) {
    return ShellSelector<_ForumBoundarySnapshot>(
      select: (controller) {
        final instance = controller.currentInstance;
        final forumMode = controller.rootMode == ShellRootMode.forum;
        final privateForum =
            forumMode &&
            controller.loadStatus == InstanceLoadStatus.ready &&
            instance?.loginRequired == true &&
            instance?.isConnected == false;
        final unavailableForum =
            forumMode &&
            controller.loadStatus == InstanceLoadStatus.ready &&
            instance != null &&
            controller.currentForumUnavailable;
        return (
          privateForumTitle: privateForum ? instance!.title : null,
          unavailableForumTitle: unavailableForum ? instance.title : null,
          connecting: privateForum && controller.connecting,
          retrying: unavailableForum && controller.retryingCurrentForum,
          error: privateForum ? controller.connectError : null,
        );
      },
      builder: (context, boundary, _) {
        if (boundary.unavailableForumTitle case final siteTitle?) {
          return Scaffold(
            body: _ForumBoundaryShell(
              child: _UnavailableForum(
                siteTitle: siteTitle,
                retrying: boundary.retrying,
              ),
            ),
          );
        }
        if (boundary.privateForumTitle case final siteTitle?) {
          return Scaffold(
            body: _ForumBoundaryShell(
              child: _PrivateForumSignIn(
                siteTitle: siteTitle,
                connecting: boundary.connecting,
                error: boundary.error,
              ),
            ),
          );
        }

        return _buildScaffold(context);
      },
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final mobile = ShellScope.read(context).mobileNavigationEnabled;
    return _ShellScaffold(
      mobile: mobile,
      body: ForumWindowBackground(
        mobile: mobile,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final layout = ShellLayout.forWidth(constraints.maxWidth);
            final shell = mobile
                ? const _MobileShell()
                : _WideShell(
                    layout: layout,
                    sidebarWidth: _sidebarWidth,
                    sidebarExpanded: _sidebarExpanded,
                    panelsLayout: _panelsLayout,
                    atWindowEdge: true,
                  );
            return Stack(
              children: [
                Positioned.fill(
                  child: Column(children: [Expanded(child: shell)]),
                ),
                ...PluginScope.of(context).registry.shellOverlays(context),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Keeps the phone shell full-height for sheets that handle their own keyboard.
class _ShellScaffold extends StatefulWidget {
  const _ShellScaffold({required this.mobile, required this.body});

  final bool mobile;
  final Widget body;

  @override
  State<_ShellScaffold> createState() => _ShellScaffoldState();
}

class _ShellScaffoldState extends State<_ShellScaffold> {
  // A dismissed sheet or replaced composer can leave the keyboard retracting
  // over the next page. Keep that page and its dock at their resting positions
  // until the inset clears or starts rising for a new input.
  double? _detachedKeyboard;
  Object? _composerVisit;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_restoreKeyboardForInput);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_restoreKeyboardForInput);
    super.dispose();
  }

  void _restoreKeyboardForInput() {
    if (_detachedKeyboard == null) return;
    final editor = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editor == null ||
        editor.widget.readOnly ||
        editor.context.findAncestorStateOfType<_ShellScaffoldState>() != this) {
      return;
    }
    // The IME can be claimed by another input before it reports a new inset.
    setState(() => _detachedKeyboard = null);
  }

  @override
  Widget build(BuildContext context) => ShellSelector(
    select: (shell) => (
      route: shell.currentContent,
      sidebarOpen: shell.mobileNavigation.sidebarOpen,
      panelRoot:
          shell.mobileNavigation.atRoot &&
          shell.mobileNavigation.tab.panelOwner != null,
      visit: shell.mobileNavigation.entryId,
    ),
    builder: (context, state, _) {
      final route = state.route;
      final registry = PluginScope.of(context).registry;
      final pageSheet =
          widget.mobile &&
          !state.sidebarOpen &&
          route != null &&
          (route.isGlobalSearch ||
              route.isTopic ||
              route.isPage(CorePage.dashboard) ||
              route.isPage(CorePage.review) ||
              registry.usesMobilePageSheet(context, route));
      final composerVisit =
          pageSheet && registry.ownsMobileComposer(context, route)
          ? state.visit
          : null;
      final leftComposer =
          _composerVisit != null && _composerVisit != composerVisit;
      _composerVisit = composerVisit;
      return _buildScaffold(
        context,
        keepFullHeight:
            pageSheet || widget.mobile && !state.sidebarOpen && state.panelRoot,
        searchOwnsKeyboard: pageSheet && route.isGlobalSearch,
        leftComposer: leftComposer,
      );
    },
  );

  Widget _buildScaffold(
    BuildContext context, {
    required bool keepFullHeight,
    required bool searchOwnsKeyboard,
    required bool leftComposer,
  }) {
    final media = MediaQuery.of(context);
    if (widget.mobile) {
      final keyboard = media.viewInsets.bottom;
      final retracting = keyboard > 0 && keyboard <= (_detachedKeyboard ?? 0);
      _detachedKeyboard =
          searchOwnsKeyboard ||
              ComposerPresentationScope.hasMobileSheetOf(context) ||
              leftComposer && keyboard > 0 ||
              retracting
          ? keyboard
          : null;
    } else {
      _detachedKeyboard = null;
    }
    return MediaQuery(
      data: _detachedKeyboard == null
          ? media
          : media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: 0),
              padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
            ),
      child: Scaffold(
        resizeToAvoidBottomInset: !keepFullHeight,
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: EdgeInsets.only(
            bottom:
                widget.mobile &&
                    !keepFullHeight &&
                    _detachedKeyboard == null &&
                    media.viewInsets.bottom > 0
                ? 1
                : 0,
          ),
          child: widget.body,
        ),
      ),
    );
  }
}

class _ForumBoundaryShell extends StatelessWidget {
  const _ForumBoundaryShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (ShellScope.read(context).mobileNavigationEnabled) {
      return ForumWindowBackground(
        mobile: true,
        child: SafeArea(
          bottom: defaultTargetPlatform == TargetPlatform.android,
          child: MobileForumRoot(content: child, boundary: true),
        ),
      );
    }
    return Column(
      children: [
        const ShellTitleBar(showControls: false),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final layout = ShellLayout.forWidth(constraints.maxWidth);
              final railWidth = layout.isCompact
                  ? AdaptiveShell.compactRailWidth
                  : AdaptiveShell.railWidth;
              return Row(
                children: [
                  SizedBox(width: railWidth, child: const InstanceRail()),
                  Expanded(child: ShellPanel(child: child)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PrivateForumSignIn extends StatelessWidget {
  const _PrivateForumSignIn({
    required this.siteTitle,
    required this.connecting,
    required this.error,
  });

  final String siteTitle;
  final bool connecting;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ShellScope.read(context);

    return ColoredBox(
      key: const ValueKey('private-forum-gate'),
      color: ForumWindowBackground.surfaceColor(context, theme.shell.content),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DIcon(
                    DIcons.lock,
                    size: 48,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.signInToContinue,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.isAPrivateForumSignInToViewItsTopicsAnd(
                      (siteTitle).toString(),
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (error case final message?) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DIcon(
                              DIcons.triangleExclamation,
                              size: 18,
                              color: theme.colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                message,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  DButton(
                    key: const ValueKey('private-forum-sign-in'),
                    label: Text(context.l10n.signIn),
                    onPressed: () =>
                        unawaited(controller.connectCurrentInstance()),
                    icon: const DIcon(DIcons.upRightFromSquare),
                    variant: DButtonVariant.primary,
                    loading: connecting,
                    loadingLabel: Text(context.l10n.signingIn),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnavailableForum extends StatelessWidget {
  const _UnavailableForum({required this.siteTitle, required this.retrying});

  final String siteTitle;
  final bool retrying;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ShellScope.read(context);

    return ColoredBox(
      key: const ValueKey('unavailable-forum-gate'),
      color: ForumWindowBackground.surfaceColor(context, theme.shell.content),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        shape: BoxShape.circle,
                      ),
                      child: DIcon(
                        DIcons.triangleExclamation,
                        size: 32,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      siteTitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      context
                          .l10n
                          .weCouldnTReachThisCommunityCheckItsAddressOrYour,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: DSpacing.controlGap,
                      runSpacing: 12,
                      children: [
                        DButton(
                          key: const ValueKey('unavailable-forum-retry'),
                          label: Text(context.l10n.tryAgain),
                          onPressed: () =>
                              unawaited(controller.retryCurrentForum()),
                          icon: const DIcon(DIcons.arrowsRotate),
                          variant: DButtonVariant.primary,
                          loading: retrying,
                          loadingLabel: Text(context.l10n.tryingAgain),
                        ),
                        DButton(
                          key: const ValueKey('unavailable-forum-remove'),
                          label: Text(context.l10n.removeForum),
                          onPressed: () {
                            final instance = controller.currentInstance;
                            if (instance != null) {
                              unawaited(
                                confirmInstanceRemoval(context, instance),
                              );
                            }
                          },
                          icon: const DIcon(DIcons.trashCan),
                          variant: DButtonVariant.destructive,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileShell extends StatefulWidget {
  const _MobileShell();

  @override
  State<_MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<_MobileShell> {
  static const _dockHintStore = MobileDockHintStore();
  final _dockPanelOut = ValueNotifier(false);
  final _dockPeek = DMobileDockPeek(showHintOnce: _dockHintStore.showOnce);

  // On a phone what a toast says is said by the bar; the toasts it does not
  // take, and every toast once the phone shell has gone, are cards.
  DToastController? _toasts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final toasts = DToast.maybeOf(context);
    if (identical(toasts, _toasts)) return;
    _releaseToasts();
    _toasts = toasts?..teller = _dockPeek.sayToast;
  }

  void _releaseToasts() {
    final toasts = _toasts;
    if (toasts != null && toasts.teller == _dockPeek.sayToast) {
      toasts.teller = null;
    }
    _toasts = null;
  }

  @override
  void dispose() {
    _releaseToasts();
    _dockPeek.dispose();
    _dockPanelOut.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DMobileDockPeek.scope(
    peek: _dockPeek,
    child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // A composer's sheet and the bar's panel each take the back themselves.
        if (ComposerPresentationScope.hasMobileSheetOf(context) ||
            _dockPanelOut.value) {
          return;
        } else if (!ShellScope.read(context).handleBack()) {
          unawaited(SystemNavigator.pop());
        }
      },
      child: MobileDockPanelScope(
        out: _dockPanelOut,
        child: ForumWindowBackground(
          mobile: true,
          child: ShellSelector<bool>(
            select: (shell) =>
                shell.currentContent?.isGlobalSearch == true &&
                !shell.mobileNavigation.sidebarOpen,
            builder: (context, searchOpen, child) => SafeArea(
              bottom:
                  defaultTargetPlatform == TargetPlatform.android &&
                  !searchOpen,
              child: child!,
            ),
            child:
                ShellSelector<
                  ({InstanceLoadStatus loadStatus, bool hasInstances})
                >(
                  select: (shell) => (
                    loadStatus: shell.loadStatus,
                    hasInstances: shell.hasInstances,
                  ),
                  builder: (context, state, _) {
                    Widget homeStatus(Widget child) => Row(
                      children: [
                        const SizedBox(
                          width: AdaptiveShell.railWidth,
                          child: InstanceRail(),
                        ),
                        Expanded(child: child),
                      ],
                    );
                    if (state.loadStatus == InstanceLoadStatus.loading) {
                      return homeStatus(const _ShellLoadProgress());
                    }
                    if (state.loadStatus == InstanceLoadStatus.failed) {
                      return homeStatus(const _ShellLoadFailure());
                    }
                    if (!state.hasInstances) {
                      return homeStatus(const EmptyState());
                    }
                    return _PageComposerDock(
                      child: MobileForumRoot(
                        content: MainContent(
                          key: ComposerPresentationScope.contentKeyOf(context),
                          layout: ShellLayout.compact,
                        ),
                      ),
                    );
                  },
                ),
          ),
        ),
      ),
    ),
  );
}

// Clearance the title bar keeps from a docked sidebar.
const double _dockedTitleBarInset = 12;

// How far the card's avatar sits from where the rail centres it, so closing
// lands on the rail's avatar rather than jumping to it.
const double _profileAvatarRailShift = -13.5;

class _WideShell extends StatefulWidget {
  const _WideShell({
    required this.layout,
    required this.sidebarWidth,
    required this.sidebarExpanded,
    required this.panelsLayout,
    required this.atWindowEdge,
  });

  final ShellLayout layout;
  final PanelWidthController sidebarWidth;

  /// What the rail's toggle last chose for the sidebar, or null while the
  /// sidebar follows the window's width.
  final ValueNotifier<bool?> sidebarExpanded;
  final DesktopPanelsLayout panelsLayout;
  final bool atWindowEdge;

  @override
  State<_WideShell> createState() => _WideShellState();
}

class _WideShellState extends State<_WideShell>
    with SingleTickerProviderStateMixin {
  // Window constraints change on every resize tick, but the fixed-width rail
  // only needs new configuration when the sidebar opens or closes. Its own
  // selectors and inherited dependencies still update it normally.
  late final _expandedRail = _buildRail(true);
  late final _collapsedRail = _buildRail(false);
  // The panels take no configuration from this shell either, so its rebuilds
  // leave them to their own dependencies and constraints.
  late final _desktopPanels = DesktopPanels(layout: widget.panelsLayout);
  late final _sidebar = Builder(
    builder: (context) => InstanceSidebar(
      communityHeaderLeadingInset:
          !context.isTouch && ShellTitleBar.hasWindowChrome ? 40 : 0,
    ),
  );

  // Eased only from the rail's toggle: a window crossing the width breakpoint
  // is already moving everything under the pointer.
  late final _reveal = AnimationController(
    vsync: this,
    duration: AdaptiveShell.sidebarRevealDuration,
  )..addStatusListener(_revealStatusChanged);

  // Where a new reveal starts from when none is running.
  var _sidebarOpen = true;

  @override
  void initState() {
    super.initState();
    widget.sidebarExpanded.addListener(_sidebarChoiceChanged);
  }

  @override
  void didUpdateWidget(_WideShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sidebarExpanded == widget.sidebarExpanded) return;
    oldWidget.sidebarExpanded.removeListener(_sidebarChoiceChanged);
    widget.sidebarExpanded.addListener(_sidebarChoiceChanged);
  }

  @override
  void dispose() {
    widget.sidebarExpanded.removeListener(_sidebarChoiceChanged);
    _reveal.dispose();
    super.dispose();
  }

  void _sidebarChoiceChanged() {
    final open = widget.sidebarExpanded.value ?? _sidebarOpen;
    if (MediaQuery.disableAnimationsOf(context)) {
      _reveal.stop();
    } else if (open != _sidebarOpen || _reveal.isAnimating) {
      if (!_reveal.isAnimating) _reveal.value = _sidebarOpen ? 1 : 0;
      unawaited(_reveal.animateTo(open ? 1 : 0, curve: Curves.ease));
    }
    setState(() {});
  }

  // A settled shell draws from constants, so only the two transition edges
  // rebuild it.
  void _revealStatusChanged(AnimationStatus status) {
    if (!status.isAnimating) setState(() {});
  }

  Widget _buildRail(bool sidebarExpanded) => ShellSelector<bool>(
    select: (controller) =>
        controller.hasInstances && controller.rootMode == ShellRootMode.forum,
    builder: (context, available, _) => InstanceRail(
      showSidebarToggle: true,
      sidebarExpanded: available && sidebarExpanded,
      onToggleSidebar: available
          ? () => widget.sidebarExpanded.value = !sidebarExpanded
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final sidebarChoice = widget.sidebarExpanded.value;
    return LayoutBuilder(
      builder: (context, constraints) {
        final windowMaximum = math.max(
          AdaptiveShell.sidebarMinWidth,
          constraints.maxWidth -
              AdaptiveShell.railWidth -
              AdaptiveShell.mainContentMinWidth,
        );
        final sidebarExpanded =
            sidebarChoice ?? (context.isTouch || constraints.maxWidth >= 1100);
        _sidebarOpen = sidebarExpanded;
        final revealing = _reveal.isAnimating;
        final Animation<double> reveal = revealing
            ? _reveal
            : sidebarExpanded
            ? kAlwaysCompleteAnimation
            : kAlwaysDismissedAnimation;
        double dockedWidth() =>
            widget.sidebarWidth.effectiveWidth(maximum: windowMaximum);
        // While the sidebar moves the bar starts at its search field, and its
        // inset is zero, so only this box changes on each tick.
        double titleBarWidth() {
          final docked = AdaptiveShell.railWidth + dockedWidth();
          if (revealing) {
            final clear = ShellTitleBar.defaultLeadingInset;
            return constraints.maxWidth -
                (clear +
                    (docked + _dockedTitleBarInset - clear) * reveal.value);
          }
          return sidebarExpanded
              ? constraints.maxWidth - docked
              : constraints.maxWidth;
        }

        return ShellSelector<bool>(
          select: (shell) =>
              shell.rootMode == ShellRootMode.forum &&
              shell.currentInstance?.isConnected == true,
          builder: (context, showProfile, _) {
            final profileExtent = showProfile
                ? UserMenuButton.footerExtent(context) +
                      MediaQuery.paddingOf(context).bottom
                : 0.0;
            return Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: AdaptiveShell.railWidth,
                      child: Column(
                        children: [
                          SizedBox(height: MediaQuery.paddingOf(context).top),
                          SizedBox(
                            height: ShellTitleBar.heightFor(
                              context,
                              constraints.maxWidth,
                            ),
                          ),
                          Expanded(
                            child: RepaintBoundary(
                              child: sidebarExpanded
                                  ? _expandedRail
                                  : _collapsedRail,
                            ),
                          ),
                          SizedBox(height: profileExtent),
                        ],
                      ),
                    ),
                    Expanded(
                      child:
                          ShellSelector<
                            ({InstanceLoadStatus loadStatus, bool hasInstances})
                          >(
                            select: (controller) => (
                              loadStatus: controller.loadStatus,
                              hasInstances: controller.hasInstances,
                            ),
                            builder: (context, state, _) => switch (state
                                .loadStatus) {
                              InstanceLoadStatus.loading =>
                                const _ShellLoadProgress(),
                              InstanceLoadStatus.failed =>
                                const _ShellLoadFailure(),
                              InstanceLoadStatus.ready
                                  when state.hasInstances =>
                                DesktopHomeHeaderHost(
                                  child: DesktopNavigation(
                                    compact: !sidebarExpanded,
                                    showTrigger: sidebarChoice == null,
                                    sidebarReveal: reveal,
                                    contentWidth: revealing
                                        ? constraints.maxWidth -
                                              AdaptiveShell.railWidth -
                                              (sidebarExpanded
                                                  ? dockedWidth()
                                                  : 0)
                                        : null,
                                    header: ListenableBuilder(
                                      listenable: Listenable.merge([
                                        widget.sidebarWidth,
                                        reveal,
                                      ]),
                                      builder: (context, child) {
                                        final width = titleBarWidth();
                                        return SizedBox(
                                          height: ShellTitleBar.heightFor(
                                            context,
                                            width,
                                          ),
                                          child: OverflowBox(
                                            alignment:
                                                AlignmentDirectional.centerEnd,
                                            minWidth: width,
                                            maxWidth: width,
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: ShellTitleBar(
                                        panelsLayout: widget.panelsLayout,
                                        leadingInset: revealing
                                            ? 0
                                            : sidebarExpanded
                                            ? _dockedTitleBarInset
                                            : null,
                                      ),
                                    ),
                                    sidebar: Padding(
                                      padding: EdgeInsets.only(
                                        bottom: profileExtent,
                                      ),
                                      child: ResizablePane(
                                        controller: widget.sidebarWidth,
                                        edge: ResizablePaneEdge.trailing,
                                        resizeKey: 'sidebar',
                                        semanticsLabel:
                                            context.l10n.resizeSidebar,
                                        maximumWidth: windowMaximum,
                                        dividerWidth: 1,
                                        gap: context.isTouch
                                            ? 0
                                            : workspacePanelGap,
                                        child: DCard(
                                          border: false,
                                          spacing: 0,
                                          backgroundColor: Colors.transparent,
                                          child: Expanded(child: _sidebar),
                                        ),
                                      ),
                                    ),
                                    child: ReaderMotionScope(
                                      motion: _reveal,
                                      child: ShellWorkspace(
                                        atWindowEdge: widget.atWindowEdge,
                                        child: _PageComposerDock(
                                          child:
                                              !context.isTouch &&
                                                  ShellScope.read(
                                                    context,
                                                  ).forumTabsEnabled
                                              ? _desktopPanels
                                              : MainContent(
                                                  key:
                                                      ComposerPresentationScope.contentKeyOf(
                                                        context,
                                                      ),
                                                  layout: context.isTouch
                                                      ? widget.layout
                                                      : ShellLayout.expanded,
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              InstanceLoadStatus.ready => const Column(
                                children: [
                                  ShellTitleBar(),
                                  Expanded(child: EmptyState()),
                                ],
                              ),
                            },
                          ),
                    ),
                  ],
                ),
                if (showProfile)
                  PositionedDirectional(
                    start: 0,
                    bottom: 0,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        widget.sidebarWidth,
                        reveal,
                      ]),
                      builder: (context, child) {
                        final openWidth =
                            AdaptiveShell.railWidth +
                            dockedWidth() -
                            (context.isTouch ? 0 : workspacePanelGap);
                        final t = reveal.value;
                        final start =
                            (1 - t) *
                            _profileAvatarRailShift *
                            (Directionality.of(context) == TextDirection.rtl
                                ? -1
                                : 1);
                        return SizedBox(
                          width:
                              AdaptiveShell.railWidth +
                              (openWidth - AdaptiveShell.railWidth) * t,
                          height: profileExtent,
                          child: ClipRect(
                            clipBehavior: revealing ? Clip.hardEdge : Clip.none,
                            // Laid out at its open width whatever the strip
                            // shows of it, so closing covers the name rather
                            // than squeezing it.
                            child: OverflowBox(
                              alignment: AlignmentDirectional.centerStart,
                              minWidth: sidebarExpanded || revealing
                                  ? openWidth
                                  : null,
                              maxWidth: sidebarExpanded || revealing
                                  ? openWidth
                                  : null,
                              child: Transform.translate(
                                offset: Offset(revealing ? start : 0, 0),
                                child: child,
                              ),
                            ),
                          ),
                        );
                      },
                      child: SafeArea(
                        top: false,
                        left: false,
                        right: false,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: sidebarExpanded || revealing ? 8 : 0,
                            vertical: 6,
                          ),
                          child: UserMenuButton(
                            key: const ValueKey('desktop-profile-owner'),
                            cardReveal: reveal,
                            presentation: sidebarExpanded || revealing
                                ? UserMenuPresentation.profileCard
                                : UserMenuPresentation.profileRail,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Dock inside the content workspace so community navigation keeps its space.
class _PageComposerDock extends StatelessWidget {
  const _PageComposerDock({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => context.isTouch
      ? ComposerDock(
          key: ComposerPresentationScope.dockKeyOf(context),
          child: child,
        )
      : TopicWorkspace(child: child);
}

class _ShellLoadProgress extends StatelessWidget {
  const _ShellLoadProgress();

  static final _logo = rootBundle
      .loadString('assets/logo_mark.svg')
      .then(
        (svg) => DIconData(
          'discourse-logo',
          svg.replaceFirst('fill="#FFFFFF"', 'fill="currentColor"'),
          preserveColors: true,
        ),
      );

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: ForumWindowBackground.surfaceColor(
      context,
      Theme.of(context).shell.content,
    ),
    child: SafeArea(
      child: context.isTouch
          ? SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: UserMenuLoading(
                semanticsLabel: context.l10n.loading,
                surface: SkeletonSurface.page,
              ),
            )
          : Center(
              child: Semantics(
                label: context.l10n.loading,
                liveRegion: true,
                child: FutureBuilder<DIconData>(
                  future: _logo,
                  builder: (context, snapshot) => snapshot.hasData
                      ? DIcon(
                          snapshot.data!,
                          size: 96,
                          color: DTokens.of(context).foreground,
                          semanticLabel: context.l10n.discourse,
                        )
                      : const SizedBox.square(dimension: 96),
                ),
              ),
            ),
    ),
  );
}

class _ShellLoadFailure extends StatelessWidget {
  const _ShellLoadFailure();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ColoredBox(
      color: ForumWindowBackground.surfaceColor(context, theme.shell.content),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DIcon(
                    DIcons.triangleExclamation,
                    size: 48,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.couldnTLoadYourSites,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context
                        .l10n
                        .yourSavedSitesHaveNotBeenChangedTryLoadingThemAgain,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  DButton(
                    key: const ValueKey('instance-load-retry-panel'),
                    label: Text(context.l10n.retry),
                    onPressed: ShellScope.read(context).load,
                    icon: const DIcon(DIcons.arrowsRotate),
                    variant: DButtonVariant.primary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
