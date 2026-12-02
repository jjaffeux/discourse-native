import 'package:discourse_native/discourse_plugin_contracts.dart';

import 'solved_change_result.dart';
import 'solved_post.dart';

final class SolvedController {
  SolvedController({
    required this.transport,
    required this.requests,
    required this.posts,
    required this.topics,
    required this.readers,
  });
  final PluginApiTransport transport;
  final PluginRequestHost requests;
  final PluginPostHost posts;
  final PluginTopicRefreshHost topics;
  final PluginTopicReaderHost readers;
  bool _closed = false;

  void close() => _closed = true;

  bool canChange(Post post, bool accepted) {
    final state = post.plugins.get(solvedPostKey);
    return !_closed &&
        post.postNumber != 1 &&
        !post.isWhisper &&
        !post.isDeleted &&
        state != null &&
        state.accepted != accepted &&
        (accepted ? state.canAccept : state.canUnaccept);
  }

  Future<SolvedChangeResult> change({
    required String siteUrl,
    required TopicDetail topic,
    required int postId,
    required bool accepted,
    required PluginSiteLease lease,
  }) async {
    bool current() => !_closed && lease.isCurrent;
    if (!current()) return const SolvedChangeResult.inactive();
    final post = posts.readPost(siteUrl, postId);
    if (post == null || !canChange(post, accepted)) {
      return const SolvedChangeResult.unchanged();
    }
    if (!posts.beginWrite(siteUrl, postId)) {
      return const SolvedChangeResult.busy();
    }
    try {
      PluginWriteCredential credential;
      try {
        credential = await requests.writeCredentialFor(siteUrl);
      } on WriteException catch (error) {
        return SolvedChangeResult.notSent(error, isCurrent: current());
      } catch (error, stackTrace) {
        return SolvedChangeResult.notSent(
          WriteException(
            WriteFailure.unreachable,
            notSent: true,
            cause: error,
            causeStackTrace: stackTrace,
          ),
          isCurrent: current(),
        );
      }
      if (!current()) return const SolvedChangeResult.inactive();
      if (credential.failure case final failure?) {
        return failure.failure == WriteFailure.unreachable || failure.notSent
            ? SolvedChangeResult.notSent(failure, isCurrent: true)
            : SolvedChangeResult.refused(failure, isCurrent: true);
      }
      final latest = posts.readPost(siteUrl, postId);
      if (latest == null || !canChange(latest, accepted)) {
        return const SolvedChangeResult.unchanged();
      }
      var dispatched = false;
      try {
        // Solved returns an accepted-answer array (or null). Guardian-filtered
        // records remain the source of truth, including a formerly accepted
        // answer on this topic.
        await credential.credentials!.run(() {
          dispatched = true;
          return transport.pluginWriteJson(
            siteUrl: siteUrl,
            path: accepted
                ? '/solution/accept.json'
                : '/solution/unaccept.json',
            method: 'POST',
            apiKey: credential.credentials!.apiKey!,
            body: {'id': postId},
          );
        });
      } on WriteException catch (error) {
        if (!dispatched || error.notSent) {
          return SolvedChangeResult.notSent(error, isCurrent: current());
        }
        return error.failure == WriteFailure.unreachable
            ? SolvedChangeResult.uncertain(error, isCurrent: current())
            : SolvedChangeResult.refused(error, isCurrent: current());
      } catch (error, stackTrace) {
        final failure = WriteException(
          WriteFailure.unreachable,
          notSent: !dispatched,
          cause: error,
          causeStackTrace: stackTrace,
        );
        return dispatched
            ? SolvedChangeResult.uncertain(failure, isCurrent: current())
            : SolvedChangeResult.notSent(failure, isCurrent: current());
      }
      if (!current()) return const SolvedChangeResult.acceptedRetired();
      var postsRefreshed = true;
      try {
        // The action was built with its post's tile, and a reply arriving
        // since does not rebuild that tile.
        final reader = readers.forVisibleTopic(siteUrl, topic.id);
        final stream = reader?.topic?.stream ?? topic.stream;
        reader?.close();
        final refreshIds = <int>{
          postId,
          for (final id in stream)
            if (posts
                    .readPost(siteUrl, id)
                    ?.plugins
                    .get(solvedPostKey)
                    ?.accepted ==
                true)
              id,
        };
        final ids = refreshIds.toList();
        for (var start = 0; start < ids.length; start += 4) {
          if (!current()) return const SolvedChangeResult.acceptedRetired();
          final refreshed = await Future.wait([
            for (final id in ids.skip(start).take(4))
              if (current())
                posts.refreshPost(
                  siteUrl: siteUrl,
                  topicId: topic.id,
                  postId: id,
                  apiKey: credential.credentials!.apiKey,
                  lease: lease,
                ),
          ]);
          if (refreshed.contains(false)) postsRefreshed = false;
        }
        if (!current()) return const SolvedChangeResult.acceptedRetired();
        await topics.reloadTopic(siteUrl, topic.id);
      } on WriteException catch (error) {
        return current()
            ? SolvedChangeResult.acceptedRefreshFailed(error)
            : const SolvedChangeResult.acceptedRetired();
      } catch (error, stackTrace) {
        return current()
            ? SolvedChangeResult.acceptedRefreshFailed(
                WriteException(
                  WriteFailure.unreachable,
                  cause: error,
                  causeStackTrace: stackTrace,
                ),
              )
            : const SolvedChangeResult.acceptedRetired();
      }
      if (!current()) return const SolvedChangeResult.acceptedRetired();
      return postsRefreshed
          ? const SolvedChangeResult.applied()
          : const SolvedChangeResult.acceptedRefreshFailed(
              WriteException(WriteFailure.unreachable),
            );
    } finally {
      lease.commit(() => posts.endWrite(siteUrl, postId));
    }
  }
}
