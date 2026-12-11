import 'dart:ui' show FontFeature, SemanticsValidationResult;

import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../../foundation/icons/d_icon_data.dart';
import '../../foundation/icons/d_icons.dart';
import '../../foundation/icons/d_native_icons.dart';
import '../../theme/d_icon.dart';
import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import '../foundation/control_style.dart';
import '../foundation/focus_highlight.dart';
import '../foundation/interactive_row.dart';
import '../foundation/phone_sheet.dart';
import '../foundation/touch_target.dart';
import 'd_button.dart';
import 'd_input_group.dart';
import 'd_popover.dart';
import 'd_scroll_area.dart';
import 'd_separator.dart';
import 'd_sheet.dart';
import 'd_sheet_scroll_body.dart';

enum DComboboxChangeReason {
  input,
  itemPress,
  clear,
  chipRemove,
  keyboard,
  triggerPress,
  outsidePress,
  escape,
  lifecycle,
  imperative,
  formReset,
  pointer,
}

typedef DComboboxFilter<T> = bool Function(T value, String query, String label);
typedef DComboboxValueChanged<T> =
    void Function(T? value, DComboboxChangeReason reason);
typedef DComboboxValuesChanged<T> =
    void Function(List<T> values, DComboboxChangeReason reason);
typedef DComboboxQueryChanged =
    void Function(String query, DComboboxChangeReason reason);
typedef DComboboxOpenChanged =
    void Function(bool open, DComboboxChangeReason reason);
typedef DComboboxHighlightChanged<T> =
    void Function(T? value, DComboboxChangeReason reason);
typedef DComboboxItemBuilder<T> =
    Widget Function(BuildContext context, DComboboxOption<T> option);

/// Builds the control at the end of [option]'s row, or null for none.
typedef DComboboxItemTrailingBuilder<T> =
    Widget? Function(BuildContext context, DComboboxOption<T> option);
typedef DComboboxChipBuilder<T> =
    Widget Function(BuildContext context, T value);

@immutable
class DComboboxOption<T> {
  const DComboboxOption({
    required this.value,
    required this.label,
    this.enabled = true,
    this.searchText,
    this.itemKey,
    this.icon,
    this.count,
    this.semanticLabel,
  });

  final T value;
  final String label;
  final bool enabled;
  final String? searchText;
  final Key? itemKey;
  final Widget? icon;
  final int? count;
  final String? semanticLabel;
}

@immutable
class DComboboxOptionGroup<T> {
  const DComboboxOptionGroup({this.label, required this.options})
    : inSheetFooter = false;

  const DComboboxOptionGroup.sheetFooter({required this.options})
    : label = null,
      inSheetFooter = true;

  final String? label;
  final bool inSheetFooter;
  final List<DComboboxOption<T>> options;
}

/// Imperative access to a mounted [DCombobox].
///
/// The caller owns and disposes a borrowed controller. Calls while detached are
/// intentionally ignored.
class DComboboxController<T> extends ChangeNotifier {
  _DComboboxState<T>? _owner;
  bool _disposed = false;

  bool get isOpen => _owner?.isOpen ?? false;

  void highlight(T? value) =>
      _owner?._requestHighlight(value, DComboboxChangeReason.imperative);

  void _attach(_DComboboxState<T> owner) {
    if (_disposed) return;
    _owner = owner;
  }

  void _detach(_DComboboxState<T> owner) {
    if (identical(_owner, owner)) _owner = null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    super.dispose();
  }
}

/// A filterable, shadcn/Base UI-style single or multiple selection field.
///
/// The ordinary constructor owns a single value. [DCombobox.controlled] gives
/// ownership to the parent, including a controlled null value. The equivalent
/// multiple-selection constructors are [DCombobox.multiple] and
/// [DCombobox.multipleControlled]. Query and popup state can independently be
/// controlled with [query]/[open]. Items may be replaced while an asynchronous
/// adapter is loading; selection is retained and stale highlights are removed.
/// Networking, debouncing and result authority remain outside this widget.
class DCombobox<T> extends FormField<List<T>> {
  // The validator is adapted from T? to List<T>.
  DCombobox({
    super.key,
    required this.options,
    required this.anchor,
    required this.content,

    this.groups = const [],
    this.onChanged,
    this.controller,
    this.textController,
    this.focusNode,
    this.query,

    this.onQueryChanged,
    this.open,

    this.onOpenChanged,
    this.highlightedValue,
    this.highlightControlled = false,
    this.onHighlightChanged,
    this.autoHighlight = false,
    this.loopFocus = true,
    this.restoreFocus = true,

    this.filterLocally = true,
    this.filter,
    this.equals,
    this.itemToStringLabel,

    this.closeOnSelect = true,

    super.enabled = true,
  }) : multiple = false,
       controlled = false,
       controlledValues = const [],
       initialValues = List<T>.unmodifiable([?null]),
       onValuesChanged = null,
       singleValidator = null,
       assert(options.isEmpty || groups.isEmpty),
       assert(textController == null || query == null),
       super(
         initialValue: List<T>.unmodifiable([?null]),
         validator: null,
         onSaved: null,
         builder: (state) => (state as _DComboboxState<T>)._build(),
       );

  // The validator is adapted from T? to List<T>.
  DCombobox.controlled({
    super.key,
    required T? value,
    required this.options,
    required this.anchor,
    required this.content,
    required this.onChanged,
    this.groups = const [],
    this.controller,
    this.textController,
    this.focusNode,
    this.query,

    this.onQueryChanged,
    this.open,

    this.onOpenChanged,
    this.highlightedValue,
    this.highlightControlled = false,
    this.onHighlightChanged,
    this.autoHighlight = false,
    this.loopFocus = true,
    this.restoreFocus = true,

    this.filterLocally = true,
    this.filter,
    this.equals,
    this.itemToStringLabel,

    this.closeOnSelect = true,

    super.enabled = true,
  }) : multiple = false,
       controlled = true,
       controlledValues = List<T>.unmodifiable([?value]),
       initialValues = List<T>.unmodifiable([?value]),
       onValuesChanged = null,
       singleValidator = null,
       assert(options.isEmpty || groups.isEmpty),
       assert(textController == null || query == null),
       super(
         initialValue: List<T>.unmodifiable([?value]),
         validator: null,
         onSaved: null,
         builder: (state) => (state as _DComboboxState<T>)._build(),
       );

  // ignore: use_super_parameters, named constructor keeps the public API symmetric.
  DCombobox.multiple({
    super.key,
    required this.options,
    required this.anchor,
    required this.content,

    this.groups = const [],
    this.onValuesChanged,
    this.controller,
    this.textController,
    this.focusNode,
    this.query,

    this.onQueryChanged,
    this.open,

    this.onOpenChanged,
    this.highlightedValue,
    this.highlightControlled = false,
    this.onHighlightChanged,
    this.autoHighlight = false,
    this.loopFocus = true,
    this.restoreFocus = true,

    this.filterLocally = true,
    this.filter,
    this.equals,
    this.itemToStringLabel,

    this.closeOnSelect = true,

    super.enabled = true,
  }) : multiple = true,
       controlled = false,
       controlledValues = const [],
       initialValues = List<T>.unmodifiable(const []),
       onChanged = null,
       singleValidator = null,
       assert(options.isEmpty || groups.isEmpty),
       assert(textController == null || query == null),
       super(
         initialValue: List<T>.unmodifiable(const []),
         validator: null,
         builder: (state) => (state as _DComboboxState<T>)._build(),
       );

  // ignore: use_super_parameters, named constructor keeps the public API symmetric.
  DCombobox.multipleControlled({
    super.key,
    required List<T> value,
    required this.options,
    required this.anchor,
    required this.content,
    required this.onValuesChanged,
    this.groups = const [],
    this.controller,
    this.textController,
    this.focusNode,
    this.query,

    this.onQueryChanged,
    this.open,

    this.onOpenChanged,
    this.highlightedValue,
    this.highlightControlled = false,
    this.onHighlightChanged,
    this.autoHighlight = false,
    this.loopFocus = true,
    this.restoreFocus = true,

    this.filterLocally = true,
    this.filter,
    this.equals,
    this.itemToStringLabel,

    this.closeOnSelect = true,

    super.enabled = true,
  }) : multiple = true,
       controlled = true,
       controlledValues = List<T>.unmodifiable(value),
       initialValues = List<T>.unmodifiable(value),
       onChanged = null,
       singleValidator = null,
       assert(options.isEmpty || groups.isEmpty),
       assert(textController == null || query == null),
       super(
         initialValue: List<T>.unmodifiable(value),
         validator: null,
         builder: (state) => (state as _DComboboxState<T>)._build(),
       );

