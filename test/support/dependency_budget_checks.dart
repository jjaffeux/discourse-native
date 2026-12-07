import 'package:flutter_test/flutter_test.dart';

import '../../tool/architecture_graph.dart';

void testDependencyBudgets(Map<String, (int, int)> budgets) {
  test('libraries stay within their dependency budgets', () {
    final graph = LibraryGraph.load();
    final violations = <String>[];
    for (final MapEntry(key: path, value: (libraries, widgets))
        in budgets.entries) {
      if (!graph.edges.containsKey(path)) {
        violations.add('$path is missing from the dependency graph');
        continue;
      }

      final libraryCount = graph.closureOf(path).length;
      final widgetCount = graph.widgetLibrariesReachedBy(path).length;
      if (libraryCount > libraries) {
        violations.add(
          '$path reaches $libraryCount libraries, limit $libraries',
        );
      }
      if (widgetCount > widgets) {
        violations.add(
          '$path reaches $widgetCount widget libraries, limit $widgets',
        );
      }
    }

    expect(violations, isEmpty);
  });
}
