import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/backup_password_fallback.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/glitch/models/live_sync_record_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/glitch/models/sync_chapter_alias_glitch.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/tracker_library_cache.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/glitch/services/live_sync/cleanup_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/codec_glitch.dart';
import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/main.dart' as app;

void main() {
  final dir = Platform.environment['DIAG_DB_DIR'];
  test('live sync diagnostic dump', () async {
    if (dir == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    final db = await Isar.open(
      [
        MangaSchema,
        LiveSyncRecordGlitchSchema,
        ChangedPartSchema,
        ChapterSchema,
        SyncChapterAliasGlitchSchema,
        CategorySchema,
        CustomButtonSchema,
        UpdateSchema,
        HistorySchema,
        DownloadSchema,
        SourceSchema,
        SettingsSchema,
        TrackPreferenceSchema,
        TrackSchema,
        SyncPreferenceSchema,
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
        BackupPasswordFallbackSchema,
        TrackerLibraryCacheSchema,
      ],
      directory: dir,
      name: 'mangayomiDb',
    );
    app.isar = db;
    final out = StringBuffer();
    final rows = db.liveSyncRecordGlitchs.where().findAllSync();
    final byScopeKind = <String, int>{};
    for (final r in rows) {
      byScopeKind.update(
        '${r.scope} | ${r.kind}',
        (v) => v + 1,
        ifAbsent: () => 1,
      );
    }
    out.writeln('records: ${rows.length}');
    for (final e in byScopeKind.entries) {
      out.writeln('  ${e.value}\t${e.key}');
    }
    for (final r in rows.where(
      (r) => r.kind == 'excluded' || r.kind == 'conflict',
    )) {
      out.writeln(
        '\n== ${r.kind} id=${r.id} entity=${r.entity} sealed=${r.sealed} urgent=${r.urgent}',
      );
      final data = liveSyncMapGlitch(jsonDecode(r.data));
      out.writeln(const JsonEncoder.withIndent('  ').convert(data));
      final local = data['local'];
      if (local is String) {
        final id = int.tryParse(local.split('/').last) ?? -1;
        final journal = LiveSyncJournalGlitch(db, r.scope);
        final cleanup = LiveSyncCleanupGlitch(journal);
        if (local.startsWith('chapter/')) {
          final c = db.chapters.getSync(id);
          out.writeln('chapter exists: ${c != null}');
          if (c != null) {
            out.writeln(
              '  name=${c.name} url=${c.url} mangaId=${c.mangaId} archivePath=${c.archivePath} clientId=${c.clientId}',
            );
            final parent = db.mangas.getSync(c.mangaId ?? -1);
            out.writeln(
              '  parent manga exists: ${parent != null} name=${parent?.name} sourceId=${parent?.sourceId} source=${parent?.source} lang=${parent?.lang} favorite=${parent?.favorite} link=${parent?.link}',
            );
            if (parent != null) {
              out.writeln(
                '  source row exists: ${db.sources.getSync(parent.sourceId ?? -1) != null}; local source record: ${journal.getSync('local', 'source/${parent.sourceId}') != null}',
              );
              final raw = LiveSyncJournalGlitch.value(parent);
              out.writeln('  parent value: ${jsonEncode(raw)}');
              for (final u in [raw['link'] as String? ?? '', c.url ?? '']) {
                try {
                  out.writeln(
                    '  normalize("$u") = ${normalizeLiveSyncURLGlitch(u)}',
                  );
                } on LiveSyncErrorGlitch catch (e) {
                  out.writeln('  normalize("$u") FAILED ${e.code}');
                }
              }
            } else {
              out.writeln(
                '  local work record: ${journal.getSync('local', 'work/${c.mangaId}')?.data}',
              );
            }
            out.writeln('  download row: ${db.downloads.getSync(id) != null}');
            for (final k in [
              'server',
              'remote',
              'outbox',
              'local',
              'mapping',
            ]) {
              final n = journal.records
                  .where()
                  .entityEqualTo(local)
                  .filter()
                  .kindEqualTo(k)
                  .countSync();
              out.writeln('  records kind=$k for entity: $n');
            }
            final hist = db.historys
                .filter()
                .chapterIdEqualTo(id)
                .findAllSync();
            out.writeln(
              '  histories for chapter: ${hist.map((h) => h.id).toList()}',
            );
          }
        } else if (local.startsWith('history/')) {
          final h = db.historys.getSync(id);
          out.writeln(
            'history exists: ${h != null} chapterId=${h?.chapterId} chapterLinkLoaded=${h?.chapter.value != null} mangaId=${h?.mangaId}',
          );
          if (h != null && h.chapterId != null) {
            out.writeln(
              '  chapter exists: ${db.chapters.getSync(h.chapterId!) != null}',
            );
          }
          for (final k in ['server', 'remote', 'outbox', 'local', 'mapping']) {
            final n = journal.records
                .where()
                .entityEqualTo(local)
                .filter()
                .kindEqualTo(k)
                .countSync();
            out.writeln('  records kind=$k for entity: $n');
          }
        } else if (local.startsWith('work/')) {
          final m = db.mangas.getSync(id);
          out.writeln(
            'manga exists: ${m != null} name=${m?.name} favorite=${m?.favorite} sourceId=${m?.sourceId} link=${m?.link} updatedAt=${m?.updatedAt} chapters=${m?.chapters.length}',
          );
          for (final k in [
            'server',
            'remote',
            'outbox',
            'local',
            'mapping',
            'superseded',
          ]) {
            final rs = journal.records
                .where()
                .entityEqualTo(local)
                .filter()
                .kindEqualTo(k)
                .findAllSync();
            out.writeln('  records kind=$k for entity: ${rs.length}');
            for (final x in rs.take(3)) {
              out.writeln(
                '    id=${x.id} data=${x.data.length > 600 ? x.data.substring(0, 600) : x.data}',
              );
            }
          }
          final chapterRows = db.chapters
              .filter()
              .mangaIdEqualTo(id)
              .findAllSync();
          out.writeln(
            '  local chapters for manga: ${chapterRows.length}; read=${chapterRows.where((c) => c.isRead == true).length}',
          );
          final hist = db.historys.filter().mangaIdEqualTo(id).findAllSync();
          out.writeln('  histories for manga: ${hist.length}');
          if (m != null) {
            final remote = journal.getSync('remote', local);
            final retry = journal.row(
              'outbox',
              local,
              {
                ...liveSyncMapGlitch(data['event']),
                'id': 'diag-retry',
                'after': LiveSyncJournalGlitch.value(m),
                'before': null,
                'predecessor': null,
                'basis': remote == null ? null : jsonDecode(remote.data),
                if (m.favorite == true) 'readd': true,
              }..remove('mutations'),
            );
            try {
              final prepared = db.writeTxnSync(
                () => LiveSyncCodecGlitch(journal).prepare(retry),
              );
              final ms = prepared['mutations'] as List;
              out.writeln(
                '  retry prepare OK: ${ms.length} mutations; first=${ms.first['operation']}/${ms.first['field']} gen=${ms.first['generation']}; rest gens=${ms.skip(1).map((x) => x['generation']).toSet()}',
              );
            } on LiveSyncErrorGlitch catch (e) {
              out.writeln('  retry prepare FAILED: ${e.code}');
            }
          }
        } else {
          out.writeln('other local key');
        }
        final plan = cleanup.preview();
        out.writeln(
          'cleanup preview for scope: chapters=${plan.chapters.length} histories=${plan.histories.length} stale=${plan.staleRecords.length} protectedDownloads=${plan.protectedDownloads}',
        );
      }
    }
    File('$dir/diag.txt').writeAsStringSync(out.toString());
    // ignore: avoid_print
    print(out);
    await db.close();
  });
}
