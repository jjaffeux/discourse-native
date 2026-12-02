import 'dart:convert';

import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/plugins/reactions/reaction.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';

Map<String, dynamic> payload({
  List<Map<String, dynamic>>? reactions,
  Map<String, dynamic>? mine,
  bool usedMain = false,
  int userCount = 0,
  bool canAct = true,
  bool canUndo = false,
  bool acted = false,
  int likeCount = 0,
}) => {
  'id': 1,
  'post_number': 1,
  'username': 'sam',
  'cooked': '<p>Hi</p>',
  'actions_summary': [
    {
      'id': 2,
      'count': likeCount,
      if (acted) 'acted': true,
      if (canAct) 'can_act': true,
      if (canUndo) 'can_undo': true,
    },
  ],
  'reactions': ?reactions,
  'current_user_reaction': ?mine,
  'current_user_used_main_reaction': usedMain,
  'reaction_users_count': userCount,
};

Map<String, dynamic> entry(String id, int count) => {
  'id': id,
  'type': 'emoji',
  'count': count,
};

Post postFrom(Map<String, dynamic> json) => Post.fromJson(
  json,
  'https://meta.discourse.org',
  extensions: pluginRegistry,
);

Reactions reactionsOf(Map<String, dynamic> json) => postFrom(json).reactions!;

