import 'package:flutter/material.dart';

import '../foundation/palette_contrast.dart';

Color opaqueColorOnCanvas(Color color, Brightness brightness) =>
    Color.alphaBlend(
      color,
      brightness == Brightness.dark ? Colors.black : Colors.white,
    );

Color contrastSafeForeground({
  required Color background,
  required Color backdrop,
  required Iterable<Color?> preferred,
}) {
  assert(backdrop.a == 1.0);
  final paintedBackground = Color.alphaBlend(background, backdrop);

  for (final candidate in preferred) {
    if (candidate == null) continue;
    if (paintedContrast(candidate, paintedBackground) >= textContrast) {
      return candidate;
    }
  }

  final blackContrast = paintedContrast(Colors.black, paintedBackground);
  final whiteContrast = paintedContrast(Colors.white, paintedBackground);
  return blackContrast >= whiteContrast ? Colors.black : Colors.white;
}
