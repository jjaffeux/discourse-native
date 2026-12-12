import 'dart:math' as math;

import 'package:vm_service/vm_service.dart' as vm;

Map<String, Object> frameSummary(Iterable<Duration> durations) {
  final values = [for (final d in durations) d.inMicroseconds / 1000]..sort();
  double at(double q) =>
      values[math.min(values.length - 1, (values.length * q).floor())];
  return {
    'meanMs': values.reduce((a, b) => a + b) / values.length,
    'p50Ms': at(.5),
    'p90Ms': at(.9),
    'p99Ms': at(.99),
    'maxMs': values.last,
    'over8ms': values.where((v) => v > 8.333).length,
    'over16ms': values.where((v) => v > 16.667).length,
  };
}

/// Folds each sample's stack, root first, into collapsed-stack lines. With
/// [frames], keeps only samples taken while one of them was being built,
/// under a root naming that frame and its build time.
String foldedStacks(
  vm.CpuSamples samples, {
  List<({int start, int end})>? frames,
}) {
  final functions = samples.functions ?? const <vm.ProfileFunction>[];
  final names = [for (final f in functions) _functionName(f)];
  final counts = <String, int>{};
  for (final sample in samples.samples ?? const <vm.CpuSample>[]) {
    final stack = sample.stack;
    if (stack == null || stack.isEmpty) continue;
    String? root;
    if (frames != null) {
      final at = sample.timestamp ?? 0;
      final index = frames.indexWhere((f) => f.start <= at && at <= f.end);
      if (index < 0) continue;
      final frame = frames[index];
      final ms = ((frame.end - frame.start) / 1000).toStringAsFixed(1);
      root = 'frame_${index.toString().padLeft(3, '0')}_${ms}ms';
    }
    final key = [
      ?root,
      for (final index in stack.reversed)
        index < names.length ? names[index] : '?',
    ].join(';');
    counts.update(key, (n) => n + 1, ifAbsent: () => 1);
  }
  return [
    for (final MapEntry(:key, :value) in counts.entries) '$key $value',
  ].join('\n');
}

String _functionName(vm.ProfileFunction profile) {
  final name = switch (profile.function) {
    vm.FuncRef(:final name, owner: vm.ClassRef(name: final owner)) ||
    vm.FuncRef(
      :final name,
      owner: vm.FuncRef(name: final owner),
    ) => '$owner.$name',
    vm.FuncRef(:final name) => '$name',
    vm.NativeFunction(:final name) => '$name',
    _ => profile.kind ?? '?',
  };
  final library = profileLibrary(profile.resolvedUrl ?? '');
  return '${name.replaceAll(';', ':').replaceAll(' ', '_')} [$library]';
}

final _packageLibrary = RegExp(
  r'/(?:pub\.dev/([a-z0-9_]+)-[^/]+|packages/([a-z0-9_]+))/lib/',
);

String profileLibrary(String url) {
  if (url.startsWith('dart:') ||
      url.startsWith('org-dartlang-sdk:') ||
      url.contains('/sdk/lib/')) {
    return 'dart';
  }
  if (url.startsWith('package:')) return url.substring(8).split('/').first;
  if (_packageLibrary.firstMatch(url) case final match?) {
    return match[1] ?? match[2]!;
  }
  return url.contains('/lib/') ? 'app' : 'Native';
}
