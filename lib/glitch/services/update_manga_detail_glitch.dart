import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/glitch/services/library_update_concurrency_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';

bool glitchHasChapterCatalog(Manga manga) =>
    manga.chapters.isNotEmpty && (manga.lastUpdate ?? 0) > 0;

class MangaUpdateSnapshot {
  final bool _hadFetchedDetails;
  final int? _lastUpdate;
  final String? imageUrl;
  final String? name;
  final List<String>? genre;
  final String? author;
  final String? artist;
  final Status? status;
  final String? description;
  final String? link;
  final String? source;
  final String? lang;
  final ItemType? itemType;
  final int? smartUpdateDays;

  MangaUpdateSnapshot.of(Manga m)
    : _hadFetchedDetails = (m.lastUpdate ?? 0) > 0,
      _lastUpdate = m.lastUpdate,
      imageUrl = m.imageUrl,
      name = m.name,
      genre = m.genre == null ? null : List.unmodifiable(m.genre!),
      author = m.author,
      artist = m.artist,
      status = m.status,
      description = m.description,
      link = m.link,
      source = m.source,
      lang = m.lang,
      itemType = m.itemType,
      smartUpdateDays = m.smartUpdateDays;

  bool differsFrom(Manga m) {
    return (!_hadFetchedDetails && (m.lastUpdate ?? 0) > 0) ||
        imageUrl != m.imageUrl ||
        name != m.name ||
        !listEquals(genre, m.genre) ||
        author != m.author ||
        artist != m.artist ||
        status != m.status ||
        description != m.description ||
        link != m.link ||
        source != m.source ||
        lang != m.lang ||
        itemType != m.itemType ||
        smartUpdateDays != m.smartUpdateDays;
  }

  bool shouldWriteAfterChapters(
    Manga m, {
    required List<Chapter> newChapters,
    required List<Chapter> chaptersToUpdate,
    required Set<int> duplicateIds,
  }) {
    return _lastUpdate != m.lastUpdate ||
        newChapters.isNotEmpty ||
        chaptersToUpdate.isNotEmpty ||
        duplicateIds.isNotEmpty ||
        differsFrom(m);
  }
}

bool glitchChapterUnchanged(Chapter existing, MChapter chap, String url) {
  return existing.name == chap.name &&
      existing.url == url &&
      existing.scanlator == chap.scanlator &&
      existing.isFiller == chap.isFiller &&
      existing.thumbnailUrl == chap.thumbnailUrl &&
      existing.description == chap.description &&
      existing.downloadSize == chap.downloadSize &&
      existing.duration == chap.duration;
}

Set<String> claimedUrlKeysGlitch(Iterable<MChapter> chaps) => {
  for (final chap in chaps)
    if (chap.url?.trim() case final String url when url.isNotEmpty)
      url.getUrlWithoutDomain,
};

final _detailRequestsGlitch = <(int?, String), Future<MManga>>{};

bool refreshOnOpenGlitch(Ref ref) =>
    ref.read(libraryUpdateConfigGlitchProvider).refreshOnOpen;

Future<MManga> sharedDetailGlitch(
  Ref ref,
  int? sourceId,
  String url,
  Future<MManga> Function() fetch,
) => refreshOnOpenGlitch(ref)
    ? _detailRequestsGlitch[(sourceId, url)] ??= fetch().whenComplete(() {
        _detailRequestsGlitch.remove((sourceId, url));
      })
    : fetch();
