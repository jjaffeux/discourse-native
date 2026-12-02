import 'dart:convert';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/emoji_picker_store.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/emoji_usage.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/core_plugin_host.dart';
import 'package:discourse_native/src/shell/composer/components/emoji.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/emoji.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';
import 'support/media_pipeline.dart';

const _site = 'https://meta.discourse.org';
const _user = DiscourseUser(id: 7, username: 'reader');

SiteEmojiCatalog get _catalog => SiteEmojiCatalog(
  groups: [
    SiteEmojiGroup(
      id: 'smileys_&_emotion',
      emojis: const [
        SiteEmoji(
          name: 'wave',
          url: 'https://cdn.example/wave.png',
          tonable: true,
        ),
      ],
    ),
  ],
);

Future<ShellController> _openComposer({bool emojiEnabled = true}) async {
  final api = FakeDiscourseApi(
    user: _user,
    feeds: const {'/latest.json': <Topic>[]},
    topics: {7: topicPayload(id: 7, title: 'Emoji', canCreatePost: true)},
    siteConfigs: {_site: SiteConfig(emojiEnabled: emojiEnabled)},
    emojiCatalogsBySite: {_site: _catalog},
  );
  final authenticator = FakeAuthenticator()..keys[_site] = 'api-key';
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: _user),
    ]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
  );
  await shell.load();
  shell.pushContent(
    ContentRoute.topic(topicId: 7, slug: 'emoji', title: 'Emoji'),
  );
  await shell.loadTopic(7, 'emoji');
  shell.openReply();
  return shell;
}

