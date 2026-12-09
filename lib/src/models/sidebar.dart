import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/widgets.dart';

import '../foundation/icons/d_icon_data.dart';
import '../foundation/icons/d_icons.dart';
import 'json.dart';
import 'plugin_icon_catalog.dart';

typedef SidebarRowDecorationBuilder =
    Widget Function(BuildContext context, double size);

@immutable
class SidebarBadge {
  const SidebarBadge.count(this.count) : dot = false, urgent = false;
  const SidebarBadge.urgentCount(this.count) : dot = false, urgent = true;
  const SidebarBadge.dot({this.urgent = false}) : count = 0, dot = true;

  static const SidebarBadge none = SidebarBadge.count(0);

  final int count;
  final bool dot;
  final bool urgent;

  bool get isVisible => dot || count > 0;

  @override
  bool operator ==(Object other) =>
      other is SidebarBadge &&
      other.count == count &&
      other.dot == dot &&
      other.urgent == urgent;

  @override
  int get hashCode => Object.hash(count, dot, urgent);
}

enum MobileMenuPlacement { primary, more }

@immutable
class SidebarDestination {
  factory SidebarDestination.dashboard() => SidebarDestination(
    id: 'dashboard',
    label: appL10n.dashboardTitle,
    icon: DIcons.barsStaggered,
    mobileNavigationLabel: appL10n.dashboardTitle,
  );

  /// Matches the review page's route key, which is how a row finds its page.
  static const String reviewId = 'review';

  factory SidebarDestination.review() => SidebarDestination(
    id: reviewId,
    label: appL10n.reviewTitle,
    icon: DIcons.flag,
  );

  const SidebarDestination({
    required this.id,
    required this.label,
    required this.icon,
    this.color,
    this.parentColor,
    this.emoji,
    this.avatarUrl,
    this.prefixBuilder,
    this.labelSuffixBuilder,
    this.semanticDescription,
    this.mobileNavigationLabel,
    this.mobileMenuPlacement,
    this.iconColor,
    this.routeColor,
    this.prefixBadgeIcon,
    this.badge,
    this.unreadCount,
    this.preview,
    this.lastActivityAt,
    this.onTap,
    this.trailingLabel,
    this.indent = 0,
    this.enabled = true,
    this.trailingIcon,
    this.onSecondaryTap,
    this.hoverActionBuilder,
    this.contextMenuBuilder,
    this.onLongPress,
    this.url,
    this.feedPath,
    this.linkId,
  });

  final String id;
  final String label;
  final DIconData icon;

  final Color? color;

  /// The parent category's colour, for the split swatch core draws beside a
  /// subcategory. [color] remains the child category's own colour.
  final Color? parentColor;

  /// Bare name, resolved against the site's custom emoji and artwork set.
  final String? emoji;

  final String? avatarUrl;

  /// Keeps live feature records out of this navigation DTO.
  final SidebarRowDecorationBuilder? prefixBuilder;

  final SidebarRowDecorationBuilder? labelSuffixBuilder;

  final String? semanticDescription;

  /// A contributed shortcut in the mobile bottom navigation.
  final String? mobileNavigationLabel;

  /// Where this community link appears in the phone menu, if included.
  final MobileMenuPlacement? mobileMenuPlacement;

  /// Distinct from [color], which draws a category *swatch* in the icon's
  /// place.
  final Color? iconColor;

  /// Icon- and emoji-style categories still tint the list they open, but must
  /// leave [color] null or the sidebar would replace their artwork with a
  /// square swatch.
  final Color? routeColor;

  final DIconData? prefixBadgeIcon;

  /// Null delegates the live badge lookup to the shell.
  final SidebarBadge? badge;

  /// Optional activity details for surfaces that show more than a navigation row.
  final int? unreadCount;
  final String? preview;
  final DateTime? lastActivityAt;

  final VoidCallback? onTap;

  final String? trailingLabel;
  final int indent;
  final bool enabled;
  final DIconData? trailingIcon;
  final VoidCallback? onSecondaryTap;

  final WidgetBuilder? hoverActionBuilder;

  /// Wraps the row in an application-owned Native context menu.
  final Widget Function(BuildContext context, Widget child)? contextMenuBuilder;

  final void Function(BuildContext context)? onLongPress;

  final String? url;

  final String? feedPath;

  /// Core SidebarUrl ID, used when reordering or moving custom section links.
  final int? linkId;
}

