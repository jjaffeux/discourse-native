import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_native_icons.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_calendar.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_calendar_data.dart';
import 'package:discourse_native/src/plugins/discourse_events/event_data.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:discourse_native/src/ui/foundation/control_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/kalender.dart' as kalender;

import 'support/event_fixtures.dart';
import 'support/finders.dart';
import 'support/native_ui_evidence.dart';

void main() {
  late EventTestPorts ports;
  late EventCalendarPage page;
  late bool mine;
  final opened = <int>[];
  void resetCalendar() {
    ports = EventTestPorts();
    page = EventCalendarPage(EventCalendarView.month, DateTime.utc(2026, 9, 8));
    opened.clear();
    mine = false;
  }

  setUp(resetCalendar);
  tearDown(() => ports.close());

  EventCalendarEntry event(
    int id, {
    String? name,
    String? start,
    String? end,
    bool allDay = false,
    Map<String, Object?> metadata = const {},
    String? categoryName,
  }) => EventCalendarEntry.decode(
    PostEvent.decode({
      'id': id,
      'name': name ?? 'Event $id',
      'recurrence': 'every_week',
      'starts_at': start ?? '2026-09-08T09:00:00+02:00',
      'ends_at': end ?? '2026-09-08T10:00:00+02:00',
      'all_day': allDay,
      ...metadata,
    })!,
    zones: ports.zones,
    timezone: 'Europe/Paris',
    settings: const EventSettings(),
    categoryName: categoryName,
  )!;

  Future<void> pump(
    WidgetTester tester,
    List<EventCalendarEntry> events, {
    Size size = const Size(900, 900),
    double scale = 1,
    TargetPlatform platform = TargetPlatform.macOS,
    TextDirection direction = TextDirection.ltr,
    bool use24HourClock = false,
    bool dock = false,
  }) async {
    tester.view.reset();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: platform),
        builder: nativeUiEvidenceBuilder,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              final calendar = MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  alwaysUse24HourFormat: use24HourClock,
                ),
                child: Directionality(
                  textDirection: direction,
                  child: EventCalendar(
                    page: page,
                    events: events,
                    location: ports.zones.location('Europe/Paris')!,
                    onPageChanged: (value) => setState(() => page = value),
                    onOpen: (event) => opened.add(event.event.id),
                    mine: mine,
                    onMineChanged: (value) => setState(() => mine = value),
                    clock: eventTestNow,
                  ),
                ),
              );
              return dock
                  ? DScrollChrome(
                      identity: 'events-test',
                      floatingFooter: true,
                      footerBuilder: (_) => DButton(
                        label: const Text('Test dock'),
                        onPressed: () {},
                      ),
                      child: calendar,
                    )
                  : calendar;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'month grid positions timed events and bars across their actual days',
    (tester) async {
      await pump(tester, [
        event(1, name: 'Morning call'),
        event(
          2,
          name: 'Launch',
          start: '2026-09-14',
          end: '2026-09-17',
          allDay: true,
        ),
      ]);
      expect(find.byType(kalender.KalenderView), findsOneWidget);
      expect(find.byType(DKalenderTheme), findsOneWidget);
      expect(find.byType(DCalendarDayButton), findsWidgets);
      expect(find.text('September 2026'), findsOneWidget);
      expect(find.text('MON'), findsOneWidget);
      final call = find.textContaining('Morning call', findRichText: true);
      final launch = find.textContaining('Launch', findRichText: true);
      expect(call, findsOneWidget);
      expect(launch, findsOneWidget);
      double laneWidth(Finder label) => tester
          .getSize(
            find.ancestor(
              of: label,
              matching: find.byType(DCalendarEventAction),
            ),
          )
          .width;
      expect(laneWidth(launch), greaterThan(laneWidth(call) * 3));
      expect(
        tester.getTopLeft(launch).dy,
        greaterThan(tester.getTopLeft(call).dy),
      );
      await tester.tap(call);
      expect(opened, [1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('event lanes activate once with pointer, Enter and Space', (
    tester,
  ) async {
    await pump(tester, [event(1, name: 'Keyboard call')]);
    final label = find.textContaining('Keyboard call', findRichText: true);
    final action = find.ancestor(
      of: label,
      matching: find.byType(DCalendarEventAction),
    );
    final bounds = tester.getRect(action);
    await tester.tapAt(Offset(bounds.left - 1, bounds.center.dy));
    await tester.pump();
    expect(opened, isEmpty);
    await tester.tap(label);
    await tester.pump();
    expect(opened, [1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, [1, 1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(opened, [1, 1, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop search filters both month and schedule', (tester) async {
    await prepareNativeUiEvidence(tester);
    await pump(tester, [
      event(
        1,
        name: 'Launch review',
        categoryName: 'Product',
        metadata: const {
          'creator': {'username': 'alex', 'name': 'Alex Chen'},
        },
      ),
      event(2, name: 'Planning session', categoryName: 'Engineering'),
    ]);
    final input = find.byType(DInput);
    Finder matching(String label) =>
        find.textContaining(label, findRichText: true);
    expect(matching('Launch review'), findsWidgets);
    expect(matching('Planning session'), findsWidgets);

    await tester.enterText(input, '  PRODUCT launch chen ');
    await tester.pumpAndSettle();
    expect(matching('Launch review'), findsOneWidget);
    expect(matching('Planning session'), findsNothing);
    tester.view.physicalSize = const Size(1100, 900);
    await tester.pumpAndSettle();
    expect(matching('Launch review'), findsOneWidget);
    expect(matching('Planning session'), findsNothing);
    await captureNativeUi(tester, 'native-events-desktop-search');

    await tester.tap(find.byTooltip('Schedule'));
    await tester.pumpAndSettle();
    expect(matching('Launch review'), findsWidgets);
    expect(matching('Planning session'), findsNothing);
    await tester.enterText(input, 'no match');
    await tester.pumpAndSettle();
    expect(matching('Launch review'), findsNothing);
    expect(find.text('No events match your search.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(matching('Launch review'), findsWidgets);
    expect(matching('Planning session'), findsWidgets);
    await captureNativeUi(tester, 'native-events-desktop-schedule');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Events header preserves its layout and controls at each viewport',
    (tester) async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
        for (final width in [
          390.0,
          800.0,
          if (platform == TargetPlatform.iOS) 1300.0,
        ]) {
          await pump(
            tester,
            [event(1)],
            size: Size(width, 844),
            platform: platform,
          );
          final header = find.byKey(const ValueKey('event-calendar-header'));
          Finder button(String label) => find.ancestor(
            of: find.text(label),
            matching: find.byType(DButton),
          );
          Rect surface(Finder control) => tester.getRect(
            find.descendant(
              of: control,
              matching: find.byType(DControlArtwork),
            ),
          );
          final scope = tester.getRect(find.byType(DToggleGroup<bool>));
          final view = find.byType(DToggleGroup<EventCalendarView>);
          final previous = surface(find.byTooltip('Previous month'));
          final next = surface(find.byTooltip('Next month'));
          final title = tester.getRect(find.text('Events'));
          final period = tester.getRect(find.text('September 2026'));
          final search = tester.getRect(find.byType(DInputGroup));
          final phone = platform == TargetPlatform.iOS && width == 390;
          expect(search.left, closeTo(16, .01));
          expect(search.right, lessThan(scope.left));
          expect(search.center.dy, closeTo(scope.center.dy, 1));
          expect(search.top, closeTo(title.bottom + 16, .01));
          expect(
            find.descendant(of: header, matching: find.byType(DSeparator)),
            findsNothing,
          );
          expect(title.left, 16);
          expect(title.top, platform == TargetPlatform.iOS ? 12 : 20);
          expect(previous.left, closeTo(16, .01));
          expect(previous.top, greaterThan(search.bottom));
          expect(period.center.dy, closeTo(previous.center.dy, .01));
          if (phone) {
            expect(view, findsNothing);
            expect(find.text('Today'), findsNothing);
            expect(scope.right, closeTo(width - 16, .01));
            expect(next.right, closeTo(width - 16, .01));
            expect(period.center.dx, closeTo(width / 2, .01));
          } else {
            final viewBounds = tester.getRect(view);
            final today = surface(button('Today'));
            expect(viewBounds.center.dy, closeTo(scope.center.dy, 1));
            expect(viewBounds.right, closeTo(width - 16, .01));
            expect(today.right, closeTo(width - 16, .01));
            expect(today.left, greaterThan(next.right));
          }
          final calendar = tester.getRect(find.byType(kalender.KalenderView));
          if (platform == TargetPlatform.iOS && width == 390) {
            final panels = tester.getRect(find.byType(DCalendarDayPanels));
            expect(calendar.bottom, closeTo(panels.top, .01));
            expect(panels.bottom, 844);
          } else {
            expect(calendar.bottom, platform == TargetPlatform.iOS ? 844 : 828);
          }
          final headingStyle = DefaultTextStyle.of(
            tester.element(find.text('Events')),
          ).style;
          expect(headingStyle.fontSize, 22);
          expect(headingStyle.fontWeight, FontWeight.w700);
          final periodStyle = tester
              .widget<Text>(find.text('September 2026'))
              .style!;
          expect(periodStyle.fontSize, 13.5);
          expect(periodStyle.fontWeight, FontWeight.w600);
          expect(
            find.byTooltip(
              platform == TargetPlatform.iOS ? 'All' : 'All events',
            ),
            findsOneWidget,
          );
          expect(
            find.byTooltip(
              platform == TargetPlatform.iOS ? 'Going' : 'My events',
            ),
            findsOneWidget,
          );
          if (!phone) {
            await tester.tap(find.byTooltip('Schedule'));
            await tester.pumpAndSettle();
            expect(page.view, EventCalendarView.schedule);
            expect(
              tester.getRect(find.byType(kalender.ScheduleBody)).bottom,
              platform == TargetPlatform.iOS ? 844 : 844 - 16,
            );
          }
          await tester.tap(find.byTooltip('Next month'));
          await tester.pumpAndSettle();
          expect(find.text('October 2026'), findsOneWidget);
          if (phone) {
            await tester.tap(find.byTooltip('Previous month'));
          } else {
            await tester.tap(find.text('Today').hitTestable());
          }
          await tester.pumpAndSettle();
          expect(page.date, DateTime.utc(2026, 9, phone ? 1 : 8));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          ports.close();
          resetCalendar();
        }
      }
    },
  );

  testWidgets(
    'crowded months fit the window and list every hidden event in a popover',
    (tester) async {
      await pump(tester, [for (var id = 1; id <= 30; id++) event(id)]);
      final calendar = tester.getRect(find.byType(kalender.KalenderView));
      final lastWeek = tester.getRect(
        find.bySemanticsLabel('Wednesday, September 30, 2026'),
      );
      expect(lastWeek.bottom, lessThanOrEqualTo(calendar.bottom));
      final more = find.textContaining(RegExp(r'^\+\d+ more$'));
      expect(more, findsOneWidget);
      final hidden = int.parse(
        RegExp(r'\d+').firstMatch(tester.widget<Text>(more).data!)![0]!,
      );
      expect(
        find.textContaining('Event ', findRichText: true),
        findsNWidgets(30 - hidden),
      );
      expect(30 - hidden, 3);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.byType(DPopoverContent), findsOneWidget);
      expect(find.byType(DDialogContent), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Event 30'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(DPopoverContent),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await tester.tap(find.text('Event 30'));
      await tester.pumpAndSettle();
      expect(opened, [30]);
      expect(find.byType(DPopoverContent), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop month has labeled bars in one grid at wide widths', (
    tester,
  ) async {
    await pump(tester, [
      event(1, name: 'Weekly sync'),
      event(
        2,
        name: 'Already ongoing',
        start: '2026-08-31',
        end: '2026-09-02',
        allDay: true,
      ),
      event(
        3,
        name: 'Next month only',
        start: '2026-10-01',
        end: '2026-10-01',
        allDay: true,
      ),
    ], size: const Size(1300, 900));
    final title = find.text('Weekly sync');
    final lane = find.ancestor(
      of: title,
      matching: find.byType(DCalendarEventAction),
    );
    expect(title, findsOneWidget);
    expect(lane, findsOneWidget);
    expect(find.byType(DKalenderCompactMonthBody), findsNothing);
    expect(find.byType(kalender.MonthGrid), findsNothing);
    expect(find.bySemanticsLabel('Sunday, October 4, 2026'), findsNothing);
    expect(find.text('Next month only'), findsNothing);
    final firstOfMonth = find.bySemanticsLabel('Tuesday, September 1, 2026');
    final continuation = find.ancestor(
      of: find.text('…Already ongoing'),
      matching: find.byType(DCalendarEventAction),
    );
    expect(
      tester.getTopLeft(continuation).dx,
      greaterThan(tester.getTopLeft(firstOfMonth).dx),
    );
    expect(
      tester.getSize(continuation).width,
      closeTo(2 * tester.getSize(firstOfMonth).width - 10, 4),
    );
    expect(
      tester.getTopLeft(find.text('1')).dx,
      closeTo(tester.getTopLeft(find.text('TUE')).dx, .1),
    );
    expect(
      find.descendant(of: lane, matching: find.dIcon(DNativeIcons.repeat)),
      findsNothing,
    );
    await tester.tap(title);
    expect(opened, [1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a route supplied Week view stays active until a switch is chosen',
    (tester) async {
      page = EventCalendarPage(
        EventCalendarView.week,
        DateTime.utc(2026, 9, 8),
      );
      await pump(tester, [event(1)]);
      expect(find.text('Week'), findsOneWidget);
      expect(page.view, EventCalendarView.week);
      expect(
        tester
            .widget<DToggleGroup<EventCalendarView>>(
              find.byType(DToggleGroup<EventCalendarView>),
            )
            .values,
        isEmpty,
      );
      await tester.tap(find.byTooltip('Month'));
      await tester.pumpAndSettle();
      expect(page.view, EventCalendarView.month);
      expect(find.textContaining('EventCalendarView'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a narrow window with large text keeps all navigation reachable',
    (tester) async {
      await pump(tester, [event(1)], size: const Size(320, 780), scale: 2);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(page.date, DateTime.utc(2026, 10));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone month limits bars and opens every event in the selected day panel',
    (tester) async {
      await pump(
        tester,
        [for (var id = 1; id <= 7; id++) event(id)],
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      expect(find.byType(DKalenderCompactMonthBody), findsOneWidget);
      expect(find.text('+3'), findsOneWidget);
      final panel = find.byType(DCalendarDayPanels);
      expect(panel, findsOneWidget);
      final day = find.bySemanticsLabel(
        'Tuesday, September 8, 2026, Today, 7 events',
      );
      expect(tester.getSize(day).height, greaterThanOrEqualTo(48));
      expect(find.byType(DDialogContent), findsNothing);
      await tester.drag(
        find.text('Event 1').hitTestable(),
        const Offset(0, -115),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DCalendarDaySchedule), findsOneWidget);
      await tester.tap(find.text('Event 7').hitTestable());
      await tester.pumpAndSettle();
      expect(opened, [7]);
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'phone day panels swipe, expand to a searchable schedule and dismiss on $platform',
      (tester) async {
        await prepareNativeUiEvidence(tester);
        await pump(
          tester,
          [
            event(1, name: 'Today review'),
            event(
              2,
              name: 'Next day review',
              start: '2026-09-09T14:00:00+02:00',
              end: '2026-09-09T15:00:00+02:00',
            ),
          ],
          size: const Size(390, 844),
          platform: platform,
          dock: true,
        );
        final panels = find.byType(DCalendarDayPanels);
        final rest = tester.getSize(panels).height;
        expect(find.text('Today review').hitTestable(), findsOneWidget);
        expect(find.text('Test dock').hitTestable(), findsOneWidget);
        await captureNativeUi(tester, 'native-events-month-${platform.name}');
        await tester.drag(panels, const Offset(-290, 0));
        await tester.pumpAndSettle();
        expect(find.text('Next day review').hitTestable(), findsOneWidget);

        await tester.drag(
          find.text('Next day review').hitTestable(),
          const Offset(0, -115),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(panels).height, greaterThan(rest));
        final schedule = find.byKey(const ValueKey('calendar-day-schedule'));
        expect(schedule, findsOneWidget);
        expect(
          find.descendant(of: schedule, matching: find.text('Wed 9')),
          findsWidgets,
        );
        expect(find.text('Test dock').hitTestable(), findsNothing);
        await captureNativeUi(
          tester,
          'native-events-schedule-${platform.name}',
        );

        final field = find.descendant(
          of: schedule,
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, 'Today review');
        await tester.pumpAndSettle();
        final rows = find.byType(DCalendarDaySchedule);
        expect(
          find
              .descendant(of: rows, matching: find.text('Today review'))
              .hitTestable(),
          findsOneWidget,
        );
        expect(
          find.descendant(of: rows, matching: find.text('Next day review')),
          findsNothing,
        );
        final fieldCenter = tester.getCenter(field);
        final pull = await tester.startGesture(fieldCenter);
        await pull.moveBy(const Offset(0, 30));
        await pull.moveBy(const Offset(0, 60));
        await tester.pump();
        expect(tester.getCenter(field).dy, greaterThan(fieldCenter.dy + 40));
        await pull.moveBy(const Offset(0, 100));
        await pull.up();
        await tester.pumpAndSettle();
        expect(schedule, findsNothing);
        expect(tester.getSize(panels).height, rest);
        expect(find.text('September 2026'), findsOneWidget);
        await tester.drag(
          find.text('Today review').hitTestable(),
          const Offset(0, 125),
        );
        await tester.pumpAndSettle();
        expect(panels, findsNothing);
        expect(find.text('Test dock').hitTestable(), findsOneWidget);
        expect(find.text('September 2026'), findsOneWidget);
        final today = find.bySemanticsLabel(
          'Tuesday, September 8, 2026, Today, 1 event',
        );
        await tester.ensureVisible(today);
        await tester.tap(today);
        await tester.pumpAndSettle();
        expect(find.text('Today review').hitTestable(), findsOneWidget);
        expect(tester.getSize(panels).height, rest);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('reselecting a phone date returns to the start of its agenda', (
    tester,
  ) async {
    await pump(
      tester,
      [event(1, name: 'Day-long workshop', end: '2026-09-08T21:00:00+02:00')],
      platform: TargetPlatform.iOS,
      size: const Size(390, 844),
    );
    await tester.drag(
      find.text('Day-long workshop').hitTestable(),
      const Offset(0, -115),
    );
    await tester.pumpAndSettle();
    final schedule = find.byType(DCalendarDaySchedule);
    final eventTitle = find.descendant(
      of: schedule,
      matching: find.text('Day-long workshop'),
    );
    final top = tester.getTopLeft(eventTitle).dy;
    await tester.drag(schedule, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(eventTitle).dy, lessThan(top - 100));

    await tester.tap(find.bySemanticsLabel('Select date').hitTestable());
    await tester.pumpAndSettle();
    final selectedDate = find.descendant(
      of: find.byType(DCalendar),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DCalendarDayButton &&
            widget.details.date == DCalendarDate(2026, 9, 8),
      ),
    );
    await tester.ensureVisible(selectedDate);
    await tester.pumpAndSettle();
    await tester.tap(selectedDate);
    await tester.pumpAndSettle();

    expect(eventTitle.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(eventTitle).dy, closeTo(top, 1));
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'phone Events picker reveals subsequent occurrences on $platform',
      (tester) async {
        await prepareNativeUiEvidence(tester);
        await pump(
          tester,
          [
            event(1, name: 'Morning review'),
            event(
              2,
              name: 'Evening review',
              start: '2026-09-08T20:00:00+02:00',
              end: '2026-09-08T21:00:00+02:00',
            ),
            event(
              3,
              name: 'Ongoing workshop',
              start: '2026-09-08T21:00:00+02:00',
              end: '2026-09-10T10:00:00+02:00',
            ),
            event(
              4,
              name: 'Friday review',
              start: '2026-09-11T13:00:00+02:00',
              end: '2026-09-11T14:00:00+02:00',
            ),
          ],
          platform: platform,
          size: const Size(390, 844),
        );
        await tester.drag(
          find.text('Morning review').hitTestable(),
          const Offset(0, -115),
        );
        await tester.pumpAndSettle();
        final trigger = find.bySemanticsLabel('Select date').hitTestable();
        final picker = find.byType(DCalendar);
        final next = find.widgetWithText(DButton, 'Next event');
        final slider = find.byKey(const ValueKey('events-day-scrubber'));
        final schedule = find.byType(DCalendarDaySchedule);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        final monday = find.descendant(of: picker, matching: find.text('Mo'));
        final tuesday = find.descendant(of: picker, matching: find.text('Tu'));
        expect(
          tester.getTopLeft(monday).dx,
          lessThan(tester.getTopLeft(tuesday).dx),
        );
        expect(find.textContaining('· Morning review'), findsOneWidget);
        expect(find.text('and 2 more'), findsOneWidget);
        await captureNativeUi(tester, 'native-events-picker-${platform.name}');

        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(picker, findsOneWidget);
        expect(find.textContaining('· Evening review'), findsOneWidget);
        final evening = find.descendant(
          of: schedule,
          matching: find.text('Evening review'),
        );
        final scheduleBounds = tester.getRect(schedule);
        expect(scheduleBounds.contains(tester.getCenter(evening)), isTrue);

        await tester.tapAt(const Offset(20, 100));
        await tester.pumpAndSettle();
        expect(picker, findsNothing);
        expect(
          tester.getRect(schedule).contains(tester.getCenter(evening)),
          isTrue,
        );

        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(find.textContaining('· Morning review'), findsOneWidget);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.textContaining('· Evening review'), findsOneWidget);

        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.textContaining('· Ongoing workshop'), findsOneWidget);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.textContaining('· Friday review'), findsOneWidget);
        expect(tester.widget<DButton>(next).onPressed, isNull);

        final track = tester.getRect(slider);
        await tester.dragFrom(
          track.topLeft + Offset(track.width / 3, 12),
          Offset(2 * track.width / 3 - 10, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wednesday, September 30'), findsOneWidget);
        expect(
          find.descendant(of: schedule, matching: find.text('Wed 30')),
          findsWidgets,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(DPopoverClose),
            matching: find.widgetWithText(DButton, 'Today'),
          ),
        );
        await tester.pumpAndSettle();
        expect(picker, findsNothing);
        expect(
          find
              .descendant(of: schedule, matching: find.text('Morning review'))
              .hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('phone hour grid places overlaps by start and duration', (
    tester,
  ) async {
    await pump(
      tester,
      [
        event(
          1,
          name: 'Long workshop',
          start: '2026-09-08T10:00:00+02:00',
          end: '2026-09-08T14:00:00+02:00',
        ),
        event(
          2,
          name: 'Parallel start',
          start: '2026-09-08T10:00:00+02:00',
          end: '2026-09-08T11:00:00+02:00',
        ),
        event(
          3,
          name: 'Later overlap',
          start: '2026-09-08T11:30:00+02:00',
          end: '2026-09-08T12:30:00+02:00',
        ),
      ],
      platform: TargetPlatform.iOS,
      size: const Size(390, 844),
    );
    final grid = find.byType(DCalendarHourGrid).first;
    final long = find.descendant(
      of: grid,
      matching: find.text('Long workshop'),
    );
    await tester.drag(long.hitTestable(), const Offset(0, -115));
    await tester.pumpAndSettle();
    expect(find.byType(DCalendarDaySchedule), findsOneWidget);
    Rect card(String title) => tester.getRect(
      find.ancestor(of: find.text(title), matching: find.byType(DItem)).first,
    );
    final workshop = card('Long workshop');
    final parallel = card('Parallel start');
    final later = card('Later overlap');
    expect(workshop.top, closeTo(parallel.top, 1));
    expect(workshop.right, lessThan(parallel.left));
    expect(later.top - workshop.top, closeTo(96, 1));
    expect(later.left, greaterThan(workshop.left));
    expect(workshop.height - parallel.height, closeTo(192, 1));
    final noon = find.descendant(
      of: find.byType(DCalendarDaySchedule),
      matching: find.text('12 pm'),
    );
    expect(
      tester.renderObject<RenderParagraph>(noon).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty phone days center their message in the agenda', (
    tester,
  ) async {
    await pump(
      tester,
      [],
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    final empty = find.text('Nothing planned').hitTestable();
    final agenda = find.ancestor(
      of: empty,
      matching: find.byType(DCalendarHourGrid),
    );
    expect(tester.getCenter(empty), tester.getCenter(agenda));
  });

  testWidgets('event times follow the reader clock', (tester) async {
    await pump(tester, [event(1, name: 'Morning call')]);
    expect(find.text('Morning call'), findsOneWidget);

    page = EventCalendarPage(
      EventCalendarView.schedule,
      DateTime.utc(2026, 9, 8),
    );
    await pump(
      tester,
      [event(1, name: 'Morning call')],
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
      use24HourClock: true,
    );
    expect(find.text('09:00'), findsOneWidget);
    expect(find.text('9 am'), findsNothing);
  });

  testWidgets(
    'mobile schedule groups dates, retains metadata and opens an occurrence',
    (tester) async {
      page = EventCalendarPage(
        EventCalendarView.schedule,
        DateTime.utc(2026, 9, 8),
      );
      await pump(
        tester,
        [
          event(
            1,
            name: 'First event',
            metadata: {
              'creator': {'username': 'sam'},
              'post': {'id': 1, 'category_slug': 'books'},
            },
          ),
          event(
            2,
            name: 'Three day event',
            start: '2026-09-08T15:00:00+02:00',
            end: '2026-09-10T16:00:00+02:00',
          ),
          event(
            3,
            name: 'Later event',
            start: '2026-09-08T19:30:00+02:00',
            end: '2026-09-08T20:00:00+02:00',
          ),
          event(
            4,
            name: 'Next morning',
            start: '2026-09-09T10:00:00+02:00',
            end: '2026-09-09T11:00:00+02:00',
          ),
        ],
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      expect(page.view, EventCalendarView.schedule);
      await tester.tap(find.byTooltip('Going'));
      await tester.pumpAndSettle();
      expect(mine, isTrue);
      expect(page.view, EventCalendarView.schedule);
      expect(find.text('September 2026'), findsOneWidget);
      expect(
        find.byElementPredicate((element) {
          final node = element.renderObject?.debugSemantics;
          return node != null &&
              node.attached &&
              RegExp(r'^Tue 8(?:\nToday)?$').hasMatch(node.label);
        }),
        findsOneWidget,
      );
      expect(find.text('books'), findsOneWidget);
      expect(find.text('sam'), findsOneWidget);
      expect(find.text('9 am'), findsOneWidget);
      expect(find.text('day 1 of 3'), findsOneWidget);
      expect(find.text('day 2 of 3'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Next morning')).dy,
        lessThan(tester.getTopLeft(find.text('day 2 of 3')).dy),
      );
      expect(
        tester.getTopLeft(find.text('First event')).dy,
        lessThan(tester.getTopLeft(find.text('Later event')).dy),
      );
      await tester.tap(find.text('Later event'));
      expect(opened, [3]);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(page.date, DateTime.utc(2026, 10));
      expect(find.text('First event'), findsNothing);
      await tester.tap(find.text('Today').hitTestable());
      await tester.pumpAndSettle();
      expect(page.date, DateTime.utc(2026, 9, 8));
      expect(find.text('First event'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile schedule reflows at 200 percent in RTL', (tester) async {
    page = EventCalendarPage(
      EventCalendarView.schedule,
      DateTime.utc(2026, 9, 8),
    );
    await pump(
      tester,
      [event(1, name: 'A longer meeting title that wraps')],
      size: const Size(320, 780),
      scale: 2,
      platform: TargetPlatform.iOS,
      direction: TextDirection.rtl,
    );
    expect(find.text('A longer meeting title that wraps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Today returns safely from an empty month to a long schedule', (
    tester,
  ) async {
    // Exercise intermediate animation frames: 100ms pumps skip Kalender's
    // overlapping page builds and can hide stale schedule item-map reads.
    Future<void> settle() =>
        tester.pumpAndSettle(const Duration(milliseconds: 16));
    page = EventCalendarPage(
      EventCalendarView.schedule,
      DateTime.utc(2026, 9, 8),
    );
    await pump(
      tester,
      [
        for (var i = 1; i <= 10; i++)
          event(
            i,
            name: 'Earlier $i',
            start: '2026-09-01T09:00:00+02:00',
            end: '2026-09-01T10:00:00+02:00',
          ),
        event(11, name: 'Current event'),
        for (var i = 12; i <= 30; i++)
          event(
            i,
            name: 'Later $i',
            start: '2026-09-10T09:00:00+02:00',
            end: '2026-09-10T10:00:00+02:00',
          ),
      ],
      size: const Size(320, 844),
      platform: TargetPlatform.iOS,
    );
    await tester.tap(find.byTooltip('Next month'));
    await settle();
    expect(page.date, DateTime.utc(2026, 10));
    await tester.tap(find.text('Today').hitTestable().first);
    await settle();
    expect(page.date, DateTime.utc(2026, 9, 8));
    expect(find.text('Current event').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('compact month splits bars across weeks in ${direction.name}', (
      tester,
    ) async {
      final spanning = event(
        1,
        name: 'Long event',
        start: '2026-09-04',
        end: '2026-09-07',
        allDay: true,
      );
      await pump(
        tester,
        [spanning],
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
        direction: direction,
      );
      final bars = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'calendar-bar-${spanning.id}-',
            ),
      );
      expect(bars, findsNWidgets(2));
      final friday = find.bySemanticsLabel(
        'Friday, September 4, 2026, 1 event',
      );
      final sunday = find.bySemanticsLabel(
        'Sunday, September 6, 2026, 1 event',
      );
      final monday = find.bySemanticsLabel(
        'Monday, September 7, 2026, 1 event',
      );
      final columnWidth = tester.getSize(friday).width;
      expect(
        tester.getSize(bars.first).width,
        closeTo(3 * columnWidth - 8, .01),
      );
      expect(tester.getSize(bars.last).width, closeTo(columnWidth - 8, .01));
      final firstDay = direction == TextDirection.ltr ? friday : sunday;
      expect(
        tester.getTopLeft(bars.first).dx,
        closeTo(tester.getTopLeft(firstDay).dx + 4, .01),
      );
      expect(
        tester.getTopLeft(bars.last).dx,
        closeTo(tester.getTopLeft(monday).dx + 4, .01),
      );
      await tester.dragFrom(tester.getCenter(monday), const Offset(0, -160));
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(page.date, DateTime.utc(2026, 10));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('schedule reveals the requested day when fetched events arrive', (
    tester,
  ) async {
    var entries = <EventCalendarEntry>[];
    for (final month in ['09', '10']) {
      page = EventCalendarPage(
        EventCalendarView.schedule,
        DateTime.utc(2026, int.parse(month), 8),
      );
      // Navigation can keep the preceding month's events while loading.
      await pump(tester, entries, size: const Size(390, 844));
      entries = [
        event(
          100,
          name: 'Cross-month event',
          start: '2026-09-30',
          end: '2026-10-02',
          allDay: true,
        ),
        for (var i = 1; i <= 40; i++)
          event(
            i,
            name: 'Earlier $i',
            start: '2026-$month-01T09:00:00+02:00',
            end: '2026-$month-01T10:00:00+02:00',
          ),
        event(
          41,
          name: 'Requested day',
          start: '2026-$month-08T09:00:00+02:00',
          end: '2026-$month-08T10:00:00+02:00',
        ),
        for (var i = 42; i <= 61; i++)
          event(
            i,
            name: 'Following $i',
            start: '2026-$month-09T09:00:00+02:00',
            end: '2026-$month-09T10:00:00+02:00',
          ),
      ];
      await pump(tester, entries, size: const Size(390, 844));
      expect(find.text('Requested day').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Requested day')).dy,
        lessThan(
          tester.getTopLeft(find.byType(DKalenderScheduleBody)).dy + 100,
        ),
      );
      expect(find.text('Earlier 1').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
