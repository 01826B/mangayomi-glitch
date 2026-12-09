import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';

Future<bool> backfillClientIdsGlitch(Isar db, int Function() generateId) =>
    dbWriteQueue.run(() {
      db.writeTxnSync(() {
        for (final row in db.categorys.where().clientIdIsNull().findAllSync()) {
          db.categorys.liveGlitch.putSync(row..clientId = generateId());
        }
        for (final row in db.mangas.where().clientIdIsNull().findAllSync()) {
          db.mangas.liveGlitch.putSync(row..clientId = generateId());
        }
        for (final row in db.chapters.where().clientIdIsNull().findAllSync()) {
          db.chapters.liveGlitch.putSync(row..clientId = generateId());
        }
        for (final row in db.tracks.where().clientIdIsNull().findAllSync()) {
          db.tracks.putSync(row..clientId = generateId());
        }
        for (final row in db.historys.where().clientIdIsNull().findAllSync()) {
          db.historys.liveGlitch.putSync(row..clientId = generateId());
        }
        for (final row in db.updates.where().clientIdIsNull().findAllSync()) {
          db.updates.putSync(row..clientId = generateId());
        }
      });
      return true;
    });
