import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;

import '../data/avif.dart';
import '../data/http_basic_auth.dart';
import '../data/site_image_repository.dart';
import '../foundation/icons/d_icons.dart';
import '../foundation/icons/d_native_icons.dart';
import '../models/forum_workspace.dart';
import '../plugin_api/plugin_registry.dart';
import 'broken_image.dart';
import 'html_paragraph_selection.dart';
import 'image_decode.dart';
import 'late_media_extent.dart';
import 'open_link.dart';
import 'progressive_html_mode.dart';
import 'server_image.dart';
import 'shell_scope.dart';
import 'site_url.dart';

class SiteImage extends StatefulWidget {
  const SiteImage({
    super.key,
    required this.url,
    required this.siteUrl,
    this.repository,
    this.viewportAware = false,
    this.fit,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.coverDecodeSize,
    this.semanticLabel,
    this.excludeFromSemantics = false,
    this.onNaturalSize,
    this.loadingBuilder,
    this.errorBuilder,
    this.gifPlaybackControls = false,
    this.gifPlaybackControlsAtTop = false,
    this.knownAnimated = false,
  }) : assert(
         coverDecodeSize == null ||
             (fit == BoxFit.cover && cacheWidth == null && cacheHeight == null),
       );

  final String url;
  final String? siteUrl;
  final SiteImageRepository? repository;

  /// Limits unfinished post-image delivery to the viewport and its cache region.
  final bool viewportAware;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;

  /// The logical viewport to cover, retaining the source's aspect ratio.
  final Size? coverDecodeSize;
  final String? semanticLabel;
  final bool excludeFromSemantics;
  final ValueChanged<Size>? onNaturalSize;
  final WidgetBuilder? loadingBuilder;
  final ImageErrorWidgetBuilder? errorBuilder;
  final bool gifPlaybackControls;

  /// Keeps playback controls clear of an enclosing preview's metadata bar.
  final bool gifPlaybackControlsAtTop;
  final bool knownAnimated;

  @override
  State<SiteImage> createState() => _SiteImageState();
}

class _SiteImageState extends State<SiteImage> {
  SiteImageRepository? _repository;
  SiteImageRequest? _request;
  bool _tickerEnabled = true;
  bool _playbackVisible = true;
  SiteImageBytes? _bytes;
  Object? _error;
  StackTrace? _errorStack;
  bool _resolved = false;
  bool _configured = false;
  int _generation = 0;
  ImageStream? _stream;
  ImageStreamListener? _streamListener;

