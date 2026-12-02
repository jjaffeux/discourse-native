import 'dart:async';
import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:html/dom.dart' as dom;

import '../foundation/icons/d_icons.dart';
import '../theme/app_theme.dart';
import 'broken_image.dart';
import 'cooked_dom.dart';
import 'image_decode.dart';
import 'lightbox.dart';
import 'site_image.dart';

enum ImageGridMode {
  grid,
  carousel;

  static ImageGridMode from(String? value) =>
      value == 'carousel' ? ImageGridMode.carousel : ImageGridMode.grid;
}

class ImageGridItem {
  const ImageGridItem({
    required this.element,
    required this.anchor,
    required this.image,
    required this.description,
    required this.declared,
    required this.intrinsic,
  });

  final dom.Element element;

  final dom.Element? anchor;

  final LightboxImage? image;

  final String? description;

  final Size? declared;

  final Size? intrinsic;

  bool get isLightbox => anchor != null && image != null;

  dom.Element? get _plainImage {
    if (isLightbox) return null;
    return element.localName == 'img'
        ? element
        : descendantWhere(element, (e) => e.localName == 'img');
  }

  String? get plainSrc {
    final src = _plainImage?.attributes['src'];
    return (src == null || src.isEmpty) ? null : src;
  }

  /// Larger copies of [plainSrc] by screen density; see [srcsetCandidate].
  String? get plainSrcset => _plainImage?.attributes['srcset'];

  double get mosaicHeightUnit {
    final size = declared;
    if (size == null || size.width <= 0) return 1;
    return size.height / size.width;
  }

  double get carouselAspectRatio {
    for (final size in [declared, intrinsic]) {
      if (size != null && size.width > 0 && size.height > 0) {
        return size.width / size.height;
      }
    }
    return 1024 / 768;
  }
}

class ImageGridData {
  const ImageGridData({required this.mode, required this.items});

  final ImageGridMode mode;
  final List<ImageGridItem> items;

  static const int minCount = 2;

  static ImageGridData from(dom.Element grid) {
    final mode = ImageGridMode.from(grid.attributes['data-mode']);
    final elements = mode == ImageGridMode.carousel
        ? _carouselItems(grid)
        : _prepareItems(grid);

    return ImageGridData(
      mode: mode,
      items: [for (final el in elements) _item(el)],
    );
  }

  static List<dom.Element> _prepareItems(dom.Element grid) {
    final targets = <dom.Element>[];

    for (final child in childElements(grid)) {
      if (child.localName == 'p') {
        for (final nested in childElements(child)) {
          if (nested.localName != 'br' && nested.localName != 'p') {
            targets.add(nested);
          }
        }
      } else if (child.localName != 'br' && child.localName != 'p') {
        targets.add(child);
      }
    }

    return targets;
  }

  static List<dom.Element> _carouselItems(dom.Element grid) {
    const skip = {'thumbnail', 'ytp-thumbnail-image', 'emoji'};
    final seen = <dom.Element>[];

    for (final img in grid.querySelectorAll('img')) {
      if (img.classes.any(skip.contains)) continue;

      final wrapper =
          _ancestor(img, (e) => e.classes.contains('lightbox-wrapper')) ??
          _ancestor(
            img,
            (e) => e.localName == 'a' && e.classes.contains('lightbox'),
          ) ??
          img;
      if (!seen.contains(wrapper)) seen.add(wrapper);
    }

    return seen;
  }

  static ImageGridItem _item(dom.Element element) {
    final anchor =
        element.localName == 'a' && element.classes.contains('lightbox')
        ? element
        : descendantWhere(element, (e) => e.classes.contains('lightbox'));
    final img = element.localName == 'img'
        ? element
        : descendantWhere(element, (e) => e.localName == 'img');

    final declared = parseSafeImageLayoutSize(
      img?.attributes['width'],
      img?.attributes['height'],
    );

    final informations = descendantWhere(
      element,
      (e) => e.classes.contains('informations'),
    );

    return ImageGridItem(
      element: element,
      anchor: anchor,
      image: anchor == null ? null : LightboxImage.from(anchor),
      description:
          _nonEmpty(img?.attributes['alt']) ??
          _nonEmpty(img?.attributes['title']),
      declared: declared,
      intrinsic: _parseInformations(informations?.text),
    );
  }

