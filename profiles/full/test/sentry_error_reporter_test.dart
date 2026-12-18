import 'dart:convert';

import 'package:discourse_native_full/sentry_error_reporter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  test('only release builds on Android and iOS enable reporting', () {
    for (final platform in TargetPlatform.values) {
      expect(
        SentryErrorReporter.forBuild(isRelease: false, platform: platform),
        isNull,
      );
      expect(
        SentryErrorReporter.forBuild(isRelease: true, platform: platform),
        platform == TargetPlatform.android || platform == TargetPlatform.iOS
            ? isNotNull
            : isNull,
      );
    }
  });

  test('uses the Android project with native crash and ANR reporting', () {
    final options = _optionsFor(TargetPlatform.android);

    expect(Uri.parse(options.dsn!).path, '/4512622286733312');
    expect(options.environment, 'production');
    expect(options.enableNativeCrashHandling, isTrue);
    expect(options.anrEnabled, isTrue);
    expect(options.sendDefaultPii, isFalse);
    expect(options.maxBreadcrumbs, 0);
    expect(options.attachScreenshot, isFalse);
    expect(options.attachViewHierarchy, isFalse);
    expect(options.tracesSampleRate, isNull);
  });

  test('uses the iOS project with native crashes and app hangs enabled', () {
    final options = _optionsFor(TargetPlatform.iOS);

    expect(Uri.parse(options.dsn!).path, '/4512623004745728');
    expect(options.environment, 'production');
    expect(options.enableNativeCrashHandling, isTrue);
    expect(options.enableAppHangTracking, isTrue);
    expect(options.sendDefaultPii, isFalse);
    expect(options.captureFailedRequests, isFalse);
    expect(options.recordHttpBreadcrumbs, isFalse);
    expect(options.maxBreadcrumbs, 0);
    expect(options.attachScreenshot, isFalse);
    expect(options.attachViewHierarchy, isFalse);
    expect(options.tracesSampleRate, isNull);
  });

  test(
    'keeps actionable frames without private error or request data',
    () async {
      final options = _optionsFor(TargetPlatform.iOS);
      final event = SentryEvent(
        release: 'org.discourse.native@1.2.3+4',
        dist: '4',
        level: SentryLevel.error,
        exceptions: [
          SentryException(
            type: 'PlatformException',
            value: 'private message',
            mechanism: Mechanism(
              type: 'FlutterError',
              handled: false,
              data: {'message': 'private details'},
            ),
            stackTrace: SentryStackTrace(
              frames: [SentryStackFrame(function: 'openTopic', lineNo: 47)],
            ),
          ),
          SentryException(type: 'FormatException', value: 'private response'),
        ],
        message: SentryMessage('private text'),
        contexts: Contexts()
          ..['flutter_error_details'] = {'information': 'private widget'},
        request: SentryRequest(url: 'https://private.example/?token=key'),
        user: SentryUser(email: 'private@example.test'),
        transaction: '/private',
        breadcrumbs: [Breadcrumb(message: 'private log')],
      );

      final sent = (await options.beforeSend!(event, Hint()))!;
      expect(jsonEncode(sent.toJson()), isNot(contains('private')));
      expect(sent.release, 'org.discourse.native@1.2.3+4');
      expect(sent.dist, '4');
      expect(sent.exceptions!.map((e) => e.type), [
        'PlatformException',
        'FormatException',
      ]);
      final exception = sent.exceptions!.first;
      expect(exception.mechanism!.handled, isFalse);
      expect(exception.stackTrace!.frames.single.function, 'openTopic');
      expect(exception.stackTrace!.frames.single.lineNo, 47);
    },
  );
}

SentryFlutterOptions _optionsFor(TargetPlatform platform) {
  final options = SentryFlutterOptions();
  SentryErrorReporter.forBuild(
    isRelease: true,
    platform: platform,
  )!.configure(options);
  return options;
}
