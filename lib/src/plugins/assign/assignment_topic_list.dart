import 'package:discourse_native/discourse_plugin_contracts.dart' show DIcons;
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'assignment.dart';
import 'assignment_sheet.dart';

class AssignmentTopicListPill extends StatelessWidget {
  const AssignmentTopicListPill({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: context.l10n.assignedToAssignmenttopiclist,
    child: DBadge(
      variant: DBadgeVariant.secondary,
      leading: const DIcon(DIcons.userPlus),
      child: child,
    ),
  );
}

/// Read-only assignment visibility is independent of permission to reassign.
class AssignmentTopicListSummary extends StatelessWidget {
  const AssignmentTopicListSummary({
    super.key,
    required this.siteUrl,
    required this.assignments,
    required this.onOpen,
  });

  final String siteUrl;
  final Assignments assignments;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final all = assignments.all.toList(growable: false);
    if (all.isEmpty) return const SizedBox.shrink();
    final strings = context.l10n;
    if (DControlStyle.isTouch(context)) {
      final muted = DTokens.of(context).mutedForeground;
      final label = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: DSpacing.sm,
        children: [
          DIcon(DIcons.userPlus, size: 13, color: muted),
          Flexible(
            child: Text(
              strings.assignedToAssignmenttopiclist,
              style: TextStyle(color: muted),
            ),
          ),
        ],
      );
      return Wrap(
        spacing: DSpacing.md,
        runSpacing: DSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (all.length == 1)
            label
          else
            DButton(
              onPressed: onOpen,
              variant: DButtonVariant.inline,
              density: DButtonDensity.inlineMetadata,
              label: label,
              semanticLabel: strings.openTopicToViewAllAssignments(
                all.length.toString(),
              ),
            ),
          for (final assignment in all)
            _Assignee(siteUrl: siteUrl, assignment: assignment, dimension: 20),
        ],
      );
    }
    final first = all.first;
    return Wrap(
      spacing: DSpacing.xs,
      runSpacing: DSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        AssignmentTopicListPill(
          child: _Assignee(siteUrl: siteUrl, assignment: first),
        ),
        if (all.length > 1)
          DButton(
            onPressed: onOpen,
            size: DButtonSize.small,
            variant: DButtonVariant.ghost,
            semanticLabel: context.l10n.openTopicToViewAllAssignments(
              (all.length).toString(),
            ),
            tooltip: context.l10n.viewAllAssignmentsInTopic(
              (all.length).toString(),
            ),
            label: Text('+${all.length - 1}'),
          ),
      ],
    );
  }
}

class _Assignee extends StatelessWidget {
  const _Assignee({
    required this.siteUrl,
    required this.assignment,
    this.dimension = 18,
  });
  final String siteUrl;
  final Assignment assignment;
  final double dimension;

  @override
  Widget build(BuildContext context) {
    final target = assignment.isPostAssignment
        ? assignment.postNumber == null
              ? 'post'
              : '#${assignment.postNumber}'
        : 'topic';
    final summary = assignmentSummary(
      assignment,
      target,
      assignNamePolicy(context, siteUrl),
    );
    final content = Semantics(
      container: true,
      label: summary,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AssignmentAssigneeAvatar(
              assignee: assignment.assignee,
              size: dimension,
            ),
            const SizedBox(width: DSpacing.xs),
            Flexible(
              child: AssigneeName(
                siteUrl: siteUrl,
                assignee: assignment.assignee,
                builder: (context, label) =>
                    Text(label, softWrap: true, overflow: TextOverflow.visible),
              ),
            ),
            if (assignment.isPostAssignment) ...[
              const SizedBox(width: DSpacing.xs),
              Text(
                target,
                style: TextStyle(color: DTokens.of(context).mutedForeground),
              ),
            ],
          ],
        ),
      ),
    );
    return DControlStyle.isTouch(context)
        ? content
        : DTooltip(message: summary, child: content);
  }
}
