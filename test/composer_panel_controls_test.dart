import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/data/discourse_api_contracts.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/composer_placement.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/found_group.dart';
import 'package:discourse_native/src/models/found_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugins/local_dates/local_date_composer.dart';
import 'package:discourse_native/src/plugins/local_dates/local_date_environment.dart';
import 'package:discourse_native/src/plugins/local_dates/local_dates_module.dart';
import 'package:discourse_native/src/plugins/local_dates/local_dates_settings.dart';
import 'package:discourse_native/src/shell/avatar_image.dart';
import 'package:discourse_native/src/shell/composer/autocomplete.dart';
import 'package:discourse_native/src/shell/composer/components/link.dart';
import 'package:discourse_native/src/shell/composer/components/link_pill.dart';
import 'package:discourse_native/src/shell/composer/components/list_policy.dart';
import 'package:discourse_native/src/shell/composer/components/table.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/markdown_highlight.dart';
import 'package:discourse_native/src/shell/composer/panel.dart';
import 'package:discourse_native/src/shell/composer/triggers.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/button_surface.dart';
import 'support/fakes.dart';
import 'support/finders.dart';
import 'support/media_pipeline.dart';

void main() {
  setUpAll(() async {
    LocalDateEnvironment.instance.ensureDatabase();
    LocalDateEnvironment.instance.setDeviceTimezone('Etc/UTC');
    await initializeDateFormatting('en');
    if (Platform.environment['COMPOSER_TOOLBAR_CAPTURE_DIR'] != null) {
      for (final (family, path) in [
        ('Lato', 'assets/fonts/Lato-Regular.ttf'),
        ('Open Sans', 'assets/fonts/OpenSans.ttf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(path))).load();
      }
    }
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('editor layout and controls', () {
    for (final width in [340.0, 900.0]) {
      testWidgets(
        'compact taxonomy errors fit above desktop controls at width $width',
        (tester) async {
          final composer = ComposerController(
            const CategoryEditComposerTarget(
              privateMessageTopic: false,
              siteUrl: 'https://meta.discourse.org',
              topicId: 7,
              slug: 'a-topic',
              topicTitle: 'A topic',
            ),
          );
          final shell = await _shell();
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: Size(width, 650),
            height: 190,
          );
          expect(tester.takeException(), isNull);
          composer.failed(
            const WriteException(
              WriteFailure.validation,
              errors: ['Please review this change.'],
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Please review this change.'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('composer-submit')).hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'expanded errors stay above the mobile toolbar and keyboard at scale $scale',
        (tester) async {
          const message =
              'La publication doit inclure au moins un de ces mots :\n'
              '#leave, #sick, #family-reasons, #chitchat, #work, '
              '#public-holiday, #authorized-absence, #parental-leave, '
              '#special-leave(AU), #chit-chat, #sabbatical';
          final composer = ComposerController(_replyTarget);
          composer.text.text = 'My reply with #chitchat';
          final shell = await _shell();
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          tester.view.viewInsets = FakeViewPadding(
            bottom: 330 * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: const Size(390, 800),
            height: 800,
            textScaler: TextScaler.linear(scale),
            resizeToAvoidBottomInset: false,
            theme: Platform.environment['COMPOSER_TOOLBAR_CAPTURE_DIR'] == null
                ? null
                : AppTheme.forBrightness(
                    Brightness.dark,
                    fontFamily: 'Open Sans',
                  ),
          );
          composer.focus.requestFocus();
          composer.failed(
            const WriteException(WriteFailure.validation, errors: [message]),
          );
          await tester.pumpAndSettle();
          await _toolbarPixels(tester, name: 'expanded-error-$scale');

          final actions = tester.getRect(find.byType(DComposerActionBar));
          final closeBounds = tester.getRect(
            find.byKey(const ValueKey('composer-close')),
          );
          final submitBounds = tester.getRect(
            find.byKey(const ValueKey('composer-submit')),
          );
          expect(actions.contains(closeBounds.center), isTrue);
          expect(actions.contains(submitBounds.center), isTrue);
          expect(closeBounds.height, submitBounds.height);
          expect(closeBounds.center.dy, submitBounds.center.dy);
          expect(submitBounds.bottom, lessThan(470));

          expect(find.text("Couldn't complete this action"), findsOneWidget);
          expect(find.text(message), findsOneWidget);
          final alert = find.byKey(const ValueKey('composer-error-viewport'));
          final toolbar = find.byKey(const ValueKey('composer-toolbar-scroll'));
          expect(
            tester.getRect(alert).bottom,
            lessThan(tester.getRect(toolbar).top),
          );
          expect(tester.getRect(toolbar).bottom, lessThanOrEqualTo(470));
          expect(composer.focus.hasFocus, isTrue);
          expect(composer.raw, 'My reply with #chitchat');
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }

    for (final (name, target) in [
      ('reply', _replyTarget),
      ('topic', _newTopicTarget),
      ('message', _privateMessageTarget),
    ]) {
      testWidgets(
        'small-phone $name keeps errors and toolbar reachable at both scales',
        (tester) async {
          final shell = await _shell();
          addTearDown(shell.dispose);
          tester.view.viewInsets = FakeViewPadding(
            bottom: 300 * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
          for (final scale in [1.0, 2.0]) {
            final composer = ComposerController(target);
            composer.text.text = 'A draft that must remain editable';
            addTearDown(composer.dispose);
            await _pumpPanel(
              tester,
              shell,
              composer,
              size: const Size(320, 640),
              height: 640,
              textScaler: TextScaler.linear(scale),
              resizeToAvoidBottomInset: false,
            );
            final message = List.filled(
              20,
              'Please review this post.',
            ).join('\n');
            composer.failed(
              WriteException(WriteFailure.validation, errors: [message]),
            );
            await tester.pumpAndSettle();
            final alert = tester.getRect(
              find.byKey(const ValueKey('composer-error-viewport')),
            );
            final toolbar = tester.getRect(
              find.byKey(const ValueKey('composer-toolbar-scroll')),
            );
            expect(alert.top, greaterThanOrEqualTo(0));
            expect(alert.bottom, lessThan(toolbar.top));
            expect(toolbar.bottom, lessThanOrEqualTo(340));
            final scrollable = find.descendant(
              of: find.byKey(const ValueKey('composer-error-viewport')),
              matching: find.byType(Scrollable),
            );
            final position = tester.state<ScrollableState>(scrollable).position;
            expect(position.maxScrollExtent, greaterThan(0));
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
            expect(find.text('Show less').hitTestable(), findsOneWidget);
            expect(composer.raw, 'A draft that must remain editable');
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }

    testWidgets(
      'collapsed errors reopen for a new failure and keep the full server message reachable',
      (tester) async {
        final message = List.filled(
          24,
          'A long server validation explanation.',
        ).join('\n');
        final composer = ComposerController(_replyTarget);
        composer.text.text = 'Keep this draft';
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(tester, shell, composer);
        composer.failed(
          WriteException(WriteFailure.validation, errors: [message]),
        );
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        final scrollable = find.descendant(
          of: find.byKey(const ValueKey('composer-error-viewport')),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show less'));
        await tester.pumpAndSettle();
        expect(find.text(message), findsNothing);
        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        tester
            .state<ScrollableState>(scrollable)
            .position
            .jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show less'));
        await tester.pumpAndSettle();
        composer.failed(
          WriteException(WriteFailure.validation, errors: [message]),
        );
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(composer.raw, 'Keep this draft');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('composer notices retain their existing presentation', (
      tester,
    ) async {
      final composer = ComposerController(_replyTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);
      composer.showNotice('Your draft is still available.');
      await tester.pumpAndSettle();
      expect(find.text('Your draft is still available.'), findsOneWidget);
      expect(find.byType(DAlert), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final dark in [false, true]) {
      testWidgets(
        'desktop toolbar paints button shadows outside their targets: $dark flat',
        (tester) async {
          final shadowsDisabled = debugDisableShadows;
          debugDisableShadows = false;
          try {
            final composer = ComposerController(_newTopicTarget);
            final shell = await _shell();
            addTearDown(composer.dispose);
            addTearDown(shell.dispose);
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            addTearDown(mouse.removePointer);
            await mouse.addPointer(location: Offset.zero);
            for (final width in [900.0, 340.0]) {
              await _pumpPanel(
                tester,
                shell,
                composer,
                size: Size(width, 650),
                theme: dark ? AppTheme.dark : AppTheme.light,
              );
              final toolbar = find.byKey(
                const ValueKey('composer-toolbar-scroll'),
              );
              final position = tester
                  .state<ScrollableState>(
                    find.descendant(
                      of: toolbar,
                      matching: find.byType(Scrollable),
                    ),
                  )
                  .position;
              for (final key in ['composer-mention', 'composer-insert']) {
                position.jumpTo(
                  key == 'composer-mention' ? 0 : position.maxScrollExtent,
                );
                await mouse.moveTo(Offset.zero);
                await tester.pumpAndSettle();
                final button = find.byKey(ValueKey(key));
                final bounds = tester.getRect(button);
                final before = await _toolbarPixels(tester);
                await mouse.moveTo(bounds.center);
                await tester.pumpAndSettle();
                final after = await _toolbarPixels(
                  tester,
                  name: '${dark ? 'dark' : 'light'}-flat-$width-$key',
                );
                const edge = 2.0;
                for (final point in [
                  bounds.topCenter - const Offset(0, edge),
                  bounds.bottomCenter + const Offset(0, edge + 1),
                  Offset(
                    key == 'composer-mention'
                        ? bounds.left - edge
                        : bounds.right + edge,
                    bounds.center.dy,
                  ),
                ]) {
                  final offset =
                      (point.dy.floor() * width.toInt() + point.dx.floor()) * 4;
                  final darkened = [
                    for (var c = 0; c < 3; c++)
                      before.getUint8(offset + c) - after.getUint8(offset + c),
                  ].reduce((a, b) => a + b);
                  expect(
                    darkened,
                    0,
                    reason: 'Flat hover fills stay inside the button at $point',
                  );
                }
                final source = composer.raw;
                await tester.tapAt(bounds.bottomCenter + const Offset(0, 3));
                await tester.pumpAndSettle();
                expect(composer.raw, source);
                expect(find.byType(DDropdownMenuContent), findsNothing);
                expect(tester.getRect(button), bounds);
              }
              expect(tester.takeException(), isNull);
            }
          } finally {
            debugDisableShadows = shadowsDisabled;
          }
        },
      );
    }

    for (final dark in [false, true]) {
      testWidgets(
        'mobile toolbar chips keep their size through hover and press (dark: $dark)',
        (tester) async {
          final composer = ComposerController(
            _newTopicTarget,
            imageUploader:
                (file, {required onProgress, required abortTrigger}) async =>
                    throw StateError('The picker is not invoked by this test.'),
          );
          final shell = await _shell();
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: const Size(390, 800),
            height: 800,
            theme: dark ? AppTheme.dark : AppTheme.light,
          );
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: Offset.zero);
          for (final key in [
            'composer-mention',
            'composer-code-block',
            'composer-upload',
            'composer-emoji-picker',
            'composer-insert',
          ]) {
            final button = find.byKey(ValueKey(key));
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            final icon = find.descendant(
              of: button,
              matching: find.byType(DIcon),
            );
            final tokens = DTokens.of(tester.element(button));
            Color foreground() => IconTheme.of(tester.element(icon)).color!;
            final resting = foreground();
            final bounds = tester.getRect(button);
            expect(resting, tokens.mutedControlForeground);
            expect(
              buttonSurface(tester, of: button).color,
              isNot(Colors.transparent),
            );
            await mouse.moveTo(bounds.center);
            await tester.pumpAndSettle();
            expect(foreground(), resting);
            expect(
              buttonSurface(tester, of: button).color,
              isNot(Colors.transparent),
            );
            await mouse.down(bounds.center);
            await tester.pumpAndSettle();
            expect(foreground(), resting);
            expect(
              buttonSurface(tester, of: button).color,
              isNot(Colors.transparent),
            );
            expect(tester.getRect(button), bounds);
            await mouse.cancel();
            await mouse.moveTo(Offset.zero);
            await tester.pumpAndSettle();
            expect(foreground(), resting);
            expect(
              buttonSurface(tester, of: button).color,
              isNot(Colors.transparent),
            );
          }
          expect(tester.takeException(), isNull);
        },
        variant: const TargetPlatformVariant({
          TargetPlatform.iOS,
          TargetPlatform.android,
        }),
      );
    }

    testWidgets(
      'mobile toolbar triggers stay pill shaped while their menus are open',
      (tester) async {
        final composer = ComposerController(
          _newTopicTarget,
          imageUploader:
              (file, {required onProgress, required abortTrigger}) async =>
                  throw StateError('The picker is not invoked by this test.'),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 800),
          height: 800,
        );
        for (final (key, item) in [
          ('composer-insert', 'Table'),
          ('composer-upload', 'Photo Library'),
        ]) {
          final button = find.byKey(ValueKey(key));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(find.text(item), findsOneWidget);
          if (key == 'composer-insert') {
            final sheet = find.ancestor(
              of: find.text(item).hitTestable(),
              matching: find.byType(DSheetContent),
            );
            expect(sheet, findsOneWidget);
            expect(
              tester.widget<DSheetContent>(sheet).variant,
              DSheetVariant.adaptiveMenu,
            );
            for (final (label, icon) in const [
              ('Table', DIcons.table),
              ('Details', DIcons.angleRight),
            ]) {
              expect(
                find.descendant(
                  of: find.widgetWithText(DDropdownMenuItem, label),
                  matching: find.dIcon(icon),
                ),
                findsOneWidget,
              );
            }
          }
          expect(tester.widget<DButton>(button).expanded, isTrue);
          expect(tester.widget<DButton>(button).variant, DButtonVariant.quiet);
          expect(
            buttonSurface(tester, of: button).color,
            isNot(Colors.transparent),
          );
          await tester.tapAt(const Offset(12, 12));
          await tester.pumpAndSettle();
          expect(find.text(item), findsNothing);
          expect(tester.widget<DButton>(button).expanded, isFalse);
          expect(
            buttonSurface(tester, of: button).color,
            isNot(Colors.transparent),
          );
        }
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'mobile mention button opens a user and group search sheet',
      (tester) async {
        final queries = <String>[];
        final composer = ComposerController(
          _replyTarget,
          search: (
            users: (query) async {
              queries.add(query);
              return query.isEmpty
                  ? const []
                  : const [
                      ComposerSuggestion(
                        kind: ComposerTriggerKind.mention,
                        value: 'staff',
                        label: 'staff',
                        detail: 'Staff group',
                        art: ArtIcon(null, fallback: DIcons.users),
                      ),
                      ComposerSuggestion(
                        kind: ComposerTriggerKind.mention,
                        value: 'stan',
                        label: 'stan',
                        detail: 'Stan User',
                        art: ArtAvatar(null),
                      ),
                    ];
            },
            hashtags: (_) async => const [],
            emojis: (_) async => const [],
          ),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        tester.view.viewInsets = FakeViewPadding(
          bottom: 330 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 800),
          height: 800,
        );
        final button = find.byKey(const ValueKey('composer-mention'));
        await Scrollable.ensureVisible(tester.element(button), alignment: .5);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(composer.raw, '@');
        final search = find.byType(DCommandInput<ComposerSuggestion>);
        expect(
          tester
              .widget<DCommandInput<ComposerSuggestion>>(search)
              .focusNode!
              .hasFocus,
          isTrue,
        );
        expect(find.text('Type to search users and groups'), findsOneWidget);
        expect(
          find.ancestor(of: search, matching: find.byType(DSheetContent)),
          findsOneWidget,
        );
        expect(queries, ['']);
        expect(
          tester.getRect(find.byType(DCommand<ComposerSuggestion>)).bottom,
          lessThanOrEqualTo(470),
        );
        await tester.enterText(
          find.descendant(of: search, matching: find.byType(EditableText)),
          'st',
        );
        await tester.pumpAndSettle();
        expect(find.text('Staff group'), findsOneWidget);
        expect(find.text('Stan User'), findsOneWidget);
        await tester.tap(find.text('staff'));
        await tester.pumpAndSettle();
        expect(composer.text.text, '@staff ');
        expect(composer.focus.hasFocus, isTrue);
        expect(find.text('Type to search users and groups'), findsNothing);

        await tester.tap(button);
        await tester.pumpAndSettle();
        final filter = find.descendant(
          of: search,
          matching: find.byType(EditableText),
        );
        await tester.enterText(filter, 'st');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(composer.text.text, '@staff @stan ');
        expect(composer.focus.hasFocus, isTrue);

        await tester.tap(button);
        await tester.pumpAndSettle();
        // The picker searches free-form names; a space stays in its query
        // and the draft keeps only the bare @ until a result is chosen.
        await tester.enterText(filter, 'literal ');
        await tester.pumpAndSettle();
        expect(search, findsOneWidget);
        expect(tester.widget<EditableText>(filter).controller.text, 'literal ');
        expect(tester.widget<EditableText>(filter).focusNode.hasFocus, isTrue);
        expect(queries.last, 'literal ');
        expect(composer.text.text, '@staff @stan @');
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'mobile mention sheet keeps its bounds through loading and filtering',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final requests = <(String, Completer<List<ComposerSuggestion>>)>[];
        final composer = ComposerController(
          _newTopicTarget,
          search: (
            users: (query) {
              final response = Completer<List<ComposerSuggestion>>();
              requests.add((query, response));
              return response.future;
            },
            hashtags: (_) async => const [],
            emojis: (_) async => const [],
          ),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        tester.view.viewInsets = FakeViewPadding(
          bottom: 330 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        const prefix = '- [ ] test\n  - [ ] bar\n  - [ ] ba\n\n';
        composer.text.value = const TextEditingValue(
          text: prefix,
          selection: TextSelection.collapsed(offset: prefix.length),
        );
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 800),
          height: 800,
        );
        final mention = find.byKey(const ValueKey('composer-mention'));
        await Scrollable.ensureVisible(tester.element(mention), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(mention);
        await tester.pump();
        await tester.pump(ComposerAutocomplete.debounce);
        await tester.pump();
        await tester.pump();

        final menu = find.byType(DSheetContent);
        final input = find.descendant(
          of: find.byType(DCommandInput<ComposerSuggestion>),
          matching: find.byType(EditableText),
        );
        expect(menu, findsOneWidget);
        final loadingBounds = tester.getRect(menu);
        expect(find.byType(DSkeletonRegion), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is DSkeleton && widget.shape == BoxShape.circle,
          ),
          findsWidgets,
        );
        expect(find.byType(DSpinner), findsNothing);
        expect(loadingBounds.width, greaterThan(360));
        expect(loadingBounds.top, closeTo(8, 1));
        final sameBounds = rectMoreOrLessEquals(loadingBounds, epsilon: .01);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(requests.single.$1, '');

        final people = [
          for (final name in [
            'sam',
            'sally',
            'alex',
            'joe',
            'nat',
            'gabe',
            'mark',
          ])
            ComposerSuggestion(
              kind: ComposerTriggerKind.mention,
              value: name,
              label: name,
            ),
        ];
        requests.last.$2.complete(people);
        await tester.pumpAndSettle();
        expect(tester.getRect(menu), sameBounds);
        expect(find.byType(DSkeletonRegion), findsNothing);

        await tester.enterText(input, 'sam');
        await tester.pump(ComposerAutocomplete.debounce);
        expect(tester.getRect(menu), sameBounds);
        expect(tester.widget<EditableText>(input).controller.text, 'sam');
        expect(
          tester.getRect(input).intersect(loadingBounds),
          tester.getRect(input),
        );
        expect(composer.raw, '$prefix@');
        expect(requests.last.$1, 'sam');
        requests.last.$2.complete([people.first]);
        await tester.pumpAndSettle();
        expect(tester.getRect(menu), sameBounds);

        // Delete the filter back to the bare @ while the sheet owns focus.
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(selection: TextSelection.collapsed(offset: 0)),
        );
        await tester.pump(ComposerAutocomplete.debounce);
        expect(composer.raw, '$prefix@');
        expect(requests.last.$1, '');
        expect(tester.getRect(menu), sameBounds);
        requests.last.$2.complete(people);
        await tester.pumpAndSettle();
        expect(tester.getRect(menu), sameBounds);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);

        await tester.enterText(input, 'missing');
        await tester.pump(ComposerAutocomplete.debounce);
        requests.last.$2.complete(const []);
        await tester.pumpAndSettle();
        expect(tester.getRect(menu), sameBounds);
        expect(find.text('No users or groups found.'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(composer.raw, '$prefix@');
        expect(composer.focus.hasFocus, isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('topic scrollbar aligns with the title separator endpoint', (
      tester,
    ) async {
      await _withTargetPlatform(TargetPlatform.macOS, () async {
        final composer = ComposerController(_newTopicTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        composer.text.value = TextEditingValue(
          text: List.generate(80, (i) => 'Paragraph $i').join('\n\n'),
          selection: const TextSelection.collapsed(offset: 0),
        );

        for (final width in [900.0, 450.0]) {
          await _pumpPanel(tester, shell, composer, size: Size(width, 650));
          final separator = find.byWidgetPredicate(
            (widget) => widget is DSeparator && widget.endIndent == 16,
          );
          final separatorEnd =
              tester.getRect(separator).right -
              tester.widget<DSeparator>(separator).endIndent;
          final scrollbar = find.descendant(
            of: find.byType(ComposerEditor),
            matching: find.byWidgetPredicate(
              (widget) => widget is RawScrollbar,
            ),
          );
          expect(scrollbar, findsOneWidget);
          final bounds = tester.getRect(scrollbar);
          final bar = tester.widget<RawScrollbar>(scrollbar);
          final thumbRight = bounds.right - bar.crossAxisMargin;
          expect(thumbRight, closeTo(separatorEnd, 0.001));

          final editable = find.byWidgetPredicate(
            (widget) =>
                widget is EditableText && widget.controller == composer.text,
          );
          final render = tester
              .state<EditableTextState>(editable)
              .renderEditable;
          final contentRight = render
              .localToGlobal(Offset(render.size.width, 0))
              .dx;
          expect(
            thumbRight - bar.thickness! - contentRight,
            greaterThanOrEqualTo(2),
          );

          bar.controller!.jumpTo(0);
          await tester.pump();
          await tester.dragFrom(
            Offset(thumbRight - bar.thickness! / 2, bounds.top + 8),
            const Offset(0, 100),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          expect(bar.controller!.offset, greaterThan(0));
          expect(tester.takeException(), isNull);
        }
      });
    });

    testWidgets(
      'formatting toolbar applies a mark and returns focus to the live editor',
      (tester) async {
        final composer = ComposerController(_newTopicTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        composer.text.value = const TextEditingValue(
          text: 'One word',
          selection: TextSelection(baseOffset: 4, extentOffset: 8),
        );
        await _pumpPanel(tester, shell, composer);
        composer.titleFocus.requestFocus();
        await tester.pump();
        expect(composer.titleFocus.hasPrimaryFocus, isTrue);
        await tester.tap(find.byKey(const ValueKey('composer-format-italic')));
        await tester.pumpAndSettle();
        expect(composer.raw, 'One *word*');
        expect(composer.focus.hasFocus, isTrue);
        expect(
          composer.text.selection,
          const TextSelection(baseOffset: 5, extentOffset: 9),
        );
      },
    );

    testWidgets(
      'mobile keyboard toolbar formats selections without a selection popover',
      (tester) async {
        final composer = ComposerController(_replyTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        tester.view.physicalSize =
            const Size(340, 720) * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        tester.view.viewInsets = FakeViewPadding(
          bottom: 250 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await _pumpPanel(tester, shell, composer, size: const Size(340, 720));

        void expectFormattingAvailable() {
          expect(
            find.byKey(const ValueKey('composer-formatting')),
            findsOneWidget,
          );
          for (final label in [
            'Bold',
            'Italic',
            'Inline code',
            'Link',
            'Underline',
            'Strikethrough',
            'Clear formatting',
          ]) {
            expect(find.byTooltip(label), findsOneWidget);
          }
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('composer-toolbar-scroll')),
              matching: find.byType(DSeparator),
            ),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('composer-emoji-picker')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('composer-insert')), findsOneWidget);
        }

        expectFormattingAvailable();
        expect(find.byTooltip('More formatting'), findsNothing);
        const original = TextEditingValue(
          text: 'format me',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        );
        composer.text.value = original;
        composer.focus.requestFocus();
        await tester.pumpAndSettle();
        final toolbar = find.byKey(const ValueKey('composer-toolbar-scroll'));
        expect(tester.getRect(toolbar).bottom, lessThanOrEqualTo(470));
        expect(
          find.byKey(const ValueKey('composer-selection-toolbar')),
          findsNothing,
        );
        expect(find.byTooltip('Color'), findsNothing);

        Future<void> tapTool(String label) async {
          final tool = find.descendant(
            of: toolbar,
            matching: find.byTooltip(label),
          );
          await Scrollable.ensureVisible(tester.element(tool), alignment: .5);
          await tester.pumpAndSettle();
          await tester.tap(tool);
          await tester.pumpAndSettle();
        }

        for (final (label, formatted) in [
          ('Bold', '**format** me'),
          ('Italic', '*format* me'),
          ('Inline code', '`format` me'),
          ('Underline', '<ins>format</ins> me'),
          ('Strikethrough', '~~format~~ me'),
        ]) {
          composer.text.value = original;
          await tester.pumpAndSettle();
          await tapTool(label);
          expect(composer.raw, formatted);
          expect(composer.text.selection.textInside(composer.raw), 'format');
          expect(composer.focus.hasFocus, isTrue);
          final toggle = tester.widget<DToggle>(
            find.byWidgetPredicate(
              (widget) => widget is DToggle && widget.semanticLabel == label,
            ),
          );
          expect(toggle.pressed, isTrue);
          await tapTool(label);
          expect(composer.raw, original.text);
          await tapTool(label);
          await tapTool('Clear formatting');
          expect(composer.raw, original.text);
          expect(composer.history.undo(), isTrue);
          expect(composer.raw, formatted);
        }

        for (final (label, tag) in [
          ('Superscript', 'sup'),
          ('Subscript', 'sub'),
          ('Keyboard key', 'kbd'),
        ]) {
          composer.text.value = original;
          await tester.pumpAndSettle();
          await tapTool('More formatting');
          expect(composer.focus.hasFocus, isTrue);
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(composer.raw, '<$tag>format</$tag> me');
          expect(composer.text.selection.textInside(composer.raw), 'format');
          expect(composer.focus.hasFocus, isTrue);
        }
        composer.text.value = original;
        await tester.pumpAndSettle();
        await tapTool('Link');
        expect(
          tester
              .widget<DInput>(
                find.byKey(const ValueKey('composer-link-anchor')),
              )
              .controller!
              .text,
          'format',
        );
        await tester.enterText(
          find.byKey(const ValueKey('composer-link-url')),
          'https://example.org',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('composer-link-insert')));
        await tester.pumpAndSettle();
        expect(composer.raw, '[format](https://example.org) me');
        expectFormattingAvailable();
        composer.text.value = const TextEditingValue(
          text: 'hello',
          selection: TextSelection.collapsed(offset: 5),
        );
        await tester.pumpAndSettle();
        expectFormattingAvailable();
        expect(find.byTooltip('More formatting'), findsNothing);

        // A selection-only change must restore the controls immediately.
        composer.text.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.pumpAndSettle();
        await tapTool('Bold');
        expect(composer.raw, '**hello**');
        composer.text.selection = const TextSelection.collapsed(offset: -1);
        await tester.pumpAndSettle();
        expectFormattingAvailable();
        expect(
          find.byKey(const ValueKey('composer-selection-toolbar')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'mobile toolbar colors fit large text and preserve the editor selection',
      (tester) async {
        final composer = ComposerController(_replyTarget);
        final shell = _ComposerColorShell();
        await shell.load();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        tester.view.physicalSize =
            const Size(340, 800) * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        tester.view.viewInsets = FakeViewPadding(
          bottom: 250 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(340, 800),
          textScaler: const TextScaler.linear(2),
        );
        composer.text.value = const TextEditingValue(
          text: 'format me',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        );
        composer.focus.requestFocus();
        await tester.pumpAndSettle();
        final color = find.byTooltip('Color');
        await Scrollable.ensureVisible(tester.element(color), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(color);
        await tester.pumpAndSettle();
        expect(composer.focus.hasFocus, isTrue);
        final palette = tester.getRect(
          find.byKey(const ValueKey('composer-color-palette')),
        );
        expect(palette.left, greaterThanOrEqualTo(0));
        expect(palette.right, lessThanOrEqualTo(340));
        expect(palette.bottom, lessThanOrEqualTo(550));
        await tester.tap(find.bySemanticsLabel('Text color: Blue').first);
        await tester.pumpAndSettle();
        expect(composer.raw, '[color=#4d94d5]format[/color] me');
        expect(composer.text.selection.textInside(composer.raw), 'format');
        expect(composer.focus.hasFocus, isTrue);
        await tester.tap(color);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-color-palette')),
          findsOneWidget,
        );
        composer.text.selection = const TextSelection.collapsed(offset: 0);
        await tester.pumpAndSettle();
        expect(color, findsOneWidget);
        expect(
          tester
              .widget<DButton>(
                find.ancestor(of: color, matching: find.byType(DButton)),
              )
              .onPressed,
          isNull,
        );
        expect(
          find.byKey(const ValueKey('composer-color-palette')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('composer-selection-toolbar')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    const modifiers = [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ];
    for (final field in ['title', 'recipients']) {
      testWidgets(
        '$field focus keeps body shortcuts out of the retained editor',
        (tester) async {
          final composer = ComposerController(
            field == 'title'
                ? _newTopicTarget
                : _privateMessageTarget.withRecipients(''),
            syntaxPolicies: [
              LocalDateComposerSyntaxPolicy(
                environment: LocalDateEnvironment.instance,
                settings: const LocalDatesSettings(enabled: true),
              ),
            ],
          );
          final shell = await _shell(localDates: true);
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          await _pumpPanel(tester, shell, composer);
          final input = find
              .byKey(
                ValueKey(
                  field == 'title'
                      ? 'composer-topic-title'
                      : 'composer-recipients-input',
                ),
              )
              .first;
          for (final modifier in modifiers) {
            for (final key in [
              LogicalKeyboardKey.keyB,
              LogicalKeyboardKey.keyI,
              LogicalKeyboardKey.keyE,
              LogicalKeyboardKey.keyL,
              LogicalKeyboardKey.period,
            ]) {
              final reason = '${modifier.keyLabel} + ${key.keyLabel}';
              composer.text.value = const TextEditingValue(
                text: 'body content',
                selection: TextSelection(baseOffset: 0, extentOffset: 4),
              );
              composer.focus.requestFocus();
              await tester.pump();
              await tester.tap(input);
              await tester.pump();
              final editable = tester.widget<EditableText>(
                find.descendant(of: input, matching: find.byType(EditableText)),
              );
              expect(
                editable.focusNode.hasPrimaryFocus,
                isTrue,
                reason: reason,
              );
              expect(composer.activeEditor, same(composer), reason: reason);

              await _pressBodyShortcut(tester, modifier, key);
              expect(composer.raw, 'body content', reason: reason);
              expect(
                editable.focusNode.hasPrimaryFocus,
                isTrue,
                reason: reason,
              );
              expect(
                find.byKey(const ValueKey('composer-link-dialog')),
                findsNothing,
                reason: reason,
              );
              expect(tester.takeException(), isNull, reason: reason);
            }
          }
        },
      );
    }

    for (final modifier in modifiers) {
      testWidgets('focused body accepts the date shortcut with $modifier', (
        tester,
      ) async {
        final composer = ComposerController(
          _newTopicTarget,
          syntaxPolicies: [
            LocalDateComposerSyntaxPolicy(
              environment: LocalDateEnvironment.instance,
              settings: const LocalDatesSettings(enabled: true),
            ),
          ],
        );
        final shell = await _shell(localDates: true);
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(tester, shell, composer);
        composer.text.value = const TextEditingValue(
          text: 'body content',
          selection: TextSelection(baseOffset: 0, extentOffset: 4),
        );
        composer.focus.requestFocus();
        await tester.pump();
        await _pressBodyShortcut(tester, modifier, LogicalKeyboardKey.period);
        expect(composer.raw, startsWith('[date='));
        expect(composer.raw, endsWith(' content'));
        expect(composer.focus.hasPrimaryFocus, isTrue);
      });

      testWidgets(
        'title focus retains global submit and close with $modifier',
        (tester) async {
          final shell = await _InteractionTrackingShellController.create();
          addTearDown(shell.dispose);
          await shell.openNewTopicFromSidebar();
          final composer = shell.visibleComposer!;
          await _pumpPanel(tester, shell, composer);
          await tester.enterText(
            find.byKey(const ValueKey('composer-topic-title')),
            'A topic title',
          );
          await tester.sendKeyDownEvent(modifier);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyUpEvent(modifier);
          await tester.pump();
          expect(shell.submitCalls, 1);
          expect(composer.titleFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyDownEvent(modifier);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
          await tester.sendKeyUpEvent(modifier);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('composer-discard-dialog')),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('date shortcut inserts into the focused details body', (
      tester,
    ) async {
      final composer = ComposerController(
        _newTopicTarget,
        syntaxPolicies: [
          LocalDateComposerSyntaxPolicy(
            environment: LocalDateEnvironment.instance,
            settings: const LocalDatesSettings(enabled: true),
          ),
        ],
      );
      final shell = await _shell(localDates: true);
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      composer.text.value = const TextEditingValue(
        text: 'Before\n\n[details="Summary"]\nWords\n[/details]\n\nAfter',
        selection: TextSelection.collapsed(offset: 0),
      );
      await _pumpPanel(tester, shell, composer);
      final body = tester
          .widget<ComposerRichBodyEditor>(find.byType(ComposerRichBodyEditor))
          .composer;
      body.focus.requestFocus();
      body.text.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
      await tester.pumpAndSettle();
      expect(composer.activeEditor, same(body));
      await _pressBodyShortcut(
        tester,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.period,
      );
      expect(body.raw, startsWith('[date='));
      expect(composer.raw, startsWith('Before\n\n[details="Summary"]\n[date='));
      expect(composer.raw, endsWith('[/details]\n\nAfter'));
      expect(body.focus.hasPrimaryFocus, isTrue);
    });

    testWidgets('Linux formatting hints match their keyboard actions', (
      tester,
    ) async {
      await _withTargetPlatform(TargetPlatform.linux, () async {
        final composer = ComposerController(_replyTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(tester, shell, composer);

        const actions = [
          ('Bold', LogicalKeyboardKey.keyB, '**format** me'),
          ('Italic', LogicalKeyboardKey.keyI, '*format* me'),
          ('Inline code', LogicalKeyboardKey.keyE, '`format` me'),
          ('Link', LogicalKeyboardKey.keyL, null),
        ];
        expect(find.byTooltip('Inline code'), findsNothing);
        for (final (label, key, _) in actions.where(
          (action) => action.$1 != 'Inline code',
        )) {
          final button = tester.widget<DButton>(
            find.byWidgetPredicate(
              (widget) => widget is DButton && widget.tooltip == label,
            ),
          );
          expect(button.shortcut![0].trigger, key);
          expect(button.shortcut![0].control, isTrue);
          expect(button.shortcut![0].meta, isFalse);
        }
        composer.focus.requestFocus();

        for (final (_, key, raw) in actions) {
          composer.text.value = const TextEditingValue(
            text: 'format me',
            selection: TextSelection(baseOffset: 0, extentOffset: 6),
          );
          await tester.pump();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(key);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          if (raw != null) {
            expect(composer.raw, raw);
          } else {
            expect(
              find.byKey(const ValueKey('composer-link-dialog')),
              findsOneWidget,
            );
            expect(
              tester
                  .widget<DInput>(
                    find.byKey(const ValueKey('composer-link-anchor')),
                  )
                  .controller!
                  .text,
              'format',
            );
          }
        }
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets(
      'reply context expands without covering the editor and follows post visibility',
      (tester) async {
        final composer = ComposerController(_replyTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        const post = Post(
          id: 1,
          postNumber: 1,
          username: 'sam',
          cooked: '<p>First paragraph.</p><p>Second paragraph.</p>',
        );
        shell.store.put(_replyTarget.siteUrl, post);
        shell.store.put(
          _replyTarget.siteUrl,
          const TopicDetail(id: 7, title: 'A topic', stream: [1]),
        );
        await _pumpPanel(tester, shell, composer);
        final context = find.byKey(const ValueKey('composer-reply-context'));
        final excerpt = find.byKey(const ValueKey('composer-context-excerpt'));
        expect(find.text('Replying to '), findsOneWidget);
        expect(find.text('@sam'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('composer-reply-avatar')),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('composer-title'))).top,
          greaterThan(tester.getRect(find.text('@sam')).bottom),
        );
        expect(excerpt, findsNothing);
        await tester.pump();
        await tester.ensureVisible(context);
        await tester.pumpAndSettle();
        await tester.tap(context);
        await tester.pump();
        expect(find.text('First paragraph. Second paragraph.'), findsOneWidget);
        expect(
          tester.getRect(excerpt).bottom,
          lessThan(tester.getRect(find.byType(ComposerEditor)).top),
        );
        expect(
          tester.getSize(find.byType(ComposerEditor)).height,
          greaterThan(30),
        );

        shell.store.put(_replyTarget.siteUrl, post.copyWith(hidden: true));
        await tester.pump();
        expect(excerpt, findsNothing);
        expect(find.text('First paragraph. Second paragraph.'), findsNothing);
        await tester.ensureVisible(context);
        await tester.pumpAndSettle();
        await tester.tap(context);
        await tester.pump();
        expect(excerpt, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('reply identity and excerpt follow the selected post', (
      tester,
    ) async {
      final composer = ComposerController(_replyTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      final client = MockClient((_) async => http.Response('', 404));
      addTearDown(client.close);
      final pipeline = installTestMediaPipeline(client: client);
      const first = Post(
        id: 1,
        postNumber: 1,
        username: 'sam',
        avatarUrl: 'https://meta.discourse.org/sam.png',
        cooked: '<p>The original message.</p>',
      );
      const second = Post(
        id: 4,
        postNumber: 2,
        username: 'alex',
        avatarUrl: 'https://meta.discourse.org/alex.png',
        cooked: '<p>The selected message.</p>',
      );
      await Future.wait([
        pipeline.avatars.load(first.avatarUrl!),
        pipeline.avatars.load(second.avatarUrl!),
      ]);
      shell.store.putAll(_replyTarget.siteUrl, const [first, second]);
      shell.store.put(
        _replyTarget.siteUrl,
        const TopicDetail(
          id: 7,
          title: 'A topic',
          stream: [1, 4],
          participants: [
            TopicParticipant(
              username: 'alex',
              avatarUrl: 'https://meta.discourse.org/alex.png',
            ),
          ],
        ),
      );
      await _pumpPanel(tester, shell, composer);
      final avatar = find.byKey(const ValueKey('composer-reply-avatar'));
      final context = find.byKey(const ValueKey('composer-reply-context'));
      expect(tester.widget<AvatarImage>(avatar).url, first.avatarUrl);
      await tester.ensureVisible(context);
      await tester.pumpAndSettle();
      await tester.tap(context);
      await tester.pump();
      expect(find.text('The original message.'), findsOneWidget);

      composer.retarget(replyToPostNumber: 2, replyToUsername: 'alex');
      await tester.pump();
      expect(find.text('@alex'), findsOneWidget);
      expect(find.text('@sam'), findsNothing);
      expect(tester.widget<AvatarImage>(avatar).url, second.avatarUrl);
      expect(find.text('The original message.'), findsNothing);
      await tester.ensureVisible(context);
      await tester.pumpAndSettle();
      await tester.tap(context);
      await tester.pump();
      expect(find.text('The selected message.'), findsOneWidget);

      shell.store.remove<Post>(_replyTarget.siteUrl, second.id);
      await tester.pump();
      expect(find.text('@alex'), findsOneWidget);
      expect(tester.widget<AvatarImage>(avatar).url, second.avatarUrl);
      expect(find.text('The selected message.'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'long reply identities fit a narrow composer with larger text',
      (tester) async {
        final composer = ComposerController(
          _replyTarget.replyingTo(2, 'a_very_long_reply_recipient_username'),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        final semantics = tester.ensureSemantics();
        try {
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: const Size(280, 650),
            textScaler: const TextScaler.linear(1.5),
          );

          final frame = tester.getRect(find.byType(ComposerPanel));
          final context = tester.getRect(
            find.byKey(const ValueKey('composer-reply-context')),
          );
          final avatar = tester.getRect(
            find.byKey(const ValueKey('composer-reply-avatar')),
          );
          final username = tester.getRect(
            find.byKey(const ValueKey('composer-reply-username')),
          );
          expect(avatar.left, greaterThan(frame.left));
          expect(avatar.right, lessThan(username.left));
          expect(username.right, lessThan(frame.right));
          expect(
            context.bottom,
            lessThan(tester.getRect(find.byType(ComposerEditor)).top),
          );
          expect(
            find.bySemanticsLabel(
              'Replying to @a_very_long_reply_recipient_username · #2, A topic',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets('Command-E wraps the selected topic body in backticks', (
      tester,
    ) async {
      final composer = ComposerController(_newTopicTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      composer.text.value = const TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      composer.focus.requestFocus();
      await tester.pump();

      await _pressCommandE(tester);

      expect(composer.text.text, '`format` me');
      expect(
        composer.text.selection,
        const TextSelection(baseOffset: 1, extentOffset: 7),
      );
    });

    testWidgets('Command-L links the selected topic body text', (tester) async {
      final composer = ComposerController(_newTopicTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      composer.text.value = const TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      composer.focus.requestFocus();
      await tester.pump();

      await _pressCommandL(tester);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('composer-link-dialog')),
        findsOneWidget,
      );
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

      expect(composer.text.text, '[format](https://example.com) me');
      expect(find.byType(ComposerLinkPill), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.byType(ComposerLinkPill)));
      await tester.pumpAndSettle();

      final existingAnchor = tester.widget<DInput>(
        find.byKey(const ValueKey('composer-link-anchor')),
      );
      final existingUrl = tester.widget<DInput>(
        find.byKey(const ValueKey('composer-link-url')),
      );
      expect(existingAnchor.controller!.text, 'format');
      expect(existingUrl.controller!.text, 'https://example.com');

      await tester.enterText(
        find.byKey(const ValueKey('composer-link-url')),
        'https://meta.discourse.org',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-link-insert')));
      await tester.pumpAndSettle();

      expect(composer.text.text, '[format](https://meta.discourse.org) me');
      expect(find.byType(ComposerLinkPill), findsOneWidget);
    });

    testWidgets('a typed domain becomes an editable link in the topic body', (
      tester,
    ) async {
      final composer = ComposerController(_newTopicTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      composer.text.value = const TextEditingValue(
        text: 'google.fr',
        selection: TextSelection.collapsed(offset: 9),
      );
      await tester.pump();

      final link = find.byType(ComposerLinkPill);
      expect(link, findsOneWidget);
      expect(composer.text.text, 'google.fr');

      await tester.tapAt(tester.getCenter(link));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<DInput>(find.byKey(const ValueKey('composer-link-url')))
            .controller!
            .text,
        'http://google.fr',
      );
    });

    for (final (name, markup, kind) in [
      (
        'a keystroke scans the draft once for every parser',
        '| Name | Value |\n| --- | --- |\n| a | 1 |',
        composerTableSyntaxKind,
      ),
      // Each item is a whole composer editor whose own parsers read its scan.
      (
        'a keystroke beside list items scans the draft once for every parser',
        '- one\n- two\n- three\n- four\n- five',
        composerListSyntaxKind,
      ),
    ]) {
      testWidgets(name, (tester) async {
        // The editor scans each text to paint it. The input formatters read
        // the text before the edit, and the syntax policies the text after
        // it; each needs to know where code is, and a site's local-date policy
        // asks on every draft whether it has a date or not. One scan answers
        // them all.
        final draft =
            '[quote="sam, post:5, topic:7, username:sam"]\n'
            'Quoted, with [a link](https://example.com/q) inside.\n'
            '[/quote]\n\n'
            'See [the docs](https://example.com/docs) and `code [x]`.\n\n'
            '$markup\n\n'
            'Typing here';
        final composer = ComposerController(
          _replyTarget,
          syntaxPolicies: [
            LocalDateComposerSyntaxPolicy(
              environment: LocalDateEnvironment.instance,
            ),
          ],
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        composer.text.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
        await _pumpPanel(tester, shell, composer);
        composer.focus.requestFocus();
        await tester.pump();
        expect(composer.text.quoteBlocks, hasLength(1));
        expect(
          composer.text.syntaxBlocks.map((block) => block.kind),
          containsAll([composerLinkSyntaxKind, kind]),
        );

        for (final typed in ['a', 'b']) {
          final before = composer.text.value;
          final scans = markdownScanCount;
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: '${before.text}$typed',
              selection: TextSelection.collapsed(
                offset: before.text.length + 1,
              ),
            ),
          );
          await tester.pump();

          expect(
            markdownScanCount - scans,
            1,
            reason: 'typing "$typed" rescanned the draft',
          );
        }
        expect(composer.text.text, '${draft}ab');
      });
    }

    testWidgets('shows working formatting controls only for selected text', (
      tester,
    ) async {
      final composer = ComposerController(_newTopicTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      expect(
        find.byKey(const ValueKey('composer-selection-toolbar')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('composer-format-italic')),
        findsOneWidget,
      );

      composer.text.value = const TextEditingValue(
        text: 'format me',
        selection: TextSelection(baseOffset: 0, extentOffset: 6),
      );
      composer.focus.requestFocus();
      await tester.pumpAndSettle();

      // A text selection also shows the floating formatting toolbar.
      expect(
        find.byKey(const ValueKey('composer-selection-toolbar')),
        findsOneWidget,
      );
      // The footer and the floating toolbar each offer them.
      expect(find.byTooltip('Bold'), findsNWidgets(2));
      expect(find.byTooltip('Italic'), findsNWidgets(2));

      final click = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('composer-format-bold'))),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await click.up();
      await tester.pump();

      expect(composer.text.text, '**format** me');
    });

    testWidgets(
      'keeps the primary action in the bottom row when formatting controls appear',
      (tester) async {
        final composer = ComposerController(_newTopicTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(tester, shell, composer);

        composer.text.value = const TextEditingValue(
          text: 'format me',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        );
        composer.focus.requestFocus();
        await tester.pumpAndSettle();

        // A text selection also shows the floating formatting toolbar.
        expect(
          find.byKey(const ValueKey('composer-selection-toolbar')),
          findsOneWidget,
        );
        final create = tester.getCenter(
          find.widgetWithText(DButton, 'Create topic'),
        );
        final panel = tester.getRect(find.byType(ComposerPanel));

        expect(create.dy, greaterThan(panel.bottom - 52));
      },
    );

    testWidgets('uses the available width in a narrow content pane', (
      tester,
    ) async {
      final composer = ComposerController(_replyTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer, size: const Size(340, 600));

      final panel = tester.getRect(find.byType(ComposerPanel));
      expect(panel.left, 0);
      expect(panel.right, 340);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'keeps writing tools and actions on one line in a narrow footer',
      (tester) async {
        final composer = ComposerController(
          _newTopicTarget,
          imageUploader:
              (file, {required onProgress, required abortTrigger}) async =>
                  throw StateError('The picker is not invoked by this test.'),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(tester, shell, composer, size: const Size(440, 600));
        await tester.pump();

        final upload = tester.getCenter(
          find.byKey(const ValueKey('composer-upload')),
        );
        final format = tester.getCenter(
          find.byKey(const ValueKey('composer-formatting')),
        );
        final create = tester.getCenter(
          find.byKey(const ValueKey('composer-submit')),
        );
        expect(upload.dy, closeTo(create.dy, 1));
        expect(format.dy, closeTo(upload.dy, 1));
        expect(
          format.dy,
          greaterThan(tester.getRect(find.byType(ComposerEditor)).bottom),
        );
        expect(
          find.byKey(const ValueKey('composer-toolbar-scroll-forward')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('composer-options')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('compact footer scrolls tools while keeping actions visible', (
      tester,
    ) async {
      final composer = ComposerController(_newTopicTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      for (final scale in [1.0, 2.0, 3.0]) {
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(280, 650),
          textScaler: TextScaler.linear(scale),
        );
        final submit = find.byKey(const ValueKey('composer-submit'));
        final cancel = find.byKey(const ValueKey('composer-cancel'));
        final toolbar = find.byKey(const ValueKey('composer-toolbar-scroll'));
        expect(
          tester.getCenter(toolbar).dy,
          closeTo(tester.getCenter(submit).dy, 1),
        );
        expect(
          find.descendant(of: submit, matching: find.text('Create topic')),
          findsNothing,
        );
        expect(tester.widget<DButton>(cancel).tooltip, 'Discard');
        expect(
          tester
              .widget<DIcon>(
                find.descendant(of: cancel, matching: find.byType(DIcon)),
              )
              .icon,
          DIcons.trashCan,
        );
        final scrollable = find.descendant(
          of: toolbar,
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(position.maxScrollExtent, greaterThan(0));
        await tester.tap(
          find.byKey(const ValueKey('composer-toolbar-scroll-forward')),
        );
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(0));
        expect(submit.hitTestable(), findsOneWidget);
        expect(cancel.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    for (final (name, target, whisper, label, icon) in [
      ('reply', _replyTarget, false, 'Reply', DIcons.reply),
      ('whisper', _replyTarget, true, 'Whisper', DIcons.farEyeSlash),
      (
        'edit',
        const PostEditComposerTarget(
          privateMessageTopic: false,
          siteUrl: 'https://meta.discourse.org',
          topicId: 7,
          slug: 'a-topic',
          topicTitle: 'A topic',
          editingPostId: 8,
          editingPostNumber: 2,
        ),
        false,
        'Save',
        DIcons.check,
      ),
      ('new topic', _newTopicTarget, false, 'Create topic', DIcons.plus),
    ]) {
      testWidgets('narrow $name footer submits from its labeled icon', (
        tester,
      ) async {
        final composer = ComposerController(target)..setWhisper(whisper);
        final shell = await _InteractionTrackingShellController.create();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(340, 650),
          textScaler: const TextScaler.linear(1.5),
        );

        final submit = find.byKey(const ValueKey('composer-submit'));
        final cancel = find.byKey(const ValueKey('composer-cancel'));
        expect(cancel.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(cancel).left,
          greaterThan(tester.getRect(submit).right),
        );
        expect(
          tester.getCenter(cancel).dy,
          closeTo(tester.getCenter(submit).dy, 1),
        );
        expect(
          find.byKey(const ValueKey('composer-close')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.descendant(of: submit, matching: find.text(label)),
          findsNothing,
        );
        expect(
          tester
              .widget<DIcon>(
                find.descendant(of: submit, matching: find.byType(DIcon)),
              )
              .icon,
          icon,
        );
        expect(find.byTooltip(label), findsOneWidget);
        expect(tester.widget<DButton>(submit).onPressed, isNull);
        final semantics = tester.ensureSemantics();
        try {
          expect(tester.getSemantics(submit).label, label);
        } finally {
          semantics.dispose();
        }
        expect(
          tester.getCenter(submit).dy,
          greaterThan(tester.getRect(find.byType(ComposerEditor)).top),
        );

        composer.title.text = 'A title';
        composer.text.text = 'A message ready to submit.';
        await tester.pump();
        expect(tester.widget<DButton>(submit).onPressed, isNotNull);
        await tester.tap(submit);
        await tester.pump();
        expect(shell.submitCalls, 1);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (target, label, icon) in [
      (_newTopicTarget, 'Create topic', DIcons.paperPlane),
      (_privateMessageTarget, 'Send message', DIcons.paperPlane),
      (
        const PostEditComposerTarget(
          privateMessageTopic: false,
          siteUrl: 'https://meta.discourse.org',
          topicId: 7,
          slug: 'a-topic',
          topicTitle: 'A topic',
          editingPostId: 8,
          editingPostNumber: 2,
        ),
        'Save',
        DIcons.check,
      ),
    ]) {
      testWidgets('phone composer uses the expected glyph for $label', (
        tester,
      ) async {
        final composer = ComposerController(target);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 844),
          height: 844,
        );
        final submit = find.byKey(const ValueKey('composer-submit'));
        expect(tester.widget<DButton>(submit).tooltip, label);
        expect(
          tester
              .widget<DIcon>(
                find.descendant(of: submit, matching: find.byType(DIcon)),
              )
              .icon,
          icon,
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }

    testWidgets(
      'phone reply uses a quiet whisper badge in the same dock slot',
      (tester) async {
        final composer = ComposerController(_replyTarget);
        final shell = await _InteractionTrackingShellController.create();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        composer.text.text = 'For the team only.';
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 844),
          height: 844,
          theme: Platform.environment['COMPOSER_TOOLBAR_CAPTURE_DIR'] == null
              ? null
              : AppTheme.forBrightness(
                  Brightness.dark,
                  fontFamily: 'Open Sans',
                ),
        );

        final submit = find.byKey(const ValueKey('composer-submit'));
        final tokens = DTokens.of(tester.element(submit));
        final publicBounds = tester.getRect(submit);
        final icons = find.descendant(of: submit, matching: find.byType(DIcon));
        final badge = find.descendant(
          of: submit,
          matching: find.byType(DBadge),
        );
        final outline = find.byKey(const ValueKey('composer-whisper-outline'));
        expect(buttonSurface(tester, of: submit).color, tokens.primary);
        expect(tester.widget<DIcon>(icons).icon, DIcons.paperPlane);
        expect(badge, findsNothing);
        expect(outline, findsNothing);

        composer.setWhisper(true);
        await tester.pumpAndSettle();

        final quietFill = Color.lerp(
          tokens.panelBackground,
          Color.lerp(tokens.background, tokens.foreground, .90),
          .24,
        );
        expect(buttonSurface(tester, of: submit).color, quietFill);
        expect(tester.getRect(submit), publicBounds);
        expect(tester.widgetList<DIcon>(icons).map((icon) => icon.icon), [
          DIcons.paperPlane,
          DIcons.farEyeSlash,
        ]);
        expect(badge, findsOneWidget);
        expect(tester.widget<DCard>(outline).dashedBorder, isTrue);
        final semantics = tester.ensureSemantics();
        try {
          expect(tester.getSemantics(submit).label, 'Whisper');
        } finally {
          semantics.dispose();
        }
        if (Platform.environment['COMPOSER_TOOLBAR_CAPTURE_DIR'] != null) {
          await _toolbarPixels(
            tester,
            name: 'whisper-${defaultTargetPlatform.name}',
          );
        }

        await tester.tap(submit);
        await tester.pump();
        expect(shell.submitCalls, 1);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'phone tools scroll in one row and dock undo keeps the keyboard open',
      (tester) async {
        const size = Size(320, 800);
        final composer = ComposerController(
          _newTopicTarget,
          imageUploader:
              (file, {required onProgress, required abortTrigger}) async =>
                  throw StateError('The picker is not invoked by this test.'),
        );
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        tester.view.viewInsets = FakeViewPadding(
          bottom: 320 * tester.view.devicePixelRatio,
        );
        addTearDown(tester.view.resetViewInsets);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: size,
          height: size.height,
          resizeToAvoidBottomInset: false,
        );
        composer.focus.requestFocus();
        composer.insertEmoji('wave');
        composer.insertEmoji('smile');
        await tester.pumpAndSettle();
        final bar = find.byType(DComposerActionBar);
        final undo = find.byKey(const ValueKey('composer-undo'));
        final redo = find.byKey(const ValueKey('composer-redo'));
        final viewport = find.byKey(const ValueKey('composer-toolbar-scroll'));
        expect(find.descendant(of: bar, matching: undo), findsOneWidget);
        expect(find.descendant(of: viewport, matching: undo), findsNothing);
        final raw = composer.raw;
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(composer.raw, isNot(raw));
        expect(composer.focus.hasFocus, isTrue);
        await tester.tap(redo);
        await tester.pumpAndSettle();
        expect(composer.raw, raw);
        expect(composer.focus.hasFocus, isTrue);

        final scrollable = find.descendant(
          of: viewport,
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.maxScrollExtent, greaterThan(0));
        expect(
          tester
              .widget<DScrollFadeScope>(
                find.byKey(const ValueKey('composer-toolbar-bar')),
              )
              .horizontalExtent,
          28,
        );
        await _toolbarPixels(tester, name: 'phone-overflow');
        await tester.drag(viewport, const Offset(-300, 0));
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(0));
        expect(composer.focus.hasFocus, isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('does not show toolbar chevrons when all tools fit', (
      tester,
    ) async {
      final composer = ComposerController(
        _newTopicTarget,
        imageUploader:
            (file, {required onProgress, required abortTrigger}) async =>
                throw StateError('The picker is not invoked by this test.'),
      );
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);
      await tester.pump();

      expect(
        find.byKey(const ValueKey('composer-toolbar-scroll-forward')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('composer-toolbar-scroll-backward')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('footer actions precede the toolbar', (tester) async {
      final composer = ComposerController(
        _newTopicTarget,
        imageUploader:
            (file, {required onProgress, required abortTrigger}) async =>
                throw StateError('The picker is not invoked by this test.'),
      );
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(
        tester,
        shell,
        composer,
        placement: ComposerPlacement.bottom,
      );
      await tester.pump();

      final panel = tester.getRect(find.byType(ComposerPanel));
      final toolbar = tester.getRect(
        find.byKey(const ValueKey('composer-toolbar-scroll')),
      );

      final submit = tester.getRect(
        find.byKey(const ValueKey('composer-submit')),
      );
      final cancel = tester.getRect(
        find.byKey(const ValueKey('composer-cancel')),
      );
      final footer = tester.getRect(
        find.byKey(const ValueKey('composer-footer')),
      );
      expect(submit.height, closeTo(34, 1));
      expect(cancel.height, closeTo(34, 1));
      expect(footer.bottom - submit.bottom, closeTo(10, 1));
      expect(submit.left, closeTo(panel.left + 14, 1));
      expect(cancel.left, greaterThan(submit.right));
      expect(cancel.center.dy, closeTo(submit.center.dy, 1));
      expect(toolbar.right, closeTo(panel.right - 14, 1));
      expect(toolbar.left, greaterThan(cancel.right));

      final submitButton = tester.widget<DButton>(
        find.byKey(const ValueKey('composer-submit')),
      );
      final cancelButton = tester.widget<DButton>(
        find.byKey(const ValueKey('composer-cancel')),
      );
      expect(submitButton.variant, DButtonVariant.primary);
      expect(submitButton.size, DButtonSize.action);
      expect(cancelButton.variant, DButtonVariant.destructive);
      expect(cancelButton.shape, DButtonShape.pill);
      expect(cancelButton.size, DButtonSize.action);
      final tokens = DTokens.of(
        tester.element(find.byKey(const ValueKey('composer-footer'))),
      );
      expect(
        cancelButton.backgroundColor,
        Color.lerp(tokens.background, tokens.destructive, .25),
      );
      expect(
        cancelButton.foregroundColor,
        Color.lerp(tokens.foreground, tokens.destructive, .5),
      );

      final bold = find.byKey(const ValueKey('composer-format-bold'));
      final italic = find.byKey(const ValueKey('composer-format-italic'));
      expect(tester.widget<DButton>(bold).variant, DButtonVariant.ghost);
      expect(
        tester.widget<DButton>(bold).foregroundColor,
        tokens.mutedControlForeground,
      );
      expect(
        tester.getRect(italic).left - tester.getRect(bold).right,
        closeTo(2, 1),
      );
      expect(
        tester
            .widget<DButton>(find.byKey(const ValueKey('composer-upload')))
            .variant,
        DButtonVariant.ghost,
      );
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.0, 2.0, 3.0]) {
      testWidgets(
        'edit topic context is passive and distinct at ${scale}x text',
        (tester) async {
          final composer = ComposerController(
            const PostEditComposerTarget(
              privateMessageTopic: false,
              siteUrl: 'https://meta.discourse.org',
              topicId: 7,
              slug: 'a-topic',
              topicTitle: 'Making the first contribution feel easier',
              editingPostId: 12,
              editingPostNumber: 8,
            ),
          )..loadedBody('The published contribution.');
          final shell = await _shell();
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: const Size(360, 650),
            textScaler: TextScaler.linear(scale),
          );
          final context = find.byKey(const ValueKey('composer-edit-context'));
          expect(tester.widget<DItem>(context).onPressed, isNull);
          expect(
            find.descendant(of: context, matching: find.text('Topic')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: context, matching: find.byType(DItemTitle)),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('composer-topic-title')),
            findsNothing,
          );
          expect(find.text('Edit post #8'), findsOneWidget);
          expect(composer.canSaveDraft, isFalse);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets(
        'phone post edit identifies its destination once on $platform',
        (tester) async {
          await _withTargetPlatform(platform, () async {
            const title = 'Making the first contribution feel easier';
            final composer = ComposerController(
              const PostEditComposerTarget(
                privateMessageTopic: false,
                siteUrl: 'https://meta.discourse.org',
                topicId: 7,
                slug: 'a-topic',
                topicTitle: title,
                editingPostId: 12,
                editingPostNumber: 8,
              ),
            )..loadedBody('The published contribution.');
            final shell = await _shell();
            addTearDown(composer.dispose);
            addTearDown(shell.dispose);
            await _pumpPanel(
              tester,
              shell,
              composer,
              size: const Size(390, 844),
              textScaler: const TextScaler.linear(2),
            );

            final topic = find.text(title, findRichText: true);
            final destination = find.text('Edit post #8');
            expect(topic, findsOneWidget);
            expect(destination, findsOneWidget);
            expect(
              tester.getBottomLeft(topic).dy,
              lessThanOrEqualTo(tester.getTopLeft(destination).dy),
            );
            expect(tester.takeException(), isNull);
          });
        },
      );
    }

    testWidgets('large reply context and cached excerpt fit a narrow dock', (
      tester,
    ) async {
      final composer = ComposerController(
        _replyTarget.replyingTo(2, 'a_long_reply_recipient'),
      );
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      shell.store.put(
        _replyTarget.siteUrl,
        const Post(
          id: 2,
          postNumber: 2,
          username: 'a_long_reply_recipient',
          cooked: '<p>The original contribution.</p>',
        ),
      );
      shell.store.put(
        _replyTarget.siteUrl,
        const TopicDetail(id: 7, title: 'A topic', stream: [2]),
      );
      await _pumpPanel(
        tester,
        shell,
        composer,
        size: const Size(360, 650),
        textScaler: const TextScaler.linear(2),
      );
      final context = find.byKey(const ValueKey('composer-reply-context'));
      await tester.ensureVisible(context);
      await tester.pumpAndSettle();
      await tester.tap(context);
      await tester.pumpAndSettle();
      expect(find.text('The original contribution.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'short bottom dock scrolls its tools and retains editor state',
      (tester) async {
        final composer = ComposerController(_replyTarget);
        final shell = await _shell();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        composer.text.value = const TextEditingValue(
          text: 'One word',
          selection: TextSelection(baseOffset: 4, extentOffset: 8),
        );
        await _pumpPanel(
          tester,
          shell,
          composer,
          height: 280,
          size: const Size(360, 650),
        );
        final editorState = tester.state(find.byType(ComposerEditor));
        final italic = find.byKey(const ValueKey('composer-format-italic'));
        await tester.ensureVisible(italic);
        await tester.pumpAndSettle();
        await tester.tap(italic);
        await tester.pumpAndSettle();
        expect(composer.raw, 'One *word*');
        expect(tester.state(find.byType(ComposerEditor)), same(editorState));
        expect(
          find.byKey(const ValueKey('composer-submit')).hitTestable(),
          findsOneWidget,
        );
        // A text selection also shows the floating formatting toolbar.
        expect(
          find.byKey(const ValueKey('composer-selection-toolbar')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows private-message fields addressed to the target group', (
      tester,
    ) async {
      final composer = ComposerController(_privateMessageTarget);
      final shell = await _shell();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      expect(find.text('New message'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('composer-private-message-recipients')),
        findsOneWidget,
      );
      expect(find.text('tech-leads'), findsOneWidget);
      expect(
        tester
            .widget<DInput>(find.byKey(const ValueKey('composer-topic-title')))
            .semanticLabel,
        'Title',
      );
      expect(find.text('Send message'), findsOneWidget);
      expect(find.text('Category'), findsNothing);
      expect(find.text('Tag'), findsNothing);
      expect(find.text('Write your message…'), findsOneWidget);
    });

    testWidgets('selects message recipients inside the composer', (
      tester,
    ) async {
      final composer = ComposerController(
        _privateMessageTarget.withRecipients(''),
      );
      final api = FakeDiscourseApi(
        userSearches: {
          'alex': [const FoundUser(username: 'alex')],
        },
      );
      final shell = ShellController(
        instanceStore: FakeInstanceStore(),
        api: api,
        authenticator: FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'api-key',
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
      );
      await shell.load();
      addTearDown(composer.dispose);
      addTearDown(shell.dispose);
      await _pumpPanel(tester, shell, composer);

      expect(composer.target.targetRecipients, '');
      expect(composer.canSubmit, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('composer-recipients-input')),
        'alex',
      );
      await tester.pumpAndSettle();
      expect(
        api.userSearchesRequested,
        contains((term: 'alex', topicId: null)),
      );
      await tester.tap(find.text('alex').last);
      await tester.pumpAndSettle();
      expect(composer.target.targetRecipients, 'alex');
      expect(composer.draft.recipients, 'alex');
      expect(find.text('alex'), findsWidgets);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'mobile message recipients sit above the toolbar with text scale $scale',
        (tester) async {
          final composer = ComposerController(
            _privateMessageTarget.withRecipients(
              'a-long-recipient-name-that-must-fit',
            ),
          );
          final shell = await _shell();
          addTearDown(composer.dispose);
          addTearDown(shell.dispose);
          tester.view.viewInsets = FakeViewPadding(
            bottom: 330 * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
          await _pumpPanel(
            tester,
            shell,
            composer,
            size: const Size(390, 800),
            height: 800,
            textScaler: TextScaler.linear(scale),
          );

          expect(find.text('To'), findsNothing);
          expect(find.byType(DComboboxChips<String>), findsNothing);
          expect(find.byType(DSheetContent), findsNothing);
          final recipients = tester.getRect(
            find.byKey(const ValueKey('composer-recipients')),
          );
          final title = tester.getRect(
            find.byKey(const ValueKey('composer-topic-title')),
          );
          final toolbar = tester.getRect(
            find.byKey(const ValueKey('composer-toolbar-scroll')),
          );
          expect(recipients.left, DSpacing.lg);
          expect(recipients.right, lessThanOrEqualTo(390 - DSpacing.lg));
          expect(recipients.top, greaterThan(title.bottom));
          expect(recipients.bottom, lessThanOrEqualTo(toolbar.top));
          expect(toolbar.bottom, lessThanOrEqualTo(470));
          expect(
            tester
                .getRect(find.byKey(const ValueKey('composer-mobile-scroll')))
                .bottom,
            lessThanOrEqualTo(recipients.top),
          );
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }

    testWidgets(
      'mobile recipient sheet searches, selects multiple users and groups, and removes selections',
      (tester) async {
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final composer = ComposerController(
          _privateMessageTarget.withRecipients('alex,sam'),
        );
        composer.title.text = 'A private message';
        composer.text.text = 'Hello everyone in the group';
        final api = _RecipientSearchApi();
        final shell = ShellController(
          instanceStore: FakeInstanceStore(),
          api: api,
          authenticator: FakeAuthenticator()
            ..keys['https://meta.discourse.org'] = 'api-key',
          drafts: FakeDraftStore(),
          trackers: FakeSiteTracker.reset(),
        );
        await shell.load();
        addTearDown(composer.dispose);
        addTearDown(shell.dispose);
        await _pumpPanel(
          tester,
          shell,
          composer,
          size: const Size(390, 800),
          height: 800,
        );

        final trigger = find.byKey(const ValueKey('composer-recipients'));
        final input = find.byKey(const ValueKey('composer-recipients-input'));
        expect(find.text('To'), findsNothing);
        expect(find.text('2 recipients'), findsOneWidget);
        expect(input, findsNothing);
        expect(composer.canSubmit, isTrue);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(DSheetContent)).dy,
          closeTo(360, 1),
        );
        expect(
          tester.getBottomLeft(find.byType(DSheetFooter)).dy,
          closeTo(800, .01),
        );
        await tester.enterText(input, 'team');
        await tester.pumpAndSettle();
        expect(
          api.userSearchesRequested,
          contains((term: 'team', topicId: null)),
        );
        final footer = find.byType(DSheetFooter);
        final group = find.byKey(const ValueKey(('recipient-group', 'team')));
        expect(find.descendant(of: footer, matching: group), findsOneWidget);
        expect(
          find.descendant(of: footer, matching: find.text('alex')),
          findsOneWidget,
        );
        expect(find.text('Users'), findsNothing);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(footer).dy, closeTo(540, .01));
        await tester.tap(group);
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsOneWidget);
        final editable = tester.widget<EditableText>(
          find.descendant(of: input, matching: find.byType(EditableText)),
        );
        expect(editable.focusNode.hasFocus, isTrue);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(composer.target.targetRecipients, 'alex,sam,team');
        expect(composer.draft.recipients, 'alex,sam,team');
        expect(composer.canSubmit, isTrue);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsNothing);
        expect(find.text('3 recipients'), findsOneWidget);

        await tester.tap(trigger);
        await tester.pumpAndSettle();
        // The empty search returns no results; saved selections must still
        // be available to deselect when reopening the sheet.
        for (final name in ['alex', 'sam', 'team']) {
          final remove = find.bySemanticsLabel('Remove $name');
          expect(remove, findsOneWidget);
          await tester.ensureVisible(remove);
          await tester.tap(remove);
          await tester.pumpAndSettle();
        }
        expect(composer.target.targetRecipients, '');
        expect(composer.canSubmit, isFalse);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Recipients'), findsOneWidget);
        expect(composer.title.text, 'A private message');
        expect(composer.raw, 'Hello everyone in the group');
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  });
}

class _RecipientSearchApi extends FakeDiscourseApi {
  _RecipientSearchApi()
    : super(
        userSearches: {
          'alex': [const FoundUser(username: 'alex')],
          'sam': [const FoundUser(username: 'sam')],
          'team': [
            for (var i = 1; i <= 24; i++) FoundUser(username: 'team_member_$i'),
          ],
        },
      );

  @override
  Future<FoundUsersAndGroups> searchUsersAndGroups({
    required String siteUrl,
    required String term,
    int limit = 6,
    String? apiKey,
    String? clientId,
  }) async {
    final found = await super.searchUsersAndGroups(
      siteUrl: siteUrl,
      term: term,
      limit: limit,
      apiKey: apiKey,
      clientId: clientId,
    );
    return FoundUsersAndGroups(
      users: term.isEmpty
          ? [for (var i = 1; i <= 24; i++) FoundUser(username: 'member_$i')]
          : found.users,
      groups: term.isEmpty || term == 'team'
          ? const [FoundGroup(name: 'team')]
          : const [],
    );
  }
}

Future<void> _pressBodyShortcut(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(modifier);
  if (key == LogicalKeyboardKey.period) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyEvent(key);
  if (key == LogicalKeyboardKey.period) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

Future<void> _pressCommandE(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
}

Future<void> _pressCommandL(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
}

Future<T> _withTargetPlatform<T>(
  TargetPlatform platform,
  Future<T> Function() body,
) async {
  final previous = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = platform;
  try {
    return await body();
  } finally {
    debugDefaultTargetPlatformOverride = previous;
  }
}

Future<ShellController> _shell({bool localDates = false}) async {
  final plugins = localDates
      ? PluginInstaller.install(PluginManifest([localDatesModule]))
      : null;
  if (plugins != null) addTearDown(plugins.close);
  final shell = ShellController(
    instanceStore: FakeInstanceStore(),
    api: FakeDiscourseApi(),
    authenticator: FakeAuthenticator(),
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    plugins: plugins,
  );
  await shell.load();
  return shell;
}

Future<void> _pumpPanel(
  WidgetTester tester,
  ShellController shell,
  ComposerController composer, {
  Size size = const Size(900, 650),
  TextScaler textScaler = TextScaler.noScaling,
  double height = 500,
  ComposerPlacement placement = ComposerPlacement.right,
  ThemeData? theme,
  bool resizeToAvoidBottomInset = true,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: (theme ?? AppTheme.dark).copyWith(
        platform: debugDefaultTargetPlatformOverride ?? TargetPlatform.linux,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: ShellScope(
        controller: shell,
        child: RepaintBoundary(
          key: const ValueKey('composer-controls-capture'),
          child: Scaffold(
            resizeToAvoidBottomInset: resizeToAvoidBottomInset,
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ComposerPanel(
                composer: composer,
                height: height,
                placement: placement,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<ByteData> _toolbarPixels(WidgetTester tester, {String? name}) async {
  return (await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('composer-controls-capture')),
    );
    final image = await boundary.toImage();
    try {
      final output = Platform.environment['COMPOSER_TOOLBAR_CAPTURE_DIR'];
      if (output != null && name != null) {
        await Directory(output).create(recursive: true);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$output/$name.png').writeAsBytes(png!.buffer.asUint8List());
      }
      return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    } finally {
      image.dispose();
    }
  }))!;
}

final class _ComposerColorShell extends ShellController {
  _ComposerColorShell()
    : super(
        instanceStore: FakeInstanceStore(),
        api: FakeDiscourseApi(),
        authenticator: FakeAuthenticator(),
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
      );

  @override
  bool supportsComposerColors(String siteUrl) => true;
}

final class _InteractionTrackingShellController extends ShellController {
  _InteractionTrackingShellController()
    : super(
        instanceStore: FakeInstanceStore([
          instance('meta.discourse.org').copyWith(user: _writer),
        ]),
        api: FakeDiscourseApi(
          user: _writer,
          feeds: const {'/latest.json': []},
          creatableFeedPaths: const {'/latest.json'},
        ),
        authenticator: FakeAuthenticator()
          ..keys['https://meta.discourse.org'] = 'key',
        drafts: FakeDraftStore(),
        trackers: FakeSiteTracker.reset(),
      );

  int submitCalls = 0;

  static const _writer = DiscourseUser(
    id: 7,
    username: 'sam',
    canCreateTopic: true,
  );

  static Future<_InteractionTrackingShellController> create() async {
    final shell = _InteractionTrackingShellController();
    await shell.load();
    return shell;
  }

  @override
  Future<void> submitComposer({
    ComposerController? composer,
    ValueChanged<String>? onPreparationNotice,
  }) async => submitCalls++;
}

const _replyTarget = ReplyComposerTarget(
  privateMessageTopic: false,
  siteUrl: 'https://meta.discourse.org',
  topicId: 7,
  slug: 'a-topic',
  topicTitle: 'A topic',
);

const _newTopicTarget = NewTopicComposerTarget(
  siteUrl: 'https://meta.discourse.org',
  topicTitle: '',
);

const _privateMessageTarget = PrivateMessageComposerTarget(
  siteUrl: 'https://meta.discourse.org',
  topicTitle: 'New message',
  targetRecipients: 'tech-leads',
);
