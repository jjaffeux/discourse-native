import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';

import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../models/emoji_preferences.dart';
import '../models/emoji_usage.dart';
import '../models/site_emoji.dart';
import '../theme/app_theme.dart';
import 'anchored_layout.dart';
import 'emoji.dart';
import 'emoji_picker_controller.dart';
import 'platform.dart';

Future<String?> showEmojiPicker({
  required BuildContext context,
  required String siteUrl,
  required EmojiUsageContext pickerContext,
  required EmojiPreferenceStore store,
  required EmojiCatalogLoader loadCatalog,
  required EmojiSearchAliasLoader loadSearchAliases,
  String initialQuery = '',
  Rect? anchor,
  BuildContext? anchorContext,
  bool centeredOnDesktop = false,
}) async {
  final controller = EmojiPickerController(
    siteUrl: siteUrl,
    context: pickerContext,
    store: store,
    loadCatalog: loadCatalog,
    loadSearchAliases: loadSearchAliases,
    initialQuery: initialQuery,
  );
  unawaited(controller.load());

  try {
    if (context.isTouch) {
      final searchFocus = FocusNode(debugLabel: 'emoji picker search');
      return await showDSheet<String>(
        context: context,
        side: DSheetSide.bottom,
        variant: DSheetVariant.adaptiveMenu,
        sizeToContent: false,
        initialFocusNode: searchFocus,
        barrierLabel: appL10n.dismissEmojiPicker,
        builder: (context, sheet) {
          final backdrop = DTokens.of(context).background.withValues(alpha: 1);
          return DSheetContent(
            side: DSheetSide.bottom,
            variant: DSheetVariant.adaptiveMenu,
            semanticLabel: appL10n.emoji,
            scrollWholeSheet: false,
            showCloseButton: false,
            backgroundColor: backdrop,
            children: [
              DSheetHeader(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      top: DSpacing.lg,
                      bottom: DSpacing.xs,
                    ),
                    child: DSheetTitle(child: Text(appL10n.emoji)),
                  ),
                ],
              ),
              Expanded(
                child: DScrollFadeScope(
                  backdrop: backdrop,
                  child: _EmojiPickerFocusOwner(
                    focusNode: searchFocus,
                    child: EmojiPicker(
                      controller: controller,
                      searchFocusNode: searchFocus,
                      touch: true,
                      onPicked: (code) => sheet.close(code),
                      onDismiss: sheet.close,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    if (centeredOnDesktop) {
      final searchFocus = FocusNode(debugLabel: 'emoji picker search');
      return await showDDialog<String>(
        context: context,
        useRootNavigator: true,
        initialFocusNode: searchFocus,
        barrierLabel: appL10n.dismissEmojiPicker,
        builder: (context, dialog) => DDialogContent(
          key: const ValueKey('emoji-picker-desktop-dialog'),
          maxWidth: _desktopPickerWidth,
          maxHeight: 436,
          contentPadding: const EdgeInsets.symmetric(horizontal: 9),
          children: [
            DDialogHeader(
              children: [DDialogTitle(child: Text(context.l10n.emoji))],
            ),
            Expanded(
              child: _EmojiPickerFocusOwner(
                focusNode: searchFocus,
                child: EmojiPicker(
                  controller: controller,
                  searchFocusNode: searchFocus,
                  touch: false,
                  onPicked: dialog.close,
                  onDismiss: dialog.close,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final resolvedAnchorContext = anchorContext ?? context;
    final anchorPresence = EmojiPickerAnchor.maybePresenceOf(
      resolvedAnchorContext,
    );
    final resolvedAnchor = anchor ?? _anchorRect(resolvedAnchorContext);
    final popup = DPopoverController();
    final searchFocus = FocusNode(debugLabel: 'emoji picker search');
    String? picked;
    try {
      await showDPopover(
        context: context,
        useRootNavigator: true,
        controller: popup,
        initialFocusNode: searchFocus,
        anchorRect: resolvedAnchor,
        anchorMode: DPopoverAnchorMode.rectangle,
        anchorPresence: anchorPresence,
        transitionDuration: const Duration(milliseconds: 140),
        builder: (context) {
          void pick(String code) {
            picked = code;
            popup.close();
          }

          final centered =
              resolvedAnchor == null || !(anchorPresence?.value ?? true);
          final picker = _EmojiPickerFocusOwner(
            focusNode: searchFocus,
            child: EmojiPicker(
              controller: controller,
              searchFocusNode: searchFocus,
              touch: false,
              onPicked: pick,
              onDismiss: popup.close,
            ),
          );
          if (pickerContext == CoreEmojiUsageContexts.userStatus) {
            return _statusPickerContent(
              context,
              centered: centered,
              child: picker,
            );
          }
          return _desktopPickerContent(
            context,
            centered: centered,
            onDismiss: popup.close,
            child: picker,
          );
        },
      );
      return picked;
    } finally {
      popup.dispose();
    }
  } finally {
    controller.dispose();
  }
}

class EmojiPickerAnchor extends StatefulWidget {
  const EmojiPickerAnchor({super.key, required this.child});

  final Widget child;

  static ValueListenable<bool>? maybePresenceOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<_EmojiPickerAnchorPresence>()
      ?.presence;

  @override
  State<EmojiPickerAnchor> createState() => _EmojiPickerAnchorState();
}

class _EmojiPickerAnchorState extends State<EmojiPickerAnchor> {
  final ValueNotifier<bool> _presence = ValueNotifier(true);

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _presence.value = false;
      _presence.dispose();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _EmojiPickerAnchorPresence(presence: _presence, child: widget.child);
}

class _EmojiPickerAnchorPresence extends InheritedWidget {
  const _EmojiPickerAnchorPresence({
    required this.presence,
    required super.child,
  });

  final ValueListenable<bool> presence;

  @override
  bool updateShouldNotify(_EmojiPickerAnchorPresence oldWidget) =>
      oldWidget.presence != presence;
}

const double _desktopPickerWidth = 420;
const double _desktopPickerHeight = 434;
const double _desktopCellExtent = 34;
const double _desktopGridInset = 6;
const double _phoneCellExtent = 44.5;
const double _phoneGridInset = 14.5;
const String _frequentGroup = '__frequently-used';

typedef _EmojiGridLayout = ({
  int columns,
  double cellExtent,
  double artworkExtent,
  double rowGap,
  double columnGap,
  double inset,
});

_EmojiGridLayout _emojiGridLayout(double width, {required bool touch}) {
  final cellExtent = touch ? _phoneCellExtent : _desktopCellExtent;
  final inset = touch ? _phoneGridInset : _desktopGridInset;
  final rowGap = touch ? 2.5 : 2.0;
  final usableWidth = width - inset * 2;
  final columns = math.max(
    1,
    ((usableWidth + rowGap) / (cellExtent + rowGap)).floor(),
  );
  final columnGap = columns > 1
      ? (usableWidth - columns * cellExtent) / (columns - 1)
      : 0.0;
  return (
    columns: columns,
    cellExtent: cellExtent,
    artworkExtent: touch ? 31.5 : 24.0,
    rowGap: rowGap,
    columnGap: columnGap,
    inset: inset,
  );
}

Rect? _anchorRect(BuildContext context) => anchorRect(
  anchor: context.findRenderObject() as RenderBox?,
  overlay:
      Navigator.of(
            context,
            rootNavigator: true,
          ).overlay?.context.findRenderObject()
          as RenderBox?,
);

DPopoverContent _statusPickerContent(
  BuildContext context, {
  required bool centered,
  required Widget child,
}) {
  const sideOffset = 6.0;
  return DPopoverContent(
    key: const ValueKey('status-emoji-picker'),
    semanticLabel: context.l10n.emoji,
    width: 376,
    cornerRadius: 12,
    align: DPopoverAlign.start,
    sideOffset: sideOffset,
    collisionPadding: 8,
    motion: DPopoverMotion.picker,
    centered: centered,
    placementResolver: (placement) {
      final target = placement.target;
      final above = target.top - sideOffset - placement.boundary.top;
      final below = placement.boundary.bottom - target.bottom - sideOffset;
      final height = placement.contentSize.height;
      final top = height > below && above > below
          ? target.top - sideOffset - height
          : target.bottom + sideOffset;
      return Offset(placement.defaultOffset.dx, top);
    },
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
    scrollable: false,
    child: SizedBox(height: 372, child: child),
  );
}

DPopoverContent _desktopPickerContent(
  BuildContext context, {
  required VoidCallback onDismiss,
  required bool centered,
  required Widget child,
}) {
  final theme = Theme.of(context);
  return DPopoverContent(
    key: const ValueKey('emoji-picker-desktop-popover'),
    width: _desktopPickerWidth,
    side: DPopoverSide.top,
    align: DPopoverAlign.start,
    sideOffset: 8,
    collisionPadding: 12,
    motion: DPopoverMotion.picker,
    centered: centered,
    padding: EdgeInsets.zero,
    scrollable: false,
    child: SizedBox(
      height: _desktopPickerHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.emoji,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  DButton.iconOnly(
                    key: const ValueKey('emoji-picker-close'),
                    onPressed: onDismiss,
                    variant: DButtonVariant.quiet,
                    tooltip: context.l10n.close,
                    icon: const DIcon(DIcons.xmark),
                  ),
                ],
              ),
            ),
          ),
          DSeparator(space: 1, color: theme.shell.divider),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: child,
            ),
          ),
        ],
      ),
    ),
  );
}

class _EmojiPickerFocusOwner extends StatefulWidget {
  const _EmojiPickerFocusOwner({required this.focusNode, required this.child});

  final FocusNode focusNode;
  final Widget child;

  @override
  State<_EmojiPickerFocusOwner> createState() => _EmojiPickerFocusOwnerState();
}

class _EmojiPickerFocusOwnerState extends State<_EmojiPickerFocusOwner> {
  @override
  void dispose() {
    widget.focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class EmojiPicker extends StatefulWidget {
  const EmojiPicker({
    super.key,
    required this.controller,
    required this.onPicked,
    required this.onDismiss,
    this.touch,
    this.searchFocusNode,
  });

  final EmojiPickerController controller;
  final ValueChanged<String> onPicked;
  final VoidCallback onDismiss;
  final bool? touch;

  /// Borrowed search focus node; the caller retains ownership.
  final FocusNode? searchFocusNode;

  @override
  State<EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<EmojiPicker> {
  static const _headingFadeExtent = 10.0;

  late final TextEditingController _search;
  final FocusNode _ownedSearchFocus = FocusNode(
    debugLabel: 'emoji picker search',
  );
  FocusNode get _searchFocus => widget.searchFocusNode ?? _ownedSearchFocus;
  bool get _isTouch => widget.touch ?? context.isTouch;
  final ScrollController _scroll = ScrollController();
  final Map<String, FocusNode> _cellFocus = {};
  final Map<int, double> _cellOffsets = {};
  final List<_GridPosition> _navigationPositions = [];
  final Map<String, double> _groupOffsets = {};
  final ValueNotifier<String?> _activeGroup = ValueNotifier(null);
  List<String> _navigationKeys = const [];
  ({
    SiteEmojiCatalog catalog,
    EmojiSkinTone tone,
    AppLocalizations l10n,
    List<FavoriteSiteEmoji> favorites,
    List<_PickerGroup> groups,
  })?
  _groupProjection;
  List<_PickerGroup>? _navigationGroups;
  _EmojiGridLayout? _navigationLayout;
  double? _navigationHeaderExtent;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: widget.controller.query);
    _scroll.addListener(_syncActiveGroup);
  }

  @override
  void didUpdateWidget(EmojiPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    _groupProjection = null;
    _navigationGroups = null;
    _activeGroup.value = null;
    _search.text = widget.controller.query;
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_syncActiveGroup)
      ..dispose();
    _activeGroup.dispose();
    _search.dispose();
    _ownedSearchFocus.dispose();
    for (final node in _cellFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final touch = _isTouch;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
      },
      child: Focus(
        canRequestFocus: false,
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: touch
                    ? const EdgeInsetsDirectional.only(start: 9, end: 16)
                    : EdgeInsets.zero,
                child: _SearchAndTone(
                  controller: widget.controller,
                  search: _search,
                  searchFocus: _searchFocus,
                  touch: touch,
                  onSearchKey: _onSearchKey,
                  onSubmit: _submitSearch,
                ),
              ),
              const SizedBox(height: 8),
              Expanded(child: _pickerContent(touch: touch)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pickerContent({required bool touch}) {
    final groups = widget.controller.hasQuery
        ? const <_PickerGroup>[]
        : _groups();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (groups.isNotEmpty) ...[
          ValueListenableBuilder(
            valueListenable: _activeGroup,
            builder: (context, active, _) => _CategoryNavigation(
              groups: groups,
              activeGroup: groups
                  .firstWhere(
                    (group) => group.id == active,
                    orElse: () => groups.first,
                  )
                  .id,
              touch: touch,
              onSelected: _scrollToGroup,
            ),
          ),
          SizedBox(height: touch ? 10.5 : 8),
        ],
        Expanded(child: _content(groups, touch: touch)),
      ],
    );
  }

  Widget _content(List<_PickerGroup> groups, {required bool touch}) {
    final controller = widget.controller;
    if (controller.catalog == null) {
      _groupProjection = null;
      _navigationGroups = null;
    }
    if (controller.error case final error?) {
      return _PickerMessage(
        icon: DIcons.triangleExclamation,
        message: error,
        liveRegion: true,
        action: DButton(
          key: const ValueKey('emoji-picker-retry'),
          label: Text(appL10n.tryAgain),
          onPressed: controller.retry,
        ),
      );
    }
    if (controller.loading && controller.catalog == null) {
      return const SizedBox.shrink();
    }
    final catalog = controller.catalog;
    if (catalog == null || catalog.isEmpty) {
      return _PickerMessage(
        icon: DIcons.farFaceSmile,
        message: appL10n.noEmojiAreAvailable,
      );
    }

    if (controller.hasQuery) return _searchContent(touch: touch);
    if (groups.isEmpty) {
      return _PickerMessage(
        icon: DIcons.farFaceSmile,
        message: appL10n.noEmojiAreAvailable,
      );
    }
    return _groupedContent(groups, touch: touch);
  }

  Widget _searchContent({required bool touch}) {
    final controller = widget.controller;
    if ((controller.searchPending || controller.aliasesLoading) &&
        controller.searchResults.isEmpty) {
      return const SizedBox.shrink();
    }
    if (controller.searchResults.isEmpty) {
      return _PickerMessage(
        icon: DIcons.magnifyingGlass,
        message: appL10n.noEmojiFound,
        liveRegion: true,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _emojiGridLayout(constraints.maxWidth, touch: touch);
        final choices = [
          for (final emoji in controller.searchResults)
            _EmojiChoice(emoji: emoji, tone: controller.tone),
        ];
        _prepareNavigation(choices: choices, layout: layout);
        return DScrollFadeScope(
          topExtent: 0,
          bottomExtent: 0,
          child: CustomScrollView(
            key: const ValueKey('emoji-picker-search-results'),
            controller: _scroll,
            slivers: [
              _emojiGrid(
                choices,
                sectionId: 'search',
                baseIndex: 0,
                layout: layout,
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        );
      },
    );
  }

  Widget _groupedContent(List<_PickerGroup> groups, {required bool touch}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _emojiGridLayout(constraints.maxWidth, touch: touch);
        final columns = layout.columns;
        final rowStride = layout.cellExtent + layout.rowGap;
        final headerExtent = touch
            ? math.max(42.0, MediaQuery.textScalerOf(context).scale(15) + 12)
            : 32.0;
        final headerHeight = math.min(headerExtent, constraints.maxHeight);
        final fadeExtent = math.min(_headingFadeExtent, headerHeight);
        final prepareNavigation =
            !identical(_navigationGroups, groups) ||
            columns != _navigationLayout?.columns ||
            layout.cellExtent != _navigationLayout?.cellExtent ||
            layout.rowGap != _navigationLayout?.rowGap ||
            headerExtent != _navigationHeaderExtent;
        _navigationLayout = layout;
        _navigationHeaderExtent = headerExtent;
        if (prepareNavigation) {
          _groupOffsets.clear();
          _cellOffsets.clear();
          _navigationPositions.clear();
        }
        Widget sectionHeader(_PickerGroup group) => Padding(
          padding: EdgeInsets.symmetric(horizontal: touch ? 18.5 : 9),
          child: _SectionHeader(
            label: group.label,
            touch: touch,
            frequent: group.id == _frequentGroup,
            clearing: widget.controller.clearingHistory,
            onClear: widget.controller.clearHistory,
          ),
        );

        final keys = prepareNavigation ? <String>[] : null;
        final slivers = <Widget>[];
        var offset = 0.0;
        var baseIndex = 0;
        var visualRow = 0;

        for (final (index, group) in groups.indexed) {
          final headingInGrid = index > 0;
          if (prepareNavigation) {
            // A category jump stops at its first row. The heading above the
            // grid supplies the label at that scroll position.
            _groupOffsets[group.id] =
                offset + (headingInGrid ? headerExtent : 0);
          }
          if (headingInGrid) {
            slivers.add(
              SliverToBoxAdapter(
                child: SizedBox(
                  height: headerExtent,
                  child: sectionHeader(group),
                ),
              ),
            );
            offset += headerExtent;
          }
          if (keys != null) {
            for (var index = 0; index < group.choices.length; index++) {
              final globalIndex = baseIndex + index;
              keys.add(_cellKey(group.id, index, group.choices[index].code));
              _navigationPositions.add(
                _GridPosition(
                  visualRow: visualRow + index ~/ columns,
                  column: index % columns,
                ),
              );
              _cellOffsets[globalIndex] =
                  offset + (index ~/ columns) * rowStride;
            }
          }
          slivers.add(
            _emojiGrid(
              group.choices,
              sectionId: group.id,
              baseIndex: baseIndex,
              layout: layout,
            ),
          );
          final rowCount = (group.choices.length + columns - 1) ~/ columns;
          offset += rowCount * rowStride - layout.rowGap;
          visualRow += rowCount;
          baseIndex += group.choices.length;
        }
        if (keys != null) {
          _navigationKeys = List.unmodifiable(keys);
          _navigationGroups = groups;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _syncActiveGroup(),
          );
        }
        final grid = NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) _syncActiveGroup();
            return false;
          },
          child: CustomScrollView(
            key: const ValueKey('emoji-picker-groups'),
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: fadeExtent)),
              ...slivers,
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            // Fade the scrolling cells in the last part of the fixed heading.
            Positioned.fill(
              top: headerHeight - fadeExtent,
              child: DScrollFadeScope(
                topExtent: fadeExtent,
                bottomExtent: 0,
                backdrop: DPhoneSheet.contains(context)
                    ? DTokens.of(context).background.withValues(alpha: 1)
                    : null,
                child: grid,
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: headerHeight,
              child: ValueListenableBuilder(
                valueListenable: _activeGroup,
                builder: (context, active, _) => sectionHeader(
                  groups.firstWhere(
                    (group) => group.id == active,
                    orElse: () => groups.first,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _emojiGrid(
    List<_EmojiChoice> choices, {
    required String sectionId,
    required int baseIndex,
    required _EmojiGridLayout layout,
  }) {
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: layout.inset),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate((context, index) {
          final choice = choices[index];
          final navigationIndex = baseIndex + index;
          final key = _cellKey(sectionId, index, choice.code);
          final node = _cellFocus.putIfAbsent(
            key,
            () => FocusNode(debugLabel: 'emoji $key'),
          );
          return Center(
            child: _EmojiCell(
              key: ValueKey('emoji-picker-cell-$key'),
              choice: choice,
              focusNode: node,
              extent: layout.cellExtent,
              artworkExtent: layout.artworkExtent,
              onPicked: widget.onPicked,
              onKey: (event) => _onCellKey(navigationIndex, event),
            ),
          );
        }, childCount: choices.length),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: layout.columns,
          mainAxisExtent: layout.cellExtent,
          mainAxisSpacing: layout.rowGap,
          crossAxisSpacing: layout.columnGap,
        ),
      ),
    );
  }

  void _prepareNavigation({
    required List<_EmojiChoice> choices,
    required _EmojiGridLayout layout,
  }) {
    _navigationGroups = null;
    _navigationLayout = layout;
    _cellOffsets.clear();
    _navigationPositions.clear();
    _groupOffsets.clear();
    _navigationKeys = List.unmodifiable([
      for (var index = 0; index < choices.length; index++)
        _cellKey('search', index, choices[index].code),
    ]);
    for (var index = 0; index < choices.length; index++) {
      final row = index ~/ layout.columns;
      _cellOffsets[index] = row * (layout.cellExtent + layout.rowGap);
      _navigationPositions.add(
        _GridPosition(visualRow: row, column: index % layout.columns),
      );
    }
  }

  List<_PickerGroup> _groups() {
    final controller = widget.controller;
    final catalog = controller.catalog;
    if (catalog == null) return const [];
    final tone = controller.tone;
    final l10n = appL10n;
    final favorites = controller.favorites;
    final projection = _groupProjection;
    if (projection != null &&
        identical(projection.catalog, catalog) &&
        projection.tone == tone &&
        identical(projection.l10n, l10n) &&
        projection.favorites.length == favorites.length) {
      var sameFavorites = true;
      for (var index = 0; index < favorites.length; index++) {
        final previous = projection.favorites[index];
        final favorite = favorites[index];
        if (!identical(previous.emoji, favorite.emoji) ||
            previous.tone != favorite.tone) {
          sameFavorites = false;
          break;
        }
      }
      if (sameFavorites) return projection.groups;
    }
    final groups = [
      if (favorites.isNotEmpty)
        _PickerGroup(
          id: _frequentGroup,
          label: l10n.frequentlyUsed,
          choices: [
            for (final favorite in favorites)
              _EmojiChoice(emoji: favorite.emoji, tone: favorite.tone),
          ],
        ),
      for (final group in catalog.groups)
        if (group.isNotEmpty)
          _PickerGroup(
            id: group.id,
            label: _groupLabel(group.id),
            choices: [
              for (final emoji in group.emojis)
                _EmojiChoice(emoji: emoji, tone: tone),
            ],
          ),
    ];
    _groupProjection = (
      catalog: catalog,
      tone: tone,
      l10n: l10n,
      favorites: favorites,
      groups: groups,
    );
    return groups;
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_search.value.composing.isCollapsed &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      _submitSearch();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
        _navigationKeys.isNotEmpty) {
      _focusCell(0);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onDismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _submitSearch() {
    final controller = widget.controller;
    if (controller.submitSearch() case final emoji?) {
      widget.onPicked(emoji.codeFor(controller.tone));
    }
  }

  KeyEventResult _onCellKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onDismiss();
      return KeyEventResult.handled;
    }

    final target = switch (key) {
      LogicalKeyboardKey.arrowLeft => index - 1,
      LogicalKeyboardKey.arrowRight => index + 1,
      LogicalKeyboardKey.arrowUp => _verticalTarget(index, -1),
      LogicalKeyboardKey.arrowDown => _verticalTarget(index, 1),
      _ => null,
    };
    if (target == null) return KeyEventResult.ignored;
    if (target < 0) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (target >= _navigationKeys.length) return KeyEventResult.handled;
    _focusCell(target);
    return KeyEventResult.handled;
  }

  int _verticalTarget(int index, int direction) {
    if (index < 0 || index >= _navigationPositions.length) return index;
    final current = _navigationPositions[index];

    var cursor = index + direction;
    int? nearest;
    var nearestDistance = 1 << 30;
    while (cursor >= 0 && cursor < _navigationPositions.length) {
      final candidate = _navigationPositions[cursor];
      final rowDirection = candidate.visualRow.compareTo(current.visualRow);
      if ((direction < 0 && rowDirection >= 0) ||
          (direction > 0 && rowDirection <= 0)) {
        cursor += direction;
        continue;
      }

      final targetVisualRow = candidate.visualRow;
      while (cursor >= 0 && cursor < _navigationPositions.length) {
        final inRow = _navigationPositions[cursor];
        if (inRow.visualRow != targetVisualRow) break;
        final distance = (inRow.column - current.column).abs();
        if (distance < nearestDistance) {
          nearest = cursor;
          nearestDistance = distance;
        }
        cursor += direction;
      }
      return nearest ?? index;
    }
    return direction < 0 ? -1 : _navigationKeys.length;
  }

  void _focusCell(int index) {
    if (index < 0 || index >= _navigationKeys.length) return;
    final offset = _cellOffsets[index];
    final layout = _navigationLayout;
    if (offset != null && layout != null && _scroll.hasClients) {
      final viewportExtent = _scroll.position.viewportDimension;
      final fadeExtent = _navigationGroups == null
          ? 0.0
          : math.min(_headingFadeExtent, viewportExtent);
      final viewport = viewportExtent - fadeExtent;
      final current = _scroll.offset;
      if (offset < current || offset + layout.cellExtent > current + viewport) {
        _scroll.jumpTo(
          offset.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
        );
      }
    }
    final node = _cellFocus.putIfAbsent(
      _navigationKeys[index],
      () => FocusNode(debugLabel: 'emoji ${_navigationKeys[index]}'),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }

  void _scrollToGroup(String id) {
    final offset = _groupOffsets[id];
    if (offset == null || !_scroll.hasClients) return;
    unawaited(
      _scroll.animateTo(
        offset.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      ),
    );
  }

  void _syncActiveGroup() {
    if (!mounted ||
        widget.controller.hasQuery ||
        _scroll.positions.length != 1 ||
        _groupOffsets.isEmpty) {
      return;
    }
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    var active = _groupOffsets.keys.first;
    if (position.extentAfter <= 1 && position.extentBefore > 1) {
      active = _groupOffsets.keys.last;
    } else {
      final marker = position.pixels + 8;
      for (final entry in _groupOffsets.entries) {
        if (entry.value <= marker) active = entry.key;
      }
    }
    _activeGroup.value = active;
  }
}

class _SearchAndTone extends StatelessWidget {
  const _SearchAndTone({
    required this.controller,
    required this.search,
    required this.searchFocus,
    required this.touch,
    required this.onSearchKey,
    required this.onSubmit,
  });

  final EmojiPickerController controller;
  final TextEditingController search;
  final FocusNode searchFocus;
  final bool touch;
  final FocusOnKeyEventCallback onSearchKey;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    if (search.text != controller.query) {
      search.value = TextEditingValue(
        text: controller.query,
        selection: TextSelection.collapsed(offset: controller.query.length),
      );
    }
    final field = Focus(
      onKeyEvent: onSearchKey,
      child: DInput(
        key: const ValueKey('emoji-picker-search'),
        style: touch
            ? null
            : Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: DControlStyle.labelFontSize,
              ),
        controller: search,
        focusNode: searchFocus,
        autofocus: true,
        inputFormatters: [LengthLimitingTextInputFormatter(100)],
        textInputAction: TextInputAction.search,
        onChanged: controller.updateQuery,
        onEditingComplete: searchFocus.requestFocus,
        onSubmitted: (_) => onSubmit(),
        semanticLabel: context.l10n.searchEmoji,
        hintText: context.l10n.searchEmoji,
        prefix: DIcon(
          DIcons.magnifyingGlass,
          size: touch ? 15.5 : 12,
          color: DTokens.of(context).mutedForeground,
        ),
        suffix: search.text.isEmpty
            ? null
            : DButton.iconOnly(
                key: const ValueKey('emoji-picker-clear-search'),
                onPressed: () {
                  search.clear();
                  controller.updateQuery('');
                  searchFocus.requestFocus();
                },
                variant: DButtonVariant.ghost,
                tooltip: context.l10n.clearSearch,
                icon: const DIcon(DIcons.xmark),
              ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: DInputGroup(
            borderless: true,
            variant: DInputGroupVariant.quiet,
            children: [field],
          ),
        ),
        const SizedBox(width: DSpacing.controlGap),
        _ToneMenu(controller: controller),
      ],
    );
  }
}

class _ToneMenu extends StatelessWidget {
  const _ToneMenu({required this.controller});

  final EmojiPickerController controller;

  @override
  Widget build(BuildContext context) {
    final phone = DPhoneSheet.contains(context);
    final catalog = controller.catalog;
    final clap = catalog?.emojiNamed('clap');
    final wave = catalog?.emojiNamed('wave');
    final sample =
        clap ??
        wave ??
        catalog?.all.where((emoji) => emoji.tonable).firstOrNull;
    final artworkExtent = phone ? 23.5 : 18.0;
    return DSelect<EmojiSkinTone>.controlled(
      key: const ValueKey('emoji-picker-tone'),
      value: controller.tone,
      semanticLabel: context.l10n.chooseSkinTone,
      swatches: true,
      align: DPopoverAlign.end,
      onChanged: (tone) {
        if (tone != null) controller.setTone(tone);
      },
      entries: [
        for (final tone in EmojiSkinTone.values)
          DSelectItem(
            value: tone,
            textValue: _toneLabel(tone),
            semanticLabel: context.l10n.skinTone(_toneLabel(tone)),
            child: _TonePreview(
              sample: sample,
              tone: tone,
              artworkExtent: artworkExtent,
            ),
          ),
      ],
      triggerBuilder: (context, state, defaultTrigger) => DButton.iconOnly(
        tooltip: context.l10n.chooseSkinTone,
        semanticLabel: context.l10n.skinTone(_toneLabel(controller.tone)),
        variant: DButtonVariant.ghost,
        icon: _TonePreview(
          sample: sample,
          tone: controller.tone,
          artworkExtent: artworkExtent,
        ),
        focusNode: state.focusNode,
        hasPopup: true,
        expanded: state.open,
        onPressed: state.toggle,
      ),
    );
  }
}

class _TonePreview extends StatelessWidget {
  const _TonePreview({
    required this.sample,
    required this.tone,
    required this.artworkExtent,
  });

  final SiteEmoji? sample;
  final EmojiSkinTone tone;
  final double artworkExtent;

  @override
  Widget build(BuildContext context) {
    final emoji = sample;
    if (emoji == null) return DIcon(DIcons.hand, size: artworkExtent);
    return EmojiImage(url: emoji.urlFor(tone), size: artworkExtent, alt: '');
  }
}

class _CategoryNavigation extends StatefulWidget {
  const _CategoryNavigation({
    required this.groups,
    required this.activeGroup,
    required this.touch,
    required this.onSelected,
  });

  final List<_PickerGroup> groups;
  final String activeGroup;
  final bool touch;
  final ValueChanged<String> onSelected;

  @override
  State<_CategoryNavigation> createState() => _CategoryNavigationState();
}

class _CategoryNavigationState extends State<_CategoryNavigation> {
  final Map<String, GlobalKey> _categoryKeys = {};
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _revealActiveCategory();
  }

  @override
  void didUpdateWidget(_CategoryNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeGroup != widget.activeGroup) {
      _revealActiveCategory();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _revealActiveCategory() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _categoryKeys[widget.activeGroup]?.currentContext;
      if (target == null) return;
      final renderObject = target.findRenderObject();
      if (renderObject == null) return;
      final position = Scrollable.of(target).position;
      final viewport = RenderAbstractViewport.of(renderObject);
      final start = viewport.getOffsetToReveal(renderObject, 0).offset;
      final end = viewport.getOffsetToReveal(renderObject, 1).offset;
      final offset = position.pixels
          .clamp(math.min(start, end), math.max(start, end))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (offset == position.pixels) return;
      unawaited(
        position.animateTo(
          offset,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final children = [
      for (final group in widget.groups)
        _CategoryButton(
          key: _categoryKeys.putIfAbsent(group.id, GlobalKey.new),
          group: group,
          selected: group.id == widget.activeGroup,
          onPressed: () => widget.onSelected(group.id),
        ),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.touch ? _phoneGridInset : _desktopGridInset,
      ),
      child: DScrollViewport(
        key: widget.touch
            ? const ValueKey('emoji-picker-category-nav-touch')
            : const ValueKey('emoji-picker-category-nav-desktop'),
        controller: _scrollController,
        axis: Axis.horizontal,
        child: Row(spacing: widget.touch ? 5 : 4, children: children),
      ),
    );
  }
}

class _CategoryButton extends StatelessWidget {
  const _CategoryButton({
    super.key,
    required this.group,
    required this.selected,
    required this.onPressed,
  });

  final _PickerGroup group;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final icon = switch (group.id) {
      _frequentGroup => DIcons.clock,
      'people_&_body' => DIcons.hand,
      'animals_&_nature' => DNativeIcons.paw,
      'food_&_drink' => DNativeIcons.burger,
      'travel_&_places' => DNativeIcons.plane,
      'activities' => DNativeIcons.futbol,
      'objects' => DNativeIcons.lightbulb,
      'symbols' => DNativeIcons.icons,
      'flags' => DIcons.flag,
      _ => DIcons.faceSmile,
    };
    return DTooltip(
      message: group.label,
      child: DToggle.iconOnly(
        key: ValueKey('emoji-picker-category-${group.id}'),
        semanticLabel: group.label,
        pressed: selected,
        onPressedChanged: (_) => onPressed(),
        density: DToggleDensity.pickerCategory,
        size: DToggleSize.filter,
        visualStyle: const DToggleVisualStyle(
          borderRadius: BorderRadius.all(Radius.circular(DRadius.pill)),
        ),
        icon: DIcon(icon),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.label,
    required this.touch,
    required this.frequent,
    required this.clearing,
    required this.onClear,
  });

  final String label;
  final bool touch;
  final bool frequent;
  final bool clearing;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: DTokens.of(context).mutedForeground,
              fontSize: touch ? 15 : null,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      if (frequent)
        DButton.iconOnly(
          key: const ValueKey('emoji-picker-clear-history'),
          onPressed: clearing ? null : onClear,
          variant: DButtonVariant.ghost,
          tooltip: context.l10n.clearFrequentlyUsedEmoji,
          loading: clearing,
          icon: const DIcon(DIcons.trashCan),
        ),
    ],
  );
}

class _EmojiCell extends StatelessWidget {
  const _EmojiCell({
    super.key,
    required this.choice,
    required this.extent,
    required this.artworkExtent,
    required this.focusNode,
    required this.onPicked,
    required this.onKey,
  });

  final _EmojiChoice choice;
  final double extent;
  final double artworkExtent;
  final FocusNode focusNode;
  final ValueChanged<String> onPicked;
  final KeyEventResult Function(KeyEvent) onKey;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (node, event) => onKey(event),
      child: DTooltip(
        message: ':${choice.code}:',
        child: DItem(
          focusNode: focusNode,
          variant: DItemVariant.picker,
          size: DItemSize.artwork,
          shape: DItemShape.menu,
          semanticLabel: context.l10n.insertEmojipicker(choice.code.toString()),
          onPressed: () => onPicked(choice.code),
          children: [
            SizedBox.square(
              dimension: extent,
              child: Center(
                child: ExcludeSemantics(
                  child: EmojiImage(
                    url: choice.url,
                    size: artworkExtent,
                    alt: '',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerMessage extends StatelessWidget {
  const _PickerMessage({
    required this.icon,
    required this.message,
    this.liveRegion = false,
    this.action,
  });

  final DIconData icon;
  final String message;
  final bool liveRegion;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: liveRegion,
    label: message,
    child: ExcludeSemantics(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DIcon(
                icon,
                size: 24,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
              if (action case final action?) ...[
                const SizedBox(height: 12),
                action,
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

@immutable
class _EmojiChoice {
  const _EmojiChoice({required this.emoji, required this.tone});

  final SiteEmoji emoji;
  final EmojiSkinTone tone;

  String get code => emoji.codeFor(tone);
  String get url => emoji.urlFor(tone);
}

@immutable
class _GridPosition {
  const _GridPosition({required this.visualRow, required this.column});

  final int visualRow;
  final int column;
}

@immutable
class _PickerGroup {
  const _PickerGroup({
    required this.id,
    required this.label,
    required this.choices,
  });

  final String id;
  final String label;
  final List<_EmojiChoice> choices;
}

String _cellKey(String section, int index, String code) =>
    '$section-$index-$code';

String _groupLabel(String id) => switch (id) {
  'smileys_&_emotion' => appL10n.smileysEmotion,
  'people_&_body' => appL10n.peopleBody,
  'animals_&_nature' => appL10n.animalsNature,
  'food_&_drink' => appL10n.foodDrink,
  'travel_&_places' => appL10n.travelPlaces,
  'activities' => appL10n.activities,
  'objects' => appL10n.objects,
  'symbols' => appL10n.symbols,
  'flags' => appL10n.flags,
  'default' || 'custom' => appL10n.customEmojis,
  _ => id,
};

String _toneLabel(EmojiSkinTone tone) => switch (tone) {
  EmojiSkinTone.neutral => appL10n.neutral,
  EmojiSkinTone.t2 => appL10n.light,
  EmojiSkinTone.t3 => appL10n.mediumLight,
  EmojiSkinTone.t4 => appL10n.medium,
  EmojiSkinTone.t5 => appL10n.mediumDark,
  EmojiSkinTone.t6 => appL10n.dark,
};
