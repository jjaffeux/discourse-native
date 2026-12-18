import 'package:discourse_native/discourse_bundled.dart';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

final class SentryErrorReporter implements AppErrorReporter {
  const SentryErrorReporter._(this._platform);

  final TargetPlatform _platform;

  static SentryErrorReporter? forBuild({
    required bool isRelease,
    required TargetPlatform platform,
  }) {
    if (!isRelease) return null;
    return switch (platform) {
      TargetPlatform.android ||
      TargetPlatform.iOS => SentryErrorReporter._(platform),
      _ => null,
    };
  }

  // Don't hold the launch screen indefinitely if a native plugin stalls.
  @override
  Future<void> initialize() =>
      SentryFlutter.init(configure).timeout(const Duration(seconds: 5));

  void configure(SentryFlutterOptions options) {
    final isIOS = _platform == TargetPlatform.iOS;
    options
      ..dsn = isIOS
          ? 'https://bcc55ba06b381b30c486e7e11ad98982@o4505646199668736.ingest.us.sentry.io/4512623004745728'
          : 'https://e795cc165b000a0cef920a6e8663d3c1@o4505646199668736.ingest.us.sentry.io/4512622286733312'
      ..environment = 'production'
      ..sendDefaultPii = false
      ..enableAutoNativeBreadcrumbs = false
      ..enablePrintBreadcrumbs = false
      ..maxBreadcrumbs = 0
      ..reportPackages = false
      ..enableAutoPerformanceTracing = false
      ..markAutomaticallyCollectedErrorsAsFatal = false
      ..beforeSend = _prepareEvent;
    // Cocoa can report failed native requests without going through Dart.
    if (isIOS) {
      options
        ..captureFailedRequests = false
        ..recordHttpBreadcrumbs = false;
    }
  }

  @override
  Future<void> reportDeferredError(Object error, StackTrace stack) async {
    await Sentry.captureException(error, stackTrace: stack);
  }

  // Flutter diagnostics, platform messages and exception text may contain
  // private posts, credentials or URLs. Keep types and frames for grouping.
  static SentryEvent _prepareEvent(SentryEvent event, Hint hint) {
    for (final exception in event.exceptions ?? const <SentryException>[]) {
      exception.value = null;
      exception.mechanism?.data = null;
    }
    final contexts = event.contexts;
    return event
      ..message = null
      ..request = null
      ..user = null
      ..breadcrumbs = null
      ..transaction = null
      ..contexts = Contexts(
        app: contexts.app,
        device: contexts.device,
        operatingSystem: contexts.operatingSystem,
        runtimes: contexts.runtimes,
        trace: contexts.trace,
      );
  }
}
