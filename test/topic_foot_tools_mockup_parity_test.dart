import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/foundation/icons/d_native_icons.dart';
import 'package:discourse_native/src/shell/topic_progress.dart';
import 'package:discourse_native/src/ui/foundation/control_artwork.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mobile_topic_layout_test.dart' show pumpMobileTopicFixture;
import 'support/load_test_fonts.dart';
import 'support/pixel_samples.dart';

const _capture = String.fromEnvironment('TOPIC_FOOT_CAPTURE_DIR');

void main() {
  setUpAll(() async {
    if (_capture.isEmpty) return;
    await loadTestFonts();
    final system = File('/System/Library/Fonts/SFNS.ttf').readAsBytesSync();
    for (final family in [
      '.AppleSystemUIFont',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
      'Roboto',
    ]) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(system)))).load();
    }
  });
  const platforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  Finder surface(Finder control) =>
      find.descendant(of: control, matching: find.byType(DControlArtwork));
  Iterable<DIconData> icons(WidgetTester tester, Finder control) => tester
      .widgetList<DIcon>(
        find.descendant(of: control, matching: find.byType(DIcon)),
      )
      .map((icon) => icon.icon);

  testWidgets('the topic foot says its tools and count as the mockup does', (
    tester,
  ) async {
    await pumpMobileTopicFixture(tester);
    final bookmark = find.byKey(const ValueKey('topic-header-bookmark-button'));
    final level = find.byKey(
      const ValueKey('topic-header-notification-button'),
    );
    final more = find.byKey(const ValueKey('topic-more-actions'));
    final progress = find.byKey(const ValueKey('topic-progress-button'));

    // What acts on the topic at once shares one pill, the level button no
    // longer saying it opens with a chevron.
    final pill = find.ancestor(
      of: bookmark,
      matching: find.byType(DButtonGroup),
    );
    expect(find.descendant(of: pill, matching: level), findsOneWidget);
    expect(icons(tester, level), isNot(contains(DNativeIcons.filterChevron)));
    expect(
      tester.getRect(surface(level)).left,
      tester.getRect(surface(bookmark)).right,
    );

    // Both glyphs are centred in equal halves of the shared pill.
    Rect glyph(Finder control) => tester.getRect(
      find.descendant(of: control, matching: find.byType(DIcon)).first,
    );
    for (final control in [bookmark, level]) {
      final bounds = tester.getRect(surface(control));
      expect(bounds.size, const Size(50, 50));
      expect(glyph(control).center, bounds.center);
    }

    // The menu of more is a circle of its own, its ellipsis upright.
    expect(icons(tester, more), [DIcons.ellipsisVertical]);
    expect(tester.getRect(surface(more)).size, const Size(50, 50));
    expect(find.descendant(of: pill, matching: more), findsNothing);
    for (final icon in [bookmark, level, more]) {
      expect(
        tester
            .getSize(find.descendant(of: icon, matching: find.byType(DIcon)))
            .height,
        15,
      );
    }

    // The count uses the same height as the tools, with 16 in on each side.
    final countPill = tester.getRect(surface(progress));
    expect(countPill.height, 50);
    final countText = tester.getRect(
      find.descendant(of: progress, matching: find.byType(TopicPostCount)),
    );
    expect(countText.left - countPill.left, moreOrLessEquals(16));
    expect(countPill.right - countText.right, moreOrLessEquals(16));
    for (final tool in [bookmark, more]) {
      expect(
        tester.getRect(surface(tool)).center.dy,
        moreOrLessEquals(countPill.center.dy),
      );
    }

    // The count reads as the timeline says it: where you are large and
    // strong, out of how many small and quiet, in tabular figures.
    final count = find.descendant(
      of: progress,
      matching: find.byType(TopicPostCount),
    );
    expect(count, findsOneWidget);
    final text = tester.widget<RichText>(
      find.descendant(of: count, matching: find.byType(RichText)),
    );
    expect(text.text.toPlainText(), '1 / 4');
    final span = (text.text as TextSpan).children!.single as TextSpan;
    expect(span.style!.fontSize, 17);
    expect(span.style!.fontWeight, FontWeight.w700);
    final total = span.children!.single as TextSpan;
    expect(total.style!.fontSize, 13);
    expect(total.style!.fontWeight, FontWeight.w600);
    expect(total.style!.color, isNot(span.style!.color));
    expect(
      text.text.style!.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );

    expect(tester.takeException(), isNull);
    if (_capture.isNotEmpty) {
      // Real time lets the shell's platform streams start with no plugin
      // behind them, which says nothing about the foot.
      final reported = FlutterError.onError;
      FlutterError.onError = (_) {};
      addTearDown(() => FlutterError.onError = reported);
      await tester.runAsync(() async {
        RenderObject root = tester.renderObject(progress);
        while (root.parent != null) {
          root = root.parent!;
        }
        final builder = ui.SceneBuilder();
        (root as RenderView).debugLayer!.addToScene(builder);
        final scene = builder.build();
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        final image = await scene.toImage(
          size.width.toInt(),
          size.height.toInt(),
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_capture).create(recursive: true);
        await File(
          '$_capture/topic-foot-${defaultTargetPlatform.name}.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        scene.dispose();
      });
    }
  }, variant: platforms);

  for (final brightness in Brightness.values) {
    testWidgets(
      'the topic footer paints the solid mockup tint in ${brightness.name}',
      (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('org.discourse.native/notification_opens'),
          (_) async => null,
        );
        await pumpMobileTopicFixture(tester);

        final bookmark = find.byKey(
          const ValueKey('topic-header-bookmark-button'),
        );
        final context = tester.element(bookmark);
        expect(Theme.of(context).brightness, brightness);
        final tokens = DTokens.of(context);
        final expected = Color.alphaBlend(
          tokens.foreground.withValues(alpha: .08),
          tokens.panelBackground,
        ).toARGB32();
        final footer = find
            .ancestor(of: bookmark, matching: find.byType(RepaintBoundary))
            .first;
        final origin = tester.getTopLeft(footer);
        const keys = [
          'topic-header-bookmark-button',
          'topic-header-notification-button',
          'topic-more-actions',
          'topic-progress-button',
        ];
        final pixels = await samplePixels(tester, footer, [
          for (final key in keys)
            tester.getRect(surface(find.byKey(ValueKey(key)))).topCenter -
                origin +
                const Offset(0, 8),
        ]);
        for (final (index, key) in keys.indexed) {
          expect(pixels[index].toARGB32(), expected, reason: key);
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets('the topic bell paints as tall as the bookmark with Tabler', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.discourse.native/notification_opens'),
      (_) async => null,
    );
    final shell = await pumpMobileTopicFixture(tester);
    await shell.forumSettings.setShared(
      shell.forumSettings.shared.copyWith(iconSet: DIconSet.tabler),
    );
    await tester.pumpAndSettle();

    Rect iconRect(String key) => tester.getRect(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(DIcon),
      ),
    );
    final bookmark = iconRect('topic-header-bookmark-button');
    final bell = iconRect('topic-header-notification-button');
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    final heights = await tester.runAsync(
      () async => (
        bookmark: await _paintedIconHeight(layer, bookmark),
        bell: await _paintedIconHeight(layer, bell),
      ),
    );
    expect(heights!.bookmark, greaterThan(40));
    expect(heights.bell, closeTo(heights.bookmark, 1));
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('the topic footer stays in place when a toast appears', (
    tester,
  ) async {
    await pumpMobileTopicFixture(tester);
    final progress = find.byKey(const ValueKey('topic-progress-button'));
    final rest = tester.getRect(progress);
    DToast.show(tester.element(progress), 'Bookmarked');
    await tester.pumpAndSettle();
    expect(find.text('Bookmarked'), findsOneWidget);
    expect(find.byType(DMobileDock), findsNothing);
    expect(tester.getRect(progress), rest);
  }, variant: platforms);

  testWidgets('the timeline says the count as its button does', (tester) async {
    await pumpMobileTopicFixture(tester);
    await tester.tap(find.byKey(const ValueKey('topic-progress-button')));
    await tester.pumpAndSettle();
    final selection = find.byKey(const ValueKey('topic-progress-selection'));
    expect(tester.widget(selection), isA<TopicPostCount>());
    expect(
      tester.widget<TopicPostCount>(selection),
      isA<TopicPostCount>()
          .having((count) => count.position, 'position', 1)
          .having((count) => count.total, 'total', 4),
    );
    expect(tester.takeException(), isNull);
  }, variant: platforms);
}

Future<int> _paintedIconHeight(OffsetLayer layer, Rect rect) async {
  final image = await layer.toImage(rect.inflate(1), pixelRatio: 3);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final width = image.width;
  final height = image.height;
  image.dispose();
  final background = bytes.getUint8(1);
  final paintedRows = <int>[];
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final green = bytes.getUint8((y * width + x) * 4 + 1);
      if ((green - background).abs() > 32) {
        paintedRows.add(y);
        break;
      }
    }
  }
  return paintedRows.isEmpty ? 0 : paintedRows.last - paintedRows.first + 1;
}
