import 'dart:ui' show Color;

import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:flutter/foundation.dart' show listEquals;

const boardsPluginId = PluginId('boards');
const boardsSettingsKey = PluginDataKey<BoardsSettings>(
  owner: 'boards',
  name: 'settings',
);
const boardsCanManageKey = PluginDataKey<bool>(
  owner: 'boards',
  name: 'can_manage',
);
const boardsMembershipKey = PluginDataKey<BoardMemberships>(
  owner: 'boards',
  name: 'topic',
);

Map<String, dynamic> boardObject(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};
int? boardInt(Object? value) => value is int && value > 0 ? value : null;
String boardText(Object? value) => value is String ? value : '';
Color? boardColumnColor(String value) {
  final hex = value.startsWith('#') ? value.substring(1) : value;
  final rgb = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
  return rgb == null ? null : Color(0xff000000 | rgb);
}

DateTime? boardDate(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
List<int> boardIds(Object? value) => value is List
    ? List.unmodifiable(value.whereType<int>().where((id) => id > 0))
    : const [];
List<String> boardTexts(Object? value) =>
    value is List ? List.unmodifiable(value.whereType<String>()) : const [];

final class BoardsSettings {
  const BoardsSettings({this.enabled = false});
  final bool enabled;

  @override
  bool operator ==(Object other) =>
      other is BoardsSettings && other.enabled == enabled;

  @override
  int get hashCode => enabled.hashCode;
}

final class BoardsSettingsCodec
    extends PluginDataPersistenceCodec<BoardsSettings> {
  const BoardsSettingsCodec();
  @override
  PluginDataKey<BoardsSettings> get key => boardsSettingsKey;
  @override
  BoardsSettings decode(Object? value) =>
      BoardsSettings(enabled: boardObject(value)['enabled'] == true);
  @override
  Object encode(BoardsSettings value) => {'enabled': value.enabled};
}

enum BoardCardKind { topic, standalone, unsupported }

enum BoardColumnOrder { priority, recency, unsupported }

final class BoardCard {
  BoardCard._(
    this.id,
    this.columnId,
    this.kind,
    this.title,
    this.notes,
    this.cookedNotes,
    this.topicId,
    this.categoryId,
    this.tags,
    this.position,
    this.assignee,
    this.closed,
    this.imageUrl,
    this.recencyAt,
    this.activityAt,
    this.activityUser,
    this.assignees,
  );
  static BoardCard? decode(Object? value) {
    final json = boardObject(value);
    final id = boardInt(json['id']);
    final column = boardInt(json['column_id']);
    if (id == null || column == null) return null;
    final kind = switch (json['card_type']) {
      'topic' => BoardCardKind.topic,
      'floater' => BoardCardKind.standalone,
      _ => BoardCardKind.unsupported,
    };
    final topic = boardObject(json['topic']);
    if (kind == BoardCardKind.topic &&
        (boardInt(topic['id']) == null ||
            boardInt(topic['id']) != boardInt(json['topic_id']))) {
      return null;
    }
    final assignment = boardObject(
      kind == BoardCardKind.topic
          ? topic['assigned_to_user'] ?? topic['assigned_to_group']
          : json['assigned_to'],
    );
    return BoardCard._(
      id,
      column,
      kind,
      boardText(
        kind == BoardCardKind.topic
            ? topic['unicode_title'] ?? topic['title']
            : json['unicode_title'] ?? json['title'],
      ),
      boardText(json['notes']),
      boardText(json['cooked_notes']),
      boardInt(json['topic_id']),
      boardInt(topic['category_id']),
      kind == BoardCardKind.topic
          ? boardTexts(topic['tags'])
          : List.unmodifiable(
              (json['tags'] is List ? json['tags'] as List : const <Object?>[])
                  .map((tag) => boardText(boardObject(tag)['name']))
                  .where((tag) => tag.isNotEmpty),
            ),
      json['position'] is int ? json['position'] as int : 0,
      boardText(assignment['username'] ?? assignment['name']),
      topic['closed'] == true,
      boardText(topic['image_url']),
      boardDate(json['recency_at']),
      boardDate(json['recency_at']) ??
          boardDate(
            kind == BoardCardKind.topic
                ? topic['bumped_at']
                : json['created_at'],
          ),
      BoardCreator.decode(
        kind == BoardCardKind.topic ? topic['last_poster'] : json['created_by'],
      ),
      List.unmodifiable([
        for (final raw
            in kind == BoardCardKind.topic &&
                    topic['all_assigned_users'] is List &&
                    (topic['all_assigned_users'] as List).isNotEmpty
                ? topic['all_assigned_users'] as List
                : [assignment])
          ?BoardCreator.decode(raw),
      ]),
    );
  }

  final int id, columnId;
  final BoardCardKind kind;
  final String title, notes, cookedNotes, assignee;
  final int? topicId, categoryId;
  final List<String> tags;
  final int position;
  final bool closed;
  final String imageUrl;
  final DateTime? recencyAt, activityAt;
  final BoardCreator? activityUser;
  final List<BoardCreator> assignees;
}

final class BoardColumn {
  BoardColumn._(
    this.id,
    this.title,
    this.order,
    this.cards,
    this.tagName,
    this.moveCategoryId,
    this.moveAssigned,
    this.moveStatus,
    this.icon,
    this.color,
  );
  static BoardColumn? decode(Object? value) {
    final json = boardObject(value);
    final id = boardInt(json['id']);
    if (id == null) return null;
    return BoardColumn._(
      id,
      boardText(json['unicode_title'] ?? json['title']),
      switch (json['default_sort']) {
        'priority' || null => BoardColumnOrder.priority,
        'recency' => BoardColumnOrder.recency,
        _ => BoardColumnOrder.unsupported,
      },
      List.unmodifiable([
        for (final card
            in json['cards'] is List
                ? json['cards'] as List
                : const <Object?>[])
          if (BoardCard.decode(card) case final value?)
            if (value.columnId == id) value,
      ]),
      boardText(json['tag_name']),
      boardInt(json['move_to_category_id']),
      boardText(json['move_to_assigned']),
      boardText(json['move_to_status']),
      boardText(json['icon']),
      boardText(json['color']),
    );
  }

  final int id;
  final String title;
  final BoardColumnOrder order;
  final List<BoardCard> cards;
  final String tagName, moveAssigned, moveStatus, icon, color;
  final int? moveCategoryId;
}

final class BoardCreator {
  const BoardCreator({required this.username, required this.avatarTemplate});

  static BoardCreator? decode(Object? value) {
    final json = boardObject(value);
    final username = boardText(json['username']);
    if (username.isEmpty) return null;
    return BoardCreator(
      username: username,
      avatarTemplate: boardText(json['avatar_template']),
    );
  }

  final String username, avatarTemplate;
}

final class BoardSnapshot {
  BoardSnapshot._(
    this.id,
    this.name,
    this.slug,
    this.descriptionExcerpt,
    this.descriptionCooked,
    this.archived,
    this.canWrite,
    this.canManage,
    this.requireConfirmation,
    this.columns,
    this.categoryIds,
    this.tagNames,
    this.showTags,
    this.showThumbnail,
    this.detailed,
    this.createdBy,
    this.anonymousCanRead,
  );
  static BoardSnapshot? decode(Object? value, {Object? columns}) {
    final json = boardObject(value);
    final id = boardInt(json['id']);
    if (id == null) return null;
    final rawColumns = columns ?? json['columns'];
    return BoardSnapshot._(
      id,
      boardText(json['unicode_name'] ?? json['name']),
      boardText(json['slug']),
      boardText(json['description_excerpt']),
      boardText(json['description_cooked']),
      json['archived'] == true,
      json['can_write'] == true && json['archived'] != true,
      json['can_manage'] == true && json['archived'] != true,
      json['require_confirmation'] == true,
      List.unmodifiable([
        for (final raw in rawColumns is List ? rawColumns : const [])
          ?BoardColumn.decode(raw),
      ]),
      boardIds(json['category_ids']),
      boardTexts(json['tag_names']),
      json['show_tags'] == true,
      json['show_topic_thumbnail'] == true,
      json['card_style'] != 'simple',
      BoardCreator.decode(json['created_by']),
      json['anonymous_can_read'] is bool
          ? json['anonymous_can_read'] as bool
          : null,
    );
  }

  final int id;
  final String name, slug;
  final String descriptionExcerpt, descriptionCooked;
  final bool archived, canWrite, canManage, requireConfirmation;
  final bool showTags, showThumbnail, detailed;
  final BoardCreator? createdBy;
  final bool? anonymousCanRead;
  final List<BoardColumn> columns;
  final List<int> categoryIds;
  final List<String> tagNames;
  BoardCard? card(int id) => columns
      .expand((column) => column.cards)
      .where((card) => card.id == id)
      .firstOrNull;
  BoardColumn? column(int id) =>
      columns.where((column) => column.id == id).firstOrNull;
}

sealed class CardPlacement {
  const CardPlacement();
}

final class PlaceFirst extends CardPlacement {
  const PlaceFirst();
}

final class PlaceLast extends CardPlacement {
  const PlaceLast();
}

final class PlaceAfter extends CardPlacement {
  const PlaceAfter(this.cardId);
  final int cardId;
}

Map<String, Object?> boardPlacement(
  BoardSnapshot board,
  BoardCard card,
  BoardColumn target,
  CardPlacement placement,
) {
  if (target.order != BoardColumnOrder.priority) return const {};
  return switch (placement) {
    PlaceFirst() => {'after_card_id': null},
    PlaceAfter(:final cardId) => {'after_card_id': cardId},
    PlaceLast() when card.columnId == target.id => {
      if (target.cards.where((other) => other.id != card.id).lastOrNull
          case final last?)
        'after_card_id': last.id,
    },
    PlaceLast() => const {},
  };
}

/// Where dropping [card] at [index] among [target]'s cards places it, or null
/// when the drop leaves the card where it is. [index] counts the target's cards
/// with [card] left out, so a card released over its own slot resolves to the
/// position it already holds. A recency column orders its own cards, so a card
/// from another column lands wherever the server puts it and a card already in
/// the column has nowhere to go.
CardPlacement? boardDropPlacement(
  BoardCard card,
  BoardColumn target,
  int index,
) {
  final home = card.columnId == target.id;
  switch (target.order) {
    case BoardColumnOrder.unsupported:
      return null;
    case BoardColumnOrder.recency:
      return home ? null : const PlaceLast();
    case BoardColumnOrder.priority:
      if (home &&
          target.cards.indexWhere((other) => other.id == card.id) == index) {
        return null;
      }
      final others = [
        for (final other in target.cards)
          if (other.id != card.id) other,
      ];
      if (index <= 0 || others.isEmpty) return const PlaceFirst();
      return PlaceAfter(
        others[index > others.length ? others.length - 1 : index - 1].id,
      );
  }
}

final class BoardConstraintCheck {
  const BoardConstraintCheck({
    this.categoryIds = const [],
    this.tagNames = const [],
  });
  final List<int> categoryIds;
  final List<String> tagNames;
  bool get needsRepair => categoryIds.isNotEmpty || tagNames.isNotEmpty;
}

final class BoardRepair {
  const BoardRepair({this.categoryId, this.tagNames = const []});
  final int? categoryId;
  final List<String> tagNames;
  Map<String, Object?> get json => {
    if (categoryId != null) 'category_id': categoryId,
    if (tagNames.isNotEmpty) 'tag_names': tagNames,
  };
}

enum BoardWriteState { saved, refreshNeeded, cancelled, refused, unknown }

final class BoardWriteResult {
  const BoardWriteResult(this.state, [this.error]);
  final BoardWriteState state;
  final String? error;
  bool get saved =>
      state == BoardWriteState.saved || state == BoardWriteState.refreshNeeded;
}

final class BoardMemberships {
  const BoardMemberships(this.values);
  final List<BoardMembership> values;
  static BoardMemberships decode(Object? value) => BoardMemberships(
    List.unmodifiable([
      for (final raw in value is List ? value : const [])
        for (final card
            in boardObject(raw)['cards'] is List
                ? boardObject(raw)['cards'] as List
                : const <Object?>[])
          ?BoardMembership.decode({
            ...boardObject(raw),
            'cards': [card],
          }),
    ]),
  );

  // A topic decoded again from the same payload is unchanged only if its
  // records compare by value; see Topic.merge.
  @override
  bool operator ==(Object other) =>
      other is BoardMemberships && listEquals(other.values, values);

  @override
  int get hashCode => Object.hashAll(values);
}

final class BoardMembership {
  const BoardMembership(
    this.boardId,
    this.name,
    this.slug,
    this.cardId,
    this.columnTitle, {
    this.columnColor = '',
  });
  final int boardId;
  final String name, slug, columnTitle, columnColor;
  final int? cardId;
  static BoardMembership? decode(Object? value) {
    final json = boardObject(value);
    final id = boardInt(json['board_id']);
    if (id == null) return null;
    final cards = json['cards'] is List
        ? json['cards'] as List
        : const <Object?>[];
    final first = boardObject(cards.firstOrNull);
    return BoardMembership(
      id,
      boardText(json['unicode_board_name'] ?? json['board_name']),
      boardText(json['board_slug']),
      boardInt(first['card_id']),
      boardText(first['unicode_column_title'] ?? first['column_title']),
      columnColor: boardText(first['column_color']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BoardMembership &&
      other.boardId == boardId &&
      other.name == name &&
      other.slug == slug &&
      other.cardId == cardId &&
      other.columnTitle == columnTitle &&
      other.columnColor == columnColor;

  @override
  int get hashCode =>
      Object.hash(boardId, name, slug, cardId, columnTitle, columnColor);
}

final class BoardMembershipCodec
    extends PluginDataPersistenceCodec<BoardMemberships> {
  const BoardMembershipCodec();
  @override
  PluginDataKey<BoardMemberships> get key => boardsMembershipKey;
  @override
  BoardMemberships decode(Object? value) => BoardMemberships.decode(value);
  @override
  Object encode(BoardMemberships value) => [
    for (final item in value.values)
      {
        'board_id': item.boardId,
        'board_name': item.name,
        'board_slug': item.slug,
        'cards': [
          {
            'card_id': item.cardId,
            'column_title': item.columnTitle,
            if (item.columnColor.isNotEmpty) 'column_color': item.columnColor,
          },
        ],
      },
  ];
}
