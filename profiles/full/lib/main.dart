import 'package:discourse_native/discourse_bundled.dart';
import 'package:flutter/foundation.dart';

import 'full_plugin_manifest.dart';
import 'sentry_error_reporter.dart';

void main() => AppBootstrap.production(
  manifest: fullPluginManifest,
  openComponentStyleguide: showComponentStyleguide,
  reporter: SentryErrorReporter.forBuild(
    isRelease: kReleaseMode,
    platform: defaultTargetPlatform,
  ),
).start();
