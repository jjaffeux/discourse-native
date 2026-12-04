import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../../theme/tokens.dart';
import 'd_calendar_events.dart';
import 'd_card.dart';
import 'd_carousel.dart';
import 'd_sheet.dart';

/// The phone calendar's horizontally paged, vertically expandable day panels.
class DCalendarDayPanels extends StatelessWidget {
  const DCalendarDayPanels({
    super.key,
    required this.days,
    required this.initialIndex,
    required this.expanded,
    required this.onSelected,
    required this.onExpand,
    required this.onCollapse,
    required this.onDismiss,
    required this.schedule,
    this.onSchedulePage,
  });

  final List<({String label, Widget child})> days;
  final int initialIndex;
  final bool expanded;
  final ValueChanged<int> onSelected;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final VoidCallback onDismiss;
  final Widget schedule;
  final ValueChanged<int>? onSchedulePage;

  Widget _handle(
    BuildContext context, {
    required Key key,
    required bool open,
  }) => Semantics(
    button: true,
    label: open ? context.l10n.collapse : context.l10n.expand,
    child: GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: open ? onCollapse : onExpand,
      child: const Padding(
        padding: EdgeInsets.fromLTRB(0, 6, 0, 8),
        child: Center(child: DSheetGrabMark()),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    final tokens = DTokens.of(context);
    if (expanded) {
      final page = onSchedulePage;
      return DCard(
        key: const ValueKey('calendar-day-schedule'),
        border: false,
        backgroundColor: tokens.panelBackground,
        borderRadius: BorderRadius.circular(22),
        spacing: 0,
        child: Expanded(
          child: GestureDetector(
            onHorizontalDragEnd: page == null
                ? null
                : (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    if (velocity.abs() < 140) return;
                    final forward =
                        (velocity < 0) ==
                        (Directionality.of(context) == TextDirection.ltr);
                    page(forward ? 1 : -1);
                  },
            child: _DayPanelDrag(
              expanded: true,
              onExpand: onExpand,
              onCollapse: onCollapse,
              onDismiss: onCollapse,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _handle(
                    context,
                    key: const ValueKey('calendar-schedule-handle'),
                    open: true,
                  ),
                  Expanded(child: schedule),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: DCarousel(
            navigationInsets: false,
            semanticLabel: context.l10n.events,
            onSelected: onSelected,
            children: [
              DCarouselContent(
                initialIndex: initialIndex,
                viewportPeek: 18,
                spacing: DSpacing.sm,
                children: [
                  for (final (index, day) in days.indexed)
                    DCarouselItem(
                      child: DCard(
                        backgroundColor: tokens.panelBackground,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(30),
                        ),
                        spacing: 0,
                        child: Expanded(
                          child: _DayPanelDrag(
                            expanded: expanded,
                            onExpand: onExpand,
                            onCollapse: onCollapse,
                            onDismiss: onDismiss,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Semantics(
                                  child: _handle(
                                    context,
                                    key: ValueKey((
                                      'calendar-day-handle',
                                      index,
                                    )),
                                    open: false,
                                  ),
                                ),
                                Expanded(
                                  child: Semantics(
                                    container: true,
                                    label: day.label,
                                    child: day.child,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef DCalendarScheduleSection = ({
  DateTime date,
  String label,
  String semanticLabel,
  List<Widget> children,
});

/// A continuous, lazily built schedule using the same pinned dates as Calendar.
class DCalendarDaySchedule extends StatefulWidget {
  const DCalendarDaySchedule({
    super.key,
    required this.sections,
    required this.initialDay,
    required this.today,
    required this.onDayChanged,
  });

  final List<DCalendarScheduleSection> sections;
  final DateTime initialDay;
  final DateTime today;
  final ValueChanged<DateTime> onDayChanged;

  @override
  State<DCalendarDaySchedule> createState() => _DCalendarDayScheduleState();
}

class _DCalendarDayScheduleState extends State<DCalendarDaySchedule> {
  final _scroll = ScrollController();
  final _list = ListController();
  DateTime? _reportedDay;
  bool _readPending = false;

  @override
  void initState() {
    super.initState();
    _list.addListener(_scheduleRead);
    _revealInitialDay();
  }

  @override
  void didUpdateWidget(DCalendarDaySchedule oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialDay != widget.initialDay) _revealInitialDay();
  }

  void _jump(int index) {
    if (!_list.isAttached || !_scroll.hasClients || index < 0) return;
    _list.jumpToItem(index: index, scrollController: _scroll, alignment: 0);
  }

  void _revealInitialDay() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || widget.sections.isEmpty) return;
    final index = widget.sections.indexWhere(
      (section) => section.date == widget.initialDay,
    );
    _jump(index < 0 ? 0 : index);
    _scheduleRead();
  });

  void _scheduleRead() {
    if (_readPending) return;
    _readPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readPending = false;
      if (!mounted || !_list.isAttached) return;
      final index = _list.visibleRange?.$1;
      if (index == null || index >= widget.sections.length) return;
      final day = widget.sections[index].date;
      if (day == _reportedDay) return;
      _reportedDay = day;
      widget.onDayChanged(day);
    });
  }

  @override
  void dispose() {
    _list.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => DCalendarScheduleViewport(
      days: [
        for (final section in widget.sections)
          DCalendarScheduleDayData(
            date: section.date,
            label: section.label,
            semanticLabel: section.semanticLabel,
            rows: [section.date],
            today: section.date == widget.today,
          ),
      ],
      missingTodayPosition: DCalendarScheduleTodayPosition.visible,
      todayLabel: context.l10n.todayDcalendarevents,
      onToday: () => _jump(
        widget.sections.indexWhere((section) => section.date == widget.today),
      ),
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SuperSliverList.builder(
            listController: _list,
            itemCount: widget.sections.length,
            itemBuilder: (context, index) {
              final section = widget.sections[index];
              return DCalendarScheduleRow(
                key: ValueKey(section.date),
                date: section.date,
                rowId: section.date,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DCalendarScheduleDay(
                      label: section.label,
                      semanticLabel: section.semanticLabel,
                      today: section.date == widget.today,
                    ),
                    ...section.children,
                    if (index == widget.sections.length - 1)
                      SizedBox(
                        height: (bounds.maxHeight - 80).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _DayPanelDrag extends StatefulWidget {
  const _DayPanelDrag({
    required this.expanded,
    required this.onExpand,
    required this.onCollapse,
    required this.onDismiss,
    required this.child,
  });

  final bool expanded;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  State<_DayPanelDrag> createState() => _DayPanelDragState();
}

class _DayPanelDragState extends State<_DayPanelDrag> {
  double _travel = 0;
  bool _scrollStartedAtTop = false;

  void _finish(double velocity) {
    final travel = _travel;
    _travel = 0;
    if (widget.expanded) {
      if (travel > 280) {
        widget.onDismiss();
      } else if (travel > 48 || (travel > 8 && velocity > 400)) {
        widget.onCollapse();
      }
    } else if (travel > 100 || (travel > 24 && velocity > 600)) {
      widget.onDismiss();
    } else if (travel < -48 || (travel < -8 && velocity < -400)) {
      widget.onExpand();
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    switch (notification) {
      case ScrollStartNotification(:final dragDetails, :final metrics):
        _scrollStartedAtTop =
            dragDetails != null && metrics.pixels <= metrics.minScrollExtent;
        _travel = 0;
      case OverscrollNotification(:final overscroll, :final dragDetails)
          when _scrollStartedAtTop && dragDetails != null && overscroll < 0:
        _travel -= overscroll;
      case ScrollUpdateNotification(:final metrics)
          when metrics.pixels > metrics.minScrollExtent:
        _scrollStartedAtTop = false;
      case ScrollEndNotification(:final dragDetails) when _scrollStartedAtTop:
        _scrollStartedAtTop = false;
        final velocity = dragDetails?.primaryVelocity ?? 0;
        final binding = WidgetsBinding.instance;
        binding.addPostFrameCallback((_) {
          if (mounted) _finish(velocity);
        });
        binding.ensureVisualUpdate();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onVerticalDragStart: (_) => _travel = 0,
    onVerticalDragUpdate: (details) => _travel += details.delta.dy,
    onVerticalDragEnd: (details) => _finish(details.primaryVelocity ?? 0),
    onVerticalDragCancel: () => _travel = 0,
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          physics: widget.expanded
              ? const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                )
              : const NeverScrollableScrollPhysics(),
        ),
        child: widget.child,
      ),
    ),
  );
}