  static Size? _parseInformations(String? text) {
    return parseSafeImageInformationSize(text);
  }
}

typedef ImageGridBodyBuilder =
    Widget Function({required String html, String? siteUrl});

Widget? imageGridWidgetBuilder(
  dom.Element element, {
  required ImageGridBodyBuilder renderBody,
  String? siteUrl,
}) {
  if (element.localName != 'div') return null;
  if (!element.classes.contains('d-image-grid')) return null;

  final data = ImageGridData.from(element);

  return switch (data.mode) {
    ImageGridMode.carousel when data.items.isNotEmpty => ImageGridCarousel(
      data: data,
      siteUrl: siteUrl,
      renderBody: renderBody,
    ),
    ImageGridMode.grid when data.items.length >= ImageGridData.minCount =>
      ImageGridMosaic(data: data, siteUrl: siteUrl, renderBody: renderBody),
    _ => null,
  };
}

class ImageGridMosaic extends StatefulWidget {
  const ImageGridMosaic({
    super.key,
    required this.data,
    required this.renderBody,
    this.siteUrl,
  });

  final ImageGridData data;
  final ImageGridBodyBuilder renderBody;
  final String? siteUrl;

  static const double gap = 6;

  static const double maxItemHeight = 1200;

  static const double narrowWidth = 700;

  int columnCount(double width) {
    if (data.items.length == 2 || data.items.length == 4) return 2;
    return width < narrowWidth ? 2 : 3;
  }

  static List<List<int>> distribute(List<double> heightUnits, int count) {
    final columns = List.generate(count, (_) => <int>[]);
    final heights = List.filled(count, 0.0);

    for (var index = 0; index < heightUnits.length; index++) {
      var shortest = 0;
      for (var column = 1; column < count; column++) {
        if (heights[column] < heights[shortest]) shortest = column;
      }

      heights[shortest] += heightUnits[index];
      columns[shortest].add(index);
    }

    return columns;
  }

  @override
  State<ImageGridMosaic> createState() => _ImageGridMosaicState();
}

class _ImageGridMosaicState extends State<ImageGridMosaic> {
  final _gridKey = GlobalKey();
  late List<Widget> _tiles;
  final Set<dom.Element> _hydratedImages = Set.identity();
  final Map<dom.Element, Rect> _pendingBounds = Map.identity();
  bool _checkScheduled = false;
  bool _tickerEnabled = true;

  static bool _isImage(ImageGridItem item) =>
      item.isLightbox || item.plainSrc != null;

  bool get _hasPendingImages => widget.data.items.any(
    (item) => _isImage(item) && !_hydratedImages.contains(item.element),
  );

  @override
  void initState() {
    super.initState();
    _updateTiles();
    _scheduleCheck();
  }

  void _updateTiles() {
    // Hydrating later rows must not rebuild or repaint existing thumbnails.
    _tiles = [
      for (final item in widget.data.items)
        RepaintBoundary(
          child: ImageGridTile(
            item: item,
            siteUrl: widget.siteUrl,
            renderBody: widget.renderBody,
          ),
        ),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(ImageGridMosaic oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateTiles();
    final elements = Set<dom.Element>.identity()
      ..addAll(widget.data.items.map((item) => item.element));
    _hydratedImages.removeWhere((element) => !elements.contains(element));
    _scheduleCheck();
  }

  void _scheduleCheck() {
    if (_checkScheduled || !_hasPendingImages) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (!mounted) return;
      if (_tickerEnabled) _hydrateImages();
      // Observe final geometry on naturally produced frames, including
      // ancestor-only layout shifts through repaint boundaries. Registering
      // this callback does not request another frame or create an idle loop.
      _scheduleCheck();
    });
  }

