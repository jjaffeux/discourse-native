import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:discourse_native/discourse_plugin_sdk.dart'
    show InstalledPlugins, PluginInstaller, PluginManifest;
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/calendar_day.dart';
import 'package:discourse_native/src/models/badge.dart';
import 'package:discourse_native/src/models/content_route.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/plugin_data.dart';
import 'package:discourse_native/src/models/site_config.dart';
import 'package:discourse_native/src/models/user_card.dart';
import 'package:discourse_native/src/plugins/chat/chat_user_card.dart';
import 'package:discourse_native/src/plugins/voice/voice_module.dart';
import 'package:discourse_native/src/plugins/voice/voice_user_card.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/user_card.dart';
import 'package:discourse_native/src/shell/user_card_target.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bundled_plugins.dart';
import 'support/fake_image_http_client.dart';
import 'support/fakes.dart';
import 'support/user_metadata_plugin.dart';

const _siteUrl = 'https://meta.example';
const _foot = 34.0;
const _profile = UserCard(
  username: 'sam',
  name: 'Sam Example',
  title: 'Community member',
  bioExcerpt: '<p>Builds things with the community.</p>',
  location: 'Paris',
);
final _surface = find.byKey(const ValueKey('user-card-surface'));
final _target = find.byType(UserCardTarget);

/// Also run on the native renderer, where the glass lens samples the backdrop.
void userCardBackdropTests({bool slowAnimations = false}) {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      testWidgets(
        'cached ${platform.name} card preserves its material while opening and closing (flat, dark: $dark)',
        (tester) async {
          final previousTimeDilation = timeDilation;
          if (slowAnimations) timeDilation = 5;
          try {
            final api = await _pumpTarget(
              tester,
              platform: platform,
              size: const Size(390, 844),
              dark: dark,
            );
            ShellScope.read(
              tester.element(_target),
            ).store.put(_siteUrl, _profile);

            void checkMaterial() {
              expect(_surface, findsOneWidget);
              expect(find.text('Sam Example'), findsOneWidget);
              expect(find.byType(DSkeletonRegion), findsNothing);
              expect(api.requests, isEmpty);
              final material = tester.widget<Material>(
                find
                    .descendant(of: _surface, matching: find.byType(Material))
                    .first,
              );
              expect(material.color, isNotNull);
              expect(
                find.ancestor(
                  of: _surface,
                  matching: find.byType(FadeTransition),
                ),
                findsNothing,
                reason:
                    'the adaptive sheet moves its complete material without fading the card',
              );
              expect(tester.takeException(), isNull);
            }

            await tester.tap(_target);
            await tester.pump();

            await tester.pump();
            await tester.pump(const Duration(milliseconds: 16));
            checkMaterial();
            final entering = tester.getRect(_surface);
            await tester.pump(const Duration(milliseconds: 16));
            checkMaterial();
            expect(tester.getRect(_surface).top, lessThan(entering.top));
            await _captureCard(
              tester,
              'transition-${platform.name}-flat-$dark-enter',
            );
            await tester.pumpAndSettle();
            final resting = tester.getRect(_surface);
            expect(resting.top, lessThan(entering.top));

            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 16));
            checkMaterial();
            expect(tester.getRect(_surface).top, greaterThan(resting.top));
            await _captureCard(
              tester,
              'transition-${platform.name}-flat-$dark-exit',
            );
            await tester.pumpAndSettle();
            expect(_surface, findsNothing);
            expect(tester.takeException(), isNull);
          } finally {
            timeDilation = previousTimeDilation;
          }
        },
      );
    }
  }
}

