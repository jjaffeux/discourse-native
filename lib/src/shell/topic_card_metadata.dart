part of 'topic_list_view.dart';

const _topicTailGap = 14.0;
const _topicTagGap = 5.0;

// A row asks for this style about a dozen times as it mounts; deriving it
// looked the theme up three times and allocated a new style each time.
final _topicMetadataStyles = Expando<TextStyle>('topic metadata style');
final _searchMetadataStyles = Expando<TextStyle>('search row metadata style');

TextStyle _topicMetadataStyle(BuildContext context, _TopicRowBody row) {
  final theme = Theme.of(context);
  final search = row.match != null;
  final styles = search ? _searchMetadataStyles : _topicMetadataStyles;
  return styles[theme] ??= () {
    final tokens = theme.extension<DTokens>() ?? DTokens.fromTheme(theme);
    return theme.textTheme.labelSmall!.copyWith(
      fontSize: !search && context.isTouch
          ? DiscourseTypography.mobileRowMetadata
          : DiscourseTypography.xs,
      height: 1.5,
      fontWeight: FontWeight.w400,
      color: search
          ? tokens.mutedForeground
          : Color.lerp(tokens.background, tokens.foreground, .4),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }();
}

double _topicCategoryMarkWidth(TopicCategory category) =>
    (category.styleType == 'icon' ||
            (category.styleType == 'emoji' && category.emoji != null)
        ? 13.0
        : 9.0) +
    (category.readRestricted ? 4 + 13 : 0);

double _topicMinimumTaxonomyWidth(
  _TopicRowBody row,
  double Function(String) measure, {
  required bool showBreadcrumb,
}) {
  final ellipsis = measure('…');
  var width = 0.0;
  if (row.topic.privateMessage) {
    width = ellipsis;
  } else if (row.category != null || row.categoryPending) {
    width = 30 + _topicTagGap + ellipsis;
    if (showBreadcrumb && row.categoryAncestors.isNotEmpty) {
      width += ellipsis + 7 + _topicTagGap * 2;
    }
  }
  if (row.topic.tags.isNotEmpty) {
    width +=
        (width > 0 ? _topicTagGap : 0) +
        measure('+${row.topic.tags.length}').clamp(16.0, double.infinity);
  }
  return width == 0 ? 0 : width.clamp(45.0, double.infinity);
}

String? _topicSortOrder(
  BuildContext context,
  _TopicRowBody row, {
  required bool allowSort,
}) {
  if (!allowSort) return null;
  if (row.onSort != null) return row.order;
  final route = ShellScope.maybeRead(context) == null
      ? null
      : ShellScope.tabOf(context).topicListContent;
  return row.forum == null &&
          !row.topic.privateMessage &&
          route?.canSortTopicList == true
      ? route?.topicListOrder
      : null;
}

class _TopicCardFooter extends StatefulWidget {
  const _TopicCardFooter({
    required this.row,
    required this.allowSort,
    this.phone = false,
    this.measurements,
    this.timeLabel,
  });
  final String? timeLabel;
  final _TopicRowBody row;
  final bool allowSort;
  final bool phone;
  final TopicTextMeasurements? measurements;

  @override
  State<_TopicCardFooter> createState() => _TopicCardFooterState();
}

class _TopicCardFooterState extends State<_TopicCardFooter> {
  final _localMeasurements = TopicTextMeasurements();
  TopicTextMeasurements get _measurements =>
      widget.measurements ?? _localMeasurements;
  SiteLease? _lease;
  VoidCallback? _removeRetirementListener;
  _TopicRowBody get row => widget.row;
  bool get allowSort => widget.allowSort;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() {
    _measurements.clear();
    setState(() {});
  }

  @override
  void didUpdateWidget(_TopicCardFooter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row.topic.id != row.topic.id ||
        oldWidget.row.siteUrl != row.siteUrl) {
      _localMeasurements.clear();
    }
  }

  double Function(String) _resolveMeasure(BuildContext context) {
    final lease = ShellScope.maybeRead(context)?.lifecycle.capture(row.siteUrl);
    if (!identical(lease?.session, _lease?.session)) {
      _removeRetirementListener?.call();
      _localMeasurements.clear();
      _lease = lease;
      _removeRetirementListener = lease?.onRetire(_measurements.clear);
    }
    var style = _topicMetadataStyle(context, row);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final ambientLocale = Localizations.maybeLocaleOf(context);
    final ambientDefaultTextStyle = DefaultTextStyle.of(context).style;
    final ambientLineHeightScaleFactor =
        MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
    final ambientLetterSpacing = MediaQuery.maybeLetterSpacingOverrideOf(
      context,
    );
    final ambientWordSpacing = MediaQuery.maybeWordSpacingOverrideOf(context);
    final measurer = _measurements.measurer(
      style: style,
      textScaler: textScaler,
      textDirection: textDirection,
      ambientLocale: ambientLocale,
      ambientDefaultTextStyle: ambientDefaultTextStyle,
      ambientLineHeightScaleFactor: ambientLineHeightScaleFactor,
      ambientLetterSpacing: ambientLetterSpacing,
      ambientWordSpacing: ambientWordSpacing,
    );
    return (text) {
      final retired = lease != null && !lease.isCurrent;
      if (retired) _measurements.clear();
      final width = measurer.measure(text);
      if (retired) _measurements.clear();
      return width;
    };
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _removeRetirementListener?.call();
    _localMeasurements.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.timeLabel != null
      ? _build(context, widget.timeLabel!)
      : switch (row.topic.bumpedAt) {
          final bumpedAt? => RelativeTimeBuilder(
            when: bumpedAt,
            builder: (context, age) => _build(context, age),
          ),
          null => _build(context, '—'),
        };

  Widget _build(BuildContext context, String age) {
    final measure = _resolveMeasure(context);
    final topic = row.topic;
    final phone = widget.phone;
    final posters = phone
        ? const <TopicPoster>[]
        : topic.posters.isNotEmpty
        ? topic.posters
        : [?_lastPosterFromTopic(topic)];
    final shown = posters.take(Topic.maximumPosterAvatars).toList();
    final avatarsWidth = shown.isEmpty ? 0.0 : 20 + (shown.length - 1) * 13.0;
    final avatars = DAvatarGroup(
      key: ValueKey('topic-card-posters-${topic.id}'),
      overlap: 7,
      ringWidth: 1.5,
      dimension: 20,
      children: [
        for (final poster in shown)
          _TopicPosterAvatar(
            poster: poster,
            siteUrl: row.siteUrl,
            dimension: 20,
            ring: poster.latest && !poster.single && shown.length > 1,
          ),
      ],
    );
    final time = KeyedSubtree(
      key: ValueKey('inbox-row-time-${topic.id}'),
      child: _TopicCardSortValue(
        row: row,
        allowSort: allowSort,
        column: 'activity',
        label: age,
        child: Text(age, style: _topicMetadataStyle(context, row)),
      ),
    );
    Widget taxonomy({Widget? trailing}) => _TopicCardTaxonomy(
      row: row,
      allowSort: allowSort,
      measure: measure,
      phone: phone,
      trailing: trailing,
    );
    final activityWidth = phone
        ? 0.0
        : _topicCountsWidth(context, row, measure, allowSort: allowSort);
    return LayoutBuilder(
      builder: (context, constraints) {
        final room =
            constraints.maxWidth -
            avatarsWidth -
            measure(age) -
            (_topicSortOrder(context, row, allowSort: allowSort) == 'activity'
                ? 18
                : 0) -
            (shown.isEmpty ? 14 : 28);
        // At accessibility sizes the entire metadata strip gets its own line.
        // Keep every link/count available instead of squeezing it to zero.
        final minimumTaxonomyWidth = _topicMinimumTaxonomyWidth(
          row,
          measure,
          showBreadcrumb: !phone && row.showCategoryBreadcrumb,
        );
        final wrap = room < activityWidth + minimumTaxonomyWidth;
        final footer = wrap
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (shown.isNotEmpty) avatars,
                      const Spacer(),
                      time,
                    ],
                  ),
                  const SizedBox(height: 5),
                  taxonomy(),
                ],
              )
            : phone
            ? taxonomy(trailing: time)
            : Row(
                children: [
                  if (shown.isNotEmpty) ...[
                    avatars,
                    const SizedBox(width: _topicTailGap),
                  ],
                  Expanded(child: taxonomy()),
                  const SizedBox(width: _topicTailGap),
                  time,
                ],
              );
        if (row.forum case final forum?) {
          final site = Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              DAvatar(
                dimension: 15,
                decorative: true,
                borderRadius: BorderRadius.circular(DRadius.code),
                child: AvatarImage(
                  url: forum.iconUrl,
                  size: 15,
                  fallback: DAvatarFallback(
                    child: Text(forum.title.characters.firstOrNull ?? ''),
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  forum.title,
                  style: _topicMetadataStyle(context, row),
                ),
              ),
            ],
          );
          if (phone && !row.hasTaxonomy) {
            return Row(
              spacing: _topicTailGap,
              children: [
                Expanded(child: site),
                time,
              ],
            );
          }
          final siteWidth = 20 + measure(forum.title);
          if (!wrap &&
              room - siteWidth - _topicTailGap >=
                  activityWidth +
                      minimumTaxonomyWidth.clamp(82.0, double.infinity)) {
            return Row(
              spacing: _topicTailGap,
              children: [
                site,
                Expanded(child: footer),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [site, footer],
          );
        }
        return footer;
      },
    );
  }
}