  final List<DComboboxOption<T>> options;
  final List<DComboboxOptionGroup<T>> groups;
  final Widget anchor;
  final DComboboxContent content;
  final bool multiple;
  final bool controlled;
  final List<T> controlledValues;
  final List<T> initialValues;
  final DComboboxValueChanged<T>? onChanged;
  final DComboboxValuesChanged<T>? onValuesChanged;
  final DComboboxController<T>? controller;
  final TextEditingController? textController;
  final FocusNode? focusNode;
  final String? query;

  final DComboboxQueryChanged? onQueryChanged;
  final bool? open;

  final DComboboxOpenChanged? onOpenChanged;
  final T? highlightedValue;
  final bool highlightControlled;
  final DComboboxHighlightChanged<T>? onHighlightChanged;
  final bool autoHighlight;
  final bool loopFocus;

  /// Restore the trigger after dismissal. Completion editors can disable this
  /// when focus should continue to a neighboring input instead.
  final bool restoreFocus;

  final bool filterLocally;
  final DComboboxFilter<T>? filter;
  final bool Function(T left, T right)? equals;
  final String Function(T value)? itemToStringLabel;

  final bool closeOnSelect;

  final FormFieldValidator<T?>? singleValidator;

  @override
  FormFieldState<List<T>> createState() => _DComboboxState<T>();
}

class _DComboboxState<T> extends FormFieldState<List<T>> {
  late final DComboboxController<T> _ownedController;
  late final TextEditingController _ownedTextController;
  late final FocusNode _ownedFocusNode;
  late final DPopoverController _popoverController;
  final GlobalKey _anchorKey = GlobalKey();
  final Map<DComboboxOption<T>, GlobalKey> _itemKeys = Map.identity();
  final Set<_DComboboxListState<T>> _lists = {};
  T? _pointerHighlightValue;
  final Map<T, FocusNode> _chipFocusNodes = {};
  late final List<T> _resetValues;
  late final String _resetQuery;
  bool _open = false;
  T? _highlighted;
  bool _syncingText = false;
  String? _pendingSelectionText;
  int _anchorInputs = 0;
  double? _anchorWidth;

  DCombobox<T> get combobox => widget as DCombobox<T>;
  DComboboxController<T> get _controller =>
      combobox.controller ?? _ownedController;
  TextEditingController get textController =>
      combobox.textController ?? _ownedTextController;
  FocusNode get focusNode => combobox.focusNode ?? _ownedFocusNode;
  List<T> get selectedValues => List<T>.unmodifiable(
    combobox.controlled ? combobox.controlledValues : value ?? const [],
  );
  T? get highlightedValue =>
      combobox.highlightControlled ? combobox.highlightedValue : _highlighted;
  String get query => combobox.query ?? textController.text;
  bool get isOpen => combobox.content.isInline || (combobox.open ?? _open);
  bool get enabled => combobox.enabled;
  bool get mutable => (enabled);

  List<DComboboxOption<T>> get _allOptions => combobox.groups.isEmpty
      ? combobox.options
      : [for (final group in combobox.groups) ...group.options];

  bool _equal(T left, T right) =>
      combobox.equals?.call(left, right) ?? left == right;

  bool _contains(Iterable<T> values, T value) =>
      values.any((candidate) => _equal(candidate, value));

  DComboboxOption<T>? optionFor(T value) =>
      _allOptions.where((option) => _equal(option.value, value)).firstOrNull;

  String labelFor(T value) =>
      combobox.itemToStringLabel?.call(value) ??
      optionFor(value)?.label ??
      '$value';

  // Options are immutable, so an option's lowercased search text is computed
  // once however many lists, filters and comboboxes it passes through.
  static final Expando<String> _lowercaseSearchText = Expando();

  static String _searchTextOf(DComboboxOption<Object?> option) =>
      _lowercaseSearchText[option] ??= (option.searchText ?? option.label)
          .toLowerCase();

  // Every input to the filter except the query belongs to the widget, so a
  // result stands until the widget or the query changes; the list, the empty
  // state and keyboard navigation each read it within the same build.
  DCombobox<T>? _filteredFor;
  String? _filteredQuery;
  bool? _filteredEdited;
  List<DComboboxOption<T>> _filtered = const [];

  // The label a selection leaves in the editor is not a search: an opened list
  // stays whole until the reader edits that text.
  bool _queryEditedSinceOpen = false;

  bool _queryIsSelection(String normalized) {
    final selected = selectedValues.firstOrNull;
    return !_queryEditedSinceOpen &&
        !combobox.multiple &&
        selected != null &&
        normalized == labelFor(selected).trim();
  }

  List<DComboboxOption<T>> get filteredOptions {
    final query = this.query;
    if (identical(_filteredFor, combobox) &&
        _filteredQuery == query &&
        _filteredEdited == _queryEditedSinceOpen) {
      return _filtered;
    }
    final normalized = query.trim();
    final lowercase = normalized.toLowerCase();
    final filtering =
        combobox.filterLocally &&
        normalized.isNotEmpty &&
        !_queryIsSelection(normalized);
    var result = _allOptions
        .where((option) {
          if (!filtering) return true;
          if (combobox.filter case final filter?) {
            return filter(
              option.value,
              normalized,
              option.searchText ?? option.label,
            );
          }
          return _searchTextOf(option).contains(lowercase);
        })
        .toList(growable: false);

    _filteredFor = combobox;
    _filteredQuery = query;
    _filteredEdited = _queryEditedSinceOpen;
    return _filtered = result;
  }

  @override
  void initState() {
    super.initState();
    _ownedController = DComboboxController<T>();
    _ownedTextController = TextEditingController(text: '');
    _ownedFocusNode = FocusNode(debugLabel: 'DCombobox input');
    _popoverController = DPopoverController();
    _open = false;
    _highlighted = combobox.highlightedValue;
    _controller._attach(this);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    focusNode.addListener(_focusChanged);
    textController.addListener(_textChanged);
    final selected = selectedValues.firstOrNull;
    if (!combobox.content.isInline &&
        !combobox.multiple &&
        textController.text.isEmpty &&
        selected != null) {
      _replaceText(labelFor(selected));
    }
    _resetValues = List<T>.unmodifiable(selectedValues);
    _resetQuery = textController.text;
    if (combobox.content.isInline &&
        combobox.autoHighlight &&
        !combobox.highlightControlled &&
        _highlighted == null) {
      _highlighted = filteredOptions
          .where((option) => option.enabled)
          .firstOrNull
          ?.value;
    }
  }

