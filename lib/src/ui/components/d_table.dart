import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/discourse_typography.dart';
import '../../theme/tokens.dart';
import 'd_context_menu.dart';
import 'd_scroll_chrome.dart';

/// A passive presentation table with optional lazy body rows. Sorting,
/// selection controls, forms and menus belong to callers.
///
/// Sections share intrinsic column widths. [columnWidths] overrides individual
/// columns using Flutter's fixed, flex or intrinsic sizing policies. Spanning
/// cells distribute their required width across their columns. Content scrolls
/// horizontally rather than truncating when its natural width exceeds the
/// viewport. The optional [controller] is borrowed and is never disposed here.
class DTable extends StatefulWidget {
  const DTable({
    super.key,
    this.header,
    required this.body,
    this.footer,
    this.caption,
    this.columnWidths = const {},
    this.minimumWidth = 0,
    this.controller,
    this.semanticLabel,
    this.headerBackgroundColor,
    this.borderColor,
    this.rowBuilder,
    this.rowCount = 0,
    this.findChildIndexCallback,
    this.verticalScrollController,
  }) : _fragment = false,
       _rowIndex = 0,
       assert(minimumWidth >= 0);

  const DTable._fragment({
    this.header,
    required this.body,
    required this.columnWidths,
    required this.minimumWidth,
    this._rowIndex = 0,
    this.footer,
    this.caption,
    this.headerBackgroundColor,
    this.borderColor,
  }) : _fragment = true,
       controller = null,
       semanticLabel = null,
       rowBuilder = null,
       rowCount = 0,
       findChildIndexCallback = null,
       verticalScrollController = null;
  final bool _fragment;
  final int _rowIndex;

  final DTableHeader? header;
  final DTableBody body;
  final DTableFooter? footer;
  final DTableCaption? caption;
  final Map<int, TableColumnWidth> columnWidths;
  final double minimumWidth;
  final ScrollController? controller;
  final String? semanticLabel;

  /// Optional section fill, shared across header cells and lazy fragments.
  final Color? headerBackgroundColor;

  /// Optional separator color. Defaults to the host's border token.
  final Color? borderColor;

  /// Lazy body rows. Requires bounded height and fixed widths for every column.
  /// [body] is displayed instead when [rowCount] is zero.
  /// Lazy rows use grouped row semantics, preserving independent controls.
  final DTableRow Function(BuildContext context, int index)? rowBuilder;
  final int rowCount;

  /// Resolves stable row keys after lazy rows are reordered.
  final int? Function(Key key)? findChildIndexCallback;

  /// Borrowed controller for the lazy body's vertical viewport.
  final ScrollController? verticalScrollController;

  @override
  State<DTable> createState() => _DTableState();
}

/// Everything a virtualized row's frame reads besides the row itself.
@immutable
/// A list that lays out again whenever its row count changes. A list otherwise
/// lays out only when a child's render object reports a change, and a held row
/// reports none, so rows added beyond the cache extent would leave the scroll
/// range, and any prefetch reading it, short.
class _VirtualizedRowList extends ListView {
  _VirtualizedRowList({
    super.padding,
    super.controller,
    super.primary,
    super.scrollCacheExtent,
    super.findChildIndexCallback,
    required super.itemCount,
    required super.itemBuilder,
  }) : super.builder();

  @override
  Widget buildChildLayout(BuildContext context) => _RowCountSliver(
    rowCount: childrenDelegate.estimatedChildCount ?? 0,
    sliver: super.buildChildLayout(context),
  );
}

class _RowCountSliver extends SingleChildRenderObjectWidget {
  const _RowCountSliver({required this.rowCount, required Widget sliver})
    : super(child: sliver);

  final int rowCount;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRowCountSliver(rowCount);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRowCountSliver renderObject,
  ) => renderObject.rowCount = rowCount;
}

class _RenderRowCountSliver extends RenderProxySliver {
  _RenderRowCountSliver(this._rowCount);

  int _rowCount;

  set rowCount(int value) {
    if (value == _rowCount) return;
    _rowCount = value;
    child?.markNeedsLayout();
  }
}

