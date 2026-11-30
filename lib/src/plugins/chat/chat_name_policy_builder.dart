import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:flutter/widgets.dart';

import 'chat_controller.dart';
import 'chat_services.dart';

/// Builds with [siteUrl]'s [NamePolicy], rebuilding only when that policy
/// changes.
class ChatNamePolicyBuilder extends StatelessWidget {
  const ChatNamePolicyBuilder({
    super.key,
    required this.siteUrl,
    required this.builder,
    this.chat,
  });

  final String siteUrl;

  /// Where a widget outside the plugin's UI scope, such as a dialog, reads
  /// the site from; otherwise the scope's controller.
  final ChatController? chat;
  final Widget Function(BuildContext context, NamePolicy policy) builder;

  @override
  Widget build(BuildContext context) => PluginNamePolicyBuilder(
    siteConfig: (chat ?? PluginUiScope.require(context, chatControllerService))
        .siteConfigListenableFor(siteUrl),
    builder: builder,
  );
}