  @override
  void didUpdateWidget(covariant DCombobox<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != combobox.controller) {
      (oldWidget.controller ?? _ownedController)._detach(this);
      _controller._attach(this);
    }
    if (oldWidget.focusNode != combobox.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode).removeListener(_focusChanged);
      focusNode.addListener(_focusChanged);
    }
    if (oldWidget.textController != combobox.textController) {
      (oldWidget.textController ?? _ownedTextController).removeListener(
        _textChanged,
      );
      textController.addListener(_textChanged);
    }
    if (combobox.controlled &&
        !_sameValues(oldWidget.controlledValues, combobox.controlledValues)) {
      setValue(List<T>.unmodifiable(combobox.controlledValues));
      if (!combobox.content.isInline &&
          !combobox.multiple &&
          combobox.query == null) {
        final selected = combobox.controlledValues.firstOrNull;
        _showSelection(
          selected == null ? '' : labelFor(selected),
          afterUpdate: true,
        );
      }
    }
    if (combobox.query case final controlledQuery?
        when controlledQuery != textController.text) {
      _syncTextAfterUpdate(controlledQuery);
    }
    if (!combobox.enabled && oldWidget.enabled) {
      _requestOpen(false, DComboboxChangeReason.lifecycle);
      focusNode.unfocus();
    }
    final highlighted = highlightedValue;
    if (highlighted != null &&
        !filteredOptions.any(
          (o) => o.enabled && _equal(o.value, highlighted),
        )) {
      _requestHighlight(null, DComboboxChangeReason.input);
    }
    final options = Set<DComboboxOption<T>>.identity()..addAll(_allOptions);
    _itemKeys.removeWhere((option, _) => !options.contains(option));
    _revealOptions(highlightedValue);

    _controller._changed();
  }

  bool _sameValues(List<T> left, List<T> right) =>
      left.length == right.length &&
      left.indexed.every((entry) => _equal(entry.$2, right[entry.$1]));

  void _syncTextAfterUpdate(String text) {
    if (!combobox.content.sheetOnMobile &&
        !combobox.content.fullScreenOnMobile) {
      _replaceText(text);
      return;
    }
    // A sheet's editor lives in another route, outside this build subtree.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && textController.text != text) _replaceText(text);
    });
  }

  // An input in the anchor shows the selection as soon as it changes. One
  // inside the popup is still painting the popup's exit, so it takes the
  // selection as the popup opens again.
  void _showSelection(String text, {bool afterUpdate = false}) {
    if (_anchorInputs == 0) {
      _pendingSelectionText = text;
      return;
    }
    _pendingSelectionText = null;
    afterUpdate ? _syncTextAfterUpdate(text) : _replaceText(text);
  }

  void _replaceText(String text) {
    _syncingText = true;
    textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _syncingText = false;
  }

  void _textChanged() {
    if (!_syncingText && combobox.query == null) setState(() {});
  }

  void _focusChanged() {
    if (!mounted) return;
    setState(() {});
    if (focusNode.hasFocus && enabled) {
      _requestOpen(true, DComboboxChangeReason.input);
    }
  }

  void _measureAnchor() {
    final box = _anchorKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) _anchorWidth = box.size.width;
  }

  void _requestOpen(
    bool open,
    DComboboxChangeReason reason, {
    bool focusInput = false,
  }) {
    if (!mounted || combobox.content.isInline || (open && !enabled)) return;
    if (open == isOpen) {
      if (open && focusInput) _focusInputAfterBuild();
      return;
    }
    _measureAnchor();
    if (open) _queryEditedSinceOpen = false;
    if (open && _pendingSelectionText != null) {
      _replaceText(_pendingSelectionText!);
      _pendingSelectionText = null;
    }
    if (combobox.open == null) _open = open;
    combobox.onOpenChanged?.call(open, reason);
    if (open && combobox.autoHighlight && highlightedValue == null) {
      _highlightFirst(reason);
    }
    if (!open && reason == DComboboxChangeReason.escape && !combobox.multiple) {
      final selected = selectedValues.firstOrNull;
      _showSelection(selected == null ? '' : labelFor(selected));
    }
    setState(() {});
    _controller._changed();
    if (open && focusInput && !_usesSheetFooter) _focusInputAfterBuild();
    _revealOptions(
      open ? highlightedValue ?? selectedValues.firstOrNull : null,
    );
  }

  void _focusInputAfterBuild() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isOpen && focusNode.canRequestFocus) {
        focusNode.requestFocus();
      }
    });
  }

  void _requestQuery(
    String next,
    DComboboxChangeReason reason, {
    bool openPopup = true,
  }) {
    if (!mutable) return;
    if (reason == DComboboxChangeReason.input) _queryEditedSinceOpen = true;
    if (combobox.query == null && textController.text != next) {
      _replaceText(next);
    }
    combobox.onQueryChanged?.call(next, reason);
    if (openPopup) _requestOpen(true, reason);
    if (openPopup && combobox.autoHighlight) {
      _highlightFirst(reason);
    } else {
      _requestHighlight(null, reason);
    }
    setState(() {});
  }

  void _highlightFirst(DComboboxChangeReason reason) {
    final first = filteredOptions.where((option) => option.enabled).firstOrNull;
    _requestHighlight(first?.value, reason);
  }

  void _requestHighlight(T? value, DComboboxChangeReason reason) {
    if (value != null && !(optionFor(value)?.enabled ?? false)) return;
    if (!combobox.highlightControlled) _highlighted = value;
    combobox.onHighlightChanged?.call(value, reason);
    if (mounted) setState(() {});
    _controller._changed();
    _pointerHighlightValue = reason == DComboboxChangeReason.pointer
        ? value
        : null;
    _revealOptions(highlightedValue);
  }

  bool get _highlightFromPointer {
    final pointer = _pointerHighlightValue;
    final highlighted = highlightedValue;
    return pointer != null &&
        highlighted != null &&
        _equal(pointer, highlighted);
  }

  void _revealOptions(T? value) {
    for (final list in _lists) {
      list.reveal(_highlightFromPointer ? null : value);
    }
  }

  void _moveHighlight(int delta) {
    final candidates = filteredOptions
        .where((option) => option.enabled)
        .toList();
    if (candidates.isEmpty) return;
    if (!isOpen) _requestOpen(true, DComboboxChangeReason.keyboard);
    final current = highlightedValue;
    var index = current == null
        ? (delta > 0 ? -1 : candidates.length)
        : candidates.indexWhere((option) => _equal(option.value, current));
    if (current != null &&
        ((delta > 0 && index == candidates.length - 1) ||
            (delta < 0 && index == 0))) {
      if (combobox.loopFocus) {
        _requestHighlight(null, DComboboxChangeReason.keyboard);
      }
      return;
    }
    final next = (index + delta).clamp(0, candidates.length - 1);
    _requestHighlight(candidates[next].value, DComboboxChangeReason.keyboard);
  }

  void _select(DComboboxOption<T> option, DComboboxChangeReason reason) {
    if (!mutable || !option.enabled) return;
    if (combobox.multiple) {
      final next = [...selectedValues];
      final index = next.indexWhere((value) => _equal(value, option.value));
      if (index < 0) {
        next.add(option.value);
      } else {
        next.removeAt(index);
      }
      _emitValues(next, reason);
      _requestQuery('', reason, openPopup: !combobox.closeOnSelect);
      if (combobox.closeOnSelect) _requestOpen(false, reason);
    } else {
      final reselected = _contains(selectedValues, option.value);
      _emitValues([option.value], reason);
      if (!combobox.content.isInline && !combobox.controlled) {
        _replaceText(option.label);
        combobox.onQueryChanged?.call(option.label, reason);
      } else if (!combobox.content.isInline &&
          reselected &&
          combobox.query == null) {
        // An unchanged controlled value never reaches didUpdateWidget's sync,
        // which would otherwise replace the typed filter with the label.
        _showSelection(labelFor(option.value), afterUpdate: true);
      }
      _requestOpen(!combobox.closeOnSelect, reason);
    }
    // A closing popup restores its trigger; refocusing its input can reopen it.
    if (!combobox.closeOnSelect && focusNode.canRequestFocus) {
      focusNode.requestFocus();
    }
  }

  void _emitValues(List<T> values, DComboboxChangeReason reason) {
    final frozen = List<T>.unmodifiable(values);
    if (!combobox.controlled) didChange(frozen);
    if (combobox.multiple) {
      combobox.onValuesChanged?.call(frozen, reason);
    } else {
      combobox.onChanged?.call(frozen.firstOrNull, reason);
    }
    _controller._changed();
    setState(() {});
  }

  void _remove(T value, DComboboxChangeReason reason) {
    if (!mutable) return;
    _emitValues(
      selectedValues.where((candidate) => !_equal(candidate, value)).toList(),
      reason,
    );
    focusNode.requestFocus();
  }

  bool get _usesSheetFooter =>
      combobox.content._adaptiveSheet == _DComboboxAdaptiveSheet.withFooter &&
      DControlStyle.isTouch(context);

  bool _submitSheetSearch() {
    if (!_usesSheetFooter || !mutable || !isOpen) return false;
    if (query.trim().isEmpty) {
      _requestOpen(false, DComboboxChangeReason.keyboard);
      return true;
    }
    final option = filteredOptions
        .where((option) => option.enabled)
        .firstOrNull;
    if (option == null) return false;
    _select(option, DComboboxChangeReason.keyboard);
    return true;
  }

  bool _submitHighlighted() {
    final highlighted = highlightedValue;
    if (!mutable || !isOpen || highlighted == null) return false;
    final option = filteredOptions
        .where((option) => option.enabled && _equal(option.value, highlighted))
        .firstOrNull;
    if (option == null) return false;
    _select(option, DComboboxChangeReason.keyboard);
    return true;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!enabled) return KeyEventResult.ignored;
    final editing = textController.value;
    if (editing.isComposingRangeValid && !editing.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _moveHighlight(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _moveHighlight(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        return (_submitHighlighted() || _submitSheetSearch())
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      case LogicalKeyboardKey.escape when isOpen && !combobox.content.isInline:
        _requestOpen(false, DComboboxChangeReason.escape);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.backspace
          when combobox.multiple && query.isEmpty && selectedValues.isNotEmpty:
        _remove(selectedValues.last, DComboboxChangeReason.keyboard);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final selection = textController.selection;
    final towardPreviousChip = event.logicalKey == LogicalKeyboardKey.arrowLeft
        ? Directionality.of(context) == TextDirection.ltr
        : event.logicalKey == LogicalKeyboardKey.arrowRight &&
              Directionality.of(context) == TextDirection.rtl;
    if (!focusNode.hasFocus ||
        !combobox.multiple ||
        selectedValues.isEmpty ||
        query.isNotEmpty ||
        !selection.isCollapsed ||
        selection.extentOffset > 0 ||
        !towardPreviousChip) {
      return false;
    }
    final chipFocus = chipFocusFor(selectedValues.last);
    if (chipFocus == null || !chipFocus.canRequestFocus) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && focusNode.hasFocus && chipFocus.canRequestFocus) {
        chipFocus.requestFocus();
      }
    });
    return true;
  }

  MapEntry<T, V>? _entryFor<V>(Map<T, V> entries, T value) =>
      entries.entries.where((entry) => _equal(entry.key, value)).firstOrNull;

  GlobalKey keyFor(DComboboxOption<T> option) =>
      _itemKeys.putIfAbsent(option, GlobalKey.new);

  void registerChip(T value, FocusNode focusNode) {
    final existing = _entryFor(_chipFocusNodes, value);
    if (existing != null && !identical(existing.key, value)) {
      _chipFocusNodes.remove(existing.key);
    }
    _chipFocusNodes[value] = focusNode;
  }

  void unregisterChip(T value, FocusNode focusNode) {
    final existing = _entryFor(_chipFocusNodes, value);
    if (existing != null && identical(existing.value, focusNode)) {
      _chipFocusNodes.remove(existing.key);
    }
  }

  FocusNode? chipFocusFor(T value) => _entryFor(_chipFocusNodes, value)?.value;

  @override
  void reset() {
    super.reset();
    if (!combobox.controlled) setValue(_resetValues);
    _pendingSelectionText = null;
    _replaceText(_resetQuery);
    combobox.onQueryChanged?.call(_resetQuery, DComboboxChangeReason.formReset);
    if (combobox.multiple) {
      combobox.onValuesChanged?.call(
        _resetValues,
        DComboboxChangeReason.formReset,
      );
    } else {
      combobox.onChanged?.call(
        _resetValues.firstOrNull,
        DComboboxChangeReason.formReset,
      );
    }
    _requestOpen(false, DComboboxChangeReason.formReset);
  }

  Widget _build() {
    if (combobox.content.isInline) {
      return _DComboboxScope<T>(
        state: this,
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: combobox.content.semanticLabel,
          child: TextFieldTapRegion(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                combobox.anchor,
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: combobox.content.maxHeight,
                    ),
                    child: combobox.content,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final popupWidth = combobox.content.width ?? _anchorWidth ?? 320;
    final adaptiveSheet = combobox.content._adaptiveSheet;
    final expandedSheet = adaptiveSheet == _DComboboxAdaptiveSheet.expanded;
    return _DComboboxScope<T>(
      state: this,
      child: DPopover(
        sheetOnMobile: combobox.content.sheetOnMobile,
        fullScreenOnMobile: combobox.content.fullScreenOnMobile,
        mobileSheetVariant: adaptiveSheet != null
            ? DSheetVariant.adaptiveMenu
            : DSheetVariant.standard,
        mobileSheetShowTitle: expandedSheet ? true : null,
        mobileSheetShowCloseButton: !combobox.content.fullScreenOnMobile,
        mobileSheetInitiallyExpanded: expandedSheet,
        mobileSheetSizeToContent: !expandedSheet,
        mobileSheetKeepFootInView:
            adaptiveSheet == _DComboboxAdaptiveSheet.withFooter,
        initialFocusNode: focusNode,
        controller: _popoverController,
        open: isOpen,
        focusContentOnOpen: false,
        // The editor owns focus. Closing one completion popup must not steal
        // focus back from a neighboring editor that has just been activated.
        restoreFocus: combobox.restoreFocus,
        onOpenChange: (open, reason) =>
            _requestOpen(open, _popoverReason(reason)),
        content: DPopoverContent(
          semanticLabel: combobox.content.semanticLabel ?? appL10n.suggestions,
          side: combobox.content.side,
          align: DPopoverAlign.start,
          sideOffset: 6,
          alignOffset: 0,
          sideCollision: DPopoverCollision.flip,
          alignCollision: DPopoverCollision.shift,
          collisionPadding: 5,
          collisionBoundary: null,
          width: popupWidth,
          constraints: BoxConstraints(maxHeight: combobox.content.maxHeight),
          padding: EdgeInsets.zero,
          scrollable: false,
          // Options belong to the editor's tap region. Otherwise a mouse-down
          // blurs the input and selection's focus restoration reopens the menu.
          child: _DComboboxScope<T>(
            state: this,
            child: TextFieldTapRegion(
              child: _usesSheetFooter
                  ? _DComboboxSheetBody<T>(child: combobox.content)
                  : combobox.content,
            ),
          ),
        ),
        child: KeyedSubtree(key: _anchorKey, child: combobox.anchor),
      ),
    );
  }

  DComboboxChangeReason _popoverReason(DPopoverChangeReason reason) =>
      switch (reason) {
        DPopoverChangeReason.triggerPress ||
        DPopoverChangeReason.triggerHover => DComboboxChangeReason.triggerPress,
        DPopoverChangeReason.outsidePress => DComboboxChangeReason.outsidePress,
        DPopoverChangeReason.escape => DComboboxChangeReason.escape,
        DPopoverChangeReason.lifecycle => DComboboxChangeReason.lifecycle,
        DPopoverChangeReason.imperative => DComboboxChangeReason.imperative,
        DPopoverChangeReason.closePress => DComboboxChangeReason.triggerPress,
      };

  @override
  void dispose() {
    _controller._detach(this);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    focusNode.removeListener(_focusChanged);
    textController.removeListener(_textChanged);
    _ownedController.dispose();
    _ownedTextController.dispose();
    _ownedFocusNode.dispose();
    _popoverController.dispose();
    super.dispose();
  }
}

enum _DComboboxAspect { state }

@immutable
class _DComboboxHighlightAspect<T> {
  const _DComboboxHighlightAspect(this.value);

  final T value;

  @override
  bool operator ==(Object other) =>
      other is _DComboboxHighlightAspect<T> && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Hands the root to its parts and decides which of them a root rebuild
/// reaches.
///
/// Parts read the root's live state, so the scope captures what they read and
/// notifies [_DComboboxAspect.state] dependents only when that changes; a part
/// that reads something new from the root must have it captured here. The
/// highlight is kept apart because it changes at every row the pointer
/// crosses: each row depends on its own value's highlight, so a move rebuilds
/// the row losing it and the row gaining it rather than the list and all of
/// its rows.
class _DComboboxScope<T> extends InheritedModel<Object> {
  _DComboboxScope({required this.state, required super.child})
    : _combobox = state.combobox,
      _selectedValues = state.selectedValues,
      _query = state.query,
      _open = state.isOpen,
      _focused = state.focusNode.hasFocus,
      _hasError = state.hasError,
      _highlighted = state.highlightedValue;

  final _DComboboxState<T> state;
  final DCombobox<T> _combobox;
  final List<T> _selectedValues;
  final String _query;
  final bool _open;
  final bool _focused;
  final bool _hasError;
  final T? _highlighted;

  static _DComboboxState<T> of<T>(BuildContext context) =>
      _find<T>(context, _DComboboxAspect.state).state;

  /// Whether [value]'s row carries the accepted highlight.
  static bool highlights<T>(BuildContext context, T value) {
    final scope = _find<T>(context, _DComboboxHighlightAspect<T>(value));
    return scope._isHighlighted(scope._highlighted, value);
  }

  static _DComboboxScope<T> _find<T>(BuildContext context, Object aspect) {
    final scope = InheritedModel.inheritFrom<_DComboboxScope<T>>(
      context,
      aspect: aspect,
    );
    assert(scope != null, 'Combobox parts require a matching DCombobox<$T>.');
    return scope!;
  }

  bool _isHighlighted(T? highlighted, T value) =>
      highlighted != null && state._equal(highlighted, value);

  bool _stateChanged(_DComboboxScope<T> old) =>
      !identical(state, old.state) ||
      !identical(_combobox, old._combobox) ||
      _open != old._open ||
      _focused != old._focused ||
      _hasError != old._hasError ||
      _query != old._query ||
      !state._sameValues(_selectedValues, old._selectedValues);

  bool _highlightMoved(_DComboboxScope<T> old) {
    final highlighted = _highlighted;
    final previous = old._highlighted;
    if (highlighted == null || previous == null) {
      return highlighted != previous;
    }
    return !state._equal(highlighted, previous);
  }

  @override
  bool updateShouldNotify(_DComboboxScope<T> oldWidget) =>
      _stateChanged(oldWidget) || _highlightMoved(oldWidget);

  @override
  bool updateShouldNotifyDependent(
    _DComboboxScope<T> oldWidget,
    Set<Object> dependencies,
  ) {
    if (dependencies.contains(_DComboboxAspect.state) &&
        _stateChanged(oldWidget)) {
      return true;
    }
    if (!_highlightMoved(oldWidget)) return false;
    return dependencies.any(
      (aspect) =>
          aspect is _DComboboxHighlightAspect<T> &&
          (_isHighlighted(_highlighted, aspect.value) ||
              _isHighlighted(oldWidget._highlighted, aspect.value)),
    );
  }
}

class DComboboxInput<T> extends StatelessWidget {
  const DComboboxInput({
    super.key,
    this.size = DControlSize.regular,
    this.variant = DInputGroupVariant.standard,
    this.placeholder,
    this.showTrigger = true,

    this.addons = const [],
    this.autofocus = false,
    this.registerAsAnchor = true,
    this.semanticLabel,
    this.onSubmitted,
  });

  final DControlSize size;
  final DInputGroupVariant variant;
  final String? placeholder;
  final bool showTrigger;

  final List<DInputGroupAddon> addons;
  final bool autofocus;
  final bool registerAsAnchor;
  final String? semanticLabel;

  /// Overrides IME submission for free-text completions. Keyboard option selection
  /// still uses the root callback and preserves the active highlight.
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final isInvalid = root.hasError;

    final action = (showTrigger && !root.combobox.content.isInline
        ? Semantics(
            expanded: root.isOpen,
            child: DInputGroupButton.icon(
              size: size,
              tooltip: root.isOpen
                  ? context.l10n.closeSuggestions
                  : context.l10n.openSuggestions,
              icon: DIcon(
                DControlStyle.isApplicationSize(size)
                    ? DNativeIcons.filterChevron
                    : DIcons.chevronDown,
                size: DControlStyle.isApplicationSize(size)
                    ? DControlStyle.chevronDimension(size)
                    : 16,
              ),
              hasPopup: true,
              onPressed: () => root._requestOpen(
                !root.isOpen,
                DComboboxChangeReason.triggerPress,
                focusInput: true,
              ),
            ),
          )
        : null);
    final input = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: root._handleKey,
      child: DTouchFields.picker(
        child: DInputGroup(
          size: size,
          variant: variant,
          enabled: root.enabled,
          invalid: isInvalid,
          children: [
            DInputGroupControl(
              focusNode: root.focusNode,
              enabled: root.enabled,
              invalid: isInvalid,
              builder: (context, focusNode) => _ComboboxTextEditor<T>(
                size: size,
                focusNode: focusNode,
                placeholder: placeholder,
                autofocus: autofocus,
                semanticLabel: semanticLabel,
                onSubmitted: onSubmitted,
                invalid: isInvalid,
              ),
            ),
            ...addons,
            if (action != null)
              DInputGroupAddon(
                alignment: DInputGroupAddonAlignment.inlineEnd,
                child: action,
              ),
          ],
        ),
      ),
    );
    if (!registerAsAnchor || root.combobox.content.isInline) return input;
    return _AnchorInput<T>(
      child: DPopoverTrigger(
        focusNode: root.focusNode,
        builder: (context, state) => input,
      ),
    );
  }
}