class _VirtualizedRowLayout {
  _VirtualizedRowLayout(DTable table, this.border)
    : widths = [
        for (final entry in table.columnWidths.entries)
          (entry.key, (entry.value as FixedColumnWidth).value),
      ],
      headerRows = table.header?.rows.length ?? 0,
      headerBackground = table.headerBackgroundColor;

  final List<(int, double)> widths;
  final Color border;
  final int headerRows;
  final Color? headerBackground;

  bool matches(_VirtualizedRowLayout other) =>
      listEquals(widths, other.widths) &&
      border == other.border &&
      headerRows == other.headerRows &&
      headerBackground == other.headerBackground;
}

class _BuiltVirtualizedRow {
  const _BuiltVirtualizedRow({
    required this.layout,
    required this.index,
    required this.separated,
    required this.widget,
  });

  final _VirtualizedRowLayout layout;
  final int index;
  final bool separated;
  final Widget widget;
}

class _DTableState extends State<DTable> {
  final _hovered = ValueNotifier<int?>(null);
  final _builtRows = Expando<_BuiltVirtualizedRow>();

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.rowBuilder != null) return _virtualized(context);
    final tokens = DTokens.of(context);
    final rows = [
      ...?widget.header?.rows,
      ...widget.body.rows,
      ...?widget.footer?.rows,
    ];
    final headerCount = widget.header?.rows.length ?? 0;
    final footerStart = headerCount + widget.body.rows.length;
    // Flex columns fill the row, so one background can replace per-cell
    // hover/animation owners without painting unused space beside fixed cells.
    final singleRow =
        rows.length == 1 &&
        widget.caption == null &&
        (widget._fragment ||
            widget.columnWidths.values.any(
              (width) => width is FlexColumnWidth,
            ));
    final columns = rows.fold<int>(
      0,
      (count, row) =>
          math.max(count, row.cells.fold(0, (n, c) => n + c.columnSpan)),
    );
    assert(
      rows.every(
        (row) => row.cells.fold(0, (n, c) => n + c.columnSpan) == columns,
      ),
      'Every table row must cover the same number of columns.',
    );
    return DefaultTextStyle.merge(
      style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
          .copyWith(
            fontSize: DiscourseTypography.sm,
            height: 20 / DiscourseTypography.sm,
            fontWeight: FontWeight.w400,
            letterSpacing: 0,
            color: tokens.foreground,
          ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.max(
            widget.minimumWidth,
            constraints.hasBoundedWidth ? constraints.maxWidth : 0.0,
          );
          Widget content = Semantics(
            container: true,
            explicitChildNodes: true,
            label: widget.semanticLabel,
            child: _TableLayout(
              rowBackgroundBeforeHeader: singleRow,
              fragment: widget._fragment,
              rowIndex: widget._rowIndex,
              rows: rows,
              columns: columns,
              minimumWidth: width,
              columnWidths: widget.columnWidths,
              direction: Directionality.of(context),
              borders: [
                for (var r = 0; r < rows.length; r++)
                  r < headerCount ||
                      r < footerStart - 1 ||
                      (r >= footerStart && r < rows.length - 1),
              ],
              footerStart: footerStart < rows.length ? footerStart : -1,
              border: widget.borderColor ?? tokens.border,
              headerCount: headerCount,
              headerBackgroundColor: widget.headerBackgroundColor,
              hasCaption: widget.caption != null,
              children: [
                for (var r = 0; r < rows.length; r++)
                  for (var c = 0; c < rows[r].cells.length; c++)
                    Semantics(
                      key: rows[r].cells[c].key == null && rows[r].key == null
                          ? null
                          : ValueKey((
                              rows[r].key ?? r,
                              rows[r].cells[c].key ?? c,
                            )),
                      container: true,
                      sortKey: OrdinalSortKey((r * columns + c).toDouble()),
                      role: widget._fragment
                          ? SemanticsRole.none
                          : rows[r].cells[c] is DTableHead
                          ? SemanticsRole.columnHeader
                          : SemanticsRole.cell,
                      header: rows[r].cells[c] is DTableHead,
                      child: singleRow
                          ? rows[r].cells[c]
                          : MouseRegion(
                              onEnter: (_) => _hovered.value = r,
                              onExit: (_) {
                                if (_hovered.value == r) _hovered.value = null;
                              },
                              child: DefaultTextStyle.merge(
                                style: TextStyle(
                                  fontWeight: r >= footerStart
                                      ? FontWeight.w500
                                      : FontWeight.w400,
                                ),
                                child: rows[r].cells[c],
                              ),
                            ),
                    ),
                ?widget.caption,
                // One transition per row, independent of its column count.
                // Appending them keeps existing unkeyed cell slots stable.
                for (var r = 0; r < rows.length; r++)
                  ValueListenableBuilder<int?>(
                    key: ValueKey((#tableRowBackground, rows[r].key ?? r)),
                    valueListenable: _hovered,
                    builder: (context, hovered, _) =>
                        TweenAnimationBuilder<Color?>(
                          tween: ColorTween(
                            end: rows[r].selected
                                ? tokens.muted
                                : r < headerCount &&
                                      widget.headerBackgroundColor != null
                                ? widget.headerBackgroundColor
                                : hovered == r || r >= footerStart
                                ? tokens.muted.withValues(
                                    alpha: tokens.muted.a * .5,
                                  )
                                : tokens.muted.withValues(alpha: 0),
                          ),
                          duration: DMotion.duration(
                            context,
                            const Duration(milliseconds: 150),
                          ),
                          curve: Curves.easeInOut,
                          builder: (context, color, _) =>
                              ColoredBox(color: color!),
                        ),
                  ),
              ],
            ),
          );
          if (singleRow) {
            content = MouseRegion(
              onEnter: (_) => _hovered.value = 0,
              onExit: (_) => _hovered.value = null,
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontWeight: footerStart == 0
                      ? FontWeight.w500
                      : FontWeight.w400,
                ),
                child: content,
              ),
            );
          }
          // Keep the shared background on the row, even when the surrounding
          // table is given spare vertical space by its parent.
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [content],
          );
          if (widget._fragment) return content;
          // Explicit fixed/flex columns cannot overflow when their fixed
          // widths fit. Avoid a Scrollable (and its focus, gesture, viewport,
          // and semantics owners) for every compact topic-list row.
          final fits =
              constraints.hasBoundedWidth &&
              widget.minimumWidth <= constraints.maxWidth &&
              List.generate(
                columns,
                (column) => widget.columnWidths[column],
              ).every(
                (policy) =>
                    policy is FixedColumnWidth || policy is FlexColumnWidth,
              ) &&
              rows.every(
                (row) => row.cells.every((cell) => cell.columnSpan == 1),
              ) &&
              widget.columnWidths.values.whereType<FixedColumnWidth>().fold(
                    0.0,
                    (total, policy) => total + policy.value,
                  ) <=
                  constraints.maxWidth;
          if (fits && widget.controller == null) return content;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            controller: widget.controller,
            primary: false,
            child: content,
          );
        },
      ),
    );
  }

  Widget _virtualized(BuildContext context) {
    assert(
      widget.columnWidths.values.every((w) => w is FixedColumnWidth),
      'Lazy tables require fixed column widths.',
    );
    final width = math.max(
      widget.minimumWidth,
      widget.columnWidths.values.fold<double>(
        0,
        (sum, w) => sum + (w as FixedColumnWidth).value,
      ),
    );
    final border = widget.borderColor ?? DTokens.of(context).border;
    final layout = _VirtualizedRowLayout(widget, border);
    Widget fragment(
      List<DTableRow> rows, {
      bool header = false,
      int rowIndex = 0,
    }) => DTable._fragment(
      rowIndex: rowIndex,
      columnWidths: widget.columnWidths,
      minimumWidth: width,
      headerBackgroundColor: widget.headerBackgroundColor,
      borderColor: widget.borderColor,
      header: header ? DTableHeader(rows: rows) : null,
      body: DTableBody(rows: header ? const [] : rows),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        assert(
          constraints.hasBoundedHeight,
          'Lazy tables require bounded height.',
        );
        final useShortRowCache =
            Theme.of(context).platform == TargetPlatform.android &&
            constraints.maxWidth < 600 &&
            !MediaQuery.accessibleNavigationOf(context);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          controller: widget.controller,
          primary: false,
          child: SizedBox(
            width: math.max(width, constraints.maxWidth),
            height: constraints.maxHeight,
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: widget.semanticLabel,
              child: Column(
                children: [
                  if (widget.header != null)
                    fragment(widget.header!.rows, header: true),
                  Expanded(
                    child: _VirtualizedRowList(
                      padding: EdgeInsets.only(
                        bottom: DScrollChrome.bottomInsetOf(context),
                      ),
                      controller: widget.verticalScrollController,
                      primary: false,
                      // Stage roughly the next row without mounting the default
                      // cache band's worth of cells when the table first opens.
                      scrollCacheExtent: useShortRowCache
                          ? const ScrollCacheExtent.pixels(48)
                          : null,
                      findChildIndexCallback: widget.findChildIndexCallback,
                      itemCount: widget.rowCount == 0 ? 1 : widget.rowCount,
                      itemBuilder: (context, index) {
                        if (widget.rowCount == 0) {
                          return fragment(widget.body.rows);
                        }
                        final row = widget.rowBuilder!(context, index);
                        final separated = index < widget.rowCount - 1;
                        final held = _builtRows[row];
                        if (held != null &&
                            held.index == index &&
                            held.separated == separated &&
                            held.layout.matches(layout)) {
                          return held.widget;
                        }
                        final built = KeyedSubtree(
                          key: row.key,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: separated
                                  ? Border(bottom: BorderSide(color: border))
                                  : null,
                            ),
                            child: fragment(
                              [row],
                              rowIndex:
                                  index + (widget.header?.rows.length ?? 0),
                            ),
                          ),
                        );
                        _builtRows[row] = _BuiltVirtualizedRow(
                          layout: layout,
                          index: index,
                          separated: separated,
                          widget: built,
                        );
                        return built;
                      },
                    ),
                  ),
                  if (widget.footer != null || widget.caption != null)
                    DTable._fragment(
                      body: const DTableBody(rows: []),
                      footer: widget.footer,
                      caption: widget.caption,
                      columnWidths: widget.columnWidths,
                      minimumWidth: width,
                      headerBackgroundColor: widget.headerBackgroundColor,
                      borderColor: widget.borderColor,
                      rowIndex:
                          (widget.header?.rows.length ?? 0) + widget.rowCount,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Header rows, normally composed with [DTableHead] cells.
@immutable
class DTableHeader {
  const DTableHeader({required this.rows});
  final List<DTableRow> rows;
}

/// Body rows. The final body row has no bottom rule.
@immutable
class DTableBody {
  const DTableBody({required this.rows});
  final List<DTableRow> rows;
}

/// Summary rows, with a top rule, medium text and a half-muted background.
@immutable
class DTableFooter {
  const DTableFooter({required this.rows});
  final List<DTableRow> rows;
}

/// Presentation and controlled state only. Compose focusable controls inside
/// cells to activate actions or change selection. No extra row tab stop is added.
@immutable
class DTableRow {
  const DTableRow({this.key, required this.cells, this.selected = false});
  final LocalKey? key;
  final List<DTableCell> cells;
  final bool selected;
}

/// A vertically centered cell. Text remains on one line by default; set
/// [softWrap] for authored multi-line content in explicitly sized columns.
/// [padding] also permits the reference checkbox composition's zero end inset.
class DTableCell extends StatelessWidget {
  const DTableCell({
    super.key,
    required this.child,
    this.columnSpan = 1,
    this.alignment = AlignmentDirectional.centerStart,
    this.padding = const EdgeInsets.all(8),
    this.softWrap = false,
    this.textStyle,
    this.onTap,
    this.mouseCursor,
    this.contextMenu,
  }) : assert(columnSpan > 0);
  final Widget child;
  final int columnSpan;
  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry padding;
  final bool softWrap;
  final TextStyle? textStyle;

  /// Activates the cell through its padding as well as its content. Nested
  /// controls retain their own gestures and semantics (for example an editor).
  /// Supplements a focusable child without adding a separate semantic action.
  final VoidCallback? onTap;
  final MouseCursor? mouseCursor;

  /// A cell-wide context menu that takes precedence over nested text menus.
  final DContextMenuContent? contextMenu;

  @override
  Widget build(BuildContext context) {
    Widget content = Padding(
      padding: padding,
      child: ConstraintsTransformBox(
        alignment: alignment,
        // Row height aligns the cell; it does not constrain its natural body.
        // Reuse that body's layout when a taller sibling fills out the row.
        constraintsTransform: (constraints) =>
            BoxConstraints(maxWidth: constraints.maxWidth),
        child: DefaultTextStyle.merge(
          softWrap: softWrap,
          style: textStyle,
          child: child,
        ),
      ),
    );
    if (onTap != null) {
      content = MouseRegion(
        cursor: mouseCursor ?? SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onTap,
          child: content,
        ),
      );
    }
    if (contextMenu case final menu?) {
      content = DContextMenu(
        content: menu,
        child: DContextMenuTrigger(
          captureSecondaryTap: true,
          focusable: false,
          longPressEnabled: false,
          child: content,
        ),
      );
    }
    return content;
  }
}

/// Column header with the reference's 40px minimum height and medium weight.
/// It grows to accommodate large text; padding remains eight logical pixels.
class DTableHead extends DTableCell {
  const DTableHead({
    super.key,
    required super.child,

    super.alignment,
    super.padding = const EdgeInsets.symmetric(horizontal: 8),
    this.minHeight = 40,

    super.onTap,
    super.mouseCursor,
    super.contextMenu,
  });

  final double minHeight;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: minHeight),
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontWeight: FontWeight.w500),
      child: super.build(context),
    ),
  );
}

