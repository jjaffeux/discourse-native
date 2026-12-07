import 'package:discourse_native/src/models/do_not_disturb.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2030, 1, 1, 12);
  test('remaining labels round up in their selected unit', () {
    for (final (remaining, label) in const [
      (Duration(microseconds: 1), '1m'),
      (Duration(minutes: 1), '1m'),
      (Duration(minutes: 1, microseconds: 1), '2m'),
      (Duration(hours: 1), '1h'),
      (Duration(hours: 1, microseconds: 1), '2h'),
      (Duration(days: 1), '1d'),
      (Duration(days: 1, microseconds: 1), '2d'),
    ]) {
      expect(
        doNotDisturbRemainingLabel(now.add(remaining), now: now),
        label,
        reason: '$remaining remaining',
      );
    }
  });

  group('doNotDisturbDurationUntil', () {
    test('wire durations round up to whole minutes', () {
      for (final (remaining, minutes) in const [
        (Duration(microseconds: 1), 1),
        (Duration(minutes: 1, microseconds: -1), 1),
        (Duration(minutes: 1), 1),
        (Duration(minutes: 1, microseconds: 1), 2),
        (Duration(minutes: 30, seconds: 59), 31),
        (Duration(hours: 1, milliseconds: -500), 60),
        (Duration(hours: 1), 60),
      ]) {
        expect(
          doNotDisturbDurationUntil(now.add(remaining), now: now).wireValue,
          minutes,
          reason: '$remaining remaining',
        );
      }
    });

    test('rejects expiry at or before the current instant', () {
      for (final remaining in [
        Duration.zero,
        const Duration(microseconds: -1),
      ]) {
        expect(
          () => doNotDisturbDurationUntil(now.add(remaining), now: now),
          throwsArgumentError,
          reason: '$remaining remaining',
        );
      }
    });

    test('compares instants across UTC and local representations', () {
      final until = now.add(const Duration(seconds: 30)).toLocal();
      expect(doNotDisturbDurationUntil(until, now: now).wireValue, 1);
      expect(
        doNotDisturbDurationUntil(until.toUtc(), now: now.toLocal()).wireValue,
        1,
      );
    });
  });
}
