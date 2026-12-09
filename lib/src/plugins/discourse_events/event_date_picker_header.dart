import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../foundation/icons/d_icons.dart';
import '../../foundation/icons/d_native_icons.dart';
import 'event_calendar_data.dart';

class EventDatePickerHeader extends StatefulWidget {
  const EventDatePickerHeader({
    super.key,
    required this.day,
    required this.today,
    required this.eventsOn,
    required this.formatTime,
    required this.onScrub,
    required this.onToday,
  });

  final DateTime day, today;
  final List<EventCalendarEntry> Function(DateTime) eventsOn;
  final String Function(EventCalendarEntry) formatTime;
  final void Function(DateTime day, {String? eventId}) onScrub;
  final VoidCallback onToday;

  @override
  State<EventDatePickerHeader> createState() => _EventDatePickerHeaderState();
}

class _EventDatePickerHeaderState extends State<EventDatePickerHeader> {
  String? _previewEventId;

  DateTime _date(int number) =>
      DateTime.utc(widget.day.year, widget.day.month, number);

  void _scrub(DateTime day, {String? eventId}) {
    setState(() => _previewEventId = eventId);
    widget.onScrub(day, eventId: eventId);
  }

  EventCalendarEntry? _nextEvent(
    List<List<EventCalendarEntry>> month,
    int current,
  ) {
    final day = widget.day;
    for (var number = day.day; number <= month.length; number++) {
      final date = _date(number);
      final entries = month[number - 1];
      for (
        var index = number == day.day ? current + 1 : 0;
        index < entries.length;
        index++
      ) {
        final event = entries[index];
        if (event.firstDay == date) return event;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final locale = Localizations.localeOf(context).toString();
    final tokens = DTokens.of(context);
    final l10n = context.l10n;
    final lastDay = DateTime.utc(day.year, day.month + 1, 0).day;
    final month = List.generate(
      lastDay,
      (index) => widget.eventsOn(_date(index + 1)),
    );
    final events = month[day.day - 1];
    final index = math.max(
      0,
      events.indexWhere((event) => event.id == _previewEventId),
    );
    final event = events.isEmpty ? null : events[index];
    final next = _nextEvent(month, index);
    final date = DateFormat.MMMMEEEEd(locale);
    final shortDate = DateFormat.MMMd(locale);
    final numbers = NumberFormat.decimalPattern(locale);
    final titleStyle = TextStyle(
      fontSize: DControlStyle.menuFontSizeOf(context),
      fontWeight: FontWeight.w600,
    );
    final quiet = TextStyle(
      fontSize: DControlStyle.menuMetadataSizeOf(context),
      color: tokens.mutedForeground,
    );
    final todayButton = DPopoverClose(
      builder: (context, close) => DButton(
        icon: const DIcon(DIcons.arrowUp),
        label: Text(l10n.todayDcalendarevents),
        size: DButtonSize.action,
        shape: DButtonShape.pill,
        variant: DButtonVariant.secondary,
        onPressed: day == widget.today
            ? null
            : () {
                close();
                widget.onToday();
              },
      ),
    );
    final nextButton = DButton(
      icon: const DIcon(DNativeIcons.arrowDown),
      label: Text(l10n.nextCalendarEvent),
      size: DButtonSize.action,
      shape: DButtonShape.pill,
      variant: DButtonVariant.secondary,
      onPressed: next == null
          ? null
          : () => _scrub(next.firstDay, eventId: next.id),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DSpacing.lg,
        DSpacing.sm,
        DSpacing.lg,
        DSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DSpacing.md,
        children: [
          Row(
            spacing: DSpacing.sm,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: DSpacing.xs,
                  children: [
                    Text(date.format(day), style: titleStyle),
                    Text(
                      event == null
                          ? l10n.nothingPlanned
                          : '${widget.formatTime(event)} · ${event.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                    if (events.length > 1)
                      Text(
                        l10n.calendarDatePickerMore(events.length - 1),
                        style: quiet,
                      ),
                  ],
                ),
              ),
              Semantics(
                excludeSemantics: true,
                label: l10n.dayOf(
                  numbers.format(day.day),
                  numbers.format(lastDay),
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: numbers.format(day.day),
                        style: titleStyle.copyWith(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(
                        text: ' / ${numbers.format(lastDay)}',
                        style: quiet,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Column(
            spacing: DSpacing.xs,
            children: [
              DSlider(
                key: const ValueKey('events-day-scrubber'),
                variant: DSliderVariant.timeline,
                value: day.day.toDouble(),
                min: 1,
                max: lastDay.toDouble(),
                timelineMarks: {
                  for (final (index, entries) in month.indexed)
                    if (entries.isNotEmpty)
                      (index + 1).toDouble(): math.min(
                        1,
                        .4 + entries.length * .2,
                      ),
                },
                onChanged: (value) => _scrub(_date(value.round())),
                semanticLabel: l10n.day,
                semanticFormatterCallback: (value) =>
                    shortDate.format(_date(value.round())),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(shortDate.format(_date(1)), style: quiet),
                  ),
                  Expanded(
                    child: Text(
                      shortDate.format(_date(lastDay)),
                      style: quiet,
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ],
          ),
          DLayoutSelector<bool>(
            select: (context, bounds) =>
                bounds.maxWidth >= MediaQuery.textScalerOf(context).scale(240),
            builder: (context, inline) => inline
                ? Row(
                    spacing: DSpacing.sm,
                    children: [
                      Expanded(child: todayButton),
                      Expanded(child: nextButton),
                    ],
                  )
                : Column(
                    spacing: DSpacing.sm,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [todayButton, nextButton],
                  ),
          ),
        ],
      ),
    );
  }
}
