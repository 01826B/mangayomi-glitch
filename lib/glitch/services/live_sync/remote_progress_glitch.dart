import 'dart:convert';

import 'package:mangayomi/glitch/repositories/live_sync_journal_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/codec_glitch.dart';
import 'package:mangayomi/models/chapter.dart';

class RemoteChapterProgressGlitch {
  const RemoteChapterProgressGlitch({required this.read, this.page});

  final bool read;

  final int? page;

  static RemoteChapterProgressGlitch? fromState(Map<String, dynamic> state) {
    if (state['deleted'] == true) return null;
    final fields = liveSyncMapGlitch(state['fields']);
    Object? field(String name) => liveSyncMapGlitch(fields[name])['value'];
    final progress = liveSyncMapGlitch(field('progress'));
    final position = progress['position'];
    final page = progress['kind'] == 'page' && position is num
        ? position.toInt() - 1
        : null;
    return RemoteChapterProgressGlitch(
      read: liveSyncMapGlitch(field('read_state'))['read'] == true,
      page: page == null || page < 0 ? null : page,
    );
  }

  Object? decide(int? localPage, {bool localRead = false}) => read
      ? (localRead ? null : 'finish')
      : page != null && page! > (localPage ?? 0)
      ? page
      : null;
}

RemoteChapterProgressGlitch? pendingChapterProgressGlitch(
  LiveSyncJournalGlitch journal,
  int chapterId,
) {
  final row = journal.getSync('apply', 'chapter/$chapterId');
  if (row == null) return null;
  final chapter = journal.db.chapters.getSync(chapterId);
  if (chapter != null && journal.itemTypeDisabled(chapter)) return null;
  return RemoteChapterProgressGlitch.fromState(
    liveSyncMapGlitch(jsonDecode(row.data)),
  );
}
