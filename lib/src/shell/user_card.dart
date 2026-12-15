import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../foundation/clock_time.dart';
import '../foundation/count_label.dart';
import '../foundation/icons/d_icons.dart';
import '../foundation/timezone_environment.dart';
import '../models/badge.dart';
import '../models/user_card.dart';
import '../plugin_api/plugin_scope.dart';
import '../theme/app_theme.dart';
import 'account_activity_paging_skeleton.dart';
import 'anchored_layout.dart';
import 'avatar_image.dart';
import 'cooked_html.dart';
import 'external_link.dart';
import 'image_decode.dart';
import 'platform.dart';
import 'relative_time.dart';
import 'server_image.dart';
import 'shell_controller.dart';
import 'shell_scope.dart';
import 'skeleton_fill.dart';
import 'user_activity.dart';
import 'user_card_details.dart';
import 'user_card_header.dart';
import 'user_card_target.dart';
import 'user_menu_message.dart';

/// The height [DSheetContent] draws its `headerImage` at.
const double _sheetBannerHeight = 132;

/// How much of the phone card shows at rest. It is the same for every person
/// and while loading, so the sheet never resizes: a longer card runs on below
/// the screen, and activity fills in under a shorter one.
double _restingCardHeight(BuildContext context) => math.min(
  MediaQuery.textScalerOf(context).scale(16) * 26,
  MediaQuery.sizeOf(context).height * .6,
);

Future<void> showUserCard({
  required BuildContext context,
  required String username,
  String? siteUrl,
  double sideOffset = 8,
  bool belowParent = false,
}) {
  final controller = ShellScope.read(context);
  final targetSite = siteUrl ?? controller.currentInstance?.url;
  if (targetSite == null) return Future<void>.value();
  if (context.isTouch) {
    final restAt = GlobalKey(debugLabel: 'user-card-rest');
    return showDSheet<void>(
      context: context,
      side: DSheetSide.bottom,
      inset: true,
      variant: DSheetVariant.adaptiveMenu,
      restAt: restAt,
      expandUnderStatusBar: true,
      builder: (context, sheet) => _MobileUserCardSheet(
        username: username,
        siteUrl: targetSite,
        restAt: restAt,
        close: sheet.close,
      ),
    );
  }
  final anchor = anchorRect(
    anchor: context.findRenderObject() as RenderBox?,
    overlay:
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?,
  );

  final show = belowParent ? showDPopoverBelowParent : showDPopover;
  return show(
    context: context,
    anchorRect: anchor,
    builder: (context) => DPopoverContent(
      key: const ValueKey<String>('user-card-surface'),
      semanticLabel: context.l10n.profileFor(username),
      width: 340,
      constraints: const BoxConstraints(maxHeight: 640),
      align: DPopoverAlign.start,
      sideOffset: sideOffset,
      collisionPadding: 12,
      padding: EdgeInsets.zero,
      child: DPopoverClose(
        builder: (context, close) =>
            ShellSelector<({ShellController controller, Object session})>(
              select: (controller) => (
                controller: controller,
                session: controller.lifecycle.capture(targetSite).session,
              ),
              builder: (context, owner, _) => _ControllerUserCardPopup(
                key: ValueKey(owner),
                controller: owner.controller,
                username: username,
                siteUrl: targetSite,
                close: close,
              ),
            ),
      ),
    ),
  );
}

class _MobileUserCardSheet extends StatefulWidget {
  const _MobileUserCardSheet({
    required this.username,
    required this.siteUrl,
    required this.restAt,
    required this.close,
  });

  final String username;
  final String siteUrl;
  final GlobalKey restAt;
  final VoidCallback close;

  @override
  State<_MobileUserCardSheet> createState() => _MobileUserCardSheetState();
}

class _MobileUserCardSheetState extends State<_MobileUserCardSheet> {
  final _activityStart = GlobalKey();
  final _activityKind = ValueNotifier(UserActivityKind.all);

