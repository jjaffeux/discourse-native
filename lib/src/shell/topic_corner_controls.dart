import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/widgets.dart';

import 'composer/presentation_scope.dart';
import 'platform.dart';
import 'shell_scope.dart';

/// Places reader controls above the dock or on its folded row.
class TopicCornerControls extends StatelessWidget {
  const TopicCornerControls({super.key, required this.builder});

  final Widget Function(BuildContext context, bool folded) builder;

  static double heightOf(BuildContext context) => context.isTouch
      ? DMobileDockGeometry.of(context).rowHeight
      : DControlStyle.scaledHeight(
          DButtonSize.chip,
          MediaQuery.textScalerOf(context),
          context: context,
        );

  static double bottomClearanceOf(BuildContext context, double height) =>
      (ShellScope.read(context).mobileNavigationEnabled
          ? math.max(
              DScrollChrome.bottomInsetOf(context),
              DMobileDockGeometry.of(context).footerExtent +
                  ComposerParkedDraftScope.roomOf(context),
            )
          : 0) +
      height +
      DSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final mobile = ShellScope.read(context).mobileNavigationEnabled;
    final chrome = mobile ? DScrollChrome.maybeOf(context) : null;
    final footerExtent = mobile ? DScrollChrome.bottomInsetOf(context) : 0.0;
    final geometry = DMobileDockGeometry.of(context);
    final navigationDock = mobile
        ? geometry.footerExtent + ComposerParkedDraftScope.roomOf(context)
        : 0.0;
    final dock = math.max(navigationDock, footerExtent);
    final lifted = DMobileDockPeek.liftedOf(context);
    return DReferenceTextScale(
      child: ListenableBuilder(
        listenable: Listenable.merge([chrome, lifted]),
        builder: (context, _) {
          final hiddenFraction = chrome?.value ?? 0;
          // A taller contextual footer takes the dock's place even while
          // navigation itself would be folded.
          final folded =
              dock > 0 && hiddenFraction >= .5 && dock == navigationDock;
          // While the bar is lifted, as far as it lifts, so it does not cover
          // what floats just over it.
          final lift = dock > 0 && lifted.value ? geometry.peek : 0.0;
          final inset = mobile ? 2 * DMobileDockGeometry.inset : DSpacing.sm;
          return AnimatedPositionedDirectional(
            start: inset,
            end: inset,
            bottom: folded
                ? geometry.margin.bottom + geometry.padding.bottom
                : DSpacing.sm + dock + lift,
            duration: DMotion.duration(
              context,
              const Duration(milliseconds: 420),
            ),
            curve: const Cubic(.32, .72, 0, 1),
            child: Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: heightOf(context)),
                child: Align(
                  widthFactor: mobile ? null : 1,
                  heightFactor: 1,
                  child: builder(context, folded),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
