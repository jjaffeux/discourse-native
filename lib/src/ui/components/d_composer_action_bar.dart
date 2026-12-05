import 'package:flutter/material.dart';

import '../../foundation/icons/d_icon_data.dart';
import '../../foundation/icons/d_icons.dart';
import '../../theme/d_icon.dart';
import '../../theme/tokens.dart';
import 'd_badge.dart';
import 'd_button.dart';
import 'd_mobile_dock_geometry.dart';

/// The phone composer's actions occupy the navigation dock's bottom row.
class DComposerActionBar extends StatelessWidget {
  const DComposerActionBar({
    super.key,
    required this.closeLabel,
    required this.onClose,
    required this.history,
    required this.submitLabel,
    required this.onSubmit,
    this.submitIcon,
    this.whispering = false,
    this.closeHasChoices = false,
    this.submitting = false,
    this.closeKey,
    this.submitKey,
  });

  final String closeLabel;
  final VoidCallback onClose;
  final Widget history;
  final String submitLabel;
  final DIconData? submitIcon;
  final bool whispering;
  final VoidCallback? onSubmit;
  final bool closeHasChoices;
  final bool submitting;
  final Key? closeKey;
  final Key? submitKey;

  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final onSend = submitting ? null : onSubmit;
    final icon = submitIcon;
    final fill = whispering
        ? Color.lerp(
            tokens.panelBackground,
            Color.lerp(tokens.background, tokens.foreground, .90),
            .24,
          )
        : tokens.primary;
    final ink = whispering ? tokens.foreground : tokens.primaryForeground;
    final submit = icon != null
        ? DButton.iconOnly(
            key: submitKey,
            density: DButtonDensity.mobileDockAction,
            shape: DButtonShape.pill,
            backgroundColor: fill,
            foregroundColor: ink,
            tooltip: submitLabel,
            loading: submitting,
            onPressed: onSend,
            icon: whispering
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: DSpacing.controlGap,
                      children: [
                        DIcon(icon),
                        DBadge(
                          size: DBadgeSize.count,
                          backgroundColor: tokens.selectionTint,
                          child: const DIcon(DIcons.farEyeSlash, size: 11),
                        ),
                      ],
                    ),
                  )
                : DIcon(icon),
          )
        : DButton(
            key: submitKey,
            density: DButtonDensity.mobileDockAction,
            shape: DButtonShape.pill,
            backgroundColor: fill,
            foregroundColor: ink,
            semanticLabel: submitLabel,
            tooltip: submitLabel,
            loading: submitting,
            onPressed: onSend,
            label: Text(
              submitLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final geometry = DMobileDockGeometry.of(context);
        final actionSlot = geometry
            .rowSlots(constraints.maxWidth, places: 0, action: true)
            .action!;
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 2 * DMobileDockGeometry.inset,
            vertical: DMobileDockGeometry.inset,
          ),
          child: Row(
            spacing: DSpacing.sm,
            children: [
              DButton.iconOnly(
                key: closeKey,
                density: DButtonDensity.mobileDockAction,
                variant: DButtonVariant.secondary,
                shape: DButtonShape.pill,
                icon: const DIcon(DIcons.xmark),
                tooltip: closeLabel,
                semanticLabel: closeLabel,
                hasPopup: closeHasChoices,
                onPressed: onClose,
              ),
              history,
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: icon == null
                      ? submit
                      : SizedBox(width: actionSlot.width, child: submit),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
