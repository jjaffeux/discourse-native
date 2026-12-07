import 'dart:io';

import 'package:discourse_native/src/data/retry_after.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseRetryAfter', () {
    final now = DateTime.utc(2026, 8, 24, 12);
    const maximum = Duration(hours: 1);

    test(
      'numeric delays saturate before integer overflow and retain cap precision',
      () {
        for (final header in [
          '9999999999999999999999999999999999999999999999999',
          '000000000000000000000000000000000000000000000002',
        ]) {
          expect(
            parseRetryAfter(
              header,
              maximum: const Duration(milliseconds: 1500),
              now: now,
            ),
            const Duration(milliseconds: 1500),
          );
        }
        expect(
          parseRetryAfter(
            '1',
            maximum: const Duration(milliseconds: 1500),
            now: now,
          ),
          const Duration(seconds: 1),
        );
      },
    );

    test('uses the local clock when the server Date is unusable', () {
      for (final serverDate in [
        null,
        '',
        '30',
        'Mon Aug',
        'Mon, 24 NotAMonth 2026 12:00:00 GMT',
        '2026-08-24T12:00:00Z',
        'Mon, 24 Aug 2026 12:00:00 GMT, Mon, 24 Aug 2026 12:00:01 GMT',
      ]) {
        expect(
          parseRetryAfter(
            HttpDate.format(now.add(const Duration(seconds: 30))),
            maximum: maximum,
            now: now,
            serverDate: serverDate,
          ),
          const Duration(seconds: 30),
          reason: 'Date: $serverDate',
        );
      }
    });

    test('accepts surrounding whitespace in date headers', () {
      expect(
        parseRetryAfter(
          ' \tMon, 24 Aug 2026 12:00:30 GMT ',
          maximum: maximum,
          now: now.add(const Duration(minutes: 5)),
          serverDate: ' \tMon, 24 Aug 2026 12:00:00 GMT ',
        ),
        const Duration(seconds: 30),
      );
    });

    test('permits an immediate retry at or before the server Date', () {
      for (final seconds in [-30, 0]) {
        expect(
          parseRetryAfter(
            HttpDate.format(now.add(Duration(seconds: seconds))),
            maximum: maximum,
            now: now.subtract(const Duration(minutes: 5)),
            serverDate: HttpDate.format(now),
          ),
          Duration.zero,
          reason: '$seconds seconds after Date',
        );
      }
    });

    test('permits an elapsed HTTP date without a server Date', () {
      expect(
        parseRetryAfter(
          HttpDate.format(now.subtract(const Duration(seconds: 30))),
          maximum: maximum,
          now: now,
        ),
        Duration.zero,
      );
    });

    test('bounds a delay calculated from an untrusted server Date', () {
      expect(
        parseRetryAfter(
          HttpDate.format(now.add(const Duration(seconds: 30))),
          maximum: maximum,
          now: now,
          serverDate: HttpDate.format(DateTime.utc(1970)),
        ),
        maximum,
      );
    });

    test('keeps numeric Retry-After independent of Date', () {
      for (final (header, expected) in [
        ('0', Duration.zero),
        (' 30 ', const Duration(seconds: 30)),
        ('7200', maximum),
      ]) {
        for (final serverDate in [
          HttpDate.format(DateTime.utc(1970)),
          HttpDate.format(DateTime.utc(9999)),
          'Mon Aug',
        ]) {
          expect(
            parseRetryAfter(
              header,
              maximum: maximum,
              now: now,
              serverDate: serverDate,
            ),
            expected,
            reason: 'Retry-After: $header, Date: $serverDate',
          );
        }
      }
    });

    test('leaves unusable Retry-After values to the caller fallback', () {
      for (final header in [null, '', '-1', 'Mon Aug']) {
        expect(
          parseRetryAfter(
            header,
            maximum: maximum,
            now: now,
            serverDate: HttpDate.format(now),
          ),
          isNull,
          reason: 'Retry-After: $header',
        );
      }
    });
  });
}
