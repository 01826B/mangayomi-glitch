import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/providers/download_ahead_glitch.dart';
import 'package:mangayomi/glitch/services/download_manager/download_ahead_queue_glitch.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

void downloadAheadGlitch(BuildContext context, int? chapterId) {
  if (chapterId == null) return;
  final ProviderContainer container;
  try {
    container = ProviderScope.containerOf(context, listen: false);
  } on StateError {
    return;
  }
  () async {
    await DownloadAheadGlitch.novel.load();
    await DownloadAheadGlitch.anime.load();
    final novel = DownloadAheadGlitch.novel.current;
    final anime = DownloadAheadGlitch.anime.current;
    if (novel <= 0 && anime <= 0) return;
    final chapter = chapterRepository.findByIdSync(chapterId);
    if (chapter == null) return;
    if (!chapter.manga.isLoaded) chapter.manga.loadSync();
    final manga = chapter.manga.value;
    final count = downloadAheadCountGlitch(manga, novel: novel, anime: anime);
    if (count <= 0) return;
    await DownloadAheadQueueGlitch.instance.add(
      selectDownloadAheadGlitch(
        manga!.getChapterListForReading(),
        chapter,
        count: count,
        downloads: downloadRepository.getAll(),
      ),
      (next) {
        final provider = downloadChapterProvider(chapter: next);
        container.invalidate(provider);
        return container.read(provider.future);
      },
    );
  }().catchError((Object _) {});
}