void main() {
  group('reading reaction counts', () {
    test('normalizes each count without dropping reaction metadata', () {
      final heart = <String, Object?>{'id': 'heart'};
      final mine = <String, Object?>{'id': 'heart', 'can_undo': true};
      final wire = <String, dynamic>{
        'reactions': [heart, entry('clap', 2)],
        'current_user_reaction': mine,
        'current_user_used_main_reaction': true,
      };
      for (final (count, expected) in const <(Object?, int)>[
        (0, 0),
        (7, 7),
        (7.0, 7),
        (7.9, 7),
        (-7.9, -7),
        (null, 0),
        ('7', 0),
        (true, 0),
        (double.nan, 0),
        (double.infinity, 0),
        (double.negativeInfinity, 0),
      ]) {
        heart['count'] = count;
        mine['count'] = count;
        wire['reaction_users_count'] = count;
        final reactions = Reactions.fromJson(wire);

        expect(
          reactions,
          Reactions(
            entries: [
              Reaction(id: 'heart', count: expected),
              const Reaction(id: 'clap', count: 2),
            ],
            mine: Reaction(id: 'heart', count: expected, canUndo: true),
            usedMainReaction: true,
            userCount: expected,
          ),
          reason: 'wire count $count',
        );
      }
    });
  });

  group('reading a post', () {
    test('says nothing at all when the site did not mention reactions', () {
      final post = postFrom({
        'id': 1,
        'post_number': 1,
        'username': 'sam',
        'cooked': '<p>Hi</p>',
      });

      expect(post.reactions, isNull);
      expect(post.hasReactions, isFalse);
      expect(post.canReact, isFalse);
    });

    test('distinguishes a site with reactions from a post with none', () {
      final post = postFrom(payload(reactions: []));

      expect(post.hasReactions, isTrue);
      expect(post.reactions!.isEmpty, isTrue);
    });

    test('reads the row, the reader and the count', () {
      final reactions = reactionsOf(
        payload(
          reactions: [entry('heart', 5), entry('clap', 2)],
          mine: {'id': 'clap', 'type': 'emoji', 'can_undo': true},
          userCount: 7,
        ),
      );

      expect(reactions.entries.map((e) => e.id), ['heart', 'clap']);
      expect(reactions.entries.first.count, 5);
      expect(reactions.mine?.id, 'clap');
      expect(reactions.mine?.canUndo, isTrue);
      expect(reactions.userCount, 7);
    });

    test('keeps post permissions when any reaction count overflows', () {
      final baseline = payload(
        reactions: [entry('heart', 5)],
        mine: {'id': 'heart', 'can_undo': false},
        usedMain: true,
        userCount: 7,
        acted: true,
        canUndo: true,
        likeCount: 3,
      );
      for (final field in [
        'reactions',
        'reaction_users_count',
        'current_user_reaction',
      ]) {
        for (final overflow in ['1e400', '-1e400']) {
          final overflowJson = switch (field) {
            'reactions' => '[{"id":"heart","count":$overflow}]',
            'current_user_reaction' =>
              '{"id":"heart","count":$overflow,"can_undo":false}',
            _ => overflow,
          };
          final post = postFrom({
            ...baseline,
            ...jsonDecode('{"$field":$overflowJson}') as Map<String, dynamic>,
          });

          expect(post.cooked, '<p>Hi</p>', reason: '$field: $overflow');
          expect(post.likeCount, 3, reason: '$field: $overflow');
          expect(post.hasReactions, isTrue, reason: '$field: $overflow');
          expect(post.canToggleLike, isTrue, reason: '$field: $overflow');
          expect(post.canReact, isFalse, reason: '$field: $overflow');
          expect(
            post.reactions,
            Reactions(
              entries: [
                Reaction(id: 'heart', count: field == 'reactions' ? 0 : 5),
              ],
              mine: const Reaction(id: 'heart'),
              usedMainReaction: true,
              userCount: field == 'reaction_users_count' ? 0 : 7,
            ),
            reason: '$field: $overflow',
          );
        }
      }
    });

    test('a plain like reads as the main reaction, because it is one', () {
      final reactions = reactionsOf(
        payload(
          reactions: [entry('heart', 1)],
          mine: {'id': 'heart', 'type': 'emoji', 'can_undo': true},
          usedMain: true,
          userCount: 1,
        ),
      );

      expect(reactions.mine?.id, 'heart');
      expect(reactions.usedMainReaction, isTrue);
    });
  });

  group('canReact', () {
    test('needs the site to have said this reader may act', () {
      expect(postFrom(payload(reactions: [])).canReact, isTrue);
      expect(postFrom(payload(reactions: [], canAct: false)).canReact, isFalse);
    });

    test('refuses a reaction past its own undo window', () {
      // A second clock, separate from the like's: `mine.canUndo` can be false
      // while `can_act` is still true.
      final expired = postFrom(
        payload(
          reactions: [entry('clap', 1)],
          mine: {'id': 'clap', 'type': 'emoji'},
          canAct: true,
          canUndo: true,
          acted: true,
        ),
      );

      expect(expired.hasReactions, isTrue);
      expect(expired.canToggleLike, isTrue);
      expect(expired.reactions!.mine?.canUndo, isFalse);
      expect(expired.canReact, isFalse);
    });

    test('is false on a site without the plugin, whatever the like says', () {
      final post = postFrom({
        'id': 1,
        'post_number': 1,
        'username': 'sam',
        'cooked': '<p>Hi</p>',
        'actions_summary': [
          {'id': 2, 'can_act': true},
        ],
      });

      expect(post.canToggleLike, isTrue);
      expect(post.canReact, isFalse);
    });
  });

  group('pending write ownership', () {
    test('ordinary decoded records retain structural equality', () {
      final json = payload(
        reactions: [entry('clap', 2)],
        mine: {'id': 'clap', 'can_undo': true},
        userCount: 2,
      );
      final first = reactionsOf(json);
      final second = reactionsOf(json);
      expect(first, second);
      expect(first.hashCode, second.hashCode);
    });

    test('an equal topic read replaces the local projection', () {
      final confirmed = postFrom(
        payload(
          reactions: [entry('clap', 2)],
          mine: {'id': 'clap', 'can_undo': true},
          userCount: 2,
        ),
      );
      final owner = Object();
      final pending = confirmed.withPlugins(
        confirmed.plugins.withValue(
          reactionsDataKey,
          confirmed.reactions!.withPendingWrite(owner),
        ),
      );
      expect(pending, isNot(confirmed));
      expect(pending.merge(confirmed), same(confirmed));
      expect(pending.reactions!.withPendingWrite(null), confirmed.reactions);
    });

    test('reaction copies retain ownership until settlement', () {
      final owner = Object();
      final pending = const Reactions().withPendingWrite(owner);
      expect(pending.isPendingWrite(owner), isTrue);
      expect(pending.isPendingWrite(Object()), isFalse);
      expect(pending.withToggled('clap').isPendingWrite(owner), isTrue);
      expect(pending.withMainReaction('clap').isPendingWrite(owner), isTrue);
      expect(
        pending.withMineOf(const Reactions()).isPendingWrite(owner),
        isTrue,
      );
      expect(pending.withPendingWrite(null).isPendingWrite(owner), isFalse);
      expect(pending, pending.withPendingWrite(owner));
      expect(pending.hashCode, pending.withPendingWrite(owner).hashCode);
      expect(pending, isNot(pending.withPendingWrite(Object())));
    });
  });

  group('withToggled', () {
    test('gives a first reaction and counts the reader', () {
      final next = const Reactions().withToggled('clap');

      expect(next.entries, [const Reaction(id: 'clap', count: 1)]);
      expect(next.mine?.id, 'clap');
      expect(next.mine?.canUndo, isTrue);
      expect(next.userCount, 1);
    });

    test('takes one back and stops counting the reader', () {
      final held = reactionsOf(
        payload(
          reactions: [entry('clap', 1)],
          mine: {'id': 'clap', 'type': 'emoji', 'can_undo': true},
          userCount: 1,
        ),
      );

      final next = held.withToggled('clap');

      expect(next.entries, isEmpty);
      expect(next.mine, isNull);
      expect(next.userCount, 0);
    });

    test('a swap moves the counts but not the reader', () {
      final held = reactionsOf(
        payload(
          reactions: [entry('heart', 5), entry('clap', 2)],
          mine: {'id': 'clap', 'type': 'emoji', 'can_undo': true},
          userCount: 7,
        ),
      );

      final next = held.withToggled('heart');

      expect(next.entries, [
        const Reaction(id: 'heart', count: 6),
        const Reaction(id: 'clap', count: 1),
      ]);
      expect(next.mine?.id, 'heart');
      expect(next.userCount, 7);
    });

    test('keeps the order the site sorts in', () {
      final held = reactionsOf(
        payload(reactions: [entry('heart', 2), entry('clap', 2)], userCount: 4),
      );

      final next = held.withToggled('clap');

      expect(next.entries.map((e) => e.id), ['clap', 'heart']);
    });

    test('sorts a large arbitrary-emoji row in one exact site order', () {
      const count = 512;
      final held = Reactions(
        entries: List.unmodifiable([
          for (var index = 0; index < count; index++)
            Reaction(
              id: 'emoji-${index.toString().padLeft(3, '0')}',
              count: count - index,
            ),
        ]),
        userCount: count,
      );

      final next = held.withToggled('emoji-511');

      expect(next.entries, [
        for (var index = 0; index < count; index++)
          Reaction(
            id: 'emoji-${index.toString().padLeft(3, '0')}',
            count: index == count - 1 ? 2 : count - index,
          ),
      ]);
      expect(next.mine, const Reaction(id: 'emoji-511', canUndo: true));
      expect(next.userCount, count + 1);
      expect(() => next.entries.clear(), throwsUnsupportedError);
    });

    test('drops an emoji nobody is left giving', () {
      final held = reactionsOf(
        payload(
          reactions: [entry('heart', 3), entry('clap', 1)],
          mine: {'id': 'clap', 'type': 'emoji', 'can_undo': true},
          userCount: 4,
        ),
      );

      expect(held.withToggled('heart').entries.map((e) => e.id), ['heart']);
    });

    test('floors the counts at zero', () {
      const stale = Reactions(
        entries: [],
        mine: Reaction(id: 'clap', canUndo: true),
      );

      final next = stale.withToggled('clap');

      expect(next.entries, isEmpty);
      expect(next.userCount, 0);
    });
  });

  group('withMineOf', () {
    test('takes the reader and leaves the counts alone', () {
      // The answer to a write is built by a different code path from a topic
      // read, and drops reactions whose emoji no longer exists — so its counts
      // are not to be trusted, and only what it says about this reader is.
      final held = reactionsOf(
        payload(reactions: [entry('heart', 5)], userCount: 5),
      );
      final answered = reactionsOf(
        payload(
          reactions: [entry('heart', 1)],
          mine: {'id': 'heart', 'type': 'emoji', 'can_undo': true},
          usedMain: true,
          userCount: 1,
        ),
      );

      final next = held.withMineOf(answered);

      expect(next.entries.first.count, 5);
      expect(next.userCount, 5);
      expect(next.mine?.id, 'heart');
      expect(next.usedMainReaction, isTrue);
    });
  });

  group('withMainReaction', () {
    test('presses the heart only for the reaction that is a like', () {
      const held = Reactions(mine: Reaction(id: 'heart', canUndo: true));

      expect(held.withMainReaction('heart').usedMainReaction, isTrue);
      expect(held.withMainReaction('+1').usedMainReaction, isFalse);
      expect(held.withMainReaction(null).usedMainReaction, isFalse);
    });
  });
}
