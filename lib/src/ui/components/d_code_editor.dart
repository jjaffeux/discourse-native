import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart' as editor;
import 'package:highlight/highlight.dart' show Mode;

import '../../foundation/code_syntax.dart';
import '../../theme/code_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/code_editor_theme.dart';
import '../foundation/control_style.dart';
import '../foundation/empty_input_controller.dart';
import 'd_scroll_area.dart';
import 'd_scroll_behavior.dart';

/// Native code controller. The creator owns and disposes it.
///
/// Uses the same highlighting engine as post code blocks. Unknown languages
/// remain editable as plain text; Mermaid has a lightweight authoring grammar.
class DCodeEditingController extends editor.CodeController {
  DCodeEditingController({
    String text = '',
    String? language,
    super.readOnly = false,
  }) : _readOnly = readOnly,
       super(
         text: text,
         language: language == 'mermaid'
             ? _mermaid
             : highlightMode(text, language),
       );
  bool _readOnly;
  @override
  bool get readOnly => _readOnly;
  set readOnly(bool value) => _readOnly = value;

  // Upstream insertStr moves the caret even when its text write is rejected.
  @override
  void insertStr(String str) {
    if (!readOnly && selection.isValid) super.insertStr(str);
  }

  @override
  void insertSelectedWord() {
    if (!readOnly) super.insertSelectedWord();
  }
}

final _mermaid = Mode(
  keywords:
      'flowchart graph sequenceDiagram classDiagram stateDiagram stateDiagram-v2 '
      'erDiagram gantt pie journey gitGraph mindmap timeline subgraph end '
      'direction TB TD BT LR RL participant actor loop alt else opt par and '
      'rect note Note over title section classDef class style linkStyle click',
  contains: [
    Mode(className: 'comment', begin: '%%', end: r'$'),
    Mode(className: 'string', begin: '"', end: '"'),
    Mode(className: 'number', begin: r'\b\d+(\.\d+)?\b'),
    Mode(className: 'operator', begin: r'[-=.]+>|<[-=.]+|---|:::|[{}\[\]()]'),
  ],
);

/// A bounded code editor with native selection, undo, indentation and gutters.
///
/// The editor fills a fixed height or grows with the code up to the parent's
/// maximum height. Longer code scrolls vertically and long lines horizontally.
/// The caller owns [controller] and [focusNode].
/// The kit owns code typography, gutter geometry and live palette styling.
class DCodeEditor extends StatefulWidget {
  const DCodeEditor({
    super.key,
    required this.controller,
    this.focusNode,
    this.onChanged,
    this.onBackspaceAtStart,
    this.readOnly,
    this.backgroundColor,
    this._semanticLabel,
  });

  final DCodeEditingController controller;
  final FocusNode? focusNode;

  /// Called on text changes, including controller commands and external edits.
  final ValueChanged<String>? onChanged;

  /// Called for Backspace at a collapsed caret before the first character,
  /// including in an empty editor. The owner decides how to leave the block.
  final VoidCallback? onBackspaceAtStart;
  final bool? readOnly;

  /// A containing Native well can own the fill while the editor keeps its syntax.
  final Color? backgroundColor;
  final String? _semanticLabel;
  String get semanticLabel => _semanticLabel ?? appL10n.codeEditor;

  @override
  State<DCodeEditor> createState() => _DCodeEditorState();
}

class _DCodeEditorState extends State<DCodeEditor> {
  late String _text;
  late int _lineCount;
  _CodeStartController? _startController;
  bool _mobile = false;
  ScrollController? _verticalScroll;
  @override
  void initState() {
    super.initState();
    _text = widget.controller.text;
    _lineCount = widget.controller.code.lines.length;
    widget.controller.addListener(_changed);
    _readOnly();
  }

  void _readOnly() {
    if (widget.readOnly != null) widget.controller.readOnly = widget.readOnly!;
  }

  bool get _atStart {
    final controller = widget.controller;
    return widget.onBackspaceAtStart != null &&
        !controller.readOnly &&
        controller.selection.isCollapsed &&
        controller.selection.start == 0 &&
        controller.value.composing.isCollapsed;
  }

  DCodeEditingController? get _startSource =>
      _mobile && _atStart ? widget.controller : null;