  String get _url => resolveSiteUrl(widget.url, widget.siteUrl);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _scheduleViewportCheck();
    final repository =
        widget.repository ?? ShellScope.maybeIdentityOf(context)?.siteImages;
    if (identical(repository, _repository) && _configured) return;
    _repository = repository;
    _resolve();
  }

  @override
  void didUpdateWidget(SiteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.siteUrl != widget.siteUrl ||
        oldWidget.viewportAware != widget.viewportAware ||
        !identical(oldWidget.repository, widget.repository) ||
        (oldWidget.onNaturalSize == null) != (widget.onNaturalSize == null)) {
      _repository =
          widget.repository ?? ShellScope.maybeIdentityOf(context)?.siteImages;
      _resolve();
    }
  }

  Future<void> _loadServerImage(String url, int generation) async {
    final bytes = await loadServerImageBytes(url);
    if (!mounted || generation != _generation) return;
    setState(() {
      _resolved = true;
      if (bytes == null) {
        _error = SiteImageUnavailableException(url);
      } else {
        _bytes = SiteImageBytes(
          bytes,
          mediaType: _isSvgUrl(url) ? SiteImageMediaType.svg : null,
        );
        _listenToBytes();
      }
    });
  }

  void _resolve() {
    _configured = true;
    ++_generation;
    _releaseRequest();
    _stopListening();
    _bytes = null;
    _error = null;
    _errorStack = null;

    final repository = _repository;
    final siteUrl = widget.siteUrl;
    final url = _url;
    if (url.isEmpty) {
      _resolved = true;
      _error = SiteImageUnavailableException(url);
      return;
    }

    if (repository == null || siteUrl == null) {
      final destination = Uri.tryParse(url);
      if (_isAvifUrl(url) ||
          (destination != null &&
              destination.hasAuthority &&
              HttpBasicAuthStore.instance.protects(destination))) {
        _resolved = false;
        unawaited(_loadServerImage(url, _generation));
        return;
      }
      _resolved = true;
      if (widget.onNaturalSize != null && !_isSvgUrl(url)) {
        _listen(serverImageProvider(url));
      }
      return;
    }

    if (repository.isCached(siteUrl: siteUrl, url: url)) {
      _bytes = repository.cached(siteUrl: siteUrl, url: url);
      _resolved = true;
      if (_bytes == null) _error = SiteImageUnavailableException(url);
      _listenToBytes();
      return;
    }

    _resolved = false;
    if (widget.viewportAware) {
      _scheduleViewportCheck();
    } else {
      _startRequest(visible: false);
    }
  }

  void _startRequest({required bool visible}) {
    final repository = _repository;
    final siteUrl = widget.siteUrl;
    if (repository == null || siteUrl == null) return;
    final url = _url;
    final generation = _generation;
    final request = repository.request(siteUrl: siteUrl, url: url);
    request.setVisible(visible);
    _request = request;
    unawaited(
      request.result.then(
        (bytes) {
          if (!mounted ||
              generation != _generation ||
              !identical(_request, request)) {
            return;
          }
          _releaseRequest();
          setState(() {
            _bytes = bytes;
            _resolved = true;
            if (bytes == null) _error = SiteImageUnavailableException(url);
          });
          _listenToBytes();
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!mounted ||
              generation != _generation ||
              !identical(_request, request)) {
            return;
          }
          _releaseRequest();
          setState(() {
            _resolved = true;
            _error = error;
            _errorStack = stackTrace;
          });
        },
      ),
    );
  }

  void _releaseRequest() {
    final request = _request;
    _request = null;
    request?.release();
  }

  bool get _needsViewportCheck =>
      (!_resolved && widget.viewportAware) || (_resolved && _isAnimated);

  void _scheduleViewportCheck() {
    if (_needsViewportCheck) _SiteImageViewportChecks.schedule(this);
  }

  void _checkViewport(Map<RenderObject, Rect?> viewports) {
    if (!mounted || !_needsViewportCheck) return;
    final visible = _viewportDemand(viewports);
    if (_resolved && _isAnimated && _playbackVisible != (visible == true)) {
      setState(() => _playbackVisible = visible == true);
    }
    if (!_resolved && widget.viewportAware) {
      if (visible == null) {
        _releaseRequest();
      } else if (_request case final request?) {
        request.setVisible(visible);
      } else {
        _startRequest(visible: visible);
      }
    }
    _scheduleViewportCheck();
  }

  bool? _viewportDemand(Map<RenderObject, Rect?> viewports) {
    if (!_tickerEnabled) return null;
    final source = context.findRenderObject();
    if (source is! RenderBox || !source.attached || !source.hasSize) {
      return null;
    }
    final view = View.of(context);
    final viewport = _SiteImageViewportChecks.viewportAbove(
      source,
      Offset.zero & (view.physicalSize / view.devicePixelRatio),
      viewports,
    );
    if (viewport == null) return null;
    if (!viewport.isFinite || viewport.isEmpty) return null;
    final bounds = MatrixUtils.transformRect(
      source.getTransformTo(null),
      source.paintBounds,
    );
    if (!bounds.isFinite) return null;
    // Unknown-size HTML images start as a point in the text flow. Requiring
    // positive bounds would prevent them from ever fetching their dimensions.
    bool intersects(Rect region) =>
        bounds.left <= region.right &&
        bounds.right >= region.left &&
        bounds.top <= region.bottom &&
        bounds.bottom >= region.top;
    if (intersects(viewport)) return true;
    final near = Rect.fromLTRB(
      viewport.left,
      viewport.top - viewport.height,
      viewport.right,
      viewport.bottom + viewport.height,
    );
    return intersects(near) ? false : null;
  }

  void _listenToBytes() {
    final bytes = _bytes;
    if (bytes == null || bytes.isSvg || widget.onNaturalSize == null) return;
    unawaited(_measureBytes(bytes, _generation));
  }

  Future<void> _measureBytes(SiteImageBytes bytes, int generation) async {
    final size = await encodedImageSize(bytes.bytes);
    if (size == null || !mounted || generation != _generation) return;
    widget.onNaturalSize?.call(size);
  }

  void _listen(ImageProvider<Object> provider) {
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (info, _) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        // Every listener owns its ImageInfo handle. Measurement needs only
        // the first frame; retaining it would pin native pixels and keep an
        // animated decoder running after the rendered image stops listening.
        info.dispose();
        if (!mounted || !identical(_stream, stream)) return;
        _stopListening();
        widget.onNaturalSize?.call(size);
      },
      onError: (_, _) {
        if (identical(_stream, stream)) _stopListening();
        // The rendered image owns the fallback. A separate full-size probe
        // must not turn a handled decode failure into an uncaught error.
      },
      // A decode may fail after navigation removes the measurement listener.
      reportErrors: false,
    );
    _stream = stream;
    _streamListener = listener;
    stream.addListener(listener);
  }

  void _stopListening() {
    final listener = _streamListener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _streamListener = null;
  }

  @override
  void dispose() {
    _SiteImageViewportChecks.cancel(this);
    _generation++;
    _releaseRequest();
    _stopListening();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _scheduleViewportCheck();
    Widget child;
    if (!_resolved) {
      child = widget.loadingBuilder?.call(context) ?? const SizedBox.shrink();
    } else if (_error case final error?) {
      // The failure names itself: the picture's own label and GIF controls
      // describe something that is not there.
      return widget.errorBuilder?.call(
            context,
            error,
            _errorStack ?? StackTrace.current,
          ) ??
          const SizedBox.shrink();
    } else if (_bytes case final bytes?) {
      child = bytes.isSvg ? _svg(bytes) : _raster(bytes);
    } else if (_repository == null || widget.siteUrl == null) {
      child = _networkImage();
    } else {
      child = const SizedBox.shrink();
    }

    child = TickerMode(enabled: !_isAnimated || _playbackVisible, child: child);

    if (widget.excludeFromSemantics) {
      child = ExcludeSemantics(child: child);
    } else if (widget.semanticLabel case final label?) {
      child = Semantics(
        image: true,
        label: label,
        child: ExcludeSemantics(child: child),
      );
    }

    if (!widget.gifPlaybackControls || !_isAnimated) return child;

    final appSettings = ShellScope.maybeIdentityOf(context)?.appSettings;
    if (appSettings == null) {
      return _GifPlaybackControl(
        disabledByDefault: false,
        atTop: widget.gifPlaybackControlsAtTop,
        child: child,
      );
    }
    return ListenableBuilder(
      listenable: appSettings,
      child: child,
      builder: (context, child) => _GifPlaybackControl(
        disabledByDefault: appSettings.disableGifAnimations,
        atTop: widget.gifPlaybackControlsAtTop,
        child: child!,
      ),
    );
  }

  bool get _isAnimated =>
      widget.knownAnimated ||
      _bytes?.isAnimated == true ||
      (_bytes != null && avifKind(_bytes!.bytes) == AvifKind.animated) ||
      Uri.tryParse(_url)?.path.toLowerCase().endsWith('.gif') == true;

  Widget _networkImage() {
    if (_isSvgUrl(_url)) {
      return SvgPicture.network(
        _url,
        fit: widget.fit ?? BoxFit.contain,
        width: widget.width,
        height: widget.height,
        excludeFromSemantics: true,
        placeholderBuilder: (context) =>
            widget.loadingBuilder?.call(context) ?? const SizedBox.shrink(),
        errorBuilder: (context, error, stackTrace) =>
            widget.errorBuilder?.call(context, error, stackTrace) ??
            const SizedBox.shrink(),
      );
    }
    ImageProvider<Object> provider = serverImageProvider(_url);
    if (widget.coverDecodeSize case final size?) {
      provider = imageForCover(context, provider, logicalSize: size);
    } else {
      provider = ResizeImage.resizeIfNeeded(
        widget.cacheWidth,
        widget.cacheHeight,
        provider,
      );
    }
    return Image(
      image: provider,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, _) =>
          frame == null ? widget.loadingBuilder?.call(context) ?? child : child,
      errorBuilder: widget.errorBuilder,
    );
  }

  Widget _svg(SiteImageBytes image) => SvgPicture.memory(
    image.bytes,
    fit: widget.fit ?? BoxFit.contain,
    width: widget.width,
    height: widget.height,
    excludeFromSemantics: true,
    placeholderBuilder: (context) =>
        widget.loadingBuilder?.call(context) ?? const SizedBox.shrink(),
    errorBuilder: (context, error, stackTrace) =>
        widget.errorBuilder?.call(context, error, stackTrace) ??
        const SizedBox.shrink(),
  );

  Widget _raster(SiteImageBytes image) {
    ImageProvider<Object> provider = rasterMemoryImage(image.bytes);
    if (widget.coverDecodeSize case final size?) {
      provider = memoryImageForCover(context, image.bytes, logicalSize: size);
    } else if (widget.cacheWidth != null || widget.cacheHeight != null) {
      provider = FittedMemoryImage(
        image.bytes,
        width: widget.cacheWidth,
        height: widget.cacheHeight,
      );
    }
    return Image(
      image: provider,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      excludeFromSemantics: true,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, _) =>
          frame == null ? widget.loadingBuilder?.call(context) ?? child : child,
      errorBuilder: widget.errorBuilder,
    );
  }

  static bool _isSvgUrl(String url) =>
      Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg') == true;

  static bool _isAvifUrl(String url) =>
      Uri.tryParse(url)?.path.toLowerCase().endsWith('.avif') == true;
}

