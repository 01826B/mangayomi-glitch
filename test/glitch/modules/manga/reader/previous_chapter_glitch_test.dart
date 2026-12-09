import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/reader/managers/chapter_preload_manager.dart';
import 'package:mangayomi/glitch/modules/manga/reader/previous_chapter_gesture_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/reader_motion_glitch.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/utils/reader_page_index_math.dart';
import 'package:mangayomi/services/get_chapter_pages.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

void main() {
  for (final continuous in [false, true]) {
    for (final axis in Axis.values) {
      for (final reverse in [false, true]) {
        testWidgets(
          'previous edge: continuous=$continuous $axis reverse=$reverse',
          (tester) async {
            final gesture = PreviousChapterGestureGlitch();
            var opens = 0;
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (gesture.handle(notification)) opens++;
                      return false;
                    },
                    child: continuous
                        ? SuperListView.builder(
                            scrollDirection: axis,
                            reverse: reverse,
                            physics: const ClampingScrollPhysics(),
                            itemCount: 3,
                            itemBuilder: (_, i) => SizedBox(
                              width: 800,
                              height: 600,
                              child: Text('Page $i'),
                            ),
                          )
                        : PageView.builder(
                            scrollDirection: axis,
                            reverse: reverse,
                            physics: GlitchReaderMotion.pagePhysics(
                              zoomed: false,
                            ),
                            pageSnapping: false,
                            itemCount: 3,
                            itemBuilder: (_, i) =>
                                Center(child: Text('Page $i')),
                          ),
                  ),
                ),
              ),
            );
            final finder = find.byType(Scrollable).first;
            final backwards = axis == Axis.vertical
                ? Offset(0, reverse ? -180 : 180)
                : Offset(reverse ? -180 : 180, 0);
            await tester.drag(finder, backwards);
            await tester.pumpAndSettle();
            expect(opens, 1);
            await tester.drag(finder, -backwards * 4);
            await tester.pumpAndSettle();
            expect(opens, 1);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }

  testWidgets(
    'ballistic overscroll and small edge drags do not open a chapter',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      );
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 100,
        pixels: 0,
        viewportDimension: 100,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      );
      final gesture = PreviousChapterGestureGlitch();
      gesture.handle(
        OverscrollNotification(
          metrics: metrics,
          context: context,
          overscroll: -100,
        ),
      );
      expect(
        gesture.handle(
          ScrollEndNotification(metrics: metrics, context: context),
        ),
        isFalse,
      );
      gesture.handle(
        OverscrollNotification(
          metrics: metrics,
          context: context,
          overscroll: -10,
          dragDetails: DragUpdateDetails(
            delta: const Offset(0, 10),
            globalPosition: Offset.zero,
          ),
        ),
      );
      expect(
        gesture.handle(
          ScrollEndNotification(metrics: metrics, context: context),
        ),
        isFalse,
      );
    },
  );

  test('prepend preserves current pages and previous final spread, without duplicates', () async {
    final previous = Chapter(id: 1, mangaId: 1, name: 'Chapter 1', url: '/1');
    final current = Chapter(id: 2, mangaId: 1, name: 'Chapter 2', url: '/2');
    List<UChapDataPreload> pages(Chapter chapter, int count) => [
      for (var i = 0; i < count; i++)
        UChapDataPreload(chapter, null, null, null, null, i, null, i)
          ..loadedWidth = 600
          ..loadedHeight = 900,
    ];
    final currentPages = pages(current, 4);
    final data = GetChapterPagesModel(
      path: null,
      pageUrls: [],
      isLocaleList: [],
      archiveImages: [],
      uChapDataPreload: pages(previous, 5),
      localImagePaths: [],
    );
    final manager = ChapterPreloadManager()..initialize(currentPages);
    final count = await manager.preloadPrevChapter(data, current);
    expect(count, 6);
    expect(manager.pages[count], same(currentPages.first));
    expect(manager.pages[count - 1].nextChapter, same(current));
    for (final doublePage in [false, true]) {
      for (final singleFirst in [false, true]) {
        final math = ReaderPageIndexMath(
          isDoublePageActive: doublePage,
          singleFirst: singleFirst,
          pageCount: manager.pageCount,
          pages: manager.pages,
        );
        final spread = math.spreads[math.actualToPageViewIndex(count - 2)];
        final boundaryIndex = math.actualToPageViewIndex(count - 1);
        expect(math.spreads[boundaryIndex].firstIndex, count - 1);
        expect(math.spreads[boundaryIndex].secondIndex, isNull);
        expect(math.spreads[boundaryIndex - 1], spread);
        expect([spread.firstIndex, spread.secondIndex], contains(count - 2));
        expect(manager.pages[spread.firstIndex].chapter, same(previous));
        final currentSpread = math.spreads[math.actualToPageViewIndex(count)];
        expect(currentSpread.firstIndex, count);
      }
    }
    expect(await manager.preloadPrevChapter(data, current), 0);
    expect(manager.pageCount, 10);
    expect(
      manager.pages.map((page) => page.pageIndex),
      List.generate(10, (i) => i),
    );
    await manager.dispose();
  });
}