  @override
  void dispose() {
    _activityKind.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => ShellSelector<({ShellController controller, Object session})>(
    select: (controller) => (
      controller: controller,
      session: controller.lifecycle.capture(widget.siteUrl).session,
    ),
    builder: (context, owner, _) => ListenableBuilder(
      listenable: owner.controller.store.ref<UserCard>(
        widget.siteUrl,
        widget.username.toLowerCase(),
      ),
      builder: (context, _) {
        final controller = owner.controller;
        final card = controller.userCard(
          widget.username,
          siteUrl: widget.siteUrl,
        );
        final lease = controller.lifecycle.capture(widget.siteUrl);
        final activityEnabled =
            controller.instanceFor(widget.siteUrl)?.isConnected == true;
        final popup = _ControllerUserCardPopup(
          key: ValueKey(owner),
          restAt: activityEnabled ? null : widget.restAt,
          controller: owner.controller,
          username: widget.username,
          siteUrl: widget.siteUrl,
          close: widget.close,
        );
        return DSheetContent(
          key: const ValueKey<String>('user-card-surface'),
          card: true,
          side: DSheetSide.bottom,
          inset: true,
          variant: DSheetVariant.adaptiveMenu,
          restAt: widget.restAt,
          contentLoading: card == null,
          contentTop: activityEnabled
              ? UserCardHeader.mobileContentTop(status: card?.status != null)
              : null,
          scrollWholeSheet: true,
          showCloseButton: false,
          semanticLabel: context.l10n.profileFor(widget.username),

          headerImage: card?.cardBackgroundUrl == null
              ? null
              : imageForCover(
                  context,
                  serverImageProvider(card!.cardBackgroundUrl!),
                  // The sheet is never wider than the screen.
                  logicalSize: Size(
                    MediaQuery.sizeOf(context).width,
                    _sheetBannerHeight,
                  ),
                ),
          expandedChrome: card == null || !activityEnabled
              ? null
              : DSheetExpandedChrome(
                  start: _activityStart,
                  header: (context, collapse) => _CompactUserCardHeader(
                    card: card,
                    siteUrl: widget.siteUrl,
                    close: widget.close,
                    collapse: collapse,
                  ),
                  footer: (context, _) =>
                      ValueListenableBuilder<UserActivityKind>(
                        valueListenable: _activityKind,
                        builder: (context, kind, _) => _UserCardActivityFooter(
                          kind: kind,
                          onChanged: (kind) => _activityKind.value = kind,
                        ),
                      ),
                ),
          slivers: [
            // Activity sits below the resting placeholder as it will below
            // the card, so the sheet tucks the same band under the foot.
            if (card == null && activityEnabled)
              SliverToBoxAdapter(
                child: AccountActivityPagingSkeleton(
                  semanticsLabel: context.l10n.loadingActivity,
                ),
              ),
            if (card != null && activityEnabled)
              SliverToBoxAdapter(child: SizedBox(key: _activityStart)),
            if (card != null && activityEnabled)
              UserActivityView(
                siteUrl: widget.siteUrl,
                username: card.username,
                embedded: true,
                embeddedKind: _activityKind,
                onOpen: (item) {
                  if (!lease.isCurrent) return;
                  widget.close();
                  if (controller.currentInstance?.url != widget.siteUrl) {
                    controller.selectInstance(
                      controller.instances.indexWhere(
                        (instance) => instance.url == widget.siteUrl,
                      ),
                    );
                  }
                  controller.openUserActivityItem(item);
                },
              ),
            // Little or no activity still leaves a full-height sheet, so the
            // resting height holds whatever the placeholders become.
            if (activityEnabled)
              SliverLayoutBuilder(
                builder: (context, region) => SliverToBoxAdapter(
                  child: SizedBox(
                    height: math.max(
                      0,
                      region.viewportMainAxisExtent -
                          region.precedingScrollExtent,
                    ),
                  ),
                ),
              ),
          ],
          children: [
            if (activityEnabled)
              Stack(
                fit: StackFit.passthrough,
                clipBehavior: Clip.none,
                children: [
                  popup,
                  Positioned(
                    key: const ValueKey('user-card-rest'),
                    top: 0,
                    left: 0,
                    right: 0,
                    height: _restingCardHeight(context),
                    child: SizedBox(key: widget.restAt),
                  ),
                ],
              )
            else if (MediaQuery.disableAnimationsOf(context))
              popup
            else
              // Pinned at the bottom, the action row holds its line while
              // the sheet's top edge eases to the loaded card's height.
              // A zero duration would mutate it inside its own layout.
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: popup,
              ),
          ],
        );
      },
    ),
  );
}

