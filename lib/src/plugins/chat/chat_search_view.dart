import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'chat_controller.dart';
import 'chat_name_policy_builder.dart';
import 'chat_route.dart';
import 'chat_search.dart';
import 'chat_search_controller.dart';
import 'chat_services.dart';
import 'chat_shell_service.dart';

typedef _ChatSearchActivation = ({
  String siteUrl,
  ChatSearchController search,
  ValueListenable<GlobalChatSearchState> results,
  ChatController chat,
  ChatShellService shell,
});

class ChatSearchView extends StatefulWidget {
  const ChatSearchView({super.key, required this.siteUrl});

  final String siteUrl;

  @override
  State<ChatSearchView> createState() => _ChatSearchViewState();
}

class _ChatSearchViewState extends State<ChatSearchView> {
  late ChatSearchController _search;
  ChatShellService? _shell;
  String? _boundSite;
  ValueListenable<GlobalChatSearchState>? _resultsRef;
  final TextEditingController _query = TextEditingController();
  late final FocusNode _focus;
  VoidCallback? _unregisterRefresher;
  bool _ready = false;
  String? _pageQuery;

  @override
  void initState() {
    super.initState();
    _focus = FocusNode(debugLabel: 'chat search');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bind();
    final words = context
        .dependOnInheritedWidgetOfExactType<SearchWords>()
        ?.query;
    if (words != null && _pageQuery != words) {
      final owner = _search;
      final site = widget.siteUrl;
      _pageQuery = words;
      _query.text = words;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            identical(_search, owner) &&
            widget.siteUrl == site &&
            _pageQuery == words) {
          owner.setGlobalQuery(site, words);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant ChatSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.siteUrl != widget.siteUrl) _bind();
  }

  void _bind() {
    final search = PluginUiScope.require(context, chatSearchControllerService);
    final shell = PluginUiScope.require(context, chatShellService);
    final siteUrl = widget.siteUrl;
    if (_ready &&
        identical(_search, search) &&
        identical(_shell, shell) &&
        _boundSite == siteUrl) {
      return;
    }
    _detach();
    _search = search;
    _shell = shell;
    _boundSite = siteUrl;
    _resultsRef = search.globalRef(siteUrl)..addListener(_followResultsRef);
    _pageQuery = null;
    _query.text = search.globalState(siteUrl).query;
    _unregisterRefresher = shell.registerRouteRefresher(
      siteUrl,
      ChatRoute.searchRouteId,
      () => search.retryGlobal(siteUrl),
    );
    _ready = true;
  }

  void _followResultsRef() {
    final site = _boundSite;
    if (!mounted || site == null) return;
    final current = _search.globalRef(site);
    if (identical(_resultsRef, current)) return;
    _resultsRef?.removeListener(_followResultsRef);
    _resultsRef = current..addListener(_followResultsRef);
    final query = current.value.query;
    if (_query.text != query) _query.text = query;
    setState(() {});
  }

  void _detach() {
    _resultsRef?.removeListener(_followResultsRef);
    _resultsRef = null;
    _unregisterRefresher?.call();
    _unregisterRefresher = null;
  }

