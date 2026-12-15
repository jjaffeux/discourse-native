import 'package:discourse_native/discourse_plugin_contracts.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import 'voice_icons.dart';
import 'voice_shell_service.dart';

const voiceUserCardKey = PluginDataKey<VoiceUserCardData>(
  owner: 'voice',
  name: 'user-card',
);

/// Whether the viewer may call this user: the site's own decision
/// (`voice_can_call` on the card), which folds in the caller's group, the
/// target's access, and the target's message preferences. Absent when the
/// viewer cannot start calls at all.
@immutable
final class VoiceUserCardData {
  const VoiceUserCardData({required this.canCall});

  final bool canCall;

  @override
  bool operator ==(Object other) =>
      other is VoiceUserCardData && other.canCall == canCall;

  @override
  int get hashCode => canCall.hashCode;
}

class VoiceUserCardCallButton extends StatefulWidget {
  const VoiceUserCardCallButton({
    super.key,
    required this.siteUrl,
    required this.user,
    required this.close,
  });

  final String siteUrl;
  final UserCard user;
  final VoidCallback close;

  @override
  State<VoiceUserCardCallButton> createState() =>
      _VoiceUserCardCallButtonState();
}

class _VoiceUserCardCallButtonState extends State<VoiceUserCardCallButton> {
  bool _calling = false;

  Future<void> _call() async {
    if (_calling) return;
    setState(() => _calling = true);
    final toast = DToast.maybeOf(context);
    try {
      final shell = PluginUiScope.require(context, voiceShellService);
      // The navigator owns the join UI after the dismissed card is disposed.
      final callContext = Navigator.of(context).context;
      widget.close();
      await shell.callUser(
        callContext,
        siteUrl: widget.siteUrl,
        username: widget.user.username,
      );
    } catch (error) {
      if (toast?.isDisposed != false) return;
      final message = failureText(error, fallback: appL10n.couldnTStartTheCall);
      toast!.add(DToastOptions(description: message, type: DToastType.error));
    } finally {
      if (mounted) setState(() => _calling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = ValueKey<String>('user-card-call-${widget.user.username}');
    if (DSheetExpandedChrome.inHeader(context)) {
      return DButton.iconOnly(
        key: key,
        icon: const DIcon(VoiceIcons.phone),
        tooltip: context.l10n.call,
        onPressed: _call,
        size: DButtonSize.action,
        shape: DButtonShape.pill,
        variant: DButtonVariant.secondary,
        loading: _calling,
      );
    }
    return SizedBox(
      width: double.infinity,
      child: DButton(
        key: key,
        label: Text(context.l10n.call),
        onPressed: _call,
        icon: const DIcon(VoiceIcons.phone),
        variant: DButtonVariant.primary,
        size: context.isTouch ? DButtonSize.toolbar : DButtonSize.regular,
        shape: context.isTouch ? DButtonShape.pill : DButtonShape.rounded,
        borderColor: context.isTouch ? Colors.transparent : null,
        loading: _calling,
      ),
    );
  }
}
