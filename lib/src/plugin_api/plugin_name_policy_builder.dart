import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/site_config.dart';

/// Builds with the [NamePolicy] of [siteConfig], rebuilding only when the
/// policy itself changes rather than on every other site setting.
class PluginNamePolicyBuilder extends StatefulWidget {
  const PluginNamePolicyBuilder({
    super.key,
    required this.siteConfig,
    required this.builder,
  });

  final ValueListenable<SiteConfig> siteConfig;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  State<PluginNamePolicyBuilder> createState() =>
      _PluginNamePolicyBuilderState();
}

class _PluginNamePolicyBuilderState extends State<PluginNamePolicyBuilder> {
  late NamePolicy _policy;

  @override
  void initState() {
    super.initState();
    widget.siteConfig.addListener(_changed);
    _policy = widget.siteConfig.value.namePolicy;
  }

  @override
  void didUpdateWidget(PluginNamePolicyBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.siteConfig, widget.siteConfig)) return;
    oldWidget.siteConfig.removeListener(_changed);
    widget.siteConfig.addListener(_changed);
    _policy = widget.siteConfig.value.namePolicy;
  }

  void _changed() {
    final next = widget.siteConfig.value.namePolicy;
    if (next != _policy) setState(() => _policy = next);
  }

  @override
  void dispose() {
    widget.siteConfig.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _policy);
}
