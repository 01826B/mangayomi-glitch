import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

void main() {
  test(
    'queued sync settings cannot restore stale values after disabling',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
      final directory = Directory.systemTemp.createTempSync('sync_preferences');
      app.isar = await Isar.open([
        SyncPreferenceSchema,
      ], directory: directory.path);
      final container = ProviderContainer();
      addTearDown(() async {
        container.dispose();
        await app.isar.close(deleteFromDisk: true);
        directory.deleteSync(recursive: true);
      });
      app.isar.writeTxnSync(
        () => app.isar.syncPreferences.putSync(
          SyncPreference(
            syncId: 1,
            syncOn: true,
            autoSyncFrequency: 300,
            authToken: 'test',
          ),
        ),
      );
      final provider = synchingProvider(syncId: 1);
      final notifier = container.read(provider.notifier);
      final gate = Completer<void>();
      final held = dbWriteQueue.run(() => gate.future);
      final off = notifier.setSyncOn(false);
      container.read(provider);
      final frequency = container
          .read(provider.notifier)
          .setAutoSyncFrequency(0);
      final since = notifier.setSince(42);
      final lastSync = notifier.setLastSync(84);
      gate.complete();
      await Future.wait([held, off, frequency, since, lastSync]);
      final saved = app.isar.syncPreferences.getSync(1)!;
      expect(saved.syncOn, false);
      expect(saved.autoSyncFrequency, 0);
      expect(saved.authToken, 'test');
      expect(saved.since, 42);
      expect(saved.lastSync, 84);
      expect(container.read(provider).syncOn, false);
      final completionGate = Completer<void>();
      final completionHeld = dbWriteQueue.run(() => completionGate.future);
      final logout = notifier.logout();
      final completed = notifier.setSynced(since: 126, lastSync: 168);
      expect(app.isar.syncPreferences.getSync(1)!.since, 42);
      completionGate.complete();
      await Future.wait([completionHeld, logout, completed]);
      final synced = app.isar.syncPreferences.getSync(1)!;
      expect(synced.authToken, isNull);
      expect(synced.since, 126);
      expect(synced.lastSync, 168);
      expect(synced.syncOn, false);
      expect(synced.autoSyncFrequency, 0);
      expect(container.read(provider).since, 126);
      await notifier.setSyncOn(true);
      await notifier.setSyncOn(false);
      expect(container.read(provider).authToken, isNull);
      expect(container.read(provider).syncOn, false);
    },
  );
}
