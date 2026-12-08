import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../../models/composer_placement.dart';
import '../../plugin_api/plugin_registry.dart';
import '../../plugin_api/plugin_scope.dart';
import '../../theme/discourse_typography.dart';
import '../avatar_image.dart';
import '../platform.dart';
import '../shell_metrics.dart';
import '../shell_scope.dart';
import '../topic_title.dart';
import 'controller.dart';
import 'draft_tabs.dart';
import 'mobile_identity.dart';
import 'mobile_more.dart';
import 'placement_icon.dart';
import 'presentation_controller.dart';

class ComposerHeader extends StatelessWidget {
  const ComposerHeader({
    super.key,
    required this.composer,
    required this.minimized,
    required this.onClose,
    required this.closeTooltip,
    this.onMinimize,
    this.onRestore,
    this.placement = ComposerPlacement.right,
    this.onPlacementChanged,
    this.canDockSide,
    this.mobileTitle,
  });

  static const double height = readerHeaderHeight;

  final ComposerController composer;
  final bool minimized;
  final VoidCallback onClose;
  final String closeTooltip;
  final VoidCallback? onMinimize;
  final VoidCallback? onRestore;
  final ComposerPlacement placement;
  final ValueChanged<ComposerPlacement>? onPlacementChanged;
  final bool? canDockSide;
  final Widget? mobileTitle;

  @override
  Widget build(BuildContext context) =>
      ShellSelector<({bool whisperer, int pluginState, bool atDestination})>(
        select: (shell) => (
          atDestination: switch (composer.target) {
            ExistingTopicComposerTarget(:final siteUrl, :final topicId) =>
              shell.currentInstance?.url == siteUrl &&
                  shell.currentContent?.topicId == topicId,
            _ => false,
          },
          whisperer:
              shell.currentUserFor(composer.target.siteUrl)?.whisperer == true,
          pluginState: Object.hash(
            shell.siteConfigFor(composer.target.siteUrl),
            shell.freshCurrentUserFor(composer.target.siteUrl),
          ),
        ),
        builder: (context, state, _) =>
            _buildHeader(context, state.whisperer, state.atDestination),
      );

