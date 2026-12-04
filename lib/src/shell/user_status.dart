import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../foundation/clock_time.dart';
import '../foundation/timezone_environment.dart';
import '../models/user_status.dart';
import 'shell_scope.dart';
import 'site_emoji_image.dart';
import 'user_card_target.dart';
import 'user_status_overrides.dart';

class UserStatusMessage extends StatelessWidget {
  const UserStatusMessage({
    super.key,
    required this.siteUrl,
    required this.status,
    this.userId,
    this.showDescription = false,
    this.asBubble = false,
    this.size = 16,
    this.style,
    this.descriptionMaxWidth = 180,
    this.leadingGap = 0,
    this.badgeBackgroundColor,
    this.badgePadding = 0,
    this.fallback,
    this.profileUsername,
  });

  final String siteUrl;
  final int? userId;
  final UserStatus? status;
  final bool showDescription;
  final bool asBubble;
  final double size;
  final TextStyle? style;
  final double descriptionMaxWidth;
  final double leadingGap;
  final Color? badgeBackgroundColor;
  final double badgePadding;
  final Widget? fallback;
  final String? profileUsername;

  @override
  Widget build(BuildContext context) {
    final overrides = ShellScope.maybeIdentityOf(context)?.userStatuses;
    if (overrides == null) return _expiring(status);
    return _LiveUserStatus(
      overrides: overrides,
      siteUrl: siteUrl,
      userId: userId,
      snapshot: status,
      builder: _expiring,
    );
  }

  Widget _expiring(UserStatus? status) => _ExpiringUserStatus(
    siteUrl: siteUrl,
    status: status,
    showDescription: showDescription,
    asBubble: asBubble,
    size: size,
    style: style,
    descriptionMaxWidth: descriptionMaxWidth,
    leadingGap: leadingGap,
    badgeBackgroundColor: badgeBackgroundColor,
    badgePadding: badgePadding,
    fallback: fallback,
    profileUsername: profileUsername,
  );
}

/// Rebuilds only when this user's own resolved status changes, however many
/// other people on the site change theirs.
class _LiveUserStatus extends StatefulWidget {
  const _LiveUserStatus({
    required this.overrides,
    required this.siteUrl,
    required this.userId,
    required this.snapshot,
    required this.builder,
  });

  final UserStatusOverrides overrides;
  final String siteUrl;
  final int? userId;
  final UserStatus? snapshot;
  final Widget Function(UserStatus? status) builder;

  @override
  State<_LiveUserStatus> createState() => _LiveUserStatusState();
}

class _LiveUserStatusState extends State<_LiveUserStatus> {
  late UserStatus? _status;

  UserStatus? _read() => widget.overrides.statusFor(
    widget.siteUrl,
    widget.userId,
    widget.snapshot,
  );

  @override
  void initState() {
    super.initState();
    _status = _read();
    widget.overrides.addListener(_select);
  }

  @override
  void didUpdateWidget(_LiveUserStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.overrides, widget.overrides)) {
      oldWidget.overrides.removeListener(_select);
      widget.overrides.addListener(_select);
    }
    _status = _read();
  }

  void _select() {
    final next = _read();
    if (next == _status) return;
    setState(() => _status = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_status);

  @override
  void dispose() {
    widget.overrides.removeListener(_select);
    super.dispose();
  }
}

class _ExpiringUserStatus extends StatefulWidget {
  const _ExpiringUserStatus({
    required this.siteUrl,
    required this.status,
    required this.showDescription,
    required this.asBubble,
    required this.size,
    required this.style,
    required this.descriptionMaxWidth,
    required this.leadingGap,
    required this.badgeBackgroundColor,
    required this.badgePadding,
    required this.fallback,
    required this.profileUsername,
  });

  final String siteUrl;
  final UserStatus? status;
  final bool showDescription;
  final bool asBubble;
  final double size;
  final TextStyle? style;
  final double descriptionMaxWidth;
  final double leadingGap;
  final Color? badgeBackgroundColor;
  final double badgePadding;
  final Widget? fallback;
  final String? profileUsername;