class _ControllerUserCardPopup extends StatefulWidget {
  const _ControllerUserCardPopup({
    super.key,
    required this.controller,
    required this.username,
    required this.siteUrl,
    required this.close,
    this.restAt,
  });

  /// Rests the sheet at the card's own end, for a card with nothing below it.
  final GlobalKey? restAt;
  final ShellController controller;
  final String username;
  final String siteUrl;
  final VoidCallback close;

  @override
  State<_ControllerUserCardPopup> createState() =>
      _ControllerUserCardPopupState();
}

class _ControllerUserCardPopupState extends State<_ControllerUserCardPopup> {
  // The requests announce every card on every forum; this one cares only
  // about what they change for it. The parent remounts it for each account
  // session, which starts from new store refs.
  late final _changes = Listenable.merge([
    widget.controller.userCardRequests,
    widget.controller.store.ref<UserCard>(
      widget.siteUrl,
      widget.username.toLowerCase(),
    ),
  ]);
  late ({UserCard? card, String? error}) _view = _read();

  ({UserCard? card, String? error}) _read() => (
    card: widget.controller.userCard(widget.username, siteUrl: widget.siteUrl),
    error: widget.controller.userCardError(
      widget.username,
      siteUrl: widget.siteUrl,
    ),
  );

  void _changed() {
    final next = _read();
    if (next != _view) setState(() => _view = next);
  }

  @override
  void initState() {
    super.initState();
    _changes.addListener(_changed);
    unawaited(_load());
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    final controller = widget.controller;
    try {
      await controller.load();
    } catch (_) {
      return;
    }
    if (!mounted || !identical(widget.controller, controller)) return;
    if (!controller.loaded) return;
    if (!controller.contains(widget.siteUrl)) {
      widget.close();
      return;
    }
    await controller.loadUserCard(widget.username, siteUrl: widget.siteUrl);
  }

  @override
  Widget build(BuildContext context) {
    final (:card, :error) = _view;
    final controller = widget.controller;
    final siteUrl = widget.siteUrl;
    if (card != null) {
      if (context.isTouch) {
        return KeyedSubtree(
          key: widget.restAt,
          child: _MobileCardContent(
            card: card,
            siteUrl: siteUrl,
            close: widget.close,
          ),
        );
      }
      return _CardContent(card: card, siteUrl: siteUrl, close: widget.close);
    }

    if (error != null) {
      return UserMenuMessage(
        text: error,
        // Over an activity placeholder, the message fills the resting sheet.
        height: widget.restAt == null && context.isTouch
            ? _restingCardHeight(context)
            : 132,
        onRetry: () => controller.loadUserCard(
          widget.username,
          force: true,
          siteUrl: siteUrl,
        ),
      );
    }
    if (context.isTouch) {
      return _MobileUserCardSkeleton(restAt: widget.restAt);
    }
    return const Padding(
      padding: EdgeInsets.all(12),
      child: UserCardSkeleton(),
    );
  }
}

/// The phone card's resting layout with every optional row present, so the
/// sheet opens at about the card's height and rests on the same action line.
class _MobileUserCardSkeleton extends StatelessWidget {
  const _MobileUserCardSkeleton({required this.restAt});

