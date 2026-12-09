import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;

import 'offline_http_glitch.dart';

import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/glitch/models/live_sync_record_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/glitch/services/reader/reading_session_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/interval_glitch.dart';
import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/runtime_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'interval defaults, atomic persistence, validation and restart',
    () async {
      final directory = Directory.systemTemp.createTempSync('live_interval');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/interval.json');
      ProviderContainer create() => ProviderContainer(
        overrides: [
          liveSyncIntervalFileProviderGlitch.overrideWith(
            (ref) => Future.value(file),
          ),
        ],
      );
      final first = create();
      addTearDown(first.dispose);
      final config = await first.read(liveSyncIntervalProviderGlitch.future);
      expect(config.enabled, false);
      expect(config.minutes, 5);
      final settings = first.read(liveSyncIntervalProviderGlitch.notifier);
      await settings.save(enabled: true, minutes: 5);
      for (final n in [0, -1, 1441]) {
        await expectLater(
          settings.save(enabled: true, minutes: n),
          throwsFormatException,
        );
      }
      final second = create();
      addTearDown(second.dispose);
      final restored = await second.read(liveSyncIntervalProviderGlitch.future);
      expect(restored.enabled, true);
      expect(restored.minutes, 5);
      await settings.save(enabled: false, minutes: 5);
      expect(jsonDecode(file.readAsStringSync()), {
        'enabled': false,
        'minutes': 5,
      });
    },
  );

  test('runtime coalesces progress with a deadline, flushes explicit changes and reader exit', () async {
    final directory = Directory.systemTemp.createTempSync(
      'live_interval_runtime',
    );
    final file = File('${directory.path}/interval.json')
      ..writeAsStringSync('{"enabled":true,"minutes":5}');
    late Isar db;
    await (() async {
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
        directory: directory.path,
        name: 'interval',
      );
    })();
    useOfflineHttpGlitch();
    app.isar = db;
    var now = DateTime.now();
    const server = 'https://sync.example';
    final data = {
      'account_id': 'A',
      'device_id': 'device-A',
      'email': 'A@example.com',
      'access_token': 'access-A',
      'refresh_token': 'refresh-A',
      'access_expires': now.add(const Duration(days: 1)).toIso8601String(),
      'refresh_expires': now.add(const Duration(days: 90)).toIso8601String(),
    };
    final scope = LiveSyncSessionGlitch(server, data).scope;
    final journal = LiveSyncJournalGlitch(db, scope);
    final work = Manga(
      author: '',
      artist: '',
      genre: [],
      imageUrl: '',
      description: '',
      status: Status.unknown,
      sourceId: 1,
      source: 'source',
      lang: 'ko',
      name: 'work',
      link: '/work',
      favorite: false,
    );
    final chapter = Chapter(
      mangaId: 1,
      name: 'chapter',
      url: '/chapter',
      lastPageRead: '1',
    );
    db.writeTxnSync(() {
      db.sources.putSync(
        Source(
          id: 1,
          name: 'source',
          lang: 'ko',
          repo: Repo(jsonUrl: 'https://example.com/repo'),
        ),
      );
      db.mangas.putSync(work);
      chapter.mangaId = work.id;
      db.chapters.putSync(chapter);
      journal.records.putAllSync([
        journal.row('control', 'initialized', true),
        journal.row('control', 'sync_protocol', 3),
        journal.row('control', 'cursor', 'cursor'),
        journal.row('control', 'conflict_policy', 'server'),
        journal.row('control', 'catalog_repaired', 2),
      ]);
    });
    final sent = <Map<String, dynamic>>[];
    var pulls = 0;
    final api = LiveSyncApiGlitch(
      MockClient((request) async {
        final path = request.url.path.split('/').last;
        if (path == 'account') {
          return http.Response('{"error":"unavailable"}', 503);
        }
        if (path == 'info') {
          return http.Response(
            '{"protocol":3,"capabilities":["sync_v3","accounts"]}',
            200,
          );
        }
        if (path == 'pull') {
          pulls++;
          return http.Response(
            '{"changes":[],"next_cursor":"cursor","has_more":false}',
            200,
          );
        }
        expect(path, 'push');
        final body = jsonDecode(request.body);
        final mutations = <Map<String, dynamic>>[
          for (final group in body['groups'])
            for (final change in group['changes'])
              {...Map<String, dynamic>.from(change), 'entity': group['entity']},
        ];
        sent.addAll(mutations);
        return http.Response(
          jsonEncode({
            'id': body['id'],
            'sequence': body['sequence'],
            'states': [],
            'acks': [
              for (final m in mutations)
                {'id': m['id'], 'status': 'accepted', 'revision': '1'},
            ],
          }),
          200,
        );
      }),
    );
    ProviderContainer create() => ProviderContainer(
      overrides: [
        liveSyncIntervalFileProviderGlitch.overrideWith(
          (ref) => Future.value(file),
        ),
        liveSyncRuntimeProviderGlitch.overrideWith(
          () => LiveSyncRuntimeGlitch(now: () => now),
        ),
        liveSyncStoreProviderGlitch.overrideWithValue(
          LiveSyncStoreGlitch(
            read: () async => jsonEncode({'server': server, 'session': data}),
            write: (_) async {},
            readMode: () async => true,
            writeMode: (_) async {},
          ),
        ),
        liveSyncApiProviderGlitch.overrideWithValue(api),
      ],
    );
    var container = create();
    addTearDown(() async {
      container.dispose();
      readingSessionActiveGlitch = false;
      LiveSyncJournalGlitch.active.remove(db);
      await db.close(deleteFromDisk: true);
      directory.deleteSync(recursive: true);
    });
    readingSessionActiveGlitch = true;
    Future<void> initialize() async {
      await container.read(liveSyncAccountProviderGlitch.notifier).ready;
      await container.read(liveSyncIntervalProviderGlitch.future);
      container.read(liveSyncRuntimeProviderGlitch);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    Future<void> advance(Duration duration) async {
      now = now.add(duration);
      container
          .read(liveSyncRuntimeProviderGlitch.notifier)
          .wake(immediate: true);
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (!container.read(liveSyncRuntimeProviderGlitch).busy) break;
      } while (DateTime.now().isBefore(deadline));
      expect(container.read(liveSyncRuntimeProviderGlitch).busy, false);
    }

    void progress(String page) {
      chapter.lastPageRead = page;
      db.writeTxnSync(() {
        db.chapters.putSync(chapter);
        journal.captureSync(chapter);
      });
      container.read(liveSyncRuntimeProviderGlitch.notifier).wake();
    }

    await initialize();
    progress('8');
    final due = journal.getSync('control', 'interval_due')!.data;
    await advance(const Duration(minutes: 2));
    progress('12');
    expect(journal.getSync('control', 'interval_due')!.data, due);
    expect(sent, isEmpty);
    expect(pulls, 0);
    container.dispose();
    container = create();
    await initialize();
    expect(journal.getSync('control', 'interval_due')!.data, due);
    await advance(const Duration(minutes: 2, seconds: 59));
    expect(sent, isEmpty);
    await advance(const Duration(seconds: 1));
    expect(
      sent.where((m) => m['field'] == 'progress').last['value']['position'],
      12,
    );
    expect(pulls, greaterThan(0));
    sent.clear();
    progress('15');
    chapter.isBookmarked = true;
    db.writeTxnSync(() {
      db.chapters.putSync(chapter);
      journal.captureSync(chapter);
    });
    container.read(liveSyncRuntimeProviderGlitch.notifier).wake();
    await advance(const Duration(seconds: 1));
    expect(
      sent.any((m) => m['field'] == 'bookmark' && m['value'] == true),
      true,
    );
    sent.clear();
    progress('20');
    expect(sent, isEmpty);
    readingSessionActiveGlitch = false;
    await advance(const Duration(seconds: 1));
    expect(
      sent.any((m) => m['field'] == 'progress' && m['value']['position'] == 20),
      true,
    );
    sent.clear();
    readingSessionActiveGlitch = true;
    progress('21');
    await container
        .read(liveSyncIntervalProviderGlitch.notifier)
        .save(enabled: false, minutes: 5);
    await advance(const Duration(seconds: 1));
    expect(sent, isNotEmpty);
    expect(journal.getSync('control', 'interval_due'), isNull);
  });
}