  Widget _buildHeader(
    BuildContext context,
    bool whisperer,
    bool atDestination,
  ) {
    final theme = Theme.of(context);
    final target = composer.target;
    final modeLabel =
        composer.pluginLabels?.title ??
        switch (target) {
          NewTopicComposerTarget() => context.l10n.newTopic,
          PrivateMessageComposerTarget() => context.l10n.newMessage,
          CategoryEditComposerTarget() => context.l10n.editCategory,
          TagsEditComposerTarget() => context.l10n.editTags,
          TopicEditComposerTarget() => context.l10n.editTopic,
          PostEditComposerTarget(:final editingPostNumber) =>
            context.l10n.editPost(editingPostNumber.toString()),
          PluginComposerTarget() => target.topicTitle,
          ReplyComposerTarget() =>
            composer.whisper ? context.l10n.whisper : context.l10n.reply,
        };
    final destination = target.createsTopic
        ? composer.title.text
        : target.topicTitle;
    final label = minimized && destination.isNotEmpty
        ? '$modeLabel · $destination'
        : modeLabel;
    final canToggleWhisper =
        !minimized &&
        whisperer &&
        target.mode == ComposerMode.reply &&
        !target.replyingToWhisper;
    final registry =
        PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty;
    final pluginControls = minimized
        ? const <Widget>[]
        : registry.composerHeader(context, composer);

    final heading = minimized
        ? DButton(
            key: const ValueKey('composer-restore'),
            onPressed: onRestore,
            semanticLabel: context.l10n.resumeEditing(label),
            tooltip: context.l10n.restoreComposer,
            variant: DButtonVariant.resume,
            icon: DIcon(
              composer.whisper
                  ? DIcons.farEyeSlash
                  : target.createsTopic
                  ? DIcons.pen
                  : DIcons.reply,
            ),
            label: Text(destination.trim().isEmpty ? modeLabel : destination),
            description: Text(
              context.l10n.composerWordCount(
                composer.raw.trim().isEmpty
                    ? 0
                    : composer.raw.trim().split(RegExp(r'\s+')).length,
              ),
            ),
            trailing: ComposerPlacementIcon(placement: placement),
          )
        : canToggleWhisper
        ? DDropdownMenu(
            content: DDropdownMenuContent(
              semanticLabel: context.l10n.replyVisibility,
              width: 240,
              children: [
                DDropdownMenuRadioGroup<bool>(
                  value: composer.whisper,
                  onChanged: composer.isEditing && !composer.loadingBody
                      ? composer.setWhisper
                      : null,
                  children: [
                    for (final whisper in [false, true])
                      DDropdownMenuRadioItem<bool>(
                        key: ValueKey(
                          whisper
                              ? 'composer-toggle-whisper'
                              : 'composer-public-reply',
                        ),
                        value: whisper,
                        semanticLabel: whisper
                            ? context.l10n.whisperAllowedGroupsOnly
                            : context.l10n.reply,
                        closeOnSelect: true,
                        leading: DIcon(
                          whisper ? DIcons.farEyeSlash : DIcons.reply,
                          size: 16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              whisper
                                  ? context.l10n.whisper
                                  : context.l10n.reply,
                            ),
                            if (whisper)
                              Text(
                                context.l10n.allowedGroupsOnly,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: DTokens.of(context).mutedForeground,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
            child: DDropdownMenuTrigger(
              builder: (context, trigger) => DButton(
                key: const ValueKey('composer-reply-options'),
                onPressed: composer.isEditing && !composer.loadingBody
                    ? trigger.toggle
                    : null,
                hasPopup: true,
                expanded: trigger.open,
                focusNode: trigger.focusNode,
                semanticLabel: composer.whisper
                    ? context.l10n.whisperOptions
                    : context.l10n.replyOptions,
                variant: DButtonVariant.outline,
                size: DButtonSize.toolbar,
                icon: DIcon(
                  composer.whisper ? DIcons.farEyeSlash : DIcons.reply,
                ),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(label)),
                    const SizedBox(width: 6),
                    const DIcon(DIcons.chevronDown),
                  ],
                ),
              ),
            ),
          )
        : DToggle(
            key: const ValueKey('composer-mode'),
            pressed: true,
            readOnly: true,
            variant: DToggleVariant.outline,
            icon: DIcon(
              composer.whisper
                  ? DIcons.farEyeSlash
                  : target.createsTopic
                  ? DIcons.layerGroup
                  : target.isEdit
                  ? DIcons.pen
                  : DIcons.reply,
            ),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          );

    if (minimized) {
      return SizedBox(
        width: double.infinity,
        key: const ValueKey('composer-header'),
        child: heading,
      );
    }

    if (context.isTouch) {
      final more = target.isPlugin
          ? null
          : MobileComposerMore(
              composer: composer,
              modeLabel: modeLabel,
              registry: registry,
            );
      final status = [
        ...pluginControls,
        if (composer.canSaveDraft && !target.isEdit)
          _DraftSaveFailure(composer: composer),
      ];
      final identity = ComposerMobileIdentity.of(context);
      final reply =
          target is ReplyComposerTarget || target is PostEditingComposerTarget
          ? target
          : null;
      final username = identity?.username ?? target.replyToUsername;
      final author = username == null ? null : '@$username';
      final subtitle = switch (reply) {
        PostEditingComposerTarget(:final editingPostNumber) => [
          context.l10n.editPost(editingPostNumber.toString()),
          ?author,
        ].join(' · '),
        _ => author,
      };
      if (mobileTitle == null &&
          more == null &&
          status.isEmpty &&
          reply == null) {
        return const SizedBox(
          key: ValueKey('composer-header'),
          height: DSpacing.sm,
        );
      }
      return SizedBox(
        key: const ValueKey('composer-header'),
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.only(top: DSpacing.lg),
          child: DSheetHeader(
            children: [
              LayoutBuilder(
                builder: (context, constraints) => Row(
                  spacing: DSpacing.controlGap,
                  children: [
                    if (identity != null)
                      DAvatar.frame(
                        child: AvatarImage(
                          key: const ValueKey('composer-mobile-reply-avatar'),
                          url: identity.avatarUrl,
                          size: 30,
                          fallback: DAvatarFallback(
                            child: Text(
                              identity.username.characters.first.toUpperCase(),
                            ),
                          ),
                        ),
                      ),
                    if (reply == null)
                      Expanded(child: mobileTitle ?? const SizedBox.shrink())
                    else
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TopicTitle(
                              reply.topicTitle,
                              siteUrl: reply.siteUrl,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            if (subtitle != null)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: DTokens.of(context).mutedForeground,
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (status.isNotEmpty)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * .4,
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: DSpacing.controlGap,
                            children: status,
                          ),
                        ),
                      ),
                    ?more,
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final controls = [
      if (!atDestination && target is ExistingTopicComposerTarget)
        DButton.iconOnly(
          key: const ValueKey('composer-return-to-topic'),
          tooltip: context.l10n.returnTo(target.topicTitle.toString()),
          icon: const DIcon(DIcons.arrowLeft),
          variant: DButtonVariant.quiet,
          onPressed: () => ShellScope.read(context).openTopicPost(
            siteUrl: target.siteUrl,
            topicId: target.topicId,
            postNumber: switch (target) {
              ReplyComposerTarget(:final replyToPostNumber) =>
                replyToPostNumber ?? 1,
              PostEditingComposerTarget(:final editingPostNumber) =>
                editingPostNumber,
              TaxonomyEditComposerTarget() => 1,
            },
          ),
        ),
      if (canToggleWhisper) heading,
      ...pluginControls,
      if (!minimized && onPlacementChanged != null)
        DPositionControl<ComposerPlacement>(
          triggerKey: const ValueKey('composer-position'),
          value: placement,
          icon: ComposerPlacementIcon(placement: placement),
          label: context.l10n.composerView,
          onChanged: onPlacementChanged!,
          items: [
            for (final value in ComposerPlacement.values)
              if (!value.isSide ||
                  (canDockSide ??
                      MediaQuery.sizeOf(context).width >=
                          ComposerPresentationController.sideMinimum +
                              ComposerPresentationController.readerMinimum +
                              workspacePanelGap))
                DToggleGroupItem.iconOnly(
                  value: value,
                  semanticLabel: value.label,
                  tooltip: value.label,
                  icon: ComposerPlacementIcon(placement: value),
                ),
          ],
        ),
      if (!minimized && onRestore != null)
        DButton.iconOnly(
          key: const ValueKey('composer-restore'),
          onPressed: onRestore,
          icon: const DIcon(DIcons.expand),
          tooltip: context.l10n.restoreComposer,
          variant: DButtonVariant.quiet,
          size: DButtonSize.toolbar,
        )
      else if (onMinimize case final minimize?)
        DButton.iconOnly(
          key: const ValueKey('composer-minimize'),
          onPressed: minimize,
          icon: ComposerPlacementIcon(placement: placement, minimized: true),
          tooltip: context.l10n.minimizeComposer,
          variant: DButtonVariant.quiet,
          size: DButtonSize.toolbar,
        ),
      if (!minimized)
        DButton.iconOnly(
          key: const ValueKey('composer-close'),
          onPressed: onClose,
          icon: const DIcon(DIcons.xmark),
          tooltip: closeTooltip,
          variant: DButtonVariant.quiet,
          size: DButtonSize.toolbar,
        ),
    ];
    final alignWithTabs =
        !minimized && !context.isTouch && placement != ComposerPlacement.bottom;
    return SizedBox(
      key: const ValueKey('composer-header'),
      height: alignWithTabs ? workspaceTabStripHeightFor(context) : height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: LayoutBuilder(
          builder: (context, headerConstraints) => Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      Expanded(
                        child: minimized
                            ? heading
                            : composer.canSaveDraft &&
                                  ShellScope.read(
                                    context,
                                  ).liveComposers.contains(composer)
                            ? ComposerDraftTabs(composer: composer)
                            : Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: heading,
                              ),
                      ),
                      if (!minimized && composer.canSaveDraft && !target.isEdit)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.6,
                          ),
                          child: _DraftSaveFailure(composer: composer),
                        ),
                    ],
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: headerConstraints.maxWidth * 0.6,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: DSpacing.controlGap,
                    children: controls,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DraftSaveFailure extends StatelessWidget {
  const _DraftSaveFailure({required this.composer});

  final ComposerController composer;

  @override
  Widget build(BuildContext context) {
    final failing =
        composer.localDraftFailed ||
        composer.draftsGaveUp ||
        composer.draftStatus == DraftStatus.failing;
    if (!failing) return const SizedBox.shrink();
    final (label, description) = composer.localDraftFailed
        ? (context.l10n.notSaved, context.l10n.couldnTSaveThisDraftOnThisDevice)
        : (
            context.l10n.deviceOnly,
            composer.draftConflict
                ? '${context.l10n.someoneElseChangedThatFirst} '
                      '${context.l10n.notSavedOnTheSiteKeptOnThisDeviceOnly}'
                : context.l10n.notSavedOnTheSiteKeptOnThisDeviceOnly,
          );

    final tokens = DTokens.of(context);
    final color = tokens.destructive;
    final style = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: color);
    final textScaler = MediaQuery.textScalerOf(context);
    final showLabel =
        textScaler.scale(style?.fontSize ?? DiscourseTypography.xs) *
            (style?.height ?? 1) <=
        ComposerHeader.height;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
      child: Semantics(
        key: const ValueKey('composer-draft-status'),
        container: true,
        liveRegion: true,
        excludeSemantics: true,
        label: description,
        child: DTooltip(
          message: description,
          excludeFromSemantics: true,
          child: SizedBox(
            // Keep failure details reachable even at large text scales.
            width: showLabel ? 20 + textScaler.scale(72) : 14,
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(
                    child: DIcon(
                      DIcons.triangleExclamation,
                      size: 14,
                      color: color,
                    ),
                  ),
                  if (showLabel && constraints.maxWidth >= 40) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
