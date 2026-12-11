import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/widgets.dart';

import '../foundation/icons/d_icons.dart';
import 'composer/presentation_scope.dart';
import 'platform.dart';
import 'shell_scope.dart';

/// Places reader controls above the system inset or a contextual footer.
class TopicCornerControls extends StatelessWidget {
  const TopicCornerControls({super.key, required this.builder});

  final WidgetBuilder builder;

  static double heightOf(BuildContext context) => context.isTouch
      ? DMobileDockGeometry.of(context).rowHeight
      : DControlStyle.scaledHeight(
          DButtonSize.chip,
          MediaQuery.textScalerOf(context),
          context: context,
        );

  static double _bottomOf(BuildContext context) {
    if (!ShellScope.read(context).mobileNavigationEnabled) return DSpacing.sm;
    final geometry = DMobileDockGeometry.of(context);
    final footer = math.max(
      DScrollChrome.bottomInsetOf(context),
      geometry.foot + ComposerParkedDraftScope.roomOf(context),
    );
    return geometry.margin.bottom +
        geometry.padding.bottom +
        (footer - geometry.foot);
  }

  static double bottomClearanceOf(BuildContext context, double height) =>
      _bottomOf(context) + height;

  static Color toolFillOf(BuildContext context, {bool interactive = false}) {
    final tokens = DTokens.of(context);
    return Color.lerp(
      tokens.panelBackground,
      tokens.foreground,
      interactive ? .11 : .08,
    )!;
  }

  static Widget replyButton(BuildContext context, VoidCallback onPressed) {
    final colors = DTokens.of(context).controlTheme.primary;
    return DButton.iconOnly(
      key: const ValueKey('mobile-topic-reply'),
      onPressed: onPressed,
      icon: const DIcon(DIcons.reply),
      tooltip: context.l10n.reply,
      variant: DButtonVariant.primary,
      backgroundColor: colors.background,
      foregroundColor: colors.foreground,
      interactiveBackgroundColor: colors.hover,
      density: DButtonDensity.mobileDockAction,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobile = ShellScope.read(context).mobileNavigationEnabled;
    final inset = mobile ? 2 * DMobileDockGeometry.inset : DSpacing.sm;
    return DReferenceTextScale(
      child: Builder(
        builder: (context) => PositionedDirectional(
          start: inset,
          end: inset,
          bottom: _bottomOf(context),
          child: Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: heightOf(context)),
              child: Align(
                widthFactor: mobile ? null : 1,
                heightFactor: 1,
                child: builder(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