abstract final class _SiteImageViewportChecks {
  static final _pending = <_SiteImageState>{};
  static bool _scheduled = false;

  static void schedule(_SiteImageState state) {
    _pending.add(state);
    if (_scheduled) return;
    _scheduled = true;
    // Post-frame callbacks observe natural frames without creating idle frames.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final pending = _pending.toList();
      _pending.clear();
      final viewports = <RenderObject, Rect?>{};
      for (final state in pending) {
        try {
          state._checkViewport(viewports);
        } catch (error, stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'discourse_native',
              context: ErrorDescription(
                'while checking image viewport visibility',
              ),
            ),
          );
        }
      }
    });
  }

  static void cancel(_SiteImageState state) => _pending.remove(state);

  static Rect? viewportAbove(
    RenderObject source,
    Rect viewBounds,
    Map<RenderObject, Rect?> viewports,
  ) {
    final path = <RenderObject>[];
    var child = source;
    while (!viewports.containsKey(child)) {
      final parent = child.parent;
      if (parent == null) {
        viewports[child] = viewBounds;
        break;
      }
      if (!parent.paintsChild(child)) {
        viewports[child] = null;
        break;
      }
      path.add(child);
      child = parent;
    }
    var viewport = viewports[child];
    for (final child in path.reversed) {
      final parent = child.parent!;
      if (viewport != null &&
          parent is RenderAbstractViewport &&
          parent is RenderBox) {
        viewport = viewport.intersect(
          MatrixUtils.transformRect(
            parent.getTransformTo(null),
            parent.paintBounds,
          ),
        );
      }
      viewports[child] = viewport;
    }
    return viewports[source];
  }
}

