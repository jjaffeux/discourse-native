import 'dart:async';

import 'package:discourse_native/src/app_runtime.dart';
import 'package:discourse_native/src/data/instance_store.dart';
import 'package:discourse_native/src/data/link_open_request.dart';
import 'package:discourse_native/src/data/platform_app_badge.dart';
import 'package:discourse_native/src/data/push_registration.dart';
import 'package:discourse_native/src/models/discourse_instance.dart';
import 'package:discourse_native/src/models/discourse_user.dart';
import 'package:discourse_native/src/models/notification_totals.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/shell_extensions.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  for (final duringListen in [true, false]) {
    test(
      'notification source ownership survives replacement during ${duringListen ? 'listen' : 'cancel'}',
      () async {
        final runtime = _runtime(_Fixture().dependencies());
        final newest = StreamController<String>();
        final attempted = StreamController<String>(
          onListen: duringListen
              ? () => runtime.listenNotificationOpens(newest.stream)
              : null,
        );
        final first = StreamController<String>(
          onCancel: duringListen
              ? null
              : () => runtime.listenNotificationOpens(newest.stream),
        );
        try {
          if (!duringListen) runtime.listenNotificationOpens(first.stream);
          runtime.listenNotificationOpens(attempted.stream);
          expect(newest.hasListener, isTrue);
          runtime.dispose();
          await _turn();
          expect(newest.hasListener, isFalse);
          expect(attempted.hasListener, isFalse);
          expect(first.hasListener, isFalse);
        } finally {
          runtime.dispose();
          // Close all stream fixtures even on the defective baseline.
          unawaited(first.close());
          unawaited(attempted.close());
          unawaited(newest.close());
        }
      },
    );
  }

  test(
    'notification cancellation failures cannot escape or block replacement',
    () async {
      final captured = <Object>[];
      final done = Completer<void>();
      unawaited(
        runZonedGuarded(() async {
          final runtime = _runtime(_Fixture().dependencies());
          final broken = StreamController<String>(
            onCancel: () => Future<void>.error(StateError('native cancel')),
          );
          final current = StreamController<String>();
          try {
            runtime.listenNotificationOpens(broken.stream);
            runtime.listenNotificationOpens(current.stream);
            runtime.dispose();
            await _turn();
          } finally {
            unawaited(broken.close());
            unawaited(current.close());
            done.complete();
          }
        }, (error, _) => captured.add(error)),
      );
      await done.future;
      expect(captured, isEmpty);
    },
  );

  test(
    'constructs and replaces services without a scheduler binding',
    () async {
      expect(() => SchedulerBinding.instance, throwsA(isA<Error>()));
      const manifest = PluginManifest([]);
      final runtime = _runtime(
        const AppRuntimeDependencies(pluginManifest: manifest),
      );
      final first = runtime.controller;
      try {
        expect(
          runtime.replace(
            const AppRuntimeDependencies(
              pluginManifest: manifest,
              forumTabsEnabled: true,
            ),
          ),
          isFalse,
        );
        expect(runtime.controller, same(first));
        expect(first.rootMode, ShellRootMode.forum);

        expect(
          runtime.replace(
            AppRuntimeDependencies(
              pluginManifest: manifest,
              authenticator: FakeAuthenticator(),
              forumTabsEnabled: true,
            ),
          ),
          isTrue,
        );
        final next = runtime.controller;
        expect(next.forumTabsEnabled, isTrue);
        expect(next.instanceStore, same(first.instanceStore));
        expect(next.api.lifecycle, same(first.api.lifecycle));
        expect(next.appSettings.store, same(first.appSettings.store));
        expect(next.forumSettings.store, same(first.forumSettings.store));
        expect(next.drafts, same(first.drafts));
        expect(next.forumTabs, same(first.forumTabs));
        expect(next.recentDestinations, same(first.recentDestinations));
        expect(next.destinationBookmarks, same(first.destinationBookmarks));
        expect(next.plugins, same(first.plugins));
        expect(() => SchedulerBinding.instance, throwsA(isA<Error>()));
      } finally {
        runtime.dispose();
        await _turn();
      }
    },
  );

  test('plugin replacement rebuilds only model-dependent defaults', () async {
    final firstProbe = _LifecycleProbe();
    final nextProbe = _LifecycleProbe();
    final firstManifest = PluginManifest([_Module(firstProbe)]);
    final nextManifest = PluginManifest([_Module(nextProbe)]);
    final runtime = _runtime(
      AppRuntimeDependencies(pluginManifest: firstManifest),
    );
    final first = runtime.controller;
    try {
      await runtime.start(first);
      expect(
        runtime.replace(AppRuntimeDependencies(pluginManifest: nextManifest)),
        isTrue,
      );
      final next = runtime.controller;
      expect(next.instanceStore, isNot(same(first.instanceStore)));
      expect(next.api.lifecycle, isNot(same(first.api.lifecycle)));
      expect(next.api.models, same(next.plugins.models));
      expect(next.appSettings.store, same(first.appSettings.store));
      expect(next.recentDestinations, same(first.recentDestinations));
      expect(next.destinationBookmarks, same(first.destinationBookmarks));
      await runtime.start(next);
      await _turn();
      expect(firstProbe.closes, 1);
      expect(nextProbe.closes, 0);
    } finally {
      runtime.dispose();
      await _turn();
    }
    expect(nextProbe.closes, 1);
  });

  test('borrowed plugins and injected services survive replacement', () async {
    final firstProbe = _LifecycleProbe();
    final nextProbe = _LifecycleProbe();
    final firstPlugins = PluginInstaller.install(
      PluginManifest([_Module(firstProbe)]),
    );
    final nextPlugins = PluginInstaller.install(
      PluginManifest([_Module(nextProbe)]),
    );
    final fixture = _Fixture();
    final runtime = _runtime(fixture.dependencies(plugins: firstPlugins));
    try {
      await runtime.start(runtime.controller);
      final first = runtime.controller;
      expect(
        runtime.replace(fixture.dependencies(plugins: nextPlugins)),
        isTrue,
      );
      await runtime.start(runtime.controller);
      expect(runtime.controller.instanceStore, same(first.instanceStore));
      expect(runtime.controller.api.lifecycle, same(first.api.lifecycle));
      expect(fixture.api.closeCalls, 0);
      expect(firstProbe.closes, 0);
      expect(nextProbe.phases, [
        PluginStartupPhase.bootstrap,
        PluginStartupPhase.appReady,
      ]);
      runtime.dispose();
      runtime.dispose();
      await _turn();
      expect(fixture.api.closeCalls, 1);
      expect(firstProbe.closes, 0);
      expect(nextProbe.closes, 0);
    } finally {
      runtime.dispose();
      await firstPlugins.close();
      await nextPlugins.close();
    }
  });

  test(
    'retained plugins start phases once across shell replacements',
    () async {
      final probe = _LifecycleProbe();
      final manifest = PluginManifest([_Module(probe)]);
      final fixture = _Fixture();
      final runtime = _runtime(fixture.dependencies(manifest: manifest));
      try {
        await runtime.start(runtime.controller);
        runtime.replace(
          fixture.dependencies(store: FakeInstanceStore(), manifest: manifest),
        );
        await runtime.start(runtime.controller);
        expect(probe.phases, [
          PluginStartupPhase.bootstrap,
          PluginStartupPhase.appReady,
        ]);
        expect(probe.closes, 0);
        expect(fixture.api.closeCalls, 0);
      } finally {
        runtime.dispose();
        await _turn();
      }
    },
  );

  test('bootstrap failure still loads the shell', () async {
    final probe = _LifecycleProbe(failBootstrap: true);
    final fixture = _Fixture();
    final runtime = _runtime(
      fixture.dependencies(manifest: PluginManifest([_Module(probe)])),
    );
    try {
      await runtime.start(runtime.controller);
      expect(runtime.controller.loadStatus, InstanceLoadStatus.ready);
      expect(probe.phases, [PluginStartupPhase.bootstrap]);
    } finally {
      runtime.dispose();
      await _turn();
    }
    expect(fixture.api.closeCalls, 1);
  });

  test('the app lifecycle starts and ends active use', () async {
    final runtime = _runtime(_Fixture().dependencies());
    addTearDown(runtime.dispose);

    expect(runtime.activeUse.isActive, isTrue);
    runtime.observeAppState('paused', foreground: false);
    expect(runtime.activeUse.isActive, isFalse);
    runtime.observeAppState('resumed', foreground: true);
    expect(runtime.activeUse.isActive, isTrue);
  });

  test(
    'launch and resume publish the badge and compare the push token',
    () async {
      SharedPreferences.setMockInitialValues({});
      final signedIn = instance('one.example').copyWith(
        user: const DiscourseUser(id: 1, username: 'reader'),
        notificationTotals: const NotificationTotals(unreadNotifications: 3),
      );
      final fixture = _Fixture(
        api: FakeDiscourseApi(
          user: signedIn.user,
          totals: const NotificationTotals(unreadNotifications: 3),
        ),
      );
      final authenticator = FakeAuthenticator.signedIn([
        signedIn,
      ], site: fixture.api);
      final badge = _RecordingBadge();
      final runtime = _runtime(
        fixture.dependencies(
          store: FakeInstanceStore([signedIn]),
          authenticator: authenticator,
          appBadge: badge,
        ),
      );
      addTearDown(runtime.dispose);
      await runtime.start(runtime.controller);
      await pumpEventQueue();
      expect(badge.counts, [3]);
      expect(runtime.controller.pushRegistrations.prompts, isEmpty);

      authenticator.currentPush = const PushRegistration(
        clientId: 'granted-later',
        pushUrl: 'https://push.example/',
      );
      runtime.observeAppState('paused', foreground: false);
      runtime.observeAppState('resumed', foreground: true);
      await pumpEventQueue();

      expect(badge.counts, [3, 3]);
      expect(
        runtime.controller.pushRegistrations.prompts.single.siteUrl,
        signedIn.url,
      );
    },
  );

  test(
    'concurrent and repeated starts publish initial plugin state once',
    () async {
      final gate = Completer<void>();
      final probe = _LifecycleProbe(bootstrap: gate.future);
      final runtime = _runtime(
        _Fixture().dependencies(manifest: PluginManifest([_Module(probe)])),
      );
      addTearDown(runtime.dispose);
      final first = runtime.start(runtime.controller);
      await probe.bootstrapStarted.future;
      final second = runtime.start(runtime.controller);
      gate.complete();
      await Future.wait([first, second]);
      await runtime.start(runtime.controller);

      expect(probe.states, [('resumed', true)]);
      expect(probe.phases, [
        PluginStartupPhase.bootstrap,
        PluginStartupPhase.appReady,
      ]);
    },
  );

  test('pending bootstrap observes the latest foreground state', () async {
    final gate = Completer<void>();
    final probe = _LifecycleProbe(bootstrap: gate.future);
    final fixture = _Fixture();
    final runtime = _runtime(
      fixture.dependencies(manifest: PluginManifest([_Module(probe)])),
    );
    final starting = runtime.start(runtime.controller);
    try {
      await probe.bootstrapStarted.future;
      runtime.observeAppState('paused', foreground: false);
      gate.complete();
      await starting;
      expect(runtime.controller.loadStatus, InstanceLoadStatus.ready);
      expect(probe.states, isNotEmpty);
      expect(probe.states.every((state) => state == ('paused', false)), isTrue);
      expect(probe.flushes, 1);
      expect(probe.phases.last, PluginStartupPhase.appReady);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await starting;
      runtime.dispose();
      await _turn();
    }
  });

  test(
    'a stale load cannot take notification delivery from its successor',
    () async {
      final oldStore = _GatedStore();
      final connected = instance(
        'one.example',
      ).copyWith(user: const DiscourseUser(id: 1, username: 'reader'));
      final opened = <int>[];
      var session = 0;
      final module = _Module(
        _LifecycleProbe(),
        session: () {
          final identity = ++session;
          return PluginSessionContribution(
            lifecycle: _SessionProbe(),
            capabilities: [
              _LinkHandler((_) async {
                opened.add(identity);
                return true;
              }),
            ],
          );
        },
      );
      final manifest = PluginManifest([module]);
      final fixture = _Fixture();
      final auth = FakeAuthenticator.signedIn([connected], site: fixture.api);
      final runtime = _runtime(
        fixture.dependencies(
          store: oldStore,
          authenticator: auth,
          manifest: manifest,
        ),
      );
      final urls = StreamController<String>(sync: true);
      runtime.listenNotificationOpens(urls.stream);
      final oldController = runtime.controller;
      final starting = runtime.start(oldController);
      try {
        await oldStore.started.future;
        urls.add('https://one.example/t/queued/42');
        runtime.replace(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: auth,
            manifest: manifest,
          ),
        );
        await runtime.start(runtime.controller);
        await _turn();
        expect(opened, [2]);
        oldStore.result.complete([connected]);
        await starting;
        urls.add('https://one.example/t/after-old-load/43');
        await _turn();
        expect(opened, [2, 2]);
      } finally {
        if (!oldStore.result.isCompleted) oldStore.result.complete([]);
        await starting;
        runtime.dispose();
        await urls.close();
        await _turn();
      }
    },
  );

  test('notification taps survive a failed instance load and retry', () async {
    final connected = instance(
      'one.example',
    ).copyWith(user: const DiscourseUser(id: 1, username: 'reader'));
    final store = _RetryableStore([connected]);
    final opened = <String>[];
    final probe = _LifecycleProbe();
    final manifest = PluginManifest([
      _Module(
        probe,
        session: () => PluginSessionContribution(
          lifecycle: _SessionProbe(),
          capabilities: [
            _LinkHandler((url) async {
              opened.add(url);
              return true;
            }),
          ],
        ),
      ),
    ]);
    final fixture = _Fixture();
    final runtime = _runtime(
      fixture.dependencies(
        store: store,
        authenticator: FakeAuthenticator.signedIn([
          connected,
        ], site: fixture.api),
        manifest: manifest,
      ),
    );
    final urls = StreamController<String>(sync: true);
    addTearDown(() async {
      runtime.dispose();
      await urls.close();
      await _turn();
    });
    runtime.listenNotificationOpens(urls.stream);
    const first = 'https://one.example/t/cold-start/42';
    const second = 'https://one.example/t/while-failed/43';
    urls.add(first);
    await runtime.start(runtime.controller);
    expect(runtime.controller.loadStatus, InstanceLoadStatus.failed);
    expect(probe.phases, [PluginStartupPhase.bootstrap]);
    urls.add(second);
    await _turn();
    expect(opened, isEmpty);

    store.failLoad = false;
    await runtime.controller.load();
    await _turn();
    expect(runtime.controller.loadStatus, InstanceLoadStatus.ready);
    expect(opened, [first, second]);
    expect(probe.phases, [
      PluginStartupPhase.bootstrap,
      PluginStartupPhase.appReady,
    ]);
  });

  test(
    'replacement resumes notification delivery despite either old outcome',
    () async {
      for (final lateFailure in [false, true]) {
        final connected = instance(
          'one.example',
        ).copyWith(user: const DiscourseUser(id: 1, username: 'reader'));
        final pending = Completer<bool>();
        final currentDelivery = Completer<bool>();
        const first = 'https://one.example/t/pending/42';
        const second = 'https://one.example/t/queued/43';
        const third = 'https://one.example/t/new/44';
        const fourth = 'https://one.example/t/serial/45';
        final opened = <(int, String)>[];
        var session = 0;
        final module = _Module(
          _LifecycleProbe(),
          session: () {
            final identity = ++session;
            return PluginSessionContribution(
              lifecycle: _SessionProbe(),
              capabilities: [
                _LinkHandler((url) {
                  opened.add((identity, url));
                  if (identity == 1) return pending.future;
                  return url == third
                      ? currentDelivery.future
                      : Future.value(true);
                }),
              ],
            );
          },
        );
        final manifest = PluginManifest([module]);
        final fixture = _Fixture();
        final auth = FakeAuthenticator.signedIn([connected], site: fixture.api);
        final runtime = _runtime(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: auth,
            manifest: manifest,
          ),
        );
        final urls = StreamController<String>(sync: true);
        runtime.listenNotificationOpens(urls.stream);
        try {
          await runtime.start(runtime.controller);
          urls.add(first);
          await _turn();
          expect(opened, [(1, first)]);
          await runtime.start(runtime.controller);
          await _turn();
          expect(opened, [
            (1, first),
          ], reason: 'same controller keeps its delivery');
          runtime.replace(
            fixture.dependencies(
              store: FakeInstanceStore([connected]),
              authenticator: auth,
              manifest: manifest,
            ),
          );
          urls.add(second);
          await runtime.start(runtime.controller);
          await _turn();
          expect(
            pending.isCompleted,
            isFalse,
            reason: "lateFailure=$lateFailure",
          );
          expect(opened, [(1, first), (2, first), (2, second)]);
          urls.add(third);
          await _turn();
          expect(opened, [(1, first), (2, first), (2, second), (2, third)]);
          urls.add(fourth);
          if (lateFailure) {
            pending.completeError(
              StateError('late retired navigation failure'),
            );
          } else {
            pending.complete(true);
          }
          await _turn();
          expect(opened, [(1, first), (2, first), (2, second), (2, third)]);
          currentDelivery.complete(true);
          await _turn();
          expect(opened, [
            (1, first),
            (2, first),
            (2, second),
            (2, third),
            (2, fourth),
          ]);
        } finally {
          if (!pending.isCompleted) pending.complete(false);
          if (!currentDelivery.isCompleted) currentDelivery.complete(false);
          runtime.dispose();
          await urls.close();
          await _turn();
        }
      }
    },
  );

  test(
    'a matching replacement requested during retirement joins the pending target',
    () async {
      final fixture = _Fixture();
      final incoming = _Fixture();
      final runtime = _runtime(
        fixture.dependencies(
          store: FakeInstanceStore([instance('one.example')]),
        ),
      );
      final next = incoming.dependencies();
      final nested = <bool>[];
      try {
        await runtime.start(runtime.controller);
        final original = runtime.controller;
        original.lifecycle.capture('https://one.example').onRetire(() {
          nested.add(runtime.replace(next));
        });
        expect(runtime.replace(next), isTrue);
        expect(nested, [false]);
        expect(runtime.controller, isNot(same(original)));
        expect(runtime.controller.api.lifecycle, same(incoming.api));
        await _turn();
        expect(fixture.api.closeCalls, 1);
        expect(incoming.api.closeCalls, 0);
      } finally {
        runtime.dispose();
        await _turn();
      }
    },
  );

  test(
    'failed replacement retires old resources without adopting incoming dependencies',
    () async {
      final events = <String>[];
      final sessionGate = Completer<void>();
      final pluginGate = Completer<void>();
      final probe = _LifecycleProbe(
        closeGate: pluginGate.future,
        events: events,
      );
      final session = _SessionProbe(gate: sessionGate.future, events: events);
      final fixture = _Fixture(api: _ClosingApi(events));
      final runtime = _runtime(
        fixture.dependencies(
          store: FakeInstanceStore([instance('one.example')]),
          manifest: PluginManifest([
            _Module(
              probe,
              session: () => PluginSessionContribution(lifecycle: session),
            ),
          ]),
        ),
      );
      final incoming = _Fixture();
      final incomingProbe = _LifecycleProbe();
      final nestedFixture = _Fixture();
      final nestedTarget = nestedFixture.dependencies();
      final nestedResults = <bool>[];
      var incomingInstalled = 0;
      final next = incoming.dependencies(
        manifest: PluginManifest([
          _Module(incomingProbe, onRegister: () => incomingInstalled++),
        ]),
      );
      var cancellations = 0;
      final urls = StreamController<String>(
        sync: true,
        onCancel: () => cancellations++,
      );
      runtime.listenNotificationOpens(urls.stream);
      final oldController = runtime.controller;
      final oldPlugins = oldController.plugins;
      final failure = StateError('first retirement observer');
      final originalStack = StackTrace.fromString(
        'replacement-retirement-origin',
      );
      try {
        await runtime.start(oldController);
        final lease = oldController.lifecycle.capture('https://one.example');
        lease.onRetire(() {
          nestedResults.add(runtime.replace(nestedTarget));
          runtime.dispose();
          Error.throwWithStackTrace(failure, originalStack);
        });
        lease.onRetire(() => throw StateError('later retirement observer'));
        Object? caught;
        StackTrace? caughtStack;
        try {
          runtime.replace(next);
        } catch (error, stackTrace) {
          caught = error;
          caughtStack = stackTrace;
        }
        expect(caught, same(failure));
        expect(nestedResults, [false]);
        expect(nestedFixture.api.closeCalls, 0);
        expect(
          caughtStack.toString(),
          contains('replacement-retirement-origin'),
        );
        await _turn();
        expect(cancellations, 1);
        expect(runtime.controller, same(oldController));
        expect(incomingInstalled, 0);
        expect(incoming.api.closeCalls, 0);
        expect(incomingProbe.closes, 0);
        expect(events, ['session']);
        final oldStates = List.of(probe.states);
        final oldFlushes = probe.flushes;
        runtime.observeAppState('paused', foreground: false);
        await runtime.start(oldController);
        expect(runtime.replace(next), isFalse);
        runtime.dispose();
        runtime.dispose();
        await _turn();
        expect(probe.states, oldStates);
        expect(probe.flushes, oldFlushes);
        expect(incomingInstalled, 0);
        expect(fixture.api.closeCalls, 0);
        sessionGate.complete();
        await _turn();
        expect(events, ['session', 'plugin']);
        expect(fixture.api.closeCalls, 0);
        pluginGate.complete();
        await _turn();
        expect(events, ['session', 'plugin', 'api']);
        expect(fixture.api.closeCalls, 1);
        expect(probe.closes, 1);
        expect(incoming.api.closeCalls, 0);
      } finally {
        if (!sessionGate.isCompleted) sessionGate.complete();
        if (!pluginGate.isCompleted) pluginGate.complete();
        try {
          runtime.dispose();
        } catch (_) {}
        await oldPlugins.close();
        await urls.close();
        await _turn();
      }
    },
  );

  test(
    'disposal during replacement is completed by the transition owner',
    () async {
      final fixture = _Fixture();
      final incoming = _Fixture();
      final next = incoming.dependencies();
      final runtime = _runtime(
        fixture.dependencies(
          store: FakeInstanceStore([instance('one.example')]),
        ),
      );
      try {
        await runtime.start(runtime.controller);
        final oldController = runtime.controller;
        oldController.lifecycle
            .capture('https://one.example')
            .onRetire(runtime.dispose);
        expect(runtime.replace(next), isFalse);
        expect(runtime.controller, same(oldController));
        await oldController.pluginTeardown;
        await _turn();
        expect(fixture.api.closeCalls, 1);
        expect(incoming.api.closeCalls, 0);
        expect(runtime.replace(next), isFalse);
        await runtime.start(oldController);
        runtime.dispose();
        await _turn();
        expect(fixture.api.closeCalls, 1);
        expect(incoming.api.closeCalls, 0);
      } finally {
        runtime.dispose();
        await _turn();
      }
    },
  );

  test(
    'failed replacement leaves injected plugin installations with their owners',
    () async {
      final oldProbe = _LifecycleProbe();
      final incomingProbe = _LifecycleProbe();
      final oldPlugins = PluginInstaller.install(
        PluginManifest([_Module(oldProbe)]),
      );
      final incomingPlugins = PluginInstaller.install(
        PluginManifest([_Module(incomingProbe)]),
      );
      final fixture = _Fixture();
      final incoming = _Fixture();
      final runtime = _runtime(
        fixture.dependencies(
          store: FakeInstanceStore([instance('one.example')]),
          plugins: oldPlugins,
        ),
      );
      try {
        await runtime.start(runtime.controller);
        final failure = StateError('retirement failed');
        final unlisted = runtime.controller.lifecycle.capture(
          'https://unlisted.example',
        );
        final registry = runtime.controller.lifecycle;
        late final bool currentDuringRetirement;
        late final bool otherSiteCurrentDuringRetirement;
        registry.capture('https://one.example').onRetire(() {
          currentDuringRetirement = registry
              .capture('https://one.example')
              .isCurrent;
          otherSiteCurrentDuringRetirement = unlisted.isCurrent;
          throw failure;
        });
        expect(
          () =>
              runtime.replace(incoming.dependencies(plugins: incomingPlugins)),
          throwsA(same(failure)),
        );
        expect(unlisted.isCurrent, isFalse);
        expect(currentDuringRetirement, isFalse);
        expect(otherSiteCurrentDuringRetirement, isFalse);
        expect(registry.capture('https://new.example').isCurrent, isFalse);
        await runtime.controller.pluginTeardown;
        await _turn();
        expect(fixture.api.closeCalls, 1);
        expect(oldProbe.closes, 0);
        expect(incoming.api.closeCalls, 0);
        expect(incomingProbe.closes, 0);
        expect(incomingProbe.phases, isEmpty);
        runtime.dispose();
        await _turn();
        expect(fixture.api.closeCalls, 1);
      } finally {
        runtime.dispose();
        await oldPlugins.close();
        await incomingPlugins.close();
        await _turn();
      }
    },
  );

  test(
    'retirement waits for session then plugin before closing transport',
    () async {
      final events = <String>[];
      final sessionGate = Completer<void>();
      final pluginGate = Completer<void>();
      final probe = _LifecycleProbe(
        closeGate: pluginGate.future,
        events: events,
      );
      final session = _SessionProbe(gate: sessionGate.future, events: events);
      final fixture = _Fixture(api: _ClosingApi(events));
      final runtime = _runtime(
        fixture.dependencies(
          manifest: PluginManifest([
            _Module(
              probe,
              session: () => PluginSessionContribution(lifecycle: session),
            ),
          ]),
        ),
      );
      try {
        await runtime.start(runtime.controller);
        runtime.dispose();
        await _turn();
        expect(events, ['session']);
        expect(fixture.api.closeCalls, 0);
        sessionGate.complete();
        await _turn();
        expect(events, ['session', 'plugin']);
        expect(fixture.api.closeCalls, 0);
        pluginGate.complete();
        await _turn();
        expect(events, ['session', 'plugin', 'api']);
        expect(fixture.api.closeCalls, 1);
        await runtime.start(runtime.controller);
        expect(probe.phases, [
          PluginStartupPhase.bootstrap,
          PluginStartupPhase.appReady,
        ]);
      } finally {
        if (!sessionGate.isCompleted) sessionGate.complete();
        if (!pluginGate.isCompleted) pluginGate.complete();
        runtime.dispose();
        await _turn();
      }
    },
  );

  group('link open requests', () {
    String request(String target) =>
        'discourse://open?url=${Uri.encodeQueryComponent(target)}';

    final connected = instance(
      'one.example',
    ).copyWith(user: const DiscourseUser(id: 1, username: 'reader'));

    PluginManifest recording(
      List<String> opened, {
      Future<bool> Function(String url)? answer,
    }) => PluginManifest([
      _Module(
        _LifecycleProbe(),
        session: () => PluginSessionContribution(
          lifecycle: _SessionProbe(),
          capabilities: [
            _LinkHandler((url) {
              opened.add(url);
              return answer?.call(url) ?? Future.value(true);
            }),
          ],
        ),
      ),
    ]);

    test(
      'requests that launch the app wait for the forums, and the newest wins',
      () async {
        final store = _GatedStore();
        final opened = <String>[];
        final outcomes = <RequestedLinkOutcome>[];
        final fixture = _Fixture();
        final runtime = _runtime(
          fixture.dependencies(
            store: store,
            authenticator: FakeAuthenticator.signedIn([
              connected,
            ], site: fixture.api),
            manifest: recording(opened),
          ),
        );
        final requests = StreamController<String>(sync: true);
        addTearDown(() async {
          if (!store.result.isCompleted) store.result.complete([]);
          runtime.dispose();
          await requests.close();
          await _turn();
        });
        runtime.listenLinkOpens(requests.stream, present: outcomes.add);

        requests.add(request('https://one.example/t/first/41'));
        final starting = runtime.start(runtime.controller);
        await store.started.future;
        requests.add(request('https://one.example/t/second/42'));
        requests.add(request('https://one.example/t/newest/43'));
        await _turn();
        expect(opened, isEmpty);
        expect(outcomes, isEmpty);

        store.result.complete([connected]);
        await starting;
        await _turn();
        expect(opened, ['https://one.example/t/newest/43']);
        expect(outcomes, [isA<RequestedLinkOpened>()]);
      },
    );

    test(
      'a request behind a tap still resolving is delivered after it',
      () async {
        final tap = Completer<bool>();
        final opened = <String>[];
        final outcomes = <RequestedLinkOutcome>[];
        final fixture = _Fixture();
        final runtime = _runtime(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: FakeAuthenticator.signedIn([
              connected,
            ], site: fixture.api),
            manifest: recording(
              opened,
              answer: (url) =>
                  url.contains('/tapped/') ? tap.future : Future.value(true),
            ),
          ),
        );
        final taps = StreamController<String>(sync: true);
        final requests = StreamController<String>(sync: true);
        addTearDown(() async {
          if (!tap.isCompleted) tap.complete(false);
          runtime.dispose();
          await taps.close();
          await requests.close();
          await _turn();
        });
        runtime.listenNotificationOpens(taps.stream);
        runtime.listenLinkOpens(requests.stream, present: outcomes.add);
        await runtime.start(runtime.controller);

        taps.add('https://one.example/t/tapped/41');
        await _turn();
        requests.add(request('https://one.example/t/requested/42'));
        await _turn();
        expect(opened, ['https://one.example/t/tapped/41']);

        tap.complete(true);
        await _turn();
        expect(opened, [
          'https://one.example/t/tapped/41',
          'https://one.example/t/requested/42',
        ]);
        expect(outcomes, [isA<RequestedLinkOpened>()]);
      },
    );

    test(
      'every refusal is presented, and a failing presenter blocks nothing',
      () async {
        final opened = <String>[];
        final outcomes = <RequestedLinkOutcome>[];
        final fixture = _Fixture();
        final runtime = _runtime(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: FakeAuthenticator.signedIn([
              connected,
            ], site: fixture.api),
            manifest: recording(opened, answer: (_) => Future.value(false)),
          ),
        );
        final requests = StreamController<String>(sync: true);
        addTearDown(() async {
          runtime.dispose();
          await requests.close();
          await _turn();
        });
        runtime.listenLinkOpens(
          requests.stream,
          present: (outcome) {
            outcomes.add(outcome);
            if (outcome is RequestedLinkMalformed) throw StateError('toaster');
          },
        );
        await runtime.start(runtime.controller);

        requests.add('discourse://open?url=javascript%3Aalert(1)');
        await _turn();
        requests.add(request('https://unknown.example/t/phish/42'));
        await _turn();
        requests.add(request('https://one.example/admin/logs'));
        await _turn();

        expect(outcomes, [
          isA<RequestedLinkMalformed>(),
          isA<RequestedLinkUnknownSite>(),
          isA<RequestedLinkUndecodable>(),
        ]);
        expect(opened, ['https://one.example/admin/logs']);
        expect(runtime.controller.instances, [connected]);
      },
    );

    test(
      'a request still resolving when the shell is replaced is delivered again, and reported once',
      () async {
        final retired = Completer<bool>();
        final opened = <(int, String)>[];
        final outcomes = <RequestedLinkOutcome>[];
        var session = 0;
        final manifest = PluginManifest([
          _Module(
            _LifecycleProbe(),
            session: () {
              final identity = ++session;
              return PluginSessionContribution(
                lifecycle: _SessionProbe(),
                capabilities: [
                  _LinkHandler((url) {
                    opened.add((identity, url));
                    return identity == 1 ? retired.future : Future.value(true);
                  }),
                ],
              );
            },
          ),
        ]);
        final fixture = _Fixture();
        final auth = FakeAuthenticator.signedIn([connected], site: fixture.api);
        final runtime = _runtime(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: auth,
            manifest: manifest,
          ),
        );
        final requests = StreamController<String>(sync: true);
        addTearDown(() async {
          if (!retired.isCompleted) retired.complete(false);
          runtime.dispose();
          await requests.close();
          await _turn();
        });
        runtime.listenLinkOpens(requests.stream, present: outcomes.add);
        await runtime.start(runtime.controller);
        const target = 'https://one.example/t/pending/42';

        requests.add(request(target));
        await _turn();
        expect(opened, [(1, target)]);
        runtime.replace(
          fixture.dependencies(
            store: FakeInstanceStore([connected]),
            authenticator: auth,
            manifest: manifest,
          ),
        );
        await runtime.start(runtime.controller);
        await _turn();
        expect(opened, [(1, target), (2, target)]);
        expect(outcomes, [isA<RequestedLinkOpened>()]);

        retired.complete(true);
        await _turn();
        expect(outcomes, [isA<RequestedLinkOpened>()]);
      },
    );
  });
}

