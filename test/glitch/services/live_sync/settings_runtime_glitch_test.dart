import 'package:mangayomi/glitch/services/extension_repositories_glitch.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/glitch/models/live_sync_record_glitch.dart';
import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';
import 'package:mangayomi/glitch/services/library_update_concurrency_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/codec_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/e2ee_secrets_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/e2ee_journal_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/e2ee_devices_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/runtime_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/settings_glitch.dart';
import 'package:mangayomi/glitch/services/translate/ai_api_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';

const _settingsEntity = '{"kind":"settings","url":"glitch"}';
const _compatKey = 'client.e2ee.ai_api_key.openai_compatible';
const _secret = 'sk-compat-SECRET-1234';

class _Server {
  _Server({this.readerSettings = false, this.devices = false});
  final bool devices;
  bool offline = false;
  int encryptedRequests = 0;
  final vault = <String, dynamic>{
    'domain': e2eeVaultDomainGlitch,
    'generation': 0,
    'version': 0,
    'vault': '',
    'verify_key': '',
    'recovery': '',
    'requests': [],
    'approvals': [],
  };
  final bool readerSettings;
  final url = 'http://127.0.0.1:9';
  final states = <String, Map<String, dynamic>>{};
  bool repositories = false;
  var revision = 0;
  final sent = <Map<String, dynamic>>[];

  Map<String, dynamic> get fields =>
      liveSyncMapGlitch(states[_settingsEntity]?['fields']);
  dynamic value(String key) => liveSyncMapGlitch(
    liveSyncMapGlitch(fields['preference.$key'])['value'],
  )['value'];

  void set(Map entity, String field, dynamic value) {
    final id = jsonEncode(entity);
    final state = states.putIfAbsent(
      id,
      () => {
        'id': 'state-${states.length}',
        'entity': entity,
        'generation': '1',
        'read_generation': '1',
        'lifecycle_revision': '1',
        'deleted': false,
        'fields': <String, dynamic>{},
      },
    );
    state['revision'] = '${++revision}';
    (state['fields'] as Map)[field] = {
      'revision': '$revision',
      'value': {'value': value},
    };
  }

  late final client = MockClient((request) async {
    final path = request.url.path.split('/').last;
    if (request.url.path.contains('/e2ee-fresh/')) encryptedRequests++;
    if (path == 'account') return http.Response('{}', 200);
    if (path == 'info') {
      return http.Response(
        jsonEncode({
          'protocol': 3,
          'sync_ready': true,
          'capabilities': [
            'sync_v3',
            'accounts',
            if (repositories) 'settings_groups',
            'client_settings',
            if (devices) ...[e2eeSasGlitch, e2eeVaultDomainGlitch],
            if (readerSettings) ...[
              'page_translate',
              'title_reader_settings',
              'library_update',
            ],
          ],
        }),
        200,
      );
    }
    if (devices && path == 'state') {
      if (offline) return http.Response('{}', 503);
      return http.Response(
        jsonEncode({
          ...vault,
          'legacy': {
            for (final e in fields.entries)
              if (e.key.startsWith('preference.client.e2ee.')) e.key: e.value,
          },
        }),
        200,
      );
    }
    if (devices && path == 'commit') {
      final body = jsonDecode(request.body) as Map;
      for (final key in [
        'generation',
        'version',
        'vault',
        'verify_key',
        'recovery',
      ]) {
        vault[key] = body[key];
      }
      return http.Response('{}', 200);
    }
    if (path == 'snapshot') {
      return http.Response(
        jsonEncode({
          'items': states.values.toList(),
          'cursor': '$revision',
          'sequence': '0',
          'next_page': '',
        }),
        200,
      );
    }
    if (path == 'pull') {
      final cursor = int.parse(jsonDecode(request.body)['cursor'] as String);
      return http.Response(
        jsonEncode({
          'changes': [
            for (final state in states.values)
              if (int.parse(state['revision'] as String) > cursor) state,
          ],
          'next_cursor': '$revision',
          'has_more': false,
        }),
        200,
      );
    }
    expect(path, 'push');
    final body = jsonDecode(
      request.headers['Content-Encoding'] == 'gzip'
          ? utf8.decode(gzip.decode(request.bodyBytes))
          : request.body,
    );
    final acks = <Map<String, dynamic>>[];
    for (final group in body['groups'] as List) {
      for (final change in group['changes'] as List) {
        final mutation = <String, dynamic>{
          ...liveSyncMapGlitch(change),
          'entity': group['entity'],
        };
        sent.add(mutation);
        set(
          group['entity'] as Map,
          mutation['field'] as String,
          liveSyncMapGlitch(mutation['value'])['value'],
        );
        acks.add({
          'id': mutation['id'],
          'status': 'accepted',
          'revision': '$revision',
          'state_id': states[jsonEncode(group['entity'])]!['id'],
        });
      }
    }
    return http.Response(
      jsonEncode({
        'id': body['id'],
        'sequence': body['sequence'],
        'acks': acks,
        'states': [],
      }),
      200,
    );
  });
}

