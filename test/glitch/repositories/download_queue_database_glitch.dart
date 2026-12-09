import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';

class DownloadQueueDatabaseGlitch {
  late Directory directory;
  late Isar isar;

  DownloadQueueDatabaseGlitch() {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await Isar.initializeIsarCore(download: true);
    });
    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'mangayomi-download-queue-glitch-',
      );
      await open();
      isar.writeTxnSync(() => isar.settings.putSync(Settings(id: 227)));
    });
    tearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
  }

  Future<void> open() async {
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        DownloadSchema,
        SettingsSchema,
        SourceSchema,
      ],
      directory: directory.path,
      name: 'download_queue_glitch_test',
    );
    app.isar = isar;
  }

  Future<void> reopen() async {
    await isar.close();
    await open();
  }
}
