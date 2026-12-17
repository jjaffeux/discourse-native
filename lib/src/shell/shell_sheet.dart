import 'dart:math' as math;

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../theme/app_theme.dart';
import 'platform.dart';

Future<T?> showShellSheet<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  WidgetBuilder? footerBuilder,
  bool nested = false,
  bool scrollBody = true,
  bool dialogOnDesktop = false,
  BoxConstraints desktopDialogConstraints = const BoxConstraints(
    maxWidth: 480,
    maxHeight: 560,
  ),

  /// Default to the mockup's insets for where the sheet is shown.
  EdgeInsetsGeometry? padding,
  EdgeInsetsGeometry? footerPadding,
  bool enableDrag = true,
  bool Function()? canDismiss,
  FocusNode? initialFocusNode,

  /// Fills the viewport above the keyboard on touch. An opener inside a
  /// Scaffold has already consumed the keyboard inset, so a sheet that
  /// autofocuses a field must track the view's inset instead. A draggable
  /// touch sheet instead reserves its lower opening height, so arriving
  /// results cannot resize it, and takes the room above a visible keyboard.
  bool fillAvailableHeight = false,

  /// Wraps the whole surface, so an inherited theme also reaches its fill.
  Widget Function(BuildContext context, Widget child)? surfaceBuilder,

  /// One that looks something up: on a phone it opens on its field, the
  /// body's first line being a `SheetSearch`, with no title over it, and
  /// keeps its height as results come and go. [title] still names it.
  bool search = false,
}) {
  fillAvailableHeight = fillAvailableHeight || search;
  Widget surface(BuildContext context, Widget child) =>
      surfaceBuilder?.call(context, child) ?? child;
  if (dialogOnDesktop && !context.isTouch) {
    const insets = _pointerInsets;
    return showDDialog<T>(
      context: context,
      useRootNavigator: true,
      canDismiss: canDismiss,
      initialFocusNode: initialFocusNode,
      builder: (context, _) => surface(
        context,
        ConstrainedBox(
          constraints: desktopDialogConstraints,
          child: DDialogContent(
            semanticLabel: title,
            showCloseButton: false,
            maxWidth: desktopDialogConstraints.maxWidth,
            maxHeight: desktopDialogConstraints.maxHeight,
            contentPadding: EdgeInsets.zero,
            verticalPadding: 0,
            spacing: 0,
            children: [
              Flexible(
                child: _SheetBody(
                  title: title,
                  builder: builder,
                  footerBuilder: footerBuilder,
                  nested: nested,
                  scrollBody: scrollBody,
                  headingInset: insets.heading,
                  padding: padding ?? insets.body,
                  footerPadding: footerPadding ?? insets.footer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  // On a phone a draggable sheet comes up from the foot as every other panel
  // does, put away by its grabber or the page around it.
  final variant = !enableDrag
      ? DSheetVariant.standard
      : context.isTouch
      ? DSheetVariant.adaptiveMenu
      : DSheetVariant.menu;
  final adaptive = variant == DSheetVariant.adaptiveMenu;
  final insets = context.isTouch ? _phoneInsets : _pointerInsets;
  // As tall as what it holds, a tall one resting at its lower height with its
  // actions held in view, as the mockup's sheets are. One that fills the room
  // keeps that height, so arriving results cannot resize it.
  final sizeToContent = !(adaptive && fillAvailableHeight);
  final pinnedFooter = adaptive && footerBuilder != null;
  // Open a focused form at its final height before the keyboard arrives.
  // Large text also needs the full height for its heading and actions.
  final initiallyExpanded =
      !sizeToContent &&
      pinnedFooter &&
      (initialFocusNode != null ||
          MediaQuery.textScalerOf(context).scale(1) > 1.5);
  return showDSheet<T>(
    context: context,
    side: DSheetSide.bottom,
    variant: variant,
    sizeToContent: sizeToContent,
    keepFootInView: sizeToContent && pinnedFooter,
    initiallyExpanded: initiallyExpanded,
    dismissOnSwipe: enableDrag,
    canDismiss: canDismiss,
    initialFocusNode: initialFocusNode,
    fillAvailableHeight: fillAvailableHeight,
    topBottomMaxWidth: 640,
    builder: (context, _) => surface(
      context,
      LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: adaptive
                ? math.max(0, (constraints.maxWidth - 640) / 2)
                : 0,
          ),
          child: ConstrainedBox(
            // A phone sheet with actions rises as far as the screen lets it,
            // as it did at its fixed height. A cap here would also count a
            // raised keyboard against it.
            constraints: BoxConstraints(
              maxHeight: pinnedFooter ? double.infinity : 640,
            ),
            child: DSheetContent(
              side: DSheetSide.bottom,
              variant: variant,
              sizeToContent: sizeToContent,
              initiallyExpanded: initiallyExpanded,
              semanticLabel: title,
              showCloseButton: false,
              scrollWholeSheet: false,
              topBottomMaxHeightFactor: 1,
              fillAvailableHeight: fillAvailableHeight,
              children: [
                Flexible(
                  child: _SheetBody(
                    title: title,
                    builder: builder,
                    footerBuilder: footerBuilder,
                    nested: nested,
                    grabbed: adaptive,
                    untitled: adaptive && search,
                    expandBody: !sizeToContent && pinnedFooter,
                    scrollBody: scrollBody,
                    headingInset: insets.heading,
                    padding: padding ?? insets.body,
                    footerPadding: footerPadding ?? insets.footer,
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

/// Where a sheet's heading, content and actions sit, from the mockup's
/// sheets. The heading's is added to the sheet header's own inset, and what
/// the sheet holds starts right under it, with no rule between.
typedef _SheetInsets = ({double heading, EdgeInsets body, EdgeInsets footer});

/// Insets for a phone's choice sheet and its pinned actions.
const _SheetInsets _phoneInsets = (
  heading: 16 - DSpacing.md,
  body: EdgeInsets.fromLTRB(21, 0, 21, 21),
  footer: EdgeInsets.fromLTRB(21, 15.5, 21, 21),
);

/// Default body padding inside a desktop dialog's 1px rim.
const shellDesktopBodyPadding = EdgeInsets.fromLTRB(17, 0, 17, 16);

const _SheetInsets _pointerInsets = (
  heading: 17 - DSpacing.md,
  body: shellDesktopBodyPadding,
  footer: EdgeInsets.fromLTRB(17, 0, 17, 17),
);

class _SheetBody extends StatelessWidget {
  const _SheetBody({
    required this.title,
    required this.builder,
    required this.footerBuilder,
    required this.nested,
    this.grabbed = false,
    this.untitled = false,
    this.expandBody = false,
    required this.scrollBody,
    required this.headingInset,
    required this.padding,
    required this.footerPadding,
  });

  final String title;
  final WidgetBuilder builder;
  final WidgetBuilder? footerBuilder;
  final bool nested;

  /// Put away by its grabber, so its title stands alone as the heading.
  final bool grabbed;

  /// Opens on the field its body starts with, under the grabber alone.
  final bool untitled;
  final bool expandBody;
  final bool scrollBody;
  final double headingInset;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry footerPadding;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The grabber is drawn over the sheet's top, where a heading has its
        // own inset. A field with no heading over it starts below the grabber.
        if (untitled)
          const SizedBox(height: 23)
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: headingInset),
            child: DSheetHeader(
              leading: nested
                  ? DModalHeaderAction(
                      onPressed: () => DDialogClose.close<void>(context),
                      tooltip: context.l10n.back,
                      icon: const DIcon(DIcons.arrowLeft),
                    )
                  : null,
              trailing: nested || grabbed
                  ? null
                  : DModalHeaderAction.close(
                      onPressed: () => DDialogClose.close<void>(context),
                    ),
              children: [
                DSheetTitle(
                  child: DText(
                    title,
                    variant: DTextVariant.h4,
                    headingLevel: 1,
                    style: grabbed
                        ? TextStyle(
                            fontSize: DiscourseTypography.sheetTitle,
                            fontWeight: FontWeight.w600,
                            color: DTokens.of(context).foreground,
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
        Flexible(
          fit: expandBody ? FlexFit.tight : FlexFit.loose,
          child: scrollBody
              ? SingleChildScrollView(
                  child: Padding(padding: padding, child: builder(context)),
                )
              : Padding(padding: padding, child: builder(context)),
        ),
        if (footerBuilder case final footerBuilder?)
          DSheetFooter(
            padding: footerPadding,
            children: [footerBuilder(context)],
          ),
      ],
    );
  }
}

/// One form's state, shared by the body and footer that [showShellSheet]
/// builds as separate subtrees. The form wraps the surface through
/// `surfaceBuilder`, and each part rebuilds from it through [of].
class ShellSheetForm<S extends State> extends InheritedWidget {
  const ShellSheetForm({super.key, required this.state, required super.child});

  final S state;

  static S of<S extends State>(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellSheetForm<S>>()!.state;

  // The form rebuilds this scope only when its state changed.
  @override
  bool updateShouldNotify(ShellSheetForm<S> oldWidget) => true;
}

/// A sheet footer's actions, in order towards its trailing edge.
class ShellSheetActions extends StatelessWidget {
  const ShellSheetActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.end,
    spacing: DPhoneSheet.contains(context) ? 10.5 : DSpacing.sm,
    runSpacing: DPhoneSheet.contains(context) ? 10.5 : DSpacing.sm,
    children: children,
  );
}
