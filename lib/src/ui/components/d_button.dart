import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/button_theme.dart';
import '../../theme/d_icon.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/app_text_scaler.dart';
import '../foundation/control_artwork.dart';
import '../foundation/control_motion.dart';
import '../foundation/control_style.dart';
import '../foundation/focus_highlight.dart';
import '../foundation/implicit_transition.dart';
import '../foundation/input_group_scope.dart';
import '../foundation/joined_control.dart';
import '../foundation/phone_sheet.dart';
import '../foundation/post_reaction_style.dart';
import '../foundation/press_scale.dart';
import '../foundation/touch_target.dart';
import 'd_fit_row.dart';
import 'd_kbd.dart';
import 'd_link_interaction.dart';
import 'd_mobile_dock_geometry.dart';
import 'd_spinner.dart';
import 'd_tooltip.dart';

/// Native button styles used by the application.
enum DButtonVariant {
  outline,

  /// Inset secondary action with a dark well and no outer shadow. Used by
  /// the workspace tab list; size and shape remain independent.
  recessed,

  /// Creation tile with a dashed frame and framed leading icon. Give it a
  /// tight width constraint when the whole row should activate the action.
  dashedTile,

  secondary,

  /// Flat, borderless page picker. Always uses a pill with medium text.
  quiet,

  /// A chosen page picker with a stronger fill and foreground.
  quietSelected,

  /// A topic's own control: a pill of faint fill with no edge and regular
  /// text. Inside a [DButtonGroup.tool] it shares the group's one pill.
  tool,
  ghost,

  /// Transparent text action with no horizontal inset, for inline metadata.
  /// Retains the shared control height, keyboard focus and touch target.
  inline,
  destructive,
  primary,
  link,

  /// A compact resume card with an accent icon tile, title, description and
  /// passive trailing artwork. Give it a bounded width. Existing variants keep
  /// their own geometry.
  resume,
}

typedef DButtonSize = DControlSize;

/// Icon placement follows the ambient reading direction.
enum DButtonIconPosition { start, end }

/// Pill also produces a circular surface for icon-only buttons.
enum DButtonShape { rounded, pill }

/// Named artwork presets with shared styling and accessible touch targets.
enum DButtonDensity {
  standard,

  /// Mockup filter pills: 30px surfaces, 12.5px regular text, 9px horizontal
  /// insets and pill corners on every platform. Icon artwork retains its size.
  filterPill,

  /// Header-menu text action: 12.5px semibold, 4px/8px insets and 7px corners.
  menuAction,

  /// An opaque 26px pill with 11.5px text and 11px insets.
  floatingCall,

  /// A pinned date with a flat fill and the chosen control size.
  floatingDate,

  /// Compact timeline endpoints: 12.5px text, 5px vertical / 7px horizontal
  /// insets and 7px corners. Surface and hit bounds grow with text.
  timelineEnd,

  /// Flat 30px post-reaction pills and circular picker actions.
  postReaction,

  /// Bare 30px post actions with 13px icons, 8px corners and a hover fill.
  postAction,

  /// Bare header shortcuts: 36px circles on wide desktops (at least 713px),
  /// 28px high with 32px icon-only bounds on compact windows and touch.
  /// Count labels use 12.5px text, 8px gaps and 10px horizontal insets.
  /// Geometry grows with text; popup, hover and focus use the chosen variant
  /// as a flat fill.
  header,

  /// [header] with a [DBadgeSize.headerCount] pill as its label: 9px
  /// horizontal insets and a 5px gap between the glyph and the pill.
  headerCount,

  /// A 36px circular profile trigger with a 2px border against its avatar.
  /// Use an icon-only button with a borderless DAvatar. The image fills the
  /// interior; artwork and hit bounds grow with text.
  avatar,

  /// Text-sized 12px metadata actions and links with no visible insets.
  /// Pair with the inline variant; targets exactly follow the label bounds.
  inlineMetadata,

  /// Hierarchical back link: 13px medium text, an 11px chevron and no insets.
  /// Pair with [DButtonVariant.inline]; the hit area follows the label.
  backLink,

  /// A 46px labelled mobile dock item with a 20px icon and one button target.
  /// The caller supplies the icon capsule and label within the Native kit.
  mobileDock,

  /// A mobile dock item as a tile of the bar's grown panel: 56px tall, with
  /// [DButton.interactiveBackgroundColor] as its hover and pressed fill.
  mobileDockTile,

  /// The primary action beside a mobile dock: a 44px pill with a 20px icon
  /// matching the dock's artwork. Icon-only, its square bounds keep the pill
  /// circular, with the hit area matching the visible surface.
  mobileDockAction,

  /// Active destination remaining in a folded mobile dock.
  mobileDockCollapsed,

  /// A pill as tall as the mobile dock's folded circle beside it
  /// ([DMobileDockGeometry.circle]), with 18px insets and 15px text: where a
  /// reader is in a topic, at a phone's foot.
  dockRound,

  /// Inset window actions: 32 by 28px, 15px icons and a flat hover tint.
  /// Pair with a small capsule DCard. The visible bounds are the hit bounds.
  chrome,

  /// A chrome dropdown glyph drawn 1.5px towards its preceding divider.
  /// The 32 by 28px surface grows with text, retaining matching hit bounds.
  chromeDropdown,

  /// Narrow desktop block actions, retaining regular icons and height.
  composerBlock,

  /// The chat sheet's labeled primary action, with a 48px surface and 20px
  /// horizontal insets. It grows with text scaling.
  sheetComposerAction,

  /// Chat message actions: 26px artwork, 11px icon and 6px corners.
  chatMessageAction,

  /// Bare 12px search-clear glyph with matching bounds, scaling with text.
  searchClear,

  /// A 32px circular rail action with 16px artwork and matching hit bounds.
  rail,

  /// A 36px circular icon action over a photo or video with 14px artwork on
  /// every platform, or 44px with 16px artwork at [DControlSize.large], growing
  /// with text. The media decides what reads against it, so pair it with
  /// [DButton.backgroundColor] and [DButton.foregroundColor] rather than the
  /// theme's own.
  overMedia,
}

@immutable
class DButtonStateStyle {
  const DButtonStateStyle({
    required this.foregroundColor,
    required this.backgroundColor,
    required this.iconColor,
    required this.border,
    this.backgroundOverride,
  });

  final Color? backgroundOverride;
  final Color foregroundColor;
  final Color backgroundColor;
  final Color iconColor;
  final BorderSide border;
}

@immutable
class DButtonVariantStyle {
  const DButtonVariantStyle({
    required this.enabled,
    required this.interactive,
    DButtonStateStyle? focused,
    DButtonStateStyle? expanded,
  }) : focused = focused ?? interactive,
       expanded = expanded ?? enabled;

  final DButtonStateStyle enabled;
  final DButtonStateStyle interactive;
  final DButtonStateStyle focused;

  /// Surface of an open popup trigger. Defaults to [enabled].
  final DButtonStateStyle expanded;
}

