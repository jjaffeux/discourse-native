import 'package:discourse_cooking/emoji_unicode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

const siteEmojiNameCharacterClass =
    r'[\p{Alphabetic}\p{Mark}\p{Decimal_Number}_+\-]';

final siteEmojiShortcodePattern = RegExp(
  ':($siteEmojiNameCharacterClass+(?::t[1-6])?):',
  unicode: true,
);

final _emojiWordEnd = RegExp(
  r'[\p{Alphabetic}\p{Mark}\p{Decimal_Number}]$',
  unicode: true,
);
final _emojiWordStart = RegExp(
  r'^[\p{Alphabetic}\p{Mark}\p{Decimal_Number}]',
  unicode: true,
);
final _emojiBackticks = RegExp(r'`+');

Iterable<({int start, int end})> _emojiLiteralCodeRanges(String text) sync* {
  final runs = _emojiBackticks.allMatches(text).toList();
  if (runs.length < 2) return;
  final next = List<int?>.filled(runs.length, null);
  final byWidth = <int, int>{};
  for (var index = runs.length - 1; index >= 0; index--) {
    final width = runs[index].end - runs[index].start;
    next[index] = byWidth[width];
    byWidth[width] = index;
  }
  for (var index = 0; index < runs.length; index++) {
    final opening = runs[index];
    var slashes = 0;
    for (var at = opening.start - 1; at >= 0 && text[at] == '\\'; at--) {
      slashes++;
    }
    if (slashes.isOdd) continue;
    final closing = next[index];
    if (closing == null) continue;
    yield (start: opening.start, end: runs[closing].end);
    index = closing;
  }
}

/// Shortcodes in plain presentation text share the composer's word boundary
/// and leave backtick-delimited code literal, including multiline fences.
Iterable<RegExpMatch> siteEmojiShortcodeMatches(String text) sync* {
  Iterator<({int start, int end})>? code;
  bool? hasCode;
  for (final match in siteEmojiShortcodePattern.allMatches(text)) {
    if (match.start > 0 &&
        _emojiWordEnd.hasMatch(
          text.substring((match.start - 2).clamp(0, match.start), match.start),
        )) {
      continue;
    }
    if (match.end < text.length &&
        _emojiWordStart.hasMatch(
          text.substring(match.end, (match.end + 2).clamp(0, text.length)),
        )) {
      continue;
    }
    if (hasCode == null) {
      if (text.contains('`')) code = _emojiLiteralCodeRanges(text).iterator;
      hasCode = code?.moveNext() ?? false;
    }
    while (hasCode! && code!.current.end <= match.start) {
      hasCode = code.moveNext();
    }
    if (hasCode && code!.current.start < match.end) continue;
    yield match;
  }
}

Iterable<({int start, int end, String name})> siteUnicodeEmojiMatches(
  String text,
) sync* {
  if (!text.codeUnits.any((unit) => unit > 0x7f)) return;
  final code = _emojiLiteralCodeRanges(text).iterator;
  var inCode = code.moveNext();
  var end = 0;
  for (final glyph in text.characters) {
    final start = end;
    end += glyph.length;
    final name =
        discourseEmojiUnicode[glyph] ??
        (glyph.endsWith('\uFE0F')
            ? discourseEmojiUnicode[glyph.substring(0, glyph.length - 1)]
            : null);
    if (name == null) continue;
    while (inCode && code.current.end <= start) {
      inCode = code.moveNext();
    }
    if (!inCode || code.current.start >= end) {
      yield (start: start, end: end, name: name);
    }
  }
}

enum EmojiSkinTone {
  neutral(null),
  t2(2),
  t3(3),
  t4(4),
  t5(5),
  t6(6);

  const EmojiSkinTone(this.number);

  final int? number;

  String get code => number == null ? 'neutral' : 't$number';

  String get shortcodeSuffix => number == null ? '' : ':t$number';

  static EmojiSkinTone fromCode(Object? value) => switch (value) {
    't2' || 2 => t2,
    't3' || 3 => t3,
    't4' || 4 => t4,
    't5' || 5 => t5,
    't6' || 6 => t6,
    _ => neutral,
  };
}

@immutable
class SiteEmoji {
  const SiteEmoji({
    required this.name,
    required this.url,
    this.tonable = false,
    this.animated = false,
  });

  final String name;
  final String url;
  final bool tonable;
  final bool animated;

  static final _animatedPath = RegExp(r'/images/emoji/[^/]+/(.+)\.[^/.]+$');

