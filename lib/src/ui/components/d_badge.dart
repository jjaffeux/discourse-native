import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/d_icon.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/app_text_scaler.dart';
import '../foundation/control_artwork.dart';
import '../foundation/control_style.dart';
import '../foundation/touch_target.dart';
import 'd_link_interaction.dart';

/// The six base-nova badge treatments. A treatment does not imply interaction.
enum DBadgeVariant { primary, secondary, destructive, outline, ghost, link }

/// Badge presets for labels, compact counts, and regular control rows.
enum DBadgeSize {
  regular,
  compact,

  /// Inline topic counts: 11px bold labels with 1px/6px insets.
  unread,

  /// Accent feed counts: 11.5/16px desktop type, 12.5/18px on touch, and
  /// 1px/7px insets inside a borderless pill at least 20px wide.
  count,

  /// Feed menu counts retain the desktop count typography on touch platforms.
  menuCount,

  /// What is unread in a place, as [DBadge.unreadChip] draws it.
  unreadChip,

  /// A header button's count beside its glyph: at least 17 wide and 17 tall,
  /// 4px insets, 11/700 tabular figures on a 17px line on every platform.
  /// The caller supplies the fill it shares with the button's open state.
  headerCount,

  /// Matches the mockup taxonomy chips: 30px with 12.5px labels and the
  /// button corner radius, so they sit beside buttons as one control row.
  control,

  /// Profile awards: 26px pills with 12px labels and 10.5px artwork.
  featured,
}

/// Optical metrics for artwork beside a paragraph-relative inline label.
enum DBadgeInlineArtwork { icon, image, square }

typedef _InlineBadge = ({
  TextStyle? baseStyle,
  Widget Function(BuildContext context, double dimension)? leadingBuilder,
  DBadgeInlineArtwork leadingArtwork,
  bool hoverable,
  bool hovered,
  bool highlighted,
});

enum _BadgeInteraction { none, action, link }

/// Tailwind's default transition timing, `cubic-bezier(.4, 0, .2, 1)`.
const _transitionCurve = Cubic(.4, 0, .2, 1);

/// A compact status, count, or label with optional decorative inline artwork.
///
/// [DBadge] is static; [DBadge.action] and [DBadge.link] own a single activation
/// target and tab stop. Their nullable callback disables interaction. The caller
/// owns navigation, loading and domain state. Compose a DSpinner in [leading]
/// or [trailing] for a changing status.
/// Children must not contain independent controls. Inline artwork is decorative
/// and fitted to 12px; label text inherits 12/18px medium metrics, can wrap,
/// and stays selectable inside an enclosing selection area like the reference
/// span. The regular visual height is 22px; [DBadgeSize.compact] uses 16px
/// height, 12/14px type and narrower insets. [DBadgeSize.control] opts into
/// regular control height, typography and artwork metrics for the platform.
/// All sizes grow with text. Actions and links use their visible bounds.
/// [DBadge.inline] follows its paragraph's text metrics and can project hover
/// and selection from an enclosing editor. Other static badges track hover only
/// for ghost and link treatments. Colors resolve every build, including custom
/// palettes.
class DBadge extends StatefulWidget {
  const DBadge({
    super.key,
    required this.child,
    this.variant = DBadgeVariant.primary,
    this.size = DBadgeSize.regular,
    this.leading,
    this.trailing,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.semanticLabel,
  }) : _interaction = _BadgeInteraction.none,
       _overlay = false,
       _inline = null,
       ringColor = null,
       onPressed = null;

  /// A non-interactive count pill for overlaying small icons. Uses 10/12px
  /// tabular type, a 14px minimum diameter, 3px horizontal insets and an outer
  /// 1.5px surface-colored ring. It grows with the text scale and label width.
  /// Finite parent widths fit the pill down to keep its full count visible.
  /// The caller owns positioning, visibility, count formatting and semantics.
  const DBadge.overlay({
    super.key,
    required this.child,
    this.backgroundColor,
    this.foregroundColor,
    this.ringColor,
    this.semanticLabel,
  }) : _interaction = _BadgeInteraction.none,
       _overlay = true,
       _inline = null,
       variant = DBadgeVariant.primary,
       size = DBadgeSize.compact,
       leading = null,
       trailing = null,
       borderColor = null,