/// Bottom caption separated from the table by 16 logical pixels.
class DTableCaption extends StatelessWidget {
  const DTableCaption({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: DefaultTextStyle.merge(
      style: TextStyle(color: DTokens.of(context).mutedForeground),
      textAlign: TextAlign.center,
      child: child,
    ),
  );
}

class _TableLayout extends MultiChildRenderObjectWidget {
  const _TableLayout({
    required this.rowBackgroundBeforeHeader,
    required this.fragment,
    required this.rowIndex,
    required this.rows,
    required this.columns,
    required this.minimumWidth,
    required this.columnWidths,
    required this.direction,
    required this.borders,
    required this.footerStart,
    required this.border,
    required this.headerCount,
    required this.headerBackgroundColor,
    required this.hasCaption,
    required super.children,
  });
  final bool rowBackgroundBeforeHeader;
  final bool fragment;
  final int rowIndex;
  final List<DTableRow> rows;
  final int columns;
  final double minimumWidth;
  final Map<int, TableColumnWidth> columnWidths;
  final TextDirection direction;
  final List<bool> borders;
  final int footerStart;
  final Color border;
  final int headerCount;
  final Color? headerBackgroundColor;
  final bool hasCaption;
  @override
  _RenderTable createRenderObject(BuildContext context) =>
      _RenderTable()..configure(this);
  @override
  void updateRenderObject(BuildContext context, _RenderTable renderObject) =>
      renderObject.configure(this);
}

class _CellData extends ContainerBoxParentData<RenderBox> {
  bool background = false;
}

/// Flutter's stock Table has no column spans. This small eager layout keeps
/// spans, intrinsic overflow and shared row heights under one rendering owner.
class _RenderTable extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CellData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CellData> {
  late _TableLayout spec;
  List<double> _rowEnds = [];
  void configure(_TableLayout value) {
    spec = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CellData) child.parentData = _CellData();
  }

