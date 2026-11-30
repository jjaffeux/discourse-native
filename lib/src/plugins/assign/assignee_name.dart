import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:flutter/widgets.dart';

import 'assign_services.dart';
import 'assignment.dart';

/// Builds with an assignee's label under the site's current name policy: a
/// person leads by the site's setting, a group by its name.
class AssigneeName extends StatelessWidget {
  const AssigneeName({
    super.key,
    required this.siteUrl,
    required this.assignee,
    required this.builder,
  });

  final String siteUrl;
  final AssignmentAssignee assignee;
  final Widget Function(BuildContext context, String label) builder;

  @override
  Widget build(BuildContext context) {
    final siteState = PluginUiScope.maybe(
      context,
      assignmentControllerService,
    )?.siteState;
    if (siteState == null) {
      return builder(context, assignee.labelFor(NamePolicy.usernameFirst));
    }
    return PluginNamePolicyBuilder(
      siteState: siteState,
      site: siteUrl,
      builder: (context, policy) => builder(context, assignee.labelFor(policy)),
    );
  }
}

/// The policy to word a string with at the moment it is built: a tooltip,
/// a semantic label or a toast, none of which a config change needs to
/// reword while it is on screen.
NamePolicy assignNamePolicy(BuildContext context, String siteUrl) =>
    PluginUiScope.maybe(
      context,
      assignmentControllerService,
    )?.namePolicy(siteUrl) ??
    NamePolicy.usernameFirst;
