import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/plugins/assign/assignment.dart';
import 'package:discourse_native/src/plugins/boards/boards_data.dart';
import 'package:discourse_native/src/ui/foundation/control_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/button_surface.dart';
import '../../support/fakes.dart';
import '../../support/shell_test_harness.dart';
import '../../support/topic_post_list.dart';

const _site = 'https://meta.discourse.org';

void main() {
  for (final size in [
    const Size(320, 844),
    const Size(430, 932),
    const Size(1000, 844),
  ]) {
    testWidgets(
      'Assign and Boards share the folded topic pill at ${size.width}',
      (tester) async {
        const user = DiscourseUser(id: 9, username: 'reader');
        final config = SiteConfig(
          plugins: PluginData.none.withValue(
            boardsSettingsKey,
            const BoardsSettings(enabled: true),
          ),
        );
        await pumpShell(
          tester,
          size,
          instances: [
            instance('meta.discourse.org').copyWith(user: user, config: config),
          ],
          authenticator: FakeAuthenticator()..keys[_site] = 'key',
          api: FakeDiscourseApi(
            user: user,
            siteConfigs: {_site: config},
            feeds: const {
              '/latest.json': [
                Topic(id: 7, title: 'Grouped plugin actions', slug: 'grouped'),
              ],
            },
            topics: {
              7: topicPayload(
                id: 7,
                title: 'Grouped plugin actions',
                canCreatePost: true,
                posts: [
                  for (var number = 1; number <= 30; number++)
                    Post(
                      id: 70 + number,
                      postNumber: number,
                      username: 'reader',
                      cooked: '<p>Post $number in a topic on two boards.</p>',
                    ),
                ],
                plugins: PluginData.none
                    .withValue(assignmentsDataKey, Assignments(canAssign: true))
                    .withValue(
                      boardsMembershipKey,
                      BoardMemberships.decode([
                        for (var id = 1; id <= 2; id++)
                          {
                            'board_id': id,
                            'board_name': 'Board $id',
                            'cards': [
                              {
                                'card_id': 100 + id,
                                'column_title': 'Backlog',
                                'column_color': '12b5d8',
                              },
                            ],
                          },
                      ]),
                    ),
              ),
            },
          ),
        );
        await tester.tap(find.byKey(const ValueKey('topic-card-7')));
        await tester.pumpAndSettle();
        final scroll = topicPostList(tester).controller!;
        scroll.jumpTo(1000);
        await tester.pumpAndSettle();
        scroll.position.pointerScroll(160);
        await tester.pumpAndSettle();
        expect(find.byType(DMobileDock), findsNothing);

        final boards = find.byKey(const ValueKey('boards-topic-header'));
        final assign = find.byKey(const Key('assign-topic-header'));
        final more = find.byKey(const ValueKey('topic-more-actions'));
        final progress = find.byKey(const ValueKey('topic-progress-button'));
        final reply = find.byKey(const ValueKey('mobile-topic-reply'));
        final bookmark = find.byKey(
          const ValueKey('topic-header-bookmark-button'),
        );
        final bell = find.byKey(
          const ValueKey('topic-header-notification-button'),
        );
        final group = find.ancestor(
          of: bookmark,
          matching: find.byType(DButtonGroup),
        );
        expect(find.descendant(of: group, matching: boards), findsOneWidget);
        expect(find.descendant(of: group, matching: assign), findsOneWidget);
        expect(find.descendant(of: group, matching: bell), findsOneWidget);
        final button = tester.widget<DButton>(boards);
        expect(button.variant, DButtonVariant.tool);
        expect(button.hasPopup, isTrue);
        Rect surface(Finder control) => tester.getRect(
          find.descendant(of: control, matching: find.byType(DControlArtwork)),
        );
        expect(surface(boards).height, surface(bookmark).height);
        expect(surface(assign).left, surface(bell).right);
        expect(surface(boards).left, surface(assign).right);
        expect(surface(boards).top, surface(bell).top);
        if (size.width >= 430) {
          expect(surface(more).center.dy, surface(progress).center.dy);
          expect(surface(progress).center.dy, surface(reply).center.dy);
          expect(surface(progress).left, greaterThan(surface(more).right));
        }
        for (final action in [assign, boards]) {
          final icon = find.descendant(
            of: action,
            matching: find.byType(DIcon),
          );
          expect(tester.getSize(icon).height, 15);
          expect(tester.getCenter(icon), surface(action).center);
        }
        for (final control in [
          bookmark,
          bell,
          assign,
          boards,
          more,
          progress,
          reply,
        ]) {
          final bounds = surface(control);
          expect(bounds.left, greaterThanOrEqualTo(12));
          expect(bounds.right, lessThanOrEqualTo(size.width - 12));
          expect(control.hitTestable(), findsOneWidget);
        }
        final artwork = buttonSurface(tester, of: boards);
        expect(artwork.color, Colors.transparent);
        expect(artwork.borderRadius.topLeft, Radius.zero);
        expect(artwork.borderRadius.topRight.x, greaterThan(0));

        await tester.tap(boards);
        await tester.pumpAndSettle();
        expect(find.text('Board 1 · Backlog'), findsOneWidget);
        expect(find.text('Board 2 · Backlog'), findsOneWidget);
        final membership = find.widgetWithText(DButton, 'Board 2 · Backlog');
        expect(tester.widget<DButton>(membership).variant, DButtonVariant.tool);
        expect(
          find.descendant(
            of: membership,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DIcon && widget.color == const Color(0xff12b5d8),
            ),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
