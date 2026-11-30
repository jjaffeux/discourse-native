import 'package:discourse_native/src/plugin_api/core_plugin_host.dart';
import 'package:discourse_native/src/plugin_api/plugin_runtime.dart';
import 'package:discourse_native/src/plugin_api/site_plugin_api.dart';
import 'package:discourse_native/src/shell/shell_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _owner = PluginId('counter-owner');
const _counter = PluginNotificationCounter(
  id: PluginNotificationCounterId(owner: _owner, name: 'alerts'),
  wireName: 'owner_alerts',
);

const _foreignCounter = PluginNotificationCounter(
  id: PluginNotificationCounterId(owner: PluginId('other'), name: 'alerts'),
  wireName: 'other_alerts',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registered counters update their site total', () {
    final (:host, :shell) = _fixture();

    expect(
      () => host.updateNotificationCounter(
        'https://example.com',
        const PluginNotificationCounterId(owner: _owner, name: 'unregistered'),
        (current) => current + 1,
      ),
      throwsA(isA<PluginInstallationException>()),
    );

    host.updateNotificationCounter(
      'https://example.com',
      _counter.id,
      (current) => current + 3,
    );

    expect(
      shell.accountActivity
          .totalsFor('https://example.com')
          ?.pluginCounter(_counter.id),
      3,
    );
  });

  test('account events reject counter IDs owned by another plugin', () {
    final host = _fixture().host;

    expect(
      () => host.updateNotificationCounter(
        'https://example.com',
        const PluginNotificationCounterId(
          owner: PluginId('other'),
          name: 'alerts',
        ),
        (current) => current + 1,
      ),
      throwsA(isA<PluginInstallationException>()),
    );
  });
}

({PluginAccountEventsHost host, ShellController shell}) _fixture() {
  PluginAccountEventsHost? accountEvents;
  final installed = PluginInstaller.install(
    PluginManifest([
      _CounterModule(_counter, (host) => accountEvents = host),
      const _CounterModule(_foreignCounter),
    ]),
  );
  final shell = ShellController(
    instanceStore: FakeInstanceStore(),
    api: FakeDiscourseApi(),
    authenticator: FakeAuthenticator(),
    drafts: FakeDraftStore(),
    trackers: FakeSiteTracker.reset(),
    plugins: installed,
  );
  addTearDown(shell.dispose);
  addTearDown(installed.close);

  shell.pluginSession;
  return (host: accountEvents!, shell: shell);
}

final class _CounterModule implements PluginModule {
  const _CounterModule(this.counter, [this.capture]);

  final PluginNotificationCounter counter;

  final void Function(PluginAccountEventsHost host)? capture;

  @override
  PluginDescriptor get descriptor => PluginDescriptor(id: counter.id.owner);

  @override
  void register(PluginRegistrar registrar) {
    registrar.addCapability(_CounterCapability(counter));
    final capture = this.capture;
    if (capture == null) return;
    registrar.addSession((bindings, _) {
      capture(bindings.require(corePluginAccountEventsPort));
      return PluginSessionContribution(lifecycle: _CounterLifecycle());
    }, requires: const [corePluginAccountEventsPort]);
  }
}

final class _CounterCapability
    implements SitePlugin, NotificationCounterPlugin {
  const _CounterCapability(this.counter);

  final PluginNotificationCounter counter;

  @override
  String get name => counter.id.owner.value;

  @override
  List<PluginNotificationCounter> get notificationCounters => [counter];
}

final class _CounterLifecycle extends PluginSessionLifecycle {}
