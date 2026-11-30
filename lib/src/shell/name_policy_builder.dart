import 'package:flutter/widgets.dart';

import '../models/name_policy.dart';
import 'shell_scope.dart';

/// Builds with the [NamePolicy] a site currently has, rebuilding only when the
/// policy itself changes.
class NamePolicyBuilder extends StatelessWidget {
  const NamePolicyBuilder({
    super.key,
    required this.siteUrl,
    required this.builder,
  });

  final String siteUrl;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  Widget build(BuildContext context) => ShellSelector<NamePolicy>(
    select: (controller) => controller.siteConfigFor(siteUrl).namePolicy,
    builder: (context, policy, _) => builder(context, policy),
  );
}