@immutable
class SidebarSection {
  const SidebarSection({
    required this.id,
    required this.title,
    required this.destinations,
    this.moreDestinations = const [],
    this.showHeader = true,
    this.collapsible = true,
    this.actionIcon,
    this.actionLabel,
    this.actionShortcut,
    this.onAction,
    this.actionAboveHeader = false,
    this.headerActionsBuilder,
    this.pinnedHeaderBuilder,
    this.bodyBuilder,
    this.unreadCount = 0,
    this.loading = false,
    this.remoteId,
    this.public = false,
  }) : assert(showHeader || !collapsible);

  /// Core's hidden `max_sidebar_section_links` setting is 50 and is enforced
  /// when custom sections are created or updated.
  static const int maximumCustomLinks = 50;

  final String id;

  /// Shows placeholder rows while this section's destinations are loading.
  final bool loading;

  /// Native rows supply the primary Community links; core supplies its More
  /// links with `segment: secondary`. Other built-in sections stay local.
  static SidebarSection? customFromJson(
    Map<String, dynamic> json, {
    required int index,
    IconNameDecoder icons = const CoreIconNameDecoder(),
  }) {
    final community = json['section_type'] == 'community';
    if (json['section_type'] != null && !community) return null;
    final title = jsonText(json['title']);
    if (title == null) return null;

    final sectionId = jsonIntOrNull(json['id']) ?? index;
    final destinations = <SidebarDestination>[];
    var linkIndex = 0;
    for (final rawLink in jsonArray(json['links']).take(maximumCustomLinks)) {
      if (rawLink is! Map<String, dynamic>) {
        linkIndex++;
        continue;
      }
      final link = rawLink;
      if (community && link['segment'] != 'secondary') {
        linkIndex++;
        continue;
      }
      final name = jsonText(link['name']);
      final value = jsonText(link['value']);
      if (name == null || value == null) {
        linkIndex++;
        continue;
      }
      final linkId = jsonIntOrNull(link['id']) ?? linkIndex;
      final iconName = jsonText(link['icon']);
      destinations.add(
        SidebarDestination(
          id: '${community ? 'community' : 'custom'}-$sectionId-$linkId',
          label: name,
          icon: icons.iconNamed(iconName, fallback: DIcons.link),
          url: value,
          linkId: jsonIntOrNull(link['id']),
        ),
      );
      linkIndex++;
    }

    return SidebarSection(
      id: community ? 'community' : 'custom-$sectionId',
      title: title,
      destinations: community ? const [] : List.unmodifiable(destinations),
      moreDestinations: community ? List.unmodifiable(destinations) : const [],
      showHeader: !community,
      collapsible: !community,
      remoteId:
          !community &&
              destinations.length == jsonArray(json['links']).length &&
              destinations.every((link) => link.linkId != null)
          ? jsonIntOrNull(json['id'])
          : null,
      public: json['public'] == true,
    );
  }

  final String title;

  /// Only complete custom sections carry a reorderable server identity.
  final int? remoteId;
  final bool public;
  final List<SidebarDestination> destinations;

  /// Core promotes the active secondary link into the section itself so the
  /// current route stays visible without making every secondary destination a
  /// permanent sidebar row.
  final List<SidebarDestination> moreDestinations;

  final bool showHeader;

  final bool collapsible;

  final DIconData? actionIcon;
  final String? actionLabel;
  final SingleActivator? actionShortcut;
  final VoidCallback? onAction;

  /// Show the action as a Native button before the section header.
  final bool actionAboveHeader;

  /// Unread messages across the section, independent of its collapsed state.
  final int unreadCount;

  /// App-owned Native controls composed into the sidebar action slot.
  final WidgetBuilder? headerActionsBuilder;

  /// Controls held above the sidebar's shared scrolling sections. The builder
  /// returns a box; Native owns its spacing, surface, and viewport boundary.
  final WidgetBuilder? pinnedHeaderBuilder;

  /// A plugin-owned sliver drawn in place of the destination rows. The
  /// section's [destinations] still describe it to readers that do not draw
  /// it, so keep them complete.
  final WidgetBuilder? bodyBuilder;
}

/// The custom sections and site links displayed in the Shortcuts navigation.
List<SidebarSection> sidebarShortcutSections(
  Iterable<SidebarSection> sections, {
  required String communityId,
}) => [
  for (final section in sections)
    if (section.id.startsWith('custom-')) section,
  for (final section in sections)
    if (section.id == 'community' &&
        section.moreDestinations.any((destination) => destination.url != null))
      SidebarSection(
        id: communityId,
        title: section.title,
        destinations: section.moreDestinations
            .where((destination) => destination.url != null)
            .toList(),
      ),
];