/// A compact Native button with application-owned activation and busy state.
///
/// [loading] blocks activation; callbacks own asynchronous work and errors.
/// [focusNode] is borrowed and never disposed. [label] accepts rich content;
/// Text can opt into wrapping using its own softWrap and maxLines properties.
/// Icon-only controls require an accessible tooltip. Desktop surfaces follow
/// the shared Native sizes, with platform-sized surfaces and matching hit areas.
/// The painted surface is a [DButtonDecoration]: state changes transition
/// together over 150ms, except hover changes and popup dismissal, which apply
/// immediately to avoid lingering highlights.
class DButton extends StatelessWidget {
  const DButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.description,
    this.trailing,
    this.iconPosition = DButtonIconPosition.start,
    this.expanded = false,
    this.invalid = false,
    this.hasPopup = false,
    this.isLink = false,
    this.variant = DButtonVariant.primary,
    this.size = DButtonSize.regular,
    this.density = DButtonDensity.standard,
    this.loading = false,
    this._loadingSemanticLabel,
    this.loadingLabel,
    this.tooltip,
    this.tooltipSide = DTooltipSide.top,
    this.shortcut,
    this.semanticLabel,
    this.focusNode,
    this.mouseCursor,
    this.autofocus = false,
    this.alignment = Alignment.center,
    this.shape = DButtonShape.rounded,
    this.borderRadius,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.interactiveBackgroundColor,
  }) : _iconOnly = false;

  const DButton.iconOnly({
    super.key,
    required Widget icon,
    required String tooltip,
    this.tooltipSide = DTooltipSide.top,
    required this.onPressed,
    this.variant = DButtonVariant.primary,
    this.size = DButtonSize.regular,
    this.density = DButtonDensity.standard,
    this.loading = false,
    this._loadingSemanticLabel,
    this.shortcut,
    this.semanticLabel,
    this.focusNode,
    this.mouseCursor,
    this.autofocus = false,
    this.alignment = Alignment.center,
    this.shape = DButtonShape.rounded,
    this.borderRadius,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.interactiveBackgroundColor,
    this.expanded = false,
    this.invalid = false,
    this.hasPopup = false,
    this.isLink = false,
  }) : iconPosition = DButtonIconPosition.start,
       label = const SizedBox.shrink(),
       description = null,
       trailing = null,
       loadingLabel = null,
       // ignore: prefer_initializing_formals
       icon = icon,
       // ignore: prefer_initializing_formals
       tooltip = tooltip,
       _iconOnly = true;

  final Widget label;
  final VoidCallback? onPressed;
  final Widget? icon;

  /// Secondary text for the opt-in [DButtonVariant.resume] card.
  final Widget? description;

  /// Passive restore artwork for [DButtonVariant.resume], never another target.
  final Widget? trailing;
  final DButtonIconPosition iconPosition;

  /// Open popup triggers keep their expanded surface. With [hasPopup] the
  /// state is also exposed to assistive technology. A primary
  /// [DButtonDensity.chrome] button sits on a capsule of its own fill, so
  /// there this draws the button held in.
  final bool expanded;

  /// Validation styling and semantics for a form or popup trigger.
  final bool invalid;

  /// Exposes popup and expanded semantics without changing the button's shape.
  final bool hasPopup;

  /// Gives navigation callbacks a link role while retaining button styling.
  /// The application owns route or URL opening; no networking is performed.
  final bool isLink;
  final DButtonVariant variant;
  final DButtonSize size;

  /// Mobile navigation supersedes [size] with a 44px surface, 18px icon and
  /// regular typography. It grows with text scaling.
  /// Mobile dock supersedes [size] with a 46px clear surface and 11px label;
  /// DMobileDockItem supplies its selected icon capsule and inline count.
  /// Mobile dock action supersedes [size] with a 44px surface and 20px icon;
  /// icon-only, it takes its parent's width with the icon centred.
  /// Compact toolbar supersedes [size] with small typography, 14px icons and
  /// 24px artwork (32px wide for icon-only actions), with matching hit areas.
  /// Chat message actions use 26px artwork, 11px icons and 6px corners.
  final DButtonDensity density;

  final bool loading;

  final String? _loadingSemanticLabel;

  /// Localizable busy status, separate from the persistent action name.
  String get loadingSemanticLabel =>
      _loadingSemanticLabel ?? appL10n.loadingDbutton;
  final Widget? loadingLabel;
  final String? tooltip;

  /// Preferred placement of the tooltip relative to the button.
  final DTooltipSide tooltipSide;
  final DShortcut? shortcut;
  final String? semanticLabel;
  final FocusNode? focusNode;

  /// Cursor for enabled actions, e.g. an open hand on a drag handle.
  /// Disabled actions retain the default arrow.
  final MouseCursor? mouseCursor;
  final bool autofocus;
  final AlignmentGeometry alignment;

  /// Primary actions default to a pill; other buttons use the control radius.
  final DButtonShape shape;

  final BorderRadiusGeometry? borderRadius;

  /// Overrides the variant's fill in every state, including expanded and
  /// disabled. [interactiveBackgroundColor] takes precedence while hovered
  /// or focused. Use [foregroundColor] to override the variant's label and icon.
  final Color? backgroundColor;

  /// Overrides label and icon color together, including disabled states.
  /// The focus ring retains its separate themed color.
  final Color? foregroundColor;

  /// Overrides the one-pixel border in every state except [invalid]. The themed focus
  /// ring remains visible, and joined groups still omit the shared border.
  final Color? borderColor;

  /// Overrides the hover/focus fill.
  /// An expanded secondary button keeps its expanded fill instead.
  final Color? interactiveBackgroundColor;
  final bool _iconOnly;

  static double fontSizeFor(DButtonSize size) => DControlStyle.fontSize(size);

  /// Two text lines and visible insets, growing with the user's text size.
  static double resumeHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return (17 + scaler.scale(13.5) * 18 / 13.5 + scaler.scale(12) * 16 / 12)
        .clamp(52, double.infinity);
  }

  /// Width reserved by compact composer actions; touch keeps regular geometry.
  static double composerBlockWidth(BuildContext context) {
    final height = DControlStyle.scaledHeight(
      DButtonSize.regular,
      MediaQuery.textScalerOf(context),
      context: context,
    );
    return DControlStyle.isTouch(context)
        ? height
        : height * 20 / DControlStyle.regularHeight;
  }

  DButtonVariantStyle _referenceStyle(DTokens tokens, bool dark) {
    final buttons = tokens.buttonTheme;
    final subduedForeground = buttons.accent.foreground;
    DButtonStateStyle state(
      Color background,
      Color foreground, [
      Color? border,
    ]) => DButtonStateStyle(
      foregroundColor: foreground,
      backgroundColor: background,
      iconColor: foreground,
      border: BorderSide(color: border ?? Colors.transparent),
    );
    DButtonVariantStyle pair(
      Color background,
      Color hover,
      Color foreground, {
      Color? border,
      Color? hoverBorder,
      bool hoverWhenExpanded = false,
    }) {
      final rest = state(background, foreground, border);
      final active = state(hover, foreground, hoverBorder ?? border);
      return DButtonVariantStyle(
        enabled: rest,
        interactive: active,
        focused: rest,
        expanded: hoverWhenExpanded ? active : rest,
      );
    }

    DButtonVariantStyle quietStyle() {
      final surface = tokens.quietControlSurface(
        selected: variant == DButtonVariant.quietSelected,
      );
      return pair(
        surface.background,
        surface.hover,
        surface.foreground,
        hoverWhenExpanded: true,
      );
    }

    return switch (variant) {
      DButtonVariant.recessed => pair(
        Colors.black.withValues(alpha: dark ? .16 : .045),
        (dark ? Colors.white : Colors.black).withValues(
          alpha: dark ? .05 : .07,
        ),
        buttons.outline.foreground,
      ),
      DButtonVariant.resume => pair(
        tokens.wellFill,
        tokens.wellFill,
        tokens.foreground,
        border: Color.lerp(tokens.background, tokens.foreground, .12),
      ),
      DButtonVariant.primary => pair(
        buttons.primary.background,
        buttons.primary.hover,
        buttons.primary.foreground,
        hoverWhenExpanded: true,
      ),
      DButtonVariant.outline => pair(
        buttons.outline.background,
        buttons.outline.hover,
        buttons.outline.foreground,
        border: buttons.outline.border,
        hoverBorder: buttons.outline.hoverBorder,
        hoverWhenExpanded: true,
      ),
      DButtonVariant.secondary ||
      DButtonVariant.tool ||
      DButtonVariant.quiet ||
      DButtonVariant.quietSelected => quietStyle(),
      DButtonVariant.dashedTile => DButtonVariantStyle(
        enabled: state(
          Colors.transparent,
          tokens.mutedForeground,
          tokens.border,
        ),
        interactive: state(
          buttons.accent.hover,
          tokens.foreground,
          tokens.border,
        ),
        focused: state(Colors.transparent, tokens.foreground, tokens.border),
      ),
      DButtonVariant.ghost => DButtonVariantStyle(
        enabled: state(Colors.transparent, subduedForeground),
        interactive: state(buttons.accent.hover, tokens.foreground),
        focused: state(Colors.transparent, tokens.foreground),
        expanded: state(buttons.accent.hover, tokens.foreground),
      ),
      DButtonVariant.inline => DButtonVariantStyle(
        enabled: state(Colors.transparent, subduedForeground),
        interactive: state(Colors.transparent, tokens.foreground),
        focused: state(Colors.transparent, tokens.foreground),
        expanded: state(Colors.transparent, tokens.foreground),
      ),
      DButtonVariant.destructive => pair(
        _alpha(tokens.destructive, dark ? .2 : .1),
        _alpha(tokens.destructive, dark ? .3 : .2),
        tokens.destructive,
      ),
      DButtonVariant.link => pair(
        Colors.transparent,
        Colors.transparent,
        tokens.primary,
      ),
    };
  }

  /// CSS opacity modifiers multiply the token's own alpha.
  static Color _alpha(Color color, double factor) =>
      color.withValues(alpha: color.a * factor);

  @override
  Widget build(BuildContext context) {
    final effectiveSemanticLabel =
        semanticLabel ?? (_iconOnly ? tooltip : null);
    final linkActivation = DLinkInteractionBinding.capture(context, onPressed);
    final theme = Theme.of(context);
    final buttons = theme.discourseButtons;
    final tokens = DTokens.of(context);
    final dark = theme.brightness == Brightness.dark;
    final filterPill = density == DButtonDensity.filterPill;
    final sheetComposerAction = density == DButtonDensity.sheetComposerAction;
    final sheet = DPhoneSheet.contains(context);
    final sheetFooterAction =
        density == DButtonDensity.standard &&
        !_iconOnly &&
        (size == DButtonSize.regular ||
            size == DButtonSize.field ||
            size == DButtonSize.action) &&
        DPhoneSheet.actionsOf(context);
    final postAction = density == DButtonDensity.postAction;

    final floatingCall = density == DButtonDensity.floatingCall;
    final timelineEnd = density == DButtonDensity.timelineEnd;
    final timeline = floatingCall || timelineEnd;
    final postReaction = density == DButtonDensity.postReaction;
    final chrome =
        density == DButtonDensity.chrome ||
        density == DButtonDensity.chromeDropdown;
    final primaryChrome = chrome && variant == DButtonVariant.primary;
    final expandedChrome =
        primaryChrome && expanded && onPressed != null && !loading;
    final headerCount = density == DButtonDensity.headerCount;
    final header = density == DButtonDensity.header || headerCount;
    // The mockup keeps its rail, sidebar and list together from 53 + 240 +
    // 420px. Use the window width, independent of the bar's available space.
    final wideHeader =
        header &&
        !DControlStyle.isTouch(context) &&
        MediaQuery.sizeOf(context).width >= 713;
    final menuAction = density == DButtonDensity.menuAction;
    final sheetMenuAction = menuAction && sheet;
    final variantStyle = _referenceStyle(tokens, dark);
    final quiet =
        variant == DButtonVariant.secondary ||
        variant == DButtonVariant.quiet ||
        variant == DButtonVariant.quietSelected;

    final mobileDockTile = density == DButtonDensity.mobileDockTile;
    final mobileDock = density == DButtonDensity.mobileDock || mobileDockTile;
    final mobileDockAction = density == DButtonDensity.mobileDockAction;
    final mobileDockCollapsed = density == DButtonDensity.mobileDockCollapsed;
    final dock = mobileDock || mobileDockAction || mobileDockCollapsed;
    final dockRound = density == DButtonDensity.dockRound;

    final chatMessageAction = density == DButtonDensity.chatMessageAction;
    final backLink = density == DButtonDensity.backLink;
    final inlineMetadata = density == DButtonDensity.inlineMetadata;
    final searchClear = density == DButtonDensity.searchClear;
    final quietSearchClear =
        searchClear &&
        (DInputGroupControlScope.maybeOf(context)?.quiet ?? false);
    final avatar = density == DButtonDensity.avatar;
    final rail = density == DButtonDensity.rail;
    final overMedia = density == DButtonDensity.overMedia;
    final dashedTile = variant == DButtonVariant.dashedTile;
    final resume = variant == DButtonVariant.resume;
    final intrinsicIcon =
        _iconOnly &&
        (size == DControlSize.chip || size == DControlSize.chrome) &&
        density == DButtonDensity.standard;
    final composerBlock = _iconOnly && density == DButtonDensity.composerBlock;
    final effectiveSize = filterPill || avatar || dock || composerBlock
        ? DButtonSize.regular
        : postReaction || postAction
        ? DButtonSize.post
        : backLink
        ? DButtonSize.toolbar
        : size;

    double resolveFontSize() {
      if (floatingCall) return 11.5;
      if (dockRound) return 15;
      if (timelineEnd || menuAction) return sheet ? 16.5 : 12.5;
      if (postReaction) return DPostReactionStyle.fontSize;
      if (sheetFooterAction) return 17;
      if (sheetComposerAction) return 16;
      if (filterPill && sheet) return 14;
      if (header || (chrome && !_iconOnly)) return 12.5;
      if (inlineMetadata) return DControlStyle.menuMetadataSizeOf(context);
      return DControlStyle.fontSize(
        dashedTile ? DButtonSize.large : effectiveSize,
        context: context,
      );
    }

    double resolveIconSize() {
      if (quietSearchClear || backLink) return 11;
      if (postReaction) return DPostReactionStyle.iconSize;
      if (timelineEnd) return sheet ? 14.5 : 11;
      if (header || rail || chatMessageAction) return 16;
      if (overMedia) return size == DButtonSize.large ? 16 : 14;
      if (chrome) return 15;
      if (dock) {
        // Dock artwork scales with the 11px destination labels.
        return 20.0 + DReferenceTextScale.scalerOf(context).scale(11) - 11;
      }
      return DControlStyle.iconDimension(effectiveSize, context: context);
    }

    double resolveGap() {
      if (timelineEnd) return sheet ? 8 : 6;
      if (postReaction) return DPostReactionStyle.gap;
      if (header) return headerCount ? 5 : 8;
      if (dashedTile) return 12;
      if (chrome) return 8;
      if (sheetComposerAction) return 6;
      if (effectiveSize == DControlSize.filter &&
          DControlStyle.usesTouchGeometry(context)) {
        return 7;
      }
      return DControlStyle.contentGap(effectiveSize);
    }

    final fontSize = resolveFontSize();
    final scaler = MediaQuery.textScalerOf(context);
    double growth(double size) => math.max(0, scaler.scale(size) - size);
    double scaledHeight(double base) =>
        base + (scaler.scale(fontSize) - fontSize) * 1.5;

    double resolveHeight() {
      if (dock) {
        final height = mobileDockCollapsed
            ? 40.0
            : mobileDockTile
            ? 56.0
            : 50.0;
        return height + growth(11);
      }
      if (floatingCall) return scaledHeight(26);
      if (timelineEnd) return scaledHeight(sheet ? 44.5 : 34);
      if (postReaction) return DPostReactionStyle.height(scaler);
      if (dockRound) return DMobileDockGeometry.circleOf(context);
      if (header) return scaledHeight(wideHeader ? 36 : 28);
      if (menuAction) return scaler.scale(fontSize) * 1.5 + (sheet ? 10 : 8);
      if (resume) return resumeHeight(context);
      if (chrome) {
        return 28 +
            growth(DControlStyle.labelFontSize) *
                DiscourseTypography.lineHeightSmall;
      }
      if (rail) return 32 + growth(14);
      if (overMedia) return (size == DButtonSize.large ? 44 : 36) + growth(14);
      if (searchClear) return scaler.scale(quietSearchClear ? 22 : 12);
      if (avatar) return 36 * math.max(1.0, scaler.scale(14) / 14);
      if (inlineMetadata || backLink) return scaler.scale(fontSize) * 1.5;
      if (dashedTile) return scaledHeight(50);
      if (chatMessageAction) return scaledHeight(26);
      if (sheetFooterAction) return 43.5 + growth(17) * 1.5;
      if (sheetComposerAction) return 48 + growth(fontSize) * 1.5;
      if (filterPill && sheet) return 36 + growth(14) * 1.5;
      return DControlStyle.scaledHeight(
        effectiveSize,
        scaler,
        context: context,
      );
    }

    final gap = resolveGap();
    final visualDimension = resolveHeight();
    final enabled = onPressed != null && !loading;
    // The mockup's `:active` scales: `.glass` for what has a fill of its own,
    // `.glass-bare` for what has none, and nothing for text or the dock's tiles.
    final joined = DJoinedControlScope.maybeOf(context);
    final pressDepth = mobileDockTile
        ? DPressDepth.still
        : switch (variant) {
            DButtonVariant.inline || DButtonVariant.link => DPressDepth.still,
            DButtonVariant.recessed => DPressDepth.inset,
            DButtonVariant.primary ||
            DButtonVariant.destructive ||
            DButtonVariant.quietSelected ||
            DButtonVariant.resume => DPressDepth.filled,
            DButtonVariant.outline ||
            DButtonVariant.dashedTile ||
            DButtonVariant.secondary ||
            DButtonVariant.quiet ||
            DButtonVariant.ghost => DPressDepth.bare,
            DButtonVariant.tool =>
              joined == null ? DPressDepth.filled : DPressDepth.bare,
          };
    final baseRadius =
        borderRadius ??
        (filterPill ? BorderRadius.circular(DRadius.pill) : null) ??
        BorderRadius.circular(
          resume
              ? 16
              : postAction
              ? 8
              : timeline ||
                    postReaction ||
                    header ||
                    chrome ||
                    avatar ||
                    rail ||
                    overMedia ||
                    shape == DButtonShape.pill ||
                    quiet ||
                    variant == DButtonVariant.tool ||
                    variant == DButtonVariant.primary
              ? DRadius.pill
              : menuAction
              ? 7
              : chatMessageAction
              ? 6
              : effectiveSize == DControlSize.tabAction
              ? 9
              : dashedTile
              ? DRadius.bubble
              : DRadius.control,
        );
    final direction = Directionality.of(context);
    final surfaceWidth = wideHeader
        ? visualDimension
        : header || chrome
        ? visualDimension + 4
        : composerBlock
        ? composerBlockWidth(context)
        : (effectiveSize == DControlSize.chip)
        ? visualDimension + 8
        : visualDimension;
    final iconOnlySurfaceSize = Size(surfaceWidth, visualDimension);
    // A part of a floating tool pill is as wide as what it holds, and no
    // narrower than it is tall, with its glyph from its leading inset. The
    // pill's ends curve in on what is at them, so those stand further in.
    final pillPart =
        variant == DButtonVariant.tool &&
        joined?.quiet == true &&
        effectiveSize == DControlSize.floating;
    final squareIcon = _iconOnly && !intrinsicIcon && !pillPart;
    var radius =
        joined?.resolveRadius(baseRadius, direction) ??
        baseRadius.resolve(direction);
    // The transparent Material must not tween between equivalent pill shapes
    // when a fit row changes labeled controls to icons.
    final materialRadius = radius;
    if (_iconOnly) {
      // Interpolate the visible corners, not the oversized pill sentinel.
      // A 999px radius stays circular until the very end of a shape tween.
      final visible = radius
          .toRRect(Offset.zero & iconOnlySurfaceSize)
          .scaleRadii();
      radius = BorderRadius.only(
        topLeft: visible.tlRadius,
        topRight: visible.trRadius,
        bottomLeft: visible.blRadius,
        bottomRight: visible.brRadius,
      );
    }
    final effectiveAnimationDuration = DMotion.duration(
      context,
      DControlStyle.duration,
    );
    final destructiveRing = invalid || variant == DButtonVariant.destructive;
    final ringColor = destructiveRing ? tokens.destructive : tokens.focusRing;

    DButtonStateStyle withBackground(
      DButtonStateStyle state, {
      bool interactive = false,
    }) {
      final background = interactive
          ? interactiveBackgroundColor ?? backgroundColor
          : backgroundColor;
      if (background == null && foregroundColor == null) return state;
      return DButtonStateStyle(
        foregroundColor: foregroundColor ?? state.foregroundColor,
        backgroundColor: background ?? state.backgroundColor,
        backgroundOverride: background,
        iconColor: foregroundColor ?? state.iconColor,
        border: state.border,
      );
    }

    DButtonStateStyle resolveState(Set<WidgetState> states) {
      final hoveredOrPressed =
          states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed);
      if (menuAction) {
        return DButtonStateStyle(
          foregroundColor: tokens.primary,
          iconColor: tokens.primary,
          backgroundColor: enabled && hoveredOrPressed
              ? DControlStyle.rowHover(tokens)
              : Colors.transparent,
          border: BorderSide.none,
        );
      }
      if (joined?.quiet == true && (variant == DButtonVariant.tool || quiet)) {
        final tool = variant == DButtonVariant.tool;
        final surface = tokens.quietControlSurface(
          selected: !tool && joined!.quietSelected,
        );
        final hover = tool
            ? surface.hover
            : (dark ? Colors.white : Colors.black).withValues(
                alpha: dark ? .06 : .05,
              );
        return DButtonStateStyle(
          foregroundColor: surface.foreground,
          iconColor: surface.foreground,
          backgroundColor: enabled && (hoveredOrPressed || expanded)
              ? hover
              : Colors.transparent,
          border: BorderSide.none,
        );
      }
      final disabled = states.contains(WidgetState.disabled);
      final interactive = !disabled && hoveredOrPressed;
      if (postAction) {
        final restingShare = tokens.postActionForegroundShare;
        final foreground = Color.lerp(
          tokens.background,
          tokens.foreground,
          interactive || states.contains(WidgetState.focused)
              ? math.max(.62, restingShare)
              : restingShare,
        )!;
        return DButtonStateStyle(
          foregroundColor: foreground,
          iconColor: foreground,
          backgroundColor: interactive
              ? tokens.foreground.withValues(alpha: .08)
              : Colors.transparent,
          border: BorderSide.none,
        );
      }
      if (timeline) {
        final foreground =
            foregroundColor ??
            Color.lerp(
              tokens.background,
              tokens.foreground,
              floatingCall
                  ? .50
                  : disabled
                  ? .35
                  : .90,
            )!;
        return DButtonStateStyle(
          foregroundColor: foreground,
          iconColor: foreground,
          backgroundColor: floatingCall
              ? tokens.panelBackground
              : Color.lerp(
                  tokens.background,
                  tokens.foreground,
                  interactive ? .14 : .10,
                )!,
          border: floatingCall
              ? BorderSide(
                  color: Color.lerp(tokens.background, tokens.foreground, .22)!,
                )
              : BorderSide.none,
        );
      }
      if (postReaction) {
        final foreground = DPostReactionStyle.foreground(tokens);
        return DButtonStateStyle(
          foregroundColor: foreground,
          iconColor: foreground,
          backgroundColor: DPostReactionStyle.fill(
            tokens,
            interacting: interactive,
          ),
          border: BorderSide.none,
        );
      }
      if (chrome) {
        final foreground =
            foregroundColor ??
            (primaryChrome
                ? tokens.buttonTheme.primary.foreground
                : tokens.mutedForeground);
        return DButtonStateStyle(
          foregroundColor: foreground,
          iconColor: foreground,
          backgroundColor: expandedChrome
              ? density == DButtonDensity.chrome
                    ? foreground.withValues(alpha: .18)
                    : tokens.buttonTheme.primary.background
              : interactive
              ? (primaryChrome || dark ? Colors.white : Colors.black)
                    .withValues(alpha: primaryChrome ? .16 : (dark ? .09 : .06))
              : Colors.transparent,
          border: BorderSide.none,
        );
      }
      if (mobileDock) {
        final foreground = foregroundColor ?? tokens.mutedForeground;
        return DButtonStateStyle(
          foregroundColor: foreground,
          iconColor: foreground,
          backgroundColor:
              (hoveredOrPressed ? interactiveBackgroundColor : null) ??
              backgroundColor ??
              Colors.transparent,
          border: BorderSide.none,
        );
      }
      if (disabled) {
        final base = withBackground(variantStyle.enabled);
        return variant == DButtonVariant.primary ||
                variant == DButtonVariant.destructive ||
                foregroundColor != null
            ? base
            : DButtonStateStyle(
                foregroundColor: tokens.mutedForeground,
                iconColor: tokens.mutedForeground,
                backgroundColor: base.backgroundColor,
                backgroundOverride: base.backgroundOverride,
                border: base.border,
              );
      }
      if (expanded && (!interactive || variant == DButtonVariant.secondary)) {
        return withBackground(variantStyle.expanded);
      }
      if (interactive) {
        return withBackground(variantStyle.interactive, interactive: true);
      }
      if (states.contains(WidgetState.focused)) {
        return withBackground(variantStyle.focused, interactive: true);
      }
      return withBackground(variantStyle.enabled);
    }

    double quietInset() {
      if (effectiveSize == DControlSize.large &&
          DControlStyle.usesTouchGeometry(context)) {
        return 16;
      }
      if (effectiveSize == DControlSize.filter &&
          DControlStyle.usesTouchGeometry(context)) {
        if (DControlStyle.usesPageFilterGeometry(context)) {
          return DControlStyle.touchFilterInset;
        }
        return DFitRow.closedUpOf(context) ? 10 : 12;
      }
      return joined?.quiet == true ? 8 : 11;
    }

    EdgeInsetsGeometry contentPadding() {
      if (pillPart) {
        return EdgeInsetsDirectional.only(
          start: joined!.first ? 15 : 12,
          end: joined.last ? 15 : 12,
        );
      }
      if (filterPill) return const EdgeInsets.symmetric(horizontal: 9);
      if (dockRound) return const EdgeInsets.symmetric(horizontal: 18);
      if (timeline) {
        return _iconOnly
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(horizontal: floatingCall ? 11 : 7);
      }
      if (sheetFooterAction) {
        final lineHeight = (scaler.scale(17) * 1.5).ceilToDouble();
        return EdgeInsets.symmetric(
          horizontal: variant == DButtonVariant.primary ? 21 : 18.5,
          vertical: math.max(0, (visualDimension - lineHeight) / 2),
        );
      }
      if (sheetMenuAction) {
        return const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5);
      }
      if (menuAction) {
        return const EdgeInsets.symmetric(horizontal: 8, vertical: 4);
      }
      if (header) {
        return _iconOnly
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(
                horizontal: headerCount ? 9 : 10,
                vertical: 1,
              );
      }
      if (postReaction) {
        return _iconOnly
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 10);
      }
      if (resume) return const EdgeInsets.all(8);
      if (avatar) return const EdgeInsets.all(2);
      if (density == DButtonDensity.chromeDropdown) {
        return const EdgeInsetsDirectional.only(end: 3);
      }
      if (_iconOnly && !intrinsicIcon) return EdgeInsets.zero;
      if (sheetComposerAction) {
        return const EdgeInsets.symmetric(horizontal: 20);
      }
      if (chrome) {
        return EdgeInsets.symmetric(
          horizontal: variant == DButtonVariant.primary ? 11 : 10,
        );
      }
      if (mobileDock || backLink || inlineMetadata) return EdgeInsets.zero;
      if (dashedTile) return const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 8);
      if (variant == DButtonVariant.inline) {
        return const EdgeInsets.symmetric(vertical: 1);
      }
      if (quiet) {
        return EdgeInsets.symmetric(horizontal: quietInset(), vertical: 1);
      }
      if (DControlStyle.isApplicationSize(effectiveSize)) {
        return EdgeInsets.symmetric(
          horizontal: DControlStyle.horizontalInset(
            effectiveSize,
            context: context,
          ),
          vertical: 1,
        );
      }
      final hasIcon = icon != null || (loading && loadingLabel != null);
      final small = effectiveSize == DButtonSize.small;
      final iconInset = small ? 6.0 : 8.0;
      final labelInset = small ? 8.0 : 12.0;
      return EdgeInsetsDirectional.only(
        start: hasIcon && iconPosition == DButtonIconPosition.start
            ? iconInset
            : labelInset,
        end: hasIcon && iconPosition == DButtonIconPosition.end
            ? iconInset
            : labelInset,
        top: 1,
        bottom: 1,
      );
    }

    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        squareIcon
            ? iconOnlySurfaceSize
            : Size(
                pillPart || postReaction ? visualDimension : 0,
                visualDimension,
              ),
      ),
      fixedSize: squareIcon
          ? WidgetStatePropertyAll(iconOnlySurfaceSize)
          : null,
      maximumSize: squareIcon
          ? WidgetStatePropertyAll(iconOnlySurfaceSize)
          : const WidgetStatePropertyAll(Size.infinite),
      padding: WidgetStatePropertyAll(contentPadding()),
      textStyle: WidgetStateProperty.resolveWith(
        (states) => theme.textTheme.labelLarge!.copyWith(
          fontSize: mobileDock ? 11 : fontSize,
          height:
              filterPill ||
                  sheetFooterAction ||
                  sheetComposerAction ||
                  timeline ||
                  postReaction ||
                  header ||
                  menuAction ||
                  inlineMetadata
              ? 1.5
              : mobileDock
              ? 13 / 11
              : dashedTile
              ? DControlStyle.lineHeight(DButtonSize.large, context: context) /
                    fontSize
              : DControlStyle.lineHeight(effectiveSize, context: context) /
                    fontSize,
          fontWeight: floatingCall || header || menuAction
              ? FontWeight.w600
              : timelineEnd || postReaction || mobileDock || backLink || quiet
              ? FontWeight.w500
              : variant == DButtonVariant.primary || dashedTile
              ? FontWeight.w600
              : FontWeight.w400,
          letterSpacing: 0,
          decoration:
              variant == DButtonVariant.link &&
                  states.contains(WidgetState.hovered)
              ? TextDecoration.underline
              : TextDecoration.none,
        ),
      ),
      iconSize: WidgetStatePropertyAll(resolveIconSize()),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => resolveState(states).foregroundColor,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (states) => resolveState(states).iconColor,
      ),
      // The surface built below paints fill, border and ring so that they
      // transition together; the Material stays transparent.
      backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
      side: const WidgetStatePropertyAll(BorderSide.none),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: materialRadius),
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      animationDuration: effectiveAnimationDuration,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      mouseCursor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? SystemMouseCursors.basic
            : mouseCursor ?? SystemMouseCursors.click,
      ),
      alignment: pillPart ? AlignmentDirectional.centerStart : alignment,
      backgroundBuilder: (context, states, child) {
        final state = resolveState(states);
        final focused =
            states.contains(WidgetState.focused) &&
            DFocusHighlight.visibleOf(context);

        final border = state.border;
        final resolvedBorderColor = invalid
            ? _alpha(tokens.destructive, dark ? .5 : 1)
            : joined?.sharedOutline == true
            ? Colors.transparent
            : borderColor ??
                  (avatar ? tokens.border : null) ??
                  (border.style == BorderStyle.none || border.width == 0
                      ? Colors.transparent
                      : border.color);
        final flatSurface = _DButtonSurface(
          duration: effectiveAnimationDuration,
          hovered:
              states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed),
          expanded: expanded,
          decoration: DButtonDecoration(
            color: state.backgroundColor,
            borderColor: resolvedBorderColor,
            borderRadius: radius,
            ringColor: ringColor,
            ringWidth: focused || invalid ? DControlStyle.focusWidth : 0,
            ringOffset: DControlStyle.focusOffset,
            strokeWidth: avatar ? 2 : 1,
            dashed: dashedTile,
            joinedAxis: joined?.omitsLeadingBorder ?? false
                ? joined!.axis
                : null,
          ),
          child: _SurfaceForeground(
            iconColor: state.iconColor,
            textColor: state.foregroundColor,
            child: child ?? const SizedBox.shrink(),
          ),
        );
        final artwork = DControlArtwork(child: flatSurface);
        final result = joined == null
            ? artwork
            : DJoinedControlSurface(child: artwork);
        return resume
            ? _ResumeInteraction(
                active:
                    enabled &&
                    (states.contains(WidgetState.hovered) ||
                        states.contains(WidgetState.pressed) ||
                        focused),
                child: result,
              )
            : result;
      },
    );

    final leadingIcon = dashedTile && icon != null
        ? SizedBox(
            width: 34,
            height: 34,
            child: DecoratedBox(
              decoration: DButtonDecoration(
                color: Colors.transparent,
                borderColor: tokens.border,
                borderRadius: BorderRadius.circular(DRadius.control),
                strokeWidth: 1,
                dashed: true,
              ),
              child: Center(child: icon),
            ),
          )
        : icon;
    Widget labeled(Widget text, Widget? glyph) {
      final content = inlineMetadata && glyph == null
          ? text
          : ExcludeSemantics(excluding: semanticLabel != null, child: text);
      return DefaultTextStyle.merge(
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        child: glyph == null
            ? content
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconPosition == DButtonIconPosition.start) ...[
                    glyph,
                    SizedBox(width: gap),
                  ],
                  Flexible(child: content),
                  if (iconPosition == DButtonIconPosition.end) ...[
                    SizedBox(width: gap),
                    glyph,
                  ],
                ],
              ),
      );
    }

    Widget child;
    if (_iconOnly) {
      child = ExcludeSemantics(child: icon!);
    } else if (resume) {
      child = ExcludeSemantics(
        excluding: semanticLabel != null,
        child: _ResumeContent(
          icon: icon,
          label: label,
          description: description,
          trailing: trailing,
        ),
      );
    } else {
      child = labeled(
        label,
        leadingIcon == null ? null : ExcludeSemantics(child: leadingIcon),
      );
    }
    if (avatar && _iconOnly) {
      child = SizedBox.expand(child: child);
    }
    if (dock) {
      child = DIconGlyphTheme.mobileChrome(child: child);
    } else if (header ||
        chrome ||
        DControlStyle.isApplicationSize(effectiveSize)) {
      child = DIconGlyphTheme(scale: 1, naturalWidth: true, child: child);
    }
    if (loading) {
      final labelChild = child;
      // The reference Spinner carries its own size-4 class, so it stays 16px
      // where a plain icon would shrink with the xs and sm sizes.
      const indicator = DSpinner(semanticLabel: null);
      child = loadingLabel == null
          ? indicator
          : labeled(loadingLabel!, indicator);
      if (!_iconOnly && semanticLabel == null) {
        child = Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(child: child),
            // Keep the label's own semantics without painting it or changing
            // the loading content's size. Its layout keeps the usual constraints.
            SizedOverflowBox(
              size: Size.zero,
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0,
                  alwaysIncludeSemantics: true,
                  child: labelChild,
                ),
              ),
            ),
          ],
        );
      }
    }

    // The exterior ring paints beyond the Material, so the button never clips.
    Widget result = inlineMetadata
        ? _DInlineButtonPrimitive(
            onPressed: enabled ? linkActivation.onPressed : null,
            style: style,
            focusNode: focusNode,
            autofocus: autofocus,
            excludeSemantics: semanticLabel != null,
            child: child,
          )
        : _DPressableButton(
            onPressed: enabled ? linkActivation.onPressed : null,
            style: style,
            focusNode: focusNode,
            autofocus: autofocus,
            isLink: isLink,
            depth: pressDepth,
            child: child,
          );
    if (!enabled && !timelineEnd) {
      result = Opacity(opacity: buttons.disabledOpacity, child: result);
    }
    if (tooltip case final tooltip?) {
      result = DTooltip(
        message: tooltip,
        side: tooltipSide,
        shortcut: shortcut,
        excludeFromSemantics: effectiveSemanticLabel != null,
        child: result,
      );
    }

    if (backLink) {
      // The reference chevron has no leading bearing: tuck the link 2px
      // into the page gutter while keeping its focus ring and target together.
      result = Transform.translate(
        offset: Offset(direction == TextDirection.ltr ? -2 : 2, 0),
        child: result,
      );
    }

    return DControlMotion(
      child: linkActivation.wrap(
        MergeSemantics(
          child: Semantics(
            button: !isLink,
            link: isLink,
            enabled: enabled,
            expanded: hasPopup ? expanded : null,
            validationResult: invalid
                ? SemanticsValidationResult.invalid
                : SemanticsValidationResult.none,
            liveRegion: loading,
            label: effectiveSemanticLabel,
            value: loading ? loadingSemanticLabel : null,
            child: result,
          ),
        ),
      ),
    );
  }
}

