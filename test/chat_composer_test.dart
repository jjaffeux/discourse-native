import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:discourse_cooking/discourse_cooking.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/app_settings.dart';
import 'package:discourse_native/src/models/composer_upload.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/forum_theme_presets.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/site_emoji.dart';
import 'package:discourse_native/src/plugin_api/plugin_ui_scope.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel.dart';
import 'package:discourse_native/src/plugins/chat/chat_channel_view.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer.dart';
import 'package:discourse_native/src/plugins/chat/chat_composer_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_message.dart';
import 'package:discourse_native/src/plugins/chat/chat_message_tile.dart';
import 'package:discourse_native/src/plugins/chat/chat_plugin_data.dart';
import 'package:discourse_native/src/plugins/chat/chat_preview_body.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_stream_target.dart';
import 'package:discourse_native/src/plugins/chat/chat_thread.dart';
import 'package:discourse_native/src/plugins/gifs/gifs_contract.dart';
import 'package:discourse_native/src/plugins/gifs/gifs_settings.dart';
import 'package:discourse_native/src/plugins/local_dates/local_dates_settings.dart';
import 'package:discourse_native/src/shell/app_text_scale.dart';
import 'package:discourse_native/src/shell/composer/block_surface.dart';
import 'package:discourse_native/src/shell/composer/components/blockquote.dart';
import 'package:discourse_native/src/shell/composer/components/link_pill.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/upload_picker.dart';
import 'package:discourse_native/src/shell/cooked_html.dart';
import 'package:discourse_native/src/shell/emoji.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/site_image.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:discourse_native/src/theme/d_icon_glyph.dart';
import 'package:discourse_native/src/ui/foundation/control_artwork.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    as images;

import 'support/bundled_plugins.dart';
import 'support/chat_shell.dart';
import 'support/fakes.dart';
import 'support/finders.dart';
import 'support/media_pipeline.dart';
import 'support/native_drop.dart';
import 'support/native_ui_evidence.dart';
import 'support/phone_sheet.dart';

const _site = 'https://chat.example';
final _gifsConfig = SiteConfig(
  plugins: PluginData.none
      .withValue(gifsSettingsDataKey, const GifsSettings(enabled: true))
      .withValue(
        localDatesSettingsDataKey,
        const LocalDatesSettings(enabled: true),
      ),
);
const _gif = GifResult(
  title: 'Party parrot',
  url: 'https://cdn.example/party.webp',
  width: 320,
  height: 180,
);