  @override
  void dispose() {
    _detach();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  void _setQuery(String value) {
    _pageQuery = value;
    _search.setGlobalQuery(widget.siteUrl, value);
    _shell?.setPageSearchWords(widget.siteUrl, ChatRoute.searchRouteId, value);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GlobalChatSearchState>(
      valueListenable: _resultsRef!,
      builder: (context, state, _) => Column(
        children: [
          _SearchControls(
            controller: _query,
            focusNode: _focus,
            state: state,
            onChanged: _setQuery,
            onClear: () {
              _query.clear();
              _setQuery('');
            },
            onSort: (sort) => _search.setGlobalSort(widget.siteUrl, sort),
          ),
          Expanded(
            child: SearchWords(query: state.query, child: _results(state)),
          ),
        ],
      ),
    );
  }

  Widget _results(GlobalChatSearchState state) {
    if (!state.hasQuery) {
      return _SearchMessage(
        icon: DIcons.magnifyingGlass,
        text: appL10n.searchMessagesAcrossYourChatChannels,
      );
    }
    if (state.hits.isEmpty &&
        (state.phase == ChatSearchPhase.waiting ||
            state.phase == ChatSearchPhase.loading)) {
      return ContentReadingLane(
        basePadding: const EdgeInsets.symmetric(vertical: 8),
        builder: (context, lane) => Padding(
          padding: lane.padding,
          child: const _ChatSearchSkeleton(scrollable: true),
        ),
      );
    }
    if (state.phase == ChatSearchPhase.empty && !state.hasMore) {
      return _SearchMessage(
        icon: DIcons.magnifyingGlass,
        text: appL10n.noChatMessagesFound,
      );
    }
    if (state.phase == ChatSearchPhase.failed && state.hits.isEmpty) {
      return _SearchFailure(
        message: state.error ?? appL10n.couldNotSearchChat,
        onRetry: () => _search.retryGlobal(widget.siteUrl),
      );
    }
    if (state.hits.isEmpty && !state.hasMore) return const SizedBox.shrink();

    final activation = (
      siteUrl: widget.siteUrl,
      search: _search,
      results: _resultsRef!,
      chat: PluginUiScope.require(context, chatControllerService),
      shell: PluginUiScope.require(context, chatShellService),
    );
    final hasFooter = state.loadingMore || state.error != null || state.hasMore;
    final content = ContentReadingLane(
      basePadding: const EdgeInsets.symmetric(vertical: 8),
      builder: (context, lane) => ListView.separated(
        key: ValueKey((_resultsRef, state.query, state.sort)),
        padding: lane.padding,
        itemCount: state.hits.length + (hasFooter ? 1 : 0),
        separatorBuilder: (_, _) => const DSeparator(space: 1),
        itemBuilder: (context, index) {
          if (index == state.hits.length) {
            if (state.loadingMore) {
              return const _ChatSearchSkeleton(rows: 2);
            }
            if (state.error == null) {
              return ScrollPageTrigger(
                enabled: state.hasMore,
                onLoad: () => _search.loadMore(widget.siteUrl),
                child: const SizedBox.shrink(),
              );
            }
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.error case final error?) ...[
                    Text(error, textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                  ],
                  DButton(
                    label: Text(appL10n.tryAgain),
                    onPressed: () => _search.loadMore(widget.siteUrl),
                  ),
                ],
              ),
            );
          }
          return _ChatSearchResult(
            siteUrl: widget.siteUrl,
            hit: state.hits[index],
            onOpen: () => unawaited(_open(state.hits[index], activation)),
          );
        },
      ),
    );
    return DScrollChromePagination(
      hasMore: state.hasMore,
      loading: state.loadingMore,
      child: content,
    );
  }

  Future<void> _open(
    ChatSearchHit hit,
    _ChatSearchActivation activation,
  ) async {
    final (:siteUrl, :search, :results, :chat, :shell) = activation;
    bool ownsActivation() =>
        mounted &&
        widget.siteUrl == siteUrl &&
        identical(_search, search) &&
        identical(_shell, shell) &&
        search.isCurrentGlobalRef(siteUrl, results) &&
        shell.currentSiteUrl == siteUrl &&
        identical(
          PluginUiScope.optional(context, chatControllerService),
          chat,
        ) &&
        identical(PluginUiScope.optional(context, chatShellService), shell);
    if (!ownsActivation()) return;
    final words = results.value.query;
    try {
      final channel = await chat.ensureChannel(siteUrl, hit.channel.id);
      if (!ownsActivation()) return;
      if (channel == null) throw StateError('Channel unavailable');
      if (hit.message.threadId case final threadId?) {
        shell.openThread(
          siteUrl: siteUrl,
          channelId: channel.id,
          threadId: threadId,
          messageId: hit.message.id,
        );
      } else {
        shell.openChannel(channel.id, messageId: hit.message.id);
      }
      if (ownsActivation() && shell.visibleChannelId == channel.id) {
        if (shell.currentContent case final route?) {
          shell.setPageSearchWords(siteUrl, route.id, words);
        }
      }
    } catch (_) {
      if (!mounted || !ownsActivation()) return;
      DToast.show(
        context,
        appL10n.couldNotOpenThisChatMessage,
        type: DToastType.error,
      );
    }
  }
}

class _ChatSearchSkeleton extends StatelessWidget {
  const _ChatSearchSkeleton({this.rows, this.scrollable = false});