TopicPoster? _lastPosterFromTopic(Topic topic) {
  final username = topic.lastPosterUsername;
  if (username == null || username.isEmpty) return null;
  return TopicPoster(
    userId: -1,
    username: username,
    avatarUrl: topic.lastPosterAvatarUrl,
    latest: true,
    single: true,
  );
}

TopicPoster? _topicLeadPoster(Topic topic) {
  for (final poster in topic.posters) {
    if (poster.latest ||
        (topic.lastPosterUsername != null &&
            poster.username == topic.lastPosterUsername)) {
      return poster;
    }
  }
  return _lastPosterFromTopic(topic) ?? topic.posters.lastOrNull;
}

class _TopicPosterAvatar extends StatelessWidget {
  const _TopicPosterAvatar({
    super.key,
    required this.poster,
    required this.siteUrl,
    required this.dimension,
    this.ring = false,
  });

  final TopicPoster poster;
  final String siteUrl;
  final double dimension;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final label = [
      poster.username,
      poster.description,
    ].whereType<String>().join(' — ');
    return DTooltip(
      message: label,
      excludeFromSemantics: true,
      child: UserCardTarget.avatar(
        username: poster.username ?? '',
        siteUrl: siteUrl,
        child: DAvatar(
          dimension: dimension,
          border: false,
          ring: ring,
          ringStyle: DAvatarRingStyle.outside,
          semanticLabel: label,
          child: AvatarImage(
            url: poster.avatarUrl,
            size: dimension,
            fallback: DAvatarFallback(
              child: Text(
                poster.username?.characters.firstOrNull?.toUpperCase() ?? '',
                style: TextStyle(
                  fontSize: dimension == 20
                      ? DiscourseTypography.micro
                      : DiscourseTypography.sm,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

List<(int, DIconData, CountNoun, String)> _topicCounts(_TopicRowBody row) => [
  (row.topic.replyCount, DIcons.comment, CountNoun.reply, 'posts'),
  (row.topic.likeCount, DIcons.heart, CountNoun.like, 'likes'),
  if (row.showViews) (row.topic.views, DIcons.farEye, CountNoun.view, 'views'),
];

double _topicCountsWidth(
  BuildContext context,
  _TopicRowBody row,
  double Function(String) measure, {
  required bool allowSort,
}) {
  final order = _topicSortOrder(context, row, allowSort: allowSort);
  return _topicCounts(row).fold(
    0.0,
    (width, count) =>
        width +
        (width > 0 || row.hasTaxonomy ? _topicTailGap : 0) +
        11 +
        4 +
        measure(shortNumber(count.$1, wholeThousands: true)) +
        (order == count.$4 ? 18 : 0),
  );
}

class _TopicCardTaxonomy extends StatefulWidget {
  const _TopicCardTaxonomy({
    required this.row,
    required this.allowSort,
    required this.measure,
    required this.phone,
    this.trailing,
  });
  final _TopicRowBody row;
  final bool allowSort;
  final double Function(String) measure;
  final bool phone;
  final Widget? trailing;
  @override
  State<_TopicCardTaxonomy> createState() => _TopicCardTaxonomyState();
}

class _TopicCardTaxonomyState extends State<_TopicCardTaxonomy> {
  bool _allTags = false;
  _TopicRowBody get row => widget.row;

  List<TopicCategory> _taxonomyPath() => [
    if (!row.topic.privateMessage) ...[
      if (!widget.phone && row.showCategoryBreadcrumb) ...row.categoryAncestors,
      if (row.category != null) row.category!,
    ],
  ];

  @override
  void didUpdateWidget(_TopicCardTaxonomy oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row.topic.id != row.topic.id ||
        oldWidget.row.siteUrl != row.siteUrl) {
      _allTags = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final expandedTags = _allTags && row.topic.tags.isNotEmpty
        ? Wrap(
            spacing: _topicTagGap,
            runSpacing: 5,
            children: [for (final tag in row.topic.tags) _tag(context, tag)],
          )
        : null;
    final tagsOnly = widget.phone && !row.hasCategoryLabel;
    final strip = tagsOnly && expandedTags != null ? expandedTags : _strip();
    final trailing = widget.trailing;
    final metadata = trailing == null
        ? strip
        : Row(
            spacing: _topicTailGap,
            crossAxisAlignment: tagsOnly
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Expanded(child: strip),
              trailing,
            ],
          );
    if (tagsOnly || expandedTags == null) return metadata;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [metadata, expandedTags],
    );
  }

  Widget _strip() => DLayoutSelector<TopicCardTaxonomyLayout>(
    select: (context, constraints) {
      final topic = row.topic;
      final measure = widget.measure;
      final path = _taxonomyPath();
      return TopicCardTaxonomyLayout.calculate(
        width: constraints.maxWidth,
        countsWidth: widget.phone
            ? 0
            : _topicCountsWidth(
                context,
                row,
                measure,
                allowSort: widget.allowSort,
              ),
        // The private conversation label takes the category's place,
        // without a swatch. Account for it before fitting the tags.
        categories: topic.privateMessage
            ? [context.l10n.privateConversation]
            : path.map((c) => c.name).toList(),
        categoryMarkWidths: topic.privateMessage
            ? const [0]
            : path.map(_topicCategoryMarkWidth).toList(),
        tags: _allTags ? [] : topic.tags.map((t) => t.name).toList(),
        measure: measure,
      );
    },
    builder: (context, layout) {
      final topic = row.topic;
      final path = _taxonomyPath();
      final shownPath = layout.abridged
          ? path.skip(path.length - 1).toList()
          : path;
      final shownTags = layout.visibleTags;
      final children = <Widget>[
        if (topic.privateMessage)
          Flexible(
            child: Text(
              context.l10n.privateConversation,
              style: _topicMetadataStyle(context, row),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          )
        else if (shownPath.isNotEmpty)
          Flexible(child: _categoryPath(context, shownPath, layout)),
        for (var i = 0; i < shownTags; i++) _tag(context, topic.tags[i]),
        if (!_allTags && layout.stub != null)
          _tag(context, topic.tags[shownTags], label: layout.stub),
        if (!_allTags && layout.remainingTags > 0)
          DButton(
            key: const ValueKey('topic-row-tag-overflow'),
            variant: DButtonVariant.inline,
            size: DButtonSize.small,
            density: DButtonDensity.inlineMetadata,
            foregroundColor: _topicMetadataStyle(context, row).color,
            semanticLabel: context.l10n.moreTopiclistview(layout.remainingTags),
            label: Text(
              '+${layout.remainingTags}',
              style: _topicMetadataStyle(context, row),
            ),
            onPressed: () => setState(() => _allTags = true),
          ),
        if (!widget.phone)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start:
                  row.hasCategoryLabel || (!_allTags && topic.tags.isNotEmpty)
                  ? _topicTailGap - _topicTagGap
                  : 0,
            ),
            child: Row(
              key: ValueKey('topic-card-activity-${topic.id}'),
              mainAxisSize: MainAxisSize.min,
              spacing: _topicTailGap,
              children: [
                for (final count in _topicCounts(row)) _count(context, count),
              ],
            ),
          ),
      ];
      return Row(spacing: _topicTagGap, children: children);
    },
  );

  Widget _categoryPath(
    BuildContext context,
    List<TopicCategory> path,
    TopicCardTaxonomyLayout layout,
  ) {
    final dim = _topicMetadataStyle(context, row).color;
    Widget separator() => Transform.flip(
      flipX: Directionality.of(context) == TextDirection.rtl,
      child: SizedBox(
        width: 7,
        child: DIconGlyphTheme(
          scale: 1,
          naturalWidth: true,
          child: DIcon(DIcons.chevronRight, size: 10, color: dim),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _topicTagGap,
      children: [
        if (layout.abridged) ...[
          Text('…', style: _topicMetadataStyle(context, row)),
          separator(),
        ],
        // The layout already measured each ancestor at its natural width.
        // Equal flex shares would clip a long name beside a short one.
        for (var i = 0; i < path.length - 1; i++) ...[
          _category(context, path[i], path[i].name, parent: true),
          separator(),
        ],
        Flexible(
          child: _category(context, path.last, layout.leaf, parent: false),
        ),
      ],
    );
  }

  Widget _category(
    BuildContext context,
    TopicCategory category,
    String label, {
    required bool parent,
  }) => DTooltip(
    message: category.name,
    excludeFromSemantics: true,
    child: LinkTarget(
      url: resolveSiteRootPath(row.siteUrl, '/c/${category.id}'),
      title: category.name,
      siteUrl: row.siteUrl,
      child: DBreadcrumbLink(
        key: ValueKey((
          parent ? 'topic-row-parent-category' : 'topic-row-category',
          category.id,
        )),
        compact: true,
        semanticLabel: parent
            ? context.l10n.parentCategory(category.name)
            : context.l10n.categoryTopiclistview(category.name),
        onPressed: () => ShellScope.maybeRead(
          context,
        )?.openCategory(category, siteUrl: row.siteUrl),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            CategoryIcon(
              key: ValueKey(('topic-row-category-swatch', category.id)),
              category: category,
              siteUrl: row.siteUrl,
              size: 13,
              squareSize: 9,
            ),
            Flexible(
              child: Builder(
                builder: (context) => Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: _topicMetadataStyle(context, row).copyWith(
                    color: parent
                        ? _topicMetadataStyle(context, row).color
                        : DefaultTextStyle.of(context).style.color,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _tag(BuildContext context, TopicTag tag, {String? label}) {
    final shell = ShellScope.maybeRead(context);
    return DTooltip(
      message: tag.name,
      excludeFromSemantics: true,
      child: DLinkInteraction(
        shiftPrimaryEnabled: false,
        onActivate: (_) => shell?.openTopicTag(
          tag,
          siteUrl: row.siteUrl,
          privateMessage: row.topic.privateMessage,
          newTab: true,
        ),
        child: DButton(
          variant: DButtonVariant.inline,
          size: DButtonSize.small,
          density: DButtonDensity.inlineMetadata,
          foregroundColor: _topicMetadataStyle(context, row).color,
          semanticLabel: context.l10n.tag(tag.name),
          isLink: true,
          label: Text(
            label ?? '#${tag.name}',
            style: _topicMetadataStyle(context, row),
            maxLines: 1,
          ),
          onPressed: () => shell?.openTopicTag(
            tag,
            siteUrl: row.siteUrl,
            privateMessage: row.topic.privateMessage,
          ),
        ),
      ),
    );
  }

  Widget _count(
    BuildContext context,
    (int, DIconData, CountNoun, String) count,
  ) {
    final label = countLabel(count.$1, count.$3);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        DIcon(
          count.$2,
          size: 10.5,
          color: row.match != null
              ? _topicMetadataStyle(context, row).color
              : Color.lerp(
                  DTokens.of(context).background,
                  DTokens.of(context).foreground,
                  .32,
                ),
        ),
        Text(
          shortNumber(count.$1, wholeThousands: true),
          style: _topicMetadataStyle(context, row),
        ),
      ],
    );
    return DTooltip(
      message: label,
      excludeFromSemantics: true,
      child: _TopicCardSortValue(
        row: row,
        allowSort: widget.allowSort,
        column: count.$4,
        label: label,
        child: content,
      ),
    );
  }
}

class _TopicCardSortValue extends StatelessWidget {
  const _TopicCardSortValue({
    required this.row,
    required this.allowSort,
    required this.column,
    required this.label,
    required this.child,
  });
  final _TopicRowBody row;
  final bool allowSort;
  final String column, label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.maybeRead(context);
    final tab = shell == null ? null : ShellScope.tabOf(context);
    final route = tab?.topicListContent;
    final canSort =
        allowSort &&
        row.forum == null &&
        !row.topic.privateMessage &&
        route?.canSortTopicList == true;
    final onSort = allowSort
        ? row.onSort ??
              (canSort
                  ? (String column) => unawaited(tab!.sortTopicList(column))
                  : null)
        : null;
    if (onSort == null) {
      return Semantics(label: label, excludeSemantics: true, child: child);
    }
    final order = row.onSort != null ? row.order : route?.topicListOrder;
    final ascending = row.onSort != null
        ? row.ascending
        : route?.topicListAscending ?? false;
    return DButton(
      key: ValueKey('topic-sort-$column'),
      variant: DButtonVariant.inline,
      density: DButtonDensity.inlineMetadata,
      semanticLabel: context.l10n.sortByConversationtopiccard(
        (order == column).toString(),
        label,
        switch (column) {
          'posts' => context.l10n.replies,
          'activity' => context.l10n.activity,
          'views' => context.l10n.views,
          'likes' => context.l10n.likes,
          _ => label,
        },
        order == column ? (ascending ? 'ascending' : 'descending') : '',
      ),
      label: child,
      icon: order == column
          ? RotatedBox(
              quarterTurns: ascending ? 2 : 0,
              child: const DIcon(DIcons.chevronDown, size: 12),
            )
          : null,
      iconPosition: DButtonIconPosition.end,
      onPressed: () => onSort(column),
    );
  }
}
