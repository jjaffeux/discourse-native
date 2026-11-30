import 'package:flutter/widgets.dart';

import '../models/site_config.dart';
import 'shell_scope.dart';

/// Builds with the [NamePolicy] a site currently has, rebuilding only when the
/// policy itself changes. A widget shown outside any shell has no site to ask
/// and takes core's default.
class NamePolicyBuilder extends StatelessWidget {
  const NamePolicyBuilder({
    super.key,
    required this.siteUrl,
    required this.builder,
  });

  final String siteUrl;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  Widget build(BuildContext context) {
    if (ShellScope.maybeIdentityOf(context) == null) {
      return builder(context, NamePolicy.usernameFirst);
    }
    return ShellSelector<NamePolicy>(
      select: (controller) => controller.siteConfigFor(siteUrl).namePolicy,
      builder: (context, policy, _) => builder(context, policy),
    );
  }
}
