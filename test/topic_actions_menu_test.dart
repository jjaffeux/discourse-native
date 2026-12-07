import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart'
    show
        PluginModule,
        PluginDescriptor,
        PluginId,
        PluginRegistrar,
        PluginManifest,
        PluginInstaller,
        SitePlugin,
        TopicMenuPlugin,
        TopicMenuAction,
        showShellSheet;
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/foundation/icons/d_icons.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/post.dart';
import 'package:discourse_native/src/models/post_flag.dart';
import 'package:discourse_native/src/models/topic.dart';
import 'package:discourse_native/src/shell/post_flag_editor.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:discourse_native/src/shell/shell_scope.dart';
import 'package:discourse_native/src/shell/topic_actions.dart';
import 'package:discourse_native/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/shell_test_harness.dart';

const _site = 'https://meta.discourse.org';
const _otherSite = 'https://team.discourse.org';
const _reader = DiscourseUser(id: 9, username: 'moderator', staff: true);
const _replacement = DiscourseUser(
  id: 10,
  username: 'replacement',
  staff: true,
);
const _flag = PostFlagType(
  id: 3,
  nameKey: 'off_topic',
  name: 'Off-Topic',
  description: '',
  appliesTo: ['Topic'],
);
final _trigger = find.byKey(const ValueKey('topic-status-button'));

