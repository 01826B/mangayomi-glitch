import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final class _TemporaryDirectory extends IOOverrides {
  _TemporaryDirectory(this.root);
  final Directory root;
  @override
  Directory getSystemTempDirectory() => root;
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final previous = IOOverrides.current;
  if (previous != null) {
    throw StateError('HTTP test bootstrap already has IOOverrides');
  }
  final root = await Directory.systemTemp.createTemp('http-test-');
  IOOverrides.global = _TemporaryDirectory(root);
  tearDownAll(() async {
    try {
      await root.delete(recursive: true);
    } finally {
      IOOverrides.global = previous;
    }
  });
  await testMain();
}