class _Device {
  _Device(this.name, Directory root, this.server)
    : dir = Directory('${root.path}/$name')..createSync(recursive: true);
  final String name;
  final Directory dir;
  final _Server server;
  final secure = <String, String>{};
  late Isar db;
  late LiveSyncJournalGlitch journal;
  ProviderContainer? container;

  File file(String name) => File('${dir.path}/$name');

  Future<void> open() async {
    db = await Isar.open(
      [
        LiveSyncRecordGlitchSchema,
        MangaSchema,
        ChapterSchema,
        SourceSchema,
        SettingsSchema,
        CategorySchema,
        HistorySchema,
        DownloadSchema,
      ],
      directory: dir.path,
      name: name,
    );
    journal = LiveSyncJournalGlitch(
      db,
      LiveSyncSessionGlitch(server.url, _session).scope,
    );
    db.writeTxnSync(() {
      db.settings.putSync(Settings());
      db.sources.putSync(
        Source(
          id: 1,
          name: 'source',
          lang: 'ko',
          repo: Repo(jsonUrl: 'https://example.com/repo'),
        ),
      );
      journal.records.putAllSync([
        journal.row('control', 'initialized', true),
        journal.row('control', 'twin_rule', 1),
        journal.row('control', 'sync_protocol', 3),
        journal.row('control', 'cursor', '0'),
        journal.row('control', 'conflict_policy', 'server'),
        journal.row('control', 'catalog_repaired', 2),
        journal.row('control', 'ghost_chapters_repaired', true),
      ]);
    });
  }

  Map<String, dynamic> get _session {
    final now = DateTime.now();
    return {
      'account_id': 'A',
      'device_id': 'device-$name',
      'email': 'A@example.com',
      'access_token': 'access-$name',
      'refresh_token': 'refresh-$name',
      'access_expires': now.add(const Duration(days: 1)).toIso8601String(),
      'refresh_expires': now.add(const Duration(days: 90)).toIso8601String(),
    };
  }