class _GifPlaybackControl extends StatefulWidget {
  const _GifPlaybackControl({
    required this.disabledByDefault,
    required this.atTop,
    required this.child,
  });

  final bool disabledByDefault;
  final bool atTop;
  final Widget child;

  @override
  State<_GifPlaybackControl> createState() => _GifPlaybackControlState();
}

class _GifPlaybackControlState extends State<_GifPlaybackControl> {
  late bool _playing = !widget.disabledByDefault;

  @override
  void didUpdateWidget(_GifPlaybackControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.disabledByDefault != widget.disabledByDefault) {
      _playing = !widget.disabledByDefault;
    }
  }

  @override
  Widget build(BuildContext context) {
    final inheritedMediaQuery = MediaQuery.maybeOf(context);
    final image = inheritedMediaQuery == null
        ? widget.child
        : MediaQuery(
            data: inheritedMediaQuery.copyWith(disableAnimations: !_playing),
            child: widget.child,
          );
    final action = _playing ? context.l10n.pauseGIF : context.l10n.playGIF;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        image,
        PositionedDirectional(
          end: 4,
          top: widget.atTop ? 4 : null,
          bottom: widget.atTop ? null : 4,
          child: DButton.iconOnly(
            key: const ValueKey('gif-playback-toggle'),
            icon: DIcon(_playing ? DNativeIcons.pause : DIcons.play),
            tooltip: action,
            semanticLabel: action,
            size: DButtonSize.small,
            onPressed: () => setState(() => _playing = !_playing),
          ),
        ),
      ],
    );
  }
}

final class SiteImageUnavailableException implements Exception {
  const SiteImageUnavailableException(this.url);

  final String url;

  @override
  String toString() => appL10n.siteImageIsUnavailable(url);
}

typedef SiteImageFactoryConfiguration = ({
  String? siteUrl,
  PluginRegistry registry,
  ValueChanged<String>? onMiddleClickUrl,
  RenderMode? columnBodyMode,
  // The body parses in a microtask after the frame that built it, so its
  // loading state lasts one frame and must not take up room or draw.
  bool deferredShortParse,
});