AppRuntime _runtime(AppRuntimeDependencies dependencies) => AppRuntime(
  dependencies: dependencies,
  foreground: true,
  lifecycleState: 'resumed',
);

Future<void> _turn() => Future<void>.delayed(Duration.zero);

final class _Fixture {
  _Fixture({FakeDiscourseApi? api}) : api = api ?? FakeDiscourseApi();

  final FakeDiscourseApi api;
  final store = FakeInstanceStore();
  final authenticator = FakeAuthenticator();
  final drafts = FakeDraftStore();
  final tabs = FakeForumTabStore();
  final trackers = FakeSiteTracker.reset();
  final updater = FakeUpdater();
  final updateStore = FakeUpdateStore();

  AppRuntimeDependencies dependencies({
    InstanceStore? store,
    FakeAuthenticator? authenticator,
    InstalledPlugins? plugins,
    PluginManifest manifest = const PluginManifest([]),
    AppBadge? appBadge,
  }) => AppRuntimeDependencies(
    appBadge: appBadge,
    store: store ?? this.store,
    api: api,
    authenticator: authenticator ?? this.authenticator,
    drafts: drafts,
    forumTabs: tabs,
    trackers: trackers,
    updater: updater,
    updateStore: updateStore,
    plugins: plugins,
    pluginManifest: manifest,
  );
}

