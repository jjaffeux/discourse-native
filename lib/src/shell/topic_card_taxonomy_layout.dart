import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The mockup's category/tag budget, independent of the interactive links.
@immutable
class TopicCardTaxonomyLayout {
  const TopicCardTaxonomyLayout({
    required this.abridged,
    required this.leaf,
    required this.visibleTags,
    required this.stub,
    required this.remainingTags,
  });

  @override
  bool operator ==(Object other) =>
      other is TopicCardTaxonomyLayout &&
      other.abridged == abridged &&
      other.leaf == leaf &&
      other.visibleTags == visibleTags &&
      other.stub == stub &&
      other.remainingTags == remainingTags;

  @override
  int get hashCode =>
      Object.hash(abridged, leaf, visibleTags, stub, remainingTags);
  final bool abridged;
  final String leaf;
  final int visibleTags;
  final String? stub;
  final int remainingTags;

  static TopicCardTaxonomyLayout calculate({
    required double width,
    required double countsWidth,
    required List<String> categories,
    required List<String> tags,
    required double Function(String) measure,
    List<double>? categoryMarkWidths,
  }) {
    assert(
      categoryMarkWidths == null ||
          categoryMarkWidths.length == categories.length,
    );
    final widths = <String, double>{};
    final measureText = measure;
    measure = (text) => widths.putIfAbsent(text, () => measureText(text));
    const gap = 5.0;
    // Keep the mockup's minimum, but allow for scaled text and multi-digit +N.
    final plus = math.max(16.0, measure('+${tags.length}'));
    final marks = categoryMarkWidths ?? List.filled(categories.length, 9.0);
    double pathWidth(List<String> path, List<double> marks, bool lead) {
      if (path.isEmpty) return 0;
      return path.fold(0.0, (sum, name) => sum + measure(name)) +
          marks.fold(0.0, (sum, width) => sum + (width > 0 ? width + gap : 0)) +
          (7 + 2 * gap) * (path.length - 1 + (lead ? 1 : 0)) +
          (lead ? measure('…') : 0);
    }

    final runWidth = math.max(0.0, width - countsWidth);
    final allTagsWidth =
        tags.fold(0.0, (sum, tag) => sum + measure('#$tag')) +
        math.max(0, tags.length - 1) * gap;
    // Keep the 55% share when space is tight, but let the path use any
    // room the complete set of tags would leave empty.
    final budget = tags.isEmpty
        ? runWidth
        : math.max(runWidth * .55, runWidth - gap - allTagsWidth);
    final abridged =
        categories.length > 1 && pathWidth(categories, marks, false) > budget;
    final path = abridged
        ? categories.sublist(categories.length - 1)
        : categories;
    final leaf = path.isEmpty ? '' : path.last;
    final chrome = path.isEmpty
        ? 0.0
        : pathWidth(path, abridged ? [marks.last] : marks, abridged) -
              measure(leaf);
    final clipTo = math.max(
      0.0,
      math.min(
        math.max(82.0, budget - chrome),
        runWidth -
            chrome -
            (tags.isEmpty ? 0 : gap + math.min(plus, allTagsWidth)),
      ),
    );
    final clipped = _clip(leaf, clipTo, measure, middle: true);
    final pathRoom = path.isEmpty ? 0.0 : chrome + measure(clipped) + gap;
    var available = runWidth - pathRoom;
    var fits = tags.length;
    String? stub;
    if (allTagsWidth > available) {
      fits = 0;
      while (fits < tags.length) {
        final next = measure('#${tags[fits]}') + gap;
        if (next + plus > available) break;
        available -= next;
        fits++;
      }
      // The final partial tag does not need a +N after it.
      if (fits + 1 < tags.length) available -= gap + plus;
      if (fits < tags.length && available >= 30) {
        final label = _clip(
          '#${tags[fits]}',
          available,
          measure,
          middle: false,
        );
        if (label.isNotEmpty && label != '#…') stub = label;
      }
    }
    return TopicCardTaxonomyLayout(
      abridged: abridged,
      leaf: clipped,
      visibleTags: fits,
      stub: stub,
      remainingTags: tags.length - fits - (stub == null ? 0 : 1),
    );
  }

  static String _clip(
    String text,
    double width,
    double Function(String) measure, {
    required bool middle,
  }) {
    if (measure(text) <= width) return text;
    final chars = text.characters.toList();
    var low = 1;
    var high = middle ? chars.length - 1 : chars.length;
    var best = middle ? '…' : '';
    while (low <= high) {
      final kept = (low + high) ~/ 2;
      final candidate = middle
          ? '${chars.take((kept + 1) ~/ 2).join()}…${chars.skip(chars.length - kept ~/ 2).join()}'
          : '${chars.take(kept).join()}…';
      if (measure(candidate) <= width) {
        best = candidate;
        low = kept + 1;
      } else {
        high = kept - 1;
      }
    }
    return best;
  }
}
