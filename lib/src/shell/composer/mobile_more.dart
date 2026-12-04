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
        final drafts = shell.liveComposers
            .where(
              (draft) => draft.target.siteUrl == site && draft.canSaveDraft,
            )
            .toList();
        final feed = shell.draftList.feedFor(site);
        final options = <Widget>[
          if (canLink)
            DDropdownMenuItem(
              key: const ValueKey('composer-linked-topic'),
              leading: const DIcon(DIcons.link),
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
              child: Text(strings.replyAsNewTopic),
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
              child: Text(strings.newMessage),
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
              child: Text(strings.newTopic),
            ),
          ...registry.composerOptions(context, composer.activeEditor),
        ];
        final savedDrafts = feed.drafts.where(
          (draft) =>
              draft.key != target.draftKey &&
              !drafts.any((editor) => editor.target.draftKey == draft.key),
        );
        return DDropdownMenu(
          onOpenChange: (open, _) {
            if (open && canLoad) {
              unawaited(shell.draftList.load(instance, refresh: true));
            }
          },
          content: DDropdownMenuContent(
            width: 292,
            align: DPopoverAlign.end,
            semanticLabel: strings.moreActions,
            children: [
              DDropdownMenuLabel(child: Text(modeLabel)),
              ...options,
              if (canLoad || drafts.length > 1 || savedDrafts.isNotEmpty) ...[
                const DDropdownMenuSeparator(inset: true),
                DDropdownMenuLabel(child: Text(strings.drafts)),
                for (final draft in drafts)
                  if (!identical(draft, composer))
                    DDropdownMenuItem(
                      onPressed: () => shell.selectComposer(draft),
                      leading: DIcon(
                        _modeIcon(draft.target, whisper: draft.whisper),
                      ),
                      child: ListenableBuilder(
                        listenable: draft.title,
                        builder: (context, _) =>
                            Text(composerDraftLabel(draft)),
                      ),
                    ),
                for (final draft in savedDrafts)
                  DDropdownMenuItem(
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
                    child: Text(draft.displayTitle),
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
              icon: DIcon(_modeIcon(target, whisper: composer.whisper)),
              label: DIcon(
                DIcons.ellipsisVertical,
                color: DTokens.of(context).mutedForeground,
              ),
              semanticLabel: '$modeLabel, ${strings.moreActions}',
              tooltip: strings.moreActions,
              focusNode: trigger.focusNode,
              hasPopup: true,
              expanded: trigger.open,
              onPressed: active ? trigger.toggle : null,
              variant: DButtonVariant.quiet,
              shape: DButtonShape.pill,
              size: DButtonSize.toolbar,
            ),
          ),
        );
      },
    );
  }
}
