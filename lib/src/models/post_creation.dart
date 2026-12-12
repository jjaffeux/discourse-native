import 'package:flutter/foundation.dart';

import 'json.dart';
import 'plugin_data.dart';
import 'post.dart';

enum PostOutcome { created, enqueued }

@immutable
class PostCreation {
  const PostCreation({
    required this.outcome,
    this.post,
    this.draftSequence,
    this.message,
    this.topicId,
    this.topicSlug,
    this.topicTitle,
  });

  factory PostCreation.fromJson(
    Map<String, dynamic> json,
    String siteUrl, {
    PluginDataDecoder extensions = const EmptyPluginDataDecoder(),
  }) {
    // Only the envelope carries an action. A bare post was published.
    final post = switch (json['post']) {
      final Map<String, dynamic> post => post,
      _ when json.containsKey('id') => json,
      _ => null,
    };

    return PostCreation(
      outcome: json['action'] == 'enqueued'
          ? PostOutcome.enqueued
          : PostOutcome.created,
      post: post == null
          ? null
          : Post.fromJson(post, siteUrl, extensions: extensions),
      // Creation bumps the draft sequence on the post. Reusing the old
      // sequence would make the next draft save fail with a 409.
      draftSequence: jsonIntOrNull(post?['draft_sequence']),
      message: jsonText(json['message']),
      topicId:
          jsonIntOrNull(post?['topic_id']) ?? jsonIntOrNull(json['topic_id']),
      topicSlug: jsonText(post?['topic_slug']) ?? jsonText(json['topic_slug']),
      topicTitle:
          jsonText(post?['topic_title']) ?? jsonText(json['topic_title']),
    );
  }

  final PostOutcome outcome;

  final Post? post;

  final int? draftSequence;

  final String? message;

  final int? topicId;
  final String? topicSlug;
  final String? topicTitle;

  bool get isEnqueued => outcome == PostOutcome.enqueued;
}
