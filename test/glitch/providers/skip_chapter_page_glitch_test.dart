import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/providers/skip_chapter_page_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/reader/managers/chapter_preload_manager.dart';
import 'package:mangayomi/services/get_chapter_pages.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';

void main() {
  tearDown(() => SkipChapterPageGlitch.current = false);

  List<UChapDataPreload> pages(Chapter chapter, int count) => [
    for (var i = 0; i < count; i++)
      UChapDataPreload(chapter, null, null, null, null, i, null, i),
  ];
  GetChapterPagesModel data(Chapter chapter, int count) => GetChapterPagesModel(
    path: null,
    pageUrls: [],
    isLocaleList: [],
    archiveImages: [],
    uChapDataPreload: pages(chapter, count),
    localImagePaths: [],
  );
  final previous = Chapter(id: 1, mangaId: 1, name: 'Chapter 1', url: '/1');
  final current = Chapter(id: 2, mangaId: 1, name: 'Chapter 2', url: '/2');
  final next = Chapter(id: 3, mangaId: 1, name: 'Chapter 3', url: '/3');

  for (final skip in [false, true]) {
    test('skip=$skip: transition pages between chapters', () async {
      SkipChapterPageGlitch.current = skip;
      final manager = ChapterPreloadManager()..initialize(pages(current, 4));
      expect(await manager.preloadNextChapter(data(next, 3), current), isTrue);
      final transitions = skip ? 0 : 1;
      expect(manager.pageCount, 7 + transitions);
      expect(manager.pages[4].isTransitionPage, !skip);
      expect(manager.pages[4 + transitions].chapter, same(next));

      final count = await manager.preloadPrevChapter(
        data(previous, 5),
        current,
      );
      expect(count, 5 + transitions);
      expect(manager.pages[count - 1].isTransitionPage, !skip);
      expect(manager.pages[count].chapter, same(current));
      expect(manager.pages[count - 1 - transitions].chapter, same(previous));

      expect(manager.addLastChapterTransition(next), isTrue);
      expect(manager.pages.last.isLastChapter, isTrue);
      expect(
        manager.pages.map((page) => page.pageIndex),
        List.generate(manager.pageCount, (i) => i),
      );
      await manager.dispose();
    });
  }
}
