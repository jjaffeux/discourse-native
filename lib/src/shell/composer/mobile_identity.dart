import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../models/post.dart';
import '../../models/user_card.dart';
import '../shell_controller.dart';
import '../shell_scope.dart';
import 'controller.dart';

/// The person named by the reply or edit, resolved from the posts already
/// held by the reader and the same profile card store as a profile sheet.
class ComposerMobileIdentity extends StatefulWidget {
  const ComposerMobileIdentity({
    super.key,
    required this.composer,
    required this.child,
  });

  final ComposerController composer;
  final Widget child;

  static ({String username, String? avatarUrl, String? bannerUrl})? of(
    BuildContext context,
  ) => context.dependOnInheritedWidgetOfExactType<_Identity>()?.value;

  @override
  State<ComposerMobileIdentity> createState() => _ComposerMobileIdentityState();
}

class _ComposerMobileIdentityState extends State<ComposerMobileIdentity> {
  late ComposerTarget _target;

  @override
  void initState() {
    super.initState();
    _target = widget.composer.target;
    widget.composer.addListener(_retarget);
  }

  @override
  void didUpdateWidget(ComposerMobileIdentity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.composer, widget.composer)) return;
    oldWidget.composer.removeListener(_retarget);
    _target = widget.composer.target;
    widget.composer.addListener(_retarget);
  }

  void _retarget() {
    final current = widget.composer.target;
    if (!identical(_target, current)) setState(() => _target = current);
  }

  @override
  void dispose() {
    widget.composer.removeListener(_retarget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.read(context);
    final target = _target;
    return switch (target) {
      ReplyComposerTarget() => ValueListenableBuilder<TopicDetail?>(
        valueListenable: shell.store.ref<TopicDetail>(
          target.siteUrl,
          target.topicId,
        ),
        builder: (context, topic, _) {
          final number = target.replyToPostNumber ?? 1;
          final id = topic?.stream
              .where(
                (id) =>
                    shell.store.read<Post>(target.siteUrl, id)?.postNumber ==
                    number,
              )
              .firstOrNull;
          final post = id == null
              ? null
              : shell.store.read<Post>(target.siteUrl, id);
          return _author(
            shell,
            username: post?.username ?? target.replyToUsername,
            avatar: post?.avatarUrl,
          );
        },
      ),
      PostEditingComposerTarget() => ValueListenableBuilder<Post?>(
        valueListenable: shell.store.ref<Post>(
          target.siteUrl,
          target.editingPostId,
        ),
        builder: (context, post, _) =>
            _author(shell, username: post?.username, avatar: post?.avatarUrl),
      ),
      _ => widget.child,
    };
  }

  Widget _author(ShellController shell, {String? username, String? avatar}) =>
      username == null || username.trim().isEmpty
      ? widget.child
      : _CardIdentity(
          shell: shell,
          siteUrl: _target.siteUrl,
          username: username,
          avatar: avatar,
          child: widget.child,
        );
}

class _CardIdentity extends StatefulWidget {
  const _CardIdentity({
    required this.shell,
    required this.siteUrl,
    required this.username,
    required this.avatar,
    required this.child,
  });

  final ShellController shell;
  final String siteUrl;
  final String username;
  final String? avatar;
  final Widget child;

  @override
  State<_CardIdentity> createState() => _CardIdentityState();
}

class _CardIdentityState extends State<_CardIdentity> {
  @override
  void initState() {
    super.initState();
    _loadCard();
  }

  @override
  void didUpdateWidget(_CardIdentity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username ||
        oldWidget.siteUrl != widget.siteUrl ||
        !identical(oldWidget.shell, widget.shell)) {
      _loadCard();
    }
  }

  void _loadCard() {
    final shell = widget.shell;
    final site = widget.siteUrl;
    final username = widget.username;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(widget.shell, shell) ||
          widget.siteUrl != site ||
          widget.username != username) {
        return;
      }
      unawaited(shell.loadUserCard(username, siteUrl: site));
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<UserCard?>(
    valueListenable: widget.shell.store.ref<UserCard>(
      widget.siteUrl,
      widget.username.toLowerCase(),
    ),
    child: widget.child,
    builder: (context, card, child) => _Identity(
      value: (
        username: widget.username,
        avatarUrl: card?.avatarUrl ?? widget.avatar,
        bannerUrl: card?.cardBackgroundUrl,
      ),
      child: child!,
    ),
  );
}

class _Identity extends InheritedWidget {
  const _Identity({required this.value, required super.child});
  final ({String username, String? avatarUrl, String? bannerUrl}) value;

  @override
  bool updateShouldNotify(_Identity oldWidget) => value != oldWidget.value;
}
