import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/found_group.dart';
import 'package:discourse_native/src/models/found_user.dart';
import 'package:discourse_native/src/shell/composer/controller.dart';
import 'package:discourse_native/src/shell/composer/recipients.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/keyboard_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _sam = FoundUser(username: 'sam');
const _alice = FoundUser(username: 'alice');
final _input = find.byKey(const ValueKey('composer-recipients-input'));

Finder _option(String name) => find.byWidgetPredicate(
  (widget) => widget is DComboboxItem<String> && widget.option.value == name,
);

void main() {
  testWidgets('the phone recipient sheet appears before opening the keyboard', (
    tester,
  ) async {
    await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>()),
    );
    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // The top edge enters the viewport before the center of the sheet.
    final sheet = find.byType(DSheetContent);
    expect(sheet.hitTestable(at: Alignment.topCenter), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.pump(const Duration(milliseconds: 16));
    expect(sheet.hitTestable(at: Alignment.topCenter), findsOneWidget);
    await tester.pumpAndSettle();
    expect(sheet.hitTestable(), findsOneWidget);
    expect(
      tester.widget<DComboboxInput<String>>(_input).variant,
      DInputGroupVariant.quiet,
    );
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('phone recipient sheet rises with the system keyboard inset', (
    tester,
  ) async {
    await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>()),
    );
    final sheet = find.byType(DSheetContent);
    double top() => tester.getTopLeft(sheet).dy;

    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pumpAndSettle();
    expect(top(), greaterThan(100));

    await sendKeyboardFrame(tester, inset: 320);
    await tester.pump();
    final restingTop = top();
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    await tester.pump(const Duration(milliseconds: 16));
    final halfwayTop = top();
    expect(halfwayTop, closeTo((restingTop + 8) / 2, .01));

    await sendKeyboardFrame(tester, inset: 320);
    await tester.pump(const Duration(milliseconds: 200));
    expect(top(), halfwayTop);

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(top(), closeTo(8, .01));
  });

  testWidgets('phone recipient footer stays above the rising keyboard', (
    tester,
  ) async {
    await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>()),
      recipients: 'sam',
    );
    const homeInset = 34.0;
    tester.view.viewPadding = const FakeViewPadding(bottom: homeInset);
    final footer = find.byType(DSheetFooter);
    final screenBottom = tester.view.physicalSize.height;
    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(footer).dy,
      closeTo(screenBottom - homeInset, .01),
    );

    await sendKeyboardFrame(tester, inset: 320);
    await tester.pump();
    for (final inset in [12.0, 27.0, 84.0, 146.0, 256.0, 320.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.getBottomLeft(footer).dy,
        closeTo(screenBottom - (inset < homeInset ? homeInset : inset), .01),
      );
    }
  });

  testWidgets('recipient chips retract and return above the keyboard', (
    tester,
  ) async {
    final defaults = Completer<FoundUsersAndGroups>()
      ..complete(
        FoundUsersAndGroups(
          users: [
            for (var i = 1; i <= 28; i++) FoundUser(username: 'person$i'),
          ],
          groups: const [FoundGroup(name: 'team')],
        ),
      );
    final composer = await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>(), defaults: defaults),
      recipients: 'sam',
    );
    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pumpAndSettle();
    await sendKeyboardFrame(tester, inset: 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    final chips = find.byKey(const ValueKey(('recipient-group', 'team')));
    final list = find.descendant(
      of: find.byType(DComboboxList<String>),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(list).position;
    final atRest = tester.getRect(list);
    expect(position.maxScrollExtent, greaterThan(200));
    expect(chips.hitTestable(), findsOneWidget);
    await tester.runAsync(() => _captureRecipient('footer-before-scroll'));

    Future<void> scroll(double delta) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: atRest.center,
          scrollDelta: Offset(0, delta),
        ),
      );
      await tester.pumpAndSettle();
    }

    final drag = await tester.startGesture(atRest.center);
    await drag.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 80));
    await drag.moveBy(const Offset(0, -110));
    await tester.pump(const Duration(milliseconds: 100));
    await drag.up();
    await tester.pumpAndSettle();
    final afterDrag = position.pixels;
    expect(afterDrag, greaterThan(60));
    expect(chips.hitTestable(), findsNothing);
    expect(tester.getRect(list).bottom, greaterThan(atRest.bottom));
    expect(_editable(tester).focusNode.hasFocus, isTrue);
    await tester.runAsync(() => _captureRecipient('footer-scrolling-down'));

    await tester.pump(const Duration(milliseconds: 250));
    await scroll(-50);
    expect(position.pixels, closeTo(afterDrag - 50, 1));
    expect(chips.hitTestable(), findsOneWidget);
    await tester.runAsync(() => _captureRecipient('footer-scrolling-up'));

    await tester.pump(const Duration(milliseconds: 250));
    await scroll(70);
    expect(chips.hitTestable(), findsNothing);
    await scroll(5000);
    expect(position.extentAfter, closeTo(0, 1));
    expect(chips.hitTestable(), findsOneWidget);
    expect(composer.target.targetRecipients, 'sam');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a first recipient becomes available in the footer mid-list', (
    tester,
  ) async {
    final defaults = Completer<FoundUsersAndGroups>()
      ..complete(
        FoundUsersAndGroups(
          users: [
            for (var i = 1; i <= 28; i++) FoundUser(username: 'person$i'),
          ],
        ),
      );
    await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>(), defaults: defaults),
    );
    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pumpAndSettle();
    await sendKeyboardFrame(tester, inset: 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(find.byType(DSheetFooter), findsNothing);
    final results = find.byType(DComboboxList<String>);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(results),
        scrollDelta: const Offset(0, 130),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_option('person6'));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('Remove person6').hitTestable(),
      findsOneWidget,
    );
  });

  for (final swipe in [false, true]) {
    testWidgets(
      'phone recipient sheet slides offscreen while the keyboard hides '
      '(${swipe ? 'swipe' : 'close button'})',
      (tester) async {
        await _pump(
          tester,
          mobile: true,
          api: _RecipientApi(Completer<FoundUsersAndGroups>()),
        );
        await tester.tap(find.byKey(const ValueKey('composer-recipients')));
        await tester.pumpAndSettle();
        await sendKeyboardFrame(tester, inset: 260);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();

        final sheet = find.byType(DSheetContent);
        expect(tester.getTopLeft(sheet).dy, closeTo(8, 1));
        final double lastGestureTop;
        if (swipe) {
          final handle = find.byKey(const ValueKey('sheet-drag-handle'));
          final gesture = await tester.startGesture(tester.getCenter(handle));
          for (var step = 1; step <= 12; step++) {
            await gesture.moveBy(
              const Offset(0, 50),
              timeStamp: Duration(milliseconds: step * 20),
            );
          }
          await tester.pump();
          lastGestureTop = tester.getTopLeft(sheet).dy;
          await gesture.up(timeStamp: const Duration(milliseconds: 240));
        } else {
          lastGestureTop = tester.getTopLeft(sheet).dy;
          await tester.tap(find.byTooltip('Close'));
        }
        await tester.pump();
        await sendKeyboardFrame(tester, inset: 0);
        tester.view.viewInsets = FakeViewPadding.zero;

        var lastTop = lastGestureTop;
        var lastStep = 0.0;
        var largestStep = 0.0;
        double? firstStep;
        for (
          var frame = 0;
          frame < 80 && sheet.evaluate().isNotEmpty;
          frame++
        ) {
          final top = tester.getTopLeft(sheet).dy;
          expect(top, greaterThanOrEqualTo(lastTop));
          lastStep = top - lastTop;
          if (lastStep > 0) firstStep ??= lastStep;
          if (lastStep > largestStep) largestStep = lastStep;
          lastTop = top;
          await tester.pump(const Duration(milliseconds: 4));
        }
        final screenBottom = tester.view.physicalSize.height;
        expect(lastTop, greaterThan(screenBottom - 40));
        if (swipe) {
          expect(
            firstStep,
            greaterThan(8),
            reason: 'the first 4ms of the exit preserve the swipe speed',
          );
        } else {
          expect(
            lastStep,
            lessThan(largestStep / 2),
            reason: 'closing with the button slows down at the viewport edge',
          );
        }
        expect(sheet, findsNothing);
      },
    );
  }

  testWidgets(
    'phone recipient sheet fills the space above the keyboard while loading',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final defaults = Completer<FoundUsersAndGroups>();
      final api = _RecipientApi(
        Completer<FoundUsersAndGroups>(),
        defaults: defaults,
      );
      await _pump(tester, mobile: true, api: api);

      await tester.tap(find.byKey(const ValueKey('composer-recipients')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle(const Duration(milliseconds: 1));

      final sheet = find.byType(DSheetContent);
      final emptyMessage = find.text('No users or groups found.');
      expect(api.terms, isEmpty);
      expect(emptyMessage, findsNothing);
      expect(find.byType(DSkeletonRegion), findsOneWidget);
      final loadingTop = tester.getTopLeft(sheet).dy;
      expect(loadingTop, closeTo(8, 1));

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(api.terms, ['']);
      expect(emptyMessage, findsNothing);
      expect(find.byType(DSkeletonRegion), findsOneWidget);
      expect(tester.getTopLeft(sheet).dy, closeTo(loadingTop, .01));

      defaults.complete(const FoundUsersAndGroups(users: [_sam]));
      await tester.pumpAndSettle();
      expect(find.byType(DSkeletonRegion), findsNothing);
      expect(_option('sam'), findsOneWidget);
      expect(tester.getTopLeft(sheet).dy, closeTo(loadingTop, .01));

      await tester.enterText(_input, 'missing');
      await tester.pumpAndSettle();
      expect(emptyMessage, findsOneWidget);
      expect(tester.getTopLeft(sheet).dy, closeTo(loadingTop, .01));
    },
  );

  testWidgets('phone recipient results show the user avatar', (tester) async {
    const capture = String.fromEnvironment('RECIPIENT_ROW_CAPTURE');
    if (capture.isNotEmpty) {
      await tester.runAsync(() async {
        await (FontLoader(
          'Lato',
        )..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))).load();
      });
    }
    await _pump(
      tester,
      mobile: true,
      api: _RecipientApi(Completer<FoundUsersAndGroups>()),
    );
    await _findSam(tester, mobile: true);
    expect(
      find.descendant(of: _option('sam'), matching: find.byType(DAvatar)),
      findsOneWidget,
    );
    if (capture.isNotEmpty) {
      await tester.runAsync(() async {
        final builder = ui.SceneBuilder();
        tester.binding.renderViews.first.debugLayer!.addToScene(builder);
        final scene = builder.build();
        final image = await scene.toImage(390, 800);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(capture).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        scene.dispose();
      });
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('group reach counts unique people other than the sender', (
    tester,
  ) async {
    final api = _RecipientApi(
      Completer<FoundUsersAndGroups>(),
      user: const DiscourseUser(id: 1, username: 'sender'),
    );
    final shell = _shell(api, signedIn: true);
    final source = ValueNotifier(shell);
    addTearDown(source.dispose);
    final composer = await _pump(
      tester,
      mobile: true,
      api: api,
      shellSource: source,
    );
    await _findSam(tester, mobile: true);
    await tester.tap(_option('sam'));
    await tester.pumpAndSettle();
    await tester.enterText(_input, 'team');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    final group = find.byKey(const ValueKey(('recipient-group', 'team')));
    expect(group, findsOneWidget);
    await tester.runAsync(() => _captureRecipient('group-picker'));
    expect(
      find.descendant(of: group, matching: find.text('4')),
      findsOneWidget,
    );
    expect(find.byTooltip('team, 4 members'), findsOneWidget);
    expect(api.groupReads, [(offset: 0, limit: 1)]);
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(composer.target.targetRecipients, 'sam,team');
    expect(api.groupReads, [
      (offset: 0, limit: 1),
      (offset: 0, limit: 1000),
      (offset: 2, limit: 1000),
    ]);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => _captureRecipient('group-reach'));
    expect(find.text('3 recipients'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a restored mobile draft shows the actual recipient reach', (
    tester,
  ) async {
    final api = _RecipientApi(
      Completer<FoundUsersAndGroups>(),
      user: const DiscourseUser(id: 1, username: 'sender'),
    );
    final source = ValueNotifier(_shell(api, signedIn: true));
    addTearDown(source.dispose);
    await _pump(
      tester,
      mobile: true,
      api: api,
      recipients: 'sam,team',
      shellSource: source,
    );
    await tester.pumpAndSettle();
    expect(find.text('3 recipients'), findsOneWidget);
    expect(api.terms, ['sam']);
    await tester.runAsync(() => _captureRecipient('restored-reach'));
  });

  for (final mobile in [false, true]) {
    for (final duringLookup in [false, true]) {
      testWidgets('retained recipient widget retires replaced composer on '
          '${mobile ? 'mobile' : 'desktop'} '
          '${duringLookup ? 'during lookup' : 'during debounce'}', (
        tester,
      ) async {
        final pending = Completer<FoundUsersAndGroups>();
        final api = _RecipientApi(pending);
        final original = _composer();
        final replacement = _composer(siteUrl: 'https://other.example');
        final source = ValueNotifier(original);
        addTearDown(source.dispose);
        addTearDown(replacement.dispose);
        await _pump(tester, mobile: mobile, api: api, composerSource: source);
        await _findSam(tester, mobile: mobile);
        final state = tester.state(find.byType(ComposerRecipients));
        await tester.enterText(_input, 'alice');
        if (duringLookup) {
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
        }
        source.value = replacement;
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(ComposerRecipients)), same(state));
        pending.complete(const FoundUsersAndGroups(users: [_alice]));
        await tester.pumpAndSettle();
        expect(
          api.terms.where((term) => term == 'alice').length,
          duringLookup ? 1 : 0,
        );
        if (mobile) {
          await tester.tap(find.byKey(const ValueKey('composer-recipients')));
          await tester.pumpAndSettle();
        }
        expect(_editable(tester).controller.text, isEmpty);
        expect(_option('alice'), findsNothing);
        expect(_option('sam'), findsNothing);
        await _findSam(tester, mobile: false);
        expect(api.sites.last, 'https://other.example');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('recipient lookup retires on shell replacement on '
        '${mobile ? 'mobile' : 'desktop'}', (tester) async {
      final pending = Completer<FoundUsersAndGroups>();
      final api = _RecipientApi(pending);
      final original = _shell(api);
      final replacementApi = _RecipientApi(Completer<FoundUsersAndGroups>());
      final replacement = _shell(replacementApi);
      await original.load();
      await replacement.load();
      final source = ValueNotifier(original);
      addTearDown(source.dispose);
      addTearDown(replacement.dispose);
      await _pump(tester, mobile: mobile, api: api, shellSource: source);
      await _findSam(tester, mobile: mobile);
      await tester.enterText(_input, 'alice');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      source.value = replacement;
      await tester.pumpAndSettle();
      pending.complete(const FoundUsersAndGroups(users: [_alice]));
      await tester.pumpAndSettle();
      if (mobile) {
        await tester.tap(find.byKey(const ValueKey('composer-recipients')));
        await tester.pumpAndSettle();
      }
      expect(_editable(tester).controller.text, isEmpty);
      expect(_option('alice'), findsNothing);
      await _findSam(tester, mobile: false);
      expect(replacementApi.terms, contains('sa'));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'recipient account retirement rejects a cached row before rebuild on '
      '${mobile ? 'mobile' : 'desktop'}',
      (tester) async {
        final composer = await _pump(
          tester,
          mobile: mobile,
          api: _RecipientApi(Completer<FoundUsersAndGroups>()),
        );
        await _findSam(tester, mobile: mobile);
        final picker = tester.widget<DCombobox<String>>(
          find.byKey(const ValueKey('composer-private-message-recipients')),
        );
        ShellScope.read(
          tester.element(find.byType(ComposerRecipients)),
        ).lifecycle.invalidate(_site);
        picker.onValuesChanged!(['sam'], DComboboxChangeReason.itemPress);
        expect(composer.target.targetRecipients, isEmpty);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('recipient target update retains current lookup on '
        '${mobile ? 'mobile' : 'desktop'}', (tester) async {
      final composer = await _pump(
        tester,
        mobile: mobile,
        api: _RecipientApi(Completer<FoundUsersAndGroups>()),
      );
      await _findSam(tester, mobile: mobile);
      final picker = tester.widget<DCombobox<String>>(
        find.byKey(const ValueKey('composer-private-message-recipients')),
      );
      final target = composer.target;
      picker.onValuesChanged!(['sam'], DComboboxChangeReason.itemPress);
      await tester.pump();
      expect(composer.target, isNot(same(target)));
      expect(composer.target.targetRecipients, 'sam');
      expect(_editable(tester).controller.text, 'sa');
      if (!mobile) expect(_option('sam'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('recipient target update preserves a pending request on '
        '${mobile ? 'mobile' : 'desktop'}', (tester) async {
      final pending = Completer<FoundUsersAndGroups>();
      final composer = await _pump(
        tester,
        mobile: mobile,
        api: _RecipientApi(pending),
        recipients: 'alex',
      );
      await _findSam(tester, mobile: mobile);
      await tester.enterText(_input, 'alice');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      composer.setRecipients(['alex', 'sam']);
      await tester.pump();
      expect(_editable(tester).controller.text, 'alice');
      pending.complete(const FoundUsersAndGroups(users: [_alice]));
      await tester.pumpAndSettle();
      expect(_option('alice'), findsOneWidget);
      await tester.tap(_option('alice'));
      await tester.pumpAndSettle();
      expect(composer.target.targetRecipients, 'alex,sam,alice');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'retired recipient row cannot select for replacement composer on '
      '${mobile ? 'mobile' : 'desktop'}',
      (tester) async {
        final original = _composer();
        final replacement = _composer();
        final source = ValueNotifier(original);
        addTearDown(source.dispose);
        addTearDown(replacement.dispose);
        await _pump(
          tester,
          mobile: mobile,
          api: _RecipientApi(Completer<FoundUsersAndGroups>()),
          composerSource: source,
        );
        await _findSam(tester, mobile: mobile);
        final picker = tester.widget<DCombobox<String>>(
          find.byKey(const ValueKey('composer-private-message-recipients')),
        );
        source.value = replacement;
        await tester.pumpAndSettle();
        picker.onValuesChanged!(['sam'], DComboboxChangeReason.itemPress);
        expect(original.target.targetRecipients, isEmpty);
        expect(replacement.target.targetRecipients, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    for (final duringLookup in [false, true]) {
      testWidgets('recipient account retirement cancels old lookup on '
          '${mobile ? 'mobile' : 'desktop'} '
          '${duringLookup ? 'during lookup' : 'during debounce'}', (
        tester,
      ) async {
        final pending = Completer<FoundUsersAndGroups>();
        final api = _RecipientApi(pending);
        final composer = await _pump(tester, mobile: mobile, api: api);
        await _findSam(tester, mobile: mobile);
        await tester.enterText(_input, 'alice');
        if (duringLookup) {
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
        }
        final shell = ShellScope.read(
          tester.element(find.byType(ComposerRecipients)),
        );
        shell.lifecycle.invalidate(_site);
        await tester.pumpAndSettle();
        pending.complete(const FoundUsersAndGroups(users: [_alice]));
        await tester.pumpAndSettle();
        expect(
          api.terms.where((term) => term == 'alice').length,
          duringLookup ? 1 : 0,
        );
        if (mobile) {
          await tester.tap(find.byKey(const ValueKey('composer-recipients')));
          await tester.pumpAndSettle();
        }
        expect(_editable(tester).controller.text, isEmpty);
        expect(_option('alice'), findsNothing);
        expect(composer.target.targetRecipients, isEmpty);
        await _findSam(tester, mobile: false);
        expect(tester.takeException(), isNull);
      });
    }

    for (final duringLookup in [false, true]) {
      testWidgets('recipient Enter rejects old results on '
          '${mobile ? 'mobile' : 'desktop'} '
          '${duringLookup ? 'during lookup' : 'during debounce'}', (
        tester,
      ) async {
        final pending = Completer<FoundUsersAndGroups>();
        final api = _RecipientApi(pending);
        final composer = await _pump(tester, mobile: mobile, api: api);
        await _findSam(tester, mobile: mobile);

        await tester.enterText(_input, 'alice');
        if (duringLookup) {
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(api.terms, contains('alice'));
        }
        // The debounce case intentionally attempts selection before a rebuild.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(composer.target.targetRecipients, '');
        await tester.pump();
        expect(_editable(tester).controller.text, 'alice');

        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(api.terms, contains('alice'));
        pending.complete(const FoundUsersAndGroups(users: [_alice]));
        await tester.pumpAndSettle();
        expect(_option('sam'), findsNothing);
        await tester.tap(_option('alice'));
        await tester.pump();
        expect(composer.target.targetRecipients, 'alice');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('recipient click rejects an old row before rebuild on '
        '${mobile ? 'mobile' : 'desktop'}', (tester) async {
      final pending = Completer<FoundUsersAndGroups>();
      final api = _RecipientApi(pending);
      final composer = await _pump(tester, mobile: mobile, api: api);
      await _findSam(tester, mobile: mobile);
      await tester.enterText(_input, 'alice');
      await tester.tap(_option('sam'));
      expect(composer.target.targetRecipients, '');
      await tester.pump();
      expect(_editable(tester).controller.text, 'alice');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      pending.complete(const FoundUsersAndGroups(users: [_alice]));
      await tester.pumpAndSettle();
      await tester.tap(_option('alice'));
      await tester.pump();
      expect(composer.target.targetRecipients, 'alice');
      expect(tester.takeException(), isNull);
    });

    testWidgets('selected users and groups survive another recipient search on '
        '${mobile ? 'mobile' : 'desktop'}', (tester) async {
      final pending = Completer<FoundUsersAndGroups>();
      final api = _RecipientApi(pending);
      final composer = await _pump(
        tester,
        mobile: mobile,
        api: api,
        recipients: 'alex,team',
      );
      await _findSam(tester, mobile: mobile);
      await tester.enterText(_input, 'alice');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(composer.target.targetRecipients, 'alex,team');
      pending.complete(const FoundUsersAndGroups(users: [_alice]));
      await tester.pumpAndSettle();
      await tester.tap(_option('alice'));
      await tester.pumpAndSettle();
      expect(composer.target.targetRecipients, 'alex,team,alice');
      expect(composer.draft.recipients, 'alex,team,alice');

      if (mobile) {
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(DSheetContent), findsNothing);
        await tester.tap(find.byKey(const ValueKey('composer-recipients')));
        await tester.pumpAndSettle();
        for (final name in ['alex', 'team', 'alice']) {
          expect(find.bySemanticsLabel('Remove $name'), findsOneWidget);
        }
        await tester.tap(find.bySemanticsLabel('Remove team'));
        await tester.pumpAndSettle();
        expect(composer.target.targetRecipients, 'alex,alice');
      } else {
        final picker = tester.widget<DCombobox<String>>(
          find.byKey(const ValueKey('composer-private-message-recipients')),
        );
        expect(picker.controlledValues, ['alex', 'team', 'alice']);
      }
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _captureRecipient(String name) async {
  const directory = String.fromEnvironment('RECIPIENT_REACH_CAPTURE');
  if (directory.isEmpty) return;
  final binding = TestWidgetsFlutterBinding.instance;
  final builder = ui.SceneBuilder();
  binding.renderViews.first.debugLayer!.addToScene(builder);
  final scene = builder.build();
  final image = await scene.toImage(390, 800);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await File('$directory/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  image.dispose();
  scene.dispose();
}

EditableText _editable(WidgetTester tester) => tester.widget<EditableText>(
  find.descendant(of: _input, matching: find.byType(EditableText)),
);

Future<void> _findSam(WidgetTester tester, {required bool mobile}) async {
  if (mobile) {
    await tester.tap(find.byKey(const ValueKey('composer-recipients')));
    await tester.pumpAndSettle();
  }
  await tester.enterText(_input, 'sa');
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
  expect(_option('sam'), findsOneWidget);
}

ComposerController _composer({
  String siteUrl = _site,
  String recipients = '',
}) => ComposerController(
  PrivateMessageComposerTarget(
    siteUrl: siteUrl,
    topicTitle: 'New message',
    targetRecipients: recipients,
  ),
);

ShellController _shell(_RecipientApi api, {bool signedIn = false}) =>
    ShellController(
      instanceStore: FakeInstanceStore([
        if (signedIn)
          instance(
            'meta.discourse.org',
          ).copyWith(user: const DiscourseUser(id: 1, username: 'sender')),
      ]),
      api: api,
      authenticator: FakeAuthenticator()..keys[_site] = 'test-api-key',
      drafts: FakeDraftStore(),
      trackers: FakeSiteTracker.reset(),
    );

Future<ComposerController> _pump(
  WidgetTester tester, {
  required bool mobile,
  required _RecipientApi api,
  String recipients = '',
  ValueNotifier<ComposerController>? composerSource,
  ValueNotifier<ShellController>? shellSource,
}) async {
  if (const String.fromEnvironment('RECIPIENT_REACH_CAPTURE').isNotEmpty) {
    await tester.runAsync(() async {
      await (FontLoader(
        'Lato',
      )..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))).load();
    });
  }
  tester.view.physicalSize = Size(mobile ? 390 : 1180, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final composer = composerSource?.value ?? _composer(recipients: recipients);
  final shell = shellSource?.value ?? _shell(api);
  await shell.load();
  addTearDown(composer.dispose);
  addTearDown(shell.dispose);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light.copyWith(
        platform: mobile ? TargetPlatform.iOS : TargetPlatform.macOS,
        textTheme:
            const String.fromEnvironment('RECIPIENT_ROW_CAPTURE').isEmpty &&
                const String.fromEnvironment('RECIPIENT_REACH_CAPTURE').isEmpty
            ? AppTheme.light.textTheme
            : AppTheme.light.textTheme.apply(fontFamily: 'Lato'),
      ),
      home: ListenableBuilder(
        listenable: shellSource ?? shell,
        builder: (_, _) => ShellScope(
          controller: shellSource?.value ?? shell,
          child: Scaffold(
            body: ListenableBuilder(
              listenable: composerSource ?? composer,
              builder: (_, _) {
                final current = composerSource?.value ?? composer;
                return ListenableBuilder(
                  listenable: current,
                  builder: (_, _) => ComposerRecipients(composer: current),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return composer;
}

class _RecipientApi extends FakeDiscourseApi {
  _RecipientApi(this.pending, {this.defaults, super.user});

  final Completer<FoundUsersAndGroups> pending;
  final Completer<FoundUsersAndGroups>? defaults;
  final List<String> terms = [];
  final List<String> sites = [];
  final groupReads = <({int offset, int limit})>[];

  @override
  Future<Map<String, dynamic>> pluginGetJson({
    required String siteUrl,
    required String path,
    required String? apiKey,
    String? clientId,
  }) {
    final uri = Uri.parse(path);
    if (uri.path == '/groups/team/members.json') {
      final offset = int.parse(uri.queryParameters['offset']!);
      final limit = int.parse(uri.queryParameters['limit']!);
      groupReads.add((offset: offset, limit: limit));
      const members = [
        {'id': 1, 'username': 'sender'},
        {'id': 2, 'username': 'sam'},
        {'id': 3, 'username': 'mira'},
        {'id': 4, 'username': 'lena'},
      ];
      final pageSize = limit == 1 ? 1 : 2;
      return Future.value({
        'members': members.skip(offset).take(pageSize).toList(),
        'meta': {'total': members.length, 'offset': offset, 'limit': pageSize},
      });
    }
    return super.pluginGetJson(
      siteUrl: siteUrl,
      path: path,
      apiKey: apiKey,
      clientId: clientId,
    );
  }

  @override
  Future<FoundUsersAndGroups> searchUsersAndGroups({
    required String siteUrl,
    required String term,
    int limit = 6,
    String? apiKey,
    String? clientId,
  }) async {
    terms.add(term);
    sites.add(siteUrl);
    return switch (term) {
      '' when defaults != null => defaults!.future,
      'sa' || 'sam' => const FoundUsersAndGroups(users: [_sam]),
      'alice' => pending.future,
      'team' => const FoundUsersAndGroups(groups: [FoundGroup(name: 'team')]),
      _ => const FoundUsersAndGroups(),
    };
  }
}