void main() {
  setUpAll(() async {
    await (FontLoader('Lato')
          ..addFont(rootBundle.load('assets/fonts/Lato-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Lato-Bold.ttf')))
        .load();
  });
  userCardBackdropTests();
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'plugin metadata renders in ${platform.name} card and closes it',
      (tester) async {
        await _pumpTarget(
          tester,
          platform: platform,
          cardPlugins: PluginInstaller.install(
            const PluginManifest([userMetadataTestModule]),
          ),
        );
        ShellScope.read(tester.element(_target)).store.put(_siteUrl, _profile);
        await tester.tap(_target);
        await tester.pumpAndSettle();
        final metadata = find.descendant(
          of: _surface,
          matching: find.text(
            'Card metadata sam: Community member user-metadata-test/user-metadata-test',
          ),
        );
        expect(metadata, findsOneWidget);
        await tester.tap(
          find.descendant(of: _surface, matching: find.text('Close metadata')),
        );
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
      },
    );
  }
  testWidgets('passive hover preview includes owner-scoped metadata', (
    tester,
  ) async {
    await _pumpTarget(
      tester,
      cardPlugins: PluginInstaller.install(
        const PluginManifest([userMetadataTestModule]),
      ),
    );
    ShellScope.read(tester.element(_target)).store.put(_siteUrl, _profile);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_target));
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Card metadata sam: Community member user-metadata-test/user-metadata-test',
      ),
      findsOneWidget,
    );
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });
  testWidgets(
    'phone card loads on its rest line with its activity hint, eases its height and its expanded header keeps every action',
    (tester) async {
      tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.reset);
      const reader = DiscourseUser(
        id: 7,
        username: 'reader',
        canSendPrivateMessages: true,
      );
      final api = await _pumpTarget(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(390, 844),
        dark: true,
        currentUser: reader,
        safeBottom: _foot,
        cardPlugins: PluginInstaller.install(
          PluginManifest([
            ...bundledWidgetTestManifest.modules,
            const VoiceModule(),
          ]),
        ),
      );
      await _open(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final loadingTop = tester.getTopLeft(_surface).dy;
      await tester.pump(const Duration(milliseconds: 1400));
      expect(
        tester.getTopLeft(_surface).dy,
        loadingTop,
        reason: 'The sheet does not peek at activity while it is loading',
      );
      final loadingRest = tester
          .getBottomLeft(
            find
                .descendant(
                  of: find.byType(DSheetFooterSurface),
                  matching: find.byType(DSkeleton),
                )
                .first,
          )
          .dy;
      final hint = find.byType(DSheetSwipeHint);
      expect(
        tester.getBottomLeft(hint).dy,
        lessThanOrEqualTo(844 - 34),
        reason: 'The activity hint shows above the foot while loading',
      );
      api.requests.single.complete(
        UserCard(
          username: 'sam',
          id: 8,
          name: 'Silas Vance',
          title: 'Pool Champion',
          canSendPrivateMessage: true,
          location: 'USA',
          createdAt: DateTime(2025, 8),
          timeRead: 9 * Duration.secondsPerDay,
          plugins: PluginData.none
              .withValue(chatUserCardKey, const ChatUserCardData(canChat: true))
              .withValue(
                voiceUserCardKey,
                const VoiceUserCardData(canCall: true),
              ),
        ),
      );
      final message = find.widgetWithText(DButton, 'Message');
      final placements = <double>[];
      final tops = [loadingTop];
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (message.evaluate().isNotEmpty) {
          placements.add(tester.getBottomLeft(message).dy);
          tops.add(tester.getTopLeft(_surface).dy);
        }
      }
      await tester.pumpAndSettle();
      final rest = tester.getBottomLeft(message).dy;
      expect(
        tester.getBottomLeft(hint).dy,
        lessThanOrEqualTo(844 - 34),
        reason: 'The activity hint shows above the foot at rest',
      );
      expect(placements, isNotEmpty);
      expect(
        [loadingRest, ...placements],
        everyElement(closeTo(rest, .5)),
        reason: 'The placeholder and the card rest on one action line',
      );
      for (var frame = 1; frame < tops.length; frame++) {
        expect(
          (tops[frame] - tops[frame - 1]).abs(),
          lessThan(8),
          reason: 'The top edge eases to the card height: $tops',
        );
      }

      final sheetFill = tester
          .widget<DSheetGround>(
            find.descendant(of: _surface, matching: find.byType(DSheetGround)),
          )
          .color;
      final actionRow = find.ancestor(
        of: message,
        matching: find.byType(DSheetFooterSurface),
      );
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(of: actionRow, matching: find.byType(ColoredBox)),
            )
            .color,
        sheetFill,
      );
      final chat = tester.widget<DButton>(find.widgetWithText(DButton, 'Chat'));
      expect(chat.backgroundColor, isNot(sheetFill));

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Silas Vance')),
      );
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -1000));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('user-card-compact-header'));
      for (final action in ['chat', 'call']) {
        expect(
          find.descendant(
            of: header,
            matching: find.byKey(ValueKey('user-card-$action-sam')),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mobile card actions, banner, facts and badges match in both materials',
    (tester) async {
      final cardPlugins = PluginInstaller.install(
        PluginManifest([
          ...bundledWidgetTestManifest.modules,
          const VoiceModule(),
        ]),
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 400, 132),
        Paint()..color = const Color(0xffd9b668),
      );
      canvas.drawCircle(
        const Offset(300, 22),
        26,
        Paint()..color = const Color(0xffdce3eb),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 58)
          ..lineTo(70, 90)
          ..lineTo(190, 60)
          ..lineTo(300, 90)
          ..lineTo(400, 72)
          ..lineTo(400, 132)
          ..lineTo(0, 132)
          ..close(),
        Paint()..color = const Color(0xff82738c),
      );
      final picture = recorder.endRecording();
      final image = await tester.runAsync(() => picture.toImage(400, 132));
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.png),
      );
      image!.dispose();
      picture.dispose();
      debugNetworkImageHttpClientProvider = () =>
          FakeImageHttpClient(bytes!.buffer.asUint8List());
      addTearDown(() => debugNetworkImageHttpClientProvider = null);
      const reader = DiscourseUser(
        id: 7,
        username: 'reader',
        canSendPrivateMessages: true,
      );
      for (final dark in [false, true]) {
        for (final scale in [1.0, 2.0]) {
          final api = await _pumpTarget(
            tester,
            platform: TargetPlatform.iOS,
            size: const Size(390, 844),
            dark: dark,
            scale: scale,
            currentUser: reader,
            safeBottom: _foot,
            cardPlugins: cardPlugins,
          );
          await _open(tester);
          api.requests.single.complete(
            UserCard(
              username: 'sam',
              id: 8,
              name: 'Silas Vance',
              cardBackgroundUrl: 'https://meta.example/banner.png',
              canSendPrivateMessage: true,
              bioExcerpt: '<p>Will happily talk switches for an hour.</p>',
              timezone: 'America/Los_Angeles',
              location: 'Portland, OR',
              createdAt: DateTime(2017, 6, 1),
              lastPostedAt: DateTime.now().subtract(const Duration(days: 20)),
              timeRead: 30 * Duration.secondsPerDay,
              badgeCount: 29,
              featuredBadges: const [
                UserCardBadge(
                  id: 1,
                  name: 'Great reply',
                  icon: 'reply',
                  tier: BadgeTier.gold,
                ),
                UserCardBadge(id: 2, name: 'Autobiographer', icon: 'user'),
                UserCardBadge(
                  id: 3,
                  name: 'Popular link',
                  icon: 'link',
                  tier: BadgeTier.silver,
                ),
              ],
              plugins: PluginData.none
                  .withValue(
                    chatUserCardKey,
                    const ChatUserCardData(canChat: true),
                  )
                  .withValue(
                    voiceUserCardKey,
                    const VoiceUserCardData(canCall: true),
                  ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.runAsync(
            () => precacheImage(
              tester
                  .widget<Image>(
                    find.descendant(of: _surface, matching: find.byType(Image)),
                  )
                  .image,
              tester.element(_surface),
            ),
          );
          await tester.pumpAndSettle();
          _expectPhoneCardAtViewportFoot(tester, safeBottom: _foot);
          expect(find.text('Silas Vance'), findsOneWidget);
          expect(find.text('Message'), findsOneWidget);
          expect(find.text('Chat'), findsOneWidget);
          expect(find.text('Call'), findsOneWidget);
          final message = tester.getRect(
            find.widgetWithText(DButton, 'Message'),
          );
          for (final label in ['Chat', 'Call']) {
            final button = find.widgetWithText(DButton, label);
            final bounds = tester.getRect(button);
            expect(
              bounds.height,
              message.height,
              reason: '$label must match Message at $scale text scale',
            );
            expect(bounds.width, closeTo(message.width, .01));
            if (scale == 1) expect(bounds.top, message.top);
            final surface = find.descendant(
              of: button,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DecoratedBox &&
                    widget.decoration is DButtonDecoration,
              ),
            );
            expect(tester.getRect(surface), bounds);
          }
          expect(find.text('Portland, OR'), findsOneWidget);
          expect(
            find.text('Last post 20d', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.text('Joined Jun 2017', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.text('Read time 1mon', findRichText: true),
            findsOneWidget,
          );
          expect(find.widgetWithText(DBadge, '+26'), findsOneWidget);
          final semantics = tester.ensureSemantics();
          try {
            expect(find.bySemanticsLabel('26 more badges'), findsOneWidget);
          } finally {
            semantics.dispose();
          }
          final handle = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.byKey(const ValueKey('sheet-drag-handle')),
              matching: find.byType(DecoratedBox),
            ),
          );
          expect(
            (handle.decoration as BoxDecoration).color,
            Colors.white.withValues(alpha: .9),
          );
          for (final label in [
            'Great reply',
            'Autobiographer',
            'Popular link',
          ]) {
            final badge = find.widgetWithText(DBadge, label);
            expect(tester.getSize(badge).height, 26 + (scale - 1) * 18);
          }
          await _captureCard(tester, 'flat-${dark ? 'dark' : 'light'}-$scale');
          expect(tester.takeException(), isNull);
          await tester.drag(
            find.byKey(const ValueKey('sheet-drag-handle')),
            Offset(0, scale == 1 ? 180 : 400),
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          expect(_surface, findsNothing);
        }
      }
      debugNetworkImageHttpClientProvider = null;
    },
  );

  for (final permitted in [false, true]) {
    testWidgets(
      'mobile Message ${permitted ? 'opens the addressed draft' : 'respects a denied permission'}',
      (tester) async {
        const reader = DiscourseUser(
          id: 7,
          username: 'reader',
          canSendPrivateMessages: true,
        );
        final api = await _pumpTarget(
          tester,
          platform: TargetPlatform.iOS,
          currentUser: reader,
        );
        final shell = ShellScope.read(tester.element(_target));
        await _open(tester);
        api.requests.single.complete(
          UserCard(username: 'sam', id: 8, canSendPrivateMessage: permitted),
        );
        await tester.pumpAndSettle();
        if (permitted) {
          await tester.tap(find.text('Message'));
          await tester.pumpAndSettle();
          expect(_surface, findsNothing);
          expect(shell.visibleComposer?.target.targetRecipients, 'sam');
        } else {
          expect(find.text('Message'), findsNothing);
          expect(shell.visibleComposer, isNull);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('mobile View profile closes the card and opens the page', (
    tester,
  ) async {
    final api = await _pumpTarget(tester, platform: TargetPlatform.iOS);
    final shell = ShellScope.read(tester.element(_target));
    await _open(tester);
    api.requests.single.complete(_profile);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('View profile'));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(
      shell.currentContent?.sameDestinationAs(
        ContentRoute.userProfile(username: _profile.username),
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '${platform.name} card fills the viewport foot with swipe dismissal',
      (tester) async {
        final api = await _pumpTarget(
          tester,
          platform: platform,
          size: const Size(390, 844),
        );
        var completed = false;
        unawaited(
          showUserCard(
            context: tester.element(_target),
            username: 'sam',
            siteUrl: _siteUrl,
          ).then((_) => completed = true),
        );
        await _pumpOpen(tester);
        expect(tester.widget(_surface), isA<DSheetContent>());
        expect(find.byType(DPopoverContent), findsNothing);
        final route = ModalRoute.of(tester.element(_surface))!;
        await tester.pump(route.transitionDuration);
        final bounds = tester.getRect(_surface);
        _expectPhoneCardAtViewportFoot(tester);
        final handle = find.byKey(const ValueKey('sheet-drag-handle'));
        await tester.drag(
          handle,
          const Offset(0, 12),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(tester.getRect(_surface), bounds);
        await tester.drag(
          handle,
          const Offset(0, 180),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
        expect(completed, isTrue);
        api.requests.single.complete(_profile);
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
        await _open(tester);
        expect(find.text('Sam Example'), findsOneWidget);
        expect(_surface, findsOneWidget);
        final ready = tester.getRect(_surface);
        await tester.dragFrom(
          Offset(ready.center.dx, ready.top - 40),
          const Offset(0, 220),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
        await _open(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_surface, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('loading and ready cards stay compact on a tall desktop', (
    tester,
  ) async {
    final api = await _pumpTarget(tester, size: const Size(1800, 1100));
    final semantics = tester.ensureSemantics();
    try {
      await _open(tester);

      expect(tester.widget(_surface), isA<DPopoverContent>());
      expect(tester.getSize(_surface).width, 340);
      expect(tester.getSize(_surface).height, inInclusiveRange(180, 240));
      expect(tester.getRect(_surface).top, tester.getRect(_target).bottom + 8);
      expect(find.byType(DSkeletonRegion), findsOneWidget);
      expect(find.bySemanticsLabel('Loading profile'), findsOneWidget);
      expect(find.byType(DSpinner), findsNothing);

      api.requests.single.complete(_profile);
      await tester.pumpAndSettle();

      expect(find.byType(DSkeletonRegion), findsNothing);
      expect(find.text('Sam Example'), findsOneWidget);
      expect(find.text('View profile'), findsOneWidget);
      expect(tester.getSize(_surface).width, 340);
      expect(tester.getSize(_surface).height, lessThan(300));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('metadata names the reader\'s months and the web\'s read time', (
    tester,
  ) async {
    final api = await _pumpTarget(tester);
    await _open(tester);
    // Both are still the previous month, and the join the previous year, from
    // UTC-4 westward. A UTC run cannot tell the two apart;
    // TZ=America/Los_Angeles can.
    final lastPostedAt = DateTime.utc(2026, 9, 1, 3);
    final createdAt = DateTime.utc(2024, 1, 1, 3);
    api.requests.single.complete(
      UserCard(
        username: 'sam',
        createdAt: createdAt,
        lastPostedAt: lastPostedAt,
        timeRead: 100 * Duration.secondsPerHour,
      ),
    );
    await tester.pumpAndSettle();

    String month(DateTime at) {
      final day = calendarDay(at)!;
      return '${shortMonthName(day.month)} ${day.year}';
    }

    expect(
      find.text('Last post ${month(lastPostedAt)}', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Joined ${month(createdAt)}', findRichText: true),
      findsOneWidget,
    );
    // The profile summary and the web both round 100 hours to days.
    expect(find.text('Time read 4d', findRichText: true), findsOneWidget);
  });

  testWidgets('failed cards remain compact and Retry restores the skeleton', (
    tester,
  ) async {
    final api = await _pumpTarget(tester);
    await _open(tester);
    api.requests.single.completeError(StateError('Unavailable'));
    await tester.pumpAndSettle();

    expect(find.text("Couldn't load @sam."), findsOneWidget);
    expect(tester.getSize(_surface).height, lessThan(200));
    expect(find.byType(DSkeletonRegion), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    expect(api.requests, hasLength(2));

    api.requests.last.complete(_profile);
    await tester.pumpAndSettle();
    expect(find.text('Sam Example'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  for (final dismissal in ['Escape', 'outside press']) {
    testWidgets('$dismissal closes a loading card and completes its future', (
      tester,
    ) async {
      final api = await _pumpTarget(tester);
      var closed = false;
      unawaited(
        showUserCard(
          context: tester.element(_target),
          username: 'sam',
          siteUrl: _siteUrl,
        ).then((_) => closed = true),
      );
      await _pumpOpen(tester);
      expect(_surface, findsOneWidget);

      if (dismissal == 'Escape') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.tapAt(const Offset(750, 550));
      }
      await tester.pumpAndSettle();
      expect(_surface, findsNothing);
      expect(closed, isTrue);

      api.requests.single.complete(_profile);
      await tester.pumpAndSettle();
      expect(_surface, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Escape restores keyboard focus to the profile target', (
    tester,
  ) async {
    final api = await _pumpTarget(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final action = tester.widget<DButton>(
      find.descendant(of: _target, matching: find.byType(DButton)),
    );
    expect(action.focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpOpen(tester);
    expect(_surface, findsOneWidget);
    api.requests.single.complete(_profile);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(action.focusNode!.hasFocus, isTrue);
  });

  group('card names follow the site policy', () {
    const namesFirst = SiteConfig(prioritizeUsernameInUx: false);

    for (final mobile in [false, true]) {
      final platform = mobile ? TargetPlatform.iOS : TargetPlatform.macOS;
      testWidgets('usernames first puts the full name beneath ($platform)', (
        tester,
      ) async {
        final api = await _pumpTarget(tester, platform: platform);
        await _open(tester);
        api.requests.single.complete(_profile);
        await tester.pumpAndSettle();
        final username = tester.getTopLeft(
          find.descendant(of: _surface, matching: find.text('sam')),
        );
        final fullName = tester.getTopLeft(
          find.descendant(of: _surface, matching: find.text('Sam Example')),
        );
        expect(username.dy, lessThan(fullName.dy));
        expect(find.text('@sam'), findsNothing);
      });

      testWidgets('names first puts the username beneath ($platform)', (
        tester,
      ) async {
        final api = await _pumpTarget(
          tester,
          platform: platform,
          siteConfig: namesFirst,
        );
        await _open(tester);
        api.requests.single.complete(_profile);
        await tester.pumpAndSettle();
        final fullName = tester.getTopLeft(
          find.descendant(of: _surface, matching: find.text('Sam Example')),
        );
        final username = tester.getTopLeft(
          find.descendant(of: _surface, matching: find.text('@sam')),
        );
        expect(fullName.dy, lessThan(username.dy));
      });
    }

    testWidgets('a card with no distinct name has one line', (tester) async {
      final api = await _pumpTarget(tester);
      await _open(tester);
      api.requests.single.complete(const UserCard(username: 'sam'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _surface, matching: find.text('sam')),
        findsOneWidget,
      );
      expect(find.text('@sam'), findsNothing);
    });

    testWidgets('names first titles the opened profile by the full name', (
      tester,
    ) async {
      final api = await _pumpTarget(tester, siteConfig: namesFirst);
      await _open(tester);
      api.requests.single.complete(_profile);
      await tester.pumpAndSettle();
      final shell = ShellScope.read(tester.element(_surface));
      await tester.tap(find.text('View profile'));
      await tester.pumpAndSettle();
      expect(shell.currentContent!.title, 'Sam Example');
    });
  });

  testWidgets(
    'View profile closes its own route and preserves a newer dialog',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final urls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') {
          urls.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = await _pumpTarget(tester);
      await _open(tester);
      api.requests.single.complete(_profile);
      await tester.pumpAndSettle();
      final context = tester.element(_surface);
      final navigator = Navigator.of(context);
      final shell = ShellScope.read(context);

      await tester.tap(find.text('View profile'));
      final dialog = showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Newer dialog')),
      );
      await tester.pumpAndSettle();
      expect(urls, isEmpty, reason: 'the profile opens in the app');
      final route = shell.currentContent!;
      expect(
        route.destination,
        isA<PageDestination>()
            .having((page) => page.page, 'page', CorePage.profile)
            .having((page) => page.username, 'username', 'sam'),
      );
      expect(route.title, 'sam');
      expect(find.text('Newer dialog'), findsOneWidget);
      expect(_surface, findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();
      await dialog;
      expect(_target, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cards stay inside the nearest nested navigator', (tester) async {
    await _pumpTarget(tester, nested: true);
    final viewport = tester.getRect(find.byType(Navigator).last);
    await _open(tester);
    final bounds = tester.getRect(_surface);
    expect(bounds.width, 336);
    expect(bounds.left, greaterThanOrEqualTo(viewport.left + 12));
    expect(bounds.right, lessThanOrEqualTo(viewport.right - 12));
    expect(bounds.top, tester.getRect(_target).bottom + 8);
    expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom - 12));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Navigator), findsNWidgets(2));
    expect(_target, findsOneWidget);
  });

  testWidgets('profile links with a large source still open and dismiss', (
    tester,
  ) async {
    await _pumpTarget(tester);
    expect(
      showUserCardForUrl(
        tester.element(find.byType(Scaffold)),
        '$_siteUrl/u/sam',
      ),
      isTrue,
    );
    await _pumpOpen(tester);
    expect(tester.getSize(_surface).height, inInclusiveRange(180, 240));
    expect(tester.getSize(_surface).width, 340);
    await tester.tapAt(const Offset(750, 50));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long cards scroll within a narrow viewport at large text', (
    tester,
  ) async {
    final api = await _pumpTarget(
      tester,
      size: const Size(320, 420),
      scale: 2,
      dark: true,
    );
    await _open(tester);
    expect(tester.getSize(_surface).width, 296);
    api.requests.single.complete(
      UserCard(
        username: 'sam',
        name: 'Sam Example with a long display name',
        bioExcerpt: '<p>${List.filled(30, 'Community member.').join(' ')}</p>',
        badgeCount: 12,
      ),
    );
    await tester.pumpAndSettle();

    final bounds = tester.getRect(_surface);
    expect(bounds.left, greaterThanOrEqualTo(12));
    expect(bounds.right, lessThanOrEqualTo(308));
    expect(bounds.top, greaterThanOrEqualTo(12));
    expect(bounds.bottom, lessThanOrEqualTo(408));
    final scrollable = find
        .descendant(of: _surface, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(scrollable, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('12 badges').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (count, label) in [(1, '1 badge'), (2, '2 badges')]) {
    testWidgets('a card with $label counts them in agreement', (tester) async {
      final api = await _pumpTarget(tester, size: const Size(1800, 1100));
      await _open(tester);
      api.requests.single.complete(
        UserCard(username: 'sam', name: 'Sam Example', badgeCount: count),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: _surface, matching: find.text(label)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'hover preview has a small skeleton and shares the card request',
    (tester) async {
      final api = await _pumpTarget(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_target));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.byType(DSkeletonRegion), findsOneWidget);
      expect(
        tester.getSize(find.byType(DHoverCardContent)).height,
        lessThan(100),
      );
      expect(find.byType(DSpinner), findsNothing);
      await _open(tester);
      expect(find.byType(DHoverCardContent), findsNothing);
      expect(_surface, findsOneWidget);
      expect(api.requests, hasLength(1));
      api.requests.single.complete(_profile);
      await tester.pumpAndSettle();
      expect(find.text('Sam Example'), findsOneWidget);
    },
  );

  testWidgets('a failed hover preview loads again on the next hover', (
    tester,
  ) async {
    final api = await _pumpTarget(tester);
    const away = Offset(750, 550);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: away);
    Future<void> hover() async {
      await mouse.moveTo(tester.getCenter(_target));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
    }

    await hover();
    api.requests.single.completeError(StateError('Unavailable'));
    await tester.pump();
    expect(find.text("Couldn't load @sam."), findsOneWidget);
    expect(find.byType(DSkeletonRegion), findsNothing);

    await mouse.moveTo(away);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(DHoverCardContent), findsNothing);

    await hover();
    expect(api.requests, hasLength(2));
    expect(find.text("Couldn't load @sam."), findsNothing);
    expect(find.byType(DSkeletonRegion), findsOneWidget);
    api.requests.last.complete(_profile);
    await tester.pump();
    expect(find.text('Sam Example'), findsOneWidget);
    expect(find.byType(DSkeletonRegion), findsNothing);
  });
}

void _expectPhoneCardAtViewportFoot(
  WidgetTester tester, {
  double safeBottom = 0,
}) {
  final viewport = tester.getRect(
    find.byKey(const ValueKey('user-card-capture')),
  );
  final bounds = tester.getRect(_surface);
  expect(bounds.left, viewport.left);
  expect(bounds.right, viewport.right);
  final hint = find.byType(DSheetSwipeHint);
  if (hint.evaluate().isEmpty) {
    expect(bounds.bottom, viewport.bottom);
  } else {
    expect(bounds.bottom, greaterThanOrEqualTo(viewport.bottom));
    expect(
      tester.getTopLeft(hint).dy,
      lessThanOrEqualTo(viewport.bottom - safeBottom + .01),
      reason: 'the resting card ends clear of the home indicator',
    );
    return;
  }
  final contentViewport = find
      .descendant(
        of: _surface,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
        ),
      )
      .first;
  final contentBounds = tester.getRect(contentViewport);
  expect(
    contentBounds.bottom,
    lessThanOrEqualTo(viewport.bottom - safeBottom + .01),
    reason: 'the home-indicator area stays below the card contents',
  );
}

Future<_CardApi> _pumpTarget(
  WidgetTester tester, {
  Size size = const Size(800, 600),
  double scale = 1,
  bool dark = false,
  bool nested = false,
  TargetPlatform platform = TargetPlatform.macOS,
  DiscourseUser? currentUser,
  double safeBottom = 0,
  InstalledPlugins? cardPlugins,
  SiteConfig? siteConfig,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final api = _CardApi(
    user: currentUser,
    siteConfigs: siteConfig == null ? const {} : {_siteUrl: siteConfig},
  );
  final controller = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.example').copyWith(user: currentUser),
    ]),
    api: api,
    authenticator: FakeAuthenticator()..keys[_siteUrl] = 'key',
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    plugins: cardPlugins ?? (currentUser == null ? null : installedPlugins),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
  );
  await controller.load();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    UserCardOpenerScope(
      open: showUserCard,
      child: ShellScope(
        controller: controller,
        child: MaterialApp(
          theme: (dark ? AppTheme.dark : AppTheme.light).copyWith(
            platform: platform,
            textTheme: (dark ? AppTheme.dark : AppTheme.light).textTheme.apply(
              fontFamily: 'Lato',
            ),
          ),
          builder: (context, child) => RepaintBoundary(
            key: const ValueKey('user-card-capture'),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                viewPadding: EdgeInsets.only(bottom: safeBottom),
                padding: EdgeInsets.only(bottom: safeBottom),
              ),
              child: child!,
            ),
          ),
          home: nested
              ? Align(
                  alignment: Alignment.bottomRight,
                  child: SizedBox(
                    width: 360,
                    height: 500,
                    child: Navigator(
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (_) => const _TargetPage(),
                      ),
                    ),
                  ),
                )
              : const _TargetPage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

class _TargetPage extends StatelessWidget {
  const _TargetPage();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Padding(
      padding: EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: UserCardTarget(
          username: 'sam',
          siteUrl: _siteUrl,
          child: Text('Open Sam'),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_target);
  await _pumpOpen(tester);
}

Future<void> _pumpOpen(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

class _CardApi extends FakeDiscourseApi {
  _CardApi({super.user, super.siteConfigs});
  final requests = <Completer<UserCard>>[];

  @override
  Future<UserCard> userCard({
    required String siteUrl,
    required String username,
    String? apiKey,
    String? clientId,
  }) {
    final response = Completer<UserCard>();
    requests.add(response);
    return response.future;
  }
}

Future<void> _captureCard(WidgetTester tester, String name) async {
  final path =
      Platform.environment['USER_CARD_CAPTURE_DIR'] ??
      (const bool.fromEnvironment('USER_CARD_CAPTURE')
          ? '${Directory.systemTemp.path}/user-card-captures'
          : null);
  if (path == null) return;
  await tester.runAsync(() async {
    final image = await tester
        .renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('user-card-capture')),
        )
        .toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$path/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    if (const bool.fromEnvironment('USER_CARD_CAPTURE')) {
      debugPrint('USER_CARD_CAPTURE ${file.path}');
    }
    image.dispose();
  });
}
