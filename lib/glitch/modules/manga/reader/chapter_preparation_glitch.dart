part of '../../../../modules/manga/reader/managers/chapter_preload_manager.dart';

final _preparingPagesGlitch = Expando<bool>();
final _pageReadersGlitch = Expando<int>();

extension ChapterPreparationGlitch on ChapterPreloadManager {
  void retainPagesGlitch(Iterable<UChapDataPreload> pages) {
    for (final page in pages) {
      if (page.isTransitionPage || !_ownedPagesGlitch.add(page)) continue;
      _pageReadersGlitch[page] = (_pageReadersGlitch[page] ?? 0) + 1;
    }
  }

  void releasePageGlitch(UChapDataPreload page) {
    if (_ownedPagesGlitch.remove(page)) {
      _pageReadersGlitch[page] = (_pageReadersGlitch[page] ?? 1) - 1;
    }
    if ((_pageReadersGlitch[page] ?? 0) > 0) return;
    _pageReadersGlitch[page] = null;
    page.archiveImage = null;
    releaseArchiveBytesGlitch(page);
    releaseDecodedPageGlitch(page);
    page.resolvedFilePath = null;
  }

  int stageChapterGlitch(
    Chapter current,
    Chapter next, {
    bool leading = false,
  }) {
    if (_pages.any(
      (p) =>
          _preparingPagesGlitch[p] == true &&
          p.chapter?.id == current.id &&
          p.nextChapter?.id == next.id,
    )) {
      return 0;
    }
    final page = createTransitionPage(
      currentChapter: current,
      nextChapter: next,
      mangaName: current.manga.value?.name ?? '',
    );
    _preparingPagesGlitch[page] = true;
    leading ? _pages.insert(0, page) : _pages.add(page);
    for (var i = 0; i < _pages.length; i++) {
      _pages[i].pageIndex = i;
    }
    onPagesUpdated?.call();
    return 1;
  }

  int removeStageGlitch(Chapter current, Chapter next) {
    final before = _pages.length;
    _pages.removeWhere(
      (p) =>
          _preparingPagesGlitch[p] == true &&
          p.chapter?.id == current.id &&
          p.nextChapter?.id == next.id,
    );
    return before - _pages.length;
  }
}
