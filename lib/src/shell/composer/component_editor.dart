import 'package:flutter/services.dart';

import '../../plugin_api/composer_syntax.dart';

abstract interface class ComposerComponentEditor {
  void edit();
}

bool replaceComponentSource(
  ComposerEditorHost editor, {
  required int start,
  required int end,
  required String expectedSource,
  required String replacement,
}) {
  if (!editor.isCurrent || !editor.isEditing) return false;
  final text = editor.value.text;
  if (end > text.length || text.substring(start, end) != expectedSource) {
    return false;
  }
  return editor.commitText(
    expectedText: text,
    value: TextEditingValue(
      text: text.replaceRange(start, end, replacement),
      selection: TextSelection.collapsed(offset: start + replacement.length),
    ),
  );
}