       onPressed = null;

  /// An unread count capped at 99+, with larger type and insets on phones.
  /// The caller controls visibility and the semantic label.
  DBadge.unreadChip({super.key, required int count, this.semanticLabel})
    : child = Text(
        count > 99 ? '99+' : '$count',
        textDirection: TextDirection.ltr,
      ),
      _interaction = _BadgeInteraction.none,
      _overlay = false,
      _inline = null,
      variant = DBadgeVariant.primary,
      size = DBadgeSize.unreadChip,
      leading = null,
      trailing = null,
      backgroundColor = null,
      foregroundColor = null,
      borderColor = null,
      ringColor = null,
      onPressed = null;

  const DBadge.action({
    super.key,
    required this.child,
    required this.onPressed,
    this.variant = DBadgeVariant.primary,
    this.size = DBadgeSize.regular,
    this.leading,
    this.trailing,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.semanticLabel,
  }) : _interaction = _BadgeInteraction.action,
       _overlay = false,
       _inline = null,
       ringColor = null;

  /// A native link. [onPressed] opens the caller-owned route or URL.
  const DBadge.link({
    super.key,
    required this.child,
    required this.onPressed,

    this.variant = DBadgeVariant.primary,
    this.size = DBadgeSize.regular,
    this.leading,
    this.trailing,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.semanticLabel,
  }) : _interaction = _BadgeInteraction.link,
       _overlay = false,
       _inline = null,
       ringColor = null;

  /// A paragraph-relative label that stays on one line and reports its text
  /// baseline. The kit owns optical artwork sizing and insets. Builders receive
  /// the artwork dimension, so callers supply artwork without control geometry.
  /// [hovered] and [highlighted] project state from an enclosing editor. Without
  /// [onPressed], the badge remains static and creates no competing tap target.
  const DBadge.inline({
    super.key,
    required this.child,
    TextStyle? baseStyle,
    Widget Function(BuildContext context, double dimension)? leadingBuilder,
    DBadgeInlineArtwork leadingArtwork = DBadgeInlineArtwork.icon,
    this.backgroundColor,
    this.foregroundColor,
    this.semanticLabel,
    this.onPressed,
    bool hoverable = false,
    bool hovered = false,
    bool highlighted = false,
  }) : _interaction = onPressed == null
           ? _BadgeInteraction.none
           : _BadgeInteraction.action,
       _overlay = false,
       _inline = (
         baseStyle: baseStyle,
         leadingBuilder: leadingBuilder,
         leadingArtwork: leadingArtwork,
         hoverable: hoverable,
         hovered: hovered,
         highlighted: highlighted,
       ),
       variant = DBadgeVariant.secondary,
       size = DBadgeSize.regular,
       leading = null,
       trailing = null,
       borderColor = null,
       ringColor = null;

  final Widget child;
  final DBadgeVariant variant;
  final DBadgeSize size;
  final Widget? leading;
  final Widget? trailing;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;

  /// Surrounding surface for [DBadge.overlay]; defaults to the theme background.
  final Color? ringColor;
  final String? semanticLabel;

  final VoidCallback? onPressed;

  final _BadgeInteraction _interaction;
  final bool _overlay;
  final _InlineBadge? _inline;

  @override
  State<DBadge> createState() => _DBadgeState();
}

