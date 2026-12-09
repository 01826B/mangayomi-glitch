import 'dart:async';

import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';

int downloadAheadCountGlitch(
  Manga? manga, {
  required int novel,
  required int anime,
}) => manga == null || manga.favorite != true || (manga.isLocalArchive ?? false)
    ? 0
    : switch (manga.itemType) {
        ItemType.novel => novel,
        ItemType.anime => anime,
        _ => 0,
      };

List<Chapter> selectDownloadAheadGlitch(
  List<Chapter> readingOrder,
  Chapter current, {
  required int count,
  required Iterable<Download> downloads,
}) {
  final index = readingOrder.indexWhere((c) => c.id == current.id);
  if (index < 0 || count <= 0) return [];
  final unavailable = {
    for (final download in downloads)
      if (download.isDownload == true || download.isStartDownload == true)
        download.id,
  };
  return [
    for (final chapter in readingOrder.skip(index + 1).take(count))
      if (chapter.isRead != true && !unavailable.contains(chapter.id)) chapter,
  ];
}

typedef DownloadAheadStartGlitch = Future<void> Function(Chapter chapter);

class DownloadAheadQueueGlitch {
  DownloadAheadQueueGlitch({
    Future<bool> Function(Chapter chapter)? enqueue,
    Download? Function(int id)? record,
    Stream<void> Function()? changes,
  }) : _enqueue =
           enqueue ??
           ((chapter) async =>
               (await downloadRepository.enqueue(chapter))?.id == chapter.id),
       _record = record ?? downloadRepository.getById,
       _changes = changes ?? downloadRepository.watchPendingStarted;

  static final instance = DownloadAheadQueueGlitch();

  final Future<bool> Function(Chapter chapter) _enqueue;
  final Download? Function(int id) _record;
  final Stream<void> Function() _changes;
  final _waiting = <(Chapter, DownloadAheadStartGlitch)>[];
  Future<void> _adds = Future.value();
  StreamSubscription<void>? _watch;
  bool _running = false;

  List<int> get waiting => [for (final (chapter, _) in _waiting) chapter.id!];

  Future<void> add(Iterable<Chapter> chapters, DownloadAheadStartGlitch start) {
    final items = chapters.toList();
    return _adds = _adds.catchError((Object _) {}).then((_) async {
      for (final chapter in items) {
        final id = chapter.id!;
        final existing = _record(id);
        if (existing?.isDownload == true ||
            existing?.isStartDownload == true ||
            !scheduleDownload(id)) {
          continue;
        }
        var queued = false;
        try {
          queued = await _enqueue(chapter);
        } catch (_) {}
        if (queued) {
          _waiting.add((chapter, start));
        } else {
          unscheduleDownload(id);
        }
      }
      unawaited(_pump());
    });
  }

  bool _queued(int id) {
    final record = _record(id);
    return record?.isStartDownload == true && record?.isDownload != true;
  }

  void _prune() => _waiting.removeWhere((item) {
    final id = item.$1.id!;
    if (_queued(id)) return false;
    unscheduleDownload(id);
    return true;
  });

  void _release() {
    for (final (chapter, _) in _waiting) {
      unscheduleDownload(chapter.id);
    }
    _waiting.clear();
  }

  Future<void> _idle(int id) {
    if (!isDownloadScheduled(id)) return Future.value();
    final done = Completer<void>();
    void check() {
      if (isDownloadScheduled(id)) return;
      scheduledDownloads.removeListener(check);
      done.complete();
    }

    scheduledDownloads.addListener(check);
    return done.future;
  }

  Future<void> _pump() async {
    if (_running || _waiting.isEmpty) return;
    _running = true;
    _watch ??= _changes().listen((_) => _prune(), onError: (_) {});
    try {
      while (_waiting.isNotEmpty) {
        final (chapter, start) = _waiting.removeAt(0);
        final id = chapter.id!;
        unscheduleDownload(id);
        if (!_queued(id)) continue;
        try {
          await start(chapter);
        } catch (_) {}
        await _idle(id);
        if (_queued(id)) _release();
      }
    } finally {
      _running = false;
      unawaited(_watch?.cancel());
      _watch = null;
    }
  }
}
