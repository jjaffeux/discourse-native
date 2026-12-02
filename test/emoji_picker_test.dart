import 'dart:async';
import 'dart:convert';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/emoji_picker_store.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/emoji_usage.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/plugins/chat/chat_emoji_usage.dart';
import 'package:discourse_native/src/shell/emoji.dart';
import 'package:discourse_native/src/shell/emoji_picker.dart';
import 'package:discourse_native/src/shell/emoji_picker_controller.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ShaderMaskLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/media_pipeline.dart';

const _siteUrl = 'https://meta.discourse.org';
final _catalog = SiteEmojiCatalog(
  groups: [
    SiteEmojiGroup(
      id: 'smileys_&_emotion',
      emojis: const [
        SiteEmoji(
          name: 'wave',
          url: 'https://emoji.example/wave.png?v=1',
          tonable: true,
        ),
        SiteEmoji(name: 'smile', url: 'https://emoji.example/smile.png'),
      ],
    ),
    SiteEmojiGroup(
      id: 'my_custom_group',
      emojis: const [
        SiteEmoji(name: 'discourse', url: 'https://emoji.example/custom.png'),
      ],
    ),
    SiteEmojiGroup(
      id: 'default',
      emojis: const [
        SiteEmoji(name: 'party', url: 'https://emoji.example/party.png'),
      ],
    ),
  ],
);