final class SiteImageWidgetFactory extends WidgetFactory {
  SiteImageWidgetFactory({required this.configuration});

  // HtmlWidget creates its factory only once. Resolve current values when a
  // body is rebuilt so site/registry/mode changes keep existing subtree state.
  final SiteImageFactoryConfiguration Function() configuration;

  String? get siteUrl => configuration().siteUrl;
  PluginRegistry get registry => configuration().registry;
  ValueChanged<String>? get onMiddleClickUrl =>
      configuration().onMiddleClickUrl;
  RenderMode? get columnBodyMode => configuration().columnBodyMode;

  @override
  Widget buildBodyWidget(BuildContext context, Widget child) {
    final body = super.buildBodyWidget(context, child);
    final mode = columnBodyMode;
    if (mode != null && body is Column) {
      final rendered = mode.buildBodyWidget(this, context, body.children);
      if (mode is! ProgressiveHtmlMode) return rendered;
      final generation = _anchorBody;
      return NotificationListener<HtmlBodyMountingNotification>(
        onNotification: (notification) {
          if (identical(generation, _anchorBody) &&
              identical(notification.ownerFactory, this) &&
              !notification.layoutPending) {
            final completion = notification.completion;
            _progressiveMounting = completion;
            unawaited(
              completion.whenComplete(() {
                if (identical(_progressiveMounting, completion)) {
                  _progressiveMounting = null;
                }
              }),
            );
          }
          return false;
        },
        child: rendered,
      );
    }
    return body;
  }

  Object _anchorBody = Object();
  Future<void>? _progressiveMounting;

  @override
  void reset(State state) {
    _anchorBody = Object();
    super.reset(state);
  }

  @override
  void dispose() {
    _anchorBody = Object();
    _progressiveMounting = null;
    super.dispose();
  }

  final Set<dom.Element> _excludeLinkSemantics = Set.identity();
  final Map<GestureRecognizer, String> _inlineLinkUrls = Map.identity();

  @override
  GestureRecognizer? buildGestureRecognizer(
    BuildTree tree, {
    GestureTapCallback? onTap,
  }) {
    final recognizer = super.buildGestureRecognizer(tree, onTap: onTap);
    final href = tree.element.attributes['href'];
    if (recognizer is TapGestureRecognizer && href != null) {
      String? fragmentId;
      if (href.startsWith('#') && href.length > 1) {
        try {
          fragmentId = Uri.decodeComponent(href.substring(1));
        } on FormatException {
          // A malformed fragment names no anchor.
        }
      }
      if (fragmentId != null) {
        final id = fragmentId;
        final generation = _anchorBody;
        recognizer.onTap = () async {
          if (!identical(generation, _anchorBody)) return;
          final keyboard = HardwareKeyboard.instance;
          final modified =
              keyboard.isShiftPressed ||
              keyboard.isControlPressed ||
              keyboard.isMetaPressed;
          if (!modified) {
            final mounting = _progressiveMounting;
            if (mounting != null) {
              await mounting;
              await WidgetsBinding.instance.endOfFrame;
              if (!identical(generation, _anchorBody)) return;
            }
            final handled = await onTapAnchorWrapper(id);
            if (handled || !identical(generation, _anchorBody)) return;
          }
          onTap?.call();
        };
      }
      final url = urlFull(href) ?? href;
      _inlineLinkUrls[recognizer] = url;
      if (onMiddleClickUrl != null) {
        recognizer.onTertiaryTapUp = (_) => onMiddleClickUrl!(url);
      }
    }
    return recognizer;
  }

  @override
  Widget? buildText(
    BuildTree tree,
    InheritedProperties resolved,
    InlineSpan text,
  ) {
    var built = super.buildText(tree, resolved, text);
    if (built == null) return null;
    final urls = <GestureRecognizer, String>{};
    var hasInlineWidgets = false;
    void collect(InlineSpan span) {
      if (span is WidgetSpan) hasInlineWidgets = true;
      if (span is! TextSpan) return;
      final recognizer = span.recognizer;
      if (recognizer != null) {
        final url = _inlineLinkUrls[recognizer];
        if (url != null) urls[recognizer] = url;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        collect(child);
      }
    }

    collect(text);
    if (hasInlineWidgets) {
      final paragraph = built;
      built = Builder(
        builder: (context) => SelectionContainer.maybeOf(context) == null
            ? paragraph
            : HtmlParagraphSelection(child: paragraph),
      );
    }
    if (urls.isEmpty) return built;
    return _InlineLinkContextMenu(siteUrl: siteUrl, urls: urls, child: built);
  }

