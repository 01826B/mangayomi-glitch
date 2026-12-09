import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

Stream<List<Manga>> stabilizeLibraryStreamGlitch(
  Stream<List<Manga>> source, {
  Duration debounce = const Duration(milliseconds: 80),
}) {
  late StreamController<List<Manga>> controller;
  StreamSubscription<List<Manga>>? subscription;
  Timer? timer;
  var previous = <int, Manga>{};
  List<Manga>? emitted, pending;

  void emit(List<Manga> list) {
    pending = null;
    emitted = list;
    if (!controller.isClosed) controller.add(list);
  }

  void merge(List<Manga> incoming) {
    pending = null;
    final merged = <Manga>[];
    final next = <int, Manga>{};
    for (final manga in incoming) {
      final id = manga.id;
      final old = id == null ? null : previous[id];
      final kept = old != null && sameMangaGlitch(old, manga) ? old : manga;
      merged.add(kept);
      if (id != null) next[id] = kept;
    }
    previous = next;
    if (emitted == null || !_sameList(emitted!, merged)) emit(merged);
  }

  void onData(List<Manga> incoming) {
    if (emitted == null) {
      merge(incoming);
      return;
    }
    pending = incoming;
    if (timer?.isActive == true) return;
    timer = Timer(debounce, () {
      if (pending case final incoming?) merge(incoming);
    });
  }

  controller = StreamController<List<Manga>>(
    onListen: () {
      subscription = source.listen(
        onData,
        onError: controller.addError,
        onDone: () {
          timer?.cancel();
          if (pending != null) merge(pending!);
          controller.close();
        },
      );
    },
    onCancel: () {
      timer?.cancel();
      return subscription?.cancel();
    },
  );
  return controller.stream;
}

bool _sameList(List<Manga> a, List<Manga> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

bool sameMangaGlitch(Manga a, Manga b) {
  return a.id == b.id &&
      a.clientId == b.clientId &&
      a.name == b.name &&
      a.link == b.link &&
      a.imageUrl == b.imageUrl &&
      a.description == b.description &&
      a.author == b.author &&
      a.artist == b.artist &&
      a.status == b.status &&
      a.isManga == b.isManga &&
      a.itemType == b.itemType &&
      listEquals(a.genre, b.genre) &&
      a.favorite == b.favorite &&
      a.source == b.source &&
      a.lang == b.lang &&
      a.dateAdded == b.dateAdded &&
      a.lastUpdate == b.lastUpdate &&
      a.lastRead == b.lastRead &&
      listEquals(a.categories, b.categories) &&
      a.isLocalArchive == b.isLocalArchive &&
      a.customCoverFromTracker == b.customCoverFromTracker &&
      a.smartUpdateDays == b.smartUpdateDays &&
      a.updatedAt == b.updatedAt &&
      a.sourceId == b.sourceId &&
      _sameBytes(a.customCoverImage, b.customCoverImage);
}

bool _sameBytes(List<int>? a, List<int>? b) => listEquals(a, b);

const librarySettingsChurnKeysGlitch = <String>{
  'updatedAt',
  'chapterPageIndexList',
  'cookiesList',
  'userAgent',
  'updateErrorsList',
  'lastAutoLibraryUpdate',
  'downloadQueueOrder',
  'libraryLastCategoryIdMangas',
  'libraryLastCategoryIdAnime',
  'libraryLastCategoryIdNovel',
};

const librarySettingsPerMangaKeysGlitch = <String>{
  'chapterFilterBookmarkedList',
  'chapterFilterDownloadedList',
  'chapterFilterUnreadList',
  'chapterPageIndexList',
  'sortChapterList',
};

String librarySettingsSignatureGlitch(Settings settings) {
  final json = settings.toJson(includePerMangaListsGlitch: false);
  for (final key in librarySettingsChurnKeysGlitch) {
    json.remove(key);
  }
  return jsonEncode(json);
}

Stream<Settings> stabilizeSettingsStreamGlitch(Stream<Settings> source) {
  String? last;
  return source.where((settings) {
    final signature = librarySettingsSignatureGlitch(settings);
    if (signature == last) return false;
    last = signature;
    return true;
  });
}

final librarySettingsStreamGlitchProvider =
    StreamProvider.autoDispose<Settings>(
      (ref) => stabilizeSettingsStreamGlitch(settingsRepository.watch()),
    );