  List<double> _widths(List<RenderBox> cells) {
    final natural = List.filled(spec.columns, 0.0);
    final perColumn = List.generate(spec.columns, (_) => <RenderBox>[]);
    var index = 0;
    for (final row in spec.rows) {
      var column = 0;
      for (final cell in row.cells) {
        final box = cells[index++];
        if (cell.columnSpan == 1) {
          perColumn[column].add(box);
          if (!spec.columnWidths.containsKey(column)) {
            natural[column] = math.max(
              natural[column],
              box.getMaxIntrinsicWidth(double.infinity),
            );
          }
        }
        column += cell.columnSpan;
      }
    }
    final widths = List.generate(spec.columns, (c) {
      final policy = spec.columnWidths[c];
      return policy == null
          ? natural[c]
          : policy.maxIntrinsicWidth(perColumn[c], spec.minimumWidth);
    });
    index = 0;
    for (final row in spec.rows) {
      var column = 0;
      for (final cell in row.cells) {
        final box = cells[index++];
        if (cell.columnSpan > 1) {
          final covered = widths
              .sublist(column, column + cell.columnSpan)
              .fold(0.0, (a, b) => a + b);
          final missing = box.getMaxIntrinsicWidth(double.infinity) - covered;
          if (missing > 0) {
            for (var c = column; c < column + cell.columnSpan; c++) {
              widths[c] += missing / cell.columnSpan;
            }
          }
        }
        column += cell.columnSpan;
      }
    }
    final total = widths.fold(0.0, (a, b) => a + b);
    if (total < spec.minimumWidth && widths.isNotEmpty) {
      final flex = List.generate(
        spec.columns,
        (c) =>
            spec.columnWidths[c]?.flex(perColumn[c]) ??
            (spec.columnWidths[c] == null ? 1.0 : 0.0),
      );
      final sum = flex.fold(0.0, (a, b) => a + b);
      if (sum > 0) {
        for (var c = 0; c < widths.length; c++) {
          widths[c] += (spec.minimumWidth - total) * flex[c] / sum;
        }
      }
    }
    return widths;
  }

