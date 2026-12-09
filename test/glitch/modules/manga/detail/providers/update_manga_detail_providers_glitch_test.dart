import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/manga/detail/providers/update_manga_detail_providers.dart';
import 'package:mangayomi/modules/manga/download/providers/download_gate.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/chapter_cache.dart';
import 'package:mangayomi/services/get_detail.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

MManga _catalog() => MManga(
  name: 'Updated fixture',
  link: '/work',
  chapters: [
    MChapter(name: 'Chapter 2', url: '/chapter/2'),
    MChapter(name: 'Chapter 1', url: '/chapter/1'),
  ],
);

void main() {
  late Directory directory;
  late Isar db;
  late PathProviderPlatform previousPaths;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = previous;
    }
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('detail-refresh-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePaths(directory.path);
    ChapterCache().customCacheDir = Directory(p.join(directory.path, 'cache'));
    db = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        SettingsSchema,
        SourceSchema,
        UpdateSchema,
        HistorySchema,
        DownloadSchema,
      ],
      directory: directory.path,
      name: 'detail_refresh',
    );
    app.isar = db;
    db.writeTxnSync(() {
      db.settings.putSync(
        Settings()
          ..chapterPageIndexList = [ChapterPageIndex(chapterId: 10, index: 2)],
      );
      db.sources.putSync(
        Source(id: 1, name: 'Fixture', lang: 'en', isAdded: true),
      );
      final manga = Manga(
        id: 1,
        name: 'Fixture',
        sourceId: 1,
        source: 'Fixture',
        lang: 'en',
        link: '/work',
        author: '',
        artist: '',
        genre: [],
        imageUrl: '',
        status: Status.ongoing,
        description: '',
        favorite: true,
      );
      db.mangas.putSync(manga);
      final chapter = Chapter(
        id: 10,
        mangaId: 1,
        name: 'Chapter 1',
        url: '/chapter/1',
      )..manga.value = manga;
      db.chapters.putSync(chapter);
      chapter.manga.saveSync();
    });
  });
  tearDown(() async {
    for (final id in [10, 11, 12]) {
      unscheduleDownload(id);
    }
    await dbWriteQueue.run(() {});
    await db.close(deleteFromDisk: true);
    await directory.delete(recursive: true);
    ChapterCache().customCacheDir = null;
    PathProviderPlatform.instance = previousPaths;
  });

  test(
    'live catalog URLs keep independent state when old labels collide',
    () async {
      db.writeTxnSync(() {
        final second = Chapter(
          id: 11,
          mangaId: 1,
          name: 'Chapter 1',
          url: '/chapter/2',
          isRead: true,
        )..manga.value = db.mangas.getSync(1);
        db.chapters.putSync(second);
        second.manga.saveSync();
      });
      final container = ProviderContainer(
        overrides: [
          getDetailProvider.overrideWith((ref, args) async => _catalog()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(
        updateMangaDetailProvider(
          mangaId: 1,
          isInit: false,
          showToast: false,
        ).future,
      );
      expect(db.chapters.getSync(10)?.url, '/chapter/1');
      expect(db.chapters.getSync(10)?.isRead ?? false, false);
      expect(db.chapters.getSync(11)?.url, '/chapter/2');
      expect(db.chapters.getSync(11)?.isRead, true);
    },
  );
}
