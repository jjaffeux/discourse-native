import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/plugins/chat/chat_global_search.dart';
import 'package:discourse_native/src/plugins/chat/chat_inbox.dart';
import 'package:discourse_native/src/plugins/chat/chat_listing.dart';
import 'package:discourse_native/src/plugins/chat/chat_route.dart';
import 'package:discourse_native/src/plugins/chat/chat_services.dart';
import 'package:discourse_native/src/plugins/chat/chat_shell_service.dart';
import 'package:discourse_native/src/shell/composer/presentation.dart';
import 'package:discourse_native/src/shell/main_content.dart';
import 'package:discourse_native/src/shell/mobile_shell.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_sidebar_parity_test.dart' as sidebar_review;
import 'support/global_search_fixtures.dart';
import 'support/keyboard_test_harness.dart';
import 'support/load_test_fonts.dart';
import 'support/native_ui_evidence.dart';

void main() {
  setUpAll(() async {
    if (Platform.environment.containsKey('SIDEBAR_FILTER_REVIEW_DIR')) {
      await loadTestFonts();
    } else if (Platform.environment.containsKey('CHAT_SEARCH_CAPTURE_DIR')) {
      await (FontLoader('Lato')
            ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
          .load();
    }
  });

  for (final source in ['forum', 'channel', 'thread']) {
    testWidgets('$source contextual global search stays focused across sizes', (
      tester,
    ) async {
      final sizes = source == 'thread'
          ? const [(390.0, 1.0), (320.0, 2.0)]
          : const [(320.0, 1.0), (390.0, 1.0), (320.0, 2.0), (390.0, 2.0)];
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final wire = GlobalSearchFixtureApi();
      final shell = createGlobalSearchFixtureController(
        api: wire,
        mobileNavigationEnabled: true,
      );
      addTearDown(shell.dispose);
      await shell.load();
      await shell.pluginSession
          .require(chatControllerService)
          .loadChannels(globalSearchFixtureSite);
      if (source != 'forum') {
        shell.pushContent(
          ContentRoute(
            destination: ExtensionDestination(
              (source == 'thread'
                      ? ChatRoute.thread(channelId: 2, threadId: 77)
                      : ChatRoute.channel(2))
                  .routeId,
            ),
            title: 'Design chat',
            icon: DIcons.comment,
          ),
        );
      }
      final boundary = GlobalKey();
      final (initialWidth, initialScale) = sizes.first;
      tester.view.physicalSize = Size(initialWidth, 844);
      tester.platformDispatcher.textScaleFactorTestValue = initialScale;
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
      await _mount(tester, shell, boundary);
      final routeBefore = shell.currentContent;
      for (final (width, scale) in sizes) {
        tester.view.physicalSize = Size(width, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        await tester.pumpAndSettle();
        final requestStart = wire.requests.length;
        shell.globalSearch.setQuery('previous words category:support ');
        shell.toggleMobileSidebar();
        expect(shell.mobileNavigation.sidebarOpen, isTrue);
        await tester.pumpAndSettle();

        shell.pluginSession
            .require(chatShellService)
            .openGlobalSearch(globalSearchFixtureSite);
        await _finishSearch(tester);

        expect(shell.mobileNavigation.sidebarOpen, isFalse);
        expect(shell.currentContent?.isGlobalSearch, isTrue);
        expect(
          shell.mobileNavigation.previousLocation?.contentStack.last,
          same(routeBefore),
        );
        expect(find.byType(ForumSearch), findsOneWidget);
        expect(find.byKey(ForumSearch.panelKey), findsOneWidget);
        expect(find.text('Cancel'), findsNothing);
        final field = find.byType(DInputGroup);
        expect(
          tester.widget<DInputGroup>(field).variant,
          DInputGroupVariant.quiet,
        );
        expect(tester.widget<DInputGroup>(field).borderless, isFalse);
        final fieldBounds = tester.getRect(field);
        expect(fieldBounds.left, 16);
        expect(fieldBounds.top, greaterThanOrEqualTo(55));
        expect(fieldBounds.height, greaterThanOrEqualTo(36));
        expect(fieldBounds.right, closeTo(width - fieldBounds.left, .01));
        expect(
          find.byKey(const ValueKey('global-search-footer')),
          findsNothing,
        );
        expect(_editor(tester).focusNode.hasFocus, isTrue);
        expect(shell.globalSearch.scope, chatSearchScope);
        expect(shell.globalSearch.query, isEmpty);
        if (source == 'forum') {
          expect(shell.globalSearch.conditions, isEmpty);
          expect(
            find.byKey(const ValueKey('global-search-remove-scope')),
            findsOneWidget,
          );
        } else {
          expect(shell.globalSearch.conditions.single.filterId, 'chatChannel');
          expect(shell.globalSearch.conditions.single.text, '2');
          expect(
            find.textContaining('Design chat', findRichText: true),
            findsWidgets,
          );
        }
        final sheet = tester.getRect(find.byType(DSheetContent));
        expect(sheet.height, lessThan(844 - 47));
        expect(fieldBounds.top, greaterThan(sheet.top));
        expect(
          tester.getRect(find.byKey(ForumSearch.panelKey)).bottom,
          lessThanOrEqualTo(810),
        );

        await tester.enterText(find.byKey(ForumSearch.inputKey), 'search');
        await _finishSearch(tester);
        expect(
          find.textContaining(
            'ready for a keyboard review',
            findRichText: true,
          ),
          findsOneWidget,
        );
        final request = wire.requests
            .skip(requestStart)
            .lastWhere(
              (request) => request.uri.path == '/chat/api/search.json',
            );
        expect(request.uri.queryParameters['query'], 'search');
        expect(
          request.uri.queryParameters['channel_id'],
          source == 'forum' ? null : '2',
        );
        expect(request.uri.queryParameters, isNot(contains('thread_id')));
        if (source != 'thread') {
          await _capture(
            tester,
            boundary,
            width == 390 && scale == 1
                ? '$source-scoped-phone'
                : '$source-scoped-phone-${width.toInt()}-${scale.toInt()}x',
          );
        }

        // Insets change while the editor and its native keyboard connection stay.
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        tester.view.padding = const FakeViewPadding(top: 47);
        await tester.pump();
        await sendKeyboardFrame(tester);
        await _finishSearch(tester);
        expect(
          tester.getRect(find.byKey(ForumSearch.panelKey)).bottom,
          lessThanOrEqualTo(544),
        );
        expect(_editor(tester).focusNode.hasFocus, isTrue);
        expect(tester.takeException(), isNull, reason: '$width at ${scale}x');

        if (source == 'forum') {
          await tester.tap(
            find.byKey(const ValueKey('global-search-remove-scope')),
          );
          await _finishSearch(tester);
          expect(shell.globalSearch.scope, GlobalSearchScope.forum);
          expect(shell.globalSearch.query, 'search');
        } else {
          await tester.tap(find.byTooltip('Remove Channel condition'));
          await _finishSearch(tester);
          expect(shell.globalSearch.conditions, isEmpty);
          expect(shell.globalSearch.scope, chatSearchScope);
          expect(shell.globalSearch.query, 'search');
          expect(_editor(tester).focusNode.hasFocus, isTrue);
        }
        await sendKeyboardFrame(tester, inset: 0);
        tester.view.resetViewInsets();
        await _finishSearch(tester);
        final backdrop = tester.getRect(find.byType(DSheetContent));
        await tester.tapAt(Offset(backdrop.center.dx, backdrop.top - 4));
        await tester.pumpAndSettle();
        expect(find.byKey(ForumSearch.panelKey), findsNothing);
        expect(shell.currentContent, same(routeBefore));
        expect(tester.takeException(), isNull, reason: '$width at ${scale}x');
      }
    });
  }

  testWidgets('filter choices retain Chat section and return input focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shell = createGlobalSearchFixtureController();
    addTearDown(shell.dispose);
    await shell.load();
    await _mount(tester, shell, GlobalKey());
    shell.pluginSession
        .require(chatShellService)
        .openGlobalSearch(globalSearchFixtureSite);
    await _finishSearch(tester);
    await tester.enterText(
      find.byKey(ForumSearch.inputKey),
      'search chatThreads:',
    );
    await _finishSearch(tester);
    await tester.tap(find.text('Exclude thread replies'));
    await _finishSearch(tester);
    expect(shell.globalSearch.scope, chatSearchScope);
    expect(shell.globalSearch.conditions.single.filterId, 'chatThreads');
    expect(shell.globalSearch.conditions.single.text, 'exclude');
    expect(shell.globalSearch.wordsQuery.trim(), 'search');
    expect(_editor(tester).focusNode.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow phone keeps the editor and scope removal usable at 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = createGlobalSearchFixtureController();
      addTearDown(shell.dispose);
      await shell.load();
      await _mount(tester, shell, GlobalKey());
      shell.pluginSession
          .require(chatShellService)
          .openGlobalSearch(globalSearchFixtureSite);
      await _finishSearch(tester);
      final field = tester.getRect(find.byType(DInputGroup));
      expect(field.left, closeTo(320 - field.right, .01));
      expect(
        tester.getRect(find.byKey(ForumSearch.inputKey)).width,
        greaterThan(0),
      );
      await tester.tap(
        find.byKey(const ValueKey('global-search-remove-scope')),
      );
      await _finishSearch(tester);
      expect(shell.globalSearch.scope, GlobalSearchScope.forum);
      expect(_editor(tester).focusNode.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (width, scale) in [(320.0, 1.0), (390.0, 1.0), (320.0, 2.0)]) {
    testWidgets(
      'phone drawer filters in place at $width and ${scale}x',
      (tester) async {
        await prepareNativeUiEvidence(tester);
        tester.view.physicalSize = Size(width, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final shell = createGlobalSearchFixtureController(
          mobileNavigationEnabled: true,
        );
        addTearDown(shell.dispose);
        await shell.load();
        shell.pushContent(
          ContentRoute(
            destination: ExtensionDestination(ChatRoute.channel(2).routeId),
            title: 'Design chat',
            icon: DIcons.comment,
          ),
        );
        await tester.pumpWidget(
          ShellScope(
            controller: shell,
            child: MaterialApp(
              theme: AppTheme.light.copyWith(platform: defaultTargetPlatform),
              home: const Scaffold(
                body: SafeArea(
                  child: ComposerPresentationHost(
                    child: MobileForumRoot(content: _SearchVisitContent()),
                  ),
                ),
              ),
            ),
          ),
        );
        await _finishSearch(tester);
        await tester.tap(find.byKey(const ValueKey('mobile-menu-button')));
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.sidebarOpen, isTrue);
        expect(find.byKey(const ValueKey('chat-search-entry')), findsOneWidget);
        final route = shell.currentContent;
        final fieldRect = tester.getRect(
          find.byKey(const ValueKey('chat-search-entry')),
        );
        final sidebarRect = tester.getRect(find.byType(DSidebar).last);
        expect(fieldRect.left - sidebarRect.left, 10);
        final sort = tester.getRect(
          find.byKey(const ValueKey('chat-inbox-sort-filter')),
        );
        expect(sidebarRect.right - sort.right, 10);
        expect(sort.center.dy, fieldRect.center.dy);
        expect(fieldRect.height, 36 + (16 * scale - 16) * 1.5);
        final field = find.byKey(const ValueKey('chat-search-entry'));
        await tester.tap(field);
        await tester.enterText(field, '  Design  ');
        await tester.pumpAndSettle();
        expect(shell.mobileNavigation.sidebarOpen, isTrue);
        expect(shell.currentContent, same(route));
        expect(find.byKey(ForumSearch.panelKey), findsNothing);
        expect(
          shell.pluginSession
              .require(chatControllerService)
              .inboxFilters
              .sidebarQueryFor(globalSearchFixtureSite),
          '  Design  ',
        );
        final editor = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(editor.focusNode.hasFocus, isTrue);
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        expect(editor.controller.text, isEmpty);
        expect(editor.focusNode.hasFocus, isTrue);
        await tester.enterText(field, 'missing-local-chat');
        await tester.pumpAndSettle();
        expect(
          find.text('None of your chats match “missing-local-chat”'),
          findsOneWidget,
        );
        await sidebar_review.capture(
          tester,
          'chat-search-phone-${defaultTargetPlatform.name}-${width.toInt()}-${scale.toInt()}x',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(editor.controller.text, isEmpty);
        expect(editor.focusNode.hasFocus, isTrue);
        expect(shell.mobileNavigation.sidebarOpen, isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('search entry retires with the site and disconnected account', (
    tester,
  ) async {
    final shell = createGlobalSearchFixtureController();
    addTearDown(shell.dispose);
    await shell.load();
    await _mount(tester, shell, GlobalKey());
    final chat = shell.pluginSession.require(chatShellService);
    expect(find.byKey(const ValueKey('chat-search-entry')), findsOneWidget);
    shell.selectInstance(1);
    await _finishSearch(tester);
    expect(find.byKey(const ValueKey('chat-search-entry')), findsNothing);
    // Without its field, the order switch stands where the field stood.
    expect(
      tester.getTopLeft(find.byType(ChatInboxFilterBar)).dy,
      tester.getTopLeft(find.byType(ChatSidebarInboxHeader)).dy + 10,
    );
    chat.openGlobalSearch(globalSearchFixtureSite);
    await tester.pumpAndSettle();
    expect(find.byKey(ForumSearch.panelKey), findsNothing);
    shell.selectInstance(0);
    await _finishSearch(tester);
    expect(find.byKey(const ValueKey('chat-search-entry')), findsOneWidget);
    expect(await shell.disconnectInstance(globalSearchFixtureSite), isTrue);
    await _finishSearch(tester);
    expect(find.byKey(const ValueKey('chat-search-entry')), findsNothing);
    expect(
      tester.getTopLeft(find.byType(ChatInboxFilterBar)).dy,
      tester.getTopLeft(find.byType(ChatSidebarInboxHeader)).dy + 10,
    );
    chat.openGlobalSearch(globalSearchFixtureSite);
    await tester.pumpAndSettle();
    expect(find.byKey(ForumSearch.panelKey), findsNothing);
  });
}

EditableText _editor(WidgetTester tester) => tester.widget<EditableText>(
  find.descendant(
    of: find.byKey(ForumSearch.inputKey),
    matching: find.byType(EditableText),
  ),
);

class _SearchVisitContent extends StatelessWidget {
  const _SearchVisitContent();

  @override
  Widget build(BuildContext context) => ShellSelector<bool>(
    select: (shell) => shell.currentContent?.isGlobalSearch == true,
    builder: (context, searchOpen, _) => searchOpen
        ? const MainContent(layout: ShellLayout.compact)
        : const SizedBox.expand(),
  );
}

Future<void> _mount(
  WidgetTester tester,
  ShellController shell,
  GlobalKey key,
) async {
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light.copyWith(
            platform: TargetPlatform.iOS,
            textTheme: AppTheme.light.textTheme.apply(fontFamily: 'Lato'),
          ),
          home: Scaffold(
            body: SafeArea(
              child: ShellSelector<bool>(
                select: (shell) => shell.currentContent?.isGlobalSearch == true,
                builder: (context, searchOpen, _) => Column(
                  children: [
                    Offstage(
                      offstage: searchOpen,
                      child: Column(
                        children: [
                          const ForumSearch(fullScreen: true),
                          PluginUiScope.own(
                            chatPluginId,
                            const ChatSidebarInboxHeader(
                              siteUrl: globalSearchFixtureSite,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (searchOpen) const Expanded(child: ForumSearch.page()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _finishSearch(tester);
}

Future<void> _finishSearch(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['CHAT_SEARCH_CAPTURE_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
