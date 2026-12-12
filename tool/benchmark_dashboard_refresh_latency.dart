import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'dashboard_benchmark.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final times = <int>[];
  for (var i = 0; i < 7; i++) {
    final sample = await measureDashboardRefresh(warm: true);
    if (i >= 2) times.add(sample);
  }
  times.sort();
  stdout.writeln(jsonEncode({'refresh_warm_dashboard': times[2]}));
  exit(0);
}