class _DBadgeState extends State<DBadge> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'DBadge');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  bool get _interactive => widget._interaction != _BadgeInteraction.none;
  bool get _enabled => !_interactive || widget.onPressed != null;
  bool get _tracksHover =>
      _interactive ||
      (widget._inline?.hoverable ?? false) ||
      widget.variant == DBadgeVariant.ghost ||
      widget.variant == DBadgeVariant.link;

  @override
  void didUpdateWidget(DBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) _pressed = false;
    if (!_interactive) _focused = false;
    // A removed MouseRegion reports no exit, so a hover it observed must not
    // resurface when a later rebuild returns to a hover-painting treatment.
    if (!_tracksHover) _hovered = false;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final linkActivation = DLinkInteractionBinding.capture(
      context,
      widget.onPressed,
    );
    void activate() {
      if (_enabled) linkActivation.onPressed?.call();
    }

    final inline = widget._inline;
    Widget complete(Widget child) {
      final control = linkActivation.wrap(child);
      if (widget.size == DBadgeSize.count ||
          widget.size == DBadgeSize.menuCount ||
          widget.size == DBadgeSize.unreadChip) {
        return DReferenceTextScale(child: control);
      }
      return inline == null
          ? control
          : Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              heightFactor: 1,
              child: control,
            );
    }

    final compact = widget.size == DBadgeSize.compact;
    final featured = widget.size == DBadgeSize.featured;
    final unread = widget.size == DBadgeSize.unread;
    final count =
        widget.size == DBadgeSize.count || widget.size == DBadgeSize.menuCount;
    final touchCount =
        widget.size == DBadgeSize.count && DControlStyle.isTouch(context);
    final chip = widget.size == DBadgeSize.unreadChip;
    final touchChip = chip && DControlStyle.isTouch(context);
    final headerCount = widget.size == DBadgeSize.headerCount;
    final overlay = widget._overlay;
    final control = widget.size == DBadgeSize.control;
    final numeric = overlay || count || chip || headerCount;

    (double, double) typography() {
      if (inline != null) {
        final size = inline.baseStyle?.fontSize ?? DiscourseTypography.base;
        return (size * .93, 1);
      }
      if (control) {
        const size = DControlSize.filter;
        final font = DControlStyle.fontSize(size, context: context);
        return (font, DControlStyle.lineHeight(size, context: context) / font);
      }
      if (overlay) return (10, 1.2);
      if (touchCount) return (12.5, 18 / 12.5);
      if (count) return (11.5, 16 / 11.5);
      if (touchChip) return (12.5, 20 / 12.5);
      const micro = DiscourseTypography.micro;
      const xs = DiscourseTypography.xs;
      if (chip) return (micro, 16 / micro);
      if (headerCount) return (micro, 17 / micro);
      if (compact) return (xs, 14 / xs);
      return (unread ? micro : xs, DiscourseTypography.lineHeightCaption);
    }

    final (fontSize, lineHeight) = typography();
    final artworkSize = inline != null
        ? fontSize *
              switch (inline.leadingArtwork) {
                DBadgeInlineArtwork.icon => .93 / DIcon.glyphScale,
                DBadgeInlineArtwork.image => .93,
                DBadgeInlineArtwork.square => .72,
              }
        : featured
        ? 10.5
        : control
        ? DControlStyle.iconDimension(DControlSize.filter, context: context)
        : 12.0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active =
        _enabled &&
        (_hovered ||
            _pressed ||
            (inline?.hovered ?? false) ||
            (inline != null && _focused));
    final actionHover = active && _interactive;
    final (baseBackground, baseForeground) = switch (widget.variant) {
      DBadgeVariant.primary => (
        tokens.primary.withValues(alpha: actionHover ? .8 : 1),
        tokens.primaryForeground,
      ),
      DBadgeVariant.secondary => (
        control
            ? (actionHover
                  ? tokens.buttonTheme.outline.hover
                  : tokens.buttonTheme.outline.background)
            : tokens.muted.withValues(alpha: actionHover ? .8 : 1),
        control ? tokens.buttonTheme.outline.foreground : tokens.foreground,
      ),
      DBadgeVariant.destructive => (
        tokens.destructive.withValues(alpha: dark || actionHover ? .2 : .1),
        tokens.destructive,
      ),
      DBadgeVariant.outline => (
        actionHover
            ? (control ? tokens.buttonTheme.outline.background : tokens.muted)
            : Colors.transparent,
        control
            ? Color.lerp(tokens.background, tokens.foreground, .40)!
            : actionHover
            ? tokens.mutedForeground
            : tokens.foreground,
      ),
      DBadgeVariant.ghost => (
        active
            ? tokens.muted.withValues(alpha: dark ? .5 : 1)
            : Colors.transparent,
        active ? tokens.mutedForeground : tokens.foreground,
      ),
      DBadgeVariant.link => (Colors.transparent, tokens.primary),
    };
    final foreground =
        widget.foregroundColor ??
        (count
            ? tokens.primary
            : chip
            ? Color.lerp(tokens.foreground, tokens.success, .5)!
            : inline == null
            ? baseForeground
            : inline.baseStyle?.color ??
                  DefaultTextStyle.of(context).style.color ??
                  tokens.foreground);
    final fill =
        widget.backgroundColor ??
        (count
            ? tokens.primary.withValues(alpha: .12)
            : chip
            ? Color.lerp(tokens.background, tokens.success, .25)!
            : inline == null
            ? baseBackground
            : tokens.muted);
    final background = inline != null && active
        ? Color.alphaBlend(tokens.foreground.withValues(alpha: .08), fill)
        : fill;
    final focus = _focused && _enabled;
    final destructiveRing = widget.variant == DBadgeVariant.destructive;
    final ringColor = destructiveRing ? tokens.destructive : tokens.focusRing;
    final radius = BorderRadius.circular(
      unread
          ? 10
          : control
          ? tokens.controlRadius
          : DRadius.pill,
    );
    Color borderColor() {
      if (focus) return tokens.focusRing;
      if (widget.borderColor case final color?) return color;
      final outline = widget.variant == DBadgeVariant.outline;
      if (control && (outline || widget.variant == DBadgeVariant.secondary)) {
        return tokens.buttonTheme.outline.border;
      }
      return outline ? tokens.border : Colors.transparent;
    }

    BoxConstraints constraints() {
      if (inline != null) return const BoxConstraints();
      if (overlay) return const BoxConstraints(minWidth: 14, minHeight: 14);
      if (count || touchChip) return const BoxConstraints(minWidth: 20);
      if (chip || headerCount) return const BoxConstraints(minWidth: 17);
      if (unread) return const BoxConstraints(minWidth: 18);
      if (featured) {
        final growth = MediaQuery.textScalerOf(context).scale(12) - 12;
        return BoxConstraints(minHeight: 26 + growth * 1.5);
      }
      if (control) {
        return BoxConstraints(
          minHeight: DControlStyle.scaledHeight(
            DControlSize.filter,
            MediaQuery.textScalerOf(context),
            context: context,
          ),
        );
      }
      return BoxConstraints(minHeight: compact ? 16 : 20);
    }

    EdgeInsetsGeometry padding() {
      if (inline != null) {
        return EdgeInsets.symmetric(
          horizontal: fontSize * .34,
          vertical: fontSize * .2,
        );
      }
      if (overlay) {
        return const EdgeInsets.symmetric(horizontal: 3, vertical: 1);
      }
      if (count) {
        return const EdgeInsets.symmetric(horizontal: 7, vertical: 1);
      }
      if (chip) return EdgeInsets.symmetric(horizontal: touchChip ? 7 : 4);
      if (headerCount || compact) {
        return const EdgeInsets.symmetric(horizontal: 4);
      }
      if (unread) {
        return const EdgeInsets.symmetric(horizontal: 6, vertical: 1);
      }
      if (featured) {
        return const EdgeInsets.symmetric(horizontal: 10, vertical: 1);
      }
      if (control) {
        return const EdgeInsets.symmetric(horizontal: 11, vertical: 1);
      }
      return EdgeInsetsDirectional.fromSTEB(
        widget.leading == null ? 8 : 6,
        1,
        widget.trailing == null ? 8 : 6,
        1,
      );
    }

    Widget visual = _BadgeHoverTransition(
      hovered: _hovered || (inline?.hovered ?? false),
      builder: (hoverChanged) => AnimatedContainer(
        duration: hoverChanged
            ? Duration.zero
            : DMotion.duration(context, const Duration(milliseconds: 150)),
        curve: _transitionCurve,
        clipBehavior: Clip.antiAlias,
        constraints: constraints(),
        decoration: BoxDecoration(
          color: background,
          border: numeric || unread || inline != null
              ? null
              : Border.all(color: borderColor()),
          borderRadius: radius,
        ),
        foregroundDecoration: inline != null
            ? inline.highlighted || focus
                  ? BoxDecoration(
                      border: Border.all(color: tokens.primary, width: 1.5),
                      borderRadius: radius,
                    )
                  : null
            : _BadgeRing(
                radius: radius,
                width: overlay ? 1.5 : (focus ? 3 : 0),
                color: overlay
                    ? widget.ringColor ?? tokens.background
                    : ringColor.withValues(
                        alpha: destructiveRing ? (dark ? .4 : .2) : .5,
                      ),
              ),
        padding: padding(),
        child: IconTheme.merge(
          data: IconThemeData(
            size: artworkSize,
            color: inline == null ? foreground : null,
          ),
          child: DefaultTextStyle(
            maxLines: inline == null ? null : 1,
            softWrap: inline == null,
            overflow: inline == null
                ? TextOverflow.clip
                : TextOverflow.ellipsis,
            style:
                (inline == null
                        ? Theme.of(context).textTheme.bodySmall ??
                              const TextStyle()
                        : DefaultTextStyle.of(
                            context,
                          ).style.merge(inline.baseStyle))
                    .copyWith(
                      fontSize: fontSize,
                      height: lineHeight,
                      fontWeight: inline != null
                          ? FontWeight.w400
                          : overlay || count || touchChip
                          ? FontWeight.w600
                          : unread || chip || headerCount
                          ? FontWeight.w700
                          : (control ? FontWeight.w400 : FontWeight.w500),
                      fontFeatures: numeric
                          ? const [FontFeature.tabularFigures()]
                          : null,
                      letterSpacing: inline == null
                          ? 0
                          : inline.baseStyle?.letterSpacing,
                      color: foreground,
                      decoration:
                          inline == null &&
                              widget.variant == DBadgeVariant.link &&
                              active
                          ? TextDecoration.underline
                          : TextDecoration.none,
                      decorationColor: foreground,
                    ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: numeric
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                if (inline?.leadingBuilder case final builder?) ...[
                  _inlineArtwork(
                    builder(context, artworkSize),
                    artworkSize,
                    inset: inline!.leadingArtwork == DBadgeInlineArtwork.square
                        ? fontSize * .1
                        : 0,
                  ),
                  SizedBox(width: fontSize * .287),
                ],
                if (widget.leading case final leading?) ...[
                  _artwork(leading, artworkSize),
                  const SizedBox(width: DSpacing.xs),
                ],
                Flexible(child: widget.child),
                if (widget.trailing case final trailing?) ...[
                  const SizedBox(width: DSpacing.xs),
                  _artwork(trailing, artworkSize),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (overlay) {
      visual = FittedBox(fit: BoxFit.scaleDown, child: visual);
    }
    visual = DControlArtwork(
      child: Opacity(opacity: _enabled ? 1 : .5, child: visual),
    );
    final semantics = Semantics(
      container: _interactive,
      button: widget._interaction == _BadgeInteraction.action,
      link: widget._interaction == _BadgeInteraction.link,
      enabled: _interactive ? _enabled : null,
      focusable: _interactive ? _enabled : null,
      focused: _interactive ? _focusNode.hasFocus : null,
      onFocus:
          _interactive &&
              _enabled &&
              defaultTargetPlatform != TargetPlatform.iOS
          ? _focusNode.requestFocus
          : null,
      label: widget.semanticLabel,
      liveRegion: false,
      excludeSemantics: widget.semanticLabel != null,
      onTap: _interactive && _enabled ? activate : null,
      child: overlay ? IgnorePointer(child: visual) : visual,
    );
    if (!_interactive) {
      if (!_tracksHover) return complete(semantics);
      return complete(
        MouseRegion(
          cursor: inline != null ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: semantics,
        ),
      );
    }
    return complete(
      MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: FocusableActionDetector(
          focusNode: _focusNode,
          enabled: _enabled,
          includeFocusSemantics: false,
          mouseCursor: _enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onFocusChange: (value) => setState(() {
            if (inline != null) _focused = value;
          }),
          onShowFocusHighlight: inline != null
              ? null
              : (value) => setState(() => _focused = value),
          shortcuts: <ShortcutActivator, Intent>{
            const SingleActivator(LogicalKeyboardKey.enter):
                const ActivateIntent(),
            const SingleActivator(
              LogicalKeyboardKey.space,
            ): widget._interaction == _BadgeInteraction.action
                ? const ActivateIntent()
                : const DoNothingIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                activate();
                return null;
              },
            ),
          },
          child: DTouchTarget(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _enabled
                  ? () {
                      _focusNode.requestFocus();
                      activate();
                    }
                  : null,
              onTapDown: _enabled
                  ? (_) => setState(() => _pressed = true)
                  : null,
              onTapUp: _enabled
                  ? (_) => setState(() => _pressed = false)
                  : null,
              onTapCancel: () => setState(() => _pressed = false),
              child: semantics,
            ),
          ),
        ),
      ),
    );
  }

  Widget _inlineArtwork(
    Widget child,
    double dimension, {
    required double inset,
  }) => Padding(
    padding: EdgeInsetsDirectional.only(start: inset),
    child: ExcludeSemantics(
      child: IgnorePointer(
        child: ExcludeFocus(
          child: SizedBox.square(dimension: dimension, child: child),
        ),
      ),
    ),
  );

  Widget _artwork(Widget child, double dimension) => ExcludeSemantics(
    child: IgnorePointer(
      child: ExcludeFocus(
        child: SizedBox.square(
          dimension: dimension,
          child: FittedBox(child: child),
        ),
      ),
    ),
  );
}

