import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons/d_icons.dart';
import '../../plugin_api/plugin_registry.dart';
import '../shell_scope.dart';
import '../topic_share_content.dart';
import 'controller.dart';
import 'draft_tabs.dart';

/// The phone composer's mode choices and the other drafts on this account.
class MobileComposerMore extends StatelessWidget {
  const MobileComposerMore({
    super.key,
    required this.composer,
    required this.modeLabel,
    required this.registry,
  });

  final ComposerController composer;
  final String modeLabel;
  final PluginRegistry registry;

  static const _recentDraftLimit = 10;

  DIconData _modeIcon(ComposerTarget target, {bool whisper = false}) =>
      switch (target) {
        ReplyComposerTarget() => whisper ? DIcons.farEyeSlash : DIcons.reply,
        PrivateMessageComposerTarget() => DIcons.envelope,
        _ => DIcons.penToSquare,
      };

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.read(context);
    final target = composer.target;
    final site = target.siteUrl;
    return ListenableBuilder(
      listenable: Listenable.merge([shell, shell.draftList]),
      builder: (context, _) {
        final strings = context.l10n;
        final active = composer.isEditing && !composer.hasPendingOperation;
        final current = shell.currentUserFor(site);
        final instance = shell.currentInstance;
        final canLoad =
            instance != null && instance.url == site && instance.isConnected;
        final topic = shell.currentTopic;
        final reply = target is ReplyComposerTarget ? target : null;
        final canLink =
            reply != null &&
            !composer.whisper &&
            !reply.privateMessageTopic &&
            topic != null &&
            topic.id == reply.topicId &&
            shell.canReplyAsNewTopic(topic);
        final feed = shell.draftList.feedFor(site);
        final options = <Widget>[
          if (canLink)
            DDropdownMenuItem(
              key: const ValueKey('composer-linked-topic'),
              leading: const DIcon(DIcons.penToSquare),
              description: strings.composerLinkedTopicDescription,
              onPressed: !active
                  ? null
                  : () => unawaited(
                      shell.openReplyAsNewTopic(
                        topicContinuationMarkdown(
                          title: reply.topicTitle,
                          url: postCanonicalUrl(
                            siteUrl: site,
                            topicId: reply.topicId,
                            postNumber: reply.replyToPostNumber ?? 1,
                            slug: reply.slug,
                          ),
                        ),
                        draft: composer,
                      ),
                    ),
              child: Text(strings.composerSwitchToLinkedTopic),
            ),
          if (reply != null && current?.canSkipBump == true)
            DDropdownMenuCheckboxItem(
              key: const ValueKey('composer-no-bump'),
              checked: composer.noBump,
              switchIndicator: true,
              description: strings.composerDoNotBumpDescription,
              onChanged: active ? composer.setNoBump : null,
              child: Text(strings.composerDoNotBump),
            ),
          if (reply != null &&
              current?.whisperer == true &&
              !reply.replyingToWhisper)
            DDropdownMenuCheckboxItem(
              key: const ValueKey('composer-toggle-whisper'),
              leading: const DIcon(DIcons.farEyeSlash),
              switchIndicator: true,
              checked: composer.whisper,
              description: strings.allowedGroupsOnly,
              onChanged: active ? composer.setWhisper : null,
              child: Text(strings.whisper),
            ),
          if (target is NewTopicComposerTarget &&
              current?.canSendPrivateMessages == true)
            DDropdownMenuItem(
              key: const ValueKey('composer-change-to-message'),
              leading: const DIcon(DIcons.envelope),
              description: strings.composerMessageDescription,
              onPressed: active
                  ? () => unawaited(shell.changeComposerKind(composer))
                  : null,
              child: Text(strings.composerSwitchToMessage),
            ),
          if (target is PrivateMessageComposerTarget &&
              shell.canCreateTopicFromSidebar)
            DDropdownMenuItem(
              key: const ValueKey('composer-change-to-topic'),
              leading: const DIcon(DIcons.penToSquare),
              description: strings.composerTopicDescription,
              onPressed: active
                  ? () => unawaited(shell.changeComposerKind(composer))
                  : null,
              child: Text(strings.composerSwitchToTopic),
            ),
          ...registry.composerOptions(context, composer.activeEditor),
        ];
        final liveDrafts = {
          for (final draft in shell.liveComposers)
            if (draft.target.siteUrl == site &&
                draft.target.draftKey != target.draftKey &&
                draft.canSaveDraft)
              draft.target.draftKey: draft,
        };
        // Core orders this feed by last update. A live editor takes the place
        // of its saved copy so selecting it retains its current changes.
        final savedDrafts = {
          for (final draft in feed.drafts)
            if (draft.key != target.draftKey) draft.key: draft,
        };
        final deviceDrafts =
            liveDrafts.values
                .where(
                  (draft) => !savedDrafts.containsKey(draft.target.draftKey),
                )
                .toList()
              ..sort(
                (a, b) => b.draftLastEditedAt.compareTo(a.draftLastEditedAt),
              );
        final recentDraftKeys = [
          for (final draft in deviceDrafts) draft.target.draftKey,
          ...savedDrafts.keys,
        ].take(_recentDraftLimit);
        return DDropdownMenu(
          sheetOnMobile: true,
          mobileSheetVariant: DSheetVariant.adaptiveMenu,
          onOpenChange: (open, _) {
            if (open && canLoad) {
              unawaited(shell.draftList.load(instance, refresh: true));
            }
          },
          content: DDropdownMenuContent(
            width: 292,
            align: DPopoverAlign.end,
            semanticLabel: strings.moreActions,
            highlightInitialFocus: false,
            children: [
              if (options.isNotEmpty) ...[
                DDropdownMenuLabel(child: Text(modeLabel)),
                ...options,
              ],
              if (canLoad || recentDraftKeys.isNotEmpty) ...[
                if (options.isNotEmpty)
                  const DDropdownMenuSeparator(inset: true),
                DDropdownMenuLabel(child: Text(strings.drafts)),
                for (final key in recentDraftKeys)
                  if (liveDrafts[key] case final draft?)
                    DDropdownMenuItem(
                      key: ValueKey(('composer-recent-draft', key)),
                      onPressed: () => shell.selectComposer(draft),
                      leading: DIcon(
                        _modeIcon(draft.target, whisper: draft.whisper),
                      ),
                      child: ListenableBuilder(
                        listenable: draft.title,
                        builder: (context, _) => Text(
                          composerDraftLabel(draft),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                  else if (savedDrafts[key] case final draft?)
                    DDropdownMenuItem(
                      key: ValueKey(('composer-recent-draft', key)),
                      onPressed: draft.canResume
                          ? () => unawaited(shell.resumeDraft(site, draft))
                          : null,
                      leading: DIcon(
                        draft.isPrivateMessage
                            ? DIcons.envelope
                            : draft.isNewTopic || draft.isEdit
                            ? DIcons.penToSquare
                            : draft.data?.whisper == true
                            ? DIcons.farEyeSlash
                            : DIcons.reply,
                      ),
                      child: Text(
                        draft.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                if (feed.loading)
                  DDropdownMenuLabel(
                    child: Text(strings.loadingDraftsTopiccreatebutton),
                  ),
                if (feed.error != null && canLoad)
                  DDropdownMenuItem(
                    onPressed: () => unawaited(
                      shell.draftList.load(instance, refresh: true),
                    ),
                    child: Text(strings.couldnTLoadDrafts),
                  ),
                if (canLoad)
                  DDropdownMenuItem(
                    onPressed: () => shell.openDrafts(site),
                    child: Text(strings.allDrafts),
                  ),
              ],
            ],
          ),
          child: DDropdownMenuTrigger(
            builder: (context, trigger) => DButton(
              key: ValueKey(
                reply == null ? 'composer-more' : 'composer-reply-options',
              ),
              icon: DIcon(
                _modeIcon(target, whisper: composer.whisper),
                size: 18,
              ),
              label: DIcon(
                DIcons.ellipsisVertical,
                size: 15,
                color: DTokens.of(context).mutedForeground,
              ),
              semanticLabel: '$modeLabel, ${strings.moreActions}',
              tooltip: strings.moreActions,
              focusNode: trigger.focusNode,
              hasPopup: true,
              expanded: trigger.open,
              onPressed: active ? trigger.toggle : null,
              variant: DButtonVariant.ghost,
              shape: DButtonShape.pill,
              size: DButtonSize.floating,
            ),
          ),
        );
      },
    );
  }
}