  final int? rows;
  final bool scrollable;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fillViewport = rows == null && constraints.hasBoundedHeight;
      // The channel line, avatar and gap are a lower bound; Native items own
      // the remaining geometry. Clip extra rows at the content viewport.
      const minimumRowHeight = 12 + 40 + DSpacing.sm;
      final count =
          rows ??
          (fillViewport
              ? math.max(1, (constraints.maxHeight / minimumRowHeight).ceil())
              : 6);
      final placeholders = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < count; row++) ...[
            if (row > 0) const DSeparator(space: 1),
            DItem(
              shape: DItemShape.fullWidth,
              children: [
                DItemContent(
                  spacing: DSpacing.sm,
                  children: [
                    const DSkeleton(width: 80, height: 12),
                    Row(
                      spacing: DSpacing.sm,
                      children: [
                        const DSkeleton.circle(diameter: 40),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: DSpacing.sm,
                            children: [
                              const DSkeleton(width: 100, height: 14),
                              FractionallySizedBox(
                                widthFactor: row.isEven ? .8 : .65,
                                child: const DSkeleton(height: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      );
      final region = DSkeletonRegion(
        semanticsLabel: context.l10n.searching,
        color: skeletonFill(context),
        expand: fillViewport,
        child: fillViewport
            ? ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  child: placeholders,
                ),
              )
            : placeholders,
      );
      return scrollable
          ? SingleChildScrollView(
              child: fillViewport
                  ? SizedBox(height: constraints.maxHeight, child: region)
                  : region,
            )
          : region;
    },
  );
}

class _SearchControls extends StatelessWidget {
  const _SearchControls({
    required this.controller,
    required this.focusNode,
    required this.state,
    required this.onChanged,
    required this.onClear,
    required this.onSort,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final GlobalChatSearchState state;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<ChatSearchSort> onSort;

  String _sortLabel(ChatSearchSort sort) => switch (sort) {
    ChatSearchSort.relevance => appL10n.relevance,
    ChatSearchSort.latest => appL10n.latest,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        child: Row(
          children: [
            Expanded(
              child: DInputGroup(
                variant: DInputGroupVariant.quiet,
                size: DControlSize.filter,
                children: [
                  DInputGroupInput(
                    key: const ValueKey('chat-search-field'),
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: true,
                    semanticLabel: context.l10n.searchMessages,
                    hintText: context.l10n.searchMessages,
                    textInputAction: TextInputAction.search,
                    onChanged: onChanged,
                  ),
                  const DInputGroupAddon(child: DIcon(DIcons.magnifyingGlass)),
                  if (state.query.isNotEmpty)
                    DInputGroupAddon(
                      alignment: DInputGroupAddonAlignment.inlineEnd,
                      child: DInputGroupButton.icon(
                        onPressed: onClear,
                        icon: const DIcon(DIcons.xmark),
                        tooltip: context.l10n.clearSearch,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            DSelect<ChatSearchSort>.controlled(
              key: const ValueKey('chat-search-sort'),
              value: state.sort,
              width: 128,
              semanticLabel: context.l10n.sortSearchResultsBy(
                _sortLabel(state.sort),
              ),
              entries: [
                for (final sort in ChatSearchSort.values)
                  DSelectItem(
                    value: sort,
                    textValue: _sortLabel(sort),
                    description: sort == ChatSearchSort.relevance
                        ? context.l10n.bestMatchingMessagesFirst
                        : context.l10n.newestMessagesFirst,
                    child: Row(
                      children: [
                        DIcon(
                          sort == ChatSearchSort.relevance
                              ? DIcons.magnifyingGlass
                              : DIcons.farClock,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(_sortLabel(sort))),
                      ],
                    ),
                  ),
              ],
              onChanged: (sort) {
                if (sort != null && sort != state.sort) onSort(sort);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatSearchResult extends StatelessWidget {
  const _ChatSearchResult({
    required this.siteUrl,
    required this.hit,
    required this.onOpen,
  });

  final String siteUrl;
  final ChatSearchHit hit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) =>
      ChatNamePolicyBuilder(siteUrl: siteUrl, builder: _result);

  Widget _result(BuildContext context, NamePolicy policy) {
    final theme = Theme.of(context);
    final author = policy.author(
      username: hit.message.author.username,
      name: hit.message.author.name,
    );
    final threadTitle = hit.threadTitle;
    final preview = SearchExcerpt.fromHtml(hit.excerpt ?? '').plainText.trim();
    final label = [
      '$author:',
      if (preview.isNotEmpty) preview,
      if (threadTitle != null) context.l10n.inThread(threadTitle),
    ].join(' ');
    return DItem(
      size: DItemSize.sm,
      semanticLabel: label,
      onPressed: onOpen,
      link: true,
      children: [
        DItemContent(
          children: [
            DItemTitle(child: SearchText(author)),
            DItemDescription(
              maxLines: 2,
              child: SearchText(
                searchSnippet(
                  preview.isEmpty ? hit.message.raw : preview,
                  SearchWords.of(context),
                ),
              ),
            ),
            SearchText(
              threadTitle == null
                  ? hit.channel.title
                  : '${hit.channel.title} · $threadTitle',
              style: theme.textTheme.labelMedium,
            ),
          ],
        ),
      ],
    );
  }
}

class _SearchMessage extends StatelessWidget {
  const _SearchMessage({required this.icon, required this.text});

  final DIconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              DEmptyMedia(variant: DEmptyMediaVariant.icon, child: DIcon(icon)),
              DEmptyTitle(text),
            ],
          ),
        ],
      ),
    ),
  );
}

class _SearchFailure extends StatelessWidget {
  const _SearchFailure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: DEmpty(
        children: [
          DEmptyHeader(children: [DEmptyTitle(message)]),
          DEmptyContent(
            children: [
              DButton(label: Text(context.l10n.tryAgain), onPressed: onRetry),
            ],
          ),
        ],
      ),
    ),
  );
}
