import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_plugin_sdk.dart' show PluginManifest;
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/forum_font.dart';
import 'package:discourse_native/src/models/forum_theme_preferences.dart';
import 'package:discourse_native/src/models/forum_workspace.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugins/post_voting/post_voting_module.dart';
import 'package:discourse_native/src/shell/category_icon.dart';
import 'package:discourse_native/src/shell/code_block.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/stream_day_separator.dart';
import 'package:discourse_native/src/shell/topic_list_view.dart';
import 'package:discourse_native/src/shell/topic_title.dart';
import 'package:discourse_native/src/shell/topic_view.dart';
import 'package:discourse_native/src/shell/user_menu_button.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_shell_test.dart' show pumpMobileShellFixture;
import 'support/dock_panel.dart';
import 'support/fakes.dart';
import 'support/native_ui_evidence.dart';
import 'support/topic_post_list.dart';

const _site = 'https://meta.discourse.org';
final _handle = find.byKey(const ValueKey('sheet-drag-handle'));
final _sheet = find.byType(DSheetContent);
final _header = find.byKey(const ValueKey('mobile-header'));
final _dock = find.byKey(const ValueKey('mobile-bottom-bar'));
const _platforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

Future<ShellController> _openTopic(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool multipleDays = false,
  bool privateMessage = false,
  TopicRecommendations? recommendations,
  String title = "What's everyone's sourdough hydration sweet spot? 🍞",
}) async {
  final shell = await pumpMobileShellFixture(
    tester,
    size: size,
    topic: topicPayload(
      id: 7,
      title: title,
      canCreatePost: true,
      privateMessage: privateMessage,
      recommendations: recommendations,
      posts: [
        for (var id = 1; id <= 30; id++)
          Post(
            id: id,
            postNumber: id,
            username: 'crumbcoat',
            createdAt: DateTime.utc(2026, 5, multipleDays && id > 15 ? 19 : 18),
            cooked:
                '<p>I have been experimenting between 72% and 82% and '
                'keep landing back at 76%. Crumb is open enough without '
                'turning into a pancake. Curious if anyone has gone higher '
                'with good results on a home oven.</p><p>My setup: 80% strong '
                'white, 20% wholemeal, 2% salt, overnight retard at 4°C.</p>',
          ),
      ],
    ),
  );
  await tester.tap(find.byKey(const ValueKey('topic-card-7')));
  await tester.pumpAndSettle();
  return shell;
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('captureTopicSheet')) return;
  await tester.runAsync(() async {
    final builder = ui.SceneBuilder();
    tester.binding.renderViews.first.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final image = await scene.toImage(390, 844);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '/private/tmp/inset-body-topic-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
    scene.dispose();
  });
}

