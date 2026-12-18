import 'dart:async';

import 'package:discourse_native/src/app_bootstrap.dart';
import 'package:discourse_native/src/foundation/error_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup admits one launch even when reentered by a host callback', () {
    final host = _BootstrapHost();
    final bootstrap = AppBootstrap(host: host);
    var reentered = false;
    host.onStage = (stage) {
      if (stage == 'plugins' && !reentered) {
        reentered = true;
        bootstrap.start();
      }
    };
    bootstrap.start();
    bootstrap.start();
    expect(host.calls, [
      'errors',
      'binding',
      'preferences',
      'preload',
      'plugins',
      'launch',
    ]);
    expect(host.schedules, 1);
  });

  test('a fatal startup attempt cannot repeat partial initialization', () {
    final host = _BootstrapHost(failAt: 'plugins');
    final bootstrap = AppBootstrap(host: host);
    Object? first;
    StackTrace? firstStack;
    try {
      bootstrap.start();
    } catch (error, stack) {
      first = error;
      firstStack = stack;
    }
    Object? second;
    StackTrace? secondStack;
    try {
      bootstrap.start();
    } catch (error, stack) {
      second = error;
      secondStack = stack;
    }
    expect(first, same(host.failure));
    expect(second, same(first));
    expect(secondStack.toString(), firstStack.toString());
    expect(host.calls, [
      'errors',
      'binding',
      'preferences',
      'preload',
      'plugins',
    ]);
    expect(host.schedules, 0);
  });

  test('launches before optional startup operations', () async {
    final host = _BootstrapHost();

    AppBootstrap(host: host).start();

    expect(host.calls, [
      'errors',
      'binding',
      'preferences',
      'preload',
      'plugins',
      'launch',
    ]);
    expect(host.deferred, isNotNull);

    await host.deferred!();
    expect(host.calls.skip(6), ['timezone', 'cache', 'directories']);
  });

  test('bootstrap contains optional failures after launch', () async {
    for (final stage in ['timezone', 'cache', 'directories']) {
      final host = _BootstrapHost(failAt: stage);
      AppBootstrap(host: host).start();

      await expectLater(host.deferred!(), completes, reason: stage);
      expect(
        host.calls,
        containsAllInOrder(['launch', 'timezone', 'cache', 'directories']),
        reason: stage,
      );
    }
  });

  test('bootstrap propagates fatal failures from every startup stage', () {
    for (final stage in [
      'errors',
      'binding',
      'preferences',
      'preload',
      'plugins',
      'launch',
    ]) {
      final host = _BootstrapHost(failAt: stage);

      expect(
        () => AppBootstrap(host: host).start(),
        throwsA(same(host.failure)),
        reason: stage,
      );

      expect(host.deferred, isNull);
    }
  });

  test('records an uncaught asynchronous error and still reports it, '
      'with no binding', () async {
    final log = ErrorLog();
    final host = _BootstrapHost();
    final failure = StateError('late failure');
    host.onStage = (stage) {
      if (stage == 'launch') unawaited(Future<void>.error(failure));
    };
    final reported = <Object>[];

    runZonedGuarded(
      () => AppBootstrap(host: host, errorLog: log).start(),
      (error, _) => reported.add(error),
    );
    await pumpEventQueue();

    expect(BindingBase.debugBindingType(), isNull);
    expect(reported, [same(failure)]);
    expect(log.entries.single.source, ErrorSource.zone);
    expect(log.entries.single.type, 'StateError');
    expect(host.calls, contains('launch'));
  });

  test('records a fatal startup failure once and still propagates it', () {
    final log = ErrorLog();
    final host = _BootstrapHost(failAt: 'plugins');
    final bootstrap = AppBootstrap(host: host, errorLog: log);

    expect(bootstrap.start, throwsA(same(host.failure)));
    expect(bootstrap.start, throwsA(same(host.failure)));

    expect(log.entries.single.source, ErrorSource.startup);
    expect(log.entries.single.count, 1);
  });

  test('records a contained optional startup failure', () async {
    final log = ErrorLog();
    final host = _BootstrapHost(failAt: 'cache');
    AppBootstrap(host: host, errorLog: log).start();

    await host.deferred!();

    expect(log.entries.single.source, ErrorSource.startup);
    expect(log.entries.single.message, contains('startup failed'));
  });

  test(
    'initializes reporting once in the launch zone before installing local handlers',
    () async {
      final reporter = _Reporter();
      final host = _BootstrapHost(failAt: 'cache');
      final zones = <Zone>[];
      host.onStage = (_) => zones.add(Zone.current);
      final bootstrap = AppBootstrap(host: host, reporter: reporter);

      bootstrap.start();
      bootstrap.start();
      expect(host.calls, isEmpty);
      await pumpEventQueue();

      expect(reporter.initializations, 1);
      expect(zones, everyElement(same(reporter.zone)));
      expect(host.schedules, 1);
      await host.deferred!();
      expect(reporter.errors, [same(host.failure)]);
    },
  );

  test(
    'a reporting failure cannot prevent launch or break deferred work',
    () async {
      final log = ErrorLog();
      final host = _BootstrapHost(failAt: 'timezone');
      AppBootstrap(
        host: host,
        reporter: _Reporter(fail: true),
        errorLog: log,
      ).start();
      await pumpEventQueue();

      expect(host.calls, contains('launch'));
      await expectLater(host.deferred!(), completes);
      expect(log.entries.map((entry) => entry.message), [
        contains('initialization failed'),
        contains('startup failed'),
        contains('report failed'),
      ]);
    },
  );

  test(
    'with reporting a fatal startup failure reaches the parent once',
    () async {
      final host = _BootstrapHost(failAt: 'plugins');
      final reporter = _Reporter();
      final log = ErrorLog();
      final errors = <Object>[];
      final bootstrap = AppBootstrap(
        host: host,
        reporter: reporter,
        errorLog: log,
      );
      runZonedGuarded(bootstrap.start, (error, _) => errors.add(error));
      await pumpEventQueue();

      expect(errors, [same(host.failure)]);
      expect(log.entries.single.source, ErrorSource.startup);
      expect(reporter.errors, isEmpty);
      expect(bootstrap.start, throwsA(same(host.failure)));
    },
  );
}

