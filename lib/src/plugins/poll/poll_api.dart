import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'poll.dart';
import 'polls_api.dart';

final class PollApi implements PollsApi {
  const PollApi(this._transport);

  final PluginApiTransport _transport;

  @override
  Future<PollVoteResponse> votePoll({
    required String siteUrl,
    required String apiKey,
    required int postId,
    required String pollName,
    required List<String> options,
    String? clientId,
  }) async {
    _requirePositiveId(postId);
    final body = await _transport.pluginWriteJson(
      siteUrl: siteUrl,
      path: '/polls/vote.json',
      method: 'PUT',
      apiKey: apiKey,
      body: {'post_id': postId, 'poll_name': pollName, 'options': options},
      clientId: clientId,
    );
    return _response(
      body,
      siteUrl: siteUrl,
      pollName: pollName,
      requireVote: true,
    );
  }

  @override
  Future<PollVoteResponse> removePollVote({
    required String siteUrl,
    required String apiKey,
    required int postId,
    required String pollName,
    String? clientId,
  }) async {
    _requirePositiveId(postId);
    final body = await _transport.pluginWriteJson(
      siteUrl: siteUrl,
      path: '/polls/vote.json',
      method: 'DELETE',
      apiKey: apiKey,
      body: {'post_id': postId, 'poll_name': pollName},
      clientId: clientId,
    );
    return _response(
      body,
      siteUrl: siteUrl,
      pollName: pollName,
      requireVote: false,
    );
  }

  static PollVoteResponse _response(
    Map<String, dynamic> body, {
    required String siteUrl,
    required String pollName,
    required bool requireVote,
  }) {
    final rawPoll = body['poll'];
    final vote = requireVote ? body['vote'] : null;
    if (rawPoll is! Map<String, dynamic> ||
        rawPoll['name'] is! String ||
        rawPoll['type'] is! String ||
        rawPoll['status'] is! String ||
        rawPoll['results'] is! String ||
        rawPoll['chart_type'] is! String ||
        (requireVote && vote is! List)) {
      throw const WriteException(WriteFailure.unreachable);
    }
    final options = rawPoll['options'];
    if (options is! List) {
      throw const WriteException(WriteFailure.unreachable);
    }

    final poll = Poll.fromJson(rawPoll, siteUrl, selection: vote);
    if (poll == null ||
        poll.name != pollName ||
        poll.options.length != options.length) {
      throw const WriteException(WriteFailure.unreachable);
    }
    if (vote is List &&
        poll.type != PollType.rankedChoice &&
        poll.selection.optionIds.length != vote.length) {
      throw const WriteException(WriteFailure.unreachable);
    }
    return PollVoteResponse(poll: poll, selection: poll.selection);
  }

  static void _requirePositiveId(int value) {
    if (value <= 0) {
      throw RangeError.value(value, 'postId', 'Must be positive.');
    }
  }
}
