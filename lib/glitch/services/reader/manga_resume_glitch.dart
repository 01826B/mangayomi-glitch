import 'dart:async';

import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

int mangaResumePageGlitch(Chapter chapter, {required bool incognito}) {
  if (incognito || (chapter.isRead != true && chapter.lastPageRead == '1')) {
    return 0;
  }
  for (final saved
      in settingsRepository.current.chapterPageIndexList ??
          <ChapterPageIndex>[]) {
    if (saved.chapterId == chapter.id) return saved.index ?? 0;
  }
  return 0;
}

void saveCompletedMangaPageGlitch(
  Chapter chapter,
  int index, {
  required bool save,
  required bool incognito,
}) {
  if (!save || incognito || chapter.isRead != true || index < 0) return;
  unawaited(
    settingsRepository.updateLocalState((settings) {
      settings.chapterPageIndexList = [
        for (final saved
            in settings.chapterPageIndexList ?? <ChapterPageIndex>[])
          if (saved.chapterId != chapter.id) saved,
        if (index > 0)
          ChapterPageIndex()
            ..chapterId = chapter.id
            ..index = index,
      ];
    }),
  );
}