  @override
  State<_ExpiringUserStatus> createState() => _ExpiringUserStatusState();
}

class _ExpiringUserStatusState extends State<_ExpiringUserStatus> {
  Timer? _expiryTimer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    TimezoneEnvironment.instance.addListener(_readerZoneChanged);
    _scheduleExpiry();
  }

  // The expiry is shown in the reader's zone, whose device fallback is only
  // detected after launch and changes when the device travels.
  void _readerZoneChanged() {
    if (widget.status?.endsAt != null) setState(() {});
  }

  @override
  void didUpdateWidget(_ExpiringUserStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _scheduleExpiry();
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final status = widget.status;
    final remaining = status?.endsAt?.difference(DateTime.now());
    _expired = status == null || status.isActiveAt(DateTime.now()) == false;
    if (!_expired && remaining != null) {
      _expiryTimer = Timer(remaining, () {
        if (mounted) setState(() => _expired = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    if (_expired || status == null) {
      return widget.fallback ?? const SizedBox.shrink();
    }

    final tooltip = _tooltip(context, status);
    final emoji = SiteEmojiImage(
      siteUrl: widget.siteUrl,
      name: status.emoji,
      size: widget.size,
      alt: widget.showDescription ? '' : status.description,
      style: widget.style,
    );
    Widget content = DTooltip(
      message: tooltip,
      child: Semantics(
        label: tooltip,
        container: true,
        child: ExcludeSemantics(
          child: widget.showDescription
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    emoji,
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: widget.descriptionMaxWidth,
                      ),
                      child: Text(
                        status.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: widget.style,
                      ),
                    ),
                  ],
                )
              : emoji,
        ),
      ),
    );
    if (widget.asBubble) {
      content = DBubble(
        variant: DBubbleVariant.status,
        maximumWidthFactor: 1,
        children: [DBubbleContent(child: content)],
      );
    }
    if (widget.badgeBackgroundColor case final background?) {
      content = DecoratedBox(
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Padding(
          padding: EdgeInsets.all(widget.badgePadding),
          child: content,
        ),
      );
    }
    final username = widget.profileUsername;
    final openProfile = UserCardOpenerScope.maybeOf(context);
    if (username != null && username.isNotEmpty && openProfile != null) {
      final label = content;
      content = Builder(
        builder: (context) => DButton(
          variant: DButtonVariant.inline,
          density: DButtonDensity.inlineMetadata,
          semanticLabel:
              '$tooltip. ${context.l10n.viewProfileForUsercard(username)}',
          label: label,
          onPressed: () => unawaited(
            openProfile(
              context: context,
              username: username,
              siteUrl: widget.siteUrl,
            ),
          ),
        ),
      );
    }
    return widget.leadingGap == 0
        ? content
        : Padding(
            padding: EdgeInsetsDirectional.only(start: widget.leadingGap),
            child: content,
          );
  }

  /// "Until" is read in the account's zone, as on web's `until(ends_at,
  /// user_option.timezone)` and in the status editor that set it.
  String _tooltip(BuildContext context, UserStatus status) {
    final endsAt = status.endsAt;
    if (endsAt == null) return status.description;
    final environment = TimezoneEnvironment.instance;
    final until = tz.TZDateTime.from(
      endsAt,
      environment.location(
        environment.readerTimezone(
          ShellScope.maybeRead(
            context,
          )?.currentUserFor(widget.siteUrl)?.timezone,
        ),
      )!,
    );
    return appL10n.untilUserstatus(
      (status.description).toString(),
      (MaterialLocalizations.of(context).formatMediumDate(until)).toString(),
      (clockTimeLabel(context, until)).toString(),
    );
  }

  @override
  void dispose() {
    TimezoneEnvironment.instance.removeListener(_readerZoneChanged);
    _expiryTimer?.cancel();
    super.dispose();
  }
}
