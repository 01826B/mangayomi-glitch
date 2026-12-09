import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/glitch/models/live_sync_record_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/interval_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/runtime_glitch.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/crash_report.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Isar db;
  final paths = <String>[];

  setUp(() async {
    paths.clear();
    root = Directory.systemTemp.createTempSync('live_replace_errors');
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    db = await Isar.open(
      [
        LiveSyncRecordGlitchSchema,
        MangaSchema,
        ChapterSchema,
        SourceSchema,
        SettingsSchema,
        CategorySchema,
        HistorySchema,
      ],
      directory: root.path,
      name: 'replace_errors',
    );
    app.isar = db;
    db.writeTxnSync(() => db.settings.putSync(Settings()));
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await db.close(deleteFromDisk: true);
    root.deleteSync(recursive: true);
  });

  Future<LiveSyncRuntimeGlitch> runtime({
    required String intervalJson,
    required String supportPath,
  }) async {
    File('${root.path}/interval.json').writeAsStringSync(intervalJson);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => supportPath,
        );
    final now = DateTime.now();
    final session = {
      'account_id': 'A',
      'device_id': 'device-A',
      'email': 'A@example.com',
      'access_token': 'access-A',
      'refresh_token': 'refresh-A',
      'access_expires': now.add(const Duration(days: 1)).toIso8601String(),
      'refresh_expires': now.add(const Duration(days: 90)).toIso8601String(),
    };
    final api = LiveSyncApiGlitch(
      MockClient((request) async {
        final path = request.url.path.split('/').last;
        paths.add(path);
        if (path == 'info') {
          return http.Response(
            jsonEncode({
              'protocol': 3,
              'sync_ready': true,
              'capabilities': ['accounts', 'sync_v3', 'library_replace'],
            }),
            200,
          );
        }
        return http.Response('{"error":"unavailable"}', 503);
      }),
    );
    final container = ProviderContainer(
      overrides: [
        liveSyncIntervalFileProviderGlitch.overrideWith(
          (_) async => File('${root.path}/interval.json'),
        ),
        liveSyncStoreProviderGlitch.overrideWithValue(
          LiveSyncStoreGlitch(
            read: () async => jsonEncode({
              'server': 'https://sync.example',
              'session': session,
            }),
            write: (_) async {},
            readMode: () async => false,
            writeMode: (_) async {},
          ),
        ),
        liveSyncApiProviderGlitch.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    await container.read(liveSyncAccountProviderGlitch.notifier).ready;
    try {
      await container.read(liveSyncIntervalProviderGlitch.future);
    } catch (_) {}
    final runtime = container.read(liveSyncRuntimeProviderGlitch.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return runtime;
  }

  Future<LiveSyncStatusGlitch> settled(LiveSyncRuntimeGlitch runtime) async {
    for (var i = 0; i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final state = runtime.state;
      if (!state.busy && !runtime.initializing) return state;
    }
    fail('did not settle');
  }

  test(
    'unreadable settings keep settings_unavailable on both start paths',
    () async {
      final r = await runtime(intervalJson: 'not json', supportPath: root.path);
      await r.adoptLocal();
      expect((await settled(r)).error, 'settings_unavailable');
      await r.start(replace: false, preferLocal: false);
      expect((await settled(r)).error, 'settings_unavailable');
      expect(paths, isNot(contains('replace-library')));
      expect(paths, isNot(contains('snapshot')));
    },
  );

  test(
    'a failure while preparing the replacement stays visible and is logged',
    () async {
      final blocker = File('${root.path}/blocker')..writeAsStringSync('');
      final r = await runtime(
        intervalJson: '{"enabled":false,"minutes":5}',
        supportPath: blocker.path,
      );
      await r.adoptLocal();
      expect((await settled(r)).error, 'sync_failed');
      expect(
        CrashReports.reports.any(
          (report) => report.source == 'live_sync replace',
        ),
        isTrue,
      );
      expect(paths, isNot(contains('replace-library')));
    },
  );
}
