import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/keyboard_navigation.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_title.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    await (FontLoader('TopicGolden')
          ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Bold.ttf')))
        .load();
  });

  testWidgets('sortable fields announce their value with the sort state', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final semantics = tester.ensureSemantics();
    final sorted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: TopicListRow(
            siteUrl: 'https://example.invalid',
            topic: Topic(
              id: 1,
              title: 'Welcome to our community',
              slug: 'welcome',
              lastPosterUsername: 'sam',
              replyCount: 24,
              views: 310,
              bumpedAt: DateTime.now().subtract(const Duration(hours: 3)),
            ),
            showViews: true,
            onSort: sorted.add,
            order: 'views',
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final (key, label) in [
      ('topic-sort-posts', '24 replies, sort by Replies, unsorted'),
      ('topic-sort-views', '310 views, sort by Views, descending'),
      ('topic-sort-activity', '3h, sort by Activity, unsorted'),
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
      final node = tester.getSemantics(find.byKey(ValueKey(key)));
      expect(node.label, label);
      expect(node.flagsCollection.isButton, isTrue);
    }
    expect(tester.getSemantics(find.byType(DAvatar)).label, contains('sam'));
    expect(find.text('Welcome to our community'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic-sort-posts')));
    expect(sorted, ['posts']);
    semantics.dispose();
  });

  testWidgets('a row draws the title content localization translated', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: TopicListRow(
            siteUrl: 'https://example.invalid',
            topic: const Topic(
              id: 1,
              title: 'Welcome to our community',
              localizedTitle: 'Bienvenue dans notre communauté',
              slug: 'welcome',
            ),
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<TopicTitle>(find.byType(TopicTitle)).title,
      'Bienvenue dans notre communauté',
    );
  });

  for (final (count, replies, views) in [
    (1, '1 reply', '1 view'),
    (2, '2 replies', '2 views'),
  ]) {
    testWidgets('a topic with $replies and $views counts them in agreement', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1000, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: TopicListRow(
              siteUrl: 'https://example.invalid',
              topic: Topic(
                id: 1,
                title: 'Welcome to our community',
                slug: 'welcome',
                replyCount: count,
                views: count,
              ),
              showViews: true,
              onSort: (_) {},
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<DButton>(find.byKey(const ValueKey('topic-sort-posts')))
            .semanticLabel,
        startsWith('$replies,'),
      );
      expect(
        tester
            .widget<DButton>(find.byKey(const ValueKey('topic-sort-views')))
            .semanticLabel,
        startsWith('$views,'),
      );
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'topic pointer states preserve layout insets at each viewport in ${dark ? 'dark' : 'light'} mode',
      (tester) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        for (final (width, scale, direction) in [
          (390.0, 1.0, TextDirection.ltr),
          (1200.0, 1.0, TextDirection.ltr),
          (390.0, 2.0, TextDirection.rtl),
        ]) {
          await tester.binding.setSurfaceSize(Size(width, 700));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          var selected = false;
          var opened = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: (dark ? AppTheme.dark : AppTheme.light).copyWith(
                platform: TargetPlatform.macOS,
              ),
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Directionality(
                  textDirection: direction,
                  child: Scaffold(
                    body: StatefulBuilder(
                      builder: (context, setState) => KeyboardSelection.scope(
                        selected: selected,
                        child: TopicListRow(
                          siteUrl: 'https://example.invalid',
                          topic: const Topic(
                            id: 1,
                            title: 'A community conversation',
                            slug: 'conversation',
                            excerpt: 'Share what has worked for you.',
                            lastPosterUsername: 'sam',
                          ),
                          onTap: () => setState(() {
                            selected = true;
                            opened++;
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final card = find.byKey(const ValueKey('topic-card-1'));
          BoxDecoration painted() =>
              tester
                      .renderObject<RenderDecoratedBox>(
                        find
                            .descendant(
                              of: card,
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration;
          final content = find.descendant(
            of: card,
            matching: find.byType(DItemContent),
          );
          final original = tester.getRect(card);
          final originalContent = tester.getRect(content);
          expect(original.left, 16);
          expect(original.right, width - 16);
          expect(originalContent.left, 16);
          expect(originalContent.right, width - 16);
          expect(originalContent.top - original.top, 12);
          expect(original.bottom - originalContent.bottom, 12);
          expect(painted().color, Colors.transparent);
          expect(painted().borderRadius, BorderRadius.zero);
          await tester.tapAt(Offset(14, original.center.dy));
          await tester.tapAt(Offset(width - 14, original.center.dy));
          expect(opened, 0);

          await mouse.moveTo(Offset(width / 2, 600));
          await mouse.moveTo(original.center);
          await tester.pump();
          expect(painted().color, Colors.transparent);
          expect(tester.getRect(content), originalContent);
          await mouse.down(original.center);
          await tester.pump(const Duration(milliseconds: 150));
          expect(painted().color, Colors.transparent);
          expect(opened, 0);
          await mouse.up();
          await tester.pump();
          expect(opened, 1);
          expect(tester.getRect(card).left, 4);
          expect(tester.getRect(card).right, width - 4);
          expect(tester.getRect(content), originalContent);
          expect(
            painted().color,
            DTokens.of(tester.element(card)).primary.withValues(alpha: .12),
          );
          expect(painted().borderRadius, BorderRadius.circular(10));
          await mouse.moveTo(Offset(width / 2, 600));
          await tester.pump();
          expect(
            painted().color,
            DTokens.of(tester.element(card)).primary.withValues(alpha: .12),
          );
          await tester.tapAt(Offset(2, original.center.dy));
          await tester.tapAt(Offset(width - 2, original.center.dy));
          expect(opened, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets('full-width topic states in ${dark ? 'dark' : 'light'}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(680, 580));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final base = dark ? AppTheme.dark : AppTheme.light;
      final titles = [
        'Normal topic',
        'Read topic',
        'Hovered topic',
        'Selected topic',
      ];
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('topic-states'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: base.copyWith(
              platform: TargetPlatform.macOS,
              textTheme: base.textTheme.apply(fontFamily: 'TopicGolden'),
            ),
            home: Scaffold(
              body: Column(
                children: [
                  for (var i = 0; i < titles.length; i++) ...[
                    KeyboardSelection.scope(
                      selected: i == 3,
                      child: TopicListRow(
                        siteUrl: 'https://example.invalid',
                        topic: Topic(
                          id: i,
                          title: titles[i],
                          slug: 'topic-$i',
                          lastReadPostNumber: i == 1 ? 12 : null,
                          highestPostNumber: 12,
                          postsCount: 12,
                          lastPosterUsername: 'sam',
                          tags: const [TopicTag(name: 'design')],
                          excerpt:
                              'A conversation about the details that make a community feel welcoming. Share what has worked for you.',
                        ),
                        onTap: () {},
                      ),
                    ),
                    if (i + 1 < titles.length)
                      TopicListSeparator(besideSelection: i == 2),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final normal = tester.widget<TopicTitle>(find.byType(TopicTitle).at(0));
      final read = tester.widget<TopicTitle>(find.byType(TopicTitle).at(1));
      expect(normal.style!.fontWeight, FontWeight.w700);
      expect(read.style!.fontWeight, FontWeight.w400);
      expect(normal.style!.color, isNot(read.style!.color));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.text('Hovered topic')),
      );
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const ValueKey('topic-card-2'))).width,
        648,
      );
      expect(
        tester
            .widget<DItem>(find.byKey(const ValueKey('topic-card-3')))
            .selected,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('topic-states')),
        matchesGoldenFile('goldens/topic-rows-${dark ? 'dark' : 'light'}.png'),
      );
    });
  }
}
