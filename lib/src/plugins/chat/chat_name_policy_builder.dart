import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'chat_controller.dart';
import 'chat_services.dart';

/// Builds with [siteUrl]'s [NamePolicy] and rebuilds only when that policy
/// changes, not on every other site setting.
class ChatNamePolicyBuilder extends StatefulWidget {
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
  State<ChatNamePolicyBuilder> createState() => _ChatNamePolicyBuilderState();
}

class _ChatNamePolicyBuilderState extends State<ChatNamePolicyBuilder> {
  ChatController? _chat;
  ValueListenable<SiteConfig>? _source;
  late NamePolicy _policy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach(
      widget.chat ?? PluginUiScope.require(context, chatControllerService),
    );
  }

  @override
  void didUpdateWidget(ChatNamePolicyBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.siteUrl != widget.siteUrl ||
        !identical(oldWidget.chat, widget.chat)) {
      _attach(
        widget.chat ?? PluginUiScope.require(context, chatControllerService),
        force: true,
      );
    }
  }

  @override
  void dispose() {
    _source?.removeListener(_changed);
    super.dispose();
  }

  void _attach(ChatController chat, {bool force = false}) {
    if (!force && identical(chat, _chat)) return;
    _source?.removeListener(_changed);
    _chat = chat;
    _source = chat.siteConfigListenableFor(widget.siteUrl)
      ..addListener(_changed);
  }

  void _changed() {
    if (_source!.value.namePolicy != _policy) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _policy = _source!.value.namePolicy;
    return widget.builder(context, _policy);
  }
}

extension ChatPersonDetail on NamePolicy {
  /// What a row shows under [person]: `@username` under a leading full name,
  /// or a distinct full name under a leading username.
  String? personDetail({required String username, String? name}) =>
      switch (personSecondary(username: username, name: name)) {
        final secondary? when secondary == username => '@$username',
        final secondary => secondary,
      };
}