class _AnchorInput<T> extends StatefulWidget {
  const _AnchorInput({required this.child});

  final Widget child;

  @override
  State<_AnchorInput<T>> createState() => _AnchorInputState<T>();
}

class _AnchorInputState<T> extends State<_AnchorInput<T>> {
  _DComboboxState<T>? _root;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final root = _DComboboxScope.of<T>(context);
    if (identical(root, _root)) return;
    _root?._anchorInputs--;
    root._anchorInputs++;
    _root = root;
  }

  @override
  void dispose() {
    _root?._anchorInputs--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ComboboxTextEditor<T> extends StatelessWidget {
  const _ComboboxTextEditor({
    required this.focusNode,
    required this.size,
    this.placeholder,
    required this.autofocus,
    this.semanticLabel,
    this.onSubmitted,
    required this.invalid,
  });

  final DControlSize size;
  final FocusNode focusNode;
  final String? placeholder;
  final bool autofocus;
  final String? semanticLabel;

  /// Overrides IME submission for free-text completions. Keyboard option selection
  /// still uses the root callback and preserves the active highlight.
  final ValueChanged<String>? onSubmitted;
  final bool invalid;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final tokens = DTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: Color.lerp(tokens.background, tokens.foreground, .9),
      fontSize: DControlStyle.fontSize(size, context: context),
      height:
          DControlStyle.lineHeight(size, context: context) /
          DControlStyle.fontSize(size, context: context),
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
    );
    return Semantics(
      container: true,
      label: semanticLabel,
      expanded: root.isOpen,
      validationResult: invalid
          ? SemanticsValidationResult.invalid
          : SemanticsValidationResult.none,
      child: TextField(
        controller: root.textController,
        focusNode: focusNode,
        autofocus: autofocus,
        enabled: root.enabled,
        readOnly: false,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        style: style,
        cursorColor: tokens.foreground,
        cursorOpacityAnimates: DControlStyle.caretOpacityAnimates,
        decoration: InputDecoration.collapsed(
          hintText: placeholder,
          hintStyle: style.copyWith(color: tokens.mutedForeground),
        ),
        onChanged: (value) =>
            root._requestQuery(value, DComboboxChangeReason.input),
        // Selection owns focus; Done must not blur the editor before submitting.
        onEditingComplete: () {},
        onSubmitted: (value) {
          if (onSubmitted != null) {
            onSubmitted!(value);
          } else {
            if (!root._submitHighlighted()) root._submitSheetSearch();
          }
        },
        onTap: () => root._requestOpen(true, DComboboxChangeReason.input),
      ),
    );
  }
}