  void _hydrateImages() {
    final grid = _gridKey.currentContext?.findRenderObject();
    if (grid is! RenderBox || !grid.attached || !grid.hasSize) return;
    final view = View.of(context);
    var viewport = Offset.zero & (view.physicalSize / view.devicePixelRatio);
    RenderObject child = grid;
    for (var parent = child.parent; parent != null; parent = child.parent) {
      // Offstage and sliver-kept-alive children can retain stale on-screen
      // geometry even though their ancestors do not paint them.
      if (!parent.paintsChild(child)) return;
      if (parent is RenderAbstractViewport && parent is RenderBox) {
        viewport = viewport.intersect(
          MatrixUtils.transformRect(
            parent.getTransformTo(null),
            parent.paintBounds,
          ),
        );
      }
      child = parent;
    }
    if (!viewport.isFinite || viewport.isEmpty) return;
    final cache = Rect.fromLTRB(
      viewport.left,
      viewport.top - viewport.height,
      viewport.right,
      viewport.bottom + viewport.height,
    );
    final transform = grid.getTransformTo(null);
    final newlyHydrated = <dom.Element>[];
    for (final entry in _pendingBounds.entries) {
      final bounds = MatrixUtils.transformRect(transform, entry.value);
      if (bounds.isFinite && bounds.overlaps(cache)) {
        newlyHydrated.add(entry.key);
      }
    }
    if (newlyHydrated.isEmpty) return;
    setState(() => _hydratedImages.addAll(newlyHydrated));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _pendingBounds.clear();
        final data = widget.data;
        final count = widget.columnCount(constraints.maxWidth);
        const gap = ImageGridMosaic.gap;
        final columnWidth = (constraints.maxWidth - gap * (count - 1)) / count;
        if (columnWidth <= 0) return const SizedBox.shrink();

        final columns = ImageGridMosaic.distribute([
          for (final item in data.items) item.mosaicHeightUnit,
        ], count);

        // What each item would be at its own aspect ratio, before the stretch.
        final natural = [
          for (final item in data.items)
            math.min(
              columnWidth * item.mosaicHeightUnit,
              ImageGridMosaic.maxItemHeight,
            ),
        ];

        // Every item carries a bottom margin, including the last in a column,
        // so the margins are part of what makes a column tall.
        double naturalColumnHeight(List<int> column) =>
            column.fold<double>(0, (sum, i) => sum + natural[i]) +
            gap * column.length;

        final gridHeight = columns
            .map(naturalColumnHeight)
            .fold<double>(0, math.max);

        final slacks = [
          for (final column in columns)
            column.isEmpty
                ? 0.0
                : (gridHeight - naturalColumnHeight(column)) / column.length,
        ];
        final rightToLeft = Directionality.of(context) == TextDirection.rtl;
        for (final (columnIndex, column) in columns.indexed) {
          var top = 0.0;
          for (final index in column) {
            final item = data.items[index];
            final height = natural[index] + slacks[columnIndex];
            if (_isImage(item) && !_hydratedImages.contains(item.element)) {
              _pendingBounds[item.element] = Rect.fromLTWH(
                rightToLeft
                    ? constraints.maxWidth -
                          columnWidth -
                          columnIndex * (columnWidth + gap)
                    : columnIndex * (columnWidth + gap),
                top,
                columnWidth,
                height,
              );
            }
            top += height + gap;
          }
        }

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SizedBox(
            key: _gridKey,
            height: gridHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, column) in columns.indexed) ...[
                  if (index > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: columnWidth,
                    child: _column(
                      column,
                      natural,
                      // `flex-grow: 1` on every item: the slack is shared out
                      // evenly, not in proportion to what is already there.
                      slack: slacks[index],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _column(
    List<int> column,
    List<double> natural, {
    required double slack,
  }) {
    return Column(
      children: [
        for (final index in column)
          Padding(
            key: ObjectKey(widget.data.items[index].element),
            padding: const EdgeInsets.only(bottom: ImageGridMosaic.gap),
            child: SizedBox(
              height: natural[index] + slack,
              width: double.infinity,
              child:
                  !_isImage(widget.data.items[index]) ||
                      _hydratedImages.contains(widget.data.items[index].element)
                  ? _tiles[index]
                  : null,
            ),
          ),
      ],
    );
  }
}

class ImageGridTile extends StatelessWidget {
  const ImageGridTile({
    super.key,
    required this.item,
    required this.renderBody,
    this.fit = BoxFit.cover,
    this.siteUrl,
  });

  final ImageGridItem item;
  final ImageGridBodyBuilder renderBody;
  final String? siteUrl;

  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (item.isLightbox) {
      return LightboxTile(
        anchor: item.anchor!,
        image: item.image!,
        fit: fit,
        brokenRadius: 0,
        siteUrl: siteUrl,
      );
    }

    final src = item.plainSrc;
    if (src != null) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final cacheWidth =
              constraints.hasBoundedWidth &&
                  constraints.maxWidth.isFinite &&
                  constraints.maxWidth > 0
              ? imageDecodeWidth(context, constraints.maxWidth)
              : null;
          final description = item.description;

          return Semantics(
            container: true,
            explicitChildNodes: true,
            image: description != null,
            label: description,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SiteImage(
                viewportAware: true,
                url: srcsetCandidate(
                  src: src,
                  srcset: item.plainSrcset,
                  devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                ),
                siteUrl: siteUrl,
                fit: fit,
                width: double.infinity,
                height: double.infinity,
                cacheWidth: cacheWidth,
                gifPlaybackControls: true,
                errorBuilder: (_, _, _) => const BrokenImage(radius: 0),
              ),
            ),
          );
        },
      );
    }

    // Anything else gets the height the mosaic measured it at, a square unless
    // it declared a size, and a quote or onebox is often taller. Upstream gives
    // every grid item `overflow: hidden`: lay the content out whole and clip it
    // to the tile rather than overflow it.
    return ClipRect(
      child: OverflowBox(
        alignment: AlignmentDirectional.topStart,
        minHeight: 0,
        maxHeight: double.infinity,
        child: renderBody(html: item.element.outerHtml, siteUrl: siteUrl),
      ),
    );
  }
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value.trim();

