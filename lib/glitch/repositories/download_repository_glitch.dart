import 'package:mangayomi/glitch/repositories/novel_translation_store_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/db.dart';

Future<void> deleteDownloadsGlitch(List<int> ids) => dbWriteQueue.run(() async {
  final novels = <Chapter>[];
  for (final id in ids) {
    final entry = isar.downloads.getSync(id);
    if (entry == null) continue;
    final chapter = isar.chapters.getSync(id);
    if (chapter?.mangaId != null &&
        isar.mangas.getSync(chapter!.mangaId!)?.itemType == ItemType.novel) {
      novels.add(chapter);
    }
  }
  isar.writeTxnSync(() {
    for (final id in ids) {
      isar.downloads.deleteSync(id);
    }
  });
  for (final chapter in novels) {
    await novelTranslationStoreGlitch.removeChapter(
      chapter.mangaId!,
      chapter.id!,
    );
  }
});
