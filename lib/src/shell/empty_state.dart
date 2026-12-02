import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../foundation/icons/d_icons.dart';
import '../theme/app_theme.dart';
import 'add_instance_sheet.dart';
import 'forum_theme_surfaces.dart';

class EmptyState extends StatefulWidget {
  const EmptyState({super.key});

  @override
  State<EmptyState> createState() => _EmptyStateState();
}

class _EmptyStateState extends State<EmptyState> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep route-level keyboard scrolling on platforms that inherit it.
    final primary =
        PrimaryScrollController.shouldInherit(context, Axis.vertical)
        ? PrimaryScrollController.maybeOf(context)
        : null;
    final viewport = DScrollViewport(
      controller: primary ?? _scroll,
      child: DEmpty(
        children: [
          DEmptyHeader(
            children: [
              const DEmptyMedia(
                variant: DEmptyMediaVariant.icon,
                child: DIcon(DIcons.comments),
              ),
              DEmptyTitle(context.l10n.noSitesYet, headingLevel: 1),
              DEmptyDescription(
                context.l10n.connectADiscourseForumToGetStarted,
              ),
            ],
          ),
          DEmptyContent(
            children: [
              DButton(
                label: Text(context.l10n.addASite),
                onPressed: () => showAddInstanceSheet(context),
                icon: const DIcon(DIcons.plus),
                variant: DButtonVariant.primary,
              ),
            ],
          ),
        ],
      ),
    );
    return ColoredBox(
      color: ForumWindowBackground.surfaceColor(
        context,
        Theme.of(context).shell.content,
      ),
      child: SafeArea(
        child: Center(
          child: primary == null
              ? viewport
              : PrimaryScrollController.none(child: viewport),
        ),
      ),
    );
  }
}
