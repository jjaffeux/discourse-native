import 'dart:io';

import 'package:discourse_native/discourse_bundled.dart';
import 'package:flutter/foundation.dart';

import 'android_error_reporter.dart';
import 'full_plugin_manifest.dart';

void main() => AppBootstrap.production(
  manifest: fullPluginManifest,
  openComponentStyleguide: showComponentStyleguide,
  reporter: kReleaseMode && Platform.isAndroid
      ? const AndroidErrorReporter()
      : null,
).start();
