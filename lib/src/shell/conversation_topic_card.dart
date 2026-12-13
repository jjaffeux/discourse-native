part of 'topic_list_view.dart';

/// A full-width conversation row, shared by every topic source.
class _ConversationTopicCard extends StatefulWidget {
  const _ConversationTopicCard({required this.row});
  final _TopicRowBody row;

  @override
  State<_ConversationTopicCard> createState() => _ConversationTopicCardState();
}

class _ConversationTopicCardState extends State<_ConversationTopicCard> {
  _TopicRowBody get row => widget.row;
  VoidCallback? _releaseHover;
  final _prefetchBounds = GlobalKey();
  _TopicListPrefetch? _prefetch;
  ValueListenable<TickerModeData>? _tickerMode;

  void _stopHover() {
    _releaseHover?.call();
    _releaseHover = null;
  }

  void _hoverChanged(bool hovered) {
    if (_prefetch case final prefetch?) {
      prefetch.hover(this, hovered);
      return;
    }
    _stopHover();
    if (hovered && _tickerMode!.value.enabled) {
      _releaseHover = ShellScope.maybeRead(
        context,
      )?.hoverTopic(row.siteUrl, row.topic);
    }
  }

  @override
  void didUpdateWidget(_ConversationTopicCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shell = ShellScope.maybeRead(context);
    final previousPost = _topicRowOpeningPost(
      shell,
      oldWidget.row.siteUrl,
      oldWidget.row.topic,
    );
    if (oldWidget.row.siteUrl != row.siteUrl ||
        oldWidget.row.topic.id != row.topic.id ||
        previousPost != _topicRowOpeningPost(shell, row.siteUrl, row.topic)) {
      _stopHover();
      _prefetch?.invalidate((
        oldWidget.row.siteUrl,
        oldWidget.row.topic.id,
        previousPost,
      ));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final prefetch = context
        .findAncestorStateOfType<_TopicListViewState>()
        ?._prefetch;
    if (!identical(prefetch, _prefetch)) {
      _prefetch?.unregister(this);
      _stopHover();
      _prefetch = prefetch;
    }
    _prefetch?.register(this);
    _bindTickerMode();
  }

  @override
  void activate() {
    super.activate();
    _bindTickerMode();
  }

  void _bindTickerMode() {
    final mode = TickerMode.getValuesNotifier(context);
    if (!identical(mode, _tickerMode)) {
      _tickerMode?.removeListener(_tickerModeChanged);
      _tickerMode = mode..addListener(_tickerModeChanged);
    }
    _tickerModeChanged();
  }

  void _tickerModeChanged() {
    if (!_tickerMode!.value.enabled) _stopHover();
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_tickerModeChanged);
    super.dispose();
  }

  @override
  void deactivate() {
    _prefetch?.unregister(this);
    _stopHover();
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    if (context.isTouch && row.match == null) {
      return DReferenceTextScale(child: Builder(builder: _build));
    }
    return _build(context);
  }

