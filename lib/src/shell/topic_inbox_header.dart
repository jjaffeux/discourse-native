import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../models/bookmark.dart';
import '../models/content_route.dart';
import '../models/post.dart';
import '../models/topic.dart';
import '../plugin_api/plugin_registry.dart';
import '../plugin_api/site_plugin_api.dart';
import '../theme/app_theme.dart';
import 'avatar_image.dart';
import 'category_icon.dart';
import 'content_reading_lane.dart';
import 'forum_theme_surfaces.dart';
import 'message_archive_button.dart';
import 'name_policy_builder.dart';
import 'open_link.dart';
import 'relative_time.dart';
import 'shell_controller.dart';
import 'shell_metrics.dart';
import 'shell_scope.dart';
import 'site_url.dart';
import 'skeleton_fill.dart';
import 'topic_actions.dart';
import 'topic_category_picker.dart';
import 'topic_compact_head.dart';
import 'topic_corner_controls.dart';
import 'topic_header_tags.dart';
import 'topic_recipients_button.dart';
import 'topic_skeleton.dart';
import 'topic_title.dart';

/// The states Discourse marks before a topic's title, declared in the order
/// they are drawn.
enum _TopicStatus {
  deleted(DIcons.trashCan),
  closed(DIcons.lock),
  archived(DNativeIcons.boxArchive),
  unlisted(DIcons.farEyeSlash),
  pinned(DIcons.thumbtack);

  const _TopicStatus(this.icon);

  final DIconData icon;

  String label(BuildContext context) => switch (this) {
    deleted => context.l10n.deleted,
    closed => context.l10n.closed,
    archived => context.l10n.archived,
    unlisted => context.l10n.unlisted,
    pinned => context.l10n.pinned,
  };
}

/// Topic title, actions and taxonomy floating above the post viewport.
/// [bodyBuilder] inserts the header spacer into the virtualized post list.
class TopicInboxHeader extends StatelessWidget {
  const TopicInboxHeader({
    super.key,
    required this.title,
    required this.siteUrl,
    required this.canReturnToSidebar,
    required this.keepTopicListOpen,
    required this.registry,
    this.route,
    this.topic,
    this.preview,
    this.loading = false,
    this.bodyBuilder,
    this.headerControls,
    this.headerSuppressed,
  });

  /// Null while loading a topic whose title no route or list row supplied.
  final String? title;
  final String? siteUrl;
  final bool canReturnToSidebar;
  final bool keepTopicListOpen;
  final PluginRegistry registry;
  final ContentRoute? route;
  final TopicDetail? topic;

  /// The cached list row supplying the bar's initial title state and taxonomy.
  ///
  /// Permission-dependent controls and activity retain their placeholders.
  final Topic? preview;

  /// Reserves the loaded header's rows with placeholders until [topic] arrives.
  final bool loading;
  final Widget Function(DPageHeaderGeometry header)? bodyBuilder;
  final Widget? headerControls;
  final ValueListenable<bool>? headerSuppressed;

  @override
  Widget build(BuildContext context) {
    final topic = this.topic;
    final siteUrl = this.siteUrl;
    final hasTopic = topic != null && siteUrl != null;
    final placeholders = loading && !hasTopic;
    final preview = this.preview;
    List<Widget> rows({DHeaderMorphPart? part}) {
      final Widget? taxonomy = hasTopic
          ? _TopicHeaderTaxonomy(
              siteUrl: siteUrl,
              topic: topic,
              keepTopicListOpen: keepTopicListOpen,
              registry: registry,
              part: part,
            )
          : placeholders &&
                !(preview != null &&
                    preview.privateMessage &&
                    preview.tags.isEmpty)
          ? _TopicHeaderTaxonomyPlaceholder(
              categories: preview?.privateMessage != true,
            )
          : null;
      return [
        _TopicHeaderToolbar(header: this, part: part),
        if (taxonomy != null)
          _TopicHeaderReadingLane(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: DReferenceTextScale(child: taxonomy),
            ),
          ),
      ];
    }