class _ComboboxIconAction extends StatelessWidget {
  const _ComboboxIconAction({
    required this.semanticLabel,
    required this.icon,
    required this.onPressed,
  });

  final String semanticLabel;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    const dimension = 24.0;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: IconButton(
        tooltip: '',
        visualDensity: VisualDensity.standard,
        style: const ButtonStyle(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        constraints: const BoxConstraints.tightFor(
          width: dimension,
          height: dimension,
        ),
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        icon: icon,
      ),
    );
  }
}

enum _DComboboxAdaptiveSheet { withFooter, expanded }

class DComboboxContent extends StatelessWidget {
  const DComboboxContent({
    super.key,
    required this.children,
    this.semanticLabel,
    this.side = DPopoverSide.bottom,

    this.width,
    this.maxHeight = 288,
    this.sheetOnMobile = false,
    this.fullScreenOnMobile = false,
  }) : isInline = false,
       _adaptiveSheet = null;

  /// Presents a content-sized mobile sheet with selected values and footer
  /// option groups in a single scrolling row at its visible bottom.
  const DComboboxContent.adaptiveSheet({
    super.key,
    required this.children,
    this.semanticLabel,
    this.width,
  }) : isInline = false,
       _adaptiveSheet = _DComboboxAdaptiveSheet.withFooter,
       side = DPopoverSide.bottom,
       maxHeight = 288,
       sheetOnMobile = true,
       fullScreenOnMobile = false;

