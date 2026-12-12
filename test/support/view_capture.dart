import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// Captures the current frame, including overlays, without pumping the tester.
Future<void> captureTestView(
  WidgetTester tester,
  String name, {
  required String? directory,
}) async {
  if (directory == null) return;
  await tester.runAsync(() async {
    final view = tester.binding.renderViews.first;
    final builder = ui.SceneBuilder();
    view.debugLayer!.addToScene(builder);
    final scene = builder.build();
    final ui.Image image;
    try {
      image = await scene.toImage(
        view.size.width.round(),
        view.size.height.round(),
      );
    } finally {
      scene.dispose();
    }
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