  bool get _startChanged =>
      _startSource != _startController?.source ||
      (_startController != null &&
          _startController!.sourceText != widget.controller.text);

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _atStart &&
        (widget.focusNode?.hasPrimaryFocus ?? true)) {
      widget.onBackspaceAtStart!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _changed() {
    final text = widget.controller.text;
    if (_startChanged) setState(() {});
    if (text == _text) return;
    _text = text;
    final lines = widget.controller.code.lines.length;
    if (lines != _lineCount) setState(() => _lineCount = lines);
    widget.onChanged?.call(text);
  }

  void _captureVerticalScroll(ScrollController controller) {
    if (identical(_verticalScroll, controller)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || identical(_verticalScroll, controller)) return;
      setState(() => _verticalScroll = controller);
    });
  }

  @override
  void didUpdateWidget(DCodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      _text = widget.controller.text;
      _lineCount = widget.controller.code.lines.length;
      widget.controller.addListener(_changed);
    }
    _readOnly();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _startController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    _mobile = DControlStyle.isTouch(context);
    if (_startChanged) {
      _startController?.dispose();
      final source = _startSource;
      _startController = source == null
          ? null
          : _CodeStartController(source, () {
              if (_atStart) widget.onBackspaceAtStart!();
            });
    }
    final controller = _startController ?? widget.controller;
    final tokens = DTokens.of(context);
    final syntax = codeEditorStyles(theme);
    if (widget.backgroundColor case final color?) {
      syntax['root'] = syntax['root']!.copyWith(backgroundColor: color);
    }
    final style = monospaceTextStyle.copyWith(
      fontSize: DControlStyle.labelFontSize,
      height: 1.8,
      color: tokens.foreground,
    );
    final numberPainter = TextPainter(
      text: TextSpan(text: '9' * _lineCount.toString().length, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    // Upstream subtracts 16px for each disabled error and folding column.
    final gutterWidth = numberPainter.width.ceilToDouble() + 12 + 32;
    // CodeField and its gutter each inset the lines by 16 on both ends.
    final contentHeight = numberPainter.height * _lineCount + 2 * 16;
    numberPainter.dispose();
    final field = Semantics(
      container: true,
      label: widget.semanticLabel,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: DScrollBar(
          controller: _verticalScroll,
          showScrollbar: _verticalScroll != null,
          notificationDepth: 1,
          child: ScrollConfiguration(
            behavior: _CodeEditorScrollBehavior(
              delegate: ScrollConfiguration.of(context),
              editingController: controller,
              onVerticalScroll: _captureVerticalScroll,
            ),
            child: editor.CodeTheme(
              data: editor.CodeThemeData(styles: syntax),
              child: Focus(
                canRequestFocus: false,
                onKeyEvent: _handleKey,
                child: editor.CodeField(
                  controller: controller,
                  focusNode: widget.focusNode,
                  readOnly: widget.controller.readOnly,
                  expands: true,
                  wrap: false,
                  background:
                      widget.backgroundColor ??
                      codeEditorColors(theme).blockBackground,
                  padding: const EdgeInsets.symmetric(vertical: DSpacing.md),
                  textStyle: style,
                  cursorColor: tokens.foreground,
                  gutterStyle: editor.GutterStyle(
                    width: gutterWidth,
                    margin: 12,
                    showErrors: false,
                    showFoldingHandles: false,
                    textStyle: style.copyWith(color: tokens.mutedForeground),
                  ),
                  textSelectionTheme: TextSelectionThemeData(
                    selectionColor: theme.colorScheme.primary.withValues(
                      alpha: .28,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return SizedBox(height: contentHeight, child: field);
  }
}

/// Mobile keyboards send no edit for Backspace at offset zero. Present a
/// removable boundary only while the caret is there. The source controller
/// still owns syntax, editing commands and the unprefixed undo history.
class _CodeStartController extends editor.CodeController {
  _CodeStartController(this.source, this.onBackspace)
    : sourceText = source.text,
      super(
        text: '${EmptyInputController.boundary}${source.text}',
        modifiers: const [],
      ) {
    super.value = value.copyWith(
      selection: const TextSelection.collapsed(offset: 1),
    );
  }

  final DCodeEditingController source;
  final String sourceText;
  final VoidCallback onBackspace;

  @override
  Map<Type, Action<Intent>> get actions => source.actions;

  @override
  set value(TextEditingValue next) {
    if (next == value) return;
    if (next.selection.isCollapsed &&
        next.selection.start == 0 &&
        next.composing.isCollapsed) {
      if (next.text == sourceText && source.text == sourceText) {
        onBackspace();
        return;
      }
      // A tap on the leading edge must keep the boundary before the caret.
      if (next.text == text) return;
    }
    super.value = next;
    source.value = EmptyInputController.decode(next);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    bool? withComposing,
  }) => TextSpan(
    style: style,
    children: [
      const TextSpan(text: EmptyInputController.boundary, semanticsLabel: ''),
      source.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      ),
    ],
  );
}

class _CodeEditorScrollBehavior extends DScrollBehavior {
  const _CodeEditorScrollBehavior({
    required super.delegate,
    required this.editingController,
    required this.onVerticalScroll,
  });

  final editor.CodeController editingController;
  final ValueChanged<ScrollController> onVerticalScroll;

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (axisDirectionToAxis(details.direction) == Axis.horizontal) {
      return DScrollBar(
        controller: details.controller,
        axis: Axis.horizontal,
        thumbVisibility: false,
        child: child,
      );
    }
    final controller = details.controller;
    if (controller != null &&
        identical(
          context.findAncestorWidgetOfExactType<EditableText>()?.controller,
          editingController,
        )) {
      onVerticalScroll(controller);
    }
    return child;
  }
}
