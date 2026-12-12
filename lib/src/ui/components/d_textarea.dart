part of 'd_input.dart';

/// A multiline field that grows with its content up to [maxLines].
///
/// The caller owns [controller] and [focusNode]. Form reset restores the text
/// captured on mount. Tapping the label or the field padding focuses the editor.
class DTextarea extends FormField<String> implements _TextInput {
  DTextarea({
    super.key,
    this.controller,
    this.focusNode,
    this.labelText,
    this.semanticLabel,
    this.hintText,
    this.errorText,
    this.onChanged,
    this.keyboardType = TextInputType.multiline,
    this.textCapitalization = TextCapitalization.none,
    this.autofocus = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.minLines = 1,
    this.maxLines,
    this.maxLength,
    this.maxLengthEnforcement,
    super.enabled = true,
    super.validator,
  }) : assert(maxLength == null || maxLength > 0),
       assert(minLines > 0),
       assert(maxLines == null || maxLines >= minLines),
       super(
         initialValue: controller?.text ?? '',
         builder: (state) => (state as _DTextareaState)._build(),
       );

  @override
  final TextEditingController? controller;

  @override
  final FocusNode? focusNode;
  final String? labelText, semanticLabel, hintText, errorText;

  @override
  final ValueChanged<String>? onChanged;

  final TextInputType? keyboardType;

  final TextCapitalization textCapitalization;
  final bool autofocus;
  final int minLines;
  final int? maxLines;

  final bool autocorrect, enableSuggestions;

  final int? maxLength;
  final MaxLengthEnforcement? maxLengthEnforcement;

  @override
  FormFieldState<String> createState() => _DTextareaState();
}

class _DTextareaState extends _TextInputState<DTextarea> {
  Widget _build() {
    final t = DTokens.of(context);
    final error = input.errorText ?? errorText;
    final isInvalid = error != null;
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.android => true,
      _ => false,
    };
    final fontSize = touch ? DiscourseTypography.base : DiscourseTypography.sm;
    final style =
        _group?.editorStyle ??
        Theme.of(context).textTheme.bodyMedium!.copyWith(
          fontSize: fontSize,
          height: (touch ? 24 : 20) / fontSize,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          color: t.foreground,
        );
    final group = _group;
    final enabled = input.enabled && (group?.enabled ?? true);
    group?.report(_focus, enabled, isInvalid);
    final editor = Semantics(
      container: true,
      label: input.semanticLabel ?? input.labelText,
      isRequired: false,
      validationResult: isInvalid
          ? SemanticsValidationResult.invalid
          : SemanticsValidationResult.none,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        enabled: enabled,
        autofocus: input.autofocus,
        style: style,
        decoration: InputDecoration(
          isCollapsed: true,
          isDense: true,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          filled: false,
          contentPadding: EdgeInsets.zero,
          hintText: input.hintText,
          hintStyle: style.copyWith(color: t.mutedForeground),
          counterText: '',
        ),
        cursorColor: t.foreground,
        cursorOpacityAnimates: DControlStyle.caretOpacityAnimates,
        keyboardType: input.keyboardType,
        textInputAction: TextInputAction.newline,
        textCapitalization: input.textCapitalization,
        minLines: input.minLines,
        maxLines: input.maxLines,
        textAlignVertical: TextAlignVertical.top,
        autocorrect: input.autocorrect,
        enableSuggestions: input.enableSuggestions,
        enableInteractiveSelection: true,
        autofillHints: null,
        maxLength: input.maxLength,
        maxLengthEnforcement: input.maxLengthEnforcement,
        contextMenuBuilder: DInput._contextMenu,
        onChanged: input.onChanged,
      ),
    );
    if (group != null) {
      return Padding(padding: group.inputPadding, child: editor);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (input.labelText != null) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: input.enabled ? _focus.requestFocus : null,
            child: ExcludeSemantics(
              child: DLabel(
                enabled: input.enabled,
                style: TextStyle(
                  height: 1.375,
                  color: isInvalid ? t.destructive : null,
                ),
                child: Text(input.labelText!),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        _TextareaSurface(
          enabled: input.enabled,
          invalid: isInvalid,
          focused: _focus.hasFocus,
          onTap: _focus.requestFocus,
          child: editor,
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: style.copyWith(
                fontSize: DiscourseTypography.sm,
                height: 1.5,
                color: t.destructive,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _TextareaSurface extends StatelessWidget {
  const _TextareaSurface({
    required this.child,
    required this.enabled,
    required this.invalid,
    required this.focused,
    required this.onTap,
  });
  final Widget child;
  final bool enabled, invalid, focused;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = DTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(t.controlRadius);
    final border = invalid
        ? t.destructive.withValues(alpha: t.destructive.a * (dark ? .5 : 1))
        : focused && DFocusHighlight.visibleOf(context)
        ? t.focusRing
        : DControlStyle.outlineBorder(t, dark: dark, field: true);
    final ring = invalid
        ? t.destructive.withValues(alpha: t.destructive.a * (dark ? .4 : .2))
        : focused && DFocusHighlight.visibleOf(context)
        ? t.focusRing.withValues(alpha: t.focusRing.a * .5)
        : null;
    // The editor's own recognizers win presses inside it; the surface only
    // claims the padding, which the reference box also makes editable.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onTap: enabled ? onTap : null,
      child: MouseRegion(
        cursor: enabled
            ? SystemMouseCursors.text
            : SystemMouseCursors.forbidden,
        child: Opacity(
          opacity: enabled ? 1 : .5,
          child: IgnorePointer(
            ignoring: !enabled,
            // transition-colors eases the border and fill; the ring is a box
            // shadow outside that property list, so it paints at once.
            child: CustomPaint(
              foregroundPainter: ring == null
                  ? null
                  : _InputRing(color: ring, radius: radius),
              child: AnimatedContainer(
                duration: DMotion.duration(
                  context,
                  const Duration(milliseconds: 150),
                ),
                curve: Curves.fastOutSlowIn,
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: DControlStyle.fieldFill(
                    t,
                    dark: dark,
                    enabled: enabled,
                  ),
                  borderRadius: radius,
                  border: Border.all(color: border),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
