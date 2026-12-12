import 'package:discourse_native/discourse_plugin_contracts.dart';

import 'boards_data.dart';

final class BoardsApi {
  const BoardsApi(this.transport);
  final PluginApiTransport transport;

  Future<Map<String, dynamic>> _get(
    String site,
    String path,
    PluginRequestCredentials credentials,
  ) => transport.pluginGetJson(
    siteUrl: site,
    path: '/boards/api/$path',
    apiKey: credentials.apiKey,
    clientId: credentials.clientId,
  );

  Future<List<BoardSnapshot>> list(
    String site,
    PluginRequestCredentials credentials, {
    int? topicId,
  }) async {
    final path = switch (topicId) {
      final id? =>
        'boards/available.json?allowed_permissions=edit,manage&topic_id=$id',
      null when credentials.apiKey == null =>
        'boards.json?allowed_permissions=view',
      null => 'boards.json',
    };
    final json = await _get(site, path, credentials);
    final boards = json['boards'];
    if (boards is! List) {
      throw const FormatException('Invalid board directory');
    }
    return List.unmodifiable([
      for (final raw in boards) ?BoardSnapshot.decode(raw),
    ]);
  }

  Future<BoardSnapshot> read(
    String site,
    int id,
    PluginRequestCredentials credentials,
  ) async {
    final json = await _get(site, 'boards/$id.json', credentials);
    final board = BoardSnapshot.decode(json['board'], columns: json['columns']);
    if (board == null || board.id != id || json['columns'] is! List) {
      throw const FormatException('Invalid board response');
    }
    return board;
  }

  Future<BoardCard> readStandaloneCard(
    String site,
    int boardId,
    int cardId,
    PluginRequestCredentials credentials,
  ) async {
    try {
      final json = await _get(
        site,
        'boards/$boardId/cards/$cardId.json',
        credentials,
      );
      final card = BoardCard.decode(json['card']);
      if (card == null ||
          card.id != cardId ||
          card.kind != BoardCardKind.standalone) {
        throw const FormatException('Invalid standalone card response');
      }
      return card;
    } on SiteLookupException catch (error) {
      if (error.statusCode != 404) rethrow;
      // Older versions only serve raw notes with the board. Recheck access
      // and card existence there instead of showing the cached snapshot.
      final board = await read(site, boardId, credentials);
      final card = board.card(cardId);
      if (card == null || card.kind != BoardCardKind.standalone) rethrow;
      return card;
    }
  }

  Future<BoardConstraintCheck> constraints(
    String site,
    int boardId,
    int topicId,
    int columnId,
    PluginRequestCredentials credentials,
  ) async {
    final json = await write(
      site,
      'boards/$boardId/check-constraint-mismatches',
      credentials,
      method: 'PUT',
      body: {'topic_id': topicId, 'target_column_id': columnId},
    );
    return BoardConstraintCheck(
      categoryIds: boardIds(json['categories_needed']),
      tagNames: boardTexts(json['tags_needed']),
    );
  }

  Future<Map<String, dynamic>> write(
    String site,
    String path,
    PluginRequestCredentials credentials, {
    required String method,
    required Map<String, Object?> body,
  }) {
    final key = credentials.apiKey;
    if (key == null) throw const WriteException(WriteFailure.forbidden);
    return transport.pluginWriteJson(
      siteUrl: site,
      path: '/boards/api/$path',
      apiKey: key,
      clientId: credentials.clientId,
      method: method,
      body: body,
    );
  }
}
