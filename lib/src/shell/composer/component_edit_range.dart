import 'package:flutter/services.dart';

/// An edit splits a hidden block only if an endpoint lies strictly inside it.
bool splitsComposerBlock(TextRange edit, int start, int end) =>
    (start < edit.start && edit.start < end) ||
    (start < edit.end && edit.end < end);

final class ComposerBlockEdit {
  ComposerBlockEdit(this._before, this._after)
    : range = _blockEditRange(_before, _after);

  final TextEditingValue _before, _after;
  final TextRange range;

  bool allows(int start, int end, bool Function(int newEnd) hasReplacement) {
    if (!splitsComposerBlock(range, start, end)) return true;

    final composing = _before.composing;
    if (_before.isComposingRangeValid &&
        !composing.isCollapsed &&
        composing.start < end &&
        composing.end > start) {
      return true;
    }

    // Undo and redo can replace a complete block with shared delimiters.
    // Both carets must be outside it and the new source must still parse.
    final newEnd = end + _after.text.length - _before.text.length;
    bool outside(TextSelection caret, int limit) =>
        caret.isValid &&
        caret.isCollapsed &&
        (caret.extentOffset <= start || caret.extentOffset >= limit);
    return outside(_before.selection, end) &&
        outside(_after.selection, newEnd) &&
        hasReplacement(newEnd);
  }
}

/// A selection can replace a whole block even when both versions share
/// delimiters that would otherwise make the edit look partial.
TextRange _blockEditRange(TextEditingValue before, TextEditingValue after) {
  final selection = before.selection;
  if (selection.isValid &&
      !selection.isCollapsed &&
      after.text.startsWith(before.text.substring(0, selection.start)) &&
      after.text.endsWith(before.text.substring(selection.end))) {
    return selection;
  }
  return composerChangedTextRange(before.text, after.text);
}

/// The range in [before] left after trimming the shared prefix and suffix.
TextRange composerChangedTextRange(String before, String after) {
  var start = 0;
  var end = before.length;
  var newEnd = after.length;
  while (start < end &&
      start < newEnd &&
      before.codeUnitAt(start) == after.codeUnitAt(start)) {
    start++;
  }
  while (end > start &&
      newEnd > start &&
      before.codeUnitAt(end - 1) == after.codeUnitAt(newEnd - 1)) {
    end--;
    newEnd--;
  }
  return TextRange(start: start, end: end);
}