void main() {
  for (final mobile in [false, true]) {
    final surface = mobile ? 'phone sheet' : 'desktop ellipsis';
    final platform = mobile ? TargetPlatform.iOS : TargetPlatform.linux;
    testWidgets('plugin action checks the topic after $surface dismissal', (
      tester,
    ) async {
      final plugin = _TopicMenuPlugin();
      final shell = await _fixture(
        tester,
        _MenuApi(),
        menuPlugin: plugin,
        mobile: mobile,
      );
      await _open(tester, general: true);
      expect(find.text('Plugin settings'), findsOneWidget);
      await _choose(tester, 'Plugin settings');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Settings opened'), findsOneWidget);
      expect(plugin.selections, 1);
      expect(tester.takeException(), isNull);

      Navigator.of(tester.element(find.text('Plugin controls'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Settings opened'), findsNothing);

      await _open(tester, general: true);
      shell.openTopicPost(siteUrl: _site, topicId: 8, postNumber: 1);
      await _choose(tester, 'Plugin settings');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(plugin.selections, 1);
      expect(find.text('Settings opened'), findsNothing);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('accepted close survives a delayed topic refresh', (
    tester,
  ) async {
    final api = _DelayedMenuApi();
    final shell = await _fixture(tester, api);
    shell.store.put(
      _site,
      const Topic(id: 7, title: 'A real topic', slug: 'topic'),
    );
    final obsolete = await api.original();
    api.held = Completer<TopicPayload>();
    final refreshing = shell.loadTopic(7, 'topic', force: true);
    await tester.pump();
    expect(api.waiting, isTrue);

    expect(
      await shell.updateTopicStatus(_site, 7, TopicStatusProperty.closed, true),
      isNull,
    );
    expect(shell.currentTopic!.closed, isTrue);
    api.held!.complete(obsolete);
    await refreshing;
    expect(shell.currentTopic!.closed, isTrue);
    expect(shell.store.read<Topic>(_site, 7)!.closed, isTrue);

    api.held = null;
    await shell.loadTopic(7, 'topic', force: true);
    expect(shell.currentTopic!.closed, isFalse);
    expect(shell.store.read<Topic>(_site, 7)!.closed, isFalse);
  });

  for (final status in TopicStatusProperty.values) {
    for (final enabled in [false, true]) {
      final readTimings = switch (status) {
        // The dedicated accepted-close test covers a read started before closing.
        TopicStatusProperty.closed when enabled => [true],
        TopicStatusProperty.closed => [false, true],
        TopicStatusProperty.archived => [enabled],
        TopicStatusProperty.visible => [!enabled],
      };
      for (final duringWrite in readTimings) {
        testWidgets(
          '${status.name}=$enabled survives a read launched ${duringWrite ? 'during' : 'before'} the write',
          (tester) async {
            final api = _DelayedMenuApi();
            final shell = await _fixture(tester, api);
            final initial = shell.currentTopic!.withStatus(status, !enabled);
            shell.store.put(_site, initial);
            shell.store.put(
              _site,
              Topic(
                id: 7,
                title: initial.title,
                slug: 'topic',
                closed: initial.closed,
              ),
            );
            final gate = Completer<void>();
            api.statusGate = gate;
            Future<String?>? writing;
            if (duringWrite) {
              writing = shell.updateTopicStatus(_site, 7, status, enabled);
              await tester.pump();
            }
            api.held = Completer<TopicPayload>();
            final reading = shell.loadTopic(7, 'topic', force: true);
            await tester.pump();
            writing ??= shell.updateTopicStatus(_site, 7, status, enabled);
            gate.complete();
            expect(await writing, isNull);
            api.held!.complete((detail: initial, posts: const <Post>[]));
            await reading;
            expect(shell.currentTopic!.statusValue(status), enabled);
            if (status == TopicStatusProperty.closed) {
              expect(shell.store.read<Topic>(_site, 7)!.closed, enabled);
            }
            api.held = Completer<TopicPayload>();
            final reconciling = shell.loadTopic(7, 'topic', force: true);
            await tester.pump();
            api.held!.complete((detail: initial, posts: const <Post>[]));
            await reconciling;
            expect(shell.currentTopic!.statusValue(status), !enabled);
            if (status == TopicStatusProperty.closed) {
              expect(shell.store.read<Topic>(_site, 7)!.closed, !enabled);
            }
          },
        );
      }
    }
  }

  for (final pinned in [false, true]) {
    for (final fails in [false, true]) {
      final timings = pinned == fails ? ['before', 'settled'] : ['pending'];
      for (final timing in timings) {
        testWidgets(
          'pin=$pinned ${fails ? 'rollback' : 'acceptance'} fences $timing read',
          (tester) async {
            final api = _DelayedMenuApi();
            final shell = await _fixture(tester, api);
            final initial = shell.currentTopic!.copyWith(
              pinned: !pinned,
              unpinned: pinned,
            );
            shell.store.put(_site, initial);
            shell.store.put(
              _site,
              Topic(
                id: 7,
                title: initial.title,
                slug: 'topic',
                pinned: !pinned,
              ),
            );
            final gate = Completer<void>();
            api.pinGate = gate;
            api.pinFailure = fails ? StateError('not sent') : null;
            Future<String?>? writing;
            if (timing != 'before') {
              writing = shell.updateTopicPinPreference(_site, 7, pinned);
              await tester.pump();
            }
            api.held = Completer<TopicPayload>();
            final reading = shell.loadTopic(7, 'topic', force: true);
            await tester.pump();
            writing ??= shell.updateTopicPinPreference(_site, 7, pinned);
            await tester.pump();
            expect(shell.currentTopic!.pinned, pinned);
            if (timing == 'settled') {
              gate.complete();
              expect(await writing, fails ? isNotNull : isNull);
            }
            api.held!.complete((
              detail: initial.copyWith(closed: true),
              posts: const <Post>[],
            ));
            await reading;
            expect(
              shell.currentTopic!.pinned,
              timing == 'settled' && fails ? !pinned : pinned,
            );
            expect(shell.currentTopic!.closed, isTrue);
            if (timing != 'settled') {
              gate.complete();
              expect(await writing, fails ? isNotNull : isNull);
            }
            expect(shell.currentTopic!.pinned, fails ? !pinned : pinned);
            expect(shell.currentTopic!.unpinned, fails ? pinned : !pinned);
            expect(shell.currentTopic!.closed, isTrue);
            expect(
              shell.store.read<Topic>(_site, 7)!.pinned,
              fails ? !pinned : pinned,
            );
            api.held = Completer<TopicPayload>();
            final reconciling = shell.loadTopic(7, 'topic', force: true);
            await tester.pump();
            api.held!.complete((detail: initial, posts: const <Post>[]));
            await reconciling;
            expect(shell.currentTopic!.pinned, !pinned);
            expect(shell.store.read<Topic>(_site, 7)!.pinned, !pinned);
          },
        );
      }
    }
  }

  testWidgets(
    'an accepted personal pin cannot restore a pin removed by staff',
    (tester) async {
      final api = _DelayedMenuApi();
      final shell = await _fixture(tester, api);
      shell.store.put(
        _site,
        shell.currentTopic!.copyWith(pinned: false, unpinned: true),
      );
      shell.store.put(_site, const Topic(id: 7, title: 'Topic', slug: 'topic'));
      api.pinGate = Completer<void>();
      final writing = shell.updateTopicPinPreference(_site, 7, true);
      await tester.pump();
      api.held = Completer<TopicPayload>();
      final reading = shell.loadTopic(7, 'topic', force: true);
      await tester.pump();
      api.held!.complete((
        detail: shell.currentTopic!.copyWith(pinned: false, unpinned: false),
        posts: const <Post>[],
      ));
      await reading;
      expect(shell.currentTopic!.hasPinPreference, isFalse);
      expect(shell.store.read<Topic>(_site, 7)!.pinned, isFalse);
      api.pinGate!.complete();
      expect(await writing, isNull);
      expect(shell.currentTopic!.hasPinPreference, isFalse);
      expect(shell.store.read<Topic>(_site, 7)!.pinned, isFalse);
      api.held = null;
      await shell.loadTopic(7, 'topic', force: true);
      expect(shell.currentTopic!.pinned, isTrue);
      expect(shell.store.read<Topic>(_site, 7)!.pinned, isTrue);
    },
  );

  testWidgets('topic dropdown supports keyboard selection and restores focus', (
    tester,
  ) async {
    final api = _MenuApi();
    final shell = await _fixture(tester, api);
    final triggerFocus = tester.widget<DButton>(_trigger).focusNode!;
    triggerFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(tester.widget<DButton>(_trigger).expanded, isTrue);
    expect(find.byType(DDropdownMenuContent), findsOneWidget);
    // Selecting posts leads, in a group of its own; arrows step over the
    // rule into the topic's state.
    expect(
      Focus.of(tester.element(find.text('Select posts'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Close topic'))).hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Unpin topic'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(triggerFocus.hasFocus, isTrue);
    expect(api.writes, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Close topic'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(api.writes, [_write('closed', true)]);
    expect(shell.currentTopic?.closed, isTrue);
    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(triggerFocus.hasFocus, isTrue);
  });

  testWidgets('outside dismissal leaves the topic unchanged', (tester) async {
    final api = _MenuApi();
    await _fixture(tester, api);
    await _open(tester);
    await tester.tapAt(const Offset(700, 20));
    await tester.pumpAndSettle();
    expect(find.byType(DDropdownMenuContent), findsNothing);
    expect(tester.widget<DButton>(_trigger).expanded, isFalse);
    expect(api.writes, isEmpty);
  });

  testWidgets(
    'each retained topic status action keeps its rendered intent after refresh',
    (tester) async {
      for (final (status, enableLabel, disableLabel) in [
        (TopicStatusProperty.closed, 'Close topic', 'Open topic'),
        (TopicStatusProperty.archived, 'Archive topic', 'Unarchive topic'),
        (
          TopicStatusProperty.visible,
          'Make topic visible',
          'Make topic unlisted',
        ),
      ]) {
        for (final enabled in [false, true]) {
          final label = enabled ? enableLabel : disableLabel;
          final opposite = enabled ? disableLabel : enableLabel;
          final api = _MenuApi();
          final shell = await _fixture(tester, api);
          shell.store.put(
            _site,
            shell.currentTopic!.withStatus(status, !enabled),
          );
          await _pumpButton(tester, shell);
          final anchor = tester.element(_trigger);
          await _open(tester);

          shell.store.put(
            _site,
            shell.currentTopic!.withStatus(status, enabled),
          );
          await _pumpButton(tester, shell);
          expect(tester.element(_trigger), same(anchor));
          expect(find.text(label), findsOneWidget);
          await _choose(tester, label);

          expect(api.writes, isEmpty, reason: label);
          expect(shell.currentTopic!.statusValue(status), enabled);
          await _open(tester);
          await _choose(tester, opposite);
          expect(api.writes, [_write(status.name, !enabled)]);
          expect(shell.currentTopic!.statusValue(status), !enabled);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
  );

  testWidgets('archiving is offered on a topic but not a private message', (
    tester,
  ) async {
    final archive = find.byKey(const ValueKey('topic-status-archived'));
    final shell = await _fixture(tester, _MenuApi());
    await _open(tester);
    expect(archive, findsOneWidget);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    for (final archived in [false, true]) {
      shell.store.put(
        _site,
        shell.currentTopic!.copyWith(privateMessage: true, archived: archived),
      );
      await _pumpButton(tester, shell);
      await _open(tester);
      expect(archive, findsNothing);
      expect(find.text('Close topic'), findsOneWidget);
      await tester.tapAt(const Offset(700, 500));
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'an old Archive topic choice does nothing once the topic is a message',
    (tester) async {
      final api = _MenuApi();
      final shell = await _fixture(tester, api);
      await _open(tester);
      shell.store.put(
        _site,
        shell.currentTopic!.copyWith(privateMessage: true),
      );
      await _choose(tester, 'Archive topic');
      expect(api.writes, isEmpty);

      expect(
        await shell.updateTopicStatus(
          _site,
          7,
          TopicStatusProperty.archived,
          true,
        ),
        isNotNull,
      );
      expect(api.writes, isEmpty);
      expect(shell.currentTopic?.archived, isFalse);
    },
  );

  for (final pinned in [false, true]) {
    final label = pinned ? 'Pin topic' : 'Unpin topic';
    testWidgets('$label keeps its intent after a live pin refresh', (
      tester,
    ) async {
      final api = _MenuApi();
      final shell = await _fixture(tester, api);
      shell.store.put(
        _site,
        shell.currentTopic!.copyWith(pinned: !pinned, unpinned: pinned),
      );
      await _pumpButton(tester, shell);
      await _open(tester);

      shell.store.put(
        _site,
        shell.currentTopic!.copyWith(pinned: pinned, unpinned: !pinned),
      );
      await _pumpButton(tester, shell);
      await _choose(tester, label);
      expect(api.writes, isEmpty);
      expect(shell.currentTopic?.pinned, pinned);

      await _open(tester);
      await _choose(tester, pinned ? 'Unpin topic' : 'Pin topic');
      expect(api.writes, [_write('pinned', !pinned)]);
      expect(shell.currentTopic?.pinned, !pinned);
    });
  }

  testWidgets(
    'the shell popup keeps Close topic through a live store refresh',
    (tester) async {
      final api = _MenuApi();
      await pumpShell(
        tester,
        desktop,
        api: api,
        instances: [instance('meta.discourse.org').copyWith(user: _reader)],
        authenticator: FakeAuthenticator()..keys[_site] = 'original-key',
      );
      await tester.tap(topicListTitle('A real topic'));
      await tester.pumpAndSettle();
      final shell = ShellScope.read(tester.element(primaryMainContent));
      await _open(tester);
      api.closed = true;
      await shell.loadTopic(7, 'topic', force: true);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TopicStatusButton>(find.byType(TopicStatusButton))
            .topic
            .closed,
        isTrue,
      );
      await _choose(tester, 'Close topic');
      expect(api.writes, isEmpty);
      expect(shell.currentTopic?.closed, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final destination in ['topic', 'forum']) {
    for (final rebuild in [false, true]) {
      testWidgets(
        'old menu keeps its target after $destination navigation (rebuild: $rebuild)',
        (tester) async {
          final api = _MenuApi();
          final shell = await _fixture(tester, api);
          final anchor = tester.element(_trigger);
          await _open(tester);
          final site = destination == 'forum' ? _otherSite : _site;
          final id = destination == 'topic' ? 8 : 7;
          shell.openTopicPost(siteUrl: site, topicId: id, postNumber: 1);
          await shell.loadTopic(id, 'topic');
          await tester.idle();
          if (rebuild) await _pumpButton(tester, shell);
          expect(tester.element(_trigger), same(anchor));
          final route = shell.currentContent;

          await _choose(tester, 'Close topic');
          expect(api.writes, [_write('closed', true)]);
          expect(shell.store.read<TopicDetail>(_site, 7)?.closed, isTrue);
          expect(shell.currentTopic?.closed, isFalse);
          expect(shell.currentContent, same(route));

          await _pumpButton(tester, shell);
          await _open(tester);
          await _choose(tester, 'Close topic');
          expect(api.writes.last, _write('closed', true, site: site, id: id));
        },
      );
    }
  }

  testWidgets(
    'retained topic actions reject obsolete credentials before and after rebuild',
    (tester) async {
      for (final change in ['replacement', 'reconnect', 'direct reconnect']) {
        for (final rebuild in [false, true]) {
          final api = _MenuApi();
          if (change == 'replacement') {
            api
              ..accounts['original-key'] = _reader
              ..reader = _replacement;
          }
          final shell = await _fixture(tester, api);
          final anchor = tester.element(_trigger);
          await _open(tester);
          if (change != 'direct reconnect') {
            await shell.disconnectCurrentInstance();
          }
          await shell.connectCurrentInstance();
          shell.openTopicPost(siteUrl: _site, topicId: 7, postNumber: 1);
          await shell.loadTopic(7, 'topic');
          await tester.idle();
          if (rebuild) await _pumpButton(tester, shell);
          expect(tester.element(_trigger), same(anchor));
          expect(shell.currentInstance?.user, api.reader);

          await _choose(tester, 'Close topic');
          expect(api.writes, isEmpty);
          expect(shell.currentTopic?.closed, isFalse);

          await _pumpButton(tester, shell);
          await _open(tester);
          await _choose(tester, 'Close topic');
          expect(api.writes, [_write('closed', true, key: 'api-key')]);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      }
    },
  );

  testWidgets('each rendered menu action refuses an account replacement', (
    tester,
  ) async {
    for (final label in [
      'Unpin topic',
      'Delete topic',
      'Recover topic',
      'Select posts',
      'Flag topic',
    ]) {
      final api = _MenuApi(initiallyDeleted: label == 'Recover topic');
      final shell = await _fixture(tester, api);
      await _open(tester, general: label == 'Flag topic');
      await shell.disconnectCurrentInstance();
      await shell.connectCurrentInstance();
      shell.openTopicPost(siteUrl: _site, topicId: 7, postNumber: 1);
      await shell.loadTopic(7, 'topic');
      await tester.idle();
      await _pumpButton(tester, shell);
      await _choose(tester, label);

      expect(api.writes, isEmpty, reason: label);
      expect(shell.topicPostSelectionEnabled(_site, 7), isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PostFlagEditor), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('old menu rejects a replacement controller on the same site', (
    tester,
  ) async {
    final originalApi = _MenuApi();
    await _fixture(tester, originalApi);
    final anchor = tester.element(_trigger);
    await _open(tester);
    final replacementApi = _MenuApi();
    final replacement = await _fixture(tester, replacementApi);
    expect(tester.element(_trigger), same(anchor));
    await _choose(tester, 'Close topic');
    expect(originalApi.writes, isEmpty);
    expect(replacementApi.writes, isEmpty);

    await _open(tester);
    await _choose(tester, 'Close topic');
    expect(replacementApi.writes, [_write('closed', true)]);
    expect(replacement.currentTopic?.closed, isTrue);
  });

  testWidgets('old menu rejects a disposed controller before unmounting', (
    tester,
  ) async {
    final api = _MenuApi();
    final shell = await _fixture(tester, api);
    await _open(tester);
    shell.dispose();
    await _choose(tester, 'Close topic');
    expect(api.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each rendered menu action rechecks permissions before repaint', (
    tester,
  ) async {
    for (final label in [
      'Close topic',
      'Unpin topic',
      'Delete topic',
      'Recover topic',
      'Select posts',
      'Flag topic',
    ]) {
      final api = _MenuApi(initiallyDeleted: label == 'Recover topic');
      final shell = await _fixture(tester, api);
      await _open(tester, general: label == 'Flag topic');
      shell.store.put(
        _site,
        topicPayload(id: 7, title: 'No permissions').detail,
      );
      await _choose(tester, label);

      expect(api.writes, isEmpty, reason: label);
      expect(shell.topicPostSelectionEnabled(_site, 7), isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PostFlagEditor), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a retained menu observes another action becoming busy', (
    tester,
  ) async {
    final api = _MenuApi();
    final shell = await _fixture(tester, api);
    await _open(tester);
    final gate = Completer<void>();
    api.statusGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final pending = shell.updateTopicStatus(
      _site,
      7,
      TopicStatusProperty.closed,
      true,
    );
    await tester.pump();
    expect(tester.widget<DButton>(_trigger).onPressed, isNull);
    await tester.tap(find.text('Unpin topic'));
    await tester.pump();
    expect(api.writes, [_write('closed', true)]);
    expect(shell.currentTopic?.pinned, isTrue);
    gate.complete();
    expect(await pending, isNull);
    await tester.pumpAndSettle();

    await _pumpButton(tester, shell);
    await _open(tester);
    await _choose(tester, 'Unpin topic');
    expect(api.writes.last, _write('pinned', false));
  });

  testWidgets('a retained menu observes a pin change becoming busy', (
    tester,
  ) async {
    final api = _MenuApi();
    final shell = await _fixture(tester, api);
    await _open(tester);
    final gate = Completer<void>();
    api.pinGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final pending = shell.updateTopicPinPreference(_site, 7, false);
    await tester.pump();
    expect(tester.widget<DButton>(_trigger).onPressed, isNull);
    gate.complete();
    expect(await pending, isNull);
    await tester.pumpAndSettle();
    expect(tester.widget<DButton>(_trigger).onPressed, isNotNull);
  });

  testWidgets('an open menu remains usable once another action finishes', (
    tester,
  ) async {
    final api = _MenuApi();
    final shell = await _fixture(tester, api);
    await _open(tester);
    final gate = Completer<void>();
    api.statusGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final pending = shell.updateTopicStatus(
      _site,
      7,
      TopicStatusProperty.closed,
      true,
    );
    await tester.pump();
    gate.complete();
    expect(await pending, isNull);
    await tester.pumpAndSettle();
    await _choose(tester, 'Unpin topic');
    expect(api.writes, [_write('closed', true), _write('pinned', false)]);
    expect(shell.currentTopic?.pinned, isFalse);
  });

  testWidgets(
    'Select posts still means select when selection starts under the popup',
    (tester) async {
      final shell = await _fixture(tester, _MenuApi());
      await _open(tester);
      shell.setTopicPostSelectionEnabled(_site, 7, true);
      await _pumpButton(tester, shell);
      await _choose(tester, 'Select posts');
      expect(shell.topicPostSelectionEnabled(_site, 7), isTrue);
    },
  );
}

Future<ShellController> _fixture(
  WidgetTester tester,
  _MenuApi api, {
  _TopicMenuPlugin? menuPlugin,
  bool mobile = false,
}) async {
  final plugins = menuPlugin == null
      ? null
      : PluginInstaller.install(PluginManifest([_TopicMenuModule(menuPlugin)]));
  if (plugins != null) addTearDown(plugins.close);
  final shell = ShellController(
    instanceStore: FakeInstanceStore([
      instance('meta.discourse.org').copyWith(user: _reader),
      instance('team.discourse.org').copyWith(user: _reader),
    ]),
    api: api,
    authenticator: FakeAuthenticator()
      ..keys[_site] = 'original-key'
      ..keys[_otherSite] = 'other-key',
    drafts: FakeDraftStore(),
    forumTabs: FakeForumTabStore(),
    trackers: FakeSiteTracker.reset(),
    updater: FakeUpdater(),
    updateStore: FakeUpdateStore(),
    initialRootMode: ShellRootMode.forum,
    plugins: plugins,
  );
  addTearDown(() {
    if (!shell.accountSessionDisposed) shell.dispose();
  });
  await shell.load();
  shell.openTopicPost(siteUrl: _site, topicId: 7, postNumber: 1);
  await shell.loadTopic(7, 'topic');
  await tester.idle();
  await _pumpButton(tester, shell, mobile: mobile);
  return shell;
}

Future<void> _pumpButton(
  WidgetTester tester,
  ShellController shell, {
  bool mobile = false,
}) async {
  if (mobile) {
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final site = shell.currentInstance!.url;
  final topic = shell.currentTopic!;
  // Keep the actual button and its popup anchor mounted across topic/account
  // replacements, as happens in the reader header during a live rebuild.
  await tester.pumpWidget(
    ShellScope(
      controller: shell,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: mobile
              ? TopicActionsButton(siteUrl: site, topic: topic)
              : TopicStatusButton(
                  siteUrl: site,
                  topic: topic,
                  topicFlags: shell.availableTopicFlagTypes(site, topic),
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, {bool general = false}) async {
  await tester.tap(
    general ? find.byKey(const ValueKey("topic-more-actions")) : _trigger,
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

typedef _Write = ({
  String site,
  String key,
  int id,
  String command,
  bool enabled,
});

_Write _write(
  String command,
  bool enabled, {
  String site = _site,
  String? key,
  int id = 7,
}) => (
  site: site,
  key: key ?? (site == _site ? 'original-key' : 'other-key'),
  id: id,
  command: command,
  enabled: enabled,
);

class _MenuApi extends FakeDiscourseApi {
  _MenuApi({this.initiallyDeleted = false})
    : super(
        feeds: const {
          '/latest.json': [Topic(id: 7, title: 'A real topic', slug: 'topic')],
        },
        categoryPostActionCatalog: const SitePostActionCatalog(
          topicFlags: [_flag],
        ),
      );

  DiscourseUser reader = _reader;
  final bool initiallyDeleted;
  bool closed = false;
  Completer<void>? statusGate;
  Completer<void>? pinGate;
  Object? pinFailure;
  final writes = <_Write>[];

  @override
  Future<DiscourseUser> currentUser({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  }) async => accounts[apiKey] ?? reader;

  @override
  Future<TopicPayload> topic({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    bool summary = false,
    String? apiKey,
    String? clientId,
    Future<void>? abortTrigger,
  }) async => topicPayload(
    id: id,
    title: 'A real topic',
    pinned: true,
    closed: closed,
    canCloseTopic: true,
    canArchiveTopic: true,
    canToggleTopicVisibility: true,
    deletedAt: initiallyDeleted ? DateTime.utc(2026) : null,
    canDeleteTopic: !initiallyDeleted,
    canRecoverTopic: initiallyDeleted,
    canSplitMergeTopic: true,
    canFlagTopic: true,
    topicActions: const [PostActionSummary(id: 3, canAct: true)],
    posts: const [
      Post(id: 1, postNumber: 1, username: 'author', cooked: '<p>Body</p>'),
    ],
  );

  @override
  Future<void> updateTopicStatus({
    required String siteUrl,
    required String apiKey,
    required int topicId,
    required TopicStatusProperty status,
    required bool enabled,
    String? clientId,
  }) async {
    writes.add(
      _write(status.name, enabled, site: siteUrl, key: apiKey, id: topicId),
    );
    await statusGate?.future;
  }

  @override
  Future<void> updateTopicPinForUser({
    required String siteUrl,
    required String apiKey,
    required int topicId,
    required bool pinned,
    String? clientId,
  }) async {
    writes.add(
      _write('pinned', pinned, site: siteUrl, key: apiKey, id: topicId),
    );
    await pinGate?.future;
    if (pinFailure case final failure?) throw failure;
  }

  @override
  Future<void> deleteTopic({
    required String siteUrl,
    required String apiKey,
    required int topicId,
    String? clientId,
  }) async {
    writes.add(
      _write('deleted', true, site: siteUrl, key: apiKey, id: topicId),
    );
  }

  @override
  Future<void> recoverTopic({
    required String siteUrl,
    required String apiKey,
    required int topicId,
    String? clientId,
  }) async {
    writes.add(
      _write('deleted', false, site: siteUrl, key: apiKey, id: topicId),
    );
  }
}

class _DelayedMenuApi extends _MenuApi {
  Completer<TopicPayload>? held;
  bool waiting = false;

  Future<TopicPayload> original() =>
      super.topic(siteUrl: _site, slug: 'topic', id: 7);

  @override
  Future<TopicPayload> topic({
    required String siteUrl,
    required String slug,
    required int id,
    int? postNumber,
    bool summary = false,
    String? apiKey,
    String? clientId,
    Future<void>? abortTrigger,
  }) {
    final pending = held;
    if (pending != null) {
      waiting = true;
      return pending.future;
    }
    return super.topic(
      siteUrl: siteUrl,
      slug: slug,
      id: id,
      postNumber: postNumber,
      summary: summary,
      apiKey: apiKey,
      clientId: clientId,
      abortTrigger: abortTrigger,
    );
  }
}

final class _TopicMenuModule implements PluginModule {
  const _TopicMenuModule(this.plugin);

  final _TopicMenuPlugin plugin;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('topic-menu-test'));

  @override
  void register(PluginRegistrar registrar) => registrar.addCapability(plugin);
}

final class _TopicMenuPlugin implements SitePlugin, TopicMenuPlugin {
  int selections = 0;

  @override
  String get name => 'topic-menu-test';

  @override
  List<TopicMenuAction> topicMenuActions(
    BuildContext context,
    String siteUrl,
    TopicDetail topic,
  ) => [
    TopicMenuAction(
      label: 'Plugin settings',
      icon: DIcons.reply,
      onSelected: (context) async {
        selections++;
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (!context.mounted) return;
        await showShellSheet<void>(
          context: context,
          title: 'Settings opened',
          builder: (_) => const Text('Plugin controls'),
        );
      },
    ),
  ];
}