  @override
  void parse(BuildTree tree) {
    super.parse(tree);

    final prefix = registry.cookedInlinePrefix(tree.element);
    if (prefix == null) return;
    if (prefix.excludeLinkSemantics) {
      _excludeLinkSemantics.add(tree.element);
    }

    tree.register(
      BuildOp(
        alwaysRenderBlock: false,
        debugLabel: 'plugin-cooked-inline-prefix',
        onRenderInline: (tree) {
          tree.prepend(
            WidgetBit.inline(tree, prefix.child, alignment: prefix.alignment),
          );
        },
      ),
    );
  }

  @override
  Widget? buildGestureDetector(
    BuildTree tree,
    Widget child,
    GestureRecognizer recognizer,
  ) {
    // A heading's `a.anchor` is empty, so all it wraps is the zero-width
    // destination marker: there is nothing to press, focus, or hold.
    if (tree.element.localName == 'a' && tree.element.nodes.isEmpty) {
      return child;
    }
    Widget? detector = super.buildGestureDetector(tree, child, recognizer);
    final href = tree.element.attributes['href'];
    if (detector != null &&
        recognizer is TapGestureRecognizer &&
        href != null) {
      detector = LinkTarget(
        url: urlFull(href) ?? href,
        siteUrl: siteUrl,
        child: detector,
      );
    }
    if (detector == null || !_excludeLinkSemantics.contains(tree.element)) {
      return detector;
    }
    return ExcludeSemantics(child: detector);
  }

  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final image = _buildImageContent(tree, src);
    if (image == null || !_isAvatar(tree)) return image;
    final label = src.image?.alt ?? src.image?.title;
    return DAvatar.frame(
      semanticLabel: label,
      decorative: label == null || label.isEmpty,
      child: image,
    );
  }

  static bool _isAvatar(BuildTree tree) =>
      tree.element.localName == 'img' &&
      tree.element.classes.any(
        const {'avatar', 'onebox-avatar', 'onebox-avatar-inline'}.contains,
      );

  static const _avatarFallback = DAvatarFallback(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: DIcon(DIcons.user, size: 16),
    ),
  );

  @override
  Widget? onErrorBuilder(
    BuildContext context,
    BuildTree tree, [
    dynamic error,
    dynamic data,
  ]) => data is ImageSource && _isAvatar(tree)
      ? _avatarFallback
      : super.onErrorBuilder(context, tree, error, data);

  @override
  Widget? onLoadingBuilder(
    BuildContext context,
    BuildTree tree, [
    double? loadingProgress,
    dynamic data,
  ]) {
    if (data is ImageSource && _isAvatar(tree)) return _avatarFallback;
    if (data == null && configuration().deferredShortParse) {
      return const HtmlBodyLoading(child: SizedBox.shrink());
    }
    final child = super.onLoadingBuilder(context, tree, loadingProgress, data);
    final needsLayout =
        data == null || (data is ImageSource && !_hasImageDimensions(data));
    return needsLayout && columnBodyMode is ProgressiveHtmlMode
        ? HtmlBodyLoading(child: child ?? const SizedBox.shrink())
        : child;
  }

  static bool _hasImageDimensions(ImageSource source) =>
      (source.width ?? 0) > 0 && (source.height ?? 0) > 0;

  /// An image sized to sit in a line of text has no room for [BrokenImage], so
  /// it keeps reading as its alt text.
  static bool _drawsAtTextSize(ImageSource source) =>
      (source.width ?? double.infinity) < 40 ||
      (source.height ?? double.infinity) < 40;

  // Remote images load through [SiteImage], whose site-scoped cache bounds
  // response size, refuses unsafe redirects and remembers failures, and an
  // inline `<img>` decodes within its layout in [_buildImageContent]. The HTML
  // package may build a provider itself only for inline data in a CSS
  // background: a server must not be able to name a file on the device or an
  // asset in the app bundle, and a CSS background image has no route through
  // [SiteImage]. An `<img>` refused here reads as its alt text; a refused
  // background is not drawn.
  @override
  ImageProvider? imageProviderFromAsset(String url) => null;

  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;

  @override
  ImageProvider? imageProviderFromNetwork(String url) => null;

  Widget? _buildImageContent(BuildTree tree, ImageSource src) {
    Uint8List? inline;
    // The package's own test for inline data. The decoder sniffs the bytes
    // rather than trusting the declared type, so no subtype (not even SVG,
    // which cannot decode and reads as its alt text) is left to the package.
    if (src.url.startsWith('data:image/')) {
      inline = _InlineImageBytes.of(src.url);
      // Unreadable data reads as its alt text.
      if (inline == null) return null;
    } else if (_isRefusedSource(src.url)) {
      // The providers above refuse each of these, so it reads as its alt text.
      return super.buildImageWidget(tree, src);
    }

    final srcset = tree.element.attributes['srcset'];
    final metadata = src.image;
    final semanticLabel = metadata?.alt ?? metadata?.title;
    return LayoutBuilder(
      builder: (context, constraints) {
        final logicalWidth =
            constraints.hasBoundedWidth &&
                constraints.maxWidth.isFinite &&
                constraints.maxWidth > 0
            ? constraints.maxWidth
            : src.width;
        final cacheWidth =
            logicalWidth != null && logicalWidth.isFinite && logicalWidth > 0
            ? imageDecodeWidth(context, logicalWidth.clamp(1, 10000))
            : null;
        if (inline != null) {
          // Anyone can post inline data, so it is never decoded unbounded: a
          // lane with no width is at most as wide as the view.
          final width =
              cacheWidth ??
              imageDecodeWidth(
                context,
                MediaQuery.sizeOf(context).width.clamp(1, 10000),
              );
          return Image(
            image: FittedMemoryImage(inline, width: width),
            fit: BoxFit.fill,
            semanticLabel: semanticLabel,
            excludeFromSemantics: semanticLabel == null,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) =>
                onErrorBuilder(context, tree, error, src) ??
                const SizedBox.shrink(),
          );
        }
        final layoutOwned =
            columnBodyMode is ProgressiveHtmlMode && !_hasImageDimensions(src);
        final image = SiteImage(
          viewportAware: !layoutOwned,
          url: _densitySource(context, src.url, srcset),
          siteUrl: siteUrl,
          fit: BoxFit.fill,
          cacheWidth: cacheWidth,
          semanticLabel: semanticLabel,
          excludeFromSemantics: semanticLabel == null,
          gifPlaybackControls: true,
          loadingBuilder: (context) =>
              onLoadingBuilder(context, tree, null, src) ??
              const SizedBox.shrink(),
          errorBuilder: (context, error, stackTrace) =>
              _drawsAtTextSize(src) || _isAvatar(tree)
              ? onErrorBuilder(context, tree, error, src) ??
                    const SizedBox.shrink()
              : const BrokenImage(),
        );
        return _hasImageDimensions(src) ? image : LateMediaExtent(child: image);
      },
    );
  }

  /// The [srcsetCandidate] for this screen, resolved the way the package
  /// resolved `src`. A candidate the providers above would refuse keeps
  /// `src`.
  String _densitySource(BuildContext context, String src, String? srcset) {
    final candidate = urlFull(
      srcsetCandidate(
        src: src,
        srcset: srcset,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
    );
    return candidate == null || _isRefusedSource(candidate) ? src : candidate;
  }

  static bool _isRefusedSource(String url) => switch (Uri.tryParse(url)) {
    null || Uri(scheme: 'asset' || 'data' || 'file') => true,
    _ => false,
  };
}

