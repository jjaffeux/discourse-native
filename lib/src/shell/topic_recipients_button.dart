import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../models/post.dart';
import 'avatar_image.dart';
import 'open_link.dart';
import 'platform.dart';
import 'site_url.dart';
import 'user_card.dart';

/// Who a message is between, in the place a topic keeps its category: every
/// user and group it is shared with, named on the chip and listed in its
/// menu, each opening their card or group.
class TopicRecipientsButton extends StatelessWidget {
  const TopicRecipientsButton({
    super.key,
    required this.siteUrl,
    required this.topic,
  });

  final String siteUrl;
  final TopicDetail topic;

  /// The chip's text, measured by the header to decide what fits beside it.
  static String label(TopicDetail topic) => [
    for (final user in topic.allowedMessageUsers) user.username,
    ...topic.allowedMessageGroups,
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    final names = label(topic);
    final touch = context.isTouch;
    final avatarSize = touch ? 31.5 : 24.0;
    final muted = DTokens.of(context).mutedForeground;
    return DDropdownMenu(
      sheetOnMobile: true,
      mobileSheetVariant: DSheetVariant.adaptiveMenu,
      content: DDropdownMenuContent(
        semanticLabel: context.l10n.recipients,
        width: 260,
        cornerRadius: 12,
        constraints: const BoxConstraints(maxHeight: 320),
        children: [
          for (final user in topic.allowedMessageUsers)
            Builder(
              builder: (rowContext) => DDropdownMenuItem(
                key: ValueKey(('topic-recipient-user', user.username)),
                closeOnSelect: false,
                semanticLabel: user.username,
                onPressed: () => unawaited(
                  showUserCard(
                    context: rowContext,
                    username: user.username,
                    siteUrl: siteUrl,
                  ),
                ),
                leadingGap: touch ? 12 : 9,
                leading: DAvatar(
                  dimension: avatarSize,
                  decorative: true,
                  child: AvatarImage(
                    url: user.avatarUrl,
                    size: avatarSize,
                    fallback: DAvatarFallback(
                      child: Text(
                        user.username.characters.firstOrNull?.toUpperCase() ??
                            '?',
                      ),
                    ),
                  ),
                ),
                trailing: switch (user.name) {
                  final name? when name != user.username => Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: muted,
                      fontSize: DControlStyle.menuMetadataSizeOf(context),
                    ),
                  ),
                  _ => null,
                },
                child: Text(
                  user.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          for (final group in topic.allowedMessageGroups)
            _groupRow(context, group, avatarSize: avatarSize, touch: touch),
        ],
      ),
      child: DDropdownMenuTrigger(
        builder: (context, state) => DButton(
          key: const ValueKey('topic-header-recipients'),
          variant: DButtonVariant.tool,
          size: DButtonSize.filter,
          icon: const DIcon(DIcons.users),
          tooltip: names,
          semanticLabel: context.l10n.recipientsComposerrecipients(names),
          focusNode: state.focusNode,
          hasPopup: true,
          expanded: state.open,
          onPressed: state.toggle,
          label: Text(names, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }

  Widget _groupRow(
    BuildContext context,
    String group, {
    required double avatarSize,
    required bool touch,
  }) {
    final url = resolveSiteRootPath(
      siteUrl,
      '/g/${Uri.encodeComponent(group)}',
    );
    return LinkTarget(
      url: url,
      title: group,
      siteUrl: siteUrl,
      child: Builder(
        builder: (rowContext) => DDropdownMenuItem(
          key: ValueKey(('topic-recipient-group', group)),
          semanticLabel: group,
          onPressed: () =>
              unawaited(openLink(rowContext, url, siteUrl: siteUrl)),
          leadingGap: touch ? 12 : 9,
          leading: SizedBox.square(
            dimension: avatarSize,
            child: const Center(child: DIcon(DIcons.userGroup)),
          ),
          child: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
