import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/name_policy.dart';
import '../models/site_config.dart';
import 'core_plugin_host.dart';

/// Builds with the [NamePolicy] a plugin's site currently has, rebuilding only
/// when the policy itself changes. A host without a config listenable has a
/// fixed policy.
class PluginNamePolicyBuilder extends StatefulWidget {
  const PluginNamePolicyBuilder({
    super.key,
    required this.siteState,
    required this.site,
    required this.builder,
  });

  final PluginSiteStateHost siteState;
  final String site;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  State<PluginNamePolicyBuilder> createState() =>
      _PluginNamePolicyBuilderState();
}

class _PluginNamePolicyBuilderState extends State<PluginNamePolicyBuilder> {
  ValueListenable<SiteConfig>? _source;
  late NamePolicy _policy;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(PluginNamePolicyBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.site == widget.site &&
        identical(oldWidget.siteState, widget.siteState)) {
      return;
    }
    _detach();
    _attach();
  }

  void _attach() {
    _source = widget.siteState.siteConfigListenableFor?.call(widget.site);
    _source?.addListener(_changed);
    _policy = _read();
  }

  void _detach() => _source?.removeListener(_changed);

  NamePolicy _read() => widget.siteState.siteConfigFor(widget.site).namePolicy;

  void _changed() {
    final next = _read();
    if (next != _policy) setState(() => _policy = next);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _policy);
}