/// The bytes of recently drawn inline `data:image/` sources, by URI.
///
/// [bytesFromDataUri] allocates new bytes on every call, and the image cache
/// keys bytes by identity, so without this every remount of a post (scrolling
/// it back into view, reopening its topic) would decode its inline images
/// again under a new key and keep each result.
abstract final class _InlineImageBytes {
  static const _maximumEntries = 64;

  /// Counts each URI with its bytes: a base64 key outweighs them.
  static const _maximumSize = 4 * 1024 * 1024;

  // Least recently used first.
  static final _entries = <String, Uint8List>{};
  static var _size = 0;

  static Uint8List? of(String uri) {
    if (_entries.remove(uri) case final bytes?) return _entries[uri] = bytes;

    final Uint8List? bytes;
    try {
      bytes = bytesFromDataUri(uri);
    } on FormatException {
      return null;
    }
    final size = uri.length + (bytes?.length ?? 0);
    if (bytes == null || size > _maximumSize) return bytes;

    _entries[uri] = bytes;
    _size += size;
    while (_entries.length > _maximumEntries || _size > _maximumSize) {
      final oldest = _entries.keys.first;
      _size -= oldest.length + _entries.remove(oldest)!.length;
    }
    return bytes;
  }
}

class _InlineLinkContextMenu extends StatefulWidget {
  const _InlineLinkContextMenu({
    required this.siteUrl,
    required this.urls,
    required this.child,
  });

