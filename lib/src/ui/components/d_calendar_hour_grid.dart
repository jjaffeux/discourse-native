import 'dart:math' as math;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../../theme/d_icon.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import 'd_badge.dart';
import 'd_button.dart';
import 'd_item.dart';
import 'd_separator.dart';

/// One occurrence clipped to the day drawn by [DCalendarHourGrid].
class DCalendarHourEvent {
  const DCalendarHourEvent({
    required this.id,
    required this.title,
    required this.time,
    required this.onPressed,
    this.start,
    this.end,
    this.metadata,
    this.leading,
    this.color,
    this.attending = false,
  }) : assert((start == null) == (end == null));

  final Object id;
  final String title;
  final String time;
  final String? metadata;
  final Widget? leading;
  final Color? color;
  final bool attending;
  final VoidCallback onPressed;

  /// A missing start and end indicate an all-day event.
  final DateTime? start, end;
}

/// A day of events with duration-based cards, half-hour rules and a time rail.
/// The compact form omits empty runs and can scroll to the next hidden event.
class DCalendarHourGrid extends StatefulWidget {
  const DCalendarHourGrid({
    super.key,
    required this.dayStart,
    required this.dayEnd,
    required this.events,
    required this.formatTime,
    required this.empty,
    this.now,
    this.compact = false,
    this.revealEventId,
  });

  final DateTime dayStart, dayEnd;
  final DateTime? now;
  final List<DCalendarHourEvent> events;
  final String Function(DateTime) formatTime;
  final Widget empty;
  final bool compact;

  /// Brings this occurrence into view when the grid opens or the ID changes.
  final Object? revealEventId;

  @override
  State<DCalendarHourGrid> createState() => _DCalendarHourGridState();
}

class _DCalendarHourGridState extends State<DCalendarHourGrid> {
  static const _hour = 64.0;
  static const _runPad = 8.0;
  static const _gap = 4.0;
  final _scroll = ScrollController();
  final _revealCard = GlobalKey();

  @override
  void initState() {
    super.initState();
    _revealEvent();
  }

