import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/keyboard_navigation.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_title.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _topics = [
  Topic(
    id: 1,
    title: 'Welcome to our community',
    slug: 'welcome',
    pinned: true,
    unreadPosts: 4,
    categoryId: 1,
    excerpt:
        'A place to share ideas and help each other build something great.',
    tags: [
      TopicTag(name: 'design'),
      TopicTag(name: 'mobile'),
      TopicTag(name: 'feedback'),
    ],
    lastPosterUsername: 'sam',
    replyCount: 24,
    likeCount: 19,
    posters: [
      TopicPoster(userId: 1, username: 'dave', description: 'Original poster'),
      TopicPoster(userId: 2, username: 'mia', description: 'Frequent poster'),
      TopicPoster(userId: 3, username: 'chris', description: 'Frequent poster'),
      TopicPoster(
        userId: 4,
        username: 'sam',
        description: 'Most recent poster',
        latest: true,
      ),
    ],
  ),
  Topic(
    id: 2,
    title:
        'What small details would make this community feel more welcoming to new members?',
    slug: 'details',
    categoryId: 1,
    closed: true,
    bookmarked: true,
    excerpt:
        'Share your experiences, suggestions and the details you would love to see improved.',
    tags: [TopicTag(name: 'design')],
    lastPosterUsername: 'alex',
    replyCount: 1,
  ),
  Topic(
    id: 3,
    title: 'Thanks for the update',
    slug: 'thanks',
    highestPostNumber: 12,
    lastReadPostNumber: 12,
    postsCount: 12,
    categoryId: 1,
    lastPosterUsername: 'sam',
    replyCount: 11,
  ),
];