Future<void> _pumpComposer(WidgetTester tester, ShellController shell) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
      home: ShellScope(
        controller: shell,
        child: Scaffold(body: ComposerPanel(composer: shell.visibleComposer!)),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('picker wrapper inserts a Unicode choice at its captured caret', (
    tester,
  ) async {
    installTestMediaPipeline(
      client: MockClient((_) async => http.Response('', 404)),
    );
    final composer = ComposerController(
      const ReplyComposerTarget(
        siteUrl: _site,
        topicId: 7,
        slug: 'emoji',
        privateMessageTopic: false,
        topicTitle: 'Emoji',
      ),
    );
    addTearDown(composer.dispose);
    composer.text.value = const TextEditingValue(
      text: '🧵 :tür after',
      selection: TextSelection.collapsed(offset: 7),
    );
    final catalog = SiteEmojiCatalog(
      groups: [
        SiteEmojiGroup(
          id: 'flags',
          emojis: const [
            SiteEmoji(name: 'türkiye', url: 'https://emoji.example/tr.png'),
          ],
        ),
      ],
    );
    final store = EmojiPickerStore(persistence: _EmojiMemoryPersistence());
    final host = PluginEmojiHost(
      preferences: store,
      siteConfigFor: (_) => const SiteConfig(),
      loadCatalog: (_, {refresh = false}) async => catalog,
      loadSearchAliases: (_, {refresh = false}) async => const {},
      resolveUrl: (_, _) => 'https://emoji.example/tr.png',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: Builder(
            builder: (context) => DButton(
              onPressed: () => openEmojiPickerForComposer(
                context: context,
                emoji: host,
                composer: composer,
                pickerContext: CoreEmojiUsageContexts.topic,
                stillOwns: () => true,
              ),
              label: const Text('Choose emoji'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose emoji'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('emoji-picker-desktop-popover')),
      findsOneWidget,
    );
    composer.text.selection = const TextSelection.collapsed(offset: 0);
    await tester.tap(find.byTooltip(':türkiye:'));
    await tester.pumpAndSettle();
    expect(composer.text.text, '🧵 :türkiye: after');
    expect(composer.text.selection.baseOffset, '🧵 :türkiye:'.length);
    expect(
      await store.favoriteEmojiCodes(
        siteUrl: _site,
        context: CoreEmojiUsageContexts.topic,
        catalog: catalog,
      ),
      ['türkiye'],
    );
  });

  for (final (code, artwork) in [
    ('wave', 'https://cdn.example/wave.png'),
    ('wave:t3', 'https://cdn.example/wave/3.png'),
  ]) {
    testWidgets(
      'a picked :$code: paints the artwork the picker showed on its first frame',
      (tester) async {
        final pipeline = installTestMediaPipeline(
          client: MockClient(
            (request) async => request.url.toString() == artwork
                ? http.Response.bytes(_pngBytes, 200)
                : http.Response('', 404),
          ),
        );
        final shell = await _openComposer();
        addTearDown(shell.dispose);
        await _pumpComposer(tester, shell);
        await tester.runAsync(() => pipeline.emoji.load(artwork));
        final composer = shell.visibleComposer!;

        composer.insertEmoji(code);
        await tester.pump();

        expect(find.byType(EmojiImage), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  testWidgets('topic composer deletes rendered emoji atomically', (
    tester,
  ) async {
    final pipeline = installTestMediaPipeline(
      client: MockClient((_) async => http.Response.bytes(_pngBytes, 200)),
    );
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    await pipeline.emoji.load(shell.emojiUrlFor(_site, 'wave'));
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: ':wave:',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpComposer(tester, shell);
    await tester.pump();

    expect(find.byType(EmojiImage), findsOneWidget);
    composer.focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();

    expect(composer.text.text, isEmpty);

    composer.text.value = const TextEditingValue(
      text: ':wave:',
      selection: TextSelection.collapsed(offset: 0),
    );
    await tester.pump();
    expect(find.byType(EmojiImage), findsOneWidget);
    composer.focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();

    expect(composer.text.text, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('iOS keyboard backspace deletes a rendered emoji whole', (
    tester,
  ) async {
    final pipeline = installTestMediaPipeline(
      client: MockClient((_) async => http.Response.bytes(_pngBytes, 200)),
    );
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    await pipeline.emoji.load(shell.emojiUrlFor(_site, 'wave'));
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: 'Hi :wave:',
      selection: TextSelection.collapsed(offset: 9),
    );
    await _pumpComposer(tester, shell);
    expect(find.byType(EmojiImage), findsOneWidget);
    await tester.showKeyboard(find.byType(EditableText));
    await tester.pump();

    // UIKit's software backspace selects the character before the caret,
    // which the engine reports, and only then deletes that selection.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Hi :wave:',
        selection: TextSelection(baseOffset: 8, extentOffset: 9),
      ),
    );
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Hi :wave',
        selection: TextSelection.collapsed(offset: 8),
      ),
    );
    await tester.pump();

    expect(composer.text.text, 'Hi ');
    expect(composer.text.selection, const TextSelection.collapsed(offset: 3));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('horizontal arrows move across a rendered emoji atomically', (
    tester,
  ) async {
    final pipeline = installTestMediaPipeline(
      client: MockClient((_) async => http.Response.bytes(_pngBytes, 200)),
    );
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    await pipeline.emoji.load(shell.emojiUrlFor(_site, 'wave'));
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: ':wave:',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpComposer(tester, shell);

    expect(find.byType(EmojiImage), findsOneWidget);
    composer.focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();

    expect(composer.text.text, ':wave:');
    expect(composer.text.selection, const TextSelection.collapsed(offset: 0));
    expect(find.byType(EmojiImage), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(composer.text.selection, const TextSelection.collapsed(offset: 6));
    expect(find.byType(EmojiImage), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('typing before a rendered emoji preserves its boundary', (
    tester,
  ) async {
    final pipeline = installTestMediaPipeline(
      client: MockClient((_) async => http.Response.bytes(_pngBytes, 200)),
    );
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    await pipeline.emoji.load(shell.emojiUrlFor(_site, 'wave'));
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: ':wave:',
      selection: TextSelection.collapsed(offset: 0),
    );
    await _pumpComposer(tester, shell);

    expect(find.byType(EmojiImage), findsOneWidget);
    composer.focus.requestFocus();
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'd:wave:',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();

    expect(composer.text.text, 'd :wave:');
    expect(composer.text.selection, const TextSelection.collapsed(offset: 1));
    expect(find.byType(EmojiImage), findsOneWidget);

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'do :wave:',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();

    expect(composer.text.text, 'do :wave:');
    expect(composer.text.selection, const TextSelection.collapsed(offset: 2));
    expect(find.byType(EmojiImage), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('topic composer centers its picker and inserts at the caret', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: 'BeforeAfter',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpComposer(tester, shell);

    await tester.tap(find.byKey(const ValueKey('composer-emoji-picker')));
    await tester.pumpAndSettle();
    final pickerSurface = find.byKey(
      const ValueKey('emoji-picker-desktop-dialog'),
    );
    expect(tester.getCenter(pickerSurface), const Offset(720, 450));
    expect(tester.getSize(pickerSurface), const Size(420, 436));
    final search = find.byKey(const ValueKey('emoji-picker-search'));
    await tester.enterText(search, 'wave');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(composer.text.text, 'Before :wave:After');
    expect(pickerSurface, findsNothing);
    expect(composer.focus.hasFocus, isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('emoji-disabled sites hide the topic action', (tester) async {
    final shell = await _openComposer(emojiEnabled: false);
    addTearDown(shell.dispose);
    await _pumpComposer(tester, shell);

    expect(find.byTooltip('Add emoji'), findsNothing);
    expect(find.byKey(const ValueKey('composer-emoji-picker')), findsNothing);
  });

  testWidgets('a stale picker result is neither inserted nor remembered', (
    tester,
  ) async {
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: 'Before',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpComposer(tester, shell);

    await tester.tap(find.byKey(const ValueKey('composer-emoji-picker')));
    await tester.pumpAndSettle();
    composer.text.value = const TextEditingValue(
      text: 'Changed elsewhere',
      selection: TextSelection.collapsed(offset: 17),
    );
    await tester.tap(find.byTooltip(':wave:'));
    await tester.pumpAndSettle();

    expect(composer.text.text, 'Changed elsewhere');
    expect(
      shell.emojiPickerStore.favoriteEmojiCodesFor(
        siteUrl: _site,
        context: CoreEmojiUsageContexts.topic,
        catalog: _catalog,
      ),
      isEmpty,
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a picker opened before submission cannot edit or record usage', (
    tester,
  ) async {
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    final composer = shell.visibleComposer!;
    composer.text.value = const TextEditingValue(
      text: 'Before',
      selection: TextSelection.collapsed(offset: 6),
    );
    await _pumpComposer(tester, shell);
    await tester.tap(find.byKey(const ValueKey('composer-emoji-picker')));
    await tester.pumpAndSettle();

    composer.beginSubmit();
    final before = composer.value;
    await tester.tap(find.byTooltip(':wave:'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('emoji-picker-desktop-dialog')),
      findsNothing,
    );

    expect(composer.value, before);
    expect(
      shell.emojiPickerStore.favoriteEmojiCodesFor(
        siteUrl: _site,
        context: CoreEmojiUsageContexts.topic,
        catalog: _catalog,
      ),
      isEmpty,
    );
    await composer.flushDraft();
  });

  testWidgets('an edit still loading its body disables emoji insertion', (
    tester,
  ) async {
    final shell = await _openComposer();
    addTearDown(shell.dispose);
    final composer = shell.visibleComposer!..beginLoadingBody();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark.copyWith(platform: TargetPlatform.macOS),
        home: ShellScope(
          controller: shell,
          child: Scaffold(body: ComposerPanel(composer: composer)),
        ),
      ),
    );
    await tester.pump();

    final action = tester.widget<DButton>(
      find.byKey(const ValueKey('composer-emoji-picker')),
    );
    expect(action.onPressed, isNull);

    composer.loadedBody('Existing body');
    await tester.pump();
    expect(
      tester
          .widget<DButton>(find.byKey(const ValueKey('composer-emoji-picker')))
          .onPressed,
      isNotNull,
    );
  });
}

final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

final class _EmojiMemoryPersistence implements EmojiPickerPersistence {
  String? value;
  @override
  Future<String?> readPreferences({required String siteUrl}) async => value;
  @override
  Future<bool> writePreferences({
    required String siteUrl,
    required String encoded,
  }) async {
    value = encoded;
    return true;
  }
}