Future<List<int>> _sampleTopicPixels(
  WidgetTester tester,
  Size size,
  List<Offset> points,
) async => (await tester.runAsync(() async {
  final builder = ui.SceneBuilder();
  tester.binding.renderViews.first.debugLayer!.addToScene(builder);
  final scene = builder.build();
  final image = await scene.toImage(size.width.toInt(), size.height.toInt());
  try {
    final pixels = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    return [
      for (final point in points)
        pixels.getUint8(
          (point.dy.floor() * image.width + point.dx.floor()) * 4,
        ),
    ];
  } finally {
    image.dispose();
    scene.dispose();
  }
}))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('org.discourse.native/notification_opens');
  setUpAll(() async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    if (const bool.fromEnvironment('captureTopicSheet')) {
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final entry in manifest.cast<Map<String, dynamic>>()) {
        final loader = FontLoader(entry['family'] as String);
        for (final face
            in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
          loader.addFont(rootBundle.load(face['asset'] as String));
        }
        await loader.load();
      }
    }
  });
  tearDownAll(() => messenger.setMockMethodCallHandler(channel, null));

  for (final privateMessage in [false, true]) {
    testWidgets(
      'topic sheet covers the app header (private: $privateMessage)',
      (tester) async {
        await prepareNativeUiEvidence(tester);
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        final shell = await _openTopic(
          tester,
          privateMessage: privateMessage,
          title:
              'Topic titles & excerpts of login_required sites are public '
              '(anthropic scanner GPGS4NF7)',
        );
        final buttons = [
          find.byKey(const ValueKey('mobile-forum-picker')),
          find.byKey(const ValueKey('mobile-search-button')),
        ];
        // A phone's notifications are a place in the bar, not a header bell.
        expect(find.byKey(UserMenuButton.bellKey), findsNothing);
        final title = find.byKey(const ValueKey('topic-header-compact-title'));
        final reader = tester.element(find.byType(TopicView));
        for (final scale in [
          AppTextScale.percent100,
          AppTextScale.percent200,
        ]) {
          await shell.appSettings.setTextScale(scale);
          await tester.pumpAndSettle();
          for (final button in buttons) {
            expect(button, findsOneWidget);
            expect(button.hitTestable(), findsNothing);
          }
          expect(tester.getRect(title).top - tester.getRect(_sheet).top, 16);
          await _capture(
            tester,
            'covers-app-header-$privateMessage-${scale.name}-top',
          );
          topicPostList(tester).controller!.jumpTo(800);
          await tester.pumpAndSettle();
          for (final button in buttons) {
            expect(button.hitTestable(), findsOneWidget);
          }
          await _capture(
            tester,
            'covers-app-header-$privateMessage-${scale.name}-scrolled',
          );
          await tester.tap(find.byKey(const ValueKey('mobile-page-title')));
          await tester.pumpAndSettle();
          expect(tester.element(find.byType(TopicView)), same(reader));
          for (final button in buttons) {
            expect(button.hitTestable(), findsNothing);
          }
        }
        shell.handleBack();
        await tester.pumpAndSettle();
        for (final button in buttons) {
          expect(button.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  for (final privateMessage in [false, true]) {
    testWidgets('topic bar shows its path and tags (private: $privateMessage)', (
      tester,
    ) async {
      await prepareNativeUiEvidence(tester);
      final shell = await pumpMobileShellFixture(
        tester,
        sidebarCategories: const [
          TopicCategory(id: 1, name: 'Support', color: 'ff0000'),
          TopicCategory(
            id: 2,
            name: 'Installation',
            color: '00ff00',
            parentCategoryId: 1,
          ),
        ],
        topic: topicPayload(
          id: 7,
          title: 'Topic with metadata',
          categoryId: 2,
          privateMessage: privateMessage,
          closed: true,
          tags: const [
            TopicTag(id: 1, name: 'how-to'),
            TopicTag(id: 2, name: 'setup'),
          ],
          posts: [
            for (var id = 1; id <= 30; id++)
              Post(
                id: id,
                postNumber: id,
                username: 'reader',
                cooked:
                    '<p>A discussion post with enough height to scroll.</p>',
              ),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pumpAndSettle();
      final scroll = topicPostList(tester).controller!;
      scroll.jumpTo(500);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('mobile-page-title'));
      expect(bar.hitTestable(), findsOneWidget);
      final metadata = find.descendant(
        of: bar,
        matching: find.byKey(const ValueKey('topic-bar-metadata')),
      );
      final rich = tester.widget<Text>(metadata);
      final words = rich.textSpan!.toPlainText();
      expect(words, contains('#how-to'));
      expect(words, contains('#setup'));
      if (privateMessage) {
        expect(words, isNot(contains('Support')));
        expect(
          find.descendant(of: metadata, matching: find.byType(CategoryIcon)),
          findsNothing,
        );
      } else {
        expect(
          words.indexOf('Support'),
          lessThan(words.indexOf('Installation')),
        );
        final marks = tester
            .widgetList<CategoryIcon>(
              find.descendant(
                of: metadata,
                matching: find.byType(CategoryIcon),
              ),
            )
            .toList();
        expect(marks.map((mark) => mark.color), [
          const Color(0xffff0000),
          const Color(0xff00ff00),
        ]);
      }
      expect(
        find.descendant(
          of: bar,
          matching: find.byWidgetPredicate(
            (widget) => widget is DIcon && widget.icon == DIcons.lock,
          ),
        ),
        findsOneWidget,
      );
      await _capture(
        tester,
        'metadata-${privateMessage ? 'private' : 'public'}-${Theme.of(tester.element(bar)).platform.name}',
      );
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(shell.currentContent?.topicId, 7);
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }

  testWidgets(
    'topic sheet shows a skeleton while its reader type is unresolved',
    (tester) async {
      final gate = Completer<void>();
      final shell = await pumpMobileShellFixture(
        tester,
        topicGate: gate,
        pluginManifest: const PluginManifest([postVotingModule]),
        topic: topicPayload(
          id: 7,
          title: 'Shared topic card',
          posts: const [
            Post(
              id: 71,
              postNumber: 1,
              username: 'reader',
              cooked: '<p>The topic has arrived.</p>',
            ),
          ],
        ),
      );
      expect(shell.plugins.registry.hasTopicReaders, isTrue);
      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 250));

      final inSheet = find.descendant(
        of: _sheet,
        matching: find.byType(DSkeletonRegion),
      );
      expect(inSheet, findsWidgets);
      expect(
        find.descendant(of: _sheet, matching: find.byType(DSpinner)),
        findsNothing,
      );
      expect(
        find.descendant(of: _sheet, matching: find.text('Shared topic card')),
        findsWidgets,
      );
      final body = find.text('The topic has arrived.', findRichText: true);
      expect(body, findsNothing);
      await _capture(tester, 'loading-skeleton');

      gate.complete();
      await tester.pumpAndSettle();
      expect(inSheet, findsNothing);
      expect(body, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'dismissed topic hands off its list title without a blank frame',
    (tester) async {
      final shell = await _openTopic(tester);
      final title = find.descendant(
        of: _header,
        matching: find.text('Latest topics'),
      );
      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 260));
      await tester.pump(const Duration(milliseconds: 16));
      expect(title, findsOneWidget);
      final titleOrigin = tester.getTopLeft(title);
      await drag.up();
      var returned = false;
      for (var frame = 0; frame < 90; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(title, findsOneWidget, reason: 'Dismissal frame $frame');
        expect(
          tester.getTopLeft(title),
          titleOrigin,
          reason: 'Dismissal frame $frame keeps the title in place',
        );
        for (final opacity in tester.widgetList<Opacity>(
          find.ancestor(of: title, matching: find.byType(Opacity)),
        )) {
          expect(
            opacity.opacity,
            greaterThan(0),
            reason: 'Dismissal frame $frame keeps the title painted',
          );
        }
        if (shell.currentContent?.isTopicList == true) {
          returned = true;
          await tester.pump();
          expect(title, findsOneWidget);
          expect(tester.getTopLeft(title), titleOrigin);
          break;
        }
      }
      expect(returned, isTrue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final delayed in [false, true]) {
    testWidgets(
      'cold restored private message reserves app header delayed=$delayed',
      (tester) async {
        final coldEdges = <double>[];
        var observing = true;
        void observeFrame(Duration _) {
          if (!observing) return;
          final reader = find.byType(TopicView);
          if (reader.evaluate().isNotEmpty) {
            final edge = DSheetPageBand.edgeOf(tester.element(reader));
            if (edge != null) coldEdges.add(edge.value);
          }
          tester.binding.addPostFrameCallback(observeFrame);
        }

        tester.binding.addPostFrameCallback(observeFrame);
        addTearDown(() => observing = false);
        final gate = Completer<void>();
        final inbox = ContentRoute.messages();
        final topic = ContentRoute.topic(
          topicId: 7,
          slug: 'shared',
          title: 'Restored private discussion',
          postNumber: 27,
        );
        final location = ForumTabLocation(
          rootDestinationId: inbox.id,
          contentStack: [inbox, topic],
        );
        final shell = await pumpMobileShellFixture(
          tester,
          topicGate: delayed ? gate : null,
          forumTabs: FakeForumTabStore([
            ForumWorkspace(
              siteUrl: _site,
              accountIdentity: 'user:reader',
              activeTabId: 'restored',
              tabs: [
                ForumTab(
                  id: 'restored',
                  rootDestinationId: inbox.id,
                  contentStack: [inbox, topic],
                ),
              ],
              mobile: MobileNavigationState(
                place: 'topics',
                visits: [
                  ForumTabLocation(
                    rootDestinationId: inbox.id,
                    contentStack: [inbox],
                  ),
                  location,
                ],
                index: 1,
              ),
            ),
          ]),
          topic: topicPayload(
            id: 7,
            privateMessage: true,
            posts: [
              for (var number = 1; number <= 27; number++)
                Post(
                  id: number,
                  postNumber: number,
                  username: 'reader',
                  cooked:
                      '<p>${List.filled(30, 'A discussion post.').join(' ')}</p>',
                ),
            ],
          ),
        );
        observing = false;
        expect(coldEdges, isNotEmpty);
        expect(
          coldEdges,
          everyElement(greaterThan(0)),
          reason: 'Every cold painted frame must reserve the app header.',
        );
        expect(shell.currentContent?.topicId, 7);
        final edge = DSheetPageBand.edgeOf(
          tester.element(find.byType(TopicView)),
        )!;
        expect(
          edge.value,
          greaterThan(0),
          reason:
              'A cold restored post 27 leaves space for the app bar while loading.',
        );
        final opening = edge.value;
        gate.complete();
        await shell.loadTopic(7, 'shared');
        for (var frame = 0; frame < 48; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(edge.value, opening, reason: 'cold restoration frame $frame');
        }
        topicPostList(tester).controller!.jumpTo(0);
        await tester.pumpAndSettle();
        expect(edge.value, 0);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets('posts stay visible between and below the topic buttons', (
    tester,
  ) async {
    await prepareNativeUiEvidence(tester);
    const size = Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final code = List.filled(36, 'example').join('\n');
    final shell = await pumpMobileShellFixture(
      tester,
      size: size,
      topic: topicPayload(
        id: 7,
        title: 'Topic with a code example',
        canCreatePost: true,
        posts: [
          Post(
            id: 1,
            postNumber: 1,
            username: 'crumbcoat',
            cooked: '<pre><code>$code</code></pre>',
          ),
          const Post(
            id: 2,
            postNumber: 2,
            username: 'crumbcoat',
            cooked: '<p>End</p>',
          ),
        ],
      ),
    );
    await shell.forumSettings.setThemeMode(_site, AppThemeMode.dark);
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pumpAndSettle();
    final tools = tester.getRect(
      find.byKey(const ValueKey('topic-header-tools')),
    );
    final progress = tester.getRect(
      find.byKey(const ValueKey('topic-progress-button')),
    );
    expect(tools.right, lessThan(progress.left));
    final x = (tools.right + progress.left) / 2;
    final samples = [
      Offset(x, progress.top - 30),
      Offset(x, progress.center.dy),
      Offset(x, progress.bottom + 8),
    ];
    final scroll = topicPostList(tester).controller!;
    final codeBlock = find.byType(CodeBlock);
    scroll.jumpTo(
      scroll.offset + tester.getTopLeft(codeBlock).dy - (progress.top - 100),
    );
    await tester.pumpAndSettle();
    final codeBounds = tester.getRect(codeBlock);
    for (final point in samples) {
      expect(codeBounds.contains(point), isTrue);
    }
    final withPost = await _sampleTopicPixels(tester, size, samples);
    await _capture(
      tester,
      'posts-through-toolbar-${defaultTargetPlatform.name}',
    );

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, 0);
    final backdrop = await _sampleTopicPixels(tester, size, samples);
    final contrast = [
      for (var i = 0; i < samples.length; i++)
        (withPost[i] - backdrop[i]).abs(),
    ];
    expect(contrast[0], greaterThan(contrast[1]));
    expect(contrast[1], greaterThan(contrast[2]));
    expect(
      contrast[2],
      greaterThan(2),
      reason: 'post visible below the buttons',
    );
  }, variant: _platforms);

  for (final (width, largeText) in [(390.0, false), (320.0, true)]) {
    testWidgets(
      'topic bottom content clears the toolbar fade at $width with largeText=$largeText',
      (tester) async {
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        final shell = await _openTopic(
          tester,
          size: Size(width, 844),
          recommendations: TopicRecommendations(
            sources: [
              TopicRecommendationSource(
                definition: coreSuggestedTopicRecommendationSource,
                topics: [
                  for (var id = 1; id <= 6; id++)
                    Topic(
                      id: 100 + id,
                      title: 'Suggested discussion $id',
                      slug: 'suggested-$id',
                      postsCount: 12 + id,
                    ),
                ],
              ),
            ],
          ),
        );
        if (largeText) {
          await shell.appSettings.setTextScale(AppTextScale.percent200);
        }
        await tester.pumpAndSettle();
        final scroll = topicPostList(tester).controller!;
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(scroll.position.extentAfter, 0);
        final progress = find.byKey(const ValueKey('topic-progress-button'));
        final tools = find.byKey(const ValueKey('topic-header-tools'));
        expect(progress.hitTestable(), findsOneWidget);
        expect(tools.hitTestable(), findsOneWidget);
        expect(_dock, findsNothing);
        final panel = tester.getRect(
          find.byKey(const ValueKey('topic-end-more-topics-panel')),
        );
        await _capture(tester, 'bottom-clearance-$width');
        for (final control in [progress, tools]) {
          expect(
            tester.getTopLeft(control).dy - panel.bottom,
            greaterThanOrEqualTo(44),
          );
        }
        expect(
          find.text('Suggested discussion 6').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  for (final (privateMessage, atTop) in [
    for (final privateMessage in [false, true])
      for (final atTop in [false, true]) (privateMessage, atTop),
  ]) {
    final kind = privateMessage ? 'private message' : 'topic';
    testWidgets('$kind starts with matching app header atTop=$atTop', (
      tester,
    ) async {
      final gate = Completer<void>();
      final shell = await pumpMobileShellFixture(
        tester,
        topicGate: gate,
        topic: topicPayload(
          id: 7,
          privateMessage: privateMessage,
          posts: [
            for (var number = 1; number <= 30; number++)
              Post(
                id: number,
                postNumber: number,
                username: 'reader',
                cooked:
                    '<p>${List.filled(30, 'A discussion post.').join(' ')}</p>',
              ),
          ],
        ),
      );
      await shell.appSettings.setReduceMotion(true);
      await tester.pumpAndSettle();
      shell.openTopic(
        Topic(
          id: 7,
          title: 'Resume discussion',
          slug: 'shared',
          privateMessage: privateMessage,
          lastReadPostNumber: atTop ? 0 : 11,
          highestPostNumber: 30,
        ),
      );
      await tester.pump();
      double edge() =>
          DSheetPageBand.edgeOf(tester.element(find.byType(TopicView)))!.value;
      final opening = edge();
      expect(opening, atTop ? 0 : greaterThan(0));
      expect(
        find.byKey(const ValueKey('mobile-forum-picker')).hitTestable(),
        atTop ? findsNothing : findsOneWidget,
      );
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(edge(), opening);
      }
      gate.complete();
      for (var frame = 0; frame < 48; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          edge(),
          opening,
          reason:
              'The sheet must keep its opening position through restoration.',
        );
        final page = DPageHeaderScope.maybeOf(
          tester.element(find.byKey(const ValueKey('topic-header-morph'))),
        )!;
        expect(page.barOpacity, atTop ? 0 : 1);
      }
      expect(shell.currentTopic!.privateMessage, privateMessage);
      final scroll = topicPostList(tester).controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(edge(), 0);
      final page = DPageHeaderScope.maybeOf(
        tester.element(find.byKey(const ValueKey('topic-header-morph'))),
      )!;
      expect(page.barOpacity, 0);
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }

  testWidgets('short PM notification restores past the first post', (
    tester,
  ) async {
    final shell = await pumpMobileShellFixture(
      tester,
      topic: topicPayload(
        id: 7,
        title: 'Short private conversation',
        privateMessage: true,
        posts: [
          for (var number = 1; number <= 2; number++)
            Post(
              id: number,
              postNumber: number,
              username: 'reader',
              cooked: '<p>A short private message.</p>',
            ),
        ],
      ),
    );
    expect(await shell.openNotificationUrl('$_site/t/private/7/2'), isTrue);
    await tester.pumpAndSettle();
    final page = DPageHeaderScope.maybeOf(
      tester.element(find.byKey(const ValueKey('topic-header-morph'))),
    )!;
    expect(page.barOpacity, 1);
    expect(
      tester.getRect(find.byKey(const ValueKey(1))).bottom,
      lessThanOrEqualTo(topicReadingViewportRect(tester).top + 1),
    );
    topicPostList(tester).controller!.jumpTo(0);
    await tester.pumpAndSettle();
    expect(page.barOpacity, 0);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'PM notification keeps its resumed header while earlier posts load',
    (tester) async {
      final gate = Completer<void>();
      final earlier = Completer<void>();
      final posts = [
        for (var number = 1; number <= 100; number++)
          Post(
            id: number,
            postNumber: number,
            username: 'reader',
            cooked: '<p>A short private message $number.</p>',
          ),
      ];
      final shell = await pumpMobileShellFixture(
        tester,
        topicGate: gate,
        postGate: earlier,
        postsById: {for (final post in posts) post.id: post},
        onApi: (api) {
          api.topics[8] = topicPayload(
            id: 8,
            title: 'Resumed private conversation',
            privateMessage: true,
            stream: [for (final post in posts) post.id],
            postsCount: posts.length,
            posts: [posts.last],
          );
        },
      );
      expect(await shell.openNotificationUrl('$_site/t/private/8/100'), isTrue);
      await tester.pump();
      double barOpacity() => DPageHeaderScope.maybeOf(
        tester.element(find.byKey(const ValueKey('topic-header-morph'))),
      )!.barOpacity;
      expect(barOpacity(), 1);
      gate.complete();
      for (var frame = 0; frame < 48; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          barOpacity(),
          1,
          reason: 'Resume frame $frame keeps the title in the bar.',
        );
      }
      expect(shell.currentContent?.postNumber, 100);
      earlier.complete();
      await tester.pumpAndSettle();
      expect(barOpacity(), 1);
      final scroll = topicPostList(tester).controller!;
      for (var page = 0; page < 6; page++) {
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey(1)), findsOneWidget);
      expect(barOpacity(), 0);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final fromHeader in [false, true]) {
    testWidgets(
      'a scrolled private message opened outside Inbox dismisses from ${fromHeader ? 'header' : 'indicator'}',
      (tester) async {
        final shell = await _openTopic(tester, privateMessage: true);
        final scroll = find
            .descendant(
              of: find.byType(TopicView),
              matching: find.byType(CustomScrollView),
            )
            .first;
        await tester.drag(scroll, const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CustomScrollView>(scroll).controller!.offset,
          greaterThan(0),
        );
        await tester.drag(fromHeader ? _header : _handle, const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'latest');
        expect(find.byType(TopicView), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  for (final (origin, offset) in [
    ('above the indicator', -10.0),
    ('on the indicator', 0.0),
    ('below the indicator', 10.0),
    ('near the bottom of the indicator target', 30.0),
  ]) {
    testWidgets('a finger drag $origin dismisses a scrolled topic', (
      tester,
    ) async {
      final shell = await _openTopic(tester);
      final scroll = find
          .descendant(
            of: find.byType(TopicView),
            matching: find.byType(CustomScrollView),
          )
          .first;
      await tester.drag(scroll, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CustomScrollView>(scroll).controller!.offset,
        greaterThan(0),
      );
      final before = tester.getRect(_sheet);
      final drag = await tester.startGesture(
        tester.getCenter(_handle).translate(0, offset),
      );
      for (var step = 1; step <= 20; step++) {
        await drag.moveBy(
          const Offset(0, 10),
          timeStamp: Duration(milliseconds: step * 20),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(tester.getRect(_sheet).top, greaterThan(before.top + 120));
      await drag.up();
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
    }, variant: _platforms);
  }

  testWidgets('a drag just past the indicator target scrolls the topic', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    final scroll = topicPostList(tester).controller!;
    scroll.jumpTo(600);
    await tester.pumpAndSettle();
    final before = scroll.offset;
    await tester.dragFrom(
      tester.getCenter(_handle).translate(0, 35),
      const Offset(0, 200),
    );
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    expect(scroll.offset, lessThan(before));
  }, variant: _platforms);

  testWidgets('sliding dates keep a small clear gap below the sheet handle', (
    tester,
  ) async {
    await _openTopic(tester, multipleDays: true);
    final list = topicPostList(tester);
    list.listController!.jumpToItem(
      index: 15 * 2,
      scrollController: list.controller!,
      alignment: 0,
    );
    await tester.pumpAndSettle();
    final boundaryOffset =
        list.controller!.offset +
        tester.getTopLeft(find.byKey(const ValueKey(16))).dy -
        topicReadingViewportRect(tester).top;
    final seenDays = <DateTime>{};
    var slidingFrames = 0;
    for (final delta in [-100, -60, -48, -30, -18, -8, -2, 2, 12, 50, 100]) {
      list.controller!.jumpTo(boundaryOffset + delta);
      await tester.pumpAndSettle();
      final floating = find.byWidgetPredicate(
        (widget) => widget is StreamDaySeparator && widget.floating,
      );
      seenDays.add(tester.widget<StreamDaySeparator>(floating).day);
      final date = find.descendant(
        of: floating,
        matching: find.byType(DButton),
      );
      Rect? clip;
      tester.element(date).visitAncestorElements((ancestor) {
        if (ancestor.widget is ClipRect) {
          clip = tester.getRect(find.byWidget(ancestor.widget));
          return false;
        }
        return true;
      });
      final viewport = topicReadingViewportRect(tester);
      final nextDateTop = tester.getTopLeft(find.byKey(const ValueKey(16))).dy;
      if (nextDateTop < viewport.top + 6) {
        expect(
          tester.widget<StreamDaySeparator>(floating).day,
          DateTime(2026, 5, 19),
        );
      }
      expect(clip, isNotNull);
      final dateRect = tester.getRect(date);
      final visibleDate = dateRect.intersect(clip!);
      if (!visibleDate.isEmpty) {
        expect(visibleDate.top - viewport.top, closeTo(16, .1));
        expect(
          visibleDate.top - tester.getRect(_handle).bottom,
          greaterThanOrEqualTo(2.9),
        );
      }
      if (dateRect.top < clip!.top && dateRect.bottom > clip!.top) {
        slidingFrames++;
      }
    }
    expect(seenDays, {DateTime(2026, 5, 18), DateTime(2026, 5, 19)});
    expect(slidingFrames, greaterThan(0));
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('opening a topic slides its page up over the top bar', (
    tester,
  ) async {
    await pumpMobileShellFixture(tester, topic: topicPayload(id: 7));
    final header = tester.getRect(_header);
    await tester.tap(find.byKey(const ValueKey('topic-card-7')));
    await tester.pump();
    final startingTop = tester.getTopLeft(_sheet).dy;
    expect(startingTop, greaterThanOrEqualTo(844));
    await tester.pump(const Duration(milliseconds: 140));
    expect(
      tester.getTopLeft(_sheet).dy,
      inExclusiveRange(header.bottom, startingTop),
    );
    expect(tester.getRect(_header), header);
    expect(_dock, findsNothing);
    await _capture(tester, 'entrance-half');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_sheet).dy, 8);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
    testWidgets('topic sheet geometry ${mode.name} flat', (tester) async {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await _openTopic(tester);
      await shell.forumSettings.setThemeMode(_site, mode);
      await shell.forumSettings.setThemes(
        _site,
        ForumThemePreferences.preset('dracula'),
      );
      await shell.forumSettings.setShared(
        shell.forumSettings.shared.copyWith(
          font: ForumFont.lato,
          interfaceFont: ForumFont.lato,
          effects: shell.forumSettings.shared.effects.copyWith(
            transparency: .3,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bounds = tester.getRect(_sheet);
      expect(bounds.left, 0);
      expect(bounds.right, 390);
      expect(
        bounds.bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(bounds.top, 52);
      expect(tester.getSize(_handle), const Size(36, 5));
      expect(tester.getRect(_handle).top, bounds.top + 8);
      final surface = find
          .descendant(of: _sheet, matching: find.byType(DPageSurface))
          .first;
      expect(
        tester.widget<DPageSurface>(surface).borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(31),
          bottom: Radius.circular(55),
        ),
      );
      expect(find.byType(TopicListView), findsNothing);
      expect(find.byKey(const ValueKey('topic-close-reader')), findsNothing);
      expect(
        find.byKey(const ValueKey('topic-card-7')).hitTestable(),
        findsNothing,
      );
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Shared topic card'), findsNothing);
      semantics.dispose();
      expect(
        tester.widget<DPageSurface>(surface).backgroundColor!.a,
        lessThan(1),
      );
      final header = tester.getRect(_header);
      final platform = Theme.of(tester.element(_header)).platform.name;
      await _capture(tester, '$platform-${mode.name}-flat-open');
      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 70));
      await tester.pump();
      expect(tester.getRect(_sheet).top, greaterThan(bounds.top));
      expect(find.byType(TopicListView), findsOneWidget);
      if (defaultTargetPlatform == TargetPlatform.android) {
        final viewport = tester.widget<DSheetViewport>(
          find
              .ancestor(of: _sheet, matching: find.byType(DSheetViewport))
              .first,
        );
        expect((viewport.underlay! as DCard).backgroundColor!.a, lessThan(1));
        expect(viewport.opaqueUnderlayCard, isFalse);
      }
      expect(tester.widget<DPageSurface>(surface).backgroundColor!.a, 1);
      expect(
        find.byKey(const ValueKey('topic-card-7')).hitTestable(),
        findsNothing,
      );
      expect(tester.getRect(_header), header);
      expect(_dock, findsNothing);
      await _capture(tester, '$platform-${mode.name}-flat-pull');
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getRect(_sheet), bounds);
      expect(find.byType(TopicListView), findsNothing);
      expect(shell.currentContent?.topicId, 7);
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }

  testWidgets(
    'a topic sheet blocks horizontal history swipes until dismissed',
    (tester) async {
      final shell = await pumpMobileShellFixture(tester);
      await tester.tap(find.byKey(const ValueKey('topic-card-7')));
      await tester.pumpAndSettle();
      final visit = shell.mobileNavigation.entryId;
      shell.pushContent(
        const ContentRoute(
          destination: PageDestination(CorePage.users),
          title: 'Users',
          icon: DIcons.user,
        ),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(shell.mobileNavigation.entryId, same(visit));
      expect(shell.mobileNavigation.canGoBack, isTrue);
      expect(shell.mobileNavigation.canGoForward, isTrue);

      final bounds = tester.getRect(_sheet);
      final surface = tester.getRect(find.byKey(const ValueKey('mobile-root')));
      for (final (start, delta) in [
        (Offset(surface.left + 5, surface.center.dy), const Offset(220, 0)),
        (surface.center, const Offset(180, 0)),
        (Offset(surface.right - 5, surface.center.dy), const Offset(-220, 0)),
        (surface.topLeft + const Offset(24, 24), const Offset(220, 0)),
      ]) {
        final drag = await tester.startGesture(start);
        await drag.moveBy(delta);
        await tester.pump();
        expect(tester.getRect(_sheet), bounds);
        await drag.up();
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.entryId, same(visit));
        expect(shell.mobileNavigation.sidebarOpen, isFalse);
      }

      await tester.drag(_handle, const Offset(0, 560));
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(shell.mobileNavigation.sidebarOpen, isFalse);
      expect(_sheet, findsNothing);
      expect(find.byType(TopicListView).hitTestable(), findsOneWidget);
      await tester.dragFrom(
        Offset(surface.right - 5, surface.center.dy),
        const Offset(-220, 0),
      );
      await tester.pumpAndSettle();
      expect(shell.currentContent?.topicId, 7);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'dismissing a topic sheet retains its rows as background depth restores',
    (tester) async {
      final shell = await pumpMobileShellFixture(
        tester,
        topics: [
          for (var id = 1; id <= 40; id++)
            Topic(id: id, title: 'Discussion $id', slug: 'topic-$id'),
        ],
        topic: topicPayload(id: 7, title: 'Discussion 7'),
      );
      final list = find.byType(TopicListView, skipOffstage: false);
      final card = find.byKey(
        const ValueKey('topic-card-7'),
        skipOffstage: false,
      );
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable, skipOffstage: false),
        skipOffstage: false,
      );
      double currentOffset() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(
        (position.pixels - 180).clamp(0, position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
      final offset = position.pixels;
      final bounds = tester.getRect(card);
      List<({double top, double height})> rowsInList() {
        final ancestor = tester.renderObject<RenderBox>(list);
        final rows = <({double top, double height})>[];
        for (final id in [6, 7, 8]) {
          final box = tester.renderObject<RenderBox>(
            find.byKey(ValueKey('topic-card-$id'), skipOffstage: false),
          );
          rows.add((
            top: box.localToGlobal(Offset.zero, ancestor: ancestor).dy,
            height: box.size.height,
          ));
        }
        return rows;
      }

      final rows = rowsInList();
      final rowStates = [
        for (final id in [6, 7, 8])
          tester.state(
            find.byKey(ValueKey('topic-card-$id'), skipOffstage: false),
          ),
      ];
      void expectRowsUnchanged() {
        for (final (index, row) in rowsInList().indexed) {
          expect(
            tester.state(
              find.byKey(
                ValueKey('topic-card-${index + 6}'),
                skipOffstage: false,
              ),
            ),
            same(rowStates[index]),
            reason: 'Row ${index + 6} lost its mounted controls',
          );
          expect(
            row.top,
            closeTo(rows[index].top, .001),
            reason: 'Row ${index + 6} moved',
          );
          expect(
            row.height,
            closeTo(rows[index].height, .001),
            reason: 'Row ${index + 6} changed height',
          );
        }
      }

      await _capture(tester, 'stable-list-before');

      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(tester.widget<DItem>(card).selected, isTrue);
      expectRowsUnchanged();
      final drag = await tester.startGesture(tester.getCenter(_handle));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, 220));
      await tester.pump();
      expect(currentOffset(), closeTo(offset, .01));
      expectRowsUnchanged();
      await _capture(tester, 'stable-list-pull');
      await drag.up();
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          currentOffset(),
          closeTo(offset, .01),
          reason: 'The revealed list moved during dismissal frame $frame',
        );
        expectRowsUnchanged();
      }
      await tester.pumpAndSettle();
      expect(shell.currentContent?.id, 'latest');
      expect(currentOffset(), closeTo(offset, .01));
      expect(tester.widget<DItem>(card).selected, isFalse);
      expectRowsUnchanged();
      expect(tester.getRect(card), bounds);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'stable-list-after');
    },
    variant: _platforms,
  );

  testWidgets('reading needs a fresh pull after scrolling to the top', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    final scroll = find
        .descendant(
          of: find.byType(TopicView),
          matching: find.byType(CustomScrollView),
        )
        .first;
    final controller = tester.widget<CustomScrollView>(scroll).controller!;
    final origin = tester.getRect(_sheet);
    expect(origin.bottom, 844);
    await tester.drag(scroll, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(tester.getRect(_sheet), origin);
    await tester.drag(scroll, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.topicId, 7);
    expect(tester.getRect(_sheet), origin);
    controller.jumpTo(100);
    await tester.pumpAndSettle();
    final scrollToTop = await tester.startGesture(const Offset(180, 300));
    await scrollToTop.moveBy(const Offset(0, 20));
    await scrollToTop.moveBy(const Offset(0, 180));
    await scrollToTop.moveBy(const Offset(0, 180));
    await tester.pump();
    expect(tester.getRect(_sheet), origin);
    await scrollToTop.up();
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(0, .01));
    expect(shell.currentContent?.topicId, 7);
    final drag = await tester.startGesture(const Offset(180, 500));
    await drag.moveBy(const Offset(0, 20));
    await drag.moveBy(const Offset(0, 170));
    await tester.pump();
    expect(tester.getRect(_sheet).top, greaterThan(origin.top));
    await drag.up();
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('the fixed page header pulls a scrolled topic sheet down', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    final scroll = find
        .descendant(
          of: find.byType(TopicView),
          matching: find.byType(CustomScrollView),
        )
        .first;
    final controller = tester.widget<CustomScrollView>(scroll).controller!;
    controller.jumpTo(600);
    await tester.pumpAndSettle();
    final offset = controller.offset;
    final bounds = tester.getRect(_sheet);
    final header = tester.getRect(_header);
    final entry = shell.mobileNavigation.entryId;
    final headerDrag = find
        .ancestor(of: _header, matching: find.byType(DSheetDragRegion))
        .first;
    final pull = await tester.startGesture(header.center);
    await pull.moveBy(const Offset(0, 20));
    await pull.moveBy(const Offset(0, 70));
    await tester.pump();
    expect(tester.getTopLeft(_sheet).dy, greaterThan(bounds.top));
    expect(tester.getRect(_header), header);
    expect(_dock, findsNothing);
    expect(controller.offset, offset);
    await pull.cancel();
    await tester.pumpAndSettle();
    expect(tester.getRect(_sheet), bounds);
    expect(shell.mobileNavigation.entryId, same(entry));

    await tester.drag(headerDrag, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.getRect(_sheet), bounds);
    expect(shell.mobileNavigation.entryId, same(entry));
    await tester.drag(headerDrag, const Offset(0, 200));
    await tester.pump();
    expect(shell.currentContent?.isTopic, isTrue);
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    final rootEntry = shell.mobileNavigation.entryId;
    await tester.drag(headerDrag, const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.entryId, same(rootEntry));
    shell.toggleMobileSidebar();
    await tester.pumpAndSettle();
    expect(shell.mobileNavigation.sidebarOpen, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('the revealed background rim follows both rounded top corners', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    await shell.forumSettings.setThemeMode(_site, AppThemeMode.dark);
    await tester.pumpAndSettle();
    final pull = await tester.startGesture(tester.getCenter(_handle));
    await pull.moveBy(const Offset(0, 20));
    await pull.moveBy(const Offset(0, 120));
    await tester.pump();
    final viewport = tester.widget<DSheetViewport>(find.byType(DSheetViewport));
    final background = tester.renderObject<RenderBox>(
      find.byWidget(viewport.underlay!),
    );
    final colors = (await tester.runAsync(() async {
      final builder = ui.SceneBuilder();
      tester.binding.renderViews.first.debugLayer!.addToScene(builder);
      final scene = builder.build();
      final image = await scene.toImage(390, 844);
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        double brightness(Offset local) {
          final point = background.localToGlobal(local);
          final index = (point.dy.floor() * image.width + point.dx.floor()) * 4;
          return (bytes.getUint8(index) +
                  bytes.getUint8(index + 1) +
                  bytes.getUint8(index + 2)) /
              3;
        }

        final fill = brightness(const Offset(31, 6));
        final rims = <double>[];
        for (final right in [false, true]) {
          var brightest = 0.0;
          for (var y = 7.0; y <= 13; y++) {
            for (var x = 7.0; x <= 13; x++) {
              final value = brightness(
                Offset(right ? background.size.width - x : x, y),
              );
              if (value > brightest) brightest = value;
            }
          }
          rims.add(brightest);
        }
        return (fill: fill, rims: rims);
      } finally {
        image.dispose();
        scene.dispose();
      }
    }))!;
    for (final (index, rim) in colors.rims.indexed) {
      expect(
        rim,
        greaterThan(colors.fill + 4),
        reason:
            'The ${index == 0 ? 'left' : 'right'} curve must carry the panel rim',
      );
    }
    await _capture(tester, 'background-rim');
    await pull.cancel();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'the topic list controls and text scale with their whole container',
    (tester) async {
      const title = 'Container scaling sample';
      await pumpMobileShellFixture(
        tester,
        topics: const [Topic(id: 7, title: title, slug: 'container-scaling')],
        topic: topicPayload(
          id: 7,
          title: title,
          posts: [
            for (var id = 1; id <= 30; id++)
              Post(
                id: id,
                postNumber: id,
                username: 'reader',
                cooked: '<p>Scrollable post $id</p>',
              ),
          ],
        ),
      );
      Rect painted(Finder finder) {
        final box = tester.renderObject<RenderBox>(finder);
        return Rect.fromPoints(
          box.localToGlobal(Offset.zero),
          box.localToGlobal(box.size.bottomRight(Offset.zero)),
        );
      }

      final panel = painted(find.byKey(const ValueKey('mobile-content-panel')));
      final heading = find.byKey(const ValueKey('topic-list-filter-bar'));
      final card = find.byKey(const ValueKey('topic-card-7'));
      final text = find
          .descendant(of: card, matching: find.byType(TopicTitle))
          .first;
      final original = [painted(heading), painted(text)];
      await tester.tap(card);
      await tester.pumpAndSettle();
      await tester.dragFrom(
        topicReadingViewportRect(tester).center,
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(topicPostList(tester).controller!.offset, greaterThan(300));
      final pull = await tester.startGesture(tester.getCenter(_handle));
      await pull.moveBy(const Offset(0, 20));
      await pull.moveBy(const Offset(0, 160));
      await tester.pump();
      await _capture(tester, 'scrolled-reader-list-controls');
      final viewport = tester.widget<DSheetViewport>(
        find.byType(DSheetViewport),
      );
      final background = painted(find.byWidget(viewport.underlay!));
      final scale = background.width / panel.width;
      for (final (index, finder) in [heading, text].indexed) {
        final now = painted(finder);
        final expected =
            background.topLeft +
            (original[index].topLeft - panel.topLeft) * scale;
        expect(now.left, closeTo(expected.dx, 1));
        expect(now.top, closeTo(expected.dy, 1));
        expect(now.width, closeTo(original[index].width * scale, 2));
        expect(now.height, closeTo(original[index].height * scale, 1));
      }
      await pull.cancel();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets('returning to the top keeps the full header during dismissal', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    final scroll = find
        .descendant(
          of: find.byType(TopicView),
          matching: find.byType(CustomScrollView),
        )
        .first;
    final controller = tester.widget<CustomScrollView>(scroll).controller!;
    await tester.drag(scroll, const Offset(0, -900));
    await tester.pumpAndSettle();
    controller.jumpTo(0);
    await tester.pump();
    // Reverse twice while the topic title is fading, then dismiss from the top.
    controller.jumpTo(160);
    await tester.pump();
    controller.jumpTo(0);
    await tester.pump();
    final band = find.byKey(const ValueKey('topic-header-morph'));
    expect(tester.widget<DHeaderMorph>(band).compact, isFalse);
    final drag = await tester.startGesture(const Offset(180, 500));
    await drag.moveBy(const Offset(0, 20));
    await drag.moveBy(const Offset(0, 170));
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (band.evaluate().isNotEmpty) {
        expect(
          tester.widget<DHeaderMorph>(band).compact,
          isFalse,
          reason: 'dismissal frame $frame',
        );
      }
      if (frame == 4) await drag.up();
    }
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets('the first post stays with the sheet during a reader pull', (
    tester,
  ) async {
    await _openTopic(tester);
    final post = find.byKey(const ValueKey(1));
    double postInset() =>
        tester.getTopLeft(post).dy - tester.getTopLeft(_sheet).dy;
    final inset = postInset();
    final restingTop = tester.getTopLeft(_sheet).dy;
    final drag = await tester.startGesture(
      topicReadingViewportRect(tester).center,
    );
    await drag.moveBy(const Offset(0, 30));
    for (final dy in [70.0, 60.0, -40.0]) {
      await drag.moveBy(Offset(0, dy));
      await tester.pump();
      expect(tester.getTopLeft(_sheet).dy, greaterThan(restingTop));
      expect(postInset(), closeTo(inset, .01));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_sheet).dy, restingTop);
    expect(postInset(), closeTo(inset, .01));
  }, variant: _platforms);

  testWidgets('short pull restores and trackpad pull dismisses at the top', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    final origin = tester.getRect(_sheet);
    final drag = await tester.startGesture(tester.getCenter(_handle));
    await drag.moveBy(
      const Offset(0, 20),
      timeStamp: const Duration(milliseconds: 100),
    );
    await drag.moveBy(
      const Offset(0, 50),
      timeStamp: const Duration(milliseconds: 300),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(_sheet), origin);
    expect(shell.currentContent?.topicId, 7);
    for (var i = 0; i < 4; i++) {
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(180, 500),
          scrollDelta: Offset(0, -45),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(tester.getRect(_sheet).top, greaterThan(origin.top + 120));
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(tester.takeException(), isNull);
  }, variant: _platforms);
  testWidgets(
    'topics opened from Bookmarks use the sheet and return to Bookmarks',
    (tester) async {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      final shell = await pumpMobileShellFixture(tester);
      await openDockPanel(tester);
      final bookmarks = dockPanelTile('Bookmarks');
      await tester.ensureVisible(bookmarks);
      await tester.tap(bookmarks);
      await tester.pumpAndSettle();
      final origin = shell.currentContent;
      shell.openTopic(
        const Topic(id: 7, title: 'Shared topic card', slug: 'shared'),
      );
      await tester.pumpAndSettle();
      expect(_handle, findsOneWidget);
      expect(
        tester.getRect(_sheet).bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      await tester.drag(_handle, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(shell.currentContent, origin);
      expect(_sheet, findsNothing);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('mobile-content-panel')))
            .bottom,
        tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
      );
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  for (final width in [320.0, 1024.0]) {
    testWidgets(
      'sheet fills screen with safe controls and large text at $width with reduced motion',
      (tester) async {
        final shell = await _openTopic(tester, size: Size(width, 844));
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
        await shell.appSettings.setTextScale(AppTextScale.percent200);
        await shell.appSettings.setReduceMotion(true);
        await tester.pumpAndSettle();
        expect(tester.getRect(_sheet).width, width);
        expect(tester.getRect(_sheet).top, 52);
        expect(
          tester.getRect(_sheet).bottom,
          tester.getRect(find.byKey(const ValueKey('mobile-root'))).bottom,
        );
        expect(_dock, findsNothing);
        expect(tester.getSize(_handle), const Size(36, 5));
        await tester.drag(_handle, const Offset(0, 180));
        await tester.pumpAndSettle();
        expect(shell.currentContent?.id, 'latest');
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }

  testWidgets('native trackpad pan at the top dismisses the reader', (
    tester,
  ) async {
    final shell = await _openTopic(tester);
    const point = Offset(180, 500);
    await tester.sendEventToBinding(
      const PointerPanZoomStartEvent(pointer: 99, position: point),
    );
    for (var i = 1; i <= 6; i++) {
      await tester.sendEventToBinding(
        PointerPanZoomUpdateEvent(
          pointer: 99,
          position: point,
          pan: Offset(0, i * 40),
          panDelta: const Offset(0, 40),
          timeStamp: Duration(milliseconds: i * 50),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.sendEventToBinding(
      const PointerPanZoomEndEvent(pointer: 99, position: point),
    );
    await tester.pumpAndSettle();
    expect(shell.currentContent?.id, 'latest');
    expect(tester.takeException(), isNull);
  }, variant: _platforms);
}