class _ResumeInteraction extends InheritedWidget {
  const _ResumeInteraction({required this.active, required super.child});
  final bool active;

  @override
  bool updateShouldNotify(_ResumeInteraction oldWidget) =>
      active != oldWidget.active;
}

class _ResumeContent extends StatelessWidget {
  const _ResumeContent({
    required this.icon,
    required this.label,
    required this.description,
    required this.trailing,
  });

  final Widget? icon;
  final Widget label;
  final Widget? description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final active =
        context
            .dependOnInheritedWidgetOfExactType<_ResumeInteraction>()
            ?.active ??
        false;
    final duration = DMotion.duration(
      context,
      const Duration(milliseconds: 150),
    );
    return Row(
      spacing: 12,
      children: [
        if (icon != null)
          ExcludeSemantics(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: tokens.buttonTheme.primary.background,
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: DIconGlyphTheme(
                scale: 1,
                child: IconTheme.merge(
                  data: IconThemeData(
                    size: 14,
                    color: tokens.buttonTheme.primary.foreground,
                  ),
                  child: icon!,
                ),
              ),
            ),
          ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: DiscourseTypography.compact,
                  height: 18 / 13.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.foreground,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                child: label,
              ),
              if (description != null)
                DefaultTextStyle.merge(
                  style: TextStyle(
                    fontSize: DiscourseTypography.xs,
                    height: 16 / 12,
                    fontWeight: FontWeight.w400,
                    color: tokens.mutedForeground,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  child: description!,
                ),
            ],
          ),
        ),
        if (trailing != null)
          ExcludeSemantics(
            child: AnimatedContainer(
              duration: duration,
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: active
                    ? tokens.primary.withValues(alpha: .12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(DRadius.pill),
              ),
              alignment: Alignment.center,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: active ? -2 : 0),
                duration: duration,
                builder: (context, rise, child) =>
                    Transform.translate(offset: Offset(0, rise), child: child),
                child: IconTheme.merge(
                  data: IconThemeData(
                    size: 18,
                    color: tokens.buttonTheme.accent.foreground,
                  ),
                  child: trailing!,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// Apply hover changes immediately: entry must not cycle through intermediate
// fills, and exit must not leave a trail on adjacent controls. Clear expanded
// styling immediately on dismissal too. Other state changes keep the shared
// control transition.
class _DButtonSurface extends StatefulWidget {
  const _DButtonSurface({
    required this.duration,
    required this.hovered,
    required this.expanded,
    required this.decoration,
    required this.child,
  });

  final Duration duration;
  final bool hovered;
  final bool expanded;
  final DButtonDecoration decoration;
  final Widget? child;

  @override
  State<_DButtonSurface> createState() => _DButtonSurfaceState();
}

class _DButtonSurfaceState extends State<_DButtonSurface> {
  bool _skipTransition = false;

  @override
  void didUpdateWidget(_DButtonSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final box = context.findRenderObject() as RenderDecoratedBox;
    final old = box.decoration as DButtonDecoration;
    final next = widget.decoration;
    // Fit passes can alternate a pill's sentinel and resolved radius. Compare
    // the painted shape so this cannot start an invisible transition.
    final equivalentSurface =
        box.hasSize &&
        old.color == next.color &&
        old.borderColor == next.borderColor &&
        old.ringColor == next.ringColor &&
        old.ringWidth == next.ringWidth &&
        old.ringOffset == next.ringOffset &&
        old.joinedAxis == next.joinedAxis &&
        old.strokeWidth == next.strokeWidth &&
        old.dashed == next.dashed &&
        old.borderRadius.toRRect(Offset.zero & box.size).scaleRadii() ==
            next.borderRadius.toRRect(Offset.zero & box.size).scaleRadii();
    _skipTransition =
        equivalentSurface ||
        oldWidget.hovered != widget.hovered ||
        (oldWidget.expanded && !widget.expanded);
  }

  @override
  Widget build(BuildContext context) => DImplicitTransition<Decoration>(
    value: widget.decoration,
    duration: _skipTransition ? Duration.zero : widget.duration,
    curve: Curves.ease,
    lerp: _lerpDecoration,
    // A Container would add a Padding of the decoration's padding, which a
    // control decoration never has: one render object per button for nothing.
    builder: (context, decoration) =>
        DecoratedBox(decoration: decoration, child: widget.child),
  );
}

/// Merges a surface's foreground colours into the ambient icon theme and
/// text style, as IconTheme.merge and DefaultTextStyle.merge would, in one
/// element instead of two builders: every button has a surface.
class _SurfaceForeground extends StatelessWidget {
  const _SurfaceForeground({
    required this.iconColor,
    required this.textColor,
    required this.child,
  });

  final Color? iconColor;
  final Color? textColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final icons =
        context.dependOnInheritedWidgetOfExactType<IconTheme>()?.data ??
        const IconThemeData.fallback();
    final text = DefaultTextStyle.of(context);
    return IconTheme(
      data: icons.merge(IconThemeData(color: iconColor)),
      child: DefaultTextStyle(
        style: text.style.merge(TextStyle(color: textColor)),
        textAlign: text.textAlign,
        softWrap: text.softWrap,
        overflow: text.overflow,
        maxLines: text.maxLines,
        textWidthBasis: text.textWidthBasis,
        textHeightBehavior: text.textHeightBehavior,
        child: child,
      ),
    );
  }
}

Decoration _lerpDecoration(Decoration a, Decoration b, double t) =>
    Decoration.lerp(a, b, t)!;

TextStyle _lerpTextStyle(TextStyle a, TextStyle b, double t) =>
    TextStyle.lerp(a, b, t)!;

/// The painted button surface: a fill clipped to the padding box, a one-pixel
/// border and exterior focus or invalid ring.
///
/// A visible border surrounds the fill; borderless surfaces fill their bounds.
/// [DControlDecoration.joinedAxis] names the axis along
/// which the leading edge is shared with a preceding control: that edge has no
/// border and the fill reaches it. The ring is painted outside the bounds.
typedef DButtonDecoration = DControlDecoration;

// Inline metadata shares the Native styles with a compact focus and tap owner.
class _DInlineButtonPrimitive extends StatefulWidget {
  const _DInlineButtonPrimitive({
    required this.onPressed,
    required this.style,
    required this.focusNode,
    required this.autofocus,
    required this.excludeSemantics,
    required this.child,
  });

  final VoidCallback? onPressed;
  final ButtonStyle style;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Whether the button's own label replaces what its content says, which
  /// its semantics node then leaves out instead of an ExcludeSemantics box.
  final bool excludeSemantics;
  final Widget child;

  @override
  State<_DInlineButtonPrimitive> createState() =>
      _DInlineButtonPrimitiveState();
}

class _DInlineButtonPrimitiveState extends State<_DInlineButtonPrimitive> {
  final _states = <WidgetState>{};
  FocusNode? _ownedFocus;
  FocusNode get _focus =>
      widget.focusNode ?? (_ownedFocus ??= FocusNode(debugLabel: 'DButton'));
  Timer? _keyboardPress;
  bool get _enabled => widget.onPressed != null;
  late final Map<Type, Action<Intent>> _actions = {
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => _activateFromKeyboard(),
    ),
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: (_) => _activateFromKeyboard(),
    ),
  };

  void _update(WidgetState state, bool value) {
    if (value ? _states.add(state) : _states.remove(state)) setState(() {});
  }

  void _activate() {
    if (!_enabled) return;
    if (widget.style.enableFeedback ?? true) {
      unawaited(Feedback.forTap(context));
    }
    widget.onPressed!();
  }

  // Created on the first press: a resting row of these buttons allocates no
  // recognizers, as a GestureDetector would for each one when it mounts.
  TapGestureRecognizer? _tap;

  void _pointerDown(PointerDownEvent event) {
    if (!_enabled) return;
    (_tap ??= TapGestureRecognizer(debugOwner: this)
        ..onTapDown = _pressDown
        ..onTapUp = _pressUp
        ..onTapCancel = _pressCancel
        ..onTap = _activate)
      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
      ..addPointer(event);
  }

  void _pressDown(TapDownDetails _) => _update(WidgetState.pressed, true);
  void _pressUp(TapUpDetails _) => _update(WidgetState.pressed, false);
  void _pressCancel() => _update(WidgetState.pressed, false);

  @override
  void didUpdateWidget(_DInlineButtonPrimitive oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A disabled button stops following a press, as a detector that loses
    // its tap callbacks drops its recognizer.
    if (!_enabled) _dropTap();
  }

  // Disposing a recognizer that follows a press cancels it, and this state's
  // cancel callback must not run while it is being disposed. A build drops
  // the pressed state of a disabled button.
  void _dropTap() {
    _tap
      ?..onTapCancel = null
      ..dispose();
    _tap = null;
  }

  void _activateFromKeyboard() {
    if (!_enabled) return;
    _keyboardPress?.cancel();
    _update(WidgetState.pressed, true);
    _activate();
    _keyboardPress = Timer(const Duration(milliseconds: 100), () {
      if (mounted) _update(WidgetState.pressed, false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_enabled) {
      _states.remove(WidgetState.disabled);
    } else {
      _states
        ..add(WidgetState.disabled)
        ..remove(WidgetState.pressed)
        ..remove(WidgetState.hovered)
        ..remove(WidgetState.focused);
    }
    final style = widget.style;
    final minimum = style.minimumSize!.resolve(_states)!;
    final maximum = style.maximumSize!.resolve(_states)!;
    var constraints = BoxConstraints(
      minWidth: minimum.width,
      minHeight: minimum.height,
      maxWidth: maximum.width,
      maxHeight: maximum.height,
    );
    final fixed = style.fixedSize?.resolve(_states);
    if (fixed != null) {
      final size = constraints.constrain(fixed);
      constraints = constraints.copyWith(
        minWidth: size.width.isFinite ? size.width : null,
        maxWidth: size.width.isFinite ? size.width : null,
        minHeight: size.height.isFinite ? size.height : null,
        maxHeight: size.height.isFinite ? size.height : null,
      );
    }
    final padding = style.padding!.resolve(_states)!;
    final aligned = Align(
      alignment: style.alignment!,
      widthFactor: 1,
      heightFactor: 1,
      child: widget.child,
    );
    // Inline metadata has no padding in any state, so leaving the Padding out
    // never changes the tree's shape between builds.
    final content = padding == EdgeInsets.zero
        ? aligned
        : Padding(padding: padding, child: aligned);
    // The pieces of a FocusableActionDetector this button uses. Its hover and
    // focus highlight bookkeeping (a global key, a highlight mode listener and
    // a post-frame callback per mount) has no callback here, and metadata rows
    // mount these buttons by the dozen. The actions stay in the tree while
    // disabled so that toggling keeps its shape.
    final canRequestFocus = switch (MediaQuery.maybeNavigationModeOf(context)) {
      NavigationMode.directional => true,
      NavigationMode.traditional || null => _enabled,
    };
    // The node Focus would describe in a Semantics of its own: this widget
    // rebuilds whenever focus arrives or leaves.
    return Semantics(
      container: true,
      excludeSemantics: widget.excludeSemantics,
      enabled: _enabled,
      onTap: _enabled ? _activate : null,
      onFocus: defaultTargetPlatform != TargetPlatform.iOS && canRequestFocus
          ? _focus.requestFocus
          : null,
      focusable: canRequestFocus,
      focused: canRequestFocus ? _focus.hasPrimaryFocus : null,
      child: Actions(
        actions: _enabled ? _actions : const <Type, Action<Intent>>{},
        child: Focus(
          focusNode: _focus,
          autofocus: widget.autofocus,
          canRequestFocus: canRequestFocus,
          includeSemantics: false,
          onFocusChange: (value) => _update(WidgetState.focused, value),
          child: _PressRegion(
            cursor: style.mouseCursor!.resolve(_states)!,
            onEnter: _enabled
                ? (_) => _update(WidgetState.hovered, true)
                : null,
            onExit: (_) => _update(WidgetState.hovered, false),
            onPointerDown: _pointerDown,
            constraints: constraints,
            child: IconTheme(
              data:
                  (context
                              .dependOnInheritedWidgetOfExactType<IconTheme>()
                              ?.data ??
                          const IconThemeData.fallback())
                      .merge(
                        IconThemeData(
                          color: style.iconColor!.resolve(_states),
                          size: style.iconSize!.resolve(_states),
                        ),
                      ),
              child: DImplicitTransition<TextStyle>(
                value: style.textStyle!
                    .resolve(_states)!
                    .copyWith(color: style.foregroundColor!.resolve(_states)),
                duration: style.animationDuration!,
                lerp: _lerpTextStyle,
                builder: (context, textStyle) => DefaultTextStyle(
                  style: textStyle,
                  child: style.backgroundBuilder!(context, _states, content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _keyboardPress?.cancel();
    _dropTap();
    _ownedFocus?.dispose();
    super.dispose();
  }
}

/// An inline button's hover region that also takes its presses, is its touch
/// target and holds its size, so the button needs no GestureDetector,
/// DTouchTarget or ConstrainedBox of its own: one render object instead of
/// four, and no listener or detector elements.
class _PressRegion extends MouseRegion {
  const _PressRegion({
    super.onEnter,
    super.onExit,
    super.cursor,
    required this.onPointerDown,
    required this.constraints,
    super.child,
  });

  final PointerDownEventListener onPointerDown;
  final BoxConstraints constraints;

  @override
  RenderMouseRegion createRenderObject(BuildContext context) => _PressRegionBox(
    onEnter: onEnter,
    onExit: onExit,
    cursor: cursor,
    onPointerDown: onPointerDown,
    constraints: constraints,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _PressRegionBox renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject
      ..onPointerDown = onPointerDown
      ..additionalConstraints = constraints;
  }
}

/// Lays its child out as a [RenderConstrainedBox] would.
class _PressRegionBox extends RenderMouseRegion with DTouchTargetBox {
  _PressRegionBox({
    super.onEnter,
    super.onExit,
    super.cursor,
    required this.onPointerDown,
    required BoxConstraints constraints,
  }) : _additional = constraints;

  PointerDownEventListener onPointerDown;

  BoxConstraints _additional;
  set additionalConstraints(BoxConstraints value) {
    if (_additional == value) return;
    _additional = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _intrinsicWidth(super.computeMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _intrinsicWidth(super.computeMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(super.computeMaxIntrinsicHeight(width));

  double _intrinsicWidth(double child) =>
      _additional.hasBoundedWidth && _additional.hasTightWidth
      ? _additional.minWidth
      : _additional.hasInfiniteWidth
      ? child
      : _additional.constrainWidth(child);

  double _intrinsicHeight(double child) =>
      _additional.hasBoundedHeight && _additional.hasTightHeight
      ? _additional.minHeight
      : _additional.hasInfiniteHeight
      ? child
      : _additional.constrainHeight(child);

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) => child?.getDryBaseline(_additional.enforce(constraints), baseline);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      child?.getDryLayout(_additional.enforce(constraints)) ??
      _additional.enforce(constraints).constrain(Size.zero);

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = _additional.enforce(constraints).constrain(Size.zero);
      return;
    }
    child.layout(_additional.enforce(constraints), parentUsesSize: true);
    size = child.size;
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    super.handleEvent(event, entry);
    if (event is PointerDownEvent) onPointerDown(event);
  }
}

// ButtonStyleButton retains native Actions/Focus and activation semantics.
// Navigation must not expose the button role inherited by FilledButton.
class _DLinkPrimitive extends FilledButton {
  const _DLinkPrimitive({
    required super.onPressed,
    required super.child,
    super.style,
    super.focusNode,
    super.autofocus,
    super.clipBehavior,
    super.statesController,
  });

  @override
  bool get isSemanticButton => false;
}

// The states controller replaces the one a FilledButton would allocate for
// itself, so following its press adds no notifier per button.
class _DPressableButton extends StatefulWidget {
  const _DPressableButton({
    required this.onPressed,
    required this.style,
    required this.focusNode,
    required this.autofocus,
    required this.isLink,
    required this.depth,
    required this.child,
  });

  final VoidCallback? onPressed;
  final ButtonStyle style;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool isLink;
  final DPressDepth depth;
  final Widget child;

  @override
  State<_DPressableButton> createState() => _DPressableButtonState();
}

class _DPressableButtonState extends State<_DPressableButton> {
  final _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DPressTarget(
    states: _states,
    depth: widget.depth,
    child: widget.isLink
        ? _DLinkPrimitive(
            onPressed: widget.onPressed,
            style: widget.style,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            clipBehavior: Clip.none,
            statesController: _states,
            child: widget.child,
          )
        : FilledButton(
            onPressed: widget.onPressed,
            style: widget.style,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            clipBehavior: Clip.none,
            statesController: _states,
            child: widget.child,
          ),
  );
}