    final bodyBuilder = this.bodyBuilder;
    if (bodyBuilder == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows(),
      );
    }
    final shell = ShellScope.read(context);
    final mobile = shell.mobileNavigationEnabled;
    final tab = ShellScope.tabOf(context);
    final route = this.route ?? tab.currentContent;
    final topicId = topic?.id ?? route?.topicId ?? preview?.id;
    final hasPreviewTaxonomy =
        preview != null &&
        (preview.privateMessage ||
            preview.categoryId != null ||
            preview.tags.isNotEmpty);
    return DPageSurface.scrollable(
      titleText: !loading || topic != null || hasPreviewTaxonomy ? title : null,
      headerSuppressed: headerSuppressed,
      hideHeaderOnScroll: true,
      framed: false,
      // A phone reader sits on its sheet's panel fill.
      scrollBackdrop: mobile ? ForumWindowBackground.panelColor(context) : null,
      identity: (siteUrl, topicId),
      // The mockups draw every topic header control flat in either material.
      header: _morphHeader(context, rows: rows),
      compactHeader: mobile || siteUrl == null ? null : _compactHeader(siteUrl),
      // Restoration and programmatic jumps leave the layout alone until the
      // reader's own first scroll.
      initialCompactHeader: false,
      fadeHeaderOnScroll: mobile,
      titleLeading: _barStatus(),
      titleMetadata: _barMetadata(context),
      headerControls: mobile ? null : headerControls,
      bodyBuilder: (_, header) => bodyBuilder(header),
    );
  }

  /// The categories the topic sits under, ending with the one it is in.
  List<TopicCategory> _categoryPath(BuildContext context, String site) {
    final privateMessage =
        topic?.privateMessage ?? preview?.privateMessage ?? false;
    final shell = ShellScope.read(context);
    final path = <TopicCategory>[];
    var category = privateMessage
        ? null
        : shell.categoryFor(
            topic != null ? topic!.categoryId : preview?.categoryId,
            siteUrl: site,
          );
    while (category != null) {
      path.insert(0, category);
      category = shell.categoryFor(category.parentCategoryId, siteUrl: site);
    }
    return path;
  }

  Widget? _barMetadata(BuildContext context) {
    final detail = topic;
    final site = siteUrl;
    if (site == null) return null;
    final categoryId = detail != null ? detail.categoryId : preview?.categoryId;
    final tags = detail?.tags ?? preview?.tags ?? const <TopicTag>[];
    final privateMessage =
        detail?.privateMessage ?? preview?.privateMessage ?? false;
    final recipients = detail != null && privateMessage
        ? TopicRecipientsButton.label(detail)
        : '';
    if ((privateMessage || categoryId == null) &&
        tags.isEmpty &&
        recipients.isEmpty) {
      return null;
    }
    final path = _categoryPath(context, site);
    return Text.rich(
      key: const ValueKey('topic-bar-metadata'),
      TextSpan(
        children: [
          if (recipients.isNotEmpty) ...[
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsetsDirectional.only(end: 5),
                child: DIcon(DIcons.users, size: 9),
              ),
            ),
            TextSpan(text: recipients),
          ],
          for (final (index, step) in path.indexed) ...[
            if (index > 0) ...[
              const WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: DIcon(DIcons.chevronRight, size: 9),
                ),
              ),
            ],
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 5),
                child: CategoryIcon(
                  category: step,
                  siteUrl: site,
                  squareSize: 9,
                  size: 9,
                ),
              ),
            ),
            TextSpan(text: step.name),
          ],
          for (final (index, tag) in tags.indexed) ...[
            if (path.isNotEmpty || recipients.isNotEmpty || index > 0)
              const WidgetSpan(child: SizedBox(width: 6)),
            TextSpan(text: '#${tag.name}'),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// The cached row answers until the topic loads, so a marked title does not
  /// shift sideways when the topic arrives.
  Iterable<_TopicStatus> get _statuses {
    final detail = topic;
    final row = preview;
    return _TopicStatus.values.where(
      (status) => switch (status) {
        _TopicStatus.deleted =>
          (detail == null ? row?.deletedAt : detail.deletedAt) != null,
        _TopicStatus.closed => detail?.closed ?? row?.closed ?? false,
        _TopicStatus.archived => detail?.archived ?? row?.archived ?? false,
        _TopicStatus.unlisted => !(detail?.visible ?? row?.visible ?? true),
        _TopicStatus.pinned => detail?.pinned ?? row?.pinned ?? false,
      },
    );
  }

  Widget? _barStatus() {
    final statuses = _statuses;
    return statuses.isEmpty
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              for (final status in statuses) DIcon(status.icon, size: 13),
            ],
          );
  }

  Widget _morphHeader(
    BuildContext context, {
    required List<Widget> Function({DHeaderMorphPart? part}) rows,
  }) {
    if (!ShellScope.read(context).mobileNavigationEnabled) {
      return DHeaderMorph(
        key: const ValueKey('topic-header-morph'),
        compact: false,
        builder: (context, _, part) => Column(children: rows(part: part)),
      );
    }
    final phoneRows = rows();
    return DHeaderMorph(
      key: const ValueKey('topic-header-morph'),
      compact: false,
      builder: (context, _, part) => Column(
        children: [
          part('title', phoneRows.first),
          if (phoneRows.length > 1) part('meta', phoneRows[1]),
          if (headerControls != null)
            part(
              'controls',
              SizedBox(width: double.infinity, child: headerControls!),
            ),
        ],
      ),
    );
  }

  /// Shares the full head's key, so the two are one morph's two layouts.
  Widget _compactHeader(String siteUrl) {
    final detail = topic;
    return DHeaderMorph(
      key: const ValueKey('topic-header-morph'),
      compact: true,
      builder: (context, _, part) => TopicCompactHead(
        key: const ValueKey('topic-compact-head'),
        title: title,
        siteUrl: siteUrl,
        part: part,
        status: [
          for (final status in _statuses)
            (icon: status.icon, label: status.label(context)),
        ],
        path: _categoryPath(context, siteUrl),
        tags: detail?.tags ?? preview?.tags ?? const <TopicTag>[],
        tools: detail == null
            ? null
            : _TopicHeaderTaxonomy(
                siteUrl: siteUrl,
                topic: detail,
                keepTopicListOpen: keepTopicListOpen,
                registry: registry,
                showTaxonomy: false,
              ),
      ),
    );
  }
}

/// The taxonomy and actions share the mockup's compact control height.
double _taxonomyRowHeight(BuildContext context) => DControlStyle.scaledHeight(
  DControlSize.filter,
  MediaQuery.textScalerOf(context),
  context: context,
);