  /// Opens a titled mobile sheet at the adaptive menu's expanded position.
  /// Selections stay in the option list. Desktop retains the anchored popup.
  const DComboboxContent.expandedSheet({
    super.key,
    required this.children,
    this.semanticLabel,
    this.width,
  }) : isInline = false,
       _adaptiveSheet = _DComboboxAdaptiveSheet.expanded,
       side = DPopoverSide.bottom,
       maxHeight = 288,
       sheetOnMobile = true,
       fullScreenOnMobile = false;

  /// Embeds search results beside the input in an existing surface.
  ///
  /// The parent supplies bounded height and owns dismissal. The input starts
  /// with an empty search even when a value is selected, and Escape remains
  /// available to the surrounding dialog or sheet.
  const DComboboxContent.inline({
    super.key,
    required this.children,
    this.semanticLabel,
    this.maxHeight = double.infinity,
  }) : isInline = true,
       side = DPopoverSide.bottom,
       width = null,
       sheetOnMobile = false,
       fullScreenOnMobile = false,
       _adaptiveSheet = null;

  final List<Widget> children;
  final String? semanticLabel;
  final DPopoverSide side;
  final bool isInline;
  final _DComboboxAdaptiveSheet? _adaptiveSheet;

  final double? width;
  final double maxHeight;

  /// Uses a searchable bottom sheet on mobile platforms.
  final bool sheetOnMobile;

  /// Uses a full-height, keyboard-aware inset sheet with swipe dismissal on
  /// mobile platforms.
  final bool fullScreenOnMobile;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(DRadius.popover),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );
}