final class _Reporter implements AppErrorReporter {
  _Reporter({this.fail = false});

  final bool fail;
  final errors = <Object>[];
  int initializations = 0;
  Zone? zone;

  @override
  Future<void> initialize() async {
    initializations++;
    zone = Zone.current;
    if (fail) throw StateError('initialization failed');
  }

  @override
  Future<void> reportDeferredError(Object error, StackTrace stack) async {
    errors.add(error);
    if (fail) throw StateError('report failed');
  }
}

final class _BootstrapHost implements AppBootstrapHost {
  _BootstrapHost({this.failAt});

  final String? failAt;
  final failure = StateError('startup failed');
  final calls = <String>[];
  void Function(String)? onStage;
  int schedules = 0;
  Future<void> Function()? deferred;

  void _call(String stage) {
    calls.add(stage);
    onStage?.call(stage);
    if (failAt == stage) throw failure;
  }

  @override
  void installErrorCapture(ErrorLog log) => _call('errors');

  @override
  void ensureFlutterInitialized() => _call('binding');

  @override
  void installPreferencesStore() => _call('preferences');

  @override
  void preloadLocalState() => _call('preload');

  @override
  void initializePlugins() => _call('plugins');

  @override
  void launchApplication() => _call('launch');

  @override
  void scheduleAfterFirstFrame(Future<void> Function() work) {
    schedules++;
    deferred = work;
  }

  @override
  Future<void> initializeTimezoneEnvironment() async => _call('timezone');

  @override
  Future<void> initializePersistentMediaCache() async => _call('cache');

  @override
  Future<void> restrictApplicationDirectories() async => _call('directories');
}