class _TopicHeaderTaxonomyPlaceholder extends StatelessWidget {
  const _TopicHeaderTaxonomyPlaceholder({required this.categories});

  final bool categories;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(DTokens.of(context).controlRadius);
    final height = DControlStyle.scaledHeight(
      DControlSize.filter,
      MediaQuery.textScalerOf(context),
      context: context,
    );
    Widget chip(double width) => Flexible(
      child: DSkeleton(width: width, height: height, borderRadius: radius),
    );
    return ConstrainedBox(
      key: const ValueKey('topic-header-taxonomy-placeholder'),
      constraints: BoxConstraints(
        minHeight: ShellScope.read(context).mobileNavigationEnabled
            ? height
            : _taxonomyRowHeight(context),
      ),
      child: TopicSkeletonReveal(
        child: DSkeletonRegion(
          semanticsLabel: context.l10n.loadingTopicDetails,
          liveRegion: false,
          color: skeletonFill(context),
          child: Row(
            spacing: DSpacing.sm,
            children: [
              if (categories) ...[chip(112), chip(88)],
              chip(104),
              if (!ShellScope.read(context).mobileNavigationEnabled)
                const TopicStatusButtonPlaceholder(
                  variant: DButtonVariant.tool,
                  size: DButtonSize.filter,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Placeholder rows for [TopicActivitySummary]: its avatar row, and its
/// statistics estimated from the cached list [row] so they wrap alike.
class TopicActivityPlaceholder extends StatelessWidget {
  const TopicActivityPlaceholder({super.key, this.row});

  final Topic? row;

  @override
  Widget build(BuildContext context) {
    final row = this.row;
    return TopicSkeletonReveal(
      child: DSkeletonRegion(
        key: const ValueKey('topic-header-activity-placeholder'),
        semanticsLabel: context.l10n.loadingTopicActivity,
        liveRegion: false,
        color: skeletonFill(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const DAvatarGroup(
              size: DAvatarSize.sm,
              children: [
                DAvatar(
                  size: DAvatarSize.sm,
                  border: false,
                  decorative: true,
                  child: DSkeleton(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _TopicActivityStats(
              replies: row?.replyCount ?? 0,
              views: row?.views ?? 0,
              likes: row?.likeCount ?? 0,
              links: 0,
              readMinutes: math.max(
                1,
                ((row?.postsCount ?? 0) * 4 / 60).ceil(),
              ),
              lastActivity: row?.bumpedAt,
              placeholder: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicHeaderReadingLane extends StatelessWidget {
  const _TopicHeaderReadingLane({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ContentReadingLaneBox(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class _TopicHeaderToolbar extends StatelessWidget {
  const _TopicHeaderToolbar({required this.header, required this.part});

  final TopicInboxHeader header;
  final DHeaderMorphPart? part;

  @override
  Widget build(BuildContext context) {
    final title = _TopicHeaderTitle(header: header);
    // Only the padding follows the panel's width.
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!ShellScope.read(context).mobileNavigationEnabled)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TopicCloseButton(
              canReturnToSidebar: header.canReturnToSidebar,
              backToList: !header.keepTopicListOpen,
            ),
          ),
        part?.call(
              'title',
              title,
              fontSize: Theme.of(context).textTheme.headlineSmall?.fontSize,
            ) ??
            title,
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final lane = ContentReadingLane.geometryFor(
          context,
          availableWidth: constraints.maxWidth,
        );
        return ConstrainedBox(
          key: const ValueKey('topic-content-header'),
          constraints: const BoxConstraints(minHeight: readerHeaderHeight),
          child: Padding(
            padding: lane.padding.add(
              const EdgeInsetsDirectional.only(start: 16, end: 16, top: 16),
            ),
            child: content,
          ),
        );
      },
    );
  }
}

class _TopicHeaderTitle extends StatelessWidget {
  const _TopicHeaderTitle({required this.header});
  final TopicInboxHeader header;

  @override
  Widget build(BuildContext context) {
    final topic = header.topic;
    final siteUrl = header.siteUrl;
    final style = Theme.of(context).textTheme.headlineSmall;
    final lineHeight =
        MediaQuery.textScalerOf(
          context,
        ).scale(style?.fontSize ?? DiscourseTypography.lg) *
        (style?.height ?? DiscourseTypography.lineHeightLarge);
    final known = header.title;
    final Widget title;
    if (known == null && header.loading) {
      title = SizedBox(
        key: const ValueKey('topic-header-title-placeholder'),
        height: lineHeight,
        child: FractionallySizedBox(
          widthFactor: .56,
          alignment: AlignmentDirectional.centerStart,
          child: Center(
            child: TopicSkeletonReveal(
              child: DSkeletonRegion(
                semanticsLabel: context.l10n.loadingTopicTitle,
                liveRegion: false,
                color: skeletonFill(context),
                child: DSkeleton(height: lineHeight * .6),
              ),
            ),
          ),
        ),
      );
    } else if (topic?.canEdit == true && siteUrl != null) {
      title = InlineTopicTitleEditor(
        key: ValueKey(('topic-header-title', siteUrl, topic!.id)),
        title: topic.title,
        localizedTitle: topic.localizedTitle,
        siteUrl: siteUrl,
        style: style,
        maxLines: 3,
        onSave: (value, {required originalTitle}) =>
            ShellScope.read(context).saveTopicTitle(
              siteUrl: siteUrl,
              topicId: topic.id,
              title: value,
              originalTitle: originalTitle,
            ),
      );
    } else {
      final value = known ?? context.l10n.topic;
      final text = siteUrl == null
          ? Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: style,
            )
          : TopicTitle(
              value,
              key: const ValueKey('topic-header-compact-title'),
              siteUrl: siteUrl,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: style,
            );
      // The title text already names the topic in full, even when clipped.
      title = DTooltip(message: value, excludeFromSemantics: true, child: text);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: DSpacing.sm,
      children: [
        for (final status in header._statuses)
          Padding(
            padding: EdgeInsets.only(top: math.max(0, (lineHeight - 17) / 2)),
            child: DTooltip(
              message: status.label(context),
              excludeFromSemantics: true,
              child: DIcon(
                status.icon,
                key: ValueKey('topic-header-${status.name}'),
                size: 17,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                semanticLabel: status.label(context),
              ),
            ),
          ),
        Expanded(child: title),
      ],
    );
  }
}

class TopicCloseButton extends StatelessWidget {
  const TopicCloseButton({
    super.key,
    required this.canReturnToSidebar,
    this.backToList = false,
  });

  final bool canReturnToSidebar;
  final bool backToList;

  @override
  Widget build(BuildContext context) {
    final controller = ShellScope.read(context);
    final tab = ShellScope.tabOf(context);
    final content = tab.topicListContent?.isMessages == true
        ? 'message'
        : 'topic';
    final source = tab.topicListContent;
    final sourceTitle = source?.tabTitle ?? context.l10n.back;
    final label = sourceTitle == 'Latest'
        ? context.l10n.latestTopics
        : sourceTitle;
    return DButton(
      key: const ValueKey('topic-close-reader'),
      icon: const DIcon(DIcons.chevronLeft),
      label: Text(label),
      tooltip: controller.mobileNavigationEnabled
          ? context.l10n.back
          : backToList
          ? context.l10n.backToList((content).toString())
          : context.l10n.collapseTopicinboxheader((content).toString()),
      variant: DButtonVariant.inline,
      density: DButtonDensity.backLink,
      onPressed: () {
        if (tab.topicListContent != null) {
          tab.closeTopicListReader();
        } else {
          tab.handleBack(canReturnToSidebar: canReturnToSidebar);
        }
      },
    );
  }
}

bool _showTopicSubcategory({
  required TopicDetail topic,
  required TopicCategory? category,
  required TopicCategory? parent,
  required Iterable<TopicCategory> categories,
}) {
  final root = parent ?? category;
  return !topic.privateMessage &&
      (parent != null ||
          (root != null &&
              topic.canEdit &&
              categories.any(
                (item) =>
                    item.parentCategoryId == root.id && item.canCreateTopic,
              )));
}

/// Participant identities and topic-wide activity, using server totals.
class TopicActivitySummary extends StatelessWidget {
  const TopicActivitySummary({
    super.key,
    required this.siteUrl,
    required this.topic,
  });
  final String siteUrl;
  final TopicDetail topic;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Topic?>(
    valueListenable: ShellScope.read(context).topicRef(siteUrl, topic.id),
    builder: (context, row, _) {
      final participants = topic.participants.take(4).toList();
      final previewAvatars = participants.isEmpty
          ? row?.posterAvatars.take(4).toList() ?? const <String>[]
          : const <String>[];
      final wordsPerMinute = ShellScope.read(
        context,
      ).siteConfigFor(siteUrl).readTimeWordCount;
      final readMinutes = math
          .max(topic.wordCount / wordsPerMinute, topic.postsCount * 4 / 60)
          .ceil();
      return Column(
        key: const ValueKey('topic-header-activity'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (participants.isNotEmpty || previewAvatars.isNotEmpty) ...[
            NamePolicyBuilder(
              siteUrl: siteUrl,
              builder: (context, policy) => DAvatarGroup(
                size: DAvatarSize.sm,
                children: [
                  for (final url in previewAvatars)
                    DAvatar(
                      child: AvatarImage(
                        url: url,
                        size: DAvatarSize.sm.dimension,
                        fallback: const DAvatarFallback(child: Text('?')),
                      ),
                    ),
                  for (final participant in participants)
                    DTooltip(
                      message: policy.person(
                        username: participant.username,
                        name: participant.name,
                      ),
                      child: DAvatar(
                        semanticLabel: policy.person(
                          username: participant.username,
                          name: participant.name,
                        ),
                        child: AvatarImage(
                          url: participant.avatarUrl,
                          size: DAvatarSize.sm.dimension,
                          fallback: DAvatarFallback(
                            child: Text(
                              participant.username.isEmpty
                                  ? '?'
                                  : participant.username.characters.first
                                        .toUpperCase(),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          _TopicActivityStats(
            replies: topic.replyCount,
            views: topic.views,
            likes: topic.likeCount,
            links: topic.links.length,
            readMinutes: readMinutes,
            lastActivity: row?.bumpedAt,
          ),
        ],
      );
    },
  );
}

/// The statistics line of [TopicActivitySummary]. As a [placeholder], each
/// statistic keeps its text's width but draws a bar instead, so a placeholder
/// built from estimates wraps where the loaded line will.
class _TopicActivityStats extends StatelessWidget {
  const _TopicActivityStats({
    required this.replies,
    required this.views,
    required this.likes,
    required this.links,
    required this.readMinutes,
    required this.lastActivity,
    this.placeholder = false,
  });

  final int replies;
  final int views;
  final int likes;
  final int links;
  final int readMinutes;
  final DateTime? lastActivity;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget stat(int value, String label) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$value',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' $label'),
        ],
      ),
      style: style,
    );
    final stats = <Widget>[
      stat(replies, replies == 1 ? 'reply' : 'replies'),
      stat(views, views == 1 ? 'view' : 'views'),
      stat(likes, likes == 1 ? 'like' : 'likes'),
      stat(links, links == 1 ? 'link' : 'links'),
      if (readMinutes > 0) stat(readMinutes, context.l10n.minRead),
      if (lastActivity case final activity?)
        RelativeTimeBuilder(
          when: activity,
          builder: (context, age) => Text(switch (age) {
            'now' => context.l10n.lastActivityJustNow,
            _ => context.l10n.lastActivityAgo((age).toString()),
          }, style: style),
        ),
    ];
    Widget reserve(Widget child) => placeholder
        ? Stack(
            children: [
              Opacity(opacity: 0, child: child),
              const Positioned.fill(child: Center(child: DSkeleton(height: 9))),
            ],
          )
        : child;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < stats.length; i++)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i > 0) ...[
                Opacity(
                  opacity: placeholder ? 0 : 1,
                  child: Text('·', style: style),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(child: reserve(stats[i])),
            ],
          ),
      ],
    );
  }
}

class _TopicHeaderTaxonomy extends StatelessWidget {
  const _TopicHeaderTaxonomy({
    required this.siteUrl,
    required this.topic,
    required this.keepTopicListOpen,
    required this.registry,
    this.showTaxonomy = true,
    this.floating = false,
    this.part,
  });
  final String siteUrl;
  final TopicDetail topic;
  final bool keepTopicListOpen;
  final PluginRegistry registry;
  final bool showTaxonomy;
  final bool floating;
  final DHeaderMorphPart? part;

  @override
  Widget build(
    BuildContext context,
  ) => ForumTabSelector<({Object presentation, int navigationRevision})>(
    select: (controller, tab) => (
      presentation: controller.presentationTokenFor(siteUrl),
      navigationRevision: tab.topicNavigationRevision,
    ),
    builder: (context, state, _) {
      final shell = ShellScope.read(context);
      final mobile = shell.mobileNavigationEnabled;
      Widget head(BuildContext context) {
        final instance = shell.instanceFor(siteUrl);
        final sections = registry.topicProperties(context, siteUrl, topic);
        final toolDensity = floating
            ? DButtonDensity.mobileDockAction
            : DButtonDensity.standard;
        bool gathered(TopicPropertySection section) =>
            mobile && section.actions.isNotEmpty;
        final headerSections = sections.where((section) => !gathered(section));
        final groupedTools = <Widget>[
          if (instance?.user != null)
            TopicBookmarkButton(
              siteUrl: siteUrl,
              topic: topic,
              busy: shell.bookmarkWriteInFlight(
                siteUrl: siteUrl,
                topicId: topic.id,
                targetType: BookmarkTargetType.topic,
                targetId: topic.id,
              ),
              variant: DButtonVariant.tool,
              size: DButtonSize.filter,
              density: toolDensity,
              buttonKey: const ValueKey('topic-header-bookmark-button'),
            ),
          if (instance?.isConnected == true)
            TopicNotificationLevelButton(
              siteUrl: siteUrl,
              topic: topic,
              variant: DButtonVariant.tool,
              size: DButtonSize.filter,
              density: toolDensity,
              buttonKey: const ValueKey('topic-header-notification-button'),
            ),
          for (final section in headerSections)
            _TopicPropertyPopover(
              key: ValueKey(('topic-header-property', section.label)),
              siteUrl: siteUrl,
              topicId: topic.id,
              section: section,
              registry: registry,
              compact: true,
              floating: floating,
              navigationRevision: state.navigationRevision,
            ),
        ];
        final toolChildren = <Widget>[
          if (groupedTools.isNotEmpty)
            floating
                ? DButtonGroup.quiet(
                    semanticLabel: context.l10n.topicActionsMenu,
                    backgroundColor: TopicCornerControls.toolFillOf(context),
                    children: groupedTools,
                  )
                : DButtonGroup.tool(
                    semanticLabel: context.l10n.topicActionsMenu,
                    children: groupedTools,
                  ),
          if (mobile &&
              topic.privateMessage &&
              instance?.isConnected == true &&
              instance?.user?.canSendPrivateMessages == true)
            DButtonGroup(
              children: [
                MessageArchiveButton(
                  siteUrl: siteUrl,
                  topic: topic,
                  compact: true,
                ),
              ],
            ),
          if (mobile)
            TopicActionsButton(
              floating: floating,
              siteUrl: siteUrl,
              topic: topic,
              topicFlags: shell.availableTopicFlagTypes(siteUrl, topic),
              sectionActions: [
                for (final section in sections)
                  if (gathered(section)) section.actions,
              ],
            )
          else
            DButtonGroup(
              children: [
                TopicStatusButton(
                  siteUrl: siteUrl,
                  topic: topic,
                  topicFlags: shell.availableTopicFlagTypes(siteUrl, topic),
                  variant: DButtonVariant.tool,
                  size: floating ? DButtonSize.floating : DButtonSize.filter,
                ),
              ],
            ),
        ];
        // Drawn in to its bar, the head's tools may take a second line at the
        // largest text sizes rather than leave the screen.
        if (!showTaxonomy) {
          return DControlWrap(
            key: const ValueKey('topic-header-tools'),
            spacing: DSpacing.sm,
            runSpacing: DSpacing.sm,
            children: toolChildren,
          );
        }
        final tools = Row(
          key: const ValueKey('topic-header-tools'),
          mainAxisSize: MainAxisSize.min,
          spacing: DSpacing.sm,
          children: toolChildren,
        );
        return ConstrainedBox(
          key: const ValueKey('topic-header-taxonomy'),
          constraints: BoxConstraints(minHeight: _taxonomyRowHeight(context)),
          child: TopicHeaderTags(
            key: const ValueKey('topic-header-tags'),
            siteUrl: siteUrl,
            topic: topic,
            editOnTap: mobile,
            path: _path(context, shell),
            tools: mobile ? null : tools,
            part: mobile ? null : part,
            onTagNavigate: (tag, {newTab = false, panel}) => shell.openTopicTag(
              tag,
              siteUrl: siteUrl,
              privateMessage: topic.privateMessage,
              newTab: newTab,
              panel: panel,
            ),
          ),
        );
      }

      final rebuildOn = registry.topicPropertiesRebuildOn(
        context,
        siteUrl,
        topic,
      );
      return rebuildOn == null
          ? head(context)
          : ListenableBuilder(
              listenable: rebuildOn,
              builder: (context, _) => head(context),
            );
    },
  );

  /// The categories the topic sits under, then the one it is in. A topic that
  /// could be moved into a subcategory offers one after its own category,
  /// which stays when the line is short. A message has no category; who it is
  /// between stands in its place.
  List<DHeaderStep> _path(BuildContext context, ShellController shell) {
    if (topic.privateMessage) {
      final recipients = TopicRecipientsButton.label(topic);
      if (recipients.isEmpty) return const [];
      return [
        DHeaderStep(
          label: recipients,
          child: TopicRecipientsButton(siteUrl: siteUrl, topic: topic),
        ),
      ];
    }
    final category = shell.categoryFor(topic.categoryId, siteUrl: siteUrl);
    final parent = shell.categoryFor(
      category?.parentCategoryId,
      siteUrl: siteUrl,
    );
    final root = parent ?? category;
    final hasSubcategory = _showTopicSubcategory(
      topic: topic,
      category: category,
      parent: parent,
      categories: shell.filterCategoriesFor(siteUrl),
    );
    final rootStep = DHeaderStep(
      label: root?.name ?? context.l10n.categoryTopicinboxheader,
      marked: root != null,
      own: parent == null,
      child: _TopicCategoryControl(
        key: const ValueKey('topic-header-parent-category'),
        siteUrl: siteUrl,
        topic: topic,
        category: root,
        subcategory: false,
        keepTopicListOpen: keepTopicListOpen,
        showBrowseButton: false,
      ),
    );
    if (!hasSubcategory) return [rootStep];
    final subStep = DHeaderStep(
      label: parent == null ? context.l10n.subcategory : category!.name,
      marked: parent != null,
      own: parent != null,
      child: _TopicCategoryControl(
        key: const ValueKey('topic-header-category'),
        siteUrl: siteUrl,
        topic: topic,
        category: parent == null ? null : category,
        subcategory: true,
        parentCategoryId: root?.id,
        keepTopicListOpen: keepTopicListOpen,
        showBrowseButton: false,
      ),
    );
    return [rootStep, subStep];
  }
}

class _TopicCategoryControl extends StatelessWidget {
  const _TopicCategoryControl({
    super.key,
    required this.siteUrl,
    required this.topic,
    required this.category,
    required this.subcategory,
    required this.keepTopicListOpen,
    this.parentCategoryId,
    this.showBrowseButton = true,
  });

  final String siteUrl;
  final TopicDetail topic;
  final TopicCategory? category;
  final bool subcategory;
  final int? parentCategoryId;
  final bool keepTopicListOpen;
  final bool showBrowseButton;

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.read(context);
    final value = category;
    final uncategorized = shell.siteConfigFor(siteUrl).allowUncategorizedTopics
        ? shell
              .filterCategoriesFor(siteUrl)
              .where((item) => item.isUncategorized)
              .firstOrNull
        : null;
    return TopicCategoryMenuAnchor(
      siteUrl: siteUrl,
      topicId: topic.id,
      categoryId: topic.categoryId,
      selectedCategoryId: value?.id,
      enabled: topic.canEdit,
      rootOnly: !subcategory,
      parentCategoryId: subcategory ? parentCategoryId : null,
      removeCategoryId: subcategory ? parentCategoryId : uncategorized?.id,
      removeLabel: subcategory
          ? context.l10n.removeSubcategory
          : context.l10n.moveToUncategorized,
      builder: (context, edit, saving, trigger) {
        final browse = value == null
            ? null
            : () => shell.browseTopicCategory(
                value,
                keepTopicOpen: keepTopicListOpen,
              );
        final browseOnly = !showBrowseButton && !topic.canEdit;
        final chip = _CategoryChip(
          category: value,
          siteUrl: siteUrl,
          label:
              value?.name ??
              (subcategory
                  ? context.l10n.subcategory
                  : context.l10n.categoryTopicinboxheader),
          edit: browseOnly ? browse : edit,
          primaryIsLink: browseOnly,
          contextOnly: value != null && value.id != topic.categoryId,
          saving: saving,
          focusNode: trigger.focusNode,
          expanded: trigger.open,
          editLabel: browseOnly
              ? context.l10n.browseTopicinboxheader((value?.name).toString())
              : subcategory
              ? context.l10n.editTopicSubcategory
              : context.l10n.editTopicCategory,
          navigate: showBrowseButton ? browse : null,
        );
        return browseOnly && value != null
            ? LinkTarget(
                url: resolveSiteRootPath(siteUrl, '/c/${value.id}'),
                title: value.name,
                siteUrl: siteUrl,
                child: chip,
              )
            : chip;
      },
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.category,
    required this.siteUrl,
    required this.label,
    required this.editLabel,
    required this.edit,
    required this.navigate,
    required this.saving,
    required this.focusNode,
    required this.expanded,
    this.primaryIsLink = false,
    this.contextOnly = false,
  });
  final TopicCategory? category;
  final String siteUrl;
  final String label;
  final String editLabel;
  final VoidCallback? edit;
  final VoidCallback? navigate;
  final bool saving;
  final FocusNode focusNode;
  final bool expanded;
  final bool primaryIsLink;
  final bool contextOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = category == null
        ? theme.colorScheme.onSurfaceVariant
        : Color(category!.colorValue);
    final tokens = DTokens.of(context);
    final surface = category == null
        ? tokens.quietControlSurface()
        : tokens.categoryControlSurface(color);
    // Flat and round as the head's other tools: only the category a topic is
    // in is filled; the ones it sits under are context, and read as such.
    final fill = contextOnly ? Colors.transparent : surface.background;
    final hover = surface.hover;
    final foreground = contextOnly
        ? tokens.mutedForeground
        : surface.foreground;
    return IntrinsicWidth(
      child: DButtonGroup(
        semanticLabel: label,
        mainAxisSize: MainAxisSize.max,
        children: [
          DButtonGroupExpanded(
            child: DButton(
              onPressed: edit,
              focusNode: focusNode,
              expanded: expanded,
              hasPopup: !primaryIsLink && edit != null,
              isLink: primaryIsLink,
              tooltip: edit == null ? label : editLabel,
              semanticLabel: edit == null ? label : '$editLabel: $label',
              variant: DButtonVariant.tool,
              size: DButtonSize.filter,
              backgroundColor: fill,
              foregroundColor: foreground,
              interactiveBackgroundColor: hover,
              loading: saving,
              loadingSemanticLabel: context.l10n.savingCategory,
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (category != null)
                    CategoryIcon(
                      category: category!,
                      siteUrl: siteUrl,
                      squareSize: 10,
                      size: DControlStyle.iconDimension(
                        DControlSize.filter,
                        context: context,
                      ),
                    ),
                  // The gap shrinks with the name, so a chip squeezed to its
                  // mark still holds the mark.
                  Flexible(
                    child: Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: category == null ? 0 : DSpacing.controlGap,
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (navigate != null)
            LinkTarget(
              url: resolveSiteRootPath(siteUrl, '/c/${category!.id}'),
              title: category!.name,
              siteUrl: siteUrl,
              child: DButton.iconOnly(
                key: ValueKey('topic-header-browse-category-${category!.id}'),
                icon: const DIcon(DIcons.upRightFromSquare),
                tooltip: context.l10n.browseTopicinboxheaderValue(
                  (category!.name).toString(),
                ),
                isLink: true,
                onPressed: navigate,
                variant: DButtonVariant.tool,
                size: DButtonSize.filter,
                backgroundColor: fill,
                foregroundColor: foreground,
                interactiveBackgroundColor: hover,
              ),
            ),
        ],
      ),
    );
  }
}

class _TopicPropertyPopover extends StatefulWidget {
  const _TopicPropertyPopover({
    super.key,
    required this.siteUrl,
    required this.topicId,
    required this.section,
    required this.registry,
    required this.compact,
    required this.floating,
    required this.navigationRevision,
  });

  final String siteUrl;
  final int topicId;
  final TopicPropertySection section;
  final PluginRegistry registry;
  final bool compact;
  final bool floating;
  final int navigationRevision;

  @override
  State<_TopicPropertyPopover> createState() => _TopicPropertyPopoverState();
}

class _TopicPropertyPopoverState extends State<_TopicPropertyPopover> {
  final _controller = DPopoverController();
  Listenable? _propertyRequests;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final requests = ShellScope.read(context).topicPropertyRequests;
    if (!identical(requests, _propertyRequests)) {
      _propertyRequests?.removeListener(_openRequestedProperty);
      _propertyRequests = requests..addListener(_openRequestedProperty);
    }
  }

  void _openRequestedProperty() {
    final tab = ShellScope.tabOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!tab.isCurrent ||
          tab.siteUrl != widget.siteUrl ||
          tab.currentContent?.topicId != widget.topicId ||
          tab.topicNavigationRevision != widget.navigationRevision) {
        return;
      }
      if (!ShellScope.read(context).consumeTopicProperty(
        widget.siteUrl,
        widget.topicId,
        widget.section.label,
      )) {
        return;
      }
      _controller.open();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(_TopicPropertyPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.siteUrl != widget.siteUrl ||
        oldWidget.topicId != widget.topicId ||
        oldWidget.navigationRevision != widget.navigationRevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.close();
      });
    }
  }

  Widget _trigger(
    BuildContext context,
    VoidCallback showDetails, {
    FocusNode? focusNode,
    bool expanded = false,
  }) {
    final section = widget.section;
    final floating = ShellScope.read(context).mobileNavigationEnabled;
    if (widget.compact) {
      final action = section.compactAction;
      final onSelected = action?.onSelected;
      final icon = action?.icon ?? const DIcon(DIcons.ellipsis);
      return DButton.iconOnly(
        key: action?.key,
        icon: widget.floating
            ? IconTheme.merge(data: const IconThemeData(size: 15), child: icon)
            : icon,
        tooltip: action?.label ?? section.label,
        size: DButtonSize.filter,
        density: widget.floating
            ? DButtonDensity.mobileDockAction
            : DButtonDensity.standard,
        variant: DButtonVariant.tool,
        hasPopup: onSelected == null,
        expanded: onSelected == null && expanded,
        focusNode: focusNode,
        onPressed: onSelected == null ? showDetails : () => onSelected(context),
      );
    }
    return section.header?.call(context, showDetails) ??
        DButton(
          label: Text(section.label),
          size: floating ? DButtonSize.floating : DButtonSize.filter,
          backgroundColor: floating ? DTokens.of(context).wellFill : null,
          hasPopup: true,
          expanded: expanded,
          focusNode: focusNode,
          onPressed: showDetails,
        );
  }

  @override
  Widget build(BuildContext context) {
    return DPopover(
      controller: _controller,
      sheetOnMobile: true,
      mobileSheetVariant: DSheetVariant.adaptiveMenu,
      content: DPopoverContent(
        width: 252,
        padding: EdgeInsets.zero,
        semanticLabel: widget.section.label,
        align: DPopoverAlign.end,
        child: _TopicPropertyDetails(
          siteUrl: widget.siteUrl,
          topicId: widget.topicId,
          label: widget.section.label,
          registry: widget.registry,
          navigationRevision: widget.navigationRevision,
          onDismiss: _controller.close,
        ),
      ),
      child: DPopoverTrigger(
        builder: (context, trigger) {
          // Queue after DPopover has scheduled its initial state sync.
          _openRequestedProperty();
          return _trigger(
            context,
            trigger.toggle,
            focusNode: trigger.focusNode,
            expanded: trigger.open,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _propertyRequests?.removeListener(_openRequestedProperty);
    _controller.dispose();
    super.dispose();
  }
}

class _TopicPropertyDetails extends StatelessWidget {
  const _TopicPropertyDetails({
    required this.siteUrl,
    required this.topicId,
    required this.label,
    required this.registry,
    required this.navigationRevision,
    required this.onDismiss,
  });
  final String siteUrl;
  final int topicId;
  final String label;
  final PluginRegistry registry;
  final int navigationRevision;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => ForumTabSelector<(String?, int?, int)>(
    select: (shell, tab) => (
      tab.isCurrent ? tab.siteUrl : null,
      tab.currentContent?.topicId,
      tab.topicNavigationRevision,
    ),
    builder: (context, navigation, _) {
      if (navigation != (siteUrl, topicId, navigationRevision)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          final tab = ShellScope.tabOf(context);
          final current = (
            tab.isCurrent ? tab.siteUrl : null,
            tab.currentContent?.topicId,
            tab.topicNavigationRevision,
          );
          if (current != (siteUrl, topicId, navigationRevision)) {
            onDismiss();
          }
        });
      }
      return ValueListenableBuilder<TopicDetail?>(
        valueListenable: ShellScope.read(
          context,
        ).store.ref<TopicDetail>(siteUrl, topicId),
        builder: (context, topic, _) {
          if (topic == null) return const SizedBox.shrink();
          Widget details() {
            final section = registry
                .topicProperties(context, siteUrl, topic)
                .where((section) => section.label == label)
                .firstOrNull;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: section?.values ?? [Text(context.l10n.none)],
              ),
            );
          }

          final rebuildOn = registry.topicPropertiesRebuildOn(
            context,
            siteUrl,
            topic,
          );
          return rebuildOn == null
              ? details()
              : ListenableBuilder(
                  listenable: rebuildOn,
                  builder: (_, _) => details(),
                );
        },
      );
    },
  );
}

/// The topic's existing actions gathered beside its floating timeline.
class TopicHeaderTools extends StatelessWidget {
  const TopicHeaderTools({
    super.key,
    required this.siteUrl,
    required this.topic,
    required this.registry,
    this.keepTopicListOpen = false,
  });
  final String siteUrl;
  final TopicDetail topic;
  final PluginRegistry registry;
  final bool keepTopicListOpen;
  @override
  Widget build(BuildContext context) => _TopicHeaderTaxonomy(
    siteUrl: siteUrl,
    topic: topic,
    registry: registry,
    keepTopicListOpen: keepTopicListOpen,
    showTaxonomy: false,
    floating: true,
  );
}