  @override
  void didUpdateWidget(DCalendarHourGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealEventId != widget.revealEventId) _revealEvent();
  }

  void _revealEvent() {
    final id = widget.revealEventId;
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _revealCard.currentContext;
      if (mounted && widget.revealEventId == id && card != null) {
        Scrollable.ensureVisible(card, alignment: .18);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int _minute(DateTime time) => time.difference(widget.dayStart).inMinutes;

  List<_HourPlacement> _placeEvents(List<_TimedEvent> events) {
    final placed = <_HourPlacement>[];
    var together = <_HourPlacement>[];
    void finishGroup() {
      for (final item in together) {
        item.columns = together.length;
      }
    }

    for (final event in events) {
      final joinsGroup =
          together.isNotEmpty &&
          event.start - together.first.event.start < 60 &&
          together.every((item) => item.event.drawnEnd > event.start);
      if (!joinsGroup) {
        finishGroup();
        together = [];
      }
      final depth = together.isNotEmpty
          ? together.first.depth
          : placed.fold<int>(0, (depth, item) {
              if (item.event.drawnEnd <= event.start) return depth;
              return math.max(depth, item.depth + 1);
            });
      final item = _HourPlacement(event, depth, together.length);
      together.add(item);
      placed.add(item);
    }
    finishGroup();
    return placed;
  }

  List<({int start, int end})> _runs(
    List<_TimedEvent> timed,
    int? now,
    int dayMinutes,
    double room,
  ) {
    if (timed.isEmpty) return [];
    final spans = [
      for (final event in timed)
        (start: event.start, end: math.min(event.drawnEnd, dayMinutes)),
      if (now != null) (start: now, end: now + 1),
    ]..sort((a, b) => a.start.compareTo(b.start));
    if (!widget.compact) {
      final end = spans.fold<int>(0, (end, span) => math.max(end, span.end));
      return [
        (
          start: spans.first.start ~/ 60 * 60,
          end: math.min(dayMinutes, (end / 60).ceil() * 60),
        ),
      ];
    }
    final runs = <({int start, int end})>[];
    for (final span in spans) {
      final start = span.start ~/ 60 * 60;
      final end = math.min(dayMinutes, (span.end / 30).ceil() * 30);
      if (runs.isNotEmpty && start <= runs.last.end) {
        runs.last = (start: runs.last.start, end: math.max(runs.last.end, end));
      } else {
        runs.add((start: start, end: end));
      }
    }
    var remaining = room;
    for (final run in runs) {
      remaining -= (run.end - run.start) * _hour / 60 + _runPad * 2;
    }
    if (runs.first.start >= 60 && remaining >= _hour) {
      runs.first = (start: runs.first.start - 60, end: runs.first.end);
      remaining -= _hour;
    }
    if (remaining > 0) {
      runs.last = (
        start: runs.last.start,
        end: math.max(
          runs.last.end,
          math.min(dayMinutes, runs.last.end + (remaining / _hour).ceil() * 60),
        ),
      );
    }
    return runs;
  }

  BoxDecoration _eventSurface(BuildContext context, DCalendarHourEvent event) {
    final tokens = DTokens.of(context);
    final color = event.color ?? tokens.primary;
    return BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: .7), width: 1.5),
      color: Color.lerp(
        tokens.panelBackground,
        color,
        event.attending ? .28 : .06,
      ),
    );
  }

  Widget _card(
    BuildContext context,
    DCalendarHourEvent event, {
    required bool displayTime,
    required bool elapsed,
    required double height,
    required double width,
  }) {
    final tokens = DTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final tall = height >= scaler.scale(25) + 22;
    final detail = tall && width >= scaler.scale(94) && event.metadata != null;
    final verticalPad = tall ? 8.0 : 4.0;
    return Opacity(
      key: event.id == widget.revealEventId ? _revealCard : null,
      opacity: elapsed ? .55 : 1,
      child: DecoratedBox(
        decoration: _eventSurface(context, event),
        child: DItem(
          key: ValueKey(('calendar-hour-event', event.id)),
          size: DItemSize.artwork,
          shape: DItemShape.card,
          semanticLabel: [event.title, event.time, ?event.metadata].join(', '),
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: verticalPad),
          onPressed: event.onPressed,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        event.title,
                        maxLines: !detail && height >= scaler.scale(34) + 12
                            ? 2
                            : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: DiscourseTypography.control,
                          fontWeight: event.attending
                              ? FontWeight.w700
                              : FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      if (detail)
                        Row(
                          spacing: 4,
                          children: [
                            ?event.leading,
                            Expanded(
                              child: Text(
                                event.metadata!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.mutedForeground,
                                  fontSize: DiscourseTypography.xs,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (displayTime && width >= scaler.scale(160))
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width * .52),
                    child: Text(
                      event.time,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.mutedForeground,
                        fontSize: DiscourseTypography.xs,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static const _timeLabelGap = 7.0;

  Widget _tick(
    BuildContext context,
    String? label,
    TextStyle style,
    double rail,
  ) {
    final color = DTokens.of(context).mutedForeground.withValues(alpha: .26);
    if (label == null) {
      return Padding(
        padding: EdgeInsetsDirectional.only(start: rail),
        child: CustomPaint(
          painter: _HalfHourRule(color),
          size: const Size(0, 1),
        ),
      );
    }
    return Row(
      children: [
        SizedBox(
          width: rail,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: _timeLabelGap),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: style,
            ),
          ),
        ),
        Expanded(child: DSeparator(color: color)),
      ],
    );
  }

  Widget _nowMark(BuildContext context, int minute) {
    final label = widget.formatTime(
      widget.dayStart.add(Duration(minutes: minute)),
    );
    return Row(
      children: [
        DBadge(child: Text(label)),
        Expanded(child: DSeparator(color: DTokens.of(context).primary)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scaler = MediaQuery.textScalerOf(context);
      final scale = math.max(1.0, scaler.scale(14) / 14);
      final tickHeight = scaler.scale(DiscourseTypography.xs) + 3;
      final dayMinutes = math.max(
        1,
        widget.dayEnd.difference(widget.dayStart).inMinutes,
      );
      final live = widget.now;
      final now =
          live != null &&
              !live.isBefore(widget.dayStart) &&
              live.isBefore(widget.dayEnd)
          ? _minute(live)
          : null;
      final allDay = widget.events
          .where((event) => event.start == null)
          .toList();
      final timed =
          [
            for (final event in widget.events)
              if (event.start case final start?)
                _TimedEvent(
                  event,
                  _minute(start).clamp(0, dayMinutes - 1),
                  _minute(event.end!).clamp(1, dayMinutes),
                ),
          ]..sort((a, b) {
            final start = a.start.compareTo(b.start);
            return start == 0 ? b.end.compareTo(a.end) : start;
          });
      final allDayHeight = math.max(36.0, scaler.scale(28) + 12);
      final allDayArea = allDay.length * (allDayHeight + _gap);
      final room = widget.compact ? bounds.maxHeight / scale - allDayArea : 0.0;
      final runs = _runs(timed, now, dayMinutes, room);
      final labelStyle = TextStyle(
        color: DTokens.of(context).mutedForeground,
        fontSize: DiscourseTypography.xs,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      final labels = {
        for (final run in runs)
          for (var minute = run.start; minute <= run.end; minute += 60)
            minute: widget.formatTime(
              widget.dayStart.add(Duration(minutes: minute)),
            ),
      };
      final measure = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      );
      final measuringStyle = DefaultTextStyle.of(
        context,
      ).style.merge(labelStyle);
      var railWidth = 44.0;
      for (final label in labels.values) {
        measure.text = TextSpan(text: label, style: measuringStyle);
        measure.layout();
        railWidth = math.max(railWidth, measure.width.ceil() + _timeLabelGap);
      }
      measure.dispose();
      final rail = math.min(bounds.maxWidth / 3, railWidth);
      final placed = _placeEvents(timed);
      final cardOffsets = <double>[];
      final children = <Widget>[];
      final contentWidth = math.max(0.0, bounds.maxWidth - rail);
      for (final (index, event) in allDay.indexed) {
        final top = index * (allDayHeight + _gap);
        cardOffsets.add(top);
        children.add(
          PositionedDirectional(
            top: top,
            start: rail,
            end: 0,
            height: allDayHeight,
            child: _card(
              context,
              event,
              displayTime: true,
              elapsed: false,
              height: allDayHeight,
              width: contentWidth,
            ),
          ),
        );
      }
      if (widget.events.isEmpty) {
        return Stack(
          children: [
            if (now != null) _nowMark(context, now),
            Center(child: widget.empty),
          ],
        );
      }
      var top = allDayArea;
      var cardBottom = allDayArea;
      for (final run in runs) {
        final runTop = top + _runPad * scale;
        double y(int minute) =>
            runTop + (minute - run.start) * _hour / 60 * scale;
        for (var minute = run.start; minute <= run.end; minute += 30) {
          children.add(
            PositionedDirectional(
              start: 0,
              end: 0,
              top: y(minute) - (minute % 60 == 0 ? tickHeight / 2 : 0),
              child: ExcludeSemantics(
                child: _tick(context, labels[minute], labelStyle, rail),
              ),
            ),
          );
        }
        if (now != null && now >= run.start && now < run.end) {
          children.add(
            PositionedDirectional(
              start: 0,
              end: 0,
              top: y(now) - tickHeight / 2,
              child: _nowMark(context, now),
            ),
          );
        }
        for (final item in placed) {
          final event = item.event;
          if (event.start < run.start || event.start >= run.end) continue;
          final depth = math.min(item.depth * 28.0, contentWidth * .4);
          final width = (contentWidth - depth + _gap) / item.columns;
          final offset = y(event.start) + _gap / 2;
          final height = (y(event.drawnEnd) - y(event.start) - _gap).clamp(
            0.0,
            double.infinity,
          );
          cardOffsets.add(offset);
          cardBottom = math.max(cardBottom, offset + height);
          children.add(
            PositionedDirectional(
              top: offset,
              start: rail + depth + width * item.column,
              width: math.max(0.0, width - _gap),
              height: height,
              child: _card(
                context,
                event.data,
                displayTime: item.columns == 1,
                elapsed: now != null && event.end <= now,
                height: height,
                width: width - _gap,
              ),
            ),
          );
        }
        top = y(run.end) + _runPad * scale;
      }
      final grid = SizedBox(
        height: math.max(top, cardBottom),
        child: Stack(clipBehavior: Clip.hardEdge, children: children),
      );
      if (!widget.compact) return grid;
      cardOffsets.sort();
      return Stack(
        fit: StackFit.expand,
        children: [
          SingleChildScrollView(
            controller: _scroll,
            primary: false,
            child: grid,
          ),
          PositionedDirectional(
            bottom: 8,
            start: 0,
            child: ListenableBuilder(
              listenable: _scroll,
              builder: (context, _) {
                final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                final hidden = cardOffsets
                    .where((top) => top > offset + bounds.maxHeight - 24)
                    .toList();
                if (hidden.isEmpty) return const SizedBox.shrink();
                return DButton(
                  key: const ValueKey('calendar-more-hours'),
                  semanticLabel: context.l10n.moreEventcalendar(
                    '${hidden.length}',
                  ),
                  label: Text('+${hidden.length}'),
                  trailing: const DIcon(DIcons.chevronDown, size: 10),
                  size: DButtonSize.small,
                  shape: DButtonShape.pill,
                  variant: DButtonVariant.secondary,
                  onPressed: () {
                    if (!_scroll.hasClients) return;
                    final next = (hidden.first - 8).clamp(
                      0.0,
                      _scroll.position.maxScrollExtent,
                    );
                    if (MediaQuery.disableAnimationsOf(context)) {
                      _scroll.jumpTo(next);
                    } else {
                      _scroll.animateTo(
                        next,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  },
                );
              },
            ),
          ),
        ],
      );
    },
  );
}

class _TimedEvent {
  const _TimedEvent(this.data, this.start, this.end);

  final DCalendarHourEvent data;
  final int start, end;
  int get drawnEnd => math.max(end, start + 30);
}

class _HourPlacement {
  _HourPlacement(this.event, this.depth, this.column);

  final _TimedEvent event;
  final int depth, column;
  int columns = 1;
}

class _HalfHourRule extends CustomPainter {
  const _HalfHourRule(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, math.min(4, size.width - x), 1),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_HalfHourRule oldDelegate) => oldDelegate.color != color;
}
