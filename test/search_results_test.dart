import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/src/models/search_results.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('regression: encoded tag slugs are encoded once in search links', () {
    for (final id in [null, 7]) {
      final tag = SearchTagHit.fromJson({
        'name': '日本語',
        'slug': '%E6%97%A5%E6%9C%AC%E8%AA%9E',
        'id': id,
      })!;
      expect(Uri.parse(tag.path).pathSegments[1], '日本語');
    }
    final literal = SearchTagHit.fromJson({'name': '100% useful'})!;
    expect(Uri.parse(literal.path).pathSegments[1], '100% useful');
  });

  group('topic result parsing', () {
    test('associates posts with topics and resolves transient presentation', () {
      final results = SearchResults.fromJson(const {
        'topics': [
          {
            'id': 12,
            'title': 'A useful & safe topic',
            'slug': 'useful-topic',
            'category_id': 7,
            'tags': ['flutter'],
            'pinned': true,
            'unpinned': true,
            'closed': true,
            'archived': true,
            'archetype': 'private_message',
            'bookmarked': true,
            'is_warning': true,
            'visible': false,
          },
        ],
        'posts': [
          {
            'id': 91,
            'topic_id': 12,
            'post_number': 4,
            'username': 'sam',
            'name': 'Sam Example',
            'avatar_template': '/user_avatar/example.com/sam/{size}/1.png',
            'created_at': '2026-08-08T10:00:00Z',
            'topic_title_headline':
                'A <span class="search-highlight">useful</span> topic',
            'blurb':
                'A <span class="search-highlight">useful &amp; safe</span> answer',
          },
        ],
        'grouped_search_result': {'error': null, 'search_log_id': 44},
      }, 'https://example.com');

      expect(results.hits, hasLength(1));
      final hit = results.hits.single;
      expect(hit.topicId, 12);
      expect(hit.postNumber, 4);
      expect(hit.topicTitle, 'A useful & safe topic');
      expect(hit.topicTitleExcerpt.plainText, 'A useful topic');
      expect(hit.categoryId, 7);
      expect(hit.tags.single.name, 'flutter');
      expect(hit.pinned, isTrue);
      expect(hit.unpinned, isTrue);
      expect(hit.closed, isTrue);
      expect(hit.archived, isTrue);
      expect(hit.privateMessage, isTrue);
      expect(hit.bookmarked, isTrue);
      expect(hit.warning, isTrue);
      expect(hit.invisible, isTrue);
      expect(hit.name, 'Sam Example');
      expect(hit.avatarUrl, contains('/user_avatar/example.com/sam/'));
      expect(hit.excerpt.plainText, 'A useful & safe answer');
      expect(
        hit.excerpt.segments
            .where((segment) => segment.highlighted)
            .map((segment) => segment.text),
        ['useful & safe'],
      );
      expect(results.searchLogId, 44);
    });

    test('omits the redundant first-post suffix from topic paths', () {
      final results = SearchResults.fromJson(const {
        'topics': [
          {'id': 12, 'title': 'A topic', 'slug': 'a-topic'},
        ],
        'posts': [
          {'id': 91, 'topic_id': 12, 'post_number': 1, 'username': 'sam'},
        ],
      }, 'https://example.com');

      expect(results.hits.single.path, '/t/a-topic/12');
    });

    test('skips malformed and orphaned posts without losing server errors', () {
      final results = SearchResults.fromJson(const {
        'topics': [
          {'id': 12, 'fancy_title': 'A &amp; B', 'slug': 'a-b'},
        ],
        'posts': [
          {'id': 1, 'topic_id': 999, 'post_number': 1},
          {'id': 2, 'topic_id': 12, 'post_number': 0},
          'not an object',
        ],
        'grouped_search_result': {'error': 'Search is overloaded.'},
      }, 'https://example.com');

      expect(results.hits, isEmpty);
      expect(results.error, 'Search is overloaded.');
    });
  });

  group('excerpt parsing', () {
    test('retains emoji shortcodes from cooked excerpts', () {
      final excerpt = SearchExcerpt.fromHtml(
        '<span class="search-highlight"><img class="emoji" '
        'alt=":wave:" src="/emoji/wave.png"></span>',
      );

      expect(excerpt.plainText, ':wave:');
      expect(excerpt.segments.single.highlighted, isTrue);
    });

    test('separates text before and after cooked block elements', () {
      final excerpt = SearchExcerpt.fromHtml(
        'Before<blockquote><span class="search-highlight">quote</span>'
        '</blockquote>after',
      );

      expect(excerpt.plainText, 'Before quote after');
      expect(
        excerpt.segments.singleWhere((part) => part.highlighted).text,
        'quote',
      );
    });

    test(
      'normalizes cooked whitespace into immutable highlighted segments',
      () {
        final excerpt = SearchExcerpt.fromHtml(
          '<p>First\n <span class="search-highlight">match</span></p>'
          '<div>then <strong>more</strong></div>',
        );

        expect(excerpt.plainText, 'First match then more');
        expect(
          excerpt.segments.singleWhere((part) => part.highlighted).text,
          'match',
        );
        expect(
          () => excerpt.segments.add(const SearchExcerptSegment('changed')),
          throwsUnsupportedError,
        );
        expect(
          () => excerpt.segments[0] = const SearchExcerptSegment('changed'),
          throwsUnsupportedError,
        );
        expect(excerpt.plainText, 'First match then more');
      },
    );

    test('retains whitespace ownership at highlight boundaries', () {
      final cases = <String, List<(String, bool)>>{
        'left<span class="search-highlight"> right</span>': [
          ('left', false),
          (' right', true),
        ],
        'left <span class="search-highlight">right</span>': [
          ('left ', false),
          ('right', true),
        ],
        '<span class="search-highlight">left </span>right': [
          ('left', true),
          (' right', false),
        ],
        '<span class="search-highlight">left </span>'
            '<span class="search-highlight">right</span>': [
          ('left right', true),
        ],
        'left<span class="search-highlight"> \t</span>'
            '<span class="search-highlight"> right</span>': [
          ('left', false),
          (' right', true),
        ],
        '<span class="search-highlight">left </span> \t'
            '<span class="search-highlight"> right</span>': [
          ('left right', true),
        ],
      };

      for (final entry in cases.entries) {
        final excerpt = SearchExcerpt.fromHtml(entry.key);
        expect(
          excerpt.segments.map((part) => (part.text, part.highlighted)),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('drops empty and edge whitespace-only highlights', () {
      final excerpt = SearchExcerpt.fromHtml(
        ' \t<span class="search-highlight"> \n</span>'
        'left<span class="search-highlight"> \t</span>right'
        '<span class="search-highlight"> \n</span> \t',
      );

      expect(excerpt.plainText, 'left right');
      expect(excerpt.segments.map((part) => (part.text, part.highlighted)), [
        ('left right', false),
      ]);
      expect(SearchExcerpt.fromHtml(' \t\n').segments, isEmpty);
      expect(
        SearchExcerpt.fromHtml(
          '<span class="search-highlight"> \t</span>',
        ).segments,
        isEmpty,
      );
    });

    test('preserves Unicode text while collapsing Unicode whitespace', () {
      final excerpt = SearchExcerpt.fromHtml(
        '\u00a0A\u1680\u2000\u2001\u2002\u2003\u2004\u2005'
        '\u2006\u2007\u2008\u2009\u200aB\u2028\u2029'
        '\u202f\u205f\u3000\ufeff'
        '<span class="search-highlight">😀\u00a0𐐷</span>'
        '\u200b\u0085\u180e\u3000',
      );

      expect(excerpt.plainText, 'A B 😀 𐐷\u200b\u0085\u180e');
      expect(excerpt.segments.map((part) => (part.text, part.highlighted)), [
        ('A B ', false),
        ('😀 𐐷', true),
        ('\u200b\u0085\u180e', false),
      ]);
    });

    test(
      'retains parser replacement of isolated surrogates and valid pairs',
      () {
        final excerpt = SearchExcerpt.fromHtml(
          'before \ud800x\udc00 '
          '<span class="search-highlight">😀\ud800 \udc00𐐷</span> after',
        );

        expect(excerpt.segments.map((part) => (part.text, part.highlighted)), [
          ('before \ufffdx\ufffd ', false),
          ('😀\ufffd \ufffd𐐷', true),
          (' after', false),
        ]);
      },
    );

    test('bounds oversized excerpt HTML before parsing it', () {
      final retained = List.filled(
        SearchExcerpt.maxHtmlSourceCodeUnits,
        'a',
      ).join();

      final excerpt = SearchExcerpt.fromHtml(
        '$retained<span class="search-highlight">discarded</span>',
      );

      expect(excerpt.plainText, retained);
      expect(excerpt.segments, hasLength(1));
      expect(excerpt.segments.single.highlighted, isFalse);
    });

    test('does not split a surrogate pair at the HTML cutoff', () {
      final crossingPrefix = List.filled(
        SearchExcerpt.maxHtmlSourceCodeUnits - 1,
        'a',
      ).join();
      final completePrefix = List.filled(
        SearchExcerpt.maxHtmlSourceCodeUnits - 2,
        'a',
      ).join();

      expect(
        SearchExcerpt.fromHtml('$crossingPrefix😀discarded').plainText,
        crossingPrefix,
      );
      expect(
        SearchExcerpt.fromHtml('$completePrefix😀discarded').plainText,
        '$completePrefix😀',
      );
    });

    test('normalizes deeply nested excerpt markup without recursion', () {
      const depth = 1000;
      final excerpt = SearchExcerpt.fromHtml(
        '${List.filled(depth, '<span>').join()}'
        '<span class="search-highlight">match</span>'
        '${List.filled(depth, '</span>').join()}',
      );

      expect(excerpt.plainText, 'match');
      expect(excerpt.segments.single.highlighted, isTrue);
    });
  });

  group('header-search facets', () {
    test('builds the same ordered result facets as core', () {
      final results = SearchResults.fromJson(const {
        'topics': [
          {'id': 12, 'title': 'Native search', 'slug': 'native-search'},
        ],
        'posts': [
          {
            'id': 91,
            'topic_id': 12,
            'post_number': 4,
            'username': 'sam',
            'blurb': 'A result',
          },
        ],
        'categories': [
          {
            'id': 3,
            'name': 'Development',
            'slug': 'dev',
            'color': '0088CC',
            'style_type': 'icon',
            'icon': 'folder-open',
          },
        ],
        'tags': [
          {'id': 7, 'name': 'flutter', 'slug': 'flutter'},
        ],
        'users': [
          {
            'id': 5,
            'username': 'sam',
            'name': 'Sam Example',
            'avatar_template': '/user_avatar/example.com/sam/{size}/1.png',
          },
        ],
        'groups': [
          {
            'id': 9,
            'name': 'team',
            'full_name': 'The Team',
            'flair_url': 'shield-halved',
            'flair_color': 'FFFFFF',
            'flair_bg_color': '0088CC',
          },
        ],
        'grouped_search_result': {
          'more_posts': true,
          'more_categories': false,
          'more_users': true,
        },
      }, 'https://example.com');

      expect(results.sections.map((section) => section.kind), [
        SearchResultKind.topic,
        SearchResultKind.category,
        SearchResultKind.tag,
        SearchResultKind.user,
        SearchResultKind.group,
      ]);
      expect(results.results.map((result) => result.path), [
        '/t/native-search/12/4',
        '/c/dev/3',
        '/tag/flutter/7',
        '/u/sam',
        '/g/team',
      ]);
      expect(results.sections.first.hasMore, isTrue);
      expect(results.sections[3].hasMore, isTrue);
      expect(
        (results.results[3] as SearchUserHit).avatarUrl,
        contains('/sam/'),
      );
      final group = results.results[4] as SearchGroupHit;
      expect(group.flairUrl, 'shield-halved');
      expect(group.flairColor, 'FFFFFF');
      expect(group.flairBackgroundColor, '0088CC');
      final category = results.results[1] as SearchCategoryHit;
      expect(category.styleType, 'icon');
      expect(category.icon, 'folder-open');
      expect(category.emoji, isNull);
    });

    test('normalizes CSS shorthand category hit colors', () {
      SearchCategoryHit hit(String color) => SearchCategoryHit(
        categoryId: 3,
        name: 'Dev',
        slug: 'dev',
        color: color,
      );

      expect(hit('aBc').colorValue, 0xFFAABBCC);
      expect(hit('#0088CC').colorValue, 0xFF0088CC);
      expect(hit('nope').colorValue, 0xFF888888);
    });

    test(
      'drops malformed individual facets without dropping valid sections',
      () {
        final results = SearchResults.fromJson(const {
          'categories': [
            {'name': 'No id'},
          ],
          'tags': [
            {'name': 'valid-tag'},
            {'id': 2},
          ],
          'users': [
            {'id': 3},
          ],
          'groups': [
            {'id': 4, 'name': 'valid-group'},
          ],
        }, 'https://example.com');

        expect(results.sections.map((section) => section.kind), [
          SearchResultKind.tag,
          SearchResultKind.group,
        ]);
      },
    );

    test('bounds every section before parsing its entries', () {
      const limit = SearchResults.maximumResultsPerSection;
      const oversized = limit + 1;
      final results = SearchResults.fromJson({
        'topics': List.generate(oversized, (index) {
          final id = index + 1;
          return {'id': id, 'title': 'Topic $id', 'slug': 'topic-$id'};
        }),
        'posts': List.generate(oversized, (index) {
          final topicId = index + 1;
          return {
            'id': 1000 + index,
            'topic_id': topicId,
            'post_number': topicId,
            'username': 'user-$index',
            'blurb': 'Result $index',
          };
        }),
        'categories': List.generate(oversized, (index) {
          return {
            'id': 2000 + index,
            'name': 'Category $index',
            'slug': 'category-$index',
          };
        }),
        'tags': List.generate(oversized, (index) {
          return {
            'id': 3000 + index,
            'name': 'tag-$index',
            'slug': 'tag-$index',
          };
        }),
        'users': List.generate(oversized, (index) {
          return {'id': 4000 + index, 'username': 'user-$index'};
        }),
        'groups': List.generate(oversized, (index) {
          return {'id': 5000 + index, 'name': 'group-$index'};
        }),
        'grouped_search_result': const {
          'more_posts': true,
          'more_categories': true,
          'more_users': true,
        },
      }, 'https://example.com');

      expect(results.sections.map((section) => section.kind), [
        SearchResultKind.topic,
        SearchResultKind.category,
        SearchResultKind.tag,
        SearchResultKind.user,
        SearchResultKind.group,
      ]);
      for (final section in results.sections) {
        expect(section.results, hasLength(limit));
      }
      expect(results.sections.map((section) => section.hasMore), [
        isTrue,
        isTrue,
        isFalse,
        isTrue,
        isFalse,
      ]);
      expect(
        results.sections[0].results.map((result) => result.id).toList(),
        List.generate(limit, (index) => 1000 + index),
      );
      expect(
        results.sections[1].results.map((result) => result.id).toList(),
        List.generate(limit, (index) => 2000 + index),
      );
      expect(
        results.sections[2].results.map((result) => result.id).toList(),
        List.generate(limit, (index) => 3000 + index),
      );
      expect(
        results.sections[3].results.map((result) => result.id).toList(),
        List.generate(limit, (index) => 4000 + index),
      );
      expect(
        results.sections[4].results.map((result) => result.id).toList(),
        List.generate(limit, (index) => 5000 + index),
      );
    });
  });

  group('result labels by name policy', () {
    const user = SearchUserHit(userId: 4, username: 'sam', name: 'Sam Example');
    const person = GlobalSearchResult(
      id: 'users:4',
      scope: GlobalSearchScope.users,
      title: 'sam',
      path: '/u/sam',
      username: 'sam',
      source: user,
    );

    test('a person leads by the policy and the other name sits beneath', () {
      expect(person.titleFor(NamePolicy.usernameFirst), 'sam');
      expect(person.excerptFor(NamePolicy.usernameFirst), 'Sam Example');
      expect(
        person.titleFor(const NamePolicy(namesPeople: true)),
        'Sam Example',
      );
      expect(person.excerptFor(const NamePolicy(namesPeople: true)), '@sam');
    });

    test('a directory title stays the line beneath a person', () {
      const listed = GlobalSearchResult(
        id: 'users:4',
        scope: GlobalSearchScope.users,
        title: 'sam',
        path: '/u/sam',
        excerpt: 'Community guide',
        source: user,
      );

      expect(listed.titleFor(NamePolicy.nameFirst), 'Sam Example');
      expect(listed.excerptFor(NamePolicy.nameFirst), 'Community guide');
    });

    test('a post inside a topic names its author as a post does', () {
      const hit = SearchPostHit(
        postId: 9,
        topicId: 3,
        postNumber: 2,
        topicTitle: 'Topic',
        topicSlug: 'topic',
        username: 'sam',
        excerpt: SearchExcerpt([]),
        name: 'Sam Example',
      );
      const row = GlobalSearchResult(
        id: 'forum:9',
        scope: GlobalSearchScope.forum,
        title: 'Topic',
        path: '/t/3/2',
        source: hit,
      );
      final inTopic = row.inTopic(hit);

      expect(inTopic.titleFor(const NamePolicy(namesPeople: true)), 'sam · #2');
      expect(inTopic.titleFor(NamePolicy.nameFirst), 'Sam Example · #2');
      expect(row.titleFor(NamePolicy.nameFirst), 'Topic');
    });
  });
}
