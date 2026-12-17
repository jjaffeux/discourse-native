import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Live inherited values shared by route-owned components.
@immutable
class DOverlayEnvironment {
  const DOverlayEnvironment({
    required this.theme,
    required this.mediaQuery,
    required this.directionality,
  });

  factory DOverlayEnvironment.capture(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = context
        .dependOnInheritedWidgetOfExactType<DOverlayKeyboardMetrics>();
    return DOverlayEnvironment(
      theme: Theme.of(context),
      mediaQuery: keyboard == null
          ? media
          : media.copyWith(
              viewInsets: keyboard.viewInsets,
              padding: keyboard.padding,
            ),
      directionality: Directionality.of(context),
    );
  }

  final ThemeData theme;
  final MediaQueryData mediaQuery;
  final TextDirection directionality;

  Widget wrap(Widget child) => Theme(
    data: theme,
    child: MediaQuery(
      data: mediaQuery,
      child: Directionality(textDirection: directionality, child: child),
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is DOverlayEnvironment &&
      other.theme == theme &&
      other.mediaQuery == mediaQuery &&
      other.directionality == directionality;

  @override
  int get hashCode => Object.hash(theme, mediaQuery, directionality);
}

/// Live keyboard metrics for overlays opened from a retained surface.
class DOverlayKeyboardMetrics extends InheritedWidget {
  const DOverlayKeyboardMetrics({
    super.key,
    required this.viewInsets,
    required this.padding,
    required super.child,
  });

  final EdgeInsets viewInsets;
  final EdgeInsets padding;

  @override
  bool updateShouldNotify(DOverlayKeyboardMetrics oldWidget) =>
      viewInsets != oldWidget.viewInsets || padding != oldWidget.padding;
}

typedef DOverlayPageBuilder<T, Configuration extends Object> =
    Widget Function(
      BuildContext context,
      Configuration configuration,
      Animation<double> animation,
    );

/// Marks a phone bottom sheet before its first frame, so the route it covers
/// can keep its surface mounted even when the opener used a page context.
class DBottomSheetRouteSettings extends RouteSettings {
  const DBottomSheetRouteSettings();
}

// A new overlay can open while the previous one is still animating out.
// Removing either route must leave the other one in charge of the cover.
class _ModalCovers extends ValueNotifier<ModalRoute<dynamic>?> {
  _ModalCovers() : super(null);

  final _routes = <ModalRoute<dynamic>>[];

  void add(ModalRoute<dynamic> route) {
    _routes.add(route);
    value = route;
  }

  void remove(ModalRoute<dynamic> route) {
    _routes.remove(route);
    value = _routes.lastOrNull;
  }
}

/// Shared authorized-pop and live-environment route owner for overlays.
///
/// Components retain their own visuals and interactions in [pageBuilder]. The
/// route prevents uncoordinated system pops, reports them through
/// [onPopBlocked], and remains mounted for its full reverse transition.
class DOverlayRoute<T, Configuration extends Object> extends PopupRoute<T> {
  static final _modalCovers = Expando<_ModalCovers>();

  /// The modal overlay directly above this route, through its closing transition.
  static ValueListenable<ModalRoute<dynamic>?> modalCoverOf(
    BuildContext context,
  ) {
    final route = ModalRoute.of(context);
    if (route == null) return const AlwaysStoppedAnimation(null);
    return _modalCovers[route] ??= _ModalCovers();
  }

  DOverlayRoute({
    super.settings,
    super.requestFocus = true,
    super.traversalEdgeBehavior = TraversalEdgeBehavior.closedLoop,
    super.directionalTraversalEdgeBehavior = TraversalEdgeBehavior.closedLoop,
    required this.environment,
    required this.configuration,
    required this.pageBuilder,
    required this.barrierLabelOf,
    this.modalOf,
    required this.onPopBlocked,
    required this.transitionDuration,
    required this.reverseTransitionDuration,
  });

  final ValueListenable<DOverlayEnvironment?> environment;
  final ValueListenable<Configuration?> configuration;
  final DOverlayPageBuilder<T, Configuration> pageBuilder;
  final String Function(Configuration configuration) barrierLabelOf;
  final bool Function(Configuration configuration)? modalOf;
  final VoidCallback onPopBlocked;

  @override
  final Duration transitionDuration;
  @override
  final Duration reverseTransitionDuration;

  /// Optional gesture physics for the next authorized closing transition.
  /// Setting this does not request or authorize dismissal.
  Simulation? Function()? reverseSimulationBuilder;

  @override
  Simulation? createSimulation({required bool forward}) =>
      (!forward ? reverseSimulationBuilder?.call() : null) ??
      super.createSimulation(forward: forward);

  bool _authorized = false;
  bool _wasCurrentWhenAuthorized = false;
  Route<dynamic>? _previousRoute;
  _ModalCovers? _covers;

  void _syncCoverage() {
    final previous = _previousRoute;
    final next = previous != null && configuration.value != null && modal
        ? (_modalCovers[previous] ??= _ModalCovers())
        : null;
    if (identical(next, _covers)) return;
    _covers?.remove(this);
    _covers = next;
    _covers?.add(this);
  }

  @override
  void install() {
    super.install();
    configuration.addListener(_syncCoverage);
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    super.didChangePrevious(previousRoute);
    _previousRoute = previousRoute;
    _syncCoverage();
  }

  @override
  void dispose() {
    configuration.removeListener(_syncCoverage);
    _covers?.remove(this);
    _covers = null;
    super.dispose();
  }

  Configuration get currentConfiguration => configuration.value!;
  bool get wasCurrentWhenAuthorized => _wasCurrentWhenAuthorized;

  bool get modal => modalOf?.call(currentConfiguration) ?? true;

  @override
  Widget buildModalBarrier() => ValueListenableBuilder<Configuration?>(
    valueListenable: configuration,
    builder: (context, config, _) =>
        modal ? super.buildModalBarrier() : const SizedBox.shrink(),
  );

  @override
  String get barrierLabel => barrierLabelOf(currentConfiguration);

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => false;

  @override
  RoutePopDisposition get popDisposition =>
      _authorized ? RoutePopDisposition.pop : RoutePopDisposition.doNotPop;

  void authorizePop([T? result]) {
    if (_authorized || !isActive) return;
    _authorized = true;
    _wasCurrentWhenAuthorized = isCurrent;
    if (isCurrent) {
      navigator?.pop<T>(result);
    } else {
      navigator?.removeRoute(this, result);
    }
  }

  @override
  void onPopInvokedWithResult(bool didPop, T? result) {
    super.onPopInvokedWithResult(didPop, result);
    if (!didPop) onPopBlocked();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => ValueListenableBuilder<Configuration?>(
    valueListenable: configuration,
    builder: (context, config, _) =>
        ValueListenableBuilder<DOverlayEnvironment?>(
          valueListenable: environment,
          builder: (context, value, _) =>
              (value ?? DOverlayEnvironment.capture(context)).wrap(
                pageBuilder(context, config!, animation),
              ),
        ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