final class _RecordingBadge implements AppBadge {
  final counts = <int>[];

  @override
  Future<void> setCount(int count) async => counts.add(count);
}

final class _Module implements PluginModule {
  const _Module(this.lifecycle, {this.session, this.onRegister});

  final PluginAppLifecycle lifecycle;
  final PluginSessionContribution Function()? session;
  final void Function()? onRegister;

  @override
  PluginDescriptor get descriptor =>
      const PluginDescriptor(id: PluginId('runtime-probe'));

  @override
  void register(PluginRegistrar registrar) {
    onRegister?.call();
    registrar.addAppLifecycle(lifecycle);
    final build = session;
    if (build != null) registrar.addSession((_, _) => build());
  }
}

final class _LifecycleProbe extends PluginAppLifecycle {
  _LifecycleProbe({
    this.bootstrap,
    this.failBootstrap = false,
    this.closeGate,
    this.events,
  });

  final Future<void>? bootstrap;
  final bool failBootstrap;
  final Future<void>? closeGate;
  final List<String>? events;
  final bootstrapStarted = Completer<void>();
  final phases = <PluginStartupPhase>[];
  final states = <(String, bool)>[];
  int closes = 0;
  int flushes = 0;

  @override
  Future<void> startPhase(
    PluginStartupPhase phase,
    PluginHostBindings bindings,
  ) async {
    phases.add(phase);
    if (phase == PluginStartupPhase.bootstrap) {
      bootstrapStarted.complete();
      if (failBootstrap) throw StateError('bootstrap refused');
      await bootstrap;
    }
  }

