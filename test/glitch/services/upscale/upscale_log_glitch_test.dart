import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_log_glitch.dart';

void main() {
  late Directory directory;
  late UpscaleLogStoreGlitch store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('upscale-log-test-');
    store = UpscaleLogStoreGlitch(directory: () async => directory);
    await store.load();
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('starts disabled and writes nothing by default', () async {
    expect(store.enabled, isFalse);
    expect(store.entries, isEmpty);

    await store.record(
      UpscaleLogEntryGlitch(
        time: DateTime.utc(2025, 2, 3, 4, 5),
        mode: 1,
        backend: 'native',
        elapsed: const Duration(milliseconds: 125),
      ),
    );

    expect(store.entries, isEmpty);
    expect(await directory.list().toList(), isEmpty);
  });

  test(
    'persists success and failure entries with time and newest-first order',
    () async {
      await store.setEnabled(true);
      final earlier = UpscaleLogEntryGlitch(
        time: DateTime.utc(2025, 2, 3, 4, 5),
        mode: 2,
        backend: 'native',
        elapsed: const Duration(milliseconds: 125),
      );
      final later = UpscaleLogEntryGlitch(
        time: DateTime.utc(2025, 2, 3, 4, 6),
        mode: 3,
        backend: 'assistant',
        elapsed: const Duration(seconds: 2, milliseconds: 50),
        failure: 'remote',
      );

      await store.record(earlier);
      await store.record(later);

      expect(store.entries, [later, earlier]);
      final reloaded = UpscaleLogStoreGlitch(directory: () async => directory);
      await reloaded.load();

      expect(reloaded.enabled, isTrue);
      expect(reloaded.entries.map((entry) => entry.toJson()), [
        later.toJson(),
        earlier.toJson(),
      ]);
      expect(reloaded.entries.first.time, later.time);
      expect(reloaded.entries.last.time, earlier.time);
      expect(reloaded.entries.first.failure, 'remote');
      expect(reloaded.entries.last.failure, isNull);
      expect(reloaded.entries.first.elapsed, later.elapsed);
    },
  );

  test(
    'disabling stops new entries and clear persists while disabled',
    () async {
      await store.setEnabled(true);
      await store.record(
        UpscaleLogEntryGlitch(
          time: DateTime.utc(2025, 2, 3, 4, 5),
          mode: 1,
          backend: 'test',
          elapsed: const Duration(milliseconds: 10),
        ),
      );
      await store.setEnabled(false);

      await store.record(
        UpscaleLogEntryGlitch(
          time: DateTime.utc(2025, 2, 3, 4, 6),
          mode: 2,
          backend: 'test',
          elapsed: const Duration(milliseconds: 20),
        ),
      );
      expect(store.entries, hasLength(1));

      await store.clear();
      final reloaded = UpscaleLogStoreGlitch(directory: () async => directory);
      await reloaded.load();

      expect(reloaded.enabled, isFalse);
      expect(reloaded.entries, isEmpty);
    },
  );

  test('clearing and toggling invalidate in-flight executions', () async {
    await store.setEnabled(true);
    final beforeClear = (await store.beginExecution())!;
    await store.clear();
    final beforeToggle = (await store.beginExecution())!;
    await store.setEnabled(false);
    await store.setEnabled(true);
    final entry = UpscaleLogEntryGlitch(
      time: DateTime.utc(2026, 2, 3),
      mode: 1,
      backend: 'native',
      elapsed: const Duration(milliseconds: 10),
    );

    await store.record(entry, generation: beforeClear);
    await store.record(entry, generation: beforeToggle);
    expect(store.entries, isEmpty);

    await store.record(entry, generation: await store.beginExecution());
    expect(store.entries, [entry]);
  });
}
