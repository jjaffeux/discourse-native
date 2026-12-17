import 'package:discourse_native/l10n/strings.dart';

import '../data/account_request_session.dart';
import '../data/api_credentials.dart';
import '../data/store.dart';
import '../models/bookmark.dart';
import '../models/discourse_instance.dart';
import '../models/post.dart';
import '../models/topic.dart';
import '../models/topic_link.dart';
import '../plugin_api/bookmark_host.dart';
import 'bookmark_transactions.dart';

final class BookmarkLinkResolver {
  BookmarkLinkResolver({
    required this.bookmarks,
    required this.store,
    required this.loadTopic,
    required this.credentials,
    required this.servingForum,
    required this.pluginResolvers,
  });

  final BookmarkTransactions bookmarks;
  final Store store;
  final Future<TopicPayload> Function({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    String? apiKey,
  })
  loadTopic;
  final SiteApiKeyReader credentials;
  final DiscourseInstance? Function(Uri) servingForum;
  final Iterable<PluginBookmarkLinkResolver> Function() pluginResolvers;

  String? _connectedSiteUrl(String url) {
    final target = Uri.tryParse(url);
    if (target == null || !const {'http', 'https'}.contains(target.scheme)) {
      return null;
    }
    final instance = servingForum(target);
    return instance != null && instance.isConnected ? instance.url : null;
  }

  /// Builds a topic-list action without waiting for the topic request.
  BookmarkLinkAction? cachedTopicBookmarkLink(String url) {
    final siteUrl = _connectedSiteUrl(url);
    if (siteUrl == null) return null;
    final link = TopicLink.parse(url, siteUrl: siteUrl);
    if (link == null || link.postNumber != null) return null;
    final account = bookmarks.forSite(siteUrl);
    final topic = store.read<Topic>(siteUrl, link.topicId);
    if (topic == null ||
        account.bookmarkWriteInFlight(
          topicId: link.topicId,
          targetType: BookmarkTargetType.topic,
          targetId: link.topicId,
        )) {
      return null;
    }
    final detail = store.read<TopicDetail>(siteUrl, link.topicId);
    if (topic.bookmarked && detail == null) {
      // The list's flag also includes post bookmarks, so it cannot tell us
      // whether this topic bookmark exists or supply its deletion ID.
      final resolution = resolveBookmarkLink(url);
      return BookmarkLinkAction(
        bookmark: null,
        resolution: resolution,
        invoke: () async {
          final action = await resolution;
          return action == null
              ? BookmarkWriteResult.refused(appL10n.bookmarkChangedRefreshMenu)
              : action.invoke();
        },
      );
    }
    return _bookmarkLinkAction(
      account: account,
      bookmarkCurrent: account.guard(link.topicId),
      topicId: link.topicId,
      type: BookmarkTargetType.topic,
      targetId: link.topicId,
      bookmark: topic.bookmarked ? detail?.topicBookmark : null,
    );
  }

  BookmarkLinkAction _bookmarkLinkAction({
    required BookmarkAccountSession account,
    required bool Function() bookmarkCurrent,
    required int topicId,
    required BookmarkTargetType type,
    required int targetId,
    required Bookmark? bookmark,
  }) {
    final siteUrl = account.siteUrl;
    final host = bookmarks.bookmarkTarget(type);
    return BookmarkLinkAction(
      bookmark: bookmark,
      changeReminder: bookmark == null
          ? null
          : (instant, {required pinned}) async {
              if (!bookmarkCurrent()) {
                return BookmarkWriteResult.refused(
                  appL10n.bookmarkChangedRefreshMenu,
                );
              }
              if (instant == null) {
                return host.clearBookmarkReminder(
                  siteUrl: siteUrl,
                  topicId: topicId,
                  bookmark: bookmark.copyWith(pinned: pinned),
                );
              }
              return host.updateBookmark(
                siteUrl: siteUrl,
                topicId: topicId,
                bookmark: bookmark,
                name: bookmark.name,
                reminderAt: instant,
                autoDeletePreference: bookmark.autoDeletePreference,
              );
            },
      invoke: () async {
        if (!bookmarkCurrent()) {
          return BookmarkWriteResult.refused(
            appL10n.bookmarkChangedRefreshMenu,
          );
        }
        return bookmark == null
            ? host.createBookmark(
                siteUrl: siteUrl,
                topicId: topicId,
                targetId: targetId,
              )
            : host.deleteBookmark(
                siteUrl: siteUrl,
                topicId: topicId,
                bookmark: bookmark,
              );
      },
    );
  }

