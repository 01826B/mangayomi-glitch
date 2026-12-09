import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/download_manager/download_ahead_queue_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';

Chapter _chapter(int id, {bool read = false}) =>
    Chapter(id: id, mangaId: 1, name: 'c$id', isRead: read);

Download _download(int id, {bool done = false, bool started = true}) =>
    Download(
      id: id,
      succeeded: 0,
      failed: 0,
      total: 100,
      isDownload: done,
      isStartDownload: started,
    );

Manga _manga(
  ItemType type, {
  bool favorite = true,
  bool localArchive = false,
}) => Manga(
  source: 's',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '',
  name: 'n',
  status: Status.ongoing,
  description: '',
  sourceId: 1,
  favorite: favorite,
  itemType: type,
  isLocalArchive: localArchive,
);

class _Downloads {
  final records = <int, Download>{};
  final running = <int, Completer<void>>{};
  final started = <int>[];
  final changes = StreamController<void>.broadcast();
  var peak = 0;
  late final queue = DownloadAheadQueueGlitch(
    enqueue: (chapter) async {
      records[chapter.id!] = _download(chapter.id!);
      return true;
    },
    record: (id) => records[id],
    changes: () => changes.stream,
  );

  Future<void> start(Chapter chapter) async {
    final id = chapter.id!;
    if (!scheduleDownload(id)) return;
    started.add(id);
    final done = running[id] = Completer<void>();
    if (running.length > peak) peak = running.length;
    try {
      await done.future;
    } finally {
      running.remove(id);
      unscheduleDownload(id);
    }
  }

  void finish(int id) {
    records[id] = _download(id, done: true);
    running[id]!.complete();
  }

  void fail(int id) {
    records[id] = _download(id, started: false)..failed = 1;
    running[id]!.completeError(StateError('failed'));
  }

  void cancel(int id) {
    records.remove(id);
    changes.add(null);
    running[id]?.complete();
  }

  Future<void> until(bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!ready()) {
      if (DateTime.now().isAfter(deadline)) fail0();
      await Future<void>.delayed(Duration.zero);
    }
  }

  Never fail0() => throw TimeoutException('condition not reached');
}

void main() {
  late _Downloads downloads;
  setUp(() => downloads = _Downloads());
  tearDown(() {
    for (final id in [...scheduledDownloads.value]) {
      unscheduleDownload(id);
    }
    downloads.changes.close();
  });

  test('downloads one at a time in the order requested and moves on '
      'after completion, failure and cancellation', () async {
    await downloads.queue.add([
      for (var id = 1; id <= 4; id++) _chapter(id),
    ], downloads.start);
    await downloads.until(() => downloads.started.length == 1);
    expect(downloads.started, [1]);
    expect(downloads.queue.waiting, [2, 3, 4]);
    expect(downloads.records.keys, [1, 2, 3, 4]);
    expect([2, 3, 4].every(isDownloadScheduled), isTrue);
    downloads.finish(1);
    await downloads.until(() => downloads.started.length == 2);
    expect(downloads.started, [1, 2]);
    downloads.fail(2);
    await downloads.until(() => downloads.started.length == 3);
    expect(downloads.started, [1, 2, 3]);
    downloads.cancel(3);
    await downloads.until(() => downloads.started.length == 4);
    downloads.finish(4);
    await downloads.until(() => scheduledDownloads.value.isEmpty);
    expect(downloads.started, [1, 2, 3, 4]);
    expect(downloads.peak, 1);
    expect(downloads.queue.waiting, isEmpty);
  });

  test('items added while one runs are appended, duplicates and '
      'already downloaded or queued items are skipped', () async {
    downloads.records[5] = _download(5, done: true);
    downloads.records[6] = _download(6);
    await downloads.queue.add([_chapter(1), _chapter(2)], downloads.start);
    await downloads.until(() => downloads.started.length == 1);
    await downloads.queue.add([
      _chapter(2),
      _chapter(1),
      _chapter(5),
      _chapter(6),
      _chapter(3),
    ], downloads.start);
    expect(downloads.queue.waiting, [2, 3]);
    downloads.finish(1);
    await downloads.until(() => downloads.started.length == 2);
    downloads.finish(2);
    await downloads.until(() => downloads.started.length == 3);
    downloads.finish(3);
    await downloads.until(() => scheduledDownloads.value.isEmpty);
    expect(downloads.started, [1, 2, 3]);
    expect(downloads.peak, 1);
  });

  test('an item cancelled while waiting is dropped at once and never '
      'starts', () async {
    await downloads.queue.add([
      for (var id = 1; id <= 3; id++) _chapter(id),
    ], downloads.start);
    await downloads.until(() => downloads.started.length == 1);
    downloads.records.remove(2);
    downloads.changes.add(null);
    await downloads.until(() => !isDownloadScheduled(2));
    expect(downloads.queue.waiting, [3]);
    downloads.finish(1);
    await downloads.until(() => downloads.started.length == 2);
    expect(downloads.started, [1, 3]);
    downloads.finish(3);
    await downloads.until(() => scheduledDownloads.value.isEmpty);
  });

  test('an item that comes back still queued hands the rest to the '
      'normal queue', () async {
    await downloads.queue.add([
      for (var id = 1; id <= 3; id++) _chapter(id),
    ], downloads.start);
    await downloads.until(() => downloads.started.length == 1);
    downloads.running[1]!.complete();
    await downloads.until(() => scheduledDownloads.value.isEmpty);
    expect(downloads.queue.waiting, isEmpty);
    expect(downloads.started, [1]);
    expect(downloads.records.values.every((d) => d.isStartDownload!), isTrue);
  });

  test('a download claimed by another starter is waited for', () async {
    await downloads.queue.add([_chapter(1), _chapter(2)], (chapter) async {
      if (chapter.id == 1) {
        unawaited(downloads.start(chapter));
        return;
      }
      await downloads.start(chapter);
    });
    await downloads.until(() => downloads.started.length == 1);
    await Future<void>.delayed(Duration.zero);
    expect(downloads.started, [1]);
    downloads.finish(1);
    await downloads.until(() => downloads.started.length == 2);
    downloads.finish(2);
    await downloads.until(() => scheduledDownloads.value.isEmpty);
  });

  test('only library novels and anime that are not local archives '
      'download ahead', () {
    int count(Manga? manga) =>
        downloadAheadCountGlitch(manga, novel: 3, anime: 5);
    expect(count(_manga(ItemType.novel)), 3);
    expect(count(_manga(ItemType.anime)), 5);
    expect(count(_manga(ItemType.manga)), 0);
    expect(count(_manga(ItemType.novel, favorite: false)), 0);
    expect(count(_manga(ItemType.anime, localArchive: true)), 0);
    expect(count(null), 0);
  });

  test('only the items right after the current one are selected, so '
      'reopening it does not reach further', () {
    final order = [
      _chapter(1),
      _chapter(2),
      _chapter(3, read: true),
      _chapter(4),
      _chapter(5),
      _chapter(6),
      _chapter(7),
    ];
    List<int?> select(int current, int count) => [
      for (final chapter in selectDownloadAheadGlitch(
        order,
        _chapter(current),
        count: count,
        downloads: [_download(4, done: true), _download(5)],
      ))
        chapter.id,
    ];
    expect(select(1, 2), [2]);
    expect(select(3, 2), isEmpty);
    expect(select(2, 5), [6, 7]);
    expect(select(7, 3), isEmpty);
    expect(select(99, 3), isEmpty);
    expect(select(1, 0), isEmpty);
  });
}