class ImageGridCarousel extends StatefulWidget {
  const ImageGridCarousel({
    super.key,
    required this.data,
    required this.renderBody,
    this.siteUrl,
  });

  final ImageGridData data;
  final ImageGridBodyBuilder renderBody;
  final String? siteUrl;

  static const double trackHeight = 400;

  static const int maxDots = 10;

  @override
  State<ImageGridCarousel> createState() => _ImageGridCarouselState();
}

class _ImageGridCarouselState extends State<ImageGridCarousel> {
  final DCarouselController _controller = DCarouselController();
  int _index = 0;

  @override
  void didUpdateWidget(ImageGridCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_items.isEmpty) {
      _index = 0;
      return;
    }
    final target = math.min(_index, _items.length - 1);
    if (target == _index && oldWidget.data.items.isNotEmpty) return;

    _index = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.hasClients) {
        unawaited(_controller.select(target, animated: false));
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<ImageGridItem> get _items => widget.data.items;

  bool get _isSingle => _items.length < 2;

  int get _previous => _index == 0 ? _items.length - 1 : _index - 1;
  int get _next => _index == _items.length - 1 ? 0 : _index + 1;

  void _scrollTo(int index) {
    unawaited(_controller.select(index));
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DCarousel(
            controller: _controller,
            loop: true,
            navigationInsets: false,
            semanticLabel: context.l10n.imageGallery,
            onSelected: (index) => setState(() => _index = index),
            children: [
              DCarouselContent(
                height: ImageGridCarousel.trackHeight,
                spacing: 0,
                children: [
                  for (final item in _items)
                    DCarouselItem(
                      child: Center(
                        child: ImageGridTile(
                          item: item,
                          fit: BoxFit.contain,
                          siteUrl: widget.siteUrl,
                          renderBody: widget.renderBody,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (!_isSingle) ...[
            const SizedBox(height: 8),
            _Controls(
              index: _index,
              total: _items.length,
              onPrevious: () => _scrollTo(_previous),
              onNext: () => _scrollTo(_next),
              onSelect: _scrollTo,
            ),
          ],
        ],
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.index,
    required this.total,
    required this.onPrevious,
    required this.onNext,
    required this.onSelect,
  });

  final int index;
  final int total;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final void Function(int index) onSelect;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _Nav(
          key: const ValueKey('image-carousel-previous'),
          icon: DIcons.chevronLeft,
          label: context.l10n.previousImage,
          onTap: onPrevious,
        ),
        const SizedBox(width: 8),
        if (total <= ImageGridCarousel.maxDots)
          Flexible(
            child: SizedBox(
              width:
                  DCarouselDot.selectedWidth +
                  (total - 1) * (DCarouselDot.diameter + DSpacing.sm) +
                  2 * DSpacing.sm,
              child: _Dots(index: index, total: total, onSelect: onSelect),
            ),
          )
        else
          _Counter(index: index, total: total),
        const SizedBox(width: 8),
        _Nav(
          key: const ValueKey('image-carousel-next'),
          icon: DIcons.chevronRight,
          label: context.l10n.nextImage,
          onTap: onNext,
        ),
      ],
    );
  }
}

class _Nav extends StatelessWidget {
  const _Nav({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final DIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: DButton.iconOnly(
          onPressed: onTap,
          variant: DButtonVariant.ghost,
          tooltip: label,
          icon: DIcon(
            icon,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _Dots extends StatefulWidget {
  const _Dots({
    required this.index,
    required this.total,
    required this.onSelect,
  });

  final int index;
  final int total;
  final void Function(int index) onSelect;

  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: theme.shell.panel,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: DScrollViewport(
        controller: _scrollController,
        axis: Axis.horizontal,
        padding: const EdgeInsets.all(DSpacing.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: DSpacing.sm,
          children: [
            for (var dot = 0; dot < widget.total; dot++)
              _DotButton(
                index: dot,
                total: widget.total,
                selected: dot == widget.index,
                color: dot == widget.index
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.shell.divider,
                onTap: () => widget.onSelect(dot),
              ),
          ],
        ),
      ),
    );
  }
}

class _DotButton extends StatefulWidget {
  const _DotButton({
    required this.index,
    required this.total,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final int index;
  final int total;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_DotButton> createState() => _DotButtonState();
}

class _DotButtonState extends State<_DotButton> {
  final FocusNode _focusNode = FocusNode();

  @override
  void didUpdateWidget(_DotButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.selected && widget.selected) _reveal();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = context.findRenderObject();
      final scrollable = Scrollable.maybeOf(context);
      if (target == null ||
          scrollable == null ||
          axisDirectionToAxis(scrollable.axisDirection) != Axis.horizontal) {
        return;
      }
      // `Scrollable.ensureVisible` walks every enclosing scrollable. These dots
      // live inside the vertically scrolling topic, so that API can recenter
      // the whole post while merely changing carousel slides. Reveal through
      // the nearest (horizontal) position only.
      unawaited(scrollable.position.ensureVisible(target, alignment: 0.5));
    });
  }

  @override
  Widget build(BuildContext context) {
    final number = widget.index + 1;
    final label = context.l10n.goToImageOf(
      (number).toString(),
      (widget.total).toString(),
    );

    return DCarouselDot(
      key: ValueKey('image-carousel-dot-$number'),
      selected: widget.selected,
      semanticLabel: label,
      color: widget.color,
      focusNode: _focusNode,
      onFocusChange: (focused) {
        if (focused) _reveal();
      },
      onPressed: widget.onTap,
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.index, required this.total});

  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.shell.panel,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        '${index + 1} / $total',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

dom.Element? _ancestor(dom.Element node, bool Function(dom.Element) test) {
  dom.Element? current = node;
  while (current != null) {
    if (test(current)) return current;
    current = current.parent;
  }
  return null;
}