class _DComboboxSheetBody<T> extends StatelessWidget {
  const _DComboboxSheetBody({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final available = root.filteredOptions;
    final options = [
      for (final group in root.combobox.groups)
        if (group.inSheetFooter)
          for (final option in group.options)
            if (available.contains(option)) option,
    ];
    if (root.selectedValues.isEmpty && options.isEmpty) {
      return DSheetScrollBody(child: child);
    }
    final footer = DSheetFooter(
      padding: const EdgeInsets.symmetric(
        horizontal: DSpacing.lg,
        vertical: DSpacing.sm,
      ),
      children: [
        DScrollArea(
          axes: DScrollAxes.horizontal,
          showScrollbar: false,
          child: Row(
            spacing: DSpacing.controlGap,
            children: [
              for (final value in root.selectedValues)
                DComboboxChip<T>(
                  key: ValueKey(value),
                  value: value,
                  child: Text(root.labelFor(value)),
                ),
              for (final option in options)
                DButton(
                  key: option.itemKey,
                  icon: option.icon,
                  semanticLabel: option.semanticLabel,
                  tooltip: option.semanticLabel,
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: DSpacing.sm,
                    children: [
                      Text(option.label),
                      if (option.count case final count?)
                        Text(
                          '$count',
                          style: TextStyle(
                            color: DTokens.of(context).mutedForeground,
                            fontSize: DiscourseTypography.metadata,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                  shape: DButtonShape.pill,
                  size: DButtonSize.filter,
                  variant: DButtonVariant.quiet,
                  onPressed: root.mutable && option.enabled
                      ? () => root._select(
                          option,
                          DComboboxChangeReason.itemPress,
                        )
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
    return DSheetScrollBody(footer: footer, child: child);
  }
}

class DComboboxList<T> extends StatefulWidget {
  const DComboboxList({super.key, this.itemBuilder, this.trailingBuilder});

  final DComboboxItemBuilder<T>? itemBuilder;

  /// Supplies [DComboboxItem.trailing] for the choices that have one.
  final DComboboxItemTrailingBuilder<T>? trailingBuilder;

  @override
  State<DComboboxList<T>> createState() => _DComboboxListState<T>();
}

class _DComboboxListSection<T> {
  const _DComboboxListSection({
    required this.options,
    required this.controller,
    this.label,
  });

  final List<DComboboxOption<T>> options;
  final ListController controller;
  final String? label;
}

class _DComboboxListState<T> extends State<DComboboxList<T>> {
  final ScrollController _scroll = ScrollController();
  final List<ListController> _controllers = [];
  _DComboboxState<T>? _root;
  List<DComboboxOption<T>>? _filtered;
  List<_DComboboxListSection<T>> _sections = const [];
  int _revealGeneration = 0;
  bool _wasOpen = false;
  bool _lazy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final root = _DComboboxScope.of<T>(context);
    final first = _root != root;
    if (first) {
      _root?._lists.remove(this);
      _root = root;
      root._lists.add(this);
    }
    final changed = !identical(_filtered, root.filteredOptions);
    if (changed) {
      _filtered = root.filteredOptions;
      _sections = _describeSections(root);
    }
    if (!root.isOpen || root._highlightFromPointer) {
      reveal(null);
    } else if (first || !_wasOpen) {
      reveal(root.highlightedValue ?? root.selectedValues.firstOrNull);
    } else if (changed) {
      reveal(root.highlightedValue);
    }
    _wasOpen = root.isOpen;
  }

  List<_DComboboxListSection<T>> _describeSections(_DComboboxState<T> root) {
    final filtered = root.filteredOptions;
    final groups = <(String?, List<DComboboxOption<T>>)>[];
    if (root.combobox.groups.isEmpty) {
      if (filtered.isNotEmpty) groups.add((null, filtered));
    } else {
      final allowed = filtered.map((option) => option.value).toList();
      for (final group in root.combobox.groups) {
        if (root._usesSheetFooter && group.inSheetFooter) {
          continue;
        }
        final options = group.options
            .where((option) => root._contains(allowed, option.value))
            .toList();
        if (options.isNotEmpty) groups.add((group.label, options));
      }
    }
    while (_controllers.length < groups.length) {
      _controllers.add(ListController());
    }
    return [
      for (final (index, group) in groups.indexed)
        _DComboboxListSection(
          options: group.$2,
          label: group.$1,
          controller: _controllers[index],
        ),
    ];
  }

  void reveal(T? value) {
    final generation = ++_revealGeneration;
    if (value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final root = _root;
      if (!mounted ||
          root == null ||
          !root.isOpen ||
          generation != _revealGeneration) {
        return;
      }
      for (final section in _sections) {
        final index = section.options.indexWhere(
          (option) => root._equal(option.value, value),
        );
        if (index < 0) continue;
        final option = section.options[index];
        if (_lazy && _scroll.hasClients && section.controller.isAttached) {
          section.controller.jumpToItem(
            index: index + (section.label == null ? 0 : 1),
            scrollController: _scroll,
            alignment: .5,
          );
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !root.isOpen || generation != _revealGeneration) {
            return;
          }
          final itemContext = root.keyFor(option).currentContext;
          final target = itemContext?.findRenderObject();
          if (target != null && target.attached) {
            Scrollable.maybeOf(itemContext!)?.position.ensureVisible(
              target,
              alignment: .5,
              duration: DMotion.duration(
                context,
                const Duration(milliseconds: 100),
              ),
            );
          }
        });
        WidgetsBinding.instance.scheduleFrame();
        break;
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final filtered = root.filteredOptions;
    if (filtered.isEmpty) return const SizedBox.shrink();
    final optionCount = _sections.fold(
      0,
      (count, section) => count + section.options.length,
    );
    if (optionCount <= 64) {
      _lazy = false;
      return Flexible(child: _eagerList(context, root));
    }

    return Flexible(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _lazy = constraints.hasBoundedHeight;
          if (!_lazy) return _eagerList(context, root);
          return CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: DInsets.menu,
                sliver: SliverMainAxisGroup(
                  slivers: [
                    for (final (index, section) in _sections.indexed) ...[
                      if (index > 0)
                        const SliverToBoxAdapter(child: DComboboxSeparator()),
                      if (section.label != null)
                        SliverSemantics(
                          container: true,
                          explicitChildNodes: true,
                          label: section.label,
                          sliver: _sectionSliver(root, section),
                        )
                      else
                        _sectionSliver(root, section),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _eagerList(BuildContext context, _DComboboxState<T> root) =>
      SingleChildScrollView(
        controller: _scroll,
        padding: DInsets.menu,
        child: DComboboxCollection(
          children: [
            for (final (index, section) in _sections.indexed) ...[
              if (index > 0) const DComboboxSeparator(),
              if (section.label != null)
                DComboboxGroup(
                  label: section.label!,
                  children: [
                    for (final option in section.options)
                      _item(context, root, option),
                  ],
                )
              else
                for (final option in section.options)
                  _item(context, root, option),
            ],
          ],
        ),
      );

  Widget _sectionSliver(
    _DComboboxState<T> root,
    _DComboboxListSection<T> section,
  ) {
    final labels = section.label == null ? 0 : 1;
    return SuperSliverList.builder(
      listController: section.controller,
      itemCount: section.options.length + labels,
      itemBuilder: (context, index) => labels > 0 && index == 0
          ? DComboboxLabel(section.label!)
          : _item(context, root, section.options[index - labels]),
    );
  }

  Widget _item(
    BuildContext context,
    _DComboboxState<T> root,
    DComboboxOption<T> option,
  ) => KeyedSubtree(
    key: root.keyFor(option),
    child: DComboboxItem<T>(
      key: option.itemKey,
      option: option,
      trailing: widget.trailingBuilder?.call(context, option),
      child: widget.itemBuilder?.call(context, option) ?? Text(option.label),
    ),
  );

  @override
  void dispose() {
    _root?._lists.remove(this);
    _scroll.dispose();
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }
}

class DComboboxItem<T> extends StatelessWidget {
  const DComboboxItem({
    super.key,
    required this.option,
    required this.child,
    this.trailing,
  });

  final DComboboxOption<T> option;
  final Widget child;

  /// A control of the choice's own at the row's end, such as a
  /// [DComboboxItemAction]. It stands in the row's whole height, so one no
  /// taller than the row leaves every row the same height, and the selection
  /// mark moves before it.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final tokens = DTokens.of(context);
    final itemEnabled = root.mutable && option.enabled;
    final selected = root._contains(root.selectedValues, option.value);
    // Pointer and keyboard navigation share the root's accepted highlight.
    final highlighted =
        itemEnabled && _DComboboxScope.highlights<T>(context, option.value);
    final sheet = DPhoneSheet.contains(context);
    final inset = DControlStyle.menuHorizontalInsetOf(context);
    final vertical = DControlStyle.menuVerticalInset(context);
    // A phone sheet sets prose at its own size; a choice keeps the menu's.
    final label = sheet
        ? DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: DControlStyle.menuFontSizeOf(context),
              height: DiscourseTypography.lineHeightSmall,
            ),
            child: child,
          )
        : child;
    Widget item = MouseRegion(
      cursor: itemEnabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if ((itemEnabled)) {
          root._requestHighlight(option.value, DComboboxChangeReason.pointer);
        }
      },
      child: Semantics(
        button: true,
        selected: selected,
        enabled: itemEnabled,
        label: option.label,
        child: DTouchTarget(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: itemEnabled
                ? () => root._select(option, DComboboxChangeReason.itemPress)
                : null,
            // Switch backgrounds immediately so two rows never cross-fade.
            child: interactiveRowSurface(
              constraints: BoxConstraints(
                minHeight: DControlStyle.menuRowHeightOf(context),
              ),
              // A trailing control stands in the row's whole height, so the
              // vertical inset then belongs to the label alone.
              padding: trailing == null
                  ? EdgeInsets.symmetric(horizontal: inset, vertical: vertical)
                  : EdgeInsetsDirectional.only(
                      start: inset,
                      end: inset - (sheet ? 2.5 : 2),
                    ),
              decoration: BoxDecoration(
                color: highlighted
                    ? DControlStyle.rowHover(tokens)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(
                  DControlStyle.menuRowRadiusOf(context),
                ),
              ),
              foregroundDecoration: itemEnabled
                  ? null
                  : BoxDecoration(
                      color: tokens.surface.withValues(
                        alpha: tokens.surface.a * .5,
                      ),
                    ),
              child: Row(
                children: [
                  Expanded(
                    child: trailing == null
                        ? label
                        : Padding(
                            padding: EdgeInsets.symmetric(vertical: vertical),
                            child: label,
                          ),
                  ),
                  SizedBox(
                    width: trailing == null
                        ? 8
                        : sheet
                        ? 18
                        : 14,
                  ),
                  if (trailing == null || selected)
                    SizedBox(
                      width: 16,
                      child: selected
                          ? DIcon(
                              DIcons.check,
                              size: 16,
                              color: tokens.foreground,
                            )
                          : null,
                    ),
                  if (trailing != null && selected) const SizedBox(width: 8),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return item;
  }
}

/// A choice's own action at the end of its row: a filled circle, so it reads
/// as doing something other than choosing the row. Pass it as
/// [DComboboxItem.trailing].
class DComboboxItemAction extends StatelessWidget {
  const DComboboxItemAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final DIconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final sheet = DPhoneSheet.contains(context);
    return SizedBox.square(
      dimension: sheet ? 34 : 26,
      child: DButton.iconOnly(
        variant: DButtonVariant.quiet,
        size: DButtonSize.segment,
        shape: DButtonShape.pill,
        backgroundColor: tokens.foreground.withValues(alpha: .08),
        foregroundColor: tokens.mutedForeground,
        icon: DIcon(icon, size: sheet ? 13 : 10),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }
}

class DComboboxGroup extends StatelessWidget {
  const DComboboxGroup({
    super.key,
    required this.label,
    required this.children,
    this.labelWidget,
  });

  final String label;
  final Widget? labelWidget;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    explicitChildNodes: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [labelWidget ?? DComboboxLabel(label), ...children],
    ),
  );
}

class DComboboxLabel extends StatelessWidget {
  const DComboboxLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    child: Text(
      label,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        fontSize: DControlStyle.menuMetadataSizeOf(context),
        height: 16 / DiscourseTypography.xs,
        color: DTokens.of(context).mutedForeground,
      ),
    ),
  );
}

class DComboboxCollection extends StatelessWidget {
  const DComboboxCollection({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );
}

class DComboboxEmpty<T> extends StatelessWidget {
  const DComboboxEmpty({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final empty = _DComboboxScope.of<T>(context).filteredOptions.isEmpty;
    return Semantics(
      liveRegion: true,
      child: empty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
              child: Center(
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: DTokens.of(context).mutedForeground),
                  child: child,
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class DComboboxStatus extends StatelessWidget {
  const DComboboxStatus({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(liveRegion: true, container: true, child: child);
}

class DComboboxSeparator extends StatelessWidget {
  const DComboboxSeparator({super.key});

  @override
  Widget build(BuildContext context) => const DSeparator(space: 9);
}

class DComboboxChips<T> extends StatelessWidget {
  const DComboboxChips({super.key, required this.input});

  final DComboboxChipsInput<T> input;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final tokens = DTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final focused =
        root.focusNode.hasFocus && DFocusHighlight.visibleOf(context);
    final isInvalid = root.hasError;
    final border = isInvalid
        ? tokens.destructive.withValues(
            alpha: tokens.destructive.a * (dark ? .5 : 1),
          )
        : focused
        ? tokens.focusRing
        : tokens.buttonTheme.outline.border;
    final ring = isInvalid
        ? tokens.destructive.withValues(
            alpha: tokens.destructive.a * (dark ? .4 : .2),
          )
        : tokens.focusRing.withValues(alpha: tokens.focusRing.a * .5);
    final surface = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: root._handleKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: root.enabled
            ? () {
                root.focusNode.requestFocus();
                root._requestOpen(true, DComboboxChangeReason.input);
              }
            : null,
        child: AnimatedContainer(
          duration: DMotion.duration(
            context,
            const Duration(milliseconds: 150),
          ),
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          decoration: BoxDecoration(
            color: tokens.buttonTheme.outline.background,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(tokens.buttonTheme.radius),
          ),
          foregroundDecoration: _ComboboxRingDecoration(
            color: isInvalid || focused ? ring : Colors.transparent,
            radius: tokens.buttonTheme.radius,
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final value in root.selectedValues)
                (DComboboxChip<T>(
                  value: value,
                  child: Text(root.labelFor(value)),
                )),
              input,
            ],
          ),
        ),
      ),
    );
    return Opacity(
      opacity: root.enabled ? 1 : .5,
      child: DPopoverTrigger(
        focusNode: root.focusNode,
        builder: (_, _) => surface,
      ),
    );
  }
}

class DComboboxChip<T> extends StatefulWidget {
  const DComboboxChip({super.key, required this.value, required this.child});

  final T value;
  final Widget child;

  @override
  State<DComboboxChip<T>> createState() => _DComboboxChipState<T>();
}

class _DComboboxChipState<T> extends State<DComboboxChip<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'DCombobox chip');
  _DComboboxState<T>? _root;
  bool _focused = false;

  KeyEventResult _onKey(
    _DComboboxState<T> root,
    FocusNode node,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.delete ||
        event.logicalKey == LogicalKeyboardKey.backspace) {
      if (!root.mutable) return KeyEventResult.ignored;
      root._remove(widget.value, DComboboxChangeReason.keyboard);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final towardEnd = event.logicalKey == LogicalKeyboardKey.arrowRight;
      final delta = towardEnd == rtl ? -1 : 1;
      final values = root.selectedValues;
      final index = values.indexWhere(
        (value) => root._equal(value, widget.value),
      );
      final next = index + delta;
      if (next < 0 || next >= values.length) {
        root.focusNode.requestFocus();
      } else {
        root.chipFocusFor(values[next])?.requestFocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _root = _DComboboxScope.of<T>(context)
      ..registerChip(widget.value, _focusNode);
  }

  @override
  void didUpdateWidget(covariant DComboboxChip<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final root = _DComboboxScope.of<T>(context);
    if (!root._equal(oldWidget.value, widget.value)) {
      root.unregisterChip(oldWidget.value, _focusNode);
      root.registerChip(widget.value, _focusNode);
    } else if (!identical(oldWidget.value, widget.value)) {
      root.unregisterChip(oldWidget.value, _focusNode);
      root.registerChip(widget.value, _focusNode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final tokens = DTokens.of(context);
    final canRemove = root.mutable;
    return Focus(
      focusNode: _focusNode,
      canRequestFocus: root.enabled,
      onFocusChange: (value) => setState(() => _focused = value),
      onKeyEvent: (node, event) => _onKey(root, node, event),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: root.enabled ? _focusNode.requestFocus : null,
        child: Semantics(
          container: true,
          button: canRemove,
          label: root.labelFor(widget.value),
          hint: canRemove ? context.l10n.pressDeleteOrBackspaceToRemove : null,
          child: AnimatedContainer(
            duration: DMotion.duration(
              context,
              const Duration(milliseconds: 100),
            ),
            constraints: const BoxConstraints(minHeight: 21),
            padding: EdgeInsetsDirectional.only(
              start: 6,
              end: canRemove ? 1 : 6,
            ),
            decoration: BoxDecoration(
              color: tokens.muted,
              borderRadius: BorderRadius.circular(tokens.radius * .6),
              border: Border.all(
                color: _focused && DFocusHighlight.visibleOf(context)
                    ? tokens.focusRing
                    : Colors.transparent,
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 184),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: DControlStyle.menuMetadataSizeOf(context),
                        height: 16 / DiscourseTypography.xs,
                        fontWeight: FontWeight.w500,
                        overflow: TextOverflow.ellipsis,
                      ),
                      child: widget.child,
                    ),
                  ),
                  if (canRemove)
                    _ComboboxIconAction(
                      semanticLabel: context.l10n.remove(
                        (root.labelFor(widget.value)).toString(),
                      ),
                      icon: const DIcon(DIcons.xmark, size: 16),
                      onPressed: () => root._remove(
                        widget.value,
                        DComboboxChangeReason.chipRemove,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _root?.unregisterChip(widget.value, _focusNode);
    _focusNode.dispose();
    super.dispose();
  }
}

class DComboboxChipsInput<T> extends StatelessWidget {
  const DComboboxChipsInput({
    super.key,
    this.placeholder,
    this.autofocus = false,
  });
  final String? placeholder;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    final tokens = DTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      fontSize: DControlStyle.menuFontSizeOf(context),
      height: DiscourseTypography.lineHeightSmall,
      color: tokens.foreground,
    );
    return SizedBox(
      width: root.selectedValues.isEmpty ? 160 : 100,
      child: TextField(
        key: key,
        controller: root.textController,
        focusNode: root.focusNode,
        enabled: root.enabled,
        readOnly: false,
        autofocus: autofocus,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        style: style,
        cursorOpacityAnimates: DControlStyle.caretOpacityAnimates,
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: placeholder,
          hintStyle: style.copyWith(color: tokens.mutedForeground),
        ),
        onTap: () => root._requestOpen(true, DComboboxChangeReason.input),
        onChanged: (value) =>
            root._requestQuery(value, DComboboxChangeReason.input),
        onEditingComplete: () {},
        onSubmitted: (_) => root._submitHighlighted(),
      ),
    );
  }
}

typedef DComboboxTriggerBuilder<T> =
    Widget Function(BuildContext context, DComboboxTriggerState<T> state);

@immutable
class DComboboxTriggerState<T> {
  const DComboboxTriggerState({
    required this.open,
    required this.value,
    required this.values,
    required this.focusNode,
    required this.toggle,
  });
  final bool open;
  final T? value;
  final List<T> values;
  final FocusNode focusNode;
  final VoidCallback toggle;
}

class DComboboxTrigger<T> extends StatelessWidget {
  const DComboboxTrigger({super.key, required this.builder});
  factory DComboboxTrigger.button({Key? key, required Widget label}) =>
      DComboboxTrigger<T>(
        key: key,
        builder: (context, state) => DButton(
          label: label,
          icon: null,
          size: DControlSize.regular,
          variant: DButtonVariant.outline,
          semanticLabel: null,
          focusNode: state.focusNode,
          hasPopup: true,
          expanded: state.open,
          onPressed: _DComboboxScope.of<T>(context).enabled
              ? state.toggle
              : null,
        ),
      );

  final DComboboxTriggerBuilder<T> builder;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    return DPopoverTrigger(
      builder: (context, popover) => builder(
        context,
        DComboboxTriggerState<T>(
          open: root.isOpen,
          value: root.selectedValues.firstOrNull,
          values: root.selectedValues,
          focusNode: popover.focusNode,
          toggle: () => root._requestOpen(
            !root.isOpen,
            DComboboxChangeReason.triggerPress,
            focusInput: true,
          ),
        ),
      ),
    );
  }
}

class DComboboxValue<T> extends StatelessWidget {
  const DComboboxValue({super.key, this.placeholder, this.builder});
  final String? placeholder;
  final Widget Function(BuildContext context, List<T> values)? builder;

  @override
  Widget build(BuildContext context) {
    final root = _DComboboxScope.of<T>(context);
    if (builder != null) return builder!(context, root.selectedValues);
    final value = root.selectedValues.firstOrNull;
    return Text(value == null ? placeholder ?? '' : root.labelFor(value));
  }
}

class _ComboboxRingDecoration extends Decoration {
  const _ComboboxRingDecoration({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _ComboboxRingPainter(this);
}

class _ComboboxRingPainter extends BoxPainter {
  _ComboboxRingPainter(this.decoration);
  final _ComboboxRingDecoration decoration;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final inner = RRect.fromRectAndRadius(
      rect,
      Radius.circular(decoration.radius),
    );
    canvas.drawDRRect(
      inner.inflate(3),
      inner,
      Paint()..color = decoration.color,
    );
  }
}