  final GlobalKey? restAt;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    Widget line(double fontSize, double height, {double? width}) {
      final box = scaler.scale(fontSize) * height;
      return SizedBox(
        height: box,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: DSkeleton(width: width, height: box * .6),
        ),
      );
    }

    final action = DControlStyle.height(DControlSize.toolbar, context: context);
    Widget pill({double? width}) => DSkeleton(
      width: width,
      height: action,
      borderRadius: BorderRadius.circular(action / 2),
    );
    return DSkeletonRegion(
      semanticsLabel: context.l10n.loadingProfile,
      color: skeletonFill(context, on: SkeletonSurface.floating),
      child: Column(
        key: restAt,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 56, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DSkeleton.circle(diameter: UserCardHeader.avatarSize),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line(DiscourseTypography.xl, 1.25, width: 160),
                      const SizedBox(height: 2),
                      line(DiscourseTypography.control, 1.5, width: 104),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line(DiscourseTypography.compact, 1.5),
                FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: .7,
                  child: line(DiscourseTypography.compact, 1.5),
                ),
                const SizedBox(height: 14),
                line(DiscourseTypography.preview, 1.5, width: 180),
                const SizedBox(height: 14),
                const DSeparator(),
                const SizedBox(height: 14),
                line(DiscourseTypography.preview, 1.5, width: 220),
              ],
            ),
          ),
          DSheetFooterSurface(
            child: DSheetFooter(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Row(
                  children: [
                    Expanded(child: pill()),
                    const SizedBox(width: 8),
                    Expanded(child: pill()),
                    const SizedBox(width: 8),
                    pill(width: action),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CardContent extends StatelessWidget {
  const _CardContent({
    required this.card,
    required this.siteUrl,
    required this.close,
  });

  final UserCard card;
  final String siteUrl;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pluginActions = PluginScope.of(
      context,
    ).registry.userCardActions(context, siteUrl, card, close);
    final pluginMetadata = PluginScope.of(
      context,
    ).registry.userCardMetadata(context, siteUrl, card, close);
    final shell = ShellScope.read(context);
    final currentUser = shell.currentUserFor(siteUrl);
    final ownCard =
        currentUser != null &&
        (card.id != null && currentUser.id != null
            ? card.id == currentUser.id
            : card.username.toLowerCase() ==
                  currentUser.username.toLowerCase());
    final lease = shell.lifecycle.capture(siteUrl);
    final profileAction = SizedBox(
      width: double.infinity,
      child: DButton(
        label: Text(context.l10n.viewProfile),
        onPressed: () {
          if (!lease.isCurrent) return;
          close();
          shell.openUserProfile(
            siteUrl,
            username: card.username,
            displayName: shell
                .siteConfigFor(siteUrl)
                .namePolicy
                .person(username: card.username, name: card.name),
          );
        },
      ),
    );
    final actions = [
      if (ownCard)
        DButton(
          label: Text(context.l10n.preferences),
          icon: const DIcon(DIcons.gear),
          onPressed: () {
            if (!lease.isCurrent) return;
            close();
            shell.openPreferences(siteUrl);
          },
        ),
      ...pluginActions,
      profileAction,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        UserCardHeader(card: card, siteUrl: siteUrl),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              _CardActions(actions: actions),
              if (card.bioExcerpt case final bio?) ...[
                const SizedBox(height: 12),
                CookedHtml(
                  html: bio,
                  textStyle: theme.textTheme.bodyLarge?.copyWith(
                    height: DiscourseTypography.lineHeightCooked,
                  ),
                  siteUrl: siteUrl,
                ),
              ],
              if (card.website != null || card.location != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    if (card.website case final website?)
                      UserCardDetail(
                        icon: const DIcon(DIcons.globe, size: 16),
                        label:
                            card.websiteName ?? userCardWebsiteLabel(website),
                        onTap: () => unawaited(openExternalLink(website)),
                      ),
                    if (card.location case final location?)
                      UserCardDetail(
                        icon: const DIcon(DIcons.locationDot, size: 16),
                        label: location,
                      ),
                  ],
                ),
              ],
              if (card.createdAt != null ||
                  card.lastPostedAt != null ||
                  card.timeRead > 0) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (card.lastPostedAt case final last?)
                      UserCardMetadata(
                        label: context.l10n.lastPost,
                        value: userCardMonth(last),
                      ),
                    if (card.createdAt case final joined?)
                      UserCardMetadata(
                        label: context.l10n.joined,
                        value: userCardMonth(joined),
                      ),
                    if (card.timeRead > 0)
                      UserCardMetadata(
                        label: context.l10n.timeRead,
                        value: durationLabel(card.timeRead).short,
                      ),
                  ],
                ),
              ],
              if (pluginMetadata.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 12, runSpacing: 4, children: pluginMetadata),
              ],
              if (card.badgeCount > 0) ...[
                const SizedBox(height: 10),
                _BadgeCount(count: card.badgeCount),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: DButton(
                  variant: DButtonVariant.secondary,
                  size: DButtonSize.toolbar,
                  shape: DButtonShape.pill,
                  borderColor: Colors.transparent,
                  label: Text(context.l10n.viewActivity),
                  icon: const DIcon(DIcons.barsStaggered),
                  onPressed: () {
                    if (!lease.isCurrent) return;
                    close();
                    shell.openUserActivity(
                      siteUrl,
                      username: card.username,
                      displayName: shell
                          .siteConfigFor(siteUrl)
                          .namePolicy
                          .person(username: card.username, name: card.name),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

List<Widget> _mobileCardActions(
  BuildContext context,
  UserCard card,
  String siteUrl,
  VoidCallback close,
) {
  final shell = ShellScope.read(context);
  final current = shell.currentUserFor(siteUrl);
  final own =
      current != null &&
      (card.id != null && current.id != null
          ? card.id == current.id
          : card.username.toLowerCase() == current.username.toLowerCase());
  final lease = shell.lifecycle.capture(siteUrl);
  final compact = DSheetExpandedChrome.inHeader(context);
  Widget action(DIconData icon, String label, VoidCallback onPressed) => compact
      ? DButton.iconOnly(
          icon: DIcon(icon),
          tooltip: label,
          size: DButtonSize.action,
          shape: DButtonShape.pill,
          variant: DButtonVariant.secondary,
          onPressed: onPressed,
        )
      : DButton(
          size: DButtonSize.toolbar,
          shape: DButtonShape.pill,
          borderColor: Colors.transparent,
          label: Text(label),
          icon: DIcon(icon),
          onPressed: onPressed,
        );
  return [
    if (own)
      action(DIcons.pencil, context.l10n.userCardEditProfileAction, () {
        if (!lease.isCurrent) return;
        close();
        shell.openPreferences(siteUrl);
      }),
    if (!own &&
        card.canSendPrivateMessage &&
        current?.canSendPrivateMessages == true)
      action(DIcons.envelope, context.l10n.userCardMessageAction, () {
        if (!lease.isCurrent || shell.currentInstance?.url != siteUrl) return;
        close();
        shell.openPrivateMessage(
          siteUrl: siteUrl,
          targetRecipients: card.username,
        );
      }),
    if (!own)
      ...PluginScope.of(
        context,
      ).registry.userCardActions(context, siteUrl, card, close),
  ];
}

class _CompactUserCardHeader extends StatelessWidget {
  const _CompactUserCardHeader({
    required this.card,
    required this.siteUrl,
    required this.close,
    required this.collapse,
  });

  final UserCard card;
  final String siteUrl;
  final VoidCallback close;
  final VoidCallback collapse;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 8),
    child: Row(
      key: const ValueKey('user-card-compact-header'),
      spacing: DSpacing.sm,
      children: [
        Expanded(
          child: DButton(
            key: const ValueKey('user-card-collapse'),
            alignment: AlignmentDirectional.centerStart,
            variant: DButtonVariant.inline,
            onPressed: collapse,
            tooltip: context.l10n.collapse,
            label: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: DSpacing.sm,
              children: [
                DAvatar.frame(
                  child: AvatarImage(
                    url: card.avatarUrl,
                    size: 32,
                    fallback: Center(
                      child: Text(card.username.characters.firstOrNull ?? ''),
                    ),
                  ),
                ),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name ?? card.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: DiscourseTypography.control,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (card.name != null && card.name != card.username)
                        Text(
                          '@${card.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ..._mobileCardActions(context, card, siteUrl, close),
      ],
    ),
  );
}

class _UserCardActivityFooter extends StatelessWidget {
  const _UserCardActivityFooter({required this.kind, required this.onChanged});

  final UserActivityKind kind;
  final ValueChanged<UserActivityKind> onChanged;

  @override
  Widget build(BuildContext context) => DSheetFooter(
    key: const ValueKey('user-card-activity-footer'),
    padding: const EdgeInsets.all(DSpacing.sm),
    children: [
      DToggleGroup<UserActivityKind>(
        values: [kind],
        allowEmptySelection: false,
        inset: true,
        size: DToggleSize.segment,
        semanticLabel: context.l10n.activity,
        onChanged: (values) => onChanged(values.single),
        items: [
          for (final (kind, label) in [
            (UserActivityKind.all, context.l10n.all),
            (UserActivityKind.topics, context.l10n.topics),
            (UserActivityKind.replies, context.l10n.replies),
            (UserActivityKind.likes, context.l10n.likes),
          ])
            DToggleGroupItem(value: kind, child: Text(label)),
        ],
      ),
    ],
  );
}

class _MobileCardContent extends StatelessWidget {
  const _MobileCardContent({
    required this.card,
    required this.siteUrl,
    required this.close,
  });
  final UserCard card;
  final String siteUrl;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final pluginMetadata = PluginScope.of(
      context,
    ).registry.userCardMetadata(context, siteUrl, card, close);
    final zone = TimezoneEnvironment.instance.location(card.timezone);
    final secondary = Color.lerp(tokens.background, tokens.foreground, .62)!;
    final muted = Color.lerp(tokens.background, tokens.foreground, .50)!;
    final textStyle = TextStyle(
      fontSize: DiscourseTypography.preview,
      height: 1.5,
      color: secondary,
    );
    Widget fact(Widget icon, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconTheme.merge(
          data: IconThemeData(size: 11, color: muted),
          child: icon,
        ),
        const SizedBox(width: 6),
        Flexible(child: Text(label, style: textStyle)),
      ],
    );
    Widget stat(String label, String value) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label ',
            style: TextStyle(color: muted),
          ),
          TextSpan(
            text: value,
            style: TextStyle(
              color: tokens.foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      style: textStyle,
    );
    final remainder = (card.badgeCount - card.featuredBadges.length).clamp(
      0,
      1 << 31,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UserCardHeader(card: card, siteUrl: siteUrl, mobileSheet: true),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (card.bioExcerpt case final bio?) ...[
                CookedHtml(
                  html: bio,
                  siteUrl: siteUrl,
                  textStyle: TextStyle(
                    fontSize: DiscourseTypography.compact,
                    height: 1.5,
                    color: Color.lerp(
                      tokens.background,
                      tokens.foreground,
                      .90,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (card.website != null ||
                  card.location != null ||
                  zone != null) ...[
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    if (card.website case final website?)
                      UserCardDetail(
                        icon: const DIcon(DIcons.globe, size: 11),
                        label:
                            card.websiteName ?? userCardWebsiteLabel(website),
                        onTap: () => unawaited(openExternalLink(website)),
                      ),
                    if (card.location case final location?)
                      fact(const DIcon(DIcons.locationDot), location),
                    if (zone != null)
                      fact(
                        const DIcon(DIcons.farClock),
                        clockTimeLabel(context, tz.TZDateTime.now(zone)),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (card.createdAt != null ||
                  card.lastPostedAt != null ||
                  card.timeRead > 0) ...[
                DSeparator(
                  color: Color.lerp(tokens.background, tokens.foreground, .12),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    if (card.lastPostedAt case final last?)
                      RelativeTimeBuilder(
                        when: last,
                        builder: (context, label) =>
                            stat(context.l10n.lastPost, label),
                      ),
                    if (card.createdAt case final created?)
                      stat(context.l10n.joined, userCardMonth(created)),
                    if (card.timeRead > 0)
                      stat(
                        context.l10n.userCardReadTime,
                        _readTime(card.timeRead),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (pluginMetadata.isNotEmpty) ...[
                Wrap(spacing: 16, runSpacing: 6, children: pluginMetadata),
                const SizedBox(height: 14),
              ],
              if (card.featuredBadges.isNotEmpty || remainder > 0)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final badge in card.featuredBadges)
                      DBadge(
                        size: DBadgeSize.featured,
                        variant: DBadgeVariant.secondary,
                        backgroundColor: Color.lerp(
                          tokens.background,
                          tokens.foreground,
                          .10,
                        ),
                        foregroundColor: tokens.foreground,
                        leading: DIcon(
                          pluginIconNamed(context, badge.icon) ??
                              DIcons.certificate,
                          color: switch (badge.tier) {
                            BadgeTier.gold => const Color(0xffe2b55e),
                            BadgeTier.silver => const Color(0xffa6b6ba),
                            BadgeTier.bronze => const Color(0xffd5a25e),
                          },
                        ),
                        child: Text(badge.name),
                      ),
                    if (remainder > 0)
                      Semantics(
                        label: context.l10n.userCardAdditionalBadges(remainder),
                        excludeSemantics: true,
                        child: DBadge(
                          size: DBadgeSize.featured,
                          variant: DBadgeVariant.secondary,
                          child: Text(
                            '+${MaterialLocalizations.of(context).formatDecimal(remainder)}',
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        DSheetFooterSurface(
          child: DSheetFooter(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              _RestingCardActions(card: card, siteUrl: siteUrl, close: close),
            ],
          ),
        ),
      ],
    );
  }

  static String _readTime(int seconds) {
    const month = 30 * Duration.secondsPerDay;
    return seconds >= month && seconds < 365 * Duration.secondsPerDay
        ? appL10n.relativeDurationMonths((seconds / month).round())
        : durationLabel(seconds).short;
  }
}

class _RestingCardActions extends StatelessWidget {
  const _RestingCardActions({
    required this.card,
    required this.siteUrl,
    required this.close,
  });
  final UserCard card;
  final String siteUrl;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.read(context);
    final lease = shell.lifecycle.capture(siteUrl);
    final actions = _mobileCardActions(context, card, siteUrl, close);
    void openProfile() {
      if (!lease.isCurrent) return;
      close();
      shell.openUserProfile(
        siteUrl,
        username: card.username,
        displayName: shell
            .siteConfigFor(siteUrl)
            .namePolicy
            .person(username: card.username, name: card.name),
      );
    }

    return LayoutBuilder(
      builder: (context, bounds) {
        final profile = DButton.iconOnly(
          size: DButtonSize.toolbar,
          shape: DButtonShape.pill,
          borderColor: Colors.transparent,
          tooltip: context.l10n.viewProfile,
          icon: const DIcon(DIcons.user),
          onPressed: openProfile,
        );
        // The profile action stays an icon beside the others: as
        // one more label it wraps the row, and as one more stacked
        // button it pushes the resting card under the foot.
        Widget withProfile(Widget? action) => Row(
          children: [
            if (action == null) const Spacer() else Expanded(child: action),
            const SizedBox(width: 8),
            profile,
          ],
        );
        if (MediaQuery.textScalerOf(context).scale(13) > 19) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Stacked actions stay one width, so each row keeps
              // the gutter the profile icon takes on the last.
              for (final action in actions.take(actions.length - 1))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(child: action),
                      const SizedBox(width: 8),
                      Visibility.maintain(visible: false, child: profile),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: withProfile(actions.lastOrNull),
              ),
            ],
          );
        }
        if (actions.isEmpty) return withProfile(null);
        return Row(
          children: [
            for (final action in actions) ...[
              Expanded(child: action),
              const SizedBox(width: 8),
            ],
            profile,
          ],
        );
      },
    );
  }
}

class _CardActions extends StatelessWidget {
  const _CardActions({required this.actions});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = actions.length == 1 || constraints.maxWidth < 320
            ? constraints.maxWidth
            : (constraints.maxWidth - DSpacing.controlGap) / 2;
        return Wrap(
          spacing: DSpacing.controlGap,
          runSpacing: 8,
          children: [
            for (final action in actions) SizedBox(width: width, child: action),
          ],
        );
      },
    );
  }
}

class _BadgeCount extends StatelessWidget {
  const _BadgeCount({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => DBadge(
    variant: DBadgeVariant.outline,
    leading: const DIcon(DIcons.certificate, size: 12),
    child: Text(countLabel(count, CountNoun.badge)),
  );
}