// Hover entry and exit paint immediately, while theme and focus changes keep
// the badge's usual transition. In particular, leaving a tag cannot trail fill
// across the containing topic row.
class _BadgeHoverTransition extends StatefulWidget {
  const _BadgeHoverTransition({required this.hovered, required this.builder});

  final bool hovered;
  final Widget Function(bool hoverChanged) builder;

  @override
  State<_BadgeHoverTransition> createState() => _BadgeHoverTransitionState();
}

class _BadgeHoverTransitionState extends State<_BadgeHoverTransition> {
  bool _hoverChanged = false;

  @override
  void didUpdateWidget(_BadgeHoverTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _hoverChanged = widget.hovered != oldWidget.hovered;
  }

  @override
  Widget build(BuildContext context) => widget.builder(_hoverChanged);
}

/// CSS outer shadows exclude the border box, even with translucent backgrounds.
/// A foreground decoration keeps the child clip independent of the exterior ring.
class _BadgeRing extends Decoration {
  const _BadgeRing({
    required this.radius,
    required this.width,
    required this.color,
  });

  final BorderRadius radius;
  final double width;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is _BadgeRing &&
      other.radius == radius &&
      other.width == width &&
      other.color == color;

  @override
  int get hashCode => Object.hash(radius, width, color);

  @override
  Decoration? lerpFrom(Decoration? a, double t) {
    if (a is _BadgeRing) {
      return _BadgeRing(
        radius: BorderRadius.lerp(a.radius, radius, t)!,
        width: a.width + (width - a.width) * t,
        color: Color.lerp(a.color, color, t)!,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  Decoration? lerpTo(Decoration? b, double t) =>
      b is _BadgeRing ? b.lerpFrom(this, t) : super.lerpTo(b, t);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _BadgeRingPainter(this);
}

class _BadgeRingPainter extends BoxPainter {
  _BadgeRingPainter(this.ring);
  final _BadgeRing ring;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    if (ring.width <= 0) return;
    final inner = ring.radius
        .toRRect(offset & configuration.size!)
        .scaleRadii();
    Radius expand(Radius radius) => radius == Radius.zero
        ? Radius.zero
        : radius + Radius.circular(ring.width);
    final outer = RRect.fromRectAndCorners(
      inner.outerRect.inflate(ring.width),
      topLeft: expand(inner.tlRadius),
      topRight: expand(inner.trRadius),
      bottomLeft: expand(inner.blRadius),
      bottomRight: expand(inner.brRadius),
    );
    canvas.drawDRRect(outer, inner, Paint()..color = ring.color);
  }
}
