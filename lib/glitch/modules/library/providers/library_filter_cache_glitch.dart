import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';

@immutable
class LibraryFilterCacheKey {
  final List<Manga> data;
  final List<Object?> options;
  final List<String> sourceIds;
  final Settings settings;
  final Set<int> downloadedIds;
  final Set<int> trackedIds;
  final int _hash;

  LibraryFilterCacheKey({
    required this.data,
    required this.options,
    required this.sourceIds,
    required this.settings,
    required this.downloadedIds,
    required this.trackedIds,
  }) : _hash = Object.hash(
         data.length,
         data.isEmpty ? 0 : identityHashCode(data.first),
         data.isEmpty ? 0 : identityHashCode(data.last),
         Object.hashAll(options),
         Object.hashAll(sourceIds),
         identityHashCode(settings),
         identityHashCode(downloadedIds),
         identityHashCode(trackedIds),
       );

  @override
  int get hashCode => _hash;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LibraryFilterCacheKey) return false;
    if (_hash != other._hash) return false;
    if (!identical(settings, other.settings) ||
        !identical(downloadedIds, other.downloadedIds) ||
        !identical(trackedIds, other.trackedIds)) {
      return false;
    }
    if (!listEquals(options, other.options) ||
        !listEquals(sourceIds, other.sourceIds)) {
      return false;
    }
    if (data.length != other.data.length) return false;
    for (var i = 0; i < data.length; i++) {
      if (!identical(data[i], other.data[i])) return false;
    }
    return true;
  }
}

class LibraryFilterCacheGlitch {
  LibraryFilterCacheGlitch._();

  static const int maxEntries = 32;

  static final LinkedHashMap<LibraryFilterCacheKey, List<Manga>> _entries =
      LinkedHashMap();

  static int hits = 0;
  static int misses = 0;

  static LibraryFilterCacheKey key({
    required List<Manga> data,
    required List<Object?> options,
    required List<String> sourceIds,
    required Settings settings,
    required Set<int> downloadedIds,
    required Set<int> trackedIds,
  }) => LibraryFilterCacheKey(
    data: data,
    options: options,
    sourceIds: sourceIds,
    settings: settings,
    downloadedIds: downloadedIds,
    trackedIds: trackedIds,
  );

  static List<Manga>? lookup(LibraryFilterCacheKey key) {
    final hit = _entries.remove(key);
    if (hit == null) {
      misses++;
      return null;
    }
    hits++;
    _entries[key] = hit;
    return hit;
  }

  static List<Manga> store(LibraryFilterCacheKey key, List<Manga> result) {
    _entries.remove(key);
    _entries[key] = result;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return result;
  }

  static int get length => _entries.length;

  @visibleForTesting
  static void clear() {
    _entries.clear();
    hits = 0;
    misses = 0;
  }
}