  @override
  void performLayout() {
    final children = getChildrenAsList();
    final cellCount = children.length - spec.rows.length;
    final cells = children.sublist(0, cellCount);
    final backgrounds = children.sublist(cellCount);
    for (var i = 0; i < children.length; i++) {
      (children[i].parentData! as _CellData).background = i >= cellCount;
    }
    final widths = _widths(cells);
    final occupied = widths.fold(0.0, (a, b) => a + b);
    final width = math.max(spec.minimumWidth, occupied);
    final backgroundBounds = <Rect>[];
    var y = 0.0;
    var index = 0;
    _rowEnds = [];
    for (var r = 0; r < spec.rows.length; r++) {
      final row = spec.rows[r];
      var column = 0;
      var height = 0.0;
      final start = index;
      final cellWidths = <double>[];
      for (final cell in row.cells) {
        final w = widths
            .sublist(column, column + cell.columnSpan)
            .fold(0.0, (a, b) => a + b);
        cells[index].layout(
          BoxConstraints.tightFor(width: w),
          parentUsesSize: true,
        );
        height = math.max(height, cells[index++].size.height);
        cellWidths.add(w);
        column += cell.columnSpan;
      }
      // Collapsed borders occupy one pixel between rows, outside cell padding.
      final top = r == spec.footerStart ? 1.0 : 0.0;
      var x = 0.0;
      for (var c = 0; c < row.cells.length; c++) {
        final box = cells[start + c];
        final w = cellWidths[c];
        // A cell already at the row height needs no second layout. Keeping
        // its loose height constraints also lets the next pass reuse layout.
        if (box.size.height != height) {
          box.layout(
            BoxConstraints.tight(Size(w, height)),
            parentUsesSize: true,
          );
        }
        (box.parentData! as _CellData).offset = Offset(
          spec.direction == TextDirection.ltr ? x : width - x - w,
          y + top,
        );
        x += w;
      }
      backgroundBounds.add(
        Rect.fromLTWH(
          spec.direction == TextDirection.ltr ? 0 : width - occupied,
          y + top,
          occupied,
          height,
        ),
      );
      y += top + height + (spec.borders[r] ? 1 : 0);
      _rowEnds.add(y);
    }
    if (spec.hasCaption) {
      final caption = cells.last;
      caption.layout(
        BoxConstraints.tightFor(width: width),
        parentUsesSize: true,
      );
      (caption.parentData! as _CellData).offset = Offset(0, y);
      y += caption.size.height;
    }
    size = constraints.constrain(Size(width, y));
    for (var r = 0; r < backgrounds.length; r++) {
      final bounds = spec.rowBackgroundBeforeHeader
          ? Offset.zero & size
          : backgroundBounds[r];
      backgrounds[r].layout(BoxConstraints.tight(bounds.size));
      (backgrounds[r].parentData! as _CellData).offset = bounds.topLeft;
    }
  }