void main() {
  setUpAll(() async {
    await (FontLoader('TopicCardTest')
          ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
        .load();
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'a phone row with only a title and time fits its avatar in $direction',
      (tester) async {
        final topic = Topic(
          id: 1,
          title: 'Update',
          slug: 'update',
          lastPosterUsername: 'sam',
          bumpedAt: DateTime.now().subtract(const Duration(days: 2)),
        );
        final shell = await _pump(
          tester,
          width: 320,
          direction: direction,
          topics: [topic],
        );
        final card = find.byKey(const ValueKey('topic-card-1'));
        final time = find.byKey(const ValueKey('inbox-row-time-1'));
        final title = find.byType(TopicTitle);
        expect(tester.getSize(card).height, 16 + 36 + 16);
        expect(
          tester.getCenter(title).dy,
          closeTo(tester.getCenter(card).dy, 1),
        );
        expect(
          tester.getCenter(time).dy,
          closeTo(tester.getCenter(title).dy, 1),
        );
        expect(find.text('2d'), findsOneWidget);
        expect(
          direction == TextDirection.ltr
              ? tester.getRect(time).right
              : tester.getRect(time).left,
          direction == TextDirection.ltr ? 304 : 16,
        );

        final site = shell.currentInstance!.url;
        shell.store.put(site, topic.copyWith(title: 'Update ' * 10));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(time).bottom,
          lessThan(tester.getRect(title).bottom),
        );
        expect(tester.getRect(card).bottom - tester.getRect(title).bottom, 16);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('bold metadata fits after resizing in $direction', (
      tester,
    ) async {
      for (final scale in [1.0, 17 / 14, 1.25, 2.0]) {
        for (final categoryId in [null, 1]) {
          await _pump(
            tester,
            scale: scale,
            platform: TargetPlatform.macOS,
            boldText: true,
            direction: direction,
            topics: [
              Topic(
                id: 40,
                title: 'Metadata sizing',
                slug: 'metadata',
                categoryId: categoryId,
                replyCount: 24,
                likeCount: 19,
                tags: const [
                  TopicTag(name: 'design'),
                  TopicTag(name: 'mobile'),
                  TopicTag(name: 'feedback'),
                  TopicTag(name: 'tag-123'),
                ],
                posters: _topics.first.posters,
              ),
            ],
          );
          // 416.8px reproduced the 1.4px overflow when regular text was
          // measured but accessibility bold text was rendered.
          for (final width in [
            280.0,
            390.0,
            416.8,
            417.0,
            590.0,
            600.0,
            1200.0,
          ]) {
            await tester.binding.setSurfaceSize(Size(width, 720));
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'width=$width scale=$scale category=$categoryId',
            );
            final activity = tester.getRect(
              find.byKey(const ValueKey('topic-card-activity-40')),
            );
            expect(activity.left, greaterThanOrEqualTo(16));
            expect(activity.right, lessThanOrEqualTo(width - 16));
            expect(find.text('24'), findsOneWidget);
            expect(find.text('19'), findsOneWidget);
          }
        }
      }
    });
  }

  void expectCardGeometry(
    WidgetTester tester,
    TargetPlatform platform,
    double width,
  ) {
    final card = find.byKey(const ValueKey('topic-card-1'));
    Finder within(Finder finder) => find.descendant(of: card, matching: finder);
    final title = within(find.byType(TopicTitle));
    final excerpt = within(find.text(_topics[0].excerpt!));
    final time = within(find.byKey(const ValueKey('inbox-row-time-1')));
    final posters = within(find.byType(DAvatarGroup));
    final activity = within(
      find.byKey(const ValueKey('topic-card-activity-1')),
    );
    final bounds = tester.getRect(card);
    final isPhone = platform != TargetPlatform.macOS;
    if (isPhone) {
      final lead = within(
        find.byKey(const ValueKey('topic-card-lead-poster-1')),
      );
      final avatar = find.descendant(of: lead, matching: find.byType(DAvatar));
      expect(tester.getSize(avatar), const Size.square(36));
      expect(tester.getTopLeft(avatar), Offset(16, bounds.top + 16));
      expect(
        tester.getRect(title).left,
        greaterThan(tester.getRect(avatar).right),
      );
      expect(tester.getTopLeft(title).dy - bounds.top, 16);
      expect(tester.getRect(time).right, width - 16);
      expect(tester.getTopLeft(excerpt).dy - tester.getBottomLeft(title).dy, 6);
      expect(within(find.byType(DAvatar)), findsOneWidget);
      expect(
        within(find.byTooltip('sam — Most recent poster')),
        findsOneWidget,
      );
      expect(posters, findsNothing);
      expect(activity, findsNothing);
      expect(find.text(_topics[1].excerpt!), findsNothing);
      expect(
        find.byKey(const ValueKey('topic-card-lead-poster-2')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      return;
    }
    expect(bounds.left, 16, reason: '$platform at $width');
    expect(bounds.right, width - 16, reason: '$platform at $width');
    expect(tester.getTopLeft(title).dy - bounds.top, 12);
    expect(tester.getTopLeft(excerpt).dy - tester.getBottomLeft(title).dy, 5);
    expect(tester.getTopLeft(posters).dy - tester.getBottomLeft(excerpt).dy, 7);
    expect(
      tester.getCenter(time).dy,
      closeTo(tester.getCenter(posters).dy, .01),
    );
    expect(tester.getRect(time).right, width - 16);
    expect(tester.getSize(posters), const Size(59, 20));
    expect(tester.getSize(title).width, lessThanOrEqualTo(760));
    expect(tester.getSize(excerpt).width, lessThanOrEqualTo(760));
    expect(
      tester.getRect(activity).bottom,
      lessThanOrEqualTo(bounds.bottom - 12),
    );
    expect(
      within(find.byType(DBadge)).evaluate().length,
      1,
      reason: 'Only the unread count is a badge.',
    );
    final avatarWidgets = tester
        .widgetList<DAvatar>(within(find.byType(DAvatar)))
        .toList();
    expect(avatarWidgets.where((a) => a.ring).length, 1);
    expect(avatarWidgets.last.ringStyle, DAvatarRingStyle.outside);
    expect(within(find.text('24')), findsOneWidget);
    expect(within(find.text('19')), findsOneWidget);
    expect(within(find.textContaining('Last post by')), findsNothing);
    final status = within(find.byKey(const ValueKey('topic-card-status-1')));
    expect(tester.getRect(status).right, width - 16);
    expect(tester.takeException(), isNull);
  }

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
  ]) {
    testWidgets('mockup card geometry on $platform across compact widths', (
      tester,
    ) async {
      await _pump(tester, width: 320, platform: platform);
      expectCardGeometry(tester, platform, 320);
      for (final width in [if (platform == TargetPlatform.iOS) 390.0, 590.0]) {
        await tester.binding.setSurfaceSize(Size(width, 720));
        await tester.pumpAndSettle();
        expectCardGeometry(tester, platform, width);
      }
    });

    testWidgets('mockup card geometry on $platform at 1200', (tester) async {
      await _pump(tester, width: 1200, platform: platform);
      expectCardGeometry(tester, platform, 1200);
    });
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('selection preserves row positions and heights at $width', (
      tester,
    ) async {
      await _pump(tester, width: width);
      Finder titleOf(Topic topic) => find
          .descendant(
            of: find.byKey(ValueKey('topic-card-${topic.id}')),
            matching: find.byType(TopicTitle),
          )
          .first;
      final title = find.text(_topics[1].title);
      final before = tester.getRect(title);
      final positions = [
        for (final topic in _topics)
          tester.getRect(find.byKey(ValueKey('topic-card-${topic.id}'))),
      ];
      final titles = [
        for (final topic in _topics) tester.getRect(titleOf(topic)),
      ];
      await _pump(tester, width: width, selected: 2);
      expect(tester.getRect(title), before);
      for (final (index, topic) in _topics.indexed) {
        final bounds = tester.getRect(
          find.byKey(ValueKey('topic-card-${topic.id}')),
        );
        expect(bounds.top, positions[index].top);
        expect(bounds.height, positions[index].height);
        expect(tester.getRect(titleOf(topic)), titles[index]);
      }
      final card = find.byKey(const ValueKey('topic-card-2'));
      expect(tester.getRect(card).left, 4);
      expect(tester.getRect(card).right, width - 4);
      expect(
        tester.widget<DItem>(card).selectionStyle,
        DItemSelectionStyle.filled,
      );
      expect(find.byType(DSeparator), findsNothing);
      expect(tester.widget<DItem>(card).closedRuleAbove, isTrue);
      expect(tester.widget<DItem>(card).closedRuleBelow, isTrue);
      await _pump(tester, width: width);
      for (final (index, topic) in _topics.indexed) {
        expect(
          tester.getRect(find.byKey(ValueKey('topic-card-${topic.id}'))),
          positions[index],
        );
        expect(tester.getRect(titleOf(topic)), titles[index]);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets(
      'narrow desktop cards retain links and counts with large text in $direction',
      (tester) async {
        await _pump(
          tester,
          width: 280,
          scale: 2,
          direction: direction,
          platform: TargetPlatform.macOS,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('24'), findsOneWidget);
        final title = tester.widget<TopicTitle>(find.byType(TopicTitle).at(1));
        expect(title.maxLines, isNull);
        final activity = find.byKey(const ValueKey('topic-card-activity-2'));
        expect(tester.getRect(activity).left, greaterThanOrEqualTo(16));
        expect(tester.getRect(activity).right, lessThanOrEqualTo(264));
      },
    );
  }

  testWidgets('a poster with no picture shows its letter at 11', (
    tester,
  ) async {
    await _pump(tester, platform: TargetPlatform.macOS);
    final posters = find.byKey(const ValueKey('topic-card-posters-1'));
    expect(posters, findsOneWidget);
    for (final letter in ['D', 'M', 'C', 'S']) {
      final text = tester.widget<Text>(
        find.descendant(of: posters, matching: find.text(letter)),
      );
      // The reference's avatar letter is max(11, size * .42), 11 at 20.
      expect(text.style!.fontSize, 11, reason: letter);
      expect(text.style!.fontWeight, FontWeight.w700, reason: letter);
    }
  });

  testWidgets('unread count stays with the final title word', (tester) async {
    await _pump(tester, width: 320);
    final card = find.byKey(const ValueKey('topic-card-1'));
    final tail = find.descendant(of: card, matching: find.text('community'));
    final badge = find.byKey(const ValueKey('inbox-row-unread-1'));
    expect(tester.getCenter(badge).dy, closeTo(tester.getCenter(tail).dy, .01));
    expect(tester.getRect(badge).left - tester.getRect(tail).right, 6);
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'restricted phone category shares its line with time in $direction',
      (tester) async {
        for (final (width, scale, styleType, tagCount) in [
          (430.0, 1.25, 'square', 1),
          (390.0, 1.0, 'square', 1),
          (320.0, 1.25, 'square', 1),
          (280.0, 2.0, 'square', 1),
          (390.0, 1.75, 'icon', 12),
          (320.0, 1.25, 'icon', 12),
        ]) {
          await _pump(
            tester,
            width: width,
            scale: scale,
            dark: true,
            direction: direction,
            topics: [
              Topic(
                id: 21,
                title:
                    'Scheduled Topic Timer occasionally fails to move topics to target category',
                excerpt:
                    'Hi team,\nWe’ve been using the Topic Timer to schedule topics for later.',
                slug: 'timer',
                categoryId: 12,
                replyCount: 12,
                likeCount: 3,
                tags: [
                  const TopicTag(name: 'in-progress'),
                  for (var i = 1; i < tagCount; i++)
                    TopicTag(name: 'long-tag-number-$i'),
                ],
                posters: [
                  ..._topics.first.posters,
                  const TopicPoster(userId: 5, username: 'fifth'),
                ],
              ),
            ],
            categories: [
              const TopicCategory(id: 11, name: 'Customers', color: 'A787CB'),
              TopicCategory(
                id: 12,
                name: 'HubSpot',
                color: 'FFAACC',
                parentCategoryId: 11,
                readRestricted: true,
                styleType: styleType,
                icon: 'folder',
              ),
            ],
          );
          final category = find.byKey(
            const ValueKey(('topic-row-category', 12)),
          );
          void expectSingleLine() {
            final time = tester.getRect(
              find.byKey(const ValueKey('inbox-row-time-21')),
            );
            expect(tester.getCenter(category).dy, closeTo(time.center.dy, .01));
            expect(
              find.byKey(const ValueKey(('topic-row-parent-category', 11))),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('topic-card-activity-21')),
              findsNothing,
            );
            expect(time.left, greaterThanOrEqualTo(16));
            expect(time.right, lessThanOrEqualTo(width - 16));
            expect(tester.takeException(), isNull);
          }

          expectSingleLine();
          if (width == 430 && direction == TextDirection.ltr) {
            await expectLater(
              find.byKey(const ValueKey('mobile-topics')),
              matchesGoldenFile('goldens/topic-card-restricted-taxonomy.png'),
            );
          }
          final overflow = find.byKey(const ValueKey('topic-row-tag-overflow'));
          if (overflow.evaluate().isNotEmpty) {
            await tester.tap(overflow);
            await tester.pumpAndSettle();
            expect(find.text('#in-progress'), findsOneWidget);
            expectSingleLine();
          }
        }
      },
    );
  }

  testWidgets('category links name their category once', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, width: 590);
    final link = tester
        .getSemantics(find.bySemanticsLabel('Category: Community').first)
        .getSemanticsData();
    expect(link.flagsCollection.isLink, isTrue);
    expect(link.tooltip, isEmpty);
    semantics.dispose();
  });

  testWidgets('tag expansion and metadata navigation remain independent', (
    tester,
  ) async {
    final shell = await _pump(tester, width: 280);
    final card = find.byKey(const ValueKey('topic-card-1'));
    final overflow = find.descendant(
      of: card,
      matching: find.byKey(const ValueKey('topic-row-tag-overflow')),
    );
    expect(overflow, findsOneWidget);
    await tester.tap(overflow);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, isNull);
    expect(
      find.descendant(of: card, matching: find.text('#feedback')),
      findsOneWidget,
    );
    expect(overflow, findsNothing);
    await tester.tap(find.text('#feedback'));
    await tester.pumpAndSettle();
    expect(shell.currentFeedId, contains('feedback'));
    expect(shell.currentContent?.topicId, isNull);
    await tester.tap(find.bySemanticsLabel('Category: Community').first);
    await tester.pumpAndSettle();
    expect(shell.currentFeedId, contains('1'));
    await tester.tap(find.byType(TopicTitle).first);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large topic counts read as the short number owner writes them', (
    tester,
  ) async {
    const topic = Topic(
      id: 31,
      title: 'Very busy conversation',
      slug: 'busy',
      replyCount: 999500,
      likeCount: 1500000,
    );
    await _pump(
      tester,
      width: 590,
      topics: [topic],
      platform: TargetPlatform.macOS,
    );

    final counts = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .whereType<String>()
        .where(RegExp(r'^[0-9.]+[kM]$').hasMatch)
        .join(',');
    // ignore: avoid_print
    print('PERF_PROOF card-count-owner counts=$counts');
    expect(counts, '999k,1.5M');
  });

  testWidgets(
    'muted topic counts and latest-poster semantics follow server state',
    (tester) async {
      const topic = Topic(
        id: 30,
        title: 'Muted conversation',
        slug: 'muted',
        muted: true,
        replyCount: 1500,
        likeCount: 18400,
        pinned: true,
        closed: true,
        bookmarked: true,
        posters: [
          TopicPoster(
            userId: 1,
            username: 'starter',
            description: 'Original poster, most recent poster',
            latest: true,
          ),
          TopicPoster(userId: 2, username: 'frequent'),
        ],
      );
      await _pump(
        tester,
        width: 590,
        topics: [topic],
        platform: TargetPlatform.macOS,
      );
      expect(find.text('1.5k'), findsOneWidget);
      expect(find.text('18k'), findsOneWidget);
      for (final status in ['Pinned', 'Bookmarked', 'Muted']) {
        expect(find.byTooltip(status), findsOneWidget);
      }
      final avatars = tester.widgetList<DAvatar>(find.byType(DAvatar)).toList();
      expect(avatars.first.ring, isTrue);
      expect(avatars.last.ring, isFalse);
      expect(
        find.byTooltip('starter — Original poster, most recent poster'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'private conversation labels keep space beside tags on a narrow phone',
    (tester) async {
      await _pump(
        tester,
        width: 320,
        scale: 1.75,
        topics: [
          Topic(
            id: 8,
            title: 'A conversation',
            slug: 'pm',
            lastPosterUsername: 'sam',
            privateMessage: true,
            bumpedAt: DateTime.now().subtract(const Duration(days: 8)),
            tags: const [
              TopicTag(name: 'network'),
              TopicTag(name: 'engineering'),
              TopicTag(name: 'security'),
              TopicTag(name: 'news'),
            ],
          ),
        ],
      );
      final label = find.text('Private conversation');
      final time = find.byKey(const ValueKey('inbox-row-time-8'));
      expect(tester.getCenter(label).dy, tester.getCenter(time).dy);
      expect(tester.getSize(label).width, greaterThan(80));
      expect(
        find.byKey(const ValueKey('topic-row-tag-overflow')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a desktop path gives a longer category the space its sibling leaves',
    (tester) async {
      const longName = 'Product announcements and feedback';
      for (final (parent, child) in [(longName, 'QA'), ('QA', longName)]) {
        await _pump(
          tester,
          width: 460,
          platform: TargetPlatform.macOS,
          topics: const [
            Topic(id: 1, title: 'Update', slug: 'update', categoryId: 2),
          ],
          categories: [
            TopicCategory(id: 1, name: parent, color: 'A787CB'),
            TopicCategory(
              id: 2,
              name: child,
              color: '0088CC',
              parentCategoryId: 1,
            ),
          ],
        );
        final label = tester.renderObject<RenderBox>(find.text(longName));
        expect(
          label.size.width,
          greaterThanOrEqualTo(label.getMaxIntrinsicWidth(double.infinity)),
        );
        expect(find.text('QA'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'full category paths collapse and clipped links retain their destinations',
    (tester) async {
      const categories = [
        TopicCategory(id: 10, name: 'Poetry', color: 'A787CB'),
        TopicCategory(
          id: 11,
          name: 'Workshop',
          color: '00AA88',
          parentCategoryId: 10,
        ),
        TopicCategory(
          id: 12,
          name: 'translation-recording-equipment',
          color: '0088CC',
          parentCategoryId: 11,
        ),
      ];
      const topic = Topic(
        id: 20,
        title: 'A taxonomy example',
        slug: 'taxonomy',
        categoryId: 12,
        replyCount: 47,
        likeCount: 19,
        tags: [
          TopicTag(name: 'microphones'),
          TopicTag(name: 'translation-workshop'),
          TopicTag(name: 'haiku'),
        ],
      );
      await _pump(
        tester,
        width: 1200,
        topics: [topic],
        categories: categories,
        platform: TargetPlatform.macOS,
      );
      expect(find.text('Poetry'), findsOneWidget);
      expect(find.text('Workshop'), findsOneWidget);
      expect(find.text(categories.last.name), findsOneWidget);

      final shell = await _pump(
        tester,
        width: 390,
        topics: [topic],
        categories: categories,
      );
      expect(find.text('Poetry'), findsNothing);
      expect(find.text('Workshop'), findsNothing);
      final leaf = find.byKey(const ValueKey(('topic-row-category', 12)));
      final label = tester
          .widget<Text>(
            find.descendant(of: leaf, matching: find.byType(Text)).last,
          )
          .data!;
      expect(label, startsWith('trans'));
      expect(label, contains('…'));
      expect(label, endsWith('ment'));
      expect(find.byTooltip(categories.last.name), findsOneWidget);
      await tester.tap(leaf);
      await tester.pumpAndSettle();
      expect(shell.currentContent?.categoryId, 12);
      expect(shell.currentContent?.topicId, isNull);

      var tappedStub = false;
      for (final width in [350.0, 390.0, 430.0, 470.0, 510.0, 550.0]) {
        final shell = await _pump(
          tester,
          width: width,
          topics: [topic],
          categories: categories,
        );
        final stub = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data?.startsWith('#') ?? false) &&
              (widget.data?.endsWith('…') ?? false),
        );
        if (stub.evaluate().isEmpty) continue;
        final button = find
            .ancestor(of: stub.first, matching: find.byType(DButton))
            .first;
        final fullName = tester
            .widget<DButton>(button)
            .semanticLabel!
            .replaceFirst('Tag: ', '');
        expect(topic.tags.map((tag) => tag.name), contains(fullName));
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(shell.currentContent?.tagName, fullName);
        expect(shell.currentContent?.topicId, isNull);
        tappedStub = true;
        break;
      }
      expect(
        tappedStub,
        isTrue,
        reason: 'At least one width exercises the partial-tag link.',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final width in [390.0, 1200.0]) {
      testWidgets('topic mockup in ${dark ? 'dark' : 'light'} at $width', (
        tester,
      ) async {
        await _pump(
          tester,
          width: width,
          selected: 2,
          dark: dark,
          platform: width == 390 ? TargetPlatform.iOS : TargetPlatform.macOS,
        );
        await expectLater(
          find.byKey(const ValueKey('mobile-topics')),
          matchesGoldenFile(
            'goldens/${width == 390 ? 'mobile' : 'desktop'}-topic-cards-${dark ? 'dark' : 'light'}.png',
          ),
        );
      });
    }
  }
}

Future<ShellController> _pump(
  WidgetTester tester, {
  double width = 390,
  double scale = 1,
  bool boldText = false,
  TargetPlatform platform = TargetPlatform.iOS,
  TextDirection direction = TextDirection.ltr,
  int? selected,
  bool dark = false,
  List<Topic> topics = _topics,
  List<TopicCategory> categories = const [
    TopicCategory(id: 1, name: 'Community', color: 'A787CB'),
  ],
}) async {
  await tester.binding.setSurfaceSize(Size(width, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final site = instance('mobile.example');
  final shell = ShellController(
    instanceStore: FakeInstanceStore([site]),
    api: FakeDiscourseApi(
      feeds: {'/latest.json': topics},
      categoryList: categories,
    ),
    authenticator: FakeAuthenticator()..keys[site.url] = 'key',
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
  );
  addTearDown(shell.dispose);
  await shell.load();
  await shell.loadFeed('latest');
  final base = dark ? AppTheme.dark : AppTheme.light;
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: base.copyWith(
          platform: platform,
          textTheme: base.textTheme.apply(fontFamily: 'TopicCardTest'),
        ),
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(scale),
            boldText: boldText,
          ),
          child: Directionality(
            textDirection: direction,
            child: RepaintBoundary(
              key: const ValueKey('mobile-topics'),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < topics.length; i++) ...[
                        KeyboardSelection.scope(
                          selected: topics[i].id == selected,
                          child: TopicListRow(
                            topic: topics[i],
                            nextTopic: i + 1 < topics.length
                                ? topics[i + 1]
                                : null,
                            closedRuleAbove:
                                i > 0 && topics[i - 1].id != selected,
                            closedRuleBelow:
                                i + 1 < topics.length &&
                                topics[i + 1].id != selected,
                            siteUrl: site.url,
                          ),
                        ),
                        if (i + 1 < topics.length)
                          TopicListSeparator(
                            topic: topics[i],
                            nextTopic: topics[i + 1],
                            siteUrl: site.url,
                            besideSelection:
                                topics[i].id == selected ||
                                topics[i + 1].id == selected,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shell;
}