  final String? siteUrl;
  final Map<GestureRecognizer, String> urls;
  final Widget child;

  @override
  State<_InlineLinkContextMenu> createState() => _InlineLinkContextMenuState();
}

/// The menu answers secondary presses only, so until the first one lands on a
/// link the paragraph carries a listener and the menu's enabled semantics
/// node; the menu then mounts around the same text and opens where that press
/// was. The node has to exist before the menu does: a portal anchor added to
/// a paragraph that was compiled without one merges into the post's node, and
/// the popup then has no parent in the accessibility tree.
class _InlineLinkContextMenuState extends State<_InlineLinkContextMenu> {
  final GlobalKey _textKey = GlobalKey();
  final _trigger = DContextMenuTriggerController();
  LinkContextMenuSession? _menu;
  String? _url;
  bool _open = false;

  @override
  void dispose() {
    _menu?.dispose();
    super.dispose();
  }

  RenderParagraph? _paragraph(RenderObject? object) {
    if (object is RenderParagraph) return object;
    RenderParagraph? found;
    object?.visitChildren((child) => found ??= _paragraph(child));
    return found;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons != kSecondaryMouseButton) return;
    final paragraph = _paragraph(_textKey.currentContext?.findRenderObject());
    if (paragraph == null) return;
    // A secondary press must land on the same glyphs a primary press does, so
    // it asks the paragraph's own hit test. A caret position cannot answer
    // this: it names the gap nearest the press, on either side of the glyph.
    final hit = BoxHitTestResult();
    paragraph.hitTest(hit, position: paragraph.globalToLocal(event.position));
    final span = hit.path
        .map((entry) => entry.target)
        .whereType<TextSpan>()
        .firstOrNull;
    _url = widget.urls[span?.recognizer];
    if (_url == null || _menu != null) return;
    // The trigger clamps the anchor to its own size, so it opens once it has
    // laid out, in the frame after it mounts.
    final pressed = event.localPosition;
    setState(() => _menu = LinkContextMenuSession());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _trigger.openAt(pressed, interaction: DPopoverInteraction.mouse);
    });
  }

  void _openLink(
    BuildContext context, {
    required bool newTab,
    ForumPanel? panel,
  }) {
    final url = _url;
    if (url == null) return;
    unawaited(
      openLink(
        context,
        url,
        siteUrl: widget.siteUrl,
        newTab: newTab,
        panel: panel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Listener(
      onPointerDown: _onPointerDown,
      child: KeyedSubtree(key: _textKey, child: widget.child),
    );
    final menu = _menu;
    if (menu == null) {
      return RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                () => EagerGestureRecognizer(
                  allowedButtonsFilter: (buttons) =>
                      buttons == kSecondaryMouseButton,
                ),
                (_) {},
              ),
        },
        child: Semantics(enabled: true, child: text),
      );
    }
    return DContextMenu(
      controller: menu.controller,
      open: _open,
      onOpenChange: (open, reason) {
        if (open && _url == null) return;
        menu.onOpenChange(open, reason);
        setState(() => _open = open);
      },
      content: DContextMenuContent(
        semanticLabel: context.l10n.openLinkOpenlink,
        children: [
          DContextMenuItem(
            onPressed: () =>
                _openLink(context, newTab: false, panel: ForumPanel.main),
            child: Text(context.l10n.openInMainPanel),
          ),
          DContextMenuItem(
            onPressed: () =>
                _openLink(context, newTab: false, panel: ForumPanel.secondary),
            child: Text(context.l10n.openInSecondaryPanel),
          ),
          DContextMenuItem(
            onPressed: () =>
                _openLink(context, newTab: true, panel: ForumPanel.main),
            child: Text(context.l10n.openInNewMainTab),
          ),
          DContextMenuItem(
            onPressed: () =>
                _openLink(context, newTab: true, panel: ForumPanel.secondary),
            child: Text(context.l10n.openInNewSecondaryTab),
          ),
        ],
      ),
      child: DContextMenuTrigger(
        controller: _trigger,
        focusable: false,
        longPressEnabled: false,
        captureSecondaryTap: true,
        child: text,
      ),
    );
  }
}