  /// The animation shares the static asset's origin, subfolder and skin tone.
  /// Upload-backed custom emoji never match the standard emoji asset path.
  String? animatedUrlFor(EmojiSkinTone tone) {
    if (!animated) return null;
    final uri = Uri.tryParse(urlFor(tone));
    if (uri == null) return null;
    final match = _animatedPath.firstMatch(uri.path);
    if (match == null) return null;
    final prefix = uri.path.substring(0, match.start);
    return uri
        .replace(path: '$prefix/images/emoji/noto_animated/${match[1]}.avif')
        .toString();
  }

  String codeFor(EmojiSkinTone tone) =>
      !tonable || tone == EmojiSkinTone.neutral
      ? name
      : '$name${tone.shortcodeSuffix}';

  String urlFor(EmojiSkinTone tone) {
    final toneNumber = tone.number;
    if (!tonable || toneNumber == null) return url;

    final uri = Uri.tryParse(url);
    if (uri == null || uri.path.isEmpty) return url;
    final path = uri.path;
    final slash = path.lastIndexOf('/');
    final dot = path.lastIndexOf('.');
    final tonedPath = dot > slash
        ? '${path.substring(0, dot)}/$toneNumber${path.substring(dot)}'
        : '${path.endsWith('/') ? path.substring(0, path.length - 1) : path}/$toneNumber';
    return uri.replace(path: tonedPath).toString();
  }

  int? rank(String query) {
    if (name == query) return 0;
    if (name.startsWith(query)) return 1;
    if (name.contains(query)) return 2;
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SiteEmoji &&
          other.name == name &&
          other.url == url &&
          other.tonable == tonable &&
          other.animated == animated);

  @override
  int get hashCode => Object.hash(name, url, tonable, animated);
}

@immutable
final class SiteEmojiGroup {
  factory SiteEmojiGroup({
    required String id,
    required Iterable<SiteEmoji> emojis,
  }) => SiteEmojiGroup._(id, List<SiteEmoji>.unmodifiable(emojis));

  const SiteEmojiGroup._(this.id, this.emojis);

  final String id;
  final List<SiteEmoji> emojis;

  bool get isEmpty => emojis.isEmpty;
  bool get isNotEmpty => emojis.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SiteEmojiGroup &&
          other.id == id &&
          listEquals(other.emojis, emojis));

  @override
  int get hashCode => Object.hash(id, Object.hashAll(emojis));
}

@immutable
final class SiteEmojiCatalog {
  factory SiteEmojiCatalog({required Iterable<SiteEmojiGroup> groups}) {
    final immutableGroups = List<SiteEmojiGroup>.unmodifiable(groups);
    final all = List<SiteEmoji>.unmodifiable(
      immutableGroups.expand((group) => group.emojis),
    );
    final byName = <String, SiteEmoji>{};
    for (final emoji in all) {
      // Malformed duplicate rows must not silently replace the first artwork
      // the server placed in its authoritative group order.
      byName.putIfAbsent(emoji.name, () => emoji);
    }
    return SiteEmojiCatalog._(
      immutableGroups,
      all,
      Map<String, SiteEmoji>.unmodifiable(byName),
      List<SiteEmoji>.unmodifiable(
        byName.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
    );
  }

  const SiteEmojiCatalog._(
    this.groups,
    this.all,
    this.byName,
    this.alphabetical,
  );

  static final empty = SiteEmojiCatalog(groups: const []);

  final List<SiteEmojiGroup> groups;
  final List<SiteEmoji> all;
  final Map<String, SiteEmoji> byName;

  final List<SiteEmoji> alphabetical;

  bool get isEmpty => all.isEmpty;
  bool get isNotEmpty => all.isNotEmpty;

  SiteEmoji? emojiNamed(String name) => byName[name];

  static final _toneSuffix = RegExp(r':t([1-6])$');

  static (String, EmojiSkinTone) _parseCode(String code) {
    final toned = _toneSuffix.firstMatch(code);
    if (toned == null) return (code, EmojiSkinTone.neutral);
    return (
      code.substring(0, toned.start),
      EmojiSkinTone.fromCode(int.parse(toned.group(1)!)),
    );
  }

  /// The artwork the server listed for [code], so every surface that draws
  /// it shares one image cache entry with the picker and with cooked posts.
  String? urlFor(String code) {
    final (name, tone) = _parseCode(code);
    return emojiNamed(name)?.urlFor(tone);
  }

  String? animatedUrlFor(String code, {String? staticUrl}) {
    final (name, tone) = _parseCode(code);
    final emoji =
        emojiNamed(name) ??
        (staticUrl == null
            ? null
            : all
                  .where((entry) => entry.urlFor(tone) == staticUrl)
                  .firstOrNull);
    return emoji?.animatedUrlFor(tone);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SiteEmojiCatalog && listEquals(other.groups, groups));

  @override
  int get hashCode => Object.hashAll(groups);
}