  final Map<int, SemanticsNode> _semanticRows = {};
  SemanticsNode? _semanticTable;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
    config.explicitChildNodes = true;
  }

  @override
  void clearSemantics() {
    super.clearSemantics();
    _semanticRows.clear();
    _semanticTable = null;
  }

  @override
  void assembleSemanticsNode(
    SemanticsNode node,
    SemanticsConfiguration config,
    Iterable<SemanticsNode> children,
  ) {
    final groups = List.generate(spec.rows.length, (_) => <SemanticsNode>[]);
    final captions = <SemanticsNode>[];
    for (final child in children) {
      final key = child.sortKey;
      if (key is OrdinalSortKey && spec.columns > 0) {
        final row = key.order ~/ spec.columns;
        if (row < groups.length) groups[row].add(child);
      } else {
        captions.add(child);
      }
    }
    final rows = <SemanticsNode>[];
    for (var r = 0; r < groups.length; r++) {
      final top = r == 0 ? 0.0 : _rowEnds[r - 1];
      final row = _semanticRows.putIfAbsent(r, () => SemanticsNode());
      final rowConfig = SemanticsConfiguration()
        ..role = spec.fragment ? SemanticsRole.none : SemanticsRole.row
        ..indexInParent = r + spec.rowIndex;
      if (spec.rows[r].selected) rowConfig.isSelected = true;
      // Identity transforms keep cell coordinates in table space. A row's
      // non-zero local rect bounds precisely its cells without moving them.
      row
        ..rect = Rect.fromLTWH(0, top, size.width, _rowEnds[r] - top)
        ..updateWith(config: rowConfig, childrenInInversePaintOrder: groups[r]);
      rows.add(row);
    }
    _semanticRows.removeWhere((r, _) => r >= groups.length);
    if (spec.fragment) {
      node.updateWith(config: config, childrenInInversePaintOrder: rows);
      return;
    }
    final table = _semanticTable ??= SemanticsNode();
    table
      ..rect = Rect.fromLTWH(0, 0, size.width, _rowEnds.lastOrNull ?? 0)
      ..updateWith(
        config: SemanticsConfiguration()..role = SemanticsRole.table,
        childrenInInversePaintOrder: rows,
      );
    node.updateWith(
      config: config,
      childrenInInversePaintOrder: [table, ...captions],
    );
  }

  void _paintGroup(
    PaintingContext context,
    Offset offset, {
    required bool backgrounds,
  }) {
    RenderBox? child = firstChild;
    while (child != null) {
      final data = child.parentData! as _CellData;
      if (data.background == backgrounds) {
        context.paintChild(child, offset + data.offset);
      }
      child = data.nextSibling;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (spec.rowBackgroundBeforeHeader) {
      _paintGroup(context, offset, backgrounds: true);
    }
    if (spec.headerBackgroundColor case final color?
        when spec.headerCount > 0) {
      context.canvas.drawRect(
        offset & Size(size.width, _rowEnds[spec.headerCount - 1]),
        Paint()..color = color,
      );
    }
    if (!spec.rowBackgroundBeforeHeader) {
      _paintGroup(context, offset, backgrounds: true);
    }
    _paintGroup(context, offset, backgrounds: false);
    final paint = Paint()..color = spec.border;
    for (var r = 0; r < _rowEnds.length; r++) {
      if (spec.borders[r]) {
        context.canvas.drawRect(
          Rect.fromLTWH(offset.dx, offset.dy + _rowEnds[r] - 1, size.width, 1),
          paint,
        );
      }
      if (r == spec.footerStart) {
        context.canvas.drawRect(
          Rect.fromLTWH(
            offset.dx,
            offset.dy + (r == 0 ? 0 : _rowEnds[r - 1]),
            size.width,
            1,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    RenderBox? child = lastChild;
    while (child != null) {
      final current = child;
      final data = current.parentData! as _CellData;
      if (!data.background &&
          result.addWithPaintOffset(
            offset: data.offset,
            position: position,
            hitTest: (result, position) =>
                current.hitTest(result, position: position),
          )) {
        return true;
      }
      child = data.previousSibling;
    }
    return false;
  }
}
