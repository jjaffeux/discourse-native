import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/bookmark_reminder.dart';
import 'platform.dart';
import 'shell_sheet.dart';

Future<DateTime?> showBookmarkReminderPicker({
  required BuildContext context,
  required tz.Location location,
  required String zoneName,
  required DateTime initial,
  required DateTime Function() now,
}) => showShellSheet<DateTime>(
  context: context,
  title: context.l10n.customDateAndTime,
  dialogOnDesktop: true,
  nested: true,
  fillAvailableHeight:
      context.isTouch && MediaQuery.textScalerOf(context).scale(1) > 1.5,
  surfaceBuilder: (_, sheet) => _BookmarkReminderPicker(
    location: location,
    zoneName: zoneName,
    initial: initial,
    now: now,
    sheet: sheet,
  ),
  builder: (context) =>
      ShellSheetForm.of<_BookmarkReminderPickerState>(context)._fields(context),
  footerBuilder: (context) =>
      ShellSheetForm.of<_BookmarkReminderPickerState>(context)._footer(context),
);

class _BookmarkReminderPicker extends StatefulWidget {
  const _BookmarkReminderPicker({
    required this.location,
    required this.zoneName,
    required this.initial,
    required this.now,
    required this.sheet,
  });

  final tz.Location location;
  final String zoneName;
  final DateTime initial;
  final DateTime Function() now;
  final Widget sheet;

  @override
  State<_BookmarkReminderPicker> createState() =>
      _BookmarkReminderPickerState();
}

class _BookmarkReminderPickerState extends State<_BookmarkReminderPicker> {
  static const _dateCodec = DIntlDateTextCodec();

  late final DCalendarDate _firstDate;
  late final DCalendarDate _lastDate;
  late final DCalendarDate _initialDate;
  late DCalendarDate? _date;
  late DTimeValue? _time;
  final _dateText = TextEditingController();
  bool _timeValid = true;

  @override
  void initState() {
    super.initState();
    final now = widget.now();
    _firstDate = _localDate(now);
    _lastDate = _localDate(
      BookmarkReminderCalculator.maximumReminderAt(now: now),
    );
    final wallInitial = tz.TZDateTime.from(widget.initial, widget.location);
    final initialDate = DCalendarDate.fromDateTime(wallInitial);
    _initialDate = initialDate.isBefore(_firstDate)
        ? _firstDate
        : initialDate.isAfter(_lastDate)
        ? _lastDate
        : initialDate;
    _date = _initialDate;
    _time = DTimeValue(hour: wallInitial.hour, minute: wallInitial.minute);
    _dateText.addListener(_dateChanged);
  }

  DCalendarDate _localDate(DateTime instant) =>
      DCalendarDate.fromDateTime(tz.TZDateTime.from(instant, widget.location));

  bool _outsideRange(DCalendarDate date) =>
      date.isBefore(_firstDate) || date.isAfter(_lastDate);

  void _dateChanged() {
    final parsed = _dateCodec.tryParse(
      _dateText.text,
      Localizations.localeOf(context),
    );
    final date = parsed == null ? null : DCalendarDate.fromDateTime(parsed);
    if (_date != date) setState(() => _date = date);
  }

  ({DateTime? instant, String? error}) _validate(BuildContext context) {
    final date = _date;
    final time = _time;
    if (date == null || _outsideRange(date) || time == null || !_timeValid) {
      return (instant: null, error: null);
    }
    final instant = BookmarkReminderCalculator.resolveWallTime(
      location: widget.location,
      date: date.dateTimeUtc,
      hour: time.hour,
      minute: time.minute,
    );
    final now = widget.now();
    final error = switch (instant) {
      null => context.l10n.thatLocalTimeDoesNotExistBecauseOfDaylightSavingTime,
      _ when !instant.isAfter(now) => context.l10n.chooseAReminderInTheFuture,
      _
          when instant.isAfter(
            BookmarkReminderCalculator.maximumReminderAt(now: now),
          ) =>
        context.l10n.chooseAReminderNoMoreThan10YearsAway,
      _ => null,
    };
    return (instant: error == null ? instant : null, error: error);
  }

  void _apply(BuildContext context) {
    final instant = _validate(context).instant;
    if (instant == null) {
      setState(() {});
      return;
    }
    DDialogClose.close<DateTime>(context, instant);
  }

  Widget _fields(BuildContext context) {
    final error = _validate(context).error;
    return DTouchFields(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DSpacing.md,
        children: [
          DSheetDescription(
            child: Text(context.l10n.timesUse(widget.zoneName)),
          ),
          DDatePickerInput(
            controller: _dateText,
            initialValue: _initialDate,
            dateCodec: _dateCodec,
            label: context.l10n.date,
            startMonth: _firstDate,
            endMonth: _lastDate,
            today: _firstDate,
            disabled: _outsideRange,
          ),
          DTimeInput(
            initialValue: _time,
            includeSeconds: false,
            label: context.l10n.time,
            mobilePicker: true,
            onChanged: (time) => setState(() => _time = time),
            onValidityChanged: (valid) => setState(() => _timeValid = valid),
          ),
          if (error != null)
            DAlert(
              variant: DAlertVariant.destructive,
              description: DAlertDescription(child: Text(error)),
            ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) => ShellSheetActions(
    children: [
      DButton(
        variant: DButtonVariant.secondary,
        label: Text(context.l10n.cancel),
        onPressed: () => DDialogClose.close<void>(context),
      ),
      DButton(
        key: const ValueKey('bookmark-picker-apply'),
        label: Text(context.l10n.apply),
        onPressed: _validate(context).instant == null
            ? null
            : () => _apply(context),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      ShellSheetForm(state: this, child: widget.sheet);

  @override
  void dispose() {
    _dateText.dispose();
    super.dispose();
  }
}
