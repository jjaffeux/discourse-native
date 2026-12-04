import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import 'composer_draft.dart';
import 'json.dart';

@immutable
class UserDraftPage {
  const UserDraftPage({required this.drafts, required this.rawItemCount});

  final List<UserDraft> drafts;

  /// Rows consumed before rejecting malformed entries or deduplicating keys.
  final int rawItemCount;
}

@immutable
class UserDraft {
  const UserDraft({
    required this.key,
    required this.sequence,
    required this.data,
    this.createdAt,
    this.topicId,
    this.title,
    this.slug,
    this.categoryId,
    this.archetype,
  }) : _excerpt = null;

  UserDraft._parsed({
    required this.key,
    required this.sequence,
    required this.data,
    this.createdAt,
    this.topicId,
    this.title,
    this.slug,
    this.categoryId,
    this.archetype,
  }) : _excerpt = _normalizeExcerpt(data?.reply ?? '');

  factory UserDraft.fromJson(Map<String, dynamic> json) {
    final data = switch (json['data']) {
      final String value => ComposerDraft.decode(value),
      final Map<String, dynamic> value => ComposerDraft.fromJson(value),
      _ => null,
    };
    return UserDraft._parsed(
      key: jsonString(json['draft_key']),
      sequence: jsonInt(json['sequence']),
      data: data,
      createdAt: jsonDate(json['created_at']),
      topicId: jsonIntOrNull(json['topic_id']),
      title: jsonText(json['title']),
      slug: jsonText(json['slug']),
      categoryId: jsonIntOrNull(json['category_id']),
      archetype: jsonText(json['archetype']),
    );
  }

  final String key;
  final int sequence;
  final ComposerDraft? data;
  final DateTime? createdAt;
  final int? topicId;
  final String? title;
  final String? slug;
  final int? categoryId;
  final String? archetype;
  final String? _excerpt;

  static const int _maximumExcerptCodeUnits = 512;
  static final RegExp _excerptTokens = RegExp(
    r'([!-~]{2,128}|\S)|\s+',
    unicode: true,
  );

  int? get displayCategoryId => categoryId ?? data?.categoryId;

  bool get isNewTopic => key.startsWith(ComposerDraft.newTopicDraftKey);

  bool get isNewPrivateMessage =>
      key.startsWith(ComposerDraft.newPrivateMessageDraftKey);

  bool get isPrivateMessage =>
      isNewPrivateMessage || archetype == 'private_message';

  bool get isEdit => key.startsWith('edit_topic') || (data?.isEdit ?? false);

  bool get canResume =>
      data != null &&
      (isNewTopic || isNewPrivateMessage || (!isEdit && topicId != null));

  String get displayTitle {
    for (final value in [
      if (isNewTopic || isNewPrivateMessage) data?.title,
      title,
      data?.title,
    ]) {
      if (value != null && value.trim().isNotEmpty) return value;
    }
    return isNewPrivateMessage ? appL10n.newMessage : appL10n.untitledDraft;
  }

  String get kindLabel {
    if (isNewPrivateMessage) {
      return appL10n.newPersonalMessageDraft;
    }
    if (isNewTopic) return appL10n.newTopicDraft;
    if (isEdit) return appL10n.editTopicDraft;
    if (isPrivateMessage) return appL10n.personalMessageDraft;
    return appL10n.replyDraft;
  }

  String get excerpt => _excerpt ?? _normalizeExcerpt(data?.reply ?? '');

  static String _normalizeExcerpt(String source) {
    final excerpt = StringBuffer();
    final pendingWhitespace = StringBuffer();
    for (final token in _excerptTokens.allMatches(source)) {
      final scalar = token.group(1);
      if (scalar == null || scalar.trim().isEmpty) {
        if (excerpt.isNotEmpty &&
            excerpt.length + pendingWhitespace.length <=
                _maximumExcerptCodeUnits) {
          pendingWhitespace.write(scalar ?? ' ');
        }
        continue;
      }
      excerpt.write(pendingWhitespace);
      pendingWhitespace.clear();
      final available = _maximumExcerptCodeUnits + 1 - excerpt.length;
      if (available > 0 && scalar.length > available && scalar.length > 2) {
        excerpt.write(scalar.substring(0, available));
      } else {
        excerpt.write(scalar);
      }
      if (excerpt.length > _maximumExcerptCodeUnits) break;
    }
    final normalized = excerpt.toString();
    var length = 0;
    var visibleLength = 0;
    for (final character in normalized.characters) {
      if (length + character.length > _maximumExcerptCodeUnits) break;
      length += character.length;
      if (character.trimRight() == character) visibleLength = length;
    }
    return normalized.substring(0, visibleLength);
  }
}
