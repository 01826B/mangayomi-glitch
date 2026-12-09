import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/glitch/models/live_sync_record_glitch.dart';
import 'package:mangayomi/glitch/models/sync_chapter_alias_glitch.dart';
import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/codec_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/outbox_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/diagnostics_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/protocol_v3_glitch.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/update.dart';

import 'hitomi_url_glitch.dart';

class _ServerGlitch {
  _ServerGlitch({this.reject, this.canonicalize = false});
  final bool canonicalize;
  final bool Function(List<Map<String, dynamic>> changes)? reject;
  final states = <String, Map<String, dynamic>>{};
  final batches = <List<Map<String, dynamic>>>[];
  final bodies = <String>[];
  var revision = 0;
  var lose = 0;

  Future<Map<String, dynamic>> call(Map<String, dynamic> body) async {
    bodies.add(jsonEncode(body));
    final changes = [
      for (final group in body['groups'] as List)
        for (final change in group['changes'] as List)
          {...liveSyncMapGlitch(change), 'entity': group['entity']},
    ];
    if (reject?.call(changes) ?? false) {
      throw const LiveSyncErrorGlitch('invalid_batch');
    }
    final seen = <String>{};
    for (final change in changes) {
      expect(
        seen.add('${jsonEncode(change['entity'])}${change['field']}'),
        isTrue,
      );
    }
    batches.add(changes);
    final acks = <Map<String, dynamic>>[];
    final touched = <String, Map<String, dynamic>>{};
    for (final change in changes) {
      if (canonicalize) {
        final entity = liveSyncMapGlitch(change['entity']);
        change['entity'] = {
          ...entity,
          for (final field in ['url', 'work_url'])
            if (entity[field] case final String url)
              field: serverLiveSyncURLGlitch(url),
        };
      }
      final key = jsonEncode(change['entity']);
      final state = states.putIfAbsent(
        key,
        () => {
          'id': 'state-${states.length}',
          'entity': change['entity'],
          'generation': '1',
          'read_generation': '1',
          'lifecycle_revision': '1',
          'deleted': false,
          'fields': <String, dynamic>{},
        },
      );
      state['revision'] = '${++revision}';
      (state['fields'] as Map)[change['field']] = {
        'revision': '$revision',
        'value': change['value'],
      };
      touched[key] = state;
      acks.add({
        'id': change['id'],
        'status': 'accepted',
        'revision': '$revision',
        'state_id': state['id'],
      });
    }
    if (lose > 0) {
      lose--;
      throw const LiveSyncErrorGlitch('network_error');
    }
    return jsonDecode(
      jsonEncode({
        'id': body['id'],
        'sequence': body['sequence'],
        'acks': acks,
        'states': touched.values.toList(),
      }),
    ) as Map<String, dynamic>;
  }
}