void main() {
  for (final (platform, editing) in [
    (TargetPlatform.macOS, false),
    (TargetPlatform.windows, true),
  ]) {
    testWidgets(
      'IME Escape preserves chat ${editing ? 'edit' : 'reply'} on $platform',
      (tester) async {
        final fixture = await _fixture(
          pages: {
            FakeDiscourseApi.chatMessagesKey(9): (
              messages: [
                ChatMessage(
                  id: 7,
                  channelId: 9,
                  raw: 'Original message',
                  cooked: '<p>Original message</p>',
                  author: const ChatMessageAuthor(id: 2, username: 'sam'),
                  createdAt: DateTime.utc(2026, 8, 11),
                ),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          },
          sessionUser: const DiscourseUser(id: 2, username: 'sam'),
          threadingEnabled: false,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _TestView(shell: fixture.shell, platform: platform),
        );
        await tester.pumpAndSettle();
        if (editing) {
          _field(tester).focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
        } else {
          await _hoverReply(tester, 7);
        }
        final mode = find.byKey(
          ValueKey(
            editing ? 'chat-composer-edit-cancel' : 'chat-composer-reply',
          ),
        );
        expect(mode, findsOneWidget);
        await tester.showKeyboard(_composerField());
        const composing = TextEditingValue(
          text: '変更',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        );
        tester.testTextInput.updateEditingValue(composing);
        await tester.pump();
        expect(_field(tester).focusNode!.hasPrimaryFocus, isTrue);
        final handled = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(mode, findsOneWidget);
        expect(_field(tester).controller!.value, composing);
        expect(handled, isFalse);
        expect(fixture.api.chatMessagesEdited, isEmpty);
        expect(fixture.api.chatMessagesSent, isEmpty);

        tester.testTextInput.updateEditingValue(
          composing.copyWith(composing: const TextRange.collapsed(2)),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(mode, findsNothing);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
  testWidgets('chat composer visual reference states', (tester) async {
    await prepareNativeUiEvidence(tester);
    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = await _fixture(
      pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
    );
    addTearDown(fixture.shell.dispose);
    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      for (final dark in [false, true]) {
        await tester.pumpWidget(
          _TestView(shell: fixture.shell, platform: platform, dark: dark),
        );
        await tester.pumpAndSettle();
        await captureNativeUi(
          tester,
          '${platform.name}-${dark ? 'dark' : 'light'}-empty',
        );
        await tester.enterText(_composerField(), 'Hello everyone');
        await tester.pumpAndSettle();
        await captureNativeUi(
          tester,
          '${platform.name}-${dark ? 'dark' : 'light'}-filled',
        );
        await tester.enterText(_composerField(), '');
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets(
    'chat composer matches the Dracula reference colors and geometry',
    (tester) async {
      await prepareNativeUiEvidence(tester);
      final dracula = forumThemePresets.firstWhere(
        (theme) => theme.id == 'dracula',
      );
      final theme = AppTheme.fromPalette(
        dracula.resolve(Brightness.dark),
        fontFamily: 'SF Pro Text',
        readingFontFamily: 'SF Pro Text',
      );
      final fixture = await _fixture(
        pages: {
          FakeDiscourseApi.chatMessagesKey(9): (
            messages: [
              _message(17),
              _message(18),
              ChatMessage(
                id: 19,
                channelId: 9,
                cooked: '<p>I’ll take a look.</p>',
                author: const ChatMessageAuthor(id: 7, username: 'joffreyj'),
                createdAt: DateTime.utc(2026, 8, 11, 0, 0, 19),
              ),
            ],
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
        },
      );
      addTearDown(fixture.shell.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final platform = defaultTargetPlatform;
      {
        await tester.binding.setSurfaceSize(const Size(393, 852));
        await tester.pumpWidget(
          _TestView(shell: fixture.shell, theme: theme, platform: platform),
        );
        await tester.pumpAndSettle();
        final group = find.byKey(const ValueKey('chat-composer'));
        final mobile = platform != TargetPlatform.macOS;
        if (!mobile) {
          final card = tester.widget<DCard>(
            find.ancestor(of: group, matching: find.byType(DCard)).first,
          );
          expect(card.backgroundColor!.toARGB32(), 0xff414350);
          expect(card.borderColor!.toARGB32(), 0xff454754);
          expect(tester.getSize(group).height, 79);
        }
        final editor = tester.widget<ComposerEditor>(
          find.byType(ComposerEditor),
        );
        final fontSize = mobile ? 15.0 : 14.0;
        expect(editor.textStyle!.fontSize, fontSize);
        expect(editor.textStyle!.height, 20 / fontSize);
        expect(editor.hintStyle!.fontSize, fontSize);
        final tokens = theme.extension<DTokens>()!;
        final editorColor = mobile
            ? tokens.foreground
            : const Color(0xfff2f2f2);
        expect(editor.textStyle!.color, editorColor);
        expect(editor.hintStyle!.color, editorColor.withValues(alpha: .5));
        for (final key in ['chat-composer-add', 'chat-composer-emoji']) {
          final button = _button(tester, key);
          expect(
            button.foregroundColor!.toARGB32(),
            mobile ? tokens.mutedControlForeground.toARGB32() : 0xffc4c5c8,
          );
          expect(
            tester.getSize(find.byKey(ValueKey(key))),
            Size.square(mobile ? 48 : 34),
          );
        }
        final emoji = _button(tester, 'chat-composer-emoji').icon! as DIcon;
        expect(emoji.icon, DIcons.faceSmile);
        final send = find.byKey(const ValueKey('chat-composer-send'));
        void expectSendTint({required bool enabled}) {
          final button = _button(tester, 'chat-composer-send');
          final expected = theme.extension<DTokens>()!.buttonTheme.primary;
          expect(button.backgroundColor, expected.background);
          expect(button.foregroundColor, expected.foreground);
        }

        expectSendTint(enabled: false);
        final groupBounds = tester.getRect(group);
        final add = tester.getRect(
          find.byKey(const ValueKey('chat-composer-add')),
        );
        final sendBounds = tester.getRect(send);
        if (mobile) {
          final field = tester.getRect(_composerField());
          expect(sendBounds.height, 48);
          expect(sendBounds.width, greaterThan(48));
          expect(
            find.descendant(of: send, matching: find.text('Send')),
            findsOneWidget,
          );
          final surface = tester.widget<DecoratedBox>(
            find.descendant(
              of: send,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DecoratedBox &&
                    widget.decoration is DButtonDecoration,
              ),
            ),
          );
          final decoration = surface.decoration as DButtonDecoration;
          final pill = decoration.borderRadius.toRRect(sendBounds).scaleRadii();
          expect(pill.tlRadiusX, closeTo(24, precisionErrorTolerance));
          expect(field.height, 20);
          expect(field.left, 12);
          expect(add.left, field.left);
          expect(add.top - field.bottom, 18);
          expect(sendBounds.top, add.top);
          expect(393 - sendBounds.right, 12);
          expect(852 - sendBounds.bottom, 12);
        } else {
          expect(sendBounds.size, const Size(34, 34));
          expect(_button(tester, 'chat-composer-send').label, isA<SizedBox>());
          expect(add.left - groupBounds.left, 7);
          expect(groupBounds.right - sendBounds.right, 7);
          expect(groupBounds.bottom - sendBounds.bottom, 7);
        }
        await captureNativeUi(tester, '${platform.name}-flat-dracula-empty');
        await tester.enterText(_composerField(), 'Hello everyone');
        await tester.pumpAndSettle();
        expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);
        expectSendTint(enabled: true);
        await captureNativeUi(tester, '${platform.name}-flat-dracula-filled');
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(fixture.api.chatMessagesSent.last.message, 'Hello everyone');
        await tester.binding.setSurfaceSize(const Size(1024, 852));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: send, matching: find.text('Send')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('raw Markdown setting updates chat and preserves sending', (
    tester,
  ) async {
    final fixture = await _fixture(
      pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
    );
    addTearDown(fixture.shell.dispose);
    await tester.pumpWidget(_TestView(shell: fixture.shell));
    await tester.pumpAndSettle();
    const source = '**hello** :smile: > Markdown';
    await tester.enterText(_composerField(), source);
    await tester.pump();
    await fixture.shell.appSettings.setRawMarkdownComposers(true);
    await tester.pumpAndSettle();
    final editor = tester.widget<ComposerEditor>(find.byType(ComposerEditor));
    expect(editor.composer.text.rawMarkdown, isTrue);
    expect(editor.composer.raw, source);
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: _composerField(),
        matching: find.byType(EditableText),
      ),
    );
    expect((editable.renderEditable.text! as TextSpan).text, source);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(fixture.api.chatMessagesSent.single.message, source);
    expect(tester.takeException(), isNull);
  });

  group('send shortcut preference', () {
    for (final shortcut in ChatSendShortcut.values) {
      testWidgets('${shortcut.name} handles Enter and its modifiers', (
        tester,
      ) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          sessionUser: DiscourseUser(
            id: 2,
            username: 'sam',
            plugins: PluginData.none.withValue(
              chatCurrentUserDataKey,
              ChatCurrentUser(canChat: true, sendShortcut: shortcut),
            ),
          ),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
        ]) {
          for (final modifier in <LogicalKeyboardKey?>[
            null,
            if (key == LogicalKeyboardKey.enter) ...[
              LogicalKeyboardKey.shiftLeft,
              LogicalKeyboardKey.controlLeft,
              LogicalKeyboardKey.metaLeft,
            ],
          ]) {
            final sentBefore = fixture.api.chatMessagesSent.length;
            await tester.enterText(_composerField(), 'hello');
            await tester.pump();
            if (modifier != null) await tester.sendKeyDownEvent(modifier);
            await tester.sendKeyEvent(key);
            if (modifier != null) await tester.sendKeyUpEvent(modifier);
            await tester.pumpAndSettle();
            final sends =
                modifier == LogicalKeyboardKey.controlLeft ||
                modifier == LogicalKeyboardKey.metaLeft ||
                (shortcut == ChatSendShortcut.enter && modifier == null);
            final reason = '${modifier?.keyLabel} + ${key.keyLabel}';
            expect(
              fixture.api.chatMessagesSent,
              hasLength(sentBefore + (sends ? 1 : 0)),
              reason: reason,
            );
            final text = tester
                .widget<TextField>(_composerField())
                .controller!
                .text;
            expect(
              text,
              sends
                  ? isEmpty
                  : modifier == null
                  ? 'hello\n\n'
                  : 'hello\n',
              reason: reason,
            );
          }
        }
      });
    }
  });

  testWidgets(
    'IME confirmation does not send and the send button still works',
    (tester) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), 'composing');
      final field = tester.widget<TextField>(_composerField());
      field.controller!.value = const TextEditingValue(
        text: 'composing',
        selection: TextSelection.collapsed(offset: 9),
        composing: TextRange(start: 0, end: 9),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(fixture.api.chatMessagesSent, isEmpty);
      field.controller!.clearComposing();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();
      expect(fixture.api.chatMessagesSent.single.message, 'composing');
    },
  );

  group('local cooking preparation', () {
    testWidgets('edit text carries composer locale and host reader timezone', (
      tester,
    ) async {
      final cooking = _RecordingCookingService();
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sessionUser: const DiscourseUser(
          id: 2,
          username: 'sam',
          timezone: 'JST',
        ),
        cookingService: cooking,
      );
      addTearDown(fixture.shell.dispose);
      final message = _message(1);
      fixture.shell.chatRecords.put(_site, message);
      await tester.pumpWidget(
        _ComposerVisibilityView(
          shell: fixture.shell,
          visible: true,
          editingMessage: message,
          locale: const Locale('fr'),
        ),
      );
      await tester.enterText(_composerField(), '**Bonjour**');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(cooking.requests.last.raw, '**Bonjour**');
      expect(cooking.requests.last.snapshot.context.locale, 'fr');
      expect(cooking.requests.last.snapshot.context.timezone, 'Asia/Tokyo');
      expect(cooking.requests.last.snapshot.context.authorId, 2);
      expect(cooking.requests.last.snapshot.context.editorId, 2);
      expect(fixture.api.chatMessagesEdited, isEmpty);

      await tester.pumpWidget(
        _ComposerVisibilityView(
          shell: fixture.shell,
          visible: true,
          editingMessage: message,
          locale: const Locale('en'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(cooking.requests.last.raw, '**Bonjour**');
      expect(cooking.requests.last.snapshot.context.locale, 'en');
      expect(
        fixture.shell.chatRecords.read<ChatMessage>(_site, 1)!.cooked,
        message.cooked,
      );
    });

    testWidgets(
      'switching or closing edit cancels only its unsent preparation',
      (tester) async {
        final cooking = _RecordingCookingService();
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          cookingService: cooking,
        );
        addTearDown(fixture.shell.dispose);
        final first = _message(1);
        final second = _message(2);
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            editingMessage: first,
          ),
        );
        await tester.enterText(_composerField(), 'abandoned first edit');
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            editingMessage: second,
          ),
        );
        await tester.enterText(_composerField(), 'second edit');
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(cooking.requests.map((request) => request.raw), ['second edit']);

        cooking.requests.clear();
        await tester.enterText(_composerField(), 'old source edit');
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            threadId: 44,
            editingMessage: second,
          ),
        );
        await tester.enterText(_composerField(), 'new source edit');
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(cooking.requests.map((request) => request.raw), [
          'new source edit',
        ]);

        cooking.requests.clear();
        await tester.enterText(_composerField(), 'cancel this edit');
        await tester.tap(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(cooking.requests, isEmpty);

        await tester.enterText(_composerField(), 'unmounted edit');
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(cooking.requests, isEmpty);
        expect(fixture.api.chatMessagesEdited, isEmpty);
      },
    );

    testWidgets(
      'unmounting a normal composer pauses preparation and retains its draft',
      (tester) async {
        final cooking = _RecordingCookingService();
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          cookingService: cooking,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: true),
        );
        await tester.enterText(_composerField(), 'retained normal draft');
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(cooking.requests, isEmpty);
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: true),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(cooking.requests.last.raw, 'retained normal draft');
        expect(
          fixture.shell.chat
              .composerDraftFor(_site, const ChatChannelTarget(9))
              ?.raw,
          'retained normal draft',
        );
        expect(fixture.api.chatMessagesSent, isEmpty);
      },
    );
  });

  testWidgets(
    'slash dismissal removes unused chat triggers and space keeps literal text',
    (tester) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      for (final closeButton in [false, true]) {
        for (final query in ['', 'bold']) {
          await tester.enterText(_composerField(), '/$query');
          await tester.pumpAndSettle();
          expect(find.text('Close menu'), findsOneWidget);
          if (closeButton) {
            await tester.tap(find.text('Close menu'));
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await tester.pumpAndSettle();
          expect(_text(tester), query.isEmpty ? '' : '/$query');
          expect(find.text('Close menu'), findsNothing);
          expect(_field(tester).focusNode!.hasFocus, isTrue);
          await tester.enterText(_composerField(), '');
          await tester.pumpAndSettle();
        }
      }
      for (final query in ['', 'sometext']) {
        await tester.enterText(_composerField(), '/$query');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.text('Close menu'), findsNothing);
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: '/$query ',
            selection: TextSelection.collapsed(offset: query.length + 2),
          ),
        );
        await tester.pumpAndSettle();
        expect(_text(tester), '/$query ');
        expect(find.text('Close menu'), findsNothing);
      }
      expect(fixture.api.chatMessagesSent, isEmpty);
    },
  );

  testWidgets(
    'slash commands filter chat actions and never send on selection',
    (tester) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), '/');
      await tester.pumpAndSettle();
      expect(find.text('Type to search'), findsOneWidget);
      expect(find.text('Bold'), findsOneWidget);
      expect(find.text('Insert GIF'), findsOneWidget);
      expect(find.text('Emoji'), findsOneWidget);
      expect(find.text('Insert date/time'), findsOneWidget);
      expect(find.text('Table'), findsNothing);
      await tester.enterText(_composerField(), '/bold');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_text(tester), '****');
      expect(fixture.api.chatMessagesSent, isEmpty);
      await tester.enterText(_composerField(), '/zzzzzz');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_text(tester), '/zzzzzz');
      expect(fixture.api.chatMessagesSent, isEmpty);
    },
  );

  testWidgets('slash actions respect disabled chat emoji and GIF settings', (
    tester,
  ) async {
    final fixture = await _fixture(
      pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      config: const SiteConfig(emojiEnabled: false),
    );
    addTearDown(fixture.shell.dispose);
    await tester.pumpWidget(_TestView(shell: fixture.shell));
    await tester.pumpAndSettle();
    await tester.enterText(_composerField(), '/');
    await tester.pumpAndSettle();
    expect(find.text('Bold'), findsOneWidget);
    expect(find.text('Emoji'), findsNothing);
    expect(find.text('Insert GIF'), findsNothing);
  });

  testWidgets(
    'insertion actions match reference artwork and spacing',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);

      for (final dark in [false, true]) {
        for (final direction in TextDirection.values) {
          await tester.pumpWidget(
            _TestView(shell: fixture.shell, dark: dark, direction: direction),
          );
          for (final scale in [
            AppTextScale.percent100,
            AppTextScale.percent200,
          ]) {
            await fixture.shell.appSettings.setTextScale(scale);
            await tester.pumpAndSettle();

            final mobile = defaultTargetPlatform != TargetPlatform.macOS;
            final add = find.byKey(const ValueKey('chat-composer-add'));
            final emoji = find.byKey(const ValueKey('chat-composer-emoji'));
            final addBounds = tester.getRect(add);
            final emojiBounds = tester.getRect(emoji);
            for (final action in [add, emoji]) {
              final bounds = tester.getRect(action);
              final width = mobile ? 48 : 34;
              expect(
                bounds.width,
                mobile || scale == AppTextScale.percent100
                    ? width
                    : greaterThan(width),
              );
              expect(bounds.height, bounds.width);
              expect(
                tester.getRect(
                  find.descendant(
                    of: action,
                    matching: find.byType(DControlArtwork),
                  ),
                ),
                bounds,
              );
              final icon = find.descendant(
                of: action,
                matching: find.byType(DIcon),
              );
              final iconSize = tester.getSize(icon);
              expect(iconSize.height, mobile ? 16 : 14);
              expect(iconSize.width, lessThanOrEqualTo(iconSize.height));
              expect(
                tester
                    .widget<TintedIconGlyph>(
                      find.descendant(
                        of: icon,
                        matching: find.byType(TintedIconGlyph),
                      ),
                    )
                    .height,
                14,
              );
            }
            expect(addBounds.center.dy, emojiBounds.center.dy);
            final gap = direction == TextDirection.ltr
                ? emojiBounds.left - addBounds.right
                : addBounds.left - emojiBounds.right;
            expect(gap, mobile ? 8 : 4);
            final bar = tester.getRect(
              find.byKey(const ValueKey('chat-composer')),
            );
            expect(bar.intersect(addBounds), addBounds);
            expect(bar.intersect(emojiBounds), emojiBounds);

            // The space between actions belongs to the editor, not a button.
            await tester.tapAt(
              Offset(
                (addBounds.center.dx + emojiBounds.center.dx) / 2,
                addBounds.center.dy,
              ),
            );
            await tester.pump();
            expect(find.byType(DDropdownMenuContent), findsNothing);
            expect(_field(tester).focusNode!.hasFocus, isTrue);
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final (width, dark) in [(360.0, true), (1024.0, false)]) {
    testWidgets(
      'composer footer fits at $width in ${dark ? 'dark' : 'light'}',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell, dark: dark));
        await tester.pumpAndSettle();
        final add = find.byKey(const ValueKey('chat-composer-add'));
        final emoji = find.byKey(const ValueKey('chat-composer-emoji'));
        final send = find.byKey(const ValueKey('chat-composer-send'));
        expect(
          tester.getRect(_composerField()).bottom,
          lessThan(tester.getRect(send).top),
        );
        expect(tester.getCenter(add).dy, tester.getCenter(send).dy);
        expect(
          tester.getRect(emoji).right,
          lessThan(tester.getRect(send).left),
        );
        expect(_button(tester, 'chat-composer-send').onPressed, isNull);
        await tester.enterText(
          _composerField(),
          'A first pass, with a little more room to compose.',
        );
        await tester.pumpAndSettle();
        expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);
        expect(tester.getRect(send).right, lessThanOrEqualTo(width));
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }

  testWidgets(
    'mobile channel composer uses a separator and sends from the flat toolbar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final group = find.byKey(const ValueKey('chat-composer'));
      expect(
        find.ancestor(of: group, matching: find.byType(DCard)),
        findsNothing,
      );
      expect(tester.widget<DInputGroup>(group).borderless, isTrue);
      final separator = find.byType(DSeparator);
      final bounds = tester.getRect(group);
      expect(tester.getRect(separator).width, bounds.width);
      expect(tester.getRect(separator).bottom, lessThan(bounds.top));
      final send = find.byKey(const ValueKey('chat-composer-send'));
      expect(bounds.contains(tester.getCenter(send)), isTrue);
      await tester.enterText(_composerField(), 'A mobile message');
      await tester.pumpAndSettle();
      expect(tester.widget<DButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(fixture.api.chatMessagesSent.single.message, 'A mobile message');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  group('inline replies', () {
    for (final kind in [
      ChatChannelKind.category,
      ChatChannelKind.directMessage,
    ]) {
      testWidgets(
        '${kind.name} hover Reply preserves the draft and sends its target',
        (tester) async {
          final sendGate = Completer<void>();
          final fixture = await _fixture(
            pages: {
              FakeDiscourseApi.chatMessagesKey(9): (
                messages: [_message(7)],
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            },
            threadingEnabled: false,
            channelKind: kind,
            sendGate: sendGate,
            sentMessageId: 42,
          );
          addTearDown(fixture.shell.dispose);
          await tester.pumpWidget(_TestView(shell: fixture.shell));
          await tester.pumpAndSettle();
          await tester.enterText(_composerField(), 'Already writing');
          await _hoverReply(tester, 7);

          expect(find.text('Replying to @sam'), findsOneWidget);
          expect(_text(tester), 'Already writing');
          expect(_field(tester).focusNode!.hasFocus, isTrue);
          expect(fixture.api.chatThreadsCreated, isEmpty);
          expect(fixture.api.chatThreadsRequested, isEmpty);

          await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
          await tester.pump();

          expect(_button(tester, 'chat-composer-send').loading, isTrue);
          expect(find.text('Sending'), findsNothing);

          final sent = fixture.api.chatMessagesSent.single;
          expect(sent.message, 'Already writing');
          expect(sent.inReplyToId, 7);
          expect(sent.threadId, isNull);
          final local = fixture.shell.chat.messages(_site, 9).last;
          expect(local.replyTo?.id, 7);
          expect(local.replyTo?.excerpt, 'Message 7');
          expect(
            find.byKey(ChatMessageTile.replyIndicatorKey(7)),
            findsNothing,
            reason: 'An adjacent inline reply does not repeat its quoted row.',
          );
          expect(find.text('Replying to @sam'), findsNothing);
          expect(_text(tester), isEmpty);

          await tester.enterText(_composerField(), 'Next message');
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
          expect(fixture.api.chatMessagesSent, hasLength(1));
          expect(_text(tester), 'Next message');
          sendGate.complete();
          await tester.pumpAndSettle();
          expect(_button(tester, 'chat-composer-send').loading, isFalse);
          await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
          await tester.pumpAndSettle();
          expect(fixture.api.chatMessagesSent, hasLength(2));
          expect(fixture.api.chatMessagesSent.last.inReplyToId, isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );
    }

    testWidgets(
      'the touch Reply action returns to the composer and keeps the draft',
      (tester) async {
        final fixture = await _fixture(
          pages: {
            FakeDiscourseApi.chatMessagesKey(9): (
              messages: [_message(7)],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          },
          threadingEnabled: false,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();
        await tester.enterText(_composerField(), 'Already writing');
        await tester.pump();
        expect(find.byTooltip('Reply'), findsNothing);
        await tester.longPress(
          find.byKey(const ValueKey('chat-message-bubble-7')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Reply'));
        await tester.pumpAndSettle();

        expect(find.text('Replying to @sam'), findsOneWidget);
        expect(_field(tester).focusNode!.hasFocus, isTrue);
        expect(_text(tester), 'Already writing');
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets('changing and cancelling Reply keeps the written draft', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {
          FakeDiscourseApi.chatMessagesKey(9): (
            messages: [_message(7), _message(8)],
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
        },
        threadingEnabled: false,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), 'Keep this draft');
      await _hoverReply(tester, 7);
      await _hoverReply(tester, 8);
      final preview = find.byKey(const ValueKey('chat-composer-reply'));
      expect(
        find.descendant(of: preview, matching: find.text('Message 8')),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Cancel reply'));
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(_text(tester), 'Keep this draft');
      expect(_field(tester).focusNode!.hasFocus, isTrue);

      await _hoverReply(tester, 7);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(_text(tester), 'Keep this draft');
      expect(fixture.api.chatMessagesSent, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'an empty reply draft survives closing and shares cancellation',
      (tester) async {
        final fixture = await _fixture(
          pages: const {},
          threadingEnabled: false,
        );
        addTearDown(fixture.shell.dispose);
        fixture.shell.chat.retainComposerDraft(
          _site,
          const ChatChannelTarget(9),
          raw: '',
          uploads: const [],
          replyTo: ChatReplyTo.fromMessage(_message(7)),
        );
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Replying to @sam'), findsOneWidget);
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(_TwoComposerView(shell: fixture.shell));
        await tester.pumpAndSettle();
        expect(find.text('Replying to @sam'), findsNWidgets(2));

        await tester.tap(find.byTooltip('Cancel reply').first);
        await tester.pumpAndSettle();
        expect(find.text('Replying to @sam'), findsNothing);
        expect(
          fixture.shell.chat.composerDraftFor(
            _site,
            const ChatChannelTarget(9),
          ),
          isNull,
        );
      },
    );

    testWidgets('the reply preview is announced as its own region', (
      tester,
    ) async {
      final fixture = await _fixture(pages: const {}, threadingEnabled: false);
      addTearDown(fixture.shell.dispose);
      fixture.shell.chat.retainComposerDraft(
        _site,
        const ChatChannelTarget(9),
        raw: 'Already writing',
        uploads: const [],
        replyTo: ChatReplyTo.fromMessage(_message(7)),
      );
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.byKey(const ValueKey('chat-composer-reply'))),
        isSemantics(label: 'Replying to @sam\nMessage 7', isLiveRegion: true),
      );
      // Without a node of its own the flag merges onto the composer card, and
      // the card rather than the preview becomes the announced region.
      final card = tester.getSemantics(
        find.byKey(const ValueKey('chat-composer')),
      );
      expect(card, isSemantics(isLiveRegion: false));
    });

    testWidgets('a GIF replies to the selected message and preserves text', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: const {},
        config: _gifsConfig,
        threadingEnabled: false,
      );
      addTearDown(fixture.shell.dispose);
      fixture.shell.chat.retainComposerDraft(
        _site,
        const ChatChannelTarget(9),
        raw: 'Keep this draft',
        uploads: const [],
        replyTo: ChatReplyTo.fromMessage(_message(7)),
      );
      await tester.pumpWidget(
        _ComposerView(shell: fixture.shell, channelId: 9),
      );
      await tester.pumpAndSettle();
      await _openGifPicker(tester);
      await _closeGifPicker(tester, _gif);
      expect(fixture.api.chatMessagesSent.single.inReplyToId, 7);
      expect(_text(tester), 'Keep this draft');
      expect(find.text('Replying to @sam'), findsNothing);
    });
  });

  group('draft editing, layout, and uploads', () {
    testWidgets('compact quotes continue and exit without sending', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: const {},
        sessionUser: DiscourseUser(
          id: 2,
          username: 'sam',
          plugins: PluginData.none.withValue(
            chatCurrentUserDataKey,
            const ChatCurrentUser(
              canChat: true,
              sendShortcut: ChatSendShortcut.metaEnter,
            ),
          ),
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), '>test');
      await tester.pump();
      expect(_text(tester), '>test');
      expect(find.byType(ComposerBlockquoteMarker), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '>test\n> ');
      expect(find.byType(ComposerBlockquoteMarker), findsNWidgets(2));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '>test\n');
      expect(find.byType(ComposerBlockquoteMarker), findsOneWidget);
      expect(fixture.api.chatMessagesSent, isEmpty);
    });

    testWidgets('line-start commands skip the hidden quote prefix', (
      tester,
    ) async {
      final fixture = await _fixture(pages: const {});
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: _composerField(),
          matching: find.byType(EditableText),
        ),
      );
      for (final source in ['> words\n> next', '> words\n> ']) {
        await tester.enterText(_composerField(), source);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(editable.widget.controller.selection.extentOffset, 10);
        expect(_text(tester), source);
      }
      expect(fixture.api.chatMessagesSent, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('horizontal arrows skip the hidden quote line prefix', (
      tester,
    ) async {
      final fixture = await _fixture(pages: const {});
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), '> words\n> ');
      await tester.pump();
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: _composerField(),
          matching: find.byType(EditableText),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(editable.widget.controller.selection.extentOffset, 7);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(editable.widget.controller.selection.extentOffset, 10);
      expect(_text(tester), '> words\n> ');
      expect(fixture.api.chatMessagesSent, isEmpty);
    });

    testWidgets('Backspace removes the empty quoted line and keeps editing', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: const {},
        sessionUser: DiscourseUser(
          id: 2,
          username: 'sam',
          plugins: PluginData.none.withValue(
            chatCurrentUserDataKey,
            const ChatCurrentUser(
              canChat: true,
              sendShortcut: ChatSendShortcut.metaEnter,
            ),
          ),
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), '> words');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '> words\n> ');

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(_text(tester), '> words');
      expect(find.byType(ComposerBlockquoteMarker), findsOneWidget);
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: _composerField(),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.widget.controller.selection.extentOffset, 7);
      await tester.enterText(_composerField(), '> words!');
      await tester.pump();
      expect(_text(tester), '> words!');
      expect(fixture.api.chatMessagesSent, isEmpty);
    });

    testWidgets('Enter edits a quote while Shift+Enter never exits or sends', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: const {},
        sessionUser: DiscourseUser(
          id: 2,
          username: 'sam',
          plugins: PluginData.none.withValue(
            chatCurrentUserDataKey,
            const ChatCurrentUser(
              canChat: true,
              sendShortcut: ChatSendShortcut.metaEnter,
            ),
          ),
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), '> words');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '> words\n> ');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(_text(tester), '> words\n> \n> \n> ');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '> words\n> \n> \n> \n> ');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_text(tester), '> words\n> \n> \n> \n');
      expect(fixture.api.chatMessagesSent, isEmpty);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(_text(tester), isEmpty);
      expect(fixture.api.chatMessagesSent, hasLength(1));
    });

    testWidgets('starts an editable quote after the greater-than space', (
      tester,
    ) async {
      final fixture = await _fixture(pages: const {});
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), '>');
      await tester.pump();
      expect(find.byType(ComposerBlockquoteMarker), findsNothing);
      await tester.enterText(_composerField(), '> ');
      await tester.pump();
      expect(find.byType(ComposerBlockquoteMarker), findsOneWidget);
      await tester.enterText(_composerField(), '> xxxx');
      await tester.pump();
      expect(_text(tester), '> xxxx');

      await tester.enterText(_composerField(), '> xxxx\n');
      await tester.pump();
      expect(_text(tester), '> xxxx\n> ');
      expect(find.byType(ComposerBlockquoteMarker), findsNWidgets(2));

      await tester.enterText(_composerField(), '> xxxx\n> \n');
      await tester.pump();
      expect(_text(tester), '> xxxx\n');
      final render = tester
          .state<EditableTextState>(
            find.descendant(
              of: _composerField(),
              matching: find.byType(EditableText),
            ),
          )
          .renderEditable;
      final caret = render.getLocalRectForCaret(
        TextPosition(offset: _text(tester).length),
      );
      expect(
        render.localToGlobal(caret.topLeft).dx,
        closeTo(tester.getTopLeft(find.byType(ComposerEditor)).dx, 1),
      );
      final quoteStart = render.getLocalRectForCaret(
        const TextPosition(offset: 2),
      );
      expect(
        quoteStart.left - caret.left,
        closeTo(ComposerBlockquoteDecoration.gutter, 0.01),
      );
    });

    testWidgets('a draft survives hiding and showing its composer', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'keep across collapse');
      await tester.pump();

      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: false),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-composer')), findsNothing);

      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      expect(_text(tester), 'keep across collapse');
    });

    testWidgets(
      'an edit resolving after the list moved on leaves the next alone',
      (tester) async {
        const author = DiscourseUser(id: 2, username: 'sam');
        final editGate = Completer<void>();
        final fixture = await _fixture(
          pages: const {},
          sessionUser: author,
          editGate: editGate,
        );
        addTearDown(fixture.shell.dispose);
        ChatMessage message(int id, String raw) => ChatMessage(
          id: id,
          channelId: 9,
          cooked: '<p>$raw</p>',
          raw: raw,
          author: const ChatMessageAuthor(id: 2, username: 'sam'),
          createdAt: DateTime.utc(2026, 8, 11, 0, 0, id),
        );
        final first = message(1, 'first');
        final second = message(2, 'second');
        fixture.shell.chatRecords
          ..put(_site, first)
          ..put(_site, second);
        var finished = 0;

        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            editingMessage: first,
            onEditFinished: () => finished++,
          ),
        );
        await tester.pumpAndSettle();
        expect(_text(tester), 'first');

        await tester.enterText(_composerField(), 'first, edited');
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pump();
        expect(fixture.api.chatMessagesEdited.single.messageId, 1);

        // The list moves on to another message's edit while the first is out.
        // The send control animates while the edit is out, so settle by hand.
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            editingMessage: second,
            onEditFinished: () => finished++,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(_text(tester), 'second');

        editGate.complete();
        await tester.pump();
        await tester.pump();

        expect(finished, 0);
        expect(_text(tester), 'second');
      },
    );

    testWidgets('a refused edit is announced beside the kept text', (
      tester,
    ) async {
      const author = DiscourseUser(id: 2, username: 'sam');
      const refusal = WriteException(
        WriteFailure.validation,
        errors: ['Edits are closed for this message.'],
      );
      final fixture = await _fixture(
        pages: const {},
        sessionUser: author,
        editFailure: refusal,
      );
      addTearDown(fixture.shell.dispose);
      final message = ChatMessage(
        id: 1,
        channelId: 9,
        cooked: '<p>first</p>',
        raw: 'first',
        author: const ChatMessageAuthor(id: 2, username: 'sam'),
        createdAt: DateTime.utc(2026, 8, 11),
      );
      fixture.shell.chatRecords.put(_site, message);
      await tester.pumpWidget(
        _ComposerVisibilityView(
          shell: fixture.shell,
          visible: true,
          editingMessage: message,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'first, edited');
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();

      expect(fixture.api.chatMessagesEdited.single.messageId, 1);
      expect(_text(tester), 'first, edited');
      // Nothing moves focus to the refusal, so drawing it alone is silent.
      final notice = find.text(refusal.message);
      expect(notice, findsOneWidget);
      expect(
        tester.getSemantics(notice),
        isSemantics(label: refusal.message, isLiveRegion: true),
      );
    });

    testWidgets(
      'unmounted composers retain separate channel and thread drafts',
      (tester) async {
        final fixture = await _fixture(pages: const {});
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: true),
        );
        await tester.pumpAndSettle();
        await tester.enterText(_composerField(), 'channel nine draft');
        await tester.pump();

        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pump();
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            threadId: 44,
          ),
        );
        await tester.pumpAndSettle();
        expect(_text(tester), isEmpty);
        await tester.enterText(_composerField(), 'thread draft');
        await tester.pump();

        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pump();
        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: true),
        );
        await tester.pumpAndSettle();

        expect(_text(tester), 'channel nine draft');

        await tester.pumpWidget(
          _ComposerVisibilityView(shell: fixture.shell, visible: false),
        );
        await tester.pump();
        await tester.pumpWidget(
          _ComposerVisibilityView(
            shell: fixture.shell,
            visible: true,
            threadId: 44,
          ),
        );
        await tester.pumpAndSettle();

        expect(_text(tester), 'thread draft');
      },
    );

    testWidgets('a sent message is not restored after reopening', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'send this once');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();
      expect(fixture.api.chatMessagesSent, hasLength(1));

      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: false),
      );
      await tester.pump();
      await tester.pumpWidget(
        _ComposerVisibilityView(shell: fixture.shell, visible: true),
      );
      await tester.pumpAndSettle();

      expect(_text(tester), isEmpty);
    });

    testWidgets('live composers for the same channel stay synchronized', (
      tester,
    ) async {
      const upload = ComposerUploadResult(
        id: 73,
        originalFilename: 'shared.png',
        shortUrl: 'upload://shared',
        url: 'https://chat.example/uploads/shared.png',
        thumbnailUrl:
            'data:image/png;base64,'
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
            'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      );
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      fixture.shell.chat.retainComposerDraft(
        _site,
        const ChatChannelTarget(9),
        raw: '',
        uploads: const [upload],
      );
      await tester.pumpWidget(_TwoComposerView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final firstField = _composerFieldWithin(_firstComposerKey);
      final fullPageField = _composerFieldWithin(_fullPageComposerKey);
      expect(find.text('shared.png'), findsNWidgets(2));
      await tester.enterText(firstField, 'started in first composer');
      await tester.pump();

      expect(_textWithin(tester, fullPageField), 'started in first composer');
      expect(find.text('shared.png'), findsNWidgets(2));

      await tester.enterText(fullPageField, 'finished full page');
      await tester.pump();

      expect(_textWithin(tester, firstField), 'finished full page');

      await tester.tap(
        find.descendant(
          of: find.byKey(_fullPageComposerKey),
          matching: find.byKey(const ValueKey('chat-composer-send')),
        ),
      );
      await tester.pumpAndSettle();

      expect(fixture.api.chatMessagesSent, hasLength(1));
      expect(fixture.api.chatMessagesSent.single.uploadIds, [73]);
      expect(_textWithin(tester, firstField), isEmpty);
      expect(_textWithin(tester, fullPageField), isEmpty);
    });

    testWidgets('fills the desktop reading lane when its limit is disabled', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await tester.binding.setSurfaceSize(const Size(1200, 600));
      try {
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final bar = find.byKey(const ValueKey('chat-composer'));
        expect(tester.getSize(bar).width, 1176);
        expect(tester.getTopLeft(bar).dx, 12);

        await tester.binding.setSurfaceSize(const Size(700, 600));
        await tester.pumpAndSettle();

        expect(tester.getSize(bar).width, 676);
        expect(tester.getTopLeft(bar).dx, 12);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
        await tester.binding.setSurfaceSize(null);
      }
    });

    testWidgets(
      'channel and thread composer keyboard commands leave blocks in place',
      (tester) async {
        for (final threadId in <int?>[null, 44]) {
          final fixture = await _fixture(
            pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          );
          addTearDown(fixture.shell.dispose);
          await tester.pumpWidget(
            _ComposerVisibilityView(
              shell: fixture.shell,
              visible: true,
              threadId: threadId,
            ),
          );
          await tester.pumpAndSettle();

          const draft = 'First paragraph\n\nMiddle paragraph\n\nLast paragraph';
          final controller = _field(tester).controller!;
          _field(tester).focusNode!.requestFocus();
          for (final key in [
            LogicalKeyboardKey.arrowUp,
            LogicalKeyboardKey.arrowDown,
          ]) {
            controller.value = TextEditingValue(
              text: draft,
              selection: TextSelection.collapsed(
                offset: draft.indexOf('Middle'),
              ),
            );
            await tester.pump();
            await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            await tester.sendKeyEvent(key);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
            await tester.pump();

            expect(controller.text, draft, reason: key.keyLabel);
          }

          expect(find.byType(ComposerBlockSurface), findsNothing);
          expect(find.byTooltip('Move paragraph'), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'Command-E, Command-B, Command-I and Command-L format selected chat text',
      (tester) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final controller = _field(tester).controller!;
        _field(tester).focusNode!.requestFocus();
        await tester.pump();

        const selected = TextEditingValue(
          text: 'format me',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        );
        for (final format in [
          (
            key: LogicalKeyboardKey.keyE,
            text: '`format` me',
            selection: const TextSelection(baseOffset: 1, extentOffset: 7),
          ),
          (
            key: LogicalKeyboardKey.keyB,
            text: '**format** me',
            selection: const TextSelection(baseOffset: 2, extentOffset: 8),
          ),
          (
            key: LogicalKeyboardKey.keyI,
            text: '*format* me',
            selection: const TextSelection(baseOffset: 1, extentOffset: 7),
          ),
        ]) {
          controller.value = selected;
          await tester.pump();

          await _pressCommand(tester, format.key);

          expect(controller.text, format.text, reason: format.key.keyLabel);
          expect(
            controller.selection,
            format.selection,
            reason: format.key.keyLabel,
          );
        }
        controller.value = selected;
        _field(tester).focusNode!.requestFocus();
        await tester.pump();

        await _pressCommandL(tester);
        await tester.pumpAndSettle();

        expect(phoneSheet('Insert link'), findsOneWidget);
        final anchor = tester.widget<DInput>(
          find.byKey(const ValueKey('composer-link-anchor')),
        );
        expect(anchor.controller!.text, 'format');

        await tester.enterText(
          find.byKey(const ValueKey('composer-link-url')),
          'https://example.com',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-link-insert')));
        await tester.pumpAndSettle();

        expect(controller.text, '[format](https://example.com) me');
        expect(find.byType(ComposerLinkPill), findsOneWidget);
      },
    );

    testWidgets('Control-E and Control-L format chat text off Apple', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final controller = _field(tester).controller!;
      const selected = TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      controller.value = selected;
      _field(tester).focusNode!.requestFocus();
      await tester.pump();

      await _pressControl(tester, LogicalKeyboardKey.keyE);

      expect(controller.text, '`format` me');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 7),
      );

      controller.value = selected;
      await tester.pump();
      await _pressControl(tester, LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('composer-link-dialog')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DInput>(find.byKey(const ValueKey('composer-link-anchor')))
            .controller!
            .text,
        'format',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('Control-E keeps its line movement on Apple', (tester) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final controller = _field(tester).controller!;
      const selected = TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      controller.value = selected;
      _field(tester).focusNode!.requestFocus();
      await tester.pump();

      await _pressControl(tester, LogicalKeyboardKey.keyE);

      expect(controller.text, 'format me');
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, 9);

      await _pressControl(tester, LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('composer-link-dialog')), findsNothing);

      controller.value = selected;
      await tester.pump();
      await _pressCommandE(tester);

      expect(controller.text, '`format` me');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a typed domain becomes a link in chat', (tester) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'google.fr');
      await tester.pump();

      final pill = tester.widget<ComposerLinkPill>(
        find.byType(ComposerLinkPill),
      );
      expect(pill.anchor, 'google.fr');
      expect(pill.url, 'http://google.fr');
      expect(_text(tester), 'google.fr');
    });

    testWidgets('chat composer deletes a rendered emoji atomically', (
      tester,
    ) async {
      final pipeline = installTestMediaPipeline(
        client: MockClient((_) async => http.Response.bytes(_pngBytes, 200)),
      );
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        emojiCatalog: SiteEmojiCatalog(
          groups: [
            SiteEmojiGroup(
              id: 'smileys_&_emotion',
              emojis: const [
                SiteEmoji(name: 'smile', url: 'https://cdn.example/smile.png'),
              ],
            ),
          ],
        ),
      );
      addTearDown(fixture.shell.dispose);
      await pipeline.emoji.load('https://cdn.example/smile.png');
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), ':smile:');
      await tester.pump();

      expect(find.byType(EmojiImage), findsOneWidget);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: ':smile',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      await tester.pump();

      expect(_text(tester), isEmpty);
    });

    testWidgets('the site-config listenable ignores changes from other sites', (
      tester,
    ) async {
      const otherSite = 'https://other.example';
      const otherConfig = SiteConfig(userStatusEnabled: true);
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        additionalInstances: const [
          DiscourseInstance(url: otherSite, title: 'Other', apiVersion: 4),
        ],
        fetchedSiteConfigs: const {otherSite: otherConfig},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(ChatComposer));
      final host = PluginUiScope.require(context, chatComposerHostService);
      final config = host.siteConfigListenableFor(_site);
      expect(config, isNot(isA<ShellController>()));
      expect(host.siteConfigListenableFor(_site), same(config));

      var notifications = 0;
      void notified() => notifications++;
      config.addListener(notified);
      addTearDown(() => config.removeListener(notified));

      expect(await fixture.shell.resolveSiteConfig(otherSite), otherConfig);
      await tester.pump();

      expect(notifications, 0);
    });

    testWidgets('stays pinned while the message stream scrolls', (
      tester,
    ) async {
      final messages = [for (var id = 1; id <= 80; id++) _message(id)];
      final fixture = await _fixture(
        pages: {
          FakeDiscourseApi.chatMessagesKey(9): (
            messages: messages,
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
        },
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey('chat-composer'));
      expect(find.byTooltip('Add to message'), findsOneWidget);
      expect(find.byTooltip('Add emoji'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-composer-add')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-composer-emoji')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-composer-gif')), findsNothing);
      expect(find.byKey(const ValueKey('chat-composer-send')), findsOneWidget);
      final before = tester.getRect(bar);
      final scrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.up,
      );
      expect(scrollable, findsOneWidget);
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      final beforeScroll = position.pixels;

      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(position.pixels, isNot(beforeScroll));
      expect(tester.getRect(bar), before);
      expect(before.bottom, closeTo(588, 1));
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

    testWidgets('focuses the field from any non-button composer space', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final fieldFinder = find.byType(TextField);
      final sendFinder = find.byKey(const ValueKey('chat-composer-send'));
      final field = tester.widget<TextField>(fieldFinder);
      field.focusNode!.unfocus();
      await tester.pump();

      final bar = tester.getRect(find.byKey(const ValueKey('chat-composer')));
      final add = tester.getRect(
        find.byKey(const ValueKey('chat-composer-add')),
      );
      final chromeTarget = Offset(bar.center.dx, add.center.dy);
      expect(tester.getRect(fieldFinder).contains(chromeTarget), isFalse);
      expect(add.contains(chromeTarget), isFalse);
      expect(tester.getRect(sendFinder).contains(chromeTarget), isFalse);
      await tester.tapAt(chromeTarget);
      await tester.pump();

      expect(field.focusNode!.hasFocus, isTrue);

      field.focusNode!.unfocus();
      await tester.pump();
      final trailingTarget = Offset(
        tester.getRect(sendFinder).left - 12,
        add.center.dy,
      );
      expect(tester.getRect(fieldFinder).contains(trailingTarget), isFalse);
      expect(tester.getRect(sendFinder).contains(trailingTarget), isFalse);
      await tester.tapAt(trailingTarget);
      await tester.pump();

      expect(field.focusNode!.hasFocus, isTrue);

      field.focusNode!.unfocus();
      await tester.pump();
      expect(tester.widget<DButton>(sendFinder).onPressed, isNull);
      await tester.tap(sendFinder);
      await tester.pump();

      // Input-group addons focus the editor even when the send action is disabled.
      expect(field.focusNode!.hasFocus, isTrue);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

    for (final kind in [
      ChatChannelKind.category,
      ChatChannelKind.directMessage,
    ]) {
      testWidgets(
        'empty ${kind.name} caret aligns with the placeholder and typed text',
        (tester) async {
          final fixture = await _fixture(
            pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
            channelKind: kind,
          );
          addTearDown(fixture.shell.dispose);
          for (final dark in [false, true]) {
            await tester.pumpWidget(
              _TestView(shell: fixture.shell, dark: dark),
            );
            await tester.pumpAndSettle();
            for (final zoom in AppTextScale.values) {
              await fixture.shell.appSettings.setTextScale(zoom);
              await tester.pumpAndSettle();
              final render = tester
                  .state<EditableTextState>(
                    find.descendant(
                      of: _composerField(),
                      matching: find.byType(EditableText),
                    ),
                  )
                  .renderEditable;
              Rect caret() => render
                  .getLocalRectForCaret(const TextPosition(offset: 0))
                  .shift(render.localToGlobal(Offset.zero));
              final emptyCaret = caret();
              final hint = tester.getRect(
                find.text(
                  kind == ChatChannelKind.directMessage
                      ? 'Message design'
                      : 'Message #design',
                ),
              );
              expect(emptyCaret.left, closeTo(hint.left, 2));
              expect(emptyCaret.center.dy, closeTo(hint.center.dy, 1));
              expect(
                emptyCaret.height,
                closeTo(hint.height, 2 + precisionErrorTolerance),
              );

              await tester.enterText(_composerField(), 'Message');
              await tester.pump();
              final typedCaret = caret();
              expect(emptyCaret.top, closeTo(typedCaret.top, 1));
              expect(emptyCaret.height, closeTo(typedCaret.height, 1));
              await tester.enterText(_composerField(), '');
              await tester.pump();
              expect(caret(), emptyCaret);
              expect(tester.takeException(), isNull);
            }
          }
        },
        variant: const TargetPlatformVariant({
          TargetPlatform.macOS,
          TargetPlatform.iOS,
          TargetPlatform.android,
        }),
      );
    }

    testWidgets(
      'one-line drafts keep their reading size and height at every zoom',
      (tester) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();
        final bar = find.byKey(const ValueKey('chat-composer'));

        for (final zoom in AppTextScale.values) {
          await fixture.shell.appSettings.setTextScale(zoom);
          await tester.pumpAndSettle();
          final emptyHeight = tester.getSize(bar).height;

          await tester.enterText(_composerField(), 'Draft');
          await tester.pump();
          expect(tester.getSize(bar).height, emptyHeight, reason: zoom.name);
          final fontSize = defaultTargetPlatform == TargetPlatform.macOS
              ? 14.0
              : 15.0;
          expect(_field(tester).style!.fontSize, fontSize);
          final render = tester
              .state<EditableTextState>(
                find.descendant(
                  of: _composerField(),
                  matching: find.byType(EditableText),
                ),
              )
              .renderEditable;
          expect(
            render.textScaler.scale(render.text!.style!.fontSize!),
            closeTo(fontSize * zoom.factor, .001),
          );
          expect(
            tester.getSize(_composerField()).height,
            closeTo(render.preferredLineHeight, 1),
          );

          await tester.enterText(_composerField(), '');
          await tester.pump();
          expect(tester.getSize(bar).height, emptyHeight, reason: zoom.name);
          expect(tester.takeException(), isNull, reason: zoom.name);
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'grows with the draft, scrolls at the core viewport limit, and collapses after sending',
      (tester) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final bar = find.byKey(const ValueKey('chat-composer'));
        final initialHeight = tester.getSize(bar).height;
        expect(
          tester.getRect(_composerField()).bottom,
          lessThan(
            tester
                .getRect(find.byKey(const ValueKey('chat-composer-send')))
                .top,
          ),
        );
        expect(find.byTooltip('Send message'), findsOneWidget);
        await tester.tap(_composerField());
        await tester.pump();
        expect(_field(tester).focusNode!.hasFocus, isTrue);
        expect(_field(tester).expands, isFalse);
        expect(_field(tester).minLines, 1);
        expect(_field(tester).maxLines, isNull);

        _field(tester).focusNode!.unfocus();
        await tester.pump();
        expect(tester.getSize(bar).height, initialHeight);
        _field(tester).focusNode!.requestFocus();
        await tester.pump();
        expect(tester.getSize(bar).height, initialHeight);

        await tester.enterText(
          _composerField(),
          [for (var word = 0; word < 80; word++) 'word$word'].join(' '),
        );
        await tester.pump();

        expect(tester.getSize(bar).height, greaterThan(initialHeight));

        await tester.enterText(
          _composerField(),
          [for (var line = 0; line < 80; line++) 'line $line'].join('\n'),
        );
        await tester.pump();

        final viewportHeight = MediaQuery.sizeOf(tester.element(bar)).height;
        final fieldHeight = tester.getSize(_composerField()).height;
        expect(fieldHeight, closeTo(viewportHeight * 0.25, 1));
        expect(
          _field(tester).scrollController!.position.maxScrollExtent,
          greaterThan(0),
        );

        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();

        expect(tester.getSize(bar).height, initialHeight);
      },
    );

    for (final allowed in [true, false]) {
      testWidgets('dropped videos respect site authorization ($allowed)', (
        tester,
      ) async {
        const upload = ComposerUploadResult(
          id: 73,
          originalFilename: 'screen.mp4',
          shortUrl: 'upload://screen.mp4',
          url: 'https://chat.example/uploads/screen.mp4',
          width: 1920,
          height: 1080,
        );
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          config: SiteConfig(authorizedExtensions: ['png', if (allowed) 'mp4']),
          composerUploadResult: upload,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();
        final finder = find.byKey(const ValueKey('chat-upload-drop-target'));
        final position = tester.getCenter(finder);
        tester.widget<DropTarget>(_uploadDropTarget(finder)).onDragDone!(
          DropDoneDetails(
            files: [
              DropItemFile(
                '/tmp/screen.mp4',
                bytes: Uint8List.fromList([1, 2, 3]),
              ),
            ],
            localPosition: position,
            globalPosition: position,
          ),
        );
        await tester.pumpAndSettle();
        expect(_text(tester), isEmpty);
        if (!allowed) {
          expect(fixture.api.composerUploads, isEmpty);
          expect(
            find.text('That file type is not allowed on this site.'),
            findsOneWidget,
          );
          return;
        }
        expect(
          fixture.api.composerUploads.single.uploadType,
          chatMessageUploadType,
        );
        expect(find.text('screen.mp4'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('composer-upload-thumbnail-73')),
          findsNothing,
        );
        expect(find.dIcon(DIcons.paperclip), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();
        expect(fixture.api.chatMessagesSent.single.message, isEmpty);
        expect(fixture.api.chatMessagesSent.single.uploadIds, [73]);
      });
    }

    testWidgets(
      'the whole channel accepts an image and sends it as a chat attachment',
      (tester) async {
        const upload = ComposerUploadResult(
          id: 73,
          originalFilename: 'photo.png',
          shortUrl: 'upload://photo',
          url: 'https://chat.example/uploads/photo.png',
          thumbnailUrl:
              'data:image/png;base64,'
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
              'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
          width: 640,
          height: 480,
        );
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          composerUploadResult: upload,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final targetFinder = find.byKey(
          const ValueKey('chat-upload-drop-target'),
        );
        final target = tester.widget<DropTarget>(
          _uploadDropTarget(targetFinder),
        );
        final position = tester.getCenter(targetFinder);
        target.onDragEntered!(
          DropEventDetails(localPosition: position, globalPosition: position),
        );
        await tester.pump();

        final overlay = find.byKey(const ValueKey('chat-upload-drop-overlay'));
        expect(overlay, findsOneWidget);
        expect(find.text('Drop files to upload to #design'), findsOneWidget);
        expect(
          tester.getRect(overlay),
          tester.getRect(find.byType(ChatUploadDropRegion)),
        );

        final file = DropItemFile.fromData(
          Uint8List.fromList(const [1, 2, 3]),
          path: '/tmp/photo.png',
        );
        expect(file.name, 'photo.png');
        tester.widget<DropTarget>(_uploadDropTarget(targetFinder)).onDragDone!(
          DropDoneDetails(
            files: [file],
            localPosition: position,
            globalPosition: position,
          ),
        );
        await tester.pumpAndSettle();

        expect(overlay, findsNothing);
        expect(_text(tester), isEmpty);
        expect(fixture.api.composerUploads, hasLength(1));
        expect(
          fixture.api.composerUploads.single.uploadType,
          chatMessageUploadType,
        );
        expect(find.text('photo.png'), findsOneWidget);
        final thumbnailFinder = find.byKey(
          const ValueKey('composer-upload-thumbnail-73'),
        );
        final thumbnail = tester.widget<SiteImage>(thumbnailFinder);
        expect(thumbnail.url, upload.previewUrl);
        expect(thumbnail.siteUrl, _site);
        expect(thumbnail.fit, BoxFit.cover);
        expect(tester.getSize(thumbnailFinder), const Size.square(40));
        expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);

        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();

        expect(fixture.api.chatMessagesSent.single.message, isEmpty);
        expect(fixture.api.chatMessagesSent.single.uploadIds, [73]);
        expect(thumbnailFinder, findsNothing);
      },
    );

    testWidgets('a native drop reaches only the chat pane on screen', (
      tester,
    ) async {
      const upload = ComposerUploadResult(
        id: 73,
        originalFilename: 'photo.png',
        shortUrl: 'upload://photo',
        url: 'https://chat.example/uploads/photo.png',
        width: 640,
        height: 480,
      );
      final fixture = await _fixture(
        pages: {
          FakeDiscourseApi.chatMessagesKey(9): _emptyPage,
          FakeDiscourseApi.chatMessagesKey(10): _emptyPage,
        },
        composerUploadResult: upload,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _StackedPanesView(shell: fixture.shell, visibleChannelId: 9),
      );
      await tester.pumpAndSettle();
      Finder inPane(int channelId, Finder matching) => find.descendant(
        of: find.byKey(ValueKey('stacked-chat-pane-$channelId')),
        matching: matching,
        skipOffstage: false,
      );
      final overlay = find.byKey(
        const ValueKey('chat-upload-drop-overlay'),
        skipOffstage: false,
      );

      final drag = NativeFileDrag(tester);
      final center = tester.getCenter(find.byType(Scaffold));
      await drag.moveTo(center);
      await drag.moveTo(center + const Offset(0, 20));
      expect(inPane(9, overlay), findsOneWidget);
      expect(inPane(10, overlay), findsNothing);

      // Preparation reads the dropped file's size before calling the API.
      // Flush both real I/O and the framework's fake microtask queue.
      await drag.drop([nativeDropFile('photo.png')]);
      final wait = Stopwatch()..start();
      while (fixture.api.composerUploads.isEmpty &&
          wait.elapsed < const Duration(seconds: 5)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(overlay, findsNothing);
      expect(fixture.api.composerUploads, hasLength(1));
      final thumbnail = find.text('photo.png', skipOffstage: false);
      expect(inPane(9, thumbnail), findsOneWidget);
      expect(inPane(10, thumbnail), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('an older Chat edit preserves each newer edit draft', (
      tester,
    ) async {
      for (final returnToFirst in [false, true]) {
        for (final fail in [false, true]) {
          ChatMessage message(int id, String raw) => ChatMessage(
            id: id,
            channelId: 9,
            raw: raw,
            cooked: '<p>$raw</p>',
            author: const ChatMessageAuthor(id: 7, username: 'reader'),
            createdAt: DateTime.utc(2026, 8, 11, 0, 0, id),
          );
          final first = message(7, 'first');
          final second = message(8, 'second');
          final gate = Completer<void>();
          addTearDown(() {
            if (!gate.isCompleted) gate.complete();
          });
          final fixture = await _fixture(
            pages: {
              FakeDiscourseApi.chatMessagesKey(9): (
                messages: [first, second],
                canLoadMorePast: false,
                canLoadMoreFuture: false,
                targetMessageId: null,
              ),
            },
            sessionUser: const DiscourseUser(id: 7, username: 'reader'),
            editGate: gate,
            editFailure: fail
                ? const WriteException(
                    WriteFailure.validation,
                    errors: ['The older edit was refused.'],
                  )
                : null,
          );
          addTearDown(fixture.shell.dispose);
          await tester.pumpWidget(_TestView(shell: fixture.shell));
          await tester.pumpAndSettle();
          await tester.enterText(_composerField(), 'ordinary draft');
          final pointer = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await pointer.addPointer(location: Offset.zero);

          Future<void> chooseEdit(int id, {bool saving = false}) async {
            final tile = find.byWidgetPredicate(
              (widget) => widget is ChatMessageTile && widget.messageId == id,
            );
            await tester.ensureVisible(tile);
            await pointer.moveTo(tester.getCenter(tile));
            await tester.pump();
            await tester.tap(
              find.descendant(
                of: tile,
                matching: find.byTooltip('More message actions'),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            final edit = find.widgetWithText(DDropdownMenuItem, 'Edit');
            expect(edit.hitTestable(), findsOneWidget);
            await tester.tap(edit);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            if (!saving) await tester.pumpAndSettle();
          }

          await chooseEdit(7);
          await tester.enterText(_composerField(), 'first submitted edit');
          await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
          await tester.pump();
          expect(
            fixture.api.chatMessagesEdited.single.message,
            'first submitted edit',
          );
          await chooseEdit(8, saving: true);
          expect(_text(tester), 'second');
          if (returnToFirst) await chooseEdit(7, saving: true);
          await tester.enterText(_composerField(), 'keep this newer draft');
          await tester.pump();
          final composerState = tester.state(find.byType(ChatComposer));
          gate.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.state(find.byType(ChatComposer)), same(composerState));
          expect(
            find.byKey(const ValueKey('chat-composer-edit-cancel')),
            findsOneWidget,
          );
          expect(
            _text(tester),
            'keep this newer draft',
            reason: 'original message=$returnToFirst refusal=$fail',
          );
          expect(find.text('The older edit was refused.'), findsNothing);
          expect(fixture.api.chatMessagesEdited, hasLength(1));
          expect(tester.takeException(), isNull);
          await pointer.removePointer();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'editing fills the composer and restores its normal draft afterward',
      (tester) async {
        const thumbnail =
            'data:image/png;base64,'
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
            'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
        final message = ChatMessage(
          id: 7,
          channelId: 9,
          raw: '**before**\nsecond line\nthird line',
          cooked: '<p><strong>before</strong></p>',
          author: const ChatMessageAuthor(id: 7, username: 'reader'),
          createdAt: DateTime.utc(2026, 8, 11),
          uploads: const [
            ChatUpload(
              id: 31,
              url: 'https://chat.example/uploads/photo.png',
              originalFilename: 'photo.png',
              kind: ChatUploadKind.image,
              thumbnailUrl: thumbnail,
              width: 640,
              height: 480,
            ),
          ],
        );
        final fixture = await _fixture(
          pages: {
            FakeDiscourseApi.chatMessagesKey(9): (
              messages: [message],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          },
          sessionUser: const DiscourseUser(id: 7, username: 'reader'),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final compactComposerHeight = tester
            .getSize(find.byKey(const ValueKey('chat-composer')))
            .height;
        expect(find.text('Send'), findsOneWidget);
        await tester.enterText(_composerField(), 'unrelated draft');
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: Offset.zero);
        addTearDown(pointer.removePointer);
        await pointer.moveTo(
          tester.getCenter(find.byKey(ChatMessageTile.actionsKey(7))),
        );
        await tester.pump();
        await tester.tap(find.byTooltip('More message actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Edit'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
          findsOneWidget,
        );
        expect(_text(tester), '**before**\nsecond line\nthird line');
        expect(
          tester.getSize(find.byKey(const ValueKey('chat-composer'))).height,
          greaterThan(compactComposerHeight),
        );
        expect(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.text('photo.png'),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Save edit'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
        );
        await tester.pumpAndSettle();

        expect(_text(tester), 'unrelated draft');
        expect(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.text('photo.png'),
          ),
          findsNothing,
        );

        await pointer.moveTo(
          tester.getCenter(find.byKey(ChatMessageTile.actionsKey(7))),
        );
        await tester.pump();
        await tester.tap(find.byTooltip('More message actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DDropdownMenuItem, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(_composerField(), '**after**');
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();

        final request = fixture.api.chatMessagesEdited.single;
        expect(request.channelId, 9);
        expect(request.messageId, 7);
        expect(request.message, '**after**');
        expect(request.uploadIds, [31]);
        expect(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
          findsNothing,
        );
        expect(_text(tester), 'unrelated draft');
        expect(
          tester.getSize(find.byKey(const ValueKey('chat-composer'))).height,
          compactComposerHeight,
        );
        expect(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.text('photo.png'),
          ),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'Arrow Up edits the latest message and inline cancel exits editing',
      (tester) async {
        const reader = ChatMessageAuthor(id: 7, username: 'reader');
        final fixture = await _fixture(
          pages: {
            FakeDiscourseApi.chatMessagesKey(9): (
              messages: [
                ChatMessage(
                  id: 1,
                  channelId: 9,
                  raw: 'older message',
                  cooked: '<p>older message</p>',
                  author: reader,
                  createdAt: DateTime.utc(2026, 8, 11, 10),
                ),
                ChatMessage(
                  id: 2,
                  channelId: 9,
                  raw: 'another user',
                  cooked: '<p>another user</p>',
                  author: const ChatMessageAuthor(id: 8, username: 'sam'),
                  createdAt: DateTime.utc(2026, 8, 11, 11),
                ),
                ChatMessage(
                  id: 3,
                  channelId: 9,
                  raw: 'latest editable message',
                  cooked: '<p>latest editable message</p>',
                  author: reader,
                  createdAt: DateTime.utc(2026, 8, 11, 12),
                ),
                ChatMessage(
                  id: 4,
                  channelId: 9,
                  raw: 'deleted message',
                  cooked: '<p>deleted message</p>',
                  author: reader,
                  createdAt: DateTime.utc(2026, 8, 11, 13),
                  deletedAt: DateTime.utc(2026, 8, 11, 14),
                ),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          },
          sessionUser: const DiscourseUser(id: 7, username: 'reader'),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        _field(tester).focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
          findsOneWidget,
        );
        expect(_text(tester), 'latest editable message');
        expect(_field(tester).focusNode!.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        tester.testTextInput.enterText('edited message');
        await tester.pump();
        expect(_text(tester), 'edited message');

        await tester.tap(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
          findsNothing,
        );
        expect(_text(tester), isEmpty);
        expect(find.byTooltip('Send message'), findsOneWidget);
      },
    );

    testWidgets(
      'Arrow Up does not fall back past the latest uneditable user message',
      (tester) async {
        const reader = ChatMessageAuthor(id: 7, username: 'reader');
        final fixture = await _fixture(
          pages: {
            FakeDiscourseApi.chatMessagesKey(9): (
              messages: [
                ChatMessage(
                  id: 1,
                  channelId: 9,
                  raw: 'older editable message',
                  cooked: '<p>older editable message</p>',
                  author: reader,
                  createdAt: DateTime.utc(2026, 8, 11, 10),
                ),
                ChatMessage(
                  id: -1,
                  channelId: 9,
                  raw: 'message still sending',
                  cooked: '',
                  author: reader,
                  createdAt: DateTime.utc(2026, 8, 11, 11),
                  stagedId: 'pending-message',
                ),
              ],
              canLoadMorePast: false,
              canLoadMoreFuture: false,
              targetMessageId: null,
            ),
          },
          sessionUser: const DiscourseUser(id: 7, username: 'reader'),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        _field(tester).focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-composer-edit-cancel')),
          findsNothing,
        );
        expect(_text(tester), isEmpty);
      },
    );

    testWidgets('Arrow Up does not edit while the draft has content', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {
          FakeDiscourseApi.chatMessagesKey(9): (
            messages: [
              ChatMessage(
                id: 1,
                channelId: 9,
                raw: 'previous message',
                cooked: '<p>previous message</p>',
                author: const ChatMessageAuthor(id: 7, username: 'reader'),
                createdAt: DateTime.utc(2026, 8, 11, 10),
              ),
            ],
            canLoadMorePast: false,
            canLoadMoreFuture: false,
            targetMessageId: null,
          ),
        },
        sessionUser: const DiscourseUser(id: 7, username: 'reader'),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'draft in progress');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('chat-composer-edit-cancel')),
        findsNothing,
      );
    });

    testWidgets('the channel drop target honors the site upload setting', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: SiteConfig(
          plugins: PluginData.none.withValue(
            chatSettingsDataKey,
            const ChatSettings(uploadsEnabled: false),
          ),
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final targetFinder = find.byKey(
        const ValueKey('chat-upload-drop-target'),
      );
      final target = tester.widget<DropTarget>(_uploadDropTarget(targetFinder));
      final position = tester.getCenter(targetFinder);
      target.onDragEntered!(
        DropEventDetails(localPosition: position, globalPosition: position),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('chat-upload-drop-overlay')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('chat-composer-add')), findsNothing);
      target.onDragDone!(
        DropDoneDetails(
          files: [
            DropItemFile(
              '/tmp/photo.png',
              bytes: Uint8List.fromList(const [1, 2, 3]),
            ),
          ],
          localPosition: position,
          globalPosition: position,
        ),
      );
      await tester.pumpAndSettle();

      expect(fixture.api.composerUploads, isEmpty);
    });
  });

  group('emoji and GIF picker action handling', () {
    testWidgets(
      'the add menu opens as an adaptive sheet on mobile and a dropdown on desktop',
      (tester) async {
        await prepareNativeUiEvidence(tester);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.binding.setSurfaceSize(const Size(393, 852));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(tester.view.resetViewInsets);
        final platform = defaultTargetPlatform;
        final mobile = platform != TargetPlatform.macOS;
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          config: _gifsConfig,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _TestView(shell: fixture.shell, platform: platform),
        );
        await tester.pumpAndSettle();
        await tester.enterText(_composerField(), 'keep this draft');
        await tester.pumpAndSettle();

        for (final keyboardInset in mobile ? [0.0, 300.0] : [0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
          await tester.pumpAndSettle();
          final add = find.byKey(const ValueKey('chat-composer-add'));
          await tester.tap(add);
          await tester.pumpAndSettle();

          final sheet = find.byType(DSheetContent);
          expect(sheet, mobile ? findsOneWidget : findsNothing);
          if (mobile) {
            expect(
              tester.widget<DSheetContent>(sheet).variant,
              DSheetVariant.adaptiveMenu,
            );
            for (final action in ['Files', 'Photo Library', 'Insert GIF']) {
              expect(
                tester
                    .getBottomRight(
                      find.widgetWithText(DDropdownMenuItem, action),
                    )
                    .dy,
                lessThanOrEqualTo(852 - keyboardInset),
              );
            }
          }
          expect(find.text('Files'), findsOneWidget);
          expect(find.text('Photo Library'), findsOneWidget);
          expect(find.text('Insert GIF'), findsOneWidget);
          await captureNativeUi(
            tester,
            '${platform.name}-add-menu-${keyboardInset == 0 ? 'closed-keyboard' : 'open-keyboard'}',
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byType(DDropdownMenuContent), findsNothing);
          expect(_text(tester), 'keep this draft');
          expect(
            mobile
                ? _field(tester).focusNode!.hasFocus
                : tester.widget<DButton>(add).focusNode!.hasFocus,
            isTrue,
          );
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );

    testWidgets('puts GIF in the add menu in both mounted composers', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TwoComposerView(shell: fixture.shell));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Search GIFs'), findsNothing);
      expect(find.byTooltip('Add to message'), findsNWidgets(2));
      expect(find.byTooltip('Add emoji'), findsNWidgets(2));
      expect(find.byKey(const ValueKey('chat-composer-gif')), findsNothing);

      for (final composerKey in const [
        _firstComposerKey,
        _fullPageComposerKey,
      ]) {
        final composer = find.byKey(composerKey);
        final add = find.descendant(
          of: composer,
          matching: find.byKey(const ValueKey('chat-composer-add')),
        );
        expect(add, findsOneWidget);
        final addButton = tester.widget<DButton>(add);
        expect(addButton.variant, DButtonVariant.ghost);
        expect(addButton.interactiveBackgroundColor, isNull);
        final addIcon = find.descendant(
          of: composer,
          matching: find.byKey(const ValueKey('chat-composer-add-icon')),
        );
        expect(addIcon, findsOneWidget);
        expect(
          find.descendant(of: addIcon, matching: find.byType(DecoratedBox)),
          findsNothing,
        );

        await tester.tap(add);
        await tester.pumpAndSettle();

        expect(find.byType(DDropdownMenuContent), findsOneWidget);
        expect(tester.widget<DButton>(add).expanded, isTrue);
        expect(find.text('Photo Library'), findsOneWidget);
        expect(find.text('Files'), findsOneWidget);
        expect(find.text('Insert GIF'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-composer-upload')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('chat-composer-gif')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(DDropdownMenuContent), findsNothing);
        expect(tester.widget<DButton>(add).focusNode!.hasFocus, isTrue);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the add dropdown retires when the channel changes', (
      tester,
    ) async {
      var pickerCalls = 0;
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      Future<List<ComposerUploadFile>> pickFiles() async {
        pickerCalls++;
        return const [];
      }

      await tester.pumpWidget(
        _ComposerView(shell: fixture.shell, channelId: 9, pickFiles: pickFiles),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      final retiredAction = tester
          .widget<DDropdownMenuItem>(
            find.byKey(const ValueKey('chat-composer-upload')),
          )
          .onPressed!;

      await tester.pumpWidget(
        _ComposerView(
          shell: fixture.shell,
          channelId: 10,
          pickFiles: pickFiles,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DDropdownMenuContent), findsNothing);
      retiredAction();
      await tester.pumpAndSettle();
      expect(pickerCalls, 0);

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pickerCalls, 1);
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('chat Upload enforces member and staff filename rules', (
      tester,
    ) async {
      for (final (name, staff, allowed) in [
        ('notes.pdf', false, true),
        ('video.mp4', false, true),
        ('audio.mp3', false, true),
        ('archive.tar.gz', false, true),
        ('data.custom', false, true),
        ('staff.zip', false, false),
        ('staff.zip', true, true),
        ('blocked.exe', true, false),
      ]) {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          sessionUser: DiscourseUser(id: 7, username: 'author', staff: staff),
          config: const SiteConfig(
            authorizedExtensions: [
              'png',
              'pdf',
              'mp4',
              'mp3',
              'tar.gz',
              'custom',
            ],
            authorizedExtensionsForStaff: ['zip'],
          ),
          composerUploadResult: ComposerUploadResult(
            id: 73,
            originalFilename: name,
            shortUrl: 'upload://$name',
            url: 'https://chat.example/uploads/$name',
          ),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _ComposerView(
            shell: fixture.shell,
            channelId: 9,
            pickFiles: () async => [
              ComposerUploadFile(
                name: name,
                length: () async => 3,
                openRead: () => Stream.value([1, 2, 3]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
        await tester.pumpAndSettle();
        final action = find.byKey(const ValueKey('chat-composer-upload'));
        expect(find.text('Photo Library'), findsOneWidget);
        expect(find.text('Files'), findsOneWidget);
        expect(
          (tester.widget<DDropdownMenuItem>(action).leading! as DIcon).icon,
          DIcons.paperclip,
        );
        await tester.tap(action);
        await tester.pumpAndSettle();

        if (!allowed) {
          expect(fixture.api.composerUploads, isEmpty);
          expect(
            find.text('That file type is not allowed on this site.'),
            findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          continue;
        }
        expect(
          fixture.api.composerUploads.single.filename,
          name,
          reason: 'upload for staff=$staff',
        );
        expect(
          fixture.api.composerUploads.single.uploadType,
          chatMessageUploadType,
        );
        expect(
          fixture.api.composerUploads.single.sizeLimit,
          const ComposerUploadSizeLimit(10240 * 1024, enforced: true),
          reason: 'a chat attachment is held to the site limit before sending',
        );
        expect(find.text(name), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();
        expect(fixture.api.chatMessagesSent.single.uploadIds, [73]);
        expect(fixture.api.chatMessagesSent.single.message, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    });

    testWidgets('opens the file picker from the add menu', (tester) async {
      var pickerCalls = 0;
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerView(
          shell: fixture.shell,
          channelId: 9,
          pickFiles: () async {
            pickerCalls++;
            return const [];
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-composer-upload')));
      await tester.pumpAndSettle();

      expect(pickerCalls, 1);
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('opens the photo library from the add menu', (tester) async {
      var photoPickerCalls = 0;
      var filePickerCalls = 0;
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerView(
          shell: fixture.shell,
          channelId: 9,
          pickFiles: () async {
            filePickerCalls++;
            return const [];
          },
          pickImages: () async {
            photoPickerCalls++;
            return const [];
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-composer-photos')));
      await tester.pumpAndSettle();

      expect(photoPickerCalls, 1);
      expect(filePickerCalls, 0);
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('the photo library uploads videos with the site policy', (
      tester,
    ) async {
      final previousPicker = images.ImagePickerPlatform.instance;
      final picker = _RecordingImagePicker();
      picker.files = [
        images.XFile.fromData(Uint8List.fromList([1, 2, 3]), path: 'clip.mov'),
      ];
      images.ImagePickerPlatform.instance = picker;
      addTearDown(() => images.ImagePickerPlatform.instance = previousPicker);
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: const SiteConfig(
          authorizedExtensions: ['mov'],
          simultaneousUploads: 5,
          composerImageOptimization: ComposerImageOptimization(
            enabled: false,
            imageQuality: 70,
          ),
        ),
        composerUploadResult: const ComposerUploadResult(
          id: 73,
          originalFilename: 'clip.mov',
          shortUrl: 'upload://clip',
          url: 'https://chat.example/uploads/clip.mov',
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerView(shell: fixture.shell, channelId: 9, pickImages: null),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-composer-photos')));
      await tester.pumpAndSettle();

      final options = picker.options!;
      expect(options.imageOptions.maxWidth, isNull);
      expect(options.imageOptions.imageQuality, 70);
      expect(options.limit, 5);
      expect(options.allowMultiple, isTrue);
      expect(fixture.api.composerUploads.single.filename, 'clip.mov');
      expect(
        fixture.api.composerUploads.single.uploadType,
        chatMessageUploadType,
      );
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();
      expect(fixture.api.chatMessagesSent.single.uploadIds, [73]);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

    testWidgets('reports file picker failures through the Chat session', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _ComposerView(
          shell: fixture.shell,
          channelId: 9,
          pickFiles: () => throw PlatformException(code: 'picker-failed'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-composer-upload')));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't open the file picker."), findsOneWidget);
    });

    testWidgets('keeps both send actions idle while the GIF picker is open', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final field = _composerField();
      await tester.enterText(field, 'keep this draft');
      await tester.pump();
      await _openGifPicker(tester);

      expect(_button(tester, 'chat-composer-add').onPressed, isNull);
      expect(_button(tester, 'chat-composer-send').onPressed, isNull);

      await _closeGifPicker(tester);
      await tester.pumpAndSettle();

      expect(_text(tester), 'keep this draft');
      expect(fixture.api.chatMessagesSent, isEmpty);
      expect(_button(tester, 'chat-composer-add').onPressed, isNotNull);
      expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);
    });

    testWidgets('inserts a picked emoji into the draft without sending it', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        emojiCatalog: SiteEmojiCatalog(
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
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), 'hello');

      await tester.tap(find.byKey(const ValueKey('chat-composer-emoji')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(':wave:'));
      await tester.pumpAndSettle();

      expect(_text(tester), 'hello :wave:');
      expect(fixture.api.chatMessagesSent, isEmpty);
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets(
      'sends a selected GIF immediately without consuming the draft',
      (tester) async {
        final sendGate = Completer<void>();
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          config: _gifsConfig,
          sendGate: sendGate,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        await tester.enterText(_composerField(), 'unchanged draft');
        await tester.pump();
        await _openGifPicker(tester);
        await _closeGifPicker(tester, _gif);

        expect(fixture.api.chatMessagesSent, hasLength(1));
        expect(fixture.api.chatMessagesSent.single.siteUrl, _site);
        expect(fixture.api.chatMessagesSent.single.channelId, 9);
        expect(fixture.api.chatMessagesSent.single.message, _gif.markdown);
        expect(_text(tester), 'unchanged draft');
        expect(_button(tester, 'chat-composer-add').onPressed, isNotNull);
        expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);
        expect(find.byKey(const ValueKey('chat-preview-gif')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('gif-playback-toggle')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('chat-preview-gif'))).height,
          150,
        );
        expect(
          find.byKey(const ValueKey('chat-preview-gif-fallback')),
          findsOneWidget,
        );
        expect(find.text('Party parrot'), findsOneWidget);

        sendGate.complete();
        await tester.pumpAndSettle();

        expect(_text(tester), 'unchanged draft');
        expect(_field(tester).focusNode!.hasFocus, isTrue);
      },
    );

    testWidgets('preserves a draft when the GIF send fails', (tester) async {
      const failure = WriteException(WriteFailure.unreachable);
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
        sendFailure: failure,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'do not consume me');
      await tester.pump();
      await _openGifPicker(tester);
      await _closeGifPicker(tester, _gif);
      await tester.pumpAndSettle();

      expect(_text(tester), 'do not consume me');
      expect(find.text('Failed to send: ${failure.message}'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-preview-gif')), findsOneWidget);
      expect(fixture.api.chatMessagesSent, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('preserves text typed while a GIF send is in flight', (
      tester,
    ) async {
      final sendGate = Completer<void>();
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
        sendGate: sendGate,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'old draft');
      await tester.pump();
      await _openGifPicker(tester);
      await _closeGifPicker(tester, _gif);
      await tester.enterText(_composerField(), 'next draft');
      await tester.pump();

      sendGate.complete();
      await tester.pumpAndSettle();

      expect(_text(tester), 'next draft');
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('preserves selection-only changes made in the GIF picker', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        config: _gifsConfig,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'same text');
      await tester.pump();
      await _openGifPicker(tester);
      const changedDocument = TextEditingValue(
        text: 'same text',
        selection: TextSelection.collapsed(offset: 0),
      );
      _field(tester).controller!.value = changedDocument;
      await tester.pump();
      await _closeGifPicker(tester, _gif);
      await tester.pumpAndSettle();

      expect(_field(tester).controller!.value, changedDocument);
      expect(fixture.api.chatMessagesSent, hasLength(1));
    });

    testWidgets(
      'a completed GIF send does not clear or refocus a replacement channel',
      (tester) async {
        final sendGate = Completer<void>();
        final fixture = await _fixture(
          pages: const {},
          config: _gifsConfig,
          sendGate: sendGate,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(
          _ComposerView(shell: fixture.shell, channelId: 9),
        );
        await tester.pumpAndSettle();

        await tester.enterText(_composerField(), 'channel nine draft');
        await tester.pump();
        await _openGifPicker(tester);
        await _closeGifPicker(tester, _gif);
        expect(fixture.api.chatMessagesSent.single.channelId, 9);

        await tester.pumpWidget(
          _ComposerView(shell: fixture.shell, channelId: 10),
        );
        await tester.pump();
        await tester.enterText(_composerField(), 'channel ten draft');
        await tester.pump();

        _field(tester).focusNode!.unfocus();
        await tester.pump();
        expect(_field(tester).focusNode!.hasFocus, isFalse);

        sendGate.complete();
        await tester.pumpAndSettle();

        expect(_text(tester), 'channel ten draft');
        expect(_field(tester).focusNode!.hasFocus, isFalse);
      },
    );
  });

  group('optimistic send projection', () {
    testWidgets('sends markdown and starts a clean, focused document', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        cookingService: _RecordingCookingService(
          html: '<p><strong>hello</strong> chat</p>',
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      await tester.enterText(field, '**hello** chat');
      await tester.pump();
      final send = find.byKey(const ValueKey('chat-composer-send'));
      expect(tester.widget<DButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pumpAndSettle();

      final sent = fixture.api.chatMessagesSent.single;
      expect(sent.siteUrl, _site);
      expect(sent.channelId, 9);
      expect(sent.message, '**hello** chat');
      expect(sent.threadId, isNull);
      expect(sent.stagedId, startsWith('native-'));
      expect(sent.clientCreatedAt, isNotNull);
      expect(sent.clientCreatedAt!.isUtc, isTrue);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(fixture.shell.chat.stream(_site, 9).messageIds, isEmpty);
      expect(fixture.shell.chat.stream(_site, 9).localMessageIds, hasLength(1));
      expect(fixture.api.chatMessagesRequested, hasLength(1));
      expect(
        tester.widget<CookedHtml>(find.byType(CookedHtml)).html,
        '<p><strong>hello</strong> chat</p>',
      );
      expect(find.text('**hello** chat'), findsNothing);
    });

    testWidgets('keeps one keyboard session open across consecutive sends', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      final send = find.byKey(const ValueKey('chat-composer-send'));
      await tester.enterText(field, 'first message');
      await tester.pump();
      final focus = tester.widget<TextField>(field).focusNode!;
      var focusLost = false;
      void observeFocus() {
        if (!focus.hasFocus) focusLost = true;
      }

      focus.addListener(observeFocus);
      tester.testTextInput.log.clear();

      await tester.tap(send);
      await tester.pumpAndSettle();
      // No tap on the field: the session that typed the first message
      // must still be the one receiving keystrokes.
      tester.testTextInput.enterText('second message');
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();
      focus.removeListener(observeFocus);

      expect(focusLost, isFalse);
      // On iOS, closing or replacing the client starts the keyboard's
      // dismissal even when focus returns on the next frame.
      expect(
        tester.testTextInput.log.map((call) => call.method),
        everyElement(
          isNot(
            isIn([
              'TextInput.clearClient',
              'TextInput.hide',
              'TextInput.setClient',
            ]),
          ),
        ),
      );
      expect(fixture.api.chatMessagesSent.map((sent) => sent.message), [
        'first message',
        'second message',
      ]);
      expect(
        tester.widget<TextField>(field).controller!.value,
        const TextEditingValue(selection: TextSelection.collapsed(offset: 0)),
      );
    });

    testWidgets('stages immediately without clearing the next draft', (
      tester,
    ) async {
      final sendGate = Completer<void>();
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendGate: sendGate,
        sentMessageId: 42,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      await tester.enterText(field, 'first message');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pump();

      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text('first message'), findsOneWidget);
      expect(_button(tester, 'chat-composer-send').loading, isTrue);
      expect(find.text('Sending'), findsNothing);
      expect(fixture.shell.chat.stream(_site, 9).localMessageIds, hasLength(1));
      expect(fixture.api.chatMessagesRequested, hasLength(1));

      await tester.enterText(field, 'next draft');
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'next draft');
      expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);

      sendGate.complete();
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(field).controller!.text, 'next draft');
      expect(fixture.api.chatMessagesRequested, hasLength(1));
      expect(fixture.api.chatMessagesSent, hasLength(1));
      expect(
        fixture.api.chatMessagesSent.single.stagedId,
        startsWith('native-'),
      );
      expect(fixture.api.chatMessagesSent.single.clientCreatedAt, isNotNull);
    });

    testWidgets(
      'canonical cooked content replaces the projected row in place',
      (tester) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          cookingService: _RecordingCookingService(
            html: '<p><strong>provisional</strong></p>',
          ),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        await tester.enterText(_composerField(), '**provisional**');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();

        final localId = fixture.shell.chat
            .stream(_site, 9)
            .localMessageIds
            .single;
        final local = fixture.shell.chatRecords.read<ChatMessage>(
          _site,
          localId,
        )!;
        expect(
          tester.widget<CookedHtml>(find.byType(CookedHtml)).html,
          '<p><strong>provisional</strong></p>',
        );
        expect(find.byType(ChatPreviewBody), findsNothing);
        expect(find.byType(ChatMessageTile), findsOneWidget);

        fixture.shell.chatRecords.put(
          _site,
          local.withCanonical(
            ChatMessage(
              id: 42,
              channelId: 9,
              cooked: '<p>Canonical answer</p>',
              author: local.author,
              createdAt: local.createdAt,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final canonical = tester.widget<CookedHtml>(find.byType(CookedHtml));
        expect(canonical.html, '<p>Canonical answer</p>');
        expect(find.byType(ChatPreviewBody), findsNothing);
        expect(find.text('provisional'), findsNothing);
        expect(find.byType(ChatMessageTile), findsOneWidget);
        expect(fixture.shell.chat.stream(_site, 9).localMessageIds, [localId]);
      },
    );

    testWidgets('an empty canonical body still retires the projected body', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        cookingService: _RecordingCookingService(
          html: '<p><strong>provisional</strong></p>',
        ),
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), '**provisional**');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();

      final localId = fixture.shell.chat
          .stream(_site, 9)
          .localMessageIds
          .single;
      final local = fixture.shell.chatRecords.read<ChatMessage>(
        _site,
        localId,
      )!;
      expect(find.byType(CookedHtml), findsOneWidget);

      fixture.shell.chatRecords.put(
        _site,
        local.withCanonical(
          ChatMessage(
            id: 42,
            channelId: 9,
            cooked: '',
            author: local.author,
            createdAt: local.createdAt,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ChatPreviewBody), findsNothing);
      expect(find.text('provisional'), findsNothing);
      expect(find.byType(CookedHtml), findsNothing);
      expect(find.byType(ChatMessageTile), findsOneWidget);
    });

    testWidgets('accepts another row immediately and sends it FIFO', (
      tester,
    ) async {
      final sendGate = Completer<void>();
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendGate: sendGate,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'first');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pump();
      await tester.enterText(_composerField(), 'second');
      await tester.pump();
      expect(_text(tester), 'second');
      expect(_button(tester, 'chat-composer-send').onPressed, isNotNull);
      _button(tester, 'chat-composer-send').onPressed!();
      expect(fixture.shell.chatRecords.read<ChatMessage>(_site, -2), isNotNull);
      expect(fixture.shell.chat.stream(_site, 9).localMessageIds, hasLength(2));
      await tester.pump();

      expect(_text(tester), isEmpty);
      expect(fixture.shell.chat.stream(_site, 9).localMessageIds, hasLength(2));
      expect(find.text('Sending'), findsNothing);
      expect(fixture.api.chatMessagesSent, hasLength(1));

      sendGate.complete();
      await tester.pumpAndSettle();

      expect(fixture.api.chatMessagesSent.map((call) => call.message), [
        'first',
        'second',
      ]);
    });

    testWidgets(
      'the send control settles only once every staged row is delivered',
      (tester) async {
        final firstGate = Completer<void>();
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          sendGate: firstGate,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        await tester.enterText(_composerField(), 'first');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pump();
        expect(_button(tester, 'chat-composer-send').loading, isTrue);

        await tester.enterText(_composerField(), 'second');
        await tester.pump();
        _button(tester, 'chat-composer-send').onPressed!();
        await tester.pump();
        expect(_button(tester, 'chat-composer-send').loading, isTrue);

        final secondGate = Completer<void>();
        fixture.api.chatSendGate = secondGate;
        firstGate.complete();
        await tester.pump();
        await tester.pump();
        expect(fixture.api.chatMessagesSent.map((call) => call.message), [
          'first',
          'second',
        ]);
        expect(
          _button(tester, 'chat-composer-send').loading,
          isTrue,
          reason: 'the second row is still on its way',
        );

        secondGate.complete();
        await tester.pump();
        await tester.pump();
        expect(
          _button(tester, 'chat-composer-send').loading,
          isFalse,
          reason: 'both rows have been delivered',
        );
        await tester.pumpAndSettle();
      },
    );
  });

  group('composer fallbacks and availability', () {
    testWidgets('manually typed image Markdown stays visible as raw source', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), _gif.markdown);
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();

      expect(find.text(_gif.markdown), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-preview-gif')), findsNothing);
    });

    testWidgets(
      'keeps an uncertain network failure on the row without resending',
      (tester) async {
        const failure = WriteException(WriteFailure.unreachable);
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          sendFailure: failure,
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();

        final field = find.byType(TextField);
        await tester.enterText(field, 'keep me visible');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();

        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.text('keep me visible'), findsOneWidget);
        expect(find.text('Failed to send: ${failure.message}'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
        expect(fixture.api.chatMessagesSent, hasLength(1));
      },
    );

    testWidgets('offers retry for a send that never reached the site', (
      tester,
    ) async {
      const failure = WriteException(WriteFailure.unreachable, notSent: true);
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendFailure: failure,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(_composerField(), 'send once back online');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();
      expect(find.text('Failed to send: ${failure.message}'), findsOneWidget);

      fixture.api.chatSendFailure = null;
      await tester.tap(find.widgetWithText(DButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(fixture.api.chatMessagesSent.map((m) => m.message), [
        'send once back online',
        'send once back online',
      ]);
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('Failed to send'), findsNothing);
    });

    testWidgets(
      'retry preserves a newer composer draft and disables repeated clicks',
      (tester) async {
        final fixture = await _fixture(
          pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
          sendFailure: const WriteException(
            WriteFailure.rateLimited,
            retryAfter: Duration.zero,
          ),
        );
        addTearDown(fixture.shell.dispose);
        await tester.pumpWidget(_TestView(shell: fixture.shell));
        await tester.pumpAndSettle();
        await tester.enterText(_composerField(), 'failed text');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
        await tester.pumpAndSettle();
        await tester.enterText(_composerField(), 'new draft');
        await tester.pump();
        final retry = tester.widget<DButton>(
          find.widgetWithText(DButton, 'Retry'),
        );
        final gate = Completer<void>();
        fixture.api.chatSendFailure = null;
        fixture.api.chatSendGate = gate;
        retry.onPressed!();
        retry.onPressed!();
        await tester.pump();
        expect(fixture.api.chatMessagesSent.map((m) => m.message), [
          'failed text',
          'failed text',
        ]);
        expect(_text(tester), 'new draft');
        expect(find.text('Retry'), findsNothing);
        gate.complete();
        await tester.pumpAndSettle();
        expect(_text(tester), 'new draft');
        expect(find.byType(ChatMessageTile), findsOneWidget);
      },
    );

    testWidgets('thread retry preserves a newer draft and reply target', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendFailure: const WriteException(
          WriteFailure.rateLimited,
          retryAfter: Duration.zero,
        ),
      );
      addTearDown(fixture.shell.dispose);
      fixture.shell.chatRecords.put(
        _site,
        const ChatThread(id: 31, channelId: 9, status: 'open', replyCount: 0),
      );
      const target = ChatThreadTarget(channelId: 9, threadId: 31);
      final send = fixture.shell.chat.sendMessageTo(
        _site,
        target,
        OutgoingChatMessage.text(
          'thread original',
          replyTo: const ChatReplyTo(
            id: 7,
            userId: 8,
            username: 'sam',
            excerpt: 'reply',
          ),
        ),
      )!;
      await tester.pump();
      expect(await send.settled, ChatSendResult.failed);
      await tester.pumpWidget(
        ShellScope(
          controller: fixture.shell,
          child: PluginUiScope.own(
            chatPluginId,
            MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: Column(
                  children: [
                    Expanded(
                      child: ChatMessageTile(
                        siteUrl: _site,
                        messageId: send.localId,
                        chained: false,
                      ),
                    ),
                    const ChatComposer(
                      siteUrl: _site,
                      channelId: 9,
                      threadId: 31,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), 'new thread draft');
      await tester.pump();
      final gate = Completer<void>();
      fixture.api.chatSendFailure = null;
      fixture.api.chatSendGate = gate;
      var shellNotifications = 0;
      void shellChanged() => shellNotifications++;
      fixture.shell.addListener(shellChanged);
      addTearDown(() => fixture.shell.removeListener(shellChanged));
      await tester.tap(find.widgetWithText(DButton, 'Retry'));
      await tester.pump();
      expect(_text(tester), 'new thread draft');
      expect(
        fixture.api.chatMessagesSent.map(
          (m) => [m.message, m.threadId, m.inReplyToId],
        ),
        [
          ['thread original', 31, 7],
          ['thread original', 31, 7],
        ],
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(_text(tester), 'new thread draft');
      expect(shellNotifications, 0);
    });

    testWidgets('rate-limited send displays a disabled retry during cooldown', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendFailure: const WriteException(
          WriteFailure.rateLimited,
          retryAfter: Duration(seconds: 30),
        ),
      );
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();
      await tester.enterText(_composerField(), 'wait for retry');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DButton>(
              find.widgetWithText(DButton, 'Retry after cooldown'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('wait for retry'), findsOneWidget);
      expect(fixture.api.chatMessagesSent, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      fixture.shell.dispose();
    });

    testWidgets('does not offer retry for a definitive refusal', (
      tester,
    ) async {
      const failure = WriteException(
        WriteFailure.validation,
        errors: ['That message is not allowed.'],
      );
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        sendFailure: failure,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'not allowed');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-composer-send')));
      await tester.pumpAndSettle();

      expect(find.text('Failed to send: ${failure.message}'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('replaces the composer when the channel is read-only', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        channelStatus: ChatChannelStatus.readOnly,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('chat-composer-read-only')),
        findsOneWidget,
      );
      expect(find.text('This chat is read-only.'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(fixture.api.chatMessagesSent, isEmpty);
    });

    testWidgets('offers Join until the reader follows the category channel', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        following: false,
        canJoin: true,
      );
      addTearDown(fixture.shell.dispose);
      fixture.shell.chat.retainComposerDraft(
        _site,
        const ChatChannelTarget(9),
        raw: 'Keep this draft',
        uploads: const [],
      );
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chat-composer-join')), findsOneWidget);
      expect(find.text('Join #design to start chatting'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.byKey(const ValueKey('chat-composer-join-button')));
      await tester.pumpAndSettle();

      expect(fixture.api.chatChannelFollowsUpdated, const [
        (channelId: 9, following: true),
      ]);
      expect(find.byKey(const ValueKey('chat-composer-join')), findsNothing);
      expect(_text(tester), 'Keep this draft');
      expect(fixture.api.chatMessagesSent, isEmpty);
    });

    testWidgets('keeps Join and explains a refused join', (tester) async {
      const failure = WriteException(WriteFailure.forbidden);
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        following: false,
        canJoin: true,
        followFailure: failure,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-composer-join-button')));
      await tester.pumpAndSettle();

      expect(fixture.api.chatChannelFollowsUpdated, const [
        (channelId: 9, following: true),
      ]);
      expect(find.text(failure.message), findsOneWidget);
      expect(_button(tester, 'chat-composer-join-button').onPressed, isNotNull);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('explains a category channel the reader cannot join', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
        following: false,
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(_TestView(shell: fixture.shell));
      await tester.pumpAndSettle();

      expect(find.text('You can’t join #design'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-composer-join-button')),
        findsNothing,
      );
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('shares the selection formatting menu with topics', (
      tester,
    ) async {
      final fixture = await _fixture(
        pages: {FakeDiscourseApi.chatMessagesKey(9): _emptyPage},
      );
      addTearDown(fixture.shell.dispose);
      await tester.pumpWidget(
        _TestView(shell: fixture.shell, platform: TargetPlatform.macOS),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Bold'), findsNothing);
      expect(find.byTooltip('Italic'), findsNothing);

      final field = tester.widget<TextField>(find.byType(TextField));
      field.controller!.value = const TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      field.focusNode!.requestFocus();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('composer-selection-toolbar')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Italic'));
      await tester.pump();

      expect(field.controller!.text, '*format* me');
    });
  });
}

final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const ChatMessagePage _emptyPage = (
  messages: [],
  canLoadMorePast: false,
  canLoadMoreFuture: false,
  targetMessageId: null,
);

ChatMessage _message(int id) => ChatMessage(
  id: id,
  channelId: 9,
  cooked: '<p>Message $id</p>',
  author: const ChatMessageAuthor(id: 2, username: 'sam'),
  createdAt: DateTime.utc(2026, 8, 11, 0, 0, id),
);

Future<({ShellController shell, FakeDiscourseApi api})> _fixture({
  required Map<String, ChatMessagePage> pages,
  SiteConfig config = const SiteConfig.unknown(),
  List<DiscourseInstance> additionalInstances = const [],
  Map<String, SiteConfig> fetchedSiteConfigs = const {},
  DiscourseUser? sessionUser,
  Completer<void>? sendGate,
  Completer<void>? editGate,
  WriteException? editFailure,
  WriteException? sendFailure,
  int? sentMessageId,
  SiteEmojiCatalog? emojiCatalog,
  ComposerUploadResult? composerUploadResult,
  ChatChannelStatus channelStatus = ChatChannelStatus.open,
  bool threadingEnabled = true,
  ChatChannelKind channelKind = ChatChannelKind.category,
  bool following = true,
  bool canJoin = false,
  WriteException? followFailure,

  CookingServicePort? cookingService,
}) async {
  final account =
      sessionUser ?? const DiscourseUser(id: 7, username: 'joffreyj');
  final api = FakeDiscourseApi(
    user: account,
    chatMessagesByKey: pages,
    chatSendGate: sendGate,
    chatEditGate: editGate,
    chatEditFailure: editFailure,
    chatSendFailure: sendFailure,
    chatSentMessageId: sentMessageId ?? 1,
    chatChannelFollowFailure: followFailure,
    composerUploadResult: composerUploadResult,
    emojiCatalogsBySite: {_site: ?emojiCatalog},
    siteConfigs: fetchedSiteConfigs,
  );
  final authenticator = FakeAuthenticator()..keys[_site] = 'key';
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      DiscourseInstance(
        url: _site,
        title: 'Chat',
        apiVersion: 4,
        config: config,
        user: account,
      ),
      ...additionalInstances,
    ]),
    api: api,
    authenticator: authenticator,
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    plugins: installedPlugins,

    cookingService: cookingService,
  );
  await shell.load();
  shell.chatRecords.put(
    _site,
    ChatChannel(
      id: 9,
      title: 'design',
      kind: channelKind,
      status: channelStatus,
      canJoin: canJoin,
      membership: ChatMembership(following: following),
      threadingEnabled: threadingEnabled,
    ),
  );
  shell.chatRecords.put(
    _site,
    const ChatChannel(
      id: 10,
      title: 'support',
      kind: ChatChannelKind.category,
      membership: ChatMembership(following: true),
    ),
  );
  shell.chatRecords.put(
    _site,
    const ChatThread(
      id: 44,
      channelId: 9,
      status: 'open',
      replyCount: 0,
      membership: ChatThreadMembership(threadId: 44),
    ),
  );
  return (shell: shell, api: api);
}

Finder _composerField() => find.descendant(
  of: find.byKey(const ValueKey('chat-composer')),
  matching: find.byType(TextField),
);

/// The upload region's plugin target, ahead of the composer's disabled one.
Finder _uploadDropTarget(Finder region) =>
    find.descendant(of: region, matching: find.byType(DropTarget)).first;

Future<void> _hoverReply(WidgetTester tester, int messageId) async {
  final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await pointer.addPointer(location: Offset.zero);
  try {
    final tile = find.byWidgetPredicate(
      (widget) => widget is ChatMessageTile && widget.messageId == messageId,
    );
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await pointer.moveTo(tester.getCenter(tile));
    await tester.pump();
    await pointer.moveBy(const Offset(1, 0));
    await tester.pump();
    if (find
        .descendant(of: tile, matching: find.byTooltip('Reply'))
        .evaluate()
        .isEmpty) {
      await tester.tap(
        find.descendant(
          of: tile,
          matching: find.byTooltip('More message actions'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reply'));
    } else {
      await tester.tap(
        find.descendant(of: tile, matching: find.byTooltip('Reply')),
      );
    }
  } finally {
    await pointer.removePointer();
  }
  await tester.pumpAndSettle();
}

const _firstComposerKey = ValueKey('first-chat-composer');
const _fullPageComposerKey = ValueKey('full-page-chat-composer');

Finder _composerFieldWithin(Key composerKey) => find.descendant(
  of: find.byKey(composerKey),
  matching: find.byType(TextField),
);

TextField _field(WidgetTester tester) => tester.widget(_composerField());

String _text(WidgetTester tester) => _field(tester).controller!.text;

String _textWithin(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

Future<void> _pressCommandE(WidgetTester tester) async {
  await _pressCommand(tester, LogicalKeyboardKey.keyE);
}

Future<void> _pressCommandL(WidgetTester tester) async {
  await _pressCommand(tester, LogicalKeyboardKey.keyL);
}

Future<void> _pressCommand(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
}

Future<void> _pressControl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

DButton _button(WidgetTester tester, String key) =>
    tester.widget(find.byKey(ValueKey(key)));

Future<void> _openGifPicker(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('chat-composer-add')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('chat-composer-gif')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('gif-picker-search')), findsOneWidget);
}

Future<void> _closeGifPicker(WidgetTester tester, [GifResult? result]) async {
  final search = find.byKey(const ValueKey('gif-picker-search'));
  Navigator.of(tester.element(search)).pop(result);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

final class _TestView extends StatelessWidget {
  const _TestView({
    required this.shell,
    this.dark = false,
    this.platform,
    this.theme,
    this.direction = TextDirection.ltr,
  });

  final ShellController shell;
  final bool dark;
  final TargetPlatform? platform;
  final ThemeData? theme;
  final TextDirection direction;

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      theme: (theme ?? (dark ? AppTheme.dark : AppTheme.light)).copyWith(
        platform: platform,
      ),
      builder: (context, child) => DToaster(
        child: AppTextScaleRegion(
          controller: shell.appSettings,
          child: nativeUiEvidenceBuilder(
            context,
            Directionality(textDirection: direction, child: child!),
          ),
        ),
      ),
      home: const Scaffold(body: ChatChannelView(channelId: 9)),
    );
    final ownedApp = PluginUiScope.own(chatPluginId, app);
    return ShellScope(controller: shell, child: ownedApp);
  }
}

/// Both chat panes mounted over one another, as the narrow two-panel
/// workspace keeps them, with only [visibleChannelId] on screen.
final class _StackedPanesView extends StatelessWidget {
  const _StackedPanesView({
    required this.shell,
    required this.visibleChannelId,
  });

  final ShellController shell;
  final int visibleChannelId;

  @override
  Widget build(BuildContext context) {
    Widget pane(int channelId) {
      final visible = channelId == visibleChannelId;
      return Positioned.fill(
        key: ValueKey('stacked-chat-pane-$channelId'),
        child: Offstage(
          offstage: !visible,
          child: TickerMode(
            enabled: visible,
            child: ExcludeFocus(
              excluding: !visible,
              child: ChatChannelView(channelId: channelId),
            ),
          ),
        ),
      );
    }

    final app = MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => DToaster(
        child: AppTextScaleRegion(controller: shell.appSettings, child: child!),
      ),
      home: Scaffold(body: Stack(children: [pane(9), pane(10)])),
    );
    return ShellScope(
      controller: shell,
      child: PluginUiScope.own(chatPluginId, app),
    );
  }
}

final class _ComposerView extends StatelessWidget {
  const _ComposerView({
    required this.shell,
    required this.channelId,
    this.pickFiles = pickComposerFiles,
    this.pickImages = pickComposerImages,
  });

  final ShellController shell;
  final int channelId;
  final ComposerFilePicker pickFiles;
  final ComposerImagePicker? pickImages;

  @override
  Widget build(BuildContext context) => ShellScope(
    controller: shell,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ChatComposer(
            siteUrl: _site,
            channelId: channelId,
            pickFiles: pickFiles,
            pickImages: pickImages,
          ),
        ),
      ),
    ),
  );
}

final class _RecordingImagePicker extends images.ImagePickerPlatform {
  List<images.XFile> files = [];
  images.MediaOptions? options;

  @override
  Future<List<images.XFile>> getMedia({
    required images.MediaOptions options,
  }) async {
    this.options = options;
    return files;
  }
}

final class _ComposerVisibilityView extends StatelessWidget {
  const _ComposerVisibilityView({
    required this.shell,
    required this.visible,
    this.threadId,
    this.editingMessage,
    this.onEditFinished,
    this.locale = const Locale('en'),
  });

  final ShellController shell;
  final bool visible;
  final int? threadId;
  final ChatMessage? editingMessage;
  final VoidCallback? onEditFinished;
  final Locale locale;

  @override
  Widget build(BuildContext context) => ShellScope(
    controller: shell,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: AppTheme.light,
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: visible
              ? ChatComposer(
                  siteUrl: _site,
                  channelId: 9,
                  threadId: threadId,
                  editingMessage: editingMessage,
                  onEditFinished: onEditFinished,
                )
              : const SizedBox.shrink(),
        ),
      ),
    ),
  );
}

final class _TwoComposerView extends StatelessWidget {
  const _TwoComposerView({required this.shell});

  final ShellController shell;

  @override
  Widget build(BuildContext context) => ShellScope(
    controller: shell,
    child: PluginUiScope.own(
      chatPluginId,
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: Row(
            children: [
              Expanded(
                child: ChatComposer(
                  key: _firstComposerKey,
                  siteUrl: _site,
                  channelId: 9,
                ),
              ),
              Expanded(
                child: ChatComposer(
                  key: _fullPageComposerKey,
                  siteUrl: _site,
                  channelId: 9,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

final class _RecordingCookingService implements CookingServicePort {
  _RecordingCookingService({this.html = '<p>Prepared</p>'});
  final String html;
  final requests = <CookingRequest>[];

  @override
  Future<bool> start() async => true;

  @override
  Future<CookingResult> cook(CookingRequest request) async {
    requests.add(request);
    return CookingResult(html: html).forRequest(request);
  }

  @override
  void invalidate() {}

  @override
  Future<void> dispose() async {}
  @override
  Future<CookingResult> cookTransient(
    CookingRequest request, {
    required Future<void> abortTrigger,
  }) => cook(request);
}