  Future<LiveSyncRuntimeGlitch> use() async {
    app.isar = db;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        final args = call.arguments as Map;
        final key = args['key'] as String?;
        switch (call.method) {
          case 'read':
            return secure[key];
          case 'write':
            secure[key!] = args['value'] as String;
          case 'delete':
            secure.remove(key);
          case 'containsKey':
            return secure.containsKey(key);
        }
        return null;
      },
    );
    E2eeSecretsGlitch.reset();
    E2eeSecretsGlitch.readStore = () async =>
        secure[E2eeSecretsGlitch.storageKey];
    E2eeSecretsGlitch.writeStore = (value) async {
      if (value == null) {
        secure.remove(E2eeSecretsGlitch.storageKey);
      } else {
        secure[E2eeSecretsGlitch.storageKey] = value;
      }
    };
    aiApiPresetKeyGlitch(null);
    aiApiSettingGlitch.current = aiApiSettingGlitch.fallback;
    RemoteUpscaleConfigStoreGlitch.reset();
    container = ProviderContainer(
      overrides: [
        liveSyncStoreProviderGlitch.overrideWithValue(
          LiveSyncStoreGlitch(
            read: () async =>
                jsonEncode({'server': server.url, 'session': _session}),
            write: (_) async {},
            readMode: () async => true,
            writeMode: (_) async {},
          ),
        ),
        liveSyncApiProviderGlitch.overrideWithValue(
          LiveSyncApiGlitch(server.client),
        ),
      ],
    );
    await container!.read(liveSyncAccountProviderGlitch.notifier).ready;
    return container!.read(liveSyncRuntimeProviderGlitch.notifier);
  }

  Future<void> waitFor(bool Function() done, String reason) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(
      done(),
      isTrue,
      reason:
          '$reason (error=${container!.read(liveSyncRuntimeProviderGlitch).error})',
    );
  }

  Future<void> settle() async {
    bool idle() {
      final state = container!.read(liveSyncRuntimeProviderGlitch);
      return !state.busy && state.pending == 0;
    }

    await waitFor(idle, 'sync did not settle');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await waitFor(idle, 'sync did not settle');
    expect(
      container!.read(liveSyncRuntimeProviderGlitch).error,
      anyOf(isNull, 'events_unavailable'),
    );
  }

  Future<void> close() async {
    container?.dispose();
    container = null;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    LiveSyncJournalGlitch.active.remove(db);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('repository migration, old client edit and deletion converge across two journals', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    await Isar.initializeIsarCore(download: false);
    final root = Directory.systemTemp.createTempSync('live_repositories');
    final server = _Server()..repositories = true;
    final a = _Device('a', root, server), b = _Device('b', root, server);
    await a.open();
    await b.open();
    addTearDown(() async {
      for (final d in [a, b]) {
        await d.close();
        await d.db.close(deleteFromDisk: true);
      }
      E2eeSecretsGlitch.reset();
      root.deleteSync(recursive: true);
      for (final channel in [
        'plugins.flutter.io/path_provider',
        'plugins.it_nomads.com/flutter_secure_storage',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(channel), null);
      }
    });
    const key = 'browse.mangaExtensionsRepo';
    const tail = 'client.repositories.manga.1';
    Repo repo(String n) => Repo(jsonUrl: 'https://repo.invalid/$n');
    void save(_Device d, List<Repo> repos) {
      d.db.writeTxnSync(
        () => d.db.settings.putSync(
          d.db.settings.getSync(227)!..mangaExtensionsRepo = repos,
        ),
      );
    }

    List<Repo> read(_Device d) =>
        repositoriesGlitch(d.db.settings.getSync(227)!);
    server.set(jsonDecode(_settingsEntity), 'preference.browse.showNSFW', true);
    save(a, List.generate(100, (i) => repo('a$i')));
    save(b, [repo('b'), repo('private?secret=SECRET')]);
    await a.use();
    await a.waitFor(() => server.value(key)?.length == 100, 'first list');
    await a.settle();
    await a.close();
    await b.use();
    await b.waitFor(
      () => server.value(tail)?.length == 1,
      'legacy device must merge local rows',
    );
    await b.settle();
    expect(read(b).length, 102);
    expect(jsonEncode(server.sent), isNot(contains('SECRET')));
    await b.close();
    await a.use();
    await a.waitFor(
      () => read(a).length == 101,
      'other device sees merged rows',
    );
    await a.settle();
    final stale = (server.value(key) as List).toList();
    final old = stale.toList()..removeAt(0);
    server.set(jsonDecode(_settingsEntity), 'preference.$key', old);
    a.container!
        .read(liveSyncRuntimeProviderGlitch.notifier)
        .wake(immediate: true);
    await a.waitFor(
      () => server.value(tail)?.isEmpty == true && read(a).length == 100,
      'old edit and page shrink',
    );
    await a.settle();
    expect(read(a).last.jsonUrl, repo('b').jsonUrl);
    expect(server.value('client.repositories.removed'), hasLength(1));
    server.set(jsonDecode(_settingsEntity), 'preference.$key', stale);
    a.container!
        .read(liveSyncRuntimeProviderGlitch.notifier)
        .wake(immediate: true);
    await a.waitFor(
      () => (server.value(key) as List).last['jsonUrl'] == repo('b').jsonUrl,
      'a stale first page cannot bring back a deleted row',
    );
    await a.settle();
    expect(read(a).first.jsonUrl, repo('a1').jsonUrl);
    expect(read(a), hasLength(100));
    save(a, []);
    await a.waitFor(() => server.value(key)?.isEmpty == true, 'delete');
    await a.settle();
    await a.close();
    await b.use();
    await b.waitFor(() => read(b).length == 1, 'peer applies delete');
    await b.settle();
    expect(read(b).single.jsonUrl, contains('SECRET'));
    final count = server.sent.length;
    b.container!
        .read(liveSyncRuntimeProviderGlitch.notifier)
        .wake(immediate: true);
    await b.settle();
    expect(server.sent.length, count);
  });

  test(
    'two devices round-trip translation options and canonical title overrides',
    () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      await Isar.initializeIsarCore(download: true);
      final root = Directory.systemTemp.createTempSync('live_translation');
      final server = _Server(readerSettings: true);
      final a = _Device('a', root, server), b = _Device('b', root, server);
      await a.open();
      await b.open();
      addTearDown(() async {
        await a.close();
        await b.close();
        E2eeSecretsGlitch.reset();
        for (final d in [a, b]) {
          await d.db.close(deleteFromDisk: true);
        }
        root.deleteSync(recursive: true);
        HttpOverrides.global = overrides;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        for (final channel in [
          'plugins.flutter.io/path_provider',
          'plugins.it_nomads.com/flutter_secure_storage',
        ]) {
          messenger.setMockMethodCallHandler(MethodChannel(channel), null);
        }
      });
      for (final d in [a, b]) {
        d.db.writeTxnSync(() {
          for (var i = 0; i < 2; i++) {
            d.db.mangas.putSync(
              Manga.fromJson({
                'id': (d == a ? 10 : 90) + i,
                'sourceId': 1,
                'source': 'source',
                'link': '/book$i',
                'name': 'book$i',
                'status': 0,
                'favorite': false,
                'lang': 'ko',
                'itemType': i == 0 ? 0 : 2,
              }),
            );
          }
        });
      }
      const setting = PageTranslateSettingGlitch(
        enabled: true,
        source: 'ja',
        target: 'ko',
        ocr: 'device:nova',
        translator: 'openai_compatible',
        compatible: true,
        consistencySummary: true,
      );
      await a.use();
      await a.settle();
      await a.container!
          .read(pageTranslateProviderGlitch.notifier)
          .set(setting);
      for (final id in [10, 11]) {
        await a.container!
            .read(pageTranslateOverrideProviderGlitch(id).notifier)
            .set(setting);
        await a.container!
            .read(mangaUpscaleOverrideProviderGlitch(id).notifier)
            .set(MangaUpscaleModeGlitch.remote);
      }
      await a.container!
          .read(libraryUpdateConfigGlitchProvider.notifier)
          .updateValues(concurrency: 5, refreshOnOpen: true);
      await a.waitFor(
        () =>
            server.value('client.library_update_refresh_on_open') == true &&
            server.value(
                  'client.page_translate_options',
                )?['consistencySummary'] ==
                true &&
            server.fields.keys
                    .where(
                      (k) => k.startsWith('preference.client.title_translate.'),
                    )
                    .length ==
                2,
        'new options must export without a manual sync',
      );
      await a.settle();
      await a.close();
      expect(server.value('client.page_translate_options'), {
        'compatible': true,
        'consistencySummary': true,
      });
      b.db.writeTxnSync(
        () => b.journal.records.deleteSync(
          b.journal.getSync('control', 'initialized')!.id,
        ),
      );
      final initial = await b.use();
      await initial.start(replace: false, preferLocal: false);
      await b.settle();
      expect(
        b.container!.read(libraryUpdateConfigGlitchProvider),
        const LibraryUpdateConfigGlitch(concurrency: 5, refreshOnOpen: true),
      );
      expect(
        b.container!
            .read(pageTranslateProviderGlitch)
            .requireValue
            .effectiveConsistencySummary,
        false,
      );
      expect(
        b.container!
            .read(pageTranslateProviderGlitch)
            .requireValue
            .consistencySummary,
        isTrue,
      );
      for (final id in [90, 91]) {
        expect(
          (await b.container!.read(
            pageTranslateOverrideProviderGlitch(id).future,
          ))!.effectiveConsistencySummary,
          false,
        );
        expect(
          (await b.container!.read(
            pageTranslateOverrideProviderGlitch(id).future,
          ))!.toFileJson(),
          setting.toFileJson(),
        );
        expect(
          await b.container!.read(
            mangaUpscaleOverrideProviderGlitch(id).future,
          ),
          MangaUpscaleModeGlitch.remote,
        );
        expect(
          b.container!
              .read(effectivePageTranslateProviderGlitch(id))
              .requireValue
              .toFileJson(),
          setting.toFileJson(),
        );
      }
      final sent = server.sent.length;
      await b.settle();
      expect(server.sent.length, sent);
      final off = setting.copyWith(
        enabled: false,
        compatible: false,
        consistencySummary: false,
      );
      await b.container!.read(pageTranslateProviderGlitch.notifier).set(off);
      await b.container!
          .read(pageTranslateOverrideProviderGlitch(90).notifier)
          .set(off);
      await b.container!
          .read(mangaUpscaleOverrideProviderGlitch(90).notifier)
          .set(MangaUpscaleModeGlitch.off);
      await b.container!
          .read(pageTranslateOverrideProviderGlitch(91).notifier)
          .set(null);
      await b.container!
          .read(mangaUpscaleOverrideProviderGlitch(91).notifier)
          .set(null);
      await b.waitFor(
        () =>
            server.value('client.page_translate_options')?['compatible'] ==
            false,
        'explicit false must export',
      );
      await b.settle();
      await b.close();
      await a.use();
      await a.settle();
      expect(
        a.container!
            .read(pageTranslateProviderGlitch)
            .requireValue
            .consistencySummary,
        isFalse,
      );
      expect(
        (await a.container!.read(
          pageTranslateOverrideProviderGlitch(10).future,
        ))!.toFileJson(),
        off.toFileJson(),
      );
      expect(
        await a.container!.read(mangaUpscaleOverrideProviderGlitch(10).future),
        MangaUpscaleModeGlitch.off,
      );
      expect(
        await a.container!.read(pageTranslateOverrideProviderGlitch(11).future),
        isNull,
      );
      expect(
        await a.container!.read(mangaUpscaleOverrideProviderGlitch(11).future),
        isNull,
      );
      await a.container!
          .read(pageTranslateProviderGlitch.notifier)
          .set(setting);
      await a.container!
          .read(libraryUpdateConfigGlitchProvider.notifier)
          .updateValues(concurrency: 4);
      await a.waitFor(
        () =>
            server.value('library_update')?['concurrency'] == 4 &&
            server.value('client.page_translate_options')?['compatible'] ==
                true,
        'A changed global',
      );
      await a.settle();
      await a.close();
      b
          .file('glitch_live_sync_settings.json')
          .writeAsStringSync(
            jsonEncode({
              'disabled': ['page_translate', 'title_ocr', 'title_upscale'],
            }),
          );
      await b.use();
      await b.settle();
      expect(
        b.container!.read(libraryUpdateConfigGlitchProvider),
        const LibraryUpdateConfigGlitch(concurrency: 4, refreshOnOpen: true),
      );
      expect(
        b.container!
            .read(pageTranslateProviderGlitch)
            .requireValue
            .consistencySummary,
        isFalse,
      );
      expect(
        server.value('client.page_translate_options')['consistencySummary'],
        isTrue,
      );
      expect(jsonEncode(server.states), isNot(contains('context_snapshot')));
    },
  );

  test(
    'AI API settings saved on one device reach the other through the runtime',
    () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      await Isar.initializeIsarCore(download: true);
      final root = Directory.systemTemp.createTempSync('live_ai_api');
      final server = _Server(devices: true);
      final a = _Device('a', root, server), b = _Device('b', root, server);
      addTearDown(() async {
        await a.close();
        await b.close();
        E2eeSecretsGlitch.reset();
        aiApiPresetKeyGlitch(null);
        aiApiSettingGlitch.current = aiApiSettingGlitch.fallback;
        for (final device in [a, b]) {
          await device.db.close(deleteFromDisk: true);
        }
        root.deleteSync(recursive: true);
        HttpOverrides.global = overrides;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        for (final channel in [
          'plugins.flutter.io/path_provider',
          'plugins.it_nomads.com/flutter_secure_storage',
        ]) {
          messenger.setMockMethodCallHandler(MethodChannel(channel), null);
        }
      });
      await a.open();
      await b.open();

      var runtime = await a.use();
      await a.settle();
      final setting = AiApiSettingGlitch(
        models: {'openai': 'gpt-6-luna', aiApiCompatibleGlitch: 'qwen3-local'},
        mangaInstructions: 'manga rules',
        novelInstructions: 'novel rules',
        compatibleUrl: aiApiCompatibleUrlGlitch(
          'http://10.0.0.5:8000/custom/path',
        )!.toString(),
        outputTokens: 4096,
      );
      await a.container!.read(aiApiProviderGlitch.notifier).set(setting);
      await a.waitFor(
        () =>
            jsonEncode(server.value('client.ai_api')) ==
            jsonEncode(setting.copyWith(compatibleUrl: '').toJson()),
        'saving on the AI API screen must capture and push by itself',
      );
      await a.settle();

      await AiApiKeysGlitch.write(aiApiCompatibleGlitch, _secret);
      expect(server.value(_compatKey), isNull);
      await a.settle();
      expect(jsonEncode(server.states), isNot(contains(_secret)));
      expect(jsonEncode(server.sent), isNot(contains(_secret)));
      await a.close();

      b
          .file('glitch_ai_api.json')
          .writeAsStringSync(
            jsonEncode({
              'models': {aiApiCompatibleGlitch: 'old-model'},
              'manga_instructions': 'old manga',
              'novel_instructions': 'old novel',
              'compatible_url': 'https://old.example/v1/',
            }),
          );
      b
          .file('glitch_live_sync_settings.json')
          .writeAsStringSync(
            jsonEncode({
              'disabled': [
                'page_translate',
                'title_ocr',
                'reader_keys',
                'novel_defaults',
                'extension_reading',
              ],
            }),
          );
      runtime = await b.use();
      await b.settle();
      await b.waitFor(
        () =>
            b.container!.read(aiApiProviderGlitch).value?.outputTokens == 4096,
        'initial ordinary settings',
      );
      final selected = await b.container!.read(
        liveSyncSettingsProviderGlitch.future,
      );
      expect(selected, isNot(contains('page_translate')));
      expect(selected, contains('ai_api'));
      final received = await b.container!.read(aiApiProviderGlitch.future);
      final kept = setting.copyWith(compatibleUrl: 'https://old.example/v1/');
      expect(received.toJson(), kept.toJson());
      expect(aiApiSettingGlitch.current.compatibleUrl, kept.compatibleUrl);
      expect(aiApiSettingGlitch.current.outputTokens, 4096);
      expect(
        jsonDecode(b.file('glitch_ai_api.json').readAsStringSync()),
        kept.toJson(),
      );
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), '');

      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), '');
      await b.settle();
      server.set(
        jsonDecode(_settingsEntity) as Map,
        'preference.client.ai_api',
        received
            .copyWith(
              compatibleUrl: 'https://untrusted.example/v1/',
              outputTokens: 8192,
            )
            .toJson(),
      );
      runtime.wake(immediate: true);
      await b.waitFor(
        () =>
            b.container!.read(aiApiProviderGlitch).value?.outputTokens == 8192,
        'ordinary options still update',
      );
      expect(
        b.container!.read(aiApiProviderGlitch).requireValue.compatibleUrl,
        kept.compatibleUrl,
      );
      await b.settle();

      await b.container!
          .read(aiApiProviderGlitch.notifier)
          .set(received.copyWith(compatibleUrl: ''));
      await b.waitFor(
        () =>
            server.value('client.ai_api') is Map &&
            !(server.value('client.ai_api') as Map).containsKey(
              'compatible_url',
            ),
        'clearing the address must propagate',
      );
      await b.settle();
      await b.close();

      runtime = await a.use();
      await a.settle();
      final cleared = await a.container!.read(aiApiProviderGlitch.future);
      expect(cleared.compatibleUrl, setting.compatibleUrl);
      expect(cleared.model(aiApiCompatibleGlitch), 'qwen3-local');
      expect(cleared.outputTokens, 4096);
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), _secret);
      final archive = E2eeJournalGlitch(a.journal);
      final previous = LiveSyncJournalGlitch(
        a.db,
        jsonEncode(['e2ee', server.url, 'A']),
      );
      a.db.writeTxnSync(
        () =>
            previous.records.putSync(previous.row('control', 'migrated', true)),
      );
      expect(archive.migrated, isFalse);
      final vault = runtime.e2eeVault(runtime.journal!);
      await vault.sync(snapshot: await vault.device.state());
      expect(server.value(_compatKey), isNull);
      expect(jsonEncode(server.vault), isNot(contains(_secret)));
      expect(archive.migrated, isTrue);
      expect(previous.getSync('control', 'migrated'), isNotNull);
      await a.settle();
      await a.container!
          .read(liveSyncSettingsProviderGlitch.notifier)
          .select('ai_api', false);
      await AiApiKeysGlitch.write(aiApiCompatibleGlitch, 'local-only');
      server.offline = true;
      await runtime.enableSetting('ai_api', preferServer: true);
      await a.settle();
      expect(runtime.settingStartsGlitch.value['ai_api'], true);
      expect(server.vault['version'], 1);
      await a.close();
      runtime = await a.use();
      await a.settle();
      expect(runtime.settingStartsGlitch.value['ai_api'], true);
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), 'local-only');
      server.offline = false;
      runtime.wake(immediate: true);
      await a.waitFor(
        () => runtime.settingStartsGlitch.value.isEmpty,
        'retry chose server',
      );
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), _secret);
      expect(server.vault['version'], 1);
      final beforePause = runtime.e2eeVault(runtime.journal!);
      await beforePause.disable(() => true);
      await a.settle();
      final requests = server.encryptedRequests;
      expect(requests, greaterThan(0));
      await a.close();
      runtime = await a.use();
      await a.settle();
      await AiApiKeysGlitch.write(aiApiCompatibleGlitch, 'paused-local');
      await RemoteUpscaleConfigStoreGlitch.write(
        const RemoteUpscaleConfigGlitch(
          url: 'https://assistant.example',
          token: 'paused-token',
        ),
      );
      await a.container!
          .read(aiApiProviderGlitch.notifier)
          .set(cleared.copyWith(outputTokens: 2048));
      runtime.wake(immediate: true);
      await a.waitFor(
        () => server.value('client.ai_api')?['output_tokens'] == 2048,
        'ordinary setting while paused',
      );
      await a.settle();
      expect(server.encryptedRequests, requests);
      expect(jsonEncode(server.sent), isNot(contains('paused-local')));
      expect(jsonEncode(server.sent), isNot(contains('paused-token')));
      final active = runtime.e2eeVault(runtime.journal!);
      await active.sync(
        snapshot: await active.device.state(),
        preferServer: true,
      );
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), _secret);
      final profile = a.secure[E2eeSecretsGlitch.storageKey];
      server.vault.addAll(_Server(devices: true).vault);
      final rollback = throwsA(
        isA<E2eeFailureGlitch>().having((e) => e.code, 'code', 'rollback'),
      );
      await expectLater(active.device.state(), rollback);
      expect(a.secure[E2eeSecretsGlitch.storageKey], profile);
      await active.disable(() => true);
      await expectLater(active.device.state(), rollback);
      expect(await AiApiKeysGlitch.read(aiApiCompatibleGlitch), _secret);
      expect(server.vault['generation'], 0);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