void main() {
  late Isar db;
  late Directory directory;
  late LiveSyncJournalGlitch journal;
  const scope = '["https://sync.example","account-a","device-a"]';
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });
  setUp(() async {
    directory = Directory.systemTemp.createTempSync('live_sync_outbox');
    db = await Isar.open(
      [
        LiveSyncRecordGlitchSchema,
        MangaSchema,
        ChapterSchema,
        DownloadSchema,
        CategorySchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        UpdateSchema,
        SyncChapterAliasGlitchSchema,
      ],
      directory: directory.path,
      name: 'test',
    );
    app.isar = db;
    journal = LiveSyncJournalGlitch(db, scope);
    LiveSyncJournalGlitch.active[db] = journal;
    db.writeTxnSync(() {
      db.sources.putSync(
        Source(
          id: 1,
          name: 'source',
          lang: 'ko',
          repo: Repo(jsonUrl: 'https://example.com/repo/index.json'),
        ),
      );
    });
  });
  tearDown(() async {
    LiveSyncJournalGlitch.active.remove(db);
    await db.close(deleteFromDisk: true);
    directory.deleteSync(recursive: true);
  });
  Manga work(int n) => Manga(
    source: 'source',
    author: '',
    artist: '',
    genre: [],
    imageUrl: '',
    lang: 'ko',
    link: '/work/$n',
    name: 'work $n',
    status: Status.unknown,
    description: '',
    sourceId: 1,
    favorite: true,
  );
  List<LiveSyncRecordGlitch> rows(String kind) => db.liveSyncRecordGlitchs
      .filter()
      .scopeEqualTo(scope)
      .kindEqualTo(kind)
      .findAllSync();
  LiveSyncSettingsGlitch settings(int count) => LiveSyncSettingsGlitch({
    for (var i = 1; i <= count; i++) 'extension_reading.$i': 'rtl',
  });
  Future<void> drain(LiveSyncOutboxGlitch outbox) async {
    for (var round = 0; round < 40 && await outbox.push(); round++) {}
    expect(rows('outbox'), isEmpty);
  }

  test('existing Hitomi duplicates push and share remote state without local merging', () async {
    final raw = work(1)..link = hitomiRawGlitch;
    final escaped = work(2)..link = hitomiProvidedGlitch;
    db.writeTxnSync(() {
      db.mangas.putAllSync([raw, escaped]);
      journal.captureSync(db.sources.getSync(1)!);
      journal.captureSync(raw);
      journal.captureSync(escaped);
    });
    final server = _ServerGlitch(canonicalize: true);
    await drain(LiveSyncOutboxGlitch(journal, server.call));
    expect(server.states, hasLength(1));
    expect(rows('conflict'), isEmpty);
    final rawState = jsonDecode(
      journal.getSync('server', 'work/${raw.id}')!.data,
    );
    final escapedState = jsonDecode(
      journal.getSync('server', 'work/${escaped.id}')!.data,
    );
    expect(rawState['id'], escapedState['id']);
    expect(
      rawState['entity']['url'],
      serverLiveSyncURLGlitch(hitomiProvidedGlitch),
    );
    expect(db.mangas.countSync(), 2);
    expect(db.mangas.getSync(raw.id!)!.link, hitomiRawGlitch);
    expect(db.mangas.getSync(escaped.id!)!.link, hitomiProvidedGlitch);
  });

  test(
    'one settings row over the server limit goes out in consecutive batches',
    () async {
      final logs = <String>[];
      final sink = LiveSyncDiagnosticsGlitch.sink;
      LiveSyncDiagnosticsGlitch.sink = logs.add;
      addTearDown(() => LiveSyncDiagnosticsGlitch.sink = sink);
      db.writeTxnSync(() => journal.captureSync(settings(1500)));
      final server = _ServerGlitch()..lose = 1;
      final outbox = LiveSyncOutboxGlitch(journal, server.call);
      await expectLater(outbox.push(), throwsA(isA<LiveSyncErrorGlitch>()));
      expect(await outbox.push(), isTrue);
      expect(server.bodies[1], server.bodies[0]);
      expect(rows('outbox').single.sealed, isTrue);
      expect(journal.getSync('remote', 'settings/glitch'), isNull);
      await drain(outbox);
      expect(server.batches.map((batch) => batch.length), [1000, 1000, 500]);
      expect({
        for (final batch in server.batches.skip(1))
          for (final change in batch) change['id'],
      }, hasLength(1500));
      expect(rows('conflict'), isEmpty);
      final remote = jsonDecode(
        journal.getSync('remote', 'settings/glitch')!.data,
      );
      expect(remote['fields'], hasLength(1500));
      expect(remote['revision'], '${server.revision}');
      expect(await outbox.push(), isFalse);
      expect(logs.join('\n'), contains('LiveSync push.failed '));
      expect(logs.join('\n'), contains('accepted=1000'));
      expect(logs.join('\n'), contains('accepted=500'));
      expect(logs.join('\n'), isNot(contains('extension_reading')));
      expect(logs.join('\n'), isNot(contains('rtl')));
      final requests = logs
          .where((line) => line.contains('LiveSync push.send '))
          .toList();
      final hash = RegExp(r'request_hash=\w+');
      expect(
        hash.firstMatch(requests[0])!.group(0),
        hash.firstMatch(requests[1])!.group(0),
      );
    },
  );

  test(
    'a saved oversize batch the server rejects is resent in parts',
    () async {
      db.writeTxnSync(() {
        journal.captureSync(settings(1200));
        final row = rows('outbox').single;
        final event = LiveSyncCodecGlitch(journal).prepare(row);
        row
          ..data = jsonEncode(event)
          ..sealed = true;
        journal.records.putSync(row);
        journal.records.putSync(
          journal.row('control', 'batch_v3', {
            'request': liveSyncBatchV3Glitch(
              journal,
              (event['mutations'] as List).cast<Map<String, dynamic>>(),
            ),
            'rows': [row.id],
          }),
        );
      });
      final server = _ServerGlitch(reject: (changes) => changes.length > 1000);
      final outbox = LiveSyncOutboxGlitch(journal, server.call);
      await drain(outbox);
      expect(
        jsonDecode(server.bodies.first)['groups'][0]['changes'].length,
        1200,
      );
      expect(server.batches.map((batch) => batch.length), [1000, 200]);
      expect(rows('conflict'), isEmpty);
      expect(
        jsonDecode(
          journal.getSync('remote', 'settings/glitch')!.data,
        )['fields'],
        hasLength(1200),
      );
    },
  );

  test(
    'a batch the server calls invalid parks only the row at fault',
    () async {
      db.writeTxnSync(() {
        for (var n = 1; n <= 5; n++) {
          db.mangas.liveGlitch.putSync(work(n));
        }
      });
      expect(rows('outbox'), hasLength(5));
      final server = _ServerGlitch(
        reject: (changes) =>
            changes.any((change) => change['entity']['url'] == '/work/3'),
      );
      final outbox = LiveSyncOutboxGlitch(journal, server.call);
      await drain(outbox);
      final parked = rows('conflict').single;
      expect(jsonDecode(parked.data)['reason'], 'invalid_batch');
      expect(jsonDecode(parked.data)['event']['after']['link'], '/work/3');
      expect(journal.getSync('control', 'batch_v3'), isNull);
      expect(server.states, hasLength(4));
      expect(rows('remote'), hasLength(4));
    },
  );

  test('two local chapters with one address never share a batch', () async {
    db.writeTxnSync(() {
      final manga = work(1);
      db.mangas.liveGlitch.putSync(manga);
      for (var n = 0; n < 2; n++) {
        db.chapters.liveGlitch.putSync(
          Chapter(
            mangaId: manga.id,
            name: 'chapter',
            url: '/chapter/1',
            isRead: true,
            lastPageRead: '3',
          ),
        );
      }
    });
    expect(rows('outbox'), hasLength(3));
    final server = _ServerGlitch();
    await drain(LiveSyncOutboxGlitch(journal, server.call));
    expect(server.batches, hasLength(2));
    expect(server.states, hasLength(2));
    expect(rows('conflict'), isEmpty);
  });
}