  /// Resolves the clicked link without selecting its forum, tab, or topic.
  Future<BookmarkLinkAction?> resolveBookmarkLink(
    String url, {
    Bookmark? targetBookmark,
  }) async {
    final siteUrl = _connectedSiteUrl(url);
    if (siteUrl == null) return null;
    try {
      final account = bookmarks.forSite(siteUrl);
      final lease = account.lease;
      final link = TopicLink.parse(url, siteUrl: siteUrl);
      if (link == null) {
        for (final resolver in pluginResolvers()) {
          final action = await resolver.resolveBookmarkLink(siteUrl, url);
          if (!account.isCurrent) return null;
          if (action != null) return action;
        }
        return null;
      }
      if (targetBookmark != null &&
          targetBookmark.bookmarkableType != null &&
          targetBookmark.coreTargetType == null) {
        return null;
      }
      final bookmarkCurrent = account.guard(link.topicId);
      final credential = await AccountRequestSession(
        siteUrl,
        lease,
      ).keyCredentials(credentials);
      if (credential.apiKey == null || !lease.isCurrent) return null;
      final payload = await credential.run(
        () => loadTopic(
          siteUrl: siteUrl,
          slug: link.slug,
          id: link.topicId,
          postNumber: link.postNumber,
          apiKey: credential.apiKey,
        ),
      );
      if (!lease.isCurrent ||
          payload.detail.id != link.topicId ||
          !bookmarkCurrent()) {
        return null;
      }
      // Core's user menu serializes neither the target type nor its id; the
      // topic's own bookmark list names which target holds this bookmark.
      final target =
          targetBookmark == null || targetBookmark.bookmarkableType != null
          ? targetBookmark
          : payload.detail.bookmarks
                .where((bookmark) => bookmark.id == targetBookmark.id)
                .firstOrNull;
      if (targetBookmark != null && target == null) return null;
      final topicTarget =
          target?.coreTargetType == BookmarkTargetType.topic ||
          (target == null && link.postNumber == null);
      final bookmarkableId = target?.bookmarkableId;
      final BookmarkTargetType type;
      final int targetId;
      final Bookmark? bookmark;
      if (topicTarget) {
        if (bookmarkableId != null && bookmarkableId != link.topicId) {
          return null;
        }
        type = BookmarkTargetType.topic;
        targetId = link.topicId;
        bookmark = payload.detail.topicBookmark;
      } else {
        final post = payload.posts.where((post) {
          if (bookmarkableId != null) return post.id == bookmarkableId;
          if (link.postNumber == TopicLink.lastPostNumber) {
            return post.id == payload.detail.stream.lastOrNull;
          }
          return post.postNumber == link.postNumber;
        }).firstOrNull;
        if (post == null || post.isDeleted || post.hidden) return null;
        type = BookmarkTargetType.post;
        targetId = post.id;
        bookmark = post.bookmark;
      }
      if (account.bookmarkWriteInFlight(
        topicId: link.topicId,
        targetType: type,
        targetId: targetId,
      )) {
        return null;
      }
      return _bookmarkLinkAction(
        account: account,
        bookmarkCurrent: bookmarkCurrent,
        topicId: link.topicId,
        type: type,
        targetId: targetId,
        bookmark: bookmark,
      );
    } catch (error) {
      return null;
    }
  }
}
