part of '../../../services/sync/sync_change_collector.dart';

Map<String, dynamic> glitchCollectWire({
  required int since,
  int? forcedUpdatedAt,
}) {
  if (forcedUpdatedAt != null) {
    final all = ChangedRows.collectAll(forcedUpdatedAt: forcedUpdatedAt);
    return _changedRowsToWire(all);
  }

  Map<String, dynamic>? settingsWire;
  final current = settingsRepository.current;
  if ((current.updatedAt ?? 0) >= since) {
    settingsWire = _settingsToWire(current);
  }
  return {
    'categories': categoryRepository
        .getChangedSince(since)
        .map(_categoryToWire)
        .toList(),
    'manga': mangaRepository
        .getChangedSince(since)
        .map((m) => _mangaToWire(m))
        .nonNulls
        .toList(),
    'chapters': chapterRepository
        .getChangedSince(since)
        .map((c) => _chapterToWire(c))
        .nonNulls
        .toList(),
    'tracks': trackRepository
        .getChangedSince(since)
        .map((t) => _trackToWire(t))
        .nonNulls
        .toList(),
    'histories': historyRepository
        .getChangedSince(since)
        .map((h) => _historyToWire(h))
        .nonNulls
        .toList(),
    'updates': updateRepository
        .getChangedSince(since)
        .map((u) => _updateToWire(u))
        .nonNulls
        .toList(),
    'settings': settingsWire,
  };
}

Map<String, dynamic> _changedRowsToWire(ChangedRows rows) => {
  'categories': rows.categories,
  'manga': rows.manga,
  'chapters': rows.chapters,
  'tracks': rows.tracks,
  'histories': rows.histories,
  'updates': rows.updates,
  'settings': rows.settings,
};

ChangedRows glitchChangedRowsFromWire(
  Map<String, dynamic> wire, {
  Map<String, dynamic>? deleted,
  List<ActionType> deletionActionsToClear = const [],
}) {
  List<Map<String, dynamic>> rows(String key) =>
      List<Map<String, dynamic>>.from((wire[key] as List?) ?? const []);
  final settings = wire['settings'];
  return ChangedRows.fromRows(
    categories: rows('categories'),
    manga: rows('manga'),
    chapters: rows('chapters'),
    tracks: rows('tracks'),
    histories: rows('histories'),
    updates: rows('updates'),
    deleted: deleted,
    settings: settings == null
        ? null
        : Map<String, dynamic>.from(settings as Map),
    deletionActionsToClear: deletionActionsToClear,
  );
}

({Map<String, dynamic>? deleted, List<ActionType> actions})
glitchCollectDeletions(Synching notifier) {
  final deleted = <String, List<int>>{};
  final actions = <ActionType>[];
  void collect(String key, ActionType action) {
    final parts = notifier.getChangedParts([action]);
    final ids = parts.map((p) => p.clientId).nonNulls.toSet().toList();
    if (ids.isNotEmpty) deleted[key] = ids;
    actions.add(action);
  }

  collect('categories', ActionType.removeCategory);
  collect('manga', ActionType.removeItem);
  collect('chapters', ActionType.removeChapter);
  collect('tracks', ActionType.removeTrack);
  collect('histories', ActionType.removeHistory);
  collect('updates', ActionType.removeUpdate);
  return (deleted: deleted.isEmpty ? null : deleted, actions: actions);
}
