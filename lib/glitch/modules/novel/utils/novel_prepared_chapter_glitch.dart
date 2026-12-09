import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/services/get_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';

final novelChapterContentProviderGlitch = FutureProvider.autoDispose
    .family<(String, EpubNovel?), int>((ref, id) async {
      final result = await ref.watch(
        getHtmlContentProvider(chapter: chapterRepository.getById(id)).future,
      );
      if (!ref.mounted) return result;
      final keep = ref.keepAlive();
      ref.onCancel(keep.close);
      final expiry = Timer(const Duration(seconds: 2), keep.close);
      ref.onDispose(expiry.cancel);
      return result;
    });

final novelPreparedChapterProviderGlitch = Provider.autoDispose((ref) {
  return NovelPreparedChapterGlitch();
});

class NovelPreparedChapterGlitch {
  final paginations = <Object, NovelPaginationResult>{};
  final _translations = <Object, String>{};
  final _chapterIds = <Object, int>{};

  NovelPaginationResult? pagesFor(Object key) => paginations[key];
  String? translationFor(Object key) => _translations[key];

  void savePages(
    Object key,
    NovelPaginationResult result, {
    required int chapterId,
  }) {
    _chapterIds[key] = chapterId;
    paginations.remove(key);
    paginations[key] = result;
    while (paginations.length > 2) {
      _chapterIds.remove(paginations.keys.first);
      paginations.remove(paginations.keys.first);
    }
  }

  void saveTranslation(Object key, String html, {required int chapterId}) {
    _chapterIds[key] = chapterId;
    _translations.remove(key);
    _translations[key] = html;
    while (_translations.length > 2) {
      _chapterIds.remove(_translations.keys.first);
      _translations.remove(_translations.keys.first);
    }
  }

  void clearTranslation() {
    _chapterIds.clear();
    _translations.clear();
    paginations.clear();
  }

  void discardChapter(int id) {
    for (final key in _chapterIds.keys.toList()) {
      if (_chapterIds[key] != id) continue;
      paginations.remove(key);
      _translations.remove(key);
      _chapterIds.remove(key);
    }
  }
}