  Widget _build(BuildContext context) {
    if (row.compact case final compact?) {
      return _buildCard(context, compact: compact);
    }
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildCard(context, compact: constraints.maxWidth < 600),
    );
  }

  Widget _buildCard(BuildContext context, {required bool compact}) {
    final topic = row.topic;
    final siteUrl = row.siteUrl;
    final shell = ShellScope.maybeRead(context);
    final lease = shell?.lifecycle.capture(siteUrl);
    final registry =
        PluginScope.maybeOf(context)?.registry ?? PluginRegistry.empty;
    final compactMetadata = registry.compactTopicListMetadata(
      context,
      row.siteUrl,
      topic,
      ({String? property}) {
        row.onTap();
        if (property != null) {
          ShellScope.maybeRead(context)?.requestTopicProperty(
            siteUrl: row.siteUrl,
            topicId: topic.id,
            label: property,
          );
        }
      },
    );
    final metadata = registry.topicListMetadata(
      context,
      row.siteUrl,
      topic,
      compact: true,
    );
    final selected = row.selected || KeyboardSelection.isSelectedOf(context);
    final tokens = DTokens.of(context);
    final match = row.match;
    final phone = context.isTouch;
    final leadPoster = phone ? _topicLeadPoster(topic) : null;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
    final excerpt = match == null
        ? (!phone || topic.pinned ? topic.excerpt : null)
        : match.showExcerpt
        ? searchSnippet(match.excerpt, match.query)
        : null;
    final hasExcerpt = excerpt != null && excerpt.isNotEmpty;
    final hasFooter = !phone || row.forum != null || row.hasTaxonomy;
    const avatarSize = 36.0;
    final content = DItemContent(
      spacing: 0,
      alignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: registry.decorateTopicListTitle(
                    context,
                    row.siteUrl,
                    topic,
                    _TopicListTitle(row: row),
                  ),
                ),
              ),
            ),
            _TopicCardStatus(row: row, showTime: !hasFooter),
          ],
        ),
        if (hasExcerpt || hasFooter) SizedBox(height: phone ? 6 : 5),
        if (hasExcerpt) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: SiteEmojiText(
                topicSearchRuns(context, excerpt, match?.query ?? ''),
                resolveUnicode: match != null,
                ellipsisAtWordBoundary: match != null,
                siteUrl: row.siteUrl,
                maxLines: largeText ? null : 2,
                overflow: largeText ? TextOverflow.clip : TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: context.isTouch && match == null
                      ? DiscourseTypography.mobileRowPreview
                      : DiscourseTypography.preview,
                  fontFamily: Theme.of(context).textTheme.bodyLarge?.fontFamily,
                  fontFamilyFallback: Theme.of(
                    context,
                  ).textTheme.bodyLarge?.fontFamilyFallback,
                  color: tokens.mutedForeground,
                  height: DiscourseTypography.lineHeightPreview,
                ),
              ),
            ),
          ),
          if (hasFooter) SizedBox(height: phone ? 12 : 7),
        ],
        if (hasFooter)
          _TopicCardFooter(
            row: row,
            allowSort: !compact && !phone,
            phone: phone,
            measurements: context
                .findAncestorStateOfType<_TopicListViewState>()
                ?._textMeasurements,
          ),
        if (compactMetadata.isNotEmpty) ...[
          const SizedBox(height: 5),
          Wrap(
            spacing: DSpacing.xs,
            runSpacing: DSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: compactMetadata,
          ),
        ],
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 5),
          Wrap(
            spacing: DSpacing.sm,
            runSpacing: DSpacing.xs,
            children: metadata,
          ),
        ],
      ],
    );
    return Padding(
      padding:
          row.outerPadding ??
          EdgeInsets.symmetric(horizontal: selected || topic.closed ? 4 : 16),
      child: LinkTarget(
        key: _prefetchBounds,
        bookmarkUrl: resolveSiteRootPath(row.siteUrl, '/t/${topic.id}'),
        url: resolveSiteRootPath(
          row.siteUrl,
          match?.href ??
              '/t/${topic.slug}/${topic.id}/${_topicRowOpeningPost(shell, row.siteUrl, topic) ?? 1}',
        ),
        title: topic.displayTitle,
        siteUrl: row.siteUrl,
        contextMenuItems: [
          if (!context.isTouch &&
              shell?.instanceFor(siteUrl)?.isConnected == true &&
              (!topic.visited || topic.hasUnseenActivity) &&
              topic.highestPostNumber > 0)
            DContextMenuItem(
              onPressed: () {
                if (lease?.isCurrent != true) return;
                final latest = shell!.store.read<Topic>(siteUrl, topic.id);
                if (latest == null) return;
                unawaited(
                  shell.markTopicRead(
                    siteUrl,
                    topic.id,
                    latest.highestPostNumber,
                    caughtUp: true,
                  ),
                );
              },
              child: Text(context.l10n.markTopicRead),
            ),
        ],
        child: Semantics(
          key: ValueKey('inbox-row-${topic.id}'),
          container: true,
          selected: selected,
          child: DItem(
            key: ValueKey('topic-card-${topic.id}'),
            shape: selected ? DItemShape.standard : DItemShape.fullWidth,
            padding:
                row.contentPadding ??
                EdgeInsets.symmetric(
                  horizontal: selected || topic.closed ? 12 : 0,
                  vertical: phone ? 16 : 12,
                ),
            link: true,
            onPressed: row.onTap,
            onHoverChanged: context.isTouch ? null : _hoverChanged,
            highlightOnInteraction: false,
            selected: selected,
            closed: topic.closed,
            closedRuleAbove: row.closedRuleAbove,
            closedRuleBelow: row.closedRuleBelow,
            selectionStyle: DItemSelectionStyle.filled,
            showSelectionIndicator: false,
            children: [
              if (leadPoster == null)
                content
              else
                DItemContent(
                  alignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: DSpacing.md,
                      children: [
                        _TopicPosterAvatar(
                          key: ValueKey('topic-card-lead-poster-${topic.id}'),
                          poster: leadPoster,
                          siteUrl: siteUrl,
                          dimension: avatarSize,
                        ),
                        Expanded(
                          child: hasFooter
                              ? content
                              : Container(
                                  alignment: AlignmentDirectional.centerStart,
                                  constraints: const BoxConstraints(
                                    minHeight: avatarSize,
                                  ),
                                  child: content,
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopicCardStatus extends StatelessWidget {
  const _TopicCardStatus({required this.row, required this.showTime});
  final _TopicRowBody row;
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final topic = row.topic;
    final when = showTime ? topic.bumpedAt : null;
    final states = [
      if (topic.pinned) (DIcons.thumbtack, context.l10n.pinned),
      if (topic.archived) (DNativeIcons.boxArchive, context.l10n.archived),
      if (!topic.visible) (DNativeIcons.eyeSlash, context.l10n.unlisted),
      if (topic.deletedAt != null) (DIcons.trashCan, context.l10n.deleted),
      if (topic.bookmarked) (DIcons.bookmark, context.l10n.bookmarked),
      if (topic.muted) (DNativeIcons.bellSlash, context.l10n.muted),
    ];
    if (states.isEmpty && when == null) return const SizedBox.shrink();
    final style = _topicListTitleStyle(context, row);
    final lineHeight =
        MediaQuery.textScalerOf(
          context,
        ).scale(style?.fontSize ?? DiscourseTypography.rowTitle) *
        (style?.height ?? DiscourseTypography.lineHeightRowTitle);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (states.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(
                top: ((lineHeight - 11) / 2).clamp(0, double.infinity),
              ),
              child: Row(
                key: ValueKey('topic-card-status-${topic.id}'),
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  for (final (icon, label) in states)
                    DTooltip(
                      message: label,
                      excludeFromSemantics: true,
                      child: DIcon(
                        icon,
                        size: 11,
                        color: DTokens.of(context).mutedForeground,
                        semanticLabel: label,
                      ),
                    ),
                ],
              ),
            ),
          if (when != null)
            Container(
              alignment: AlignmentDirectional.centerEnd,
              constraints: BoxConstraints(
                minHeight: states.isEmpty ? lineHeight : 0,
              ),
              child: RelativeTimeText(
                when,
                key: ValueKey('inbox-row-time-${topic.id}'),
                style: _topicMetadataStyle(context, row),
              ),
            ),
        ],
      ),
    );
  }
}