  @override
  void observeAppState(String state, {required bool foreground}) {
    states.add((state, foreground));
  }

  @override
  void flush() => flushes++;

  @override
  Future<void> close() async {
    closes++;
    events?.add('plugin');
    await closeGate;
  }
}

final class _RetryableStore extends FakeInstanceStore {
  _RetryableStore(super.initial);

  bool failLoad = true;

  @override
  Future<List<DiscourseInstance>> load() async {
    if (failLoad) throw StateError('instance store unavailable');
    return super.load();
  }
}

final class _GatedStore extends FakeInstanceStore {
  final result = Completer<List<DiscourseInstance>>();
  final started = Completer<void>();

  @override
  Future<List<DiscourseInstance>> load() {
    started.complete();
    return result.future;
  }
}

final class _SessionProbe extends PluginSessionLifecycle {
  _SessionProbe({this.gate, this.events});

  final Future<void>? gate;
  final List<String>? events;

  @override
  Future<void> close() async {
    events?.add('session');
    await gate;
  }
}

final class _ClosingApi extends FakeDiscourseApi {
  _ClosingApi(this.events);

  final List<String> events;

  @override
  void close() {
    events.add('api');
    super.close();
  }
}

final class _LinkHandler implements PluginLinkHandler {
  const _LinkHandler(this.open);

  final Future<bool> Function(String) open;

  @override
  Future<bool> openPluginUrl(
    String url, {
    PluginLinkOrigin origin = PluginLinkOrigin.direct,
    void Function()? onNavigated,
  }) => open(url);
}
