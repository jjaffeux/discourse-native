import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:flutter/widgets.dart';

import 'voice_controller.dart';

/// Builds with [siteUrl]'s [NamePolicy], redrawing when the site's settings
/// change.
class VoiceNamePolicyBuilder extends StatelessWidget {
  const VoiceNamePolicyBuilder({
    super.key,
    required this.controller,
    required this.siteUrl,
    required this.builder,
  });

  final VoiceController controller;
  final String siteUrl;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  Widget build(BuildContext context) {
    final source = controller.siteConfigListenableFor(siteUrl);
    return source == null
        ? builder(context, NamePolicy.usernameFirst)
        : ValueListenableBuilder<SiteConfig>(
            valueListenable: source,
            builder: (context, config, _) =>
                builder(context, config.namePolicy),
          );
  }
}
