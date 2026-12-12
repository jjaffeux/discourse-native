/// Median microseconds per operation, with validation outside the timed loop.
double measureFeedPath<T extends Object>(
  int iterations,
  T Function(int) run,
  bool Function(int, T) validate,
) {
  final results = List<T?>.filled(iterations, null);
  final samples = <double>[];
  for (var batch = 0; batch < 10; batch++) {
    final stopwatch = Stopwatch()..start();
    for (var i = 0; i < iterations; i++) {
      results[i] = run(i);
    }
    stopwatch.stop();
    for (var i = 0; i < iterations; i++) {
      if (!validate(i, results[i]!)) throw StateError('Incorrect result');
    }
    if (batch >= 3) {
      samples.add(stopwatch.elapsedMicroseconds / iterations);
    }
  }
  samples.sort();
  return samples[samples.length ~/ 2];
}