void main() {
  setUp(() {
    installTestMediaPipeline(
      client: MockClient((_) async => http.Response('', 404)),
    );
  });

  for (final available in [true, false]) {
    testWidgets('picker reserves empty artwork space when available=$available', (
      tester,
    ) async {
      final response = Completer<http.Response>();
      installTestMediaPipeline(client: MockClient((_) => response.future));
      final controller = _pickerController(
        ({refresh = false}) async => _catalog,
      );
      addTearDown(controller.dispose);
      await controller.load();
      String? selected;
      await tester.pumpWidget(
        _pickerHarness(controller, onPicked: (code) => selected = code),
      );

      final cell = find.byKey(
        const ValueKey('emoji-picker-cell-smileys_&_emotion-0-wave'),
      );
      final artwork = find.descendant(
        of: cell,
        matching: find.byType(EmojiImage),
      );
      final skeleton = find.descendant(
        of: cell,
        matching: find.byType(DSkeleton),
      );
      final cellBounds = tester.getRect(cell);
      final artworkBounds = tester.getRect(artwork);
      expect(artworkBounds.size, const Size.square(24));
      expect(skeleton, findsNothing);
      expect(
        find.descendant(of: cell, matching: find.byType(Image)),
        findsNothing,
      );
      expect(find.text(':wave:'), findsNothing);

      response.complete(
        available
            ? http.Response.bytes(
                base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8'
                  'BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
                ),
                200,
              )
            : http.Response('', 404),
      );
      await tester.pumpAndSettle();
      if (available) {
        final image = tester.widget<Image>(
          find.descendant(of: cell, matching: find.byType(Image)),
        );
        await tester.runAsync(
          () => precacheImage(image.image, tester.element(cell)),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(
            find.descendant(of: cell, matching: find.byType(Image)),
          ),
          artworkBounds.size,
        );
      } else {
        expect(
          find.descendant(of: cell, matching: find.byType(Image)),
          findsNothing,
        );
      }
      expect(skeleton, findsNothing);
      expect(tester.getRect(cell), cellBounds);
      expect(tester.getRect(artwork), artworkBounds);
      expect(find.text(':wave:'), findsNothing);
      await tester.tap(cell);
      expect(selected, 'wave');
    });
  }

  testWidgets('desktop opens an anchored popover and returns a toned code', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? selected;
    final store = EmojiPickerStore(persistence: _MemoryPersistence());

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  selected = await showEmojiPicker(
                    context: context,
                    siteUrl: _siteUrl,
                    pickerContext: CoreEmojiUsageContexts.topic,
                    store: store,
                    loadCatalog: ({refresh = false}) async => _catalog,
                    loadSearchAliases: ({refresh = false}) async => const {},
                  );
                },
                child: const Text('Open emoji'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open emoji'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('emoji-picker-desktop-popover')),
      findsOneWidget,
    );
    final search = tester.widget<DInput>(
      find.byKey(const ValueKey('emoji-picker-search')),
    );
    final searchGroup = find.ancestor(
      of: find.byKey(const ValueKey('emoji-picker-search')),
      matching: find.byType(DInputGroup),
    );
    final editor = find.descendant(
      of: searchGroup,
      matching: find.byType(EditableText),
    );
    expect(searchGroup, findsOneWidget);
    expect(tester.widget<DInputGroup>(searchGroup).borderless, isTrue);
    expect(tester.widget<EditableText>(editor).style.fontSize, 13);
    expect(search.focusNode, isNotNull);
    expect(search.focusNode!.hasFocus, isTrue);
    expect(
      find.byKey(const ValueKey('emoji-picker-category-nav-desktop')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('emoji-picker-category-my_custom_group')),
      findsOneWidget,
    );
    expect(find.text('my_custom_group'), findsOneWidget);
    expect(find.text('Custom emojis'), findsOneWidget);
    final smileysCategory = tester.getRect(
      find.byKey(const ValueKey('emoji-picker-category-smileys_&_emotion')),
    );
    final customCategory = tester.getRect(
      find.byKey(const ValueKey('emoji-picker-category-my_custom_group')),
    );
    final wave = tester.getRect(find.bySemanticsLabel('Insert :wave:'));
    expect(smileysCategory.top, customCategory.top);
    expect(customCategory.left - smileysCategory.right, 4);
    expect(smileysCategory.height, 26);
    expect(smileysCategory.width, 34);
    final smileysIcon = find.descendant(
      of: find.byKey(const ValueKey('emoji-picker-category-smileys_&_emotion')),
      matching: find.byType(DIcon),
    );
    expect(tester.widget<DIcon>(smileysIcon).icon, DIcons.faceSmile);
    expect(tester.getSize(smileysIcon).height, 12);
    expect(wave.top, greaterThan(smileysCategory.bottom));
    expect(wave.size, const Size.square(34));

    await tester.tap(find.byKey(const ValueKey('emoji-picker-tone')));
    await tester.pumpAndSettle();
    final swatches = [
      for (final tone in EmojiSkinTone.values)
        find.byKey(ValueKey<(String, EmojiSkinTone?)>(('d-select-item', tone))),
    ];
    final firstTone = tester.getRect(swatches.first);
    final lastTone = tester.getRect(swatches.last);
    expect(firstTone.size, const Size.square(30));
    expect(lastTone.top, firstTone.top);
    expect(lastTone.left - firstTone.left, 5 * 32);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(swatches.first, findsNothing);
    expect(
      find.byKey(const ValueKey('emoji-picker-desktop-popover')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('emoji-picker-tone')));
    await tester.pumpAndSettle();
    for (var index = 0; index < 3; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(swatches.first, findsNothing);

    await tester.enterText(editor, 'unknown emoji');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(search.focusNode!.hasFocus, isTrue);

    await tester.enterText(editor, 'wave');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(selected, 'wave:t4');
    expect(
      find.byKey(const ValueKey('emoji-picker-desktop-popover')),
      findsNothing,
    );
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'mobile picker rests short and expands above the keyboard on $platform',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
        addTearDown(tester.view.reset);
        String? selected;
        final catalog = SiteEmojiCatalog(
          groups: [
            ..._catalog.groups,
            SiteEmojiGroup(
              id: 'people_&_body',
              emojis: const [
                SiteEmoji(
                  name: 'clap',
                  url: 'https://emoji.example/clap.png',
                  tonable: true,
                ),
              ],
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme:
                (platform == TargetPlatform.iOS
                        ? AppTheme.light
                        : AppTheme.dark)
                    .copyWith(platform: platform),
            home: Scaffold(
              body: SafeArea(
                child: Builder(
                  builder: (context) => DButton(
                    onPressed: () async {
                      selected = await showEmojiPicker(
                        context: context,
                        siteUrl: _siteUrl,
                        pickerContext: chatEmojiUsageContext,
                        store: EmojiPickerStore(
                          persistence: _MemoryPersistence(),
                        ),
                        loadCatalog: ({refresh = false}) async => catalog,
                        loadSearchAliases: ({refresh = false}) async =>
                            const {},
                      );
                    },
                    label: const Text('Open emoji'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open emoji'));
        await tester.pumpAndSettle();
        final sheet = find.byType(DSheetContent);
        final input = find.byType(EditableText);
        final navigation = find.byKey(
          const ValueKey('emoji-picker-category-nav-touch'),
        );
        final smileys = find.byKey(
          const ValueKey('emoji-picker-cell-smileys_&_emotion-0-wave'),
        );
        expect(navigation, findsOneWidget);
        expect(tester.getSize(smileys), const Size.square(44.5));
        expect(
          tester.getSize(
            find.descendant(of: smileys, matching: find.byType(EmojiImage)),
          ),
          const Size.square(31.5),
        );
        expect(find.text('Skin tone'), findsNothing);
        expect(find.byTooltip('Choose skin tone'), findsOneWidget);
        final tonePreview = tester.widget<EmojiImage>(
          find.descendant(
            of: find.byKey(const ValueKey('emoji-picker-tone')),
            matching: find.byType(EmojiImage),
          ),
        );
        expect(tonePreview.url, 'https://emoji.example/clap.png');
        expect(tonePreview.size, 23.5);
        final smileysCategory = find.byKey(
          const ValueKey('emoji-picker-category-smileys_&_emotion'),
        );
        expect(tester.getSize(smileysCategory), const Size(34, 36));
        final search = find.byType(DInputGroup);
        expect(tester.widget<DInputGroup>(search).borderless, isTrue);
        expect(tester.widget<EditableText>(input).style.fontSize, 17);
        final searchBounds = tester.getRect(search);
        final sheetBounds = tester.getRect(sheet);
        final navigationBounds = tester.getRect(navigation);
        final searchIcon = find.descendant(
          of: search,
          matching: find.byType(DIcon),
        );
        expect(tester.getTopLeft(searchIcon).dx - sheetBounds.left, 20);
        expect(searchBounds.height, 40);
        expect(navigationBounds.top, greaterThan(searchBounds.bottom));
        expect(
          navigationBounds.bottom,
          lessThan(tester.getTopLeft(smileys).dy),
        );
        expect(navigationBounds.right, lessThanOrEqualTo(sheetBounds.right));
        expect(find.byKey(const ValueKey('emoji-picker-close')), findsNothing);
        expect(find.byTooltip('Close'), findsNothing);

        expect(
          find.byKey(const ValueKey('emoji-picker-desktop-popover')),
          findsNothing,
        );
        expect(tester.getSize(sheet).height, closeTo(844 * .55, 1));
        expect(tester.getTopLeft(sheet).dy, closeTo(844 * .45, 1));
        expect(tester.getTopLeft(sheet).dx, 0);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(sheet).dy, lessThan(844 * .45));
        expect(tester.getBottomLeft(navigation).dy, lessThanOrEqualTo(544));
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(tester.takeException(), isNull);

        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpAndSettle();
        expect(tester.getSize(sheet).height, closeTo(844 * .55, 1));
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.enterText(input, 'smile');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final result = find.bySemanticsLabel('Insert :smile:');
        expect(navigation, findsNothing);
        expect(tester.getSize(result), const Size.square(44.5));
        await tester.tap(result);
        await tester.pumpAndSettle();
        expect(selected, 'smile');
        expect(sheet, findsNothing);

        tester.view.viewInsets = const FakeViewPadding();
        await tester.tap(find.text('Open emoji'));
        await tester.pumpAndSettle();
        await tester.enterText(input, 'no_such_emoji');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);

        await tester.enterText(input, 's');
        if (platform == TargetPlatform.iOS) {
          await tester.testTextInput.receiveAction(TextInputAction.search);
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }
        await tester.pumpAndSettle();
        expect(selected, 'smile');
        expect(sheet, findsNothing);

        await tester.tap(find.text('Open emoji'));
        await tester.pumpAndSettle();
        expect(tester.widget<EditableText>(input).controller.text, isEmpty);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        final toneTrigger = find.byKey(const ValueKey('emoji-picker-tone'));
        await tester.tap(toneTrigger);
        await tester.pumpAndSettle();
        final swatches = [
          for (final tone in EmojiSkinTone.values)
            find.byKey(
              ValueKey<(String, EmojiSkinTone?)>(('d-select-item', tone)),
            ),
        ];
        final firstTone = tester.getRect(swatches.first);
        final lastTone = tester.getRect(swatches.last);
        expect(firstTone.size, const Size.square(39));
        expect(lastTone.top, firstTone.top);
        expect(lastTone.left - firstTone.left, 5 * 41);
        expect(firstTone.bottom, lessThanOrEqualTo(544));
        expect(sheet, findsOneWidget);
        await tester.tap(swatches[2].hitTestable());
        await tester.pumpAndSettle();
        expect(swatches.first, findsNothing);
        expect(
          tester.widget<DSelect<EmojiSkinTone>>(toneTrigger).value,
          EmojiSkinTone.t3,
        );
        expect(sheet, findsOneWidget);
        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpAndSettle();
        final grabber = find.byKey(const ValueKey('sheet-drag-handle'));
        await tester.drag(grabber, const Offset(0, -250));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(sheet).dy, lessThan(844 * .45));
        await tester.drag(grabber, const Offset(0, 700));
        await tester.pumpAndSettle();
        expect(selected, isNull);
        expect(sheet, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('desktop picker centers when its live anchor disappears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final showAnchor = ValueNotifier(true);
    addTearDown(showAnchor.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: showAnchor,
            builder: (context, visible, _) => visible
                ? Align(
                    alignment: Alignment.bottomLeft,
                    child: EmojiPickerAnchor(
                      child: Builder(
                        builder: (anchorContext) => FilledButton(
                          onPressed: () => unawaited(
                            showEmojiPicker(
                              context: anchorContext,
                              anchorContext: anchorContext,
                              siteUrl: _siteUrl,
                              pickerContext: CoreEmojiUsageContexts.topic,
                              store: EmojiPickerStore(
                                persistence: _MemoryPersistence(),
                              ),
                              loadCatalog: ({refresh = false}) async =>
                                  _catalog,
                              loadSearchAliases: ({refresh = false}) async =>
                                  const {},
                            ),
                          ),
                          child: const Text('Open live anchor'),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open live anchor'));
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('emoji-picker-desktop-popover'));
    expect(tester.getCenter(picker).dx, lessThan(450));

    showAnchor.value = false;
    await tester.pump();
    await tester.pump();
    expect(tester.getCenter(picker), const Offset(450, 350));

    await tester.tapAt(const Offset(890, 10));
    await tester.pumpAndSettle();
  });

  testWidgets('mobile category heading and bar follow the grid', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = SiteEmojiCatalog(
      groups: [
        for (var group = 0; group < 15; group++)
          SiteEmojiGroup(
            id: 'group-$group',
            emojis: [
              for (var index = 0; index < 24; index++)
                SiteEmoji(
                  name: 'emoji-$group-$index',
                  url: 'https://emoji.example/$group-$index.png',
                ),
            ],
          ),
      ],
    );
    final controller = EmojiPickerController(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      store: EmojiPickerStore(persistence: _MemoryPersistence()),
      loadCatalog: ({refresh = false}) async => catalog,
      loadSearchAliases: ({refresh = false}) async => const {},
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark.copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: EmojiPicker(
            controller: controller,
            touch: true,
            onPicked: (_) {},
            onDismiss: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final grid = tester.widget<CustomScrollView>(
      find.byKey(const ValueKey('emoji-picker-groups')),
    );
    final navigation = find.byKey(
      const ValueKey('emoji-picker-category-nav-touch'),
    );
    Rect cellBounds(int index) => tester.getRect(
      find.byKey(ValueKey('emoji-picker-cell-group-0-$index-emoji-0-$index')),
    );
    final first = cellBounds(0);
    final viewportTop = tester
        .getTopLeft(find.byKey(const ValueKey('emoji-picker-groups')))
        .dy;
    expect(first.top - viewportTop, 10);
    expect(first.left, closeTo(14.5, .01));
    expect(cellBounds(6).top, closeTo(first.top, .01));
    expect(cellBounds(6).right, closeTo(375.5, .01));
    expect(cellBounds(7).left, closeTo(first.left, .01));
    expect(cellBounds(7).top - first.bottom, closeTo(2.5, .01));
    final firstHeading = find.text('group-0').hitTestable();
    final headingPosition = tester.getTopLeft(firstHeading);
    final thirdRow = cellBounds(14);
    grid.controller!.jumpTo(73);
    await tester.pumpAndSettle();
    expect(cellBounds(14).top, closeTo(thirdRow.top - 73, .01));
    expect(tester.getTopLeft(firstHeading), headingPosition);
    grid.controller!.jumpTo(0);
    await tester.pumpAndSettle();

    final bar = tester.state<ScrollableState>(
      find.descendant(of: navigation, matching: find.byType(Scrollable)),
    );
    final search = tester.widget<DInput>(find.byType(DInput)).focusNode!;
    expect(bar.position.pixels, 0);
    for (final atEnd in [true, false]) {
      grid.controller!.jumpTo(
        atEnd ? grid.controller!.position.maxScrollExtent : 0,
      );
      await tester.pumpAndSettle();
      final category = find.byKey(
        ValueKey('emoji-picker-category-group-${atEnd ? 14 : 0}'),
      );
      expect(tester.widget<DToggle>(category).pressed, isTrue);
      if (atEnd) expect(bar.position.pixels, greaterThan(0));
      final bounds = tester.getRect(category);
      final viewport = tester.getRect(navigation);
      expect(bounds.left, greaterThanOrEqualTo(viewport.left));
      expect(bounds.right, lessThanOrEqualTo(viewport.right));
      expect(search.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    }
    expect(bar.position.pixels, 0);

    final category = find.byKey(
      const ValueKey('emoji-picker-category-group-4'),
    );
    await tester.tap(category);
    await tester.pumpAndSettle();

    expect(tester.widget<DToggle>(category).pressed, isTrue);
    final chosenHeading = find.text('group-4').hitTestable();
    expect(tester.getTopLeft(chosenHeading), headingPosition);
    final chosenCell = find.byKey(
      const ValueKey('emoji-picker-cell-group-4-0-emoji-4-0'),
    );
    expect(tester.getTopLeft(chosenCell).dy, closeTo(first.top, .01));
    expect(bar.position.pixels, 0);

    final searchField = find.byKey(const ValueKey('emoji-picker-search'));
    await tester.enterText(searchField, 'emoji-4-0');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(chosenHeading, findsNothing);
    expect(navigation, findsNothing);
    expect(find.bySemanticsLabel('Insert :emoji-4-0:'), findsOneWidget);
  });

  testWidgets('selects by keyboard before and after clearing search', (
    tester,
  ) async {
    final store = EmojiPickerStore(persistence: _MemoryPersistence());
    await store.trackEmoji(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      emoji: 'smile',
    );
    final controller = EmojiPickerController(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      store: store,
      loadCatalog: ({refresh = false}) async => _catalog,
      loadSearchAliases: ({refresh = false}) async => const {},
      searchDebounce: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.load();
    String? selected;
    var dismissed = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: SizedBox(
            width: 405,
            height: 360,
            child: EmojiPicker(
              controller: controller,
              touch: false,
              onPicked: (code) => selected = code,
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Frequently used'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('emoji-picker-clear-history')));
    await tester.pumpAndSettle();
    expect(find.text('Frequently used'), findsNothing);

    final search = find.byKey(const ValueKey('emoji-picker-search'));
    await tester.enterText(search, 'wave');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selected, 'wave');
    for (final activation in [
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.numpadEnter,
    ]) {
      selected = null;
      await tester.sendKeyEvent(activation);
      await tester.pump();
      expect(selected, 'wave');
    }
    final cell = find.byKey(const ValueKey('emoji-picker-cell-search-0-wave'));
    final target = find.descendant(of: cell, matching: find.byType(DItem));
    expect(target, findsOneWidget);
    expect(tester.getRect(target), tester.getRect(cell));
    selected = null;
    await tester.tap(target);
    await tester.pump();
    expect(selected, 'wave');

    selected = null;
    await tester.tap(find.byKey(const ValueKey('emoji-picker-clear-search')));
    await tester.pumpAndSettle();
    expect(controller.query, isEmpty);
    expect(tester.widget<DInput>(search).focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, 'smile');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, 'discourse');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(dismissed, isTrue);
  });

  testWidgets('search loads without spinners', (tester) async {
    final controller = EmojiPickerController(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      store: EmojiPickerStore(persistence: _MemoryPersistence()),
      loadCatalog: ({refresh = false}) async => _catalog,
      loadSearchAliases: ({refresh = false}) async => const {},
      searchDebounce: const Duration(seconds: 1),
    );
    addTearDown(controller.dispose);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: SizedBox(
            width: 405,
            height: 360,
            child: EmojiPicker(
              controller: controller,
              touch: false,
              onPicked: (_) {},
              onDismiss: () {},
            ),
          ),
        ),
      ),
    );

    final search = find.byKey(const ValueKey('emoji-picker-search'));
    await tester.enterText(search, 'waiting');
    await tester.pump();

    expect(controller.searchPending, isTrue);
    expect(
      find.descendant(of: search, matching: find.byType(DSpinner)),
      findsNothing,
    );
    expect(find.byType(DSpinner), findsNothing);
    expect(
      find.byKey(const ValueKey('emoji-picker-clear-search')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('emoji-picker-clear-search')));
    await tester.pump();
    expect(controller.searchPending, isFalse);
  });

  testWidgets('resizing updates the nearest keyboard column', (tester) async {
    final catalog = SiteEmojiCatalog(
      groups: [
        SiteEmojiGroup(
          id: 'custom',
          emojis: [
            for (var index = 0; index < 8; index++)
              SiteEmoji(
                name: 'emoji_$index',
                url: 'https://emoji.example/$index.png',
              ),
          ],
        ),
      ],
    );
    final controller = _pickerController(({refresh = false}) async => catalog);
    addTearDown(controller.dispose);
    await controller.load();
    String? selected;
    Widget picker(double width) => _pickerHarness(
      controller,
      width: width,
      onPicked: (code) => selected = code,
    );
    await tester.pumpWidget(picker(156));
    await tester.tap(find.byKey(const ValueKey('emoji-picker-search')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, 'emoji_1');

    await tester.pumpWidget(picker(120));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, 'emoji_4');
  });

  testWidgets('controller replacement and retry replace same-name artwork', (
    tester,
  ) async {
    SiteEmojiCatalog catalog(String version) => SiteEmojiCatalog(
      groups: [
        SiteEmojiGroup(
          id: 'custom',
          emojis: [
            SiteEmoji(
              name: 'smile',
              url: 'https://emoji.example/smile-$version.png',
            ),
          ],
        ),
      ],
    );
    final first = _pickerController(
      ({refresh = false}) async => catalog('one'),
    );
    final second = _pickerController(
      ({refresh = false}) async => catalog(refresh ? 'three' : 'two'),
    );
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.load();
    await second.load();
    String artwork() => tester
        .widget<EmojiImage>(
          find.descendant(
            of: find.byKey(const ValueKey('emoji-picker-cell-custom-0-smile')),
            matching: find.byType(EmojiImage),
          ),
        )
        .url;

    await tester.pumpWidget(_pickerHarness(first, onPicked: (_) {}));
    expect(artwork(), 'https://emoji.example/smile-one.png');
    await tester.pumpWidget(_pickerHarness(second, onPicked: (_) {}));
    expect(artwork(), 'https://emoji.example/smile-two.png');

    await second.retry();
    await tester.pumpAndSettle();
    expect(artwork(), 'https://emoji.example/smile-three.png');
  });

  testWidgets('desktop category heading remains visible while scrolling', (
    tester,
  ) async {
    final controller = _pickerController(
      ({refresh = false}) async => SiteEmojiCatalog(
        groups: [
          SiteEmojiGroup(
            id: 'first',
            emojis: [
              for (var index = 0; index < 120; index++)
                SiteEmoji(
                  name: 'e$index',
                  url: 'https://emoji.example/$index.png',
                ),
            ],
          ),
          ..._catalog.groups,
        ],
      ),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(_pickerHarness(controller, onPicked: (_) {}));

    final grid = tester.widget<CustomScrollView>(
      find.byKey(const ValueKey('emoji-picker-groups')),
    );
    Rect cell(int index) => tester.getRect(
      find.byKey(ValueKey('emoji-picker-cell-first-$index-e$index')),
    );
    expect(cell(9).top, cell(0).top);
    expect(cell(10).left, closeTo(cell(0).left, .01));
    expect(cell(10).top - cell(0).bottom, 2);

    final heading = find.text('first').hitTestable();
    final top = tester.getTopLeft(heading);
    final viewportTop = tester
        .getTopLeft(find.byKey(const ValueKey('emoji-picker-groups')))
        .dy;
    expect(cell(0).top - viewportTop, 10);
    expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    grid.controller!.jumpTo(73);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(heading), top);
    expect(tester.layers.whereType<ShaderMaskLayer>(), hasLength(1));

    tester.view.physicalSize = const Size(800, 160);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.enterText(
      find.byKey(const ValueKey('emoji-picker-search')),
      'e',
    );
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    final results = tester.widget<CustomScrollView>(
      find.byKey(const ValueKey('emoji-picker-search-results')),
    );
    final maxScrollExtent = results.controller!.position.maxScrollExtent;
    expect(maxScrollExtent, greaterThan(20));
    results.controller!.jumpTo(maxScrollExtent / 2);
    await tester.pumpAndSettle();
    expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
  });

  testWidgets('grouped keyboard navigation preserves the nearest column', (
    tester,
  ) async {
    final controller = EmojiPickerController(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      store: EmojiPickerStore(persistence: _MemoryPersistence()),
      loadCatalog: ({refresh = false}) async => _catalog,
      loadSearchAliases: ({refresh = false}) async => const {},
      searchDebounce: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.load();
    String? selected;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: SizedBox(
            width: 405,
            height: 360,
            child: EmojiPicker(
              controller: controller,
              touch: false,
              onPicked: (code) => selected = code,
              onDismiss: () {},
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(selected, 'discourse');
  });
}

EmojiPickerController _pickerController(EmojiCatalogLoader loadCatalog) =>
    EmojiPickerController(
      siteUrl: _siteUrl,
      context: CoreEmojiUsageContexts.topic,
      store: EmojiPickerStore(persistence: _MemoryPersistence()),
      loadCatalog: loadCatalog,
      loadSearchAliases: ({refresh = false}) async => const {},
      searchDebounce: Duration.zero,
    );

Widget _pickerHarness(
  EmojiPickerController controller, {
  required ValueChanged<String> onPicked,
  double width = 405,
}) => MaterialApp(
  scrollBehavior: const DScrollBehavior(),
  theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        height: 360,
        child: EmojiPicker(
          controller: controller,
          touch: false,
          onPicked: onPicked,
          onDismiss: () {},
        ),
      ),
    ),
  ),
);

final class _MemoryPersistence implements EmojiPickerPersistence {
  final Map<String, String> values = {};

  @override
  Future<String?> readPreferences({required String siteUrl}) async =>
      values[siteUrl];

  @override
  Future<bool> writePreferences({
    required String siteUrl,
    required String encoded,
  }) async {
    values[siteUrl] = encoded;
    return true;
  }
}
