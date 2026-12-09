import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/glitch/modules/novel/novel_chapter_boundary_glitch.dart';
import 'package:mangayomi/glitch/services/novel_defaults_glitch.dart';

ScrollMetrics metrics(double pixels, {double max = 1000}) => FixedScrollMetrics(
  minScrollExtent: 0,
  maxScrollExtent: max,
  pixels: pixels,
  viewportDimension: 500,
  axisDirection: AxisDirection.down,
  devicePixelRatio: 1,
);

void main() {
  late NovelChapterBoundaryGlitch boundary;
  late BuildContext context;
  setUp(() => boundary = NovelChapterBoundaryGlitch());
  tearDown(() => boundary.dispose());

  testWidgets('a bounce past the end shows the next boundary once', (
    tester,
  ) async {
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    bool send(ScrollNotification n) =>
        boundary.handle(n, hasPrevious: true, hasNext: true);
    send(ScrollStartNotification(metrics: metrics(900), context: context));
    send(
      ScrollUpdateNotification(
        metrics: metrics(1030),
        context: context,
        scrollDelta: 30,
        dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
      ),
    );
    send(
      ScrollUpdateNotification(
        metrics: metrics(1060),
        context: context,
        scrollDelta: 30,
        dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
      ),
    );
    expect(boundary.shown.value, isNull);
    expect(
      send(ScrollEndNotification(metrics: metrics(1000), context: context)),
      true,
    );
    expect(boundary.shown.value, true);
    expect(
      send(ScrollEndNotification(metrics: metrics(1000), context: context)),
      false,
    );
  });

  testWidgets(
    'clamped overscroll at the start shows the previous boundary only when one exists',
    (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      for (final hasPrevious in [false, true]) {
        bool send(ScrollNotification n) =>
            boundary.handle(n, hasPrevious: hasPrevious, hasNext: true);
        send(ScrollStartNotification(metrics: metrics(0), context: context));
        send(
          OverscrollNotification(
            metrics: metrics(0),
            context: context,
            overscroll: -30,
            dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
          ),
        );
        send(
          OverscrollNotification(
            metrics: metrics(0),
            context: context,
            overscroll: -30,
            dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
          ),
        );
        expect(
          send(ScrollEndNotification(metrics: metrics(0), context: context)),
          hasPrevious,
        );
        expect(boundary.shown.value, hasPrevious ? false : null);
      }
    },
  );

  testWidgets(
    'a bounce that springs back before the end notification still counts',
    (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      bool send(ScrollNotification n) =>
          boundary.handle(n, hasPrevious: true, hasNext: true);
      final drag = DragUpdateDetails(globalPosition: Offset.zero);
      send(ScrollStartNotification(metrics: metrics(1000), context: context));
      send(
        ScrollUpdateNotification(
          metrics: metrics(1070),
          context: context,
          scrollDelta: 70,
          dragDetails: drag,
        ),
      );
      send(
        ScrollUpdateNotification(
          metrics: metrics(1030),
          context: context,
          scrollDelta: -40,
        ),
      );
      send(
        ScrollUpdateNotification(
          metrics: metrics(1000),
          context: context,
          scrollDelta: -30,
        ),
      );
      expect(
        send(ScrollEndNotification(metrics: metrics(1000), context: context)),
        true,
      );
      expect(boundary.shown.value, true);
    },
  );

  testWidgets(
    'dragging back inside the range before release cancels the pull',
    (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      bool send(ScrollNotification n) =>
          boundary.handle(n, hasPrevious: true, hasNext: true);
      final drag = DragUpdateDetails(globalPosition: Offset.zero);
      send(ScrollStartNotification(metrics: metrics(1000), context: context));
      send(
        ScrollUpdateNotification(
          metrics: metrics(1070),
          context: context,
          scrollDelta: 70,
          dragDetails: drag,
        ),
      );
      send(
        ScrollUpdateNotification(
          metrics: metrics(900),
          context: context,
          scrollDelta: -170,
          dragDetails: drag,
        ),
      );
      expect(
        send(ScrollEndNotification(metrics: metrics(900), context: context)),
        false,
      );
      expect(boundary.shown.value, isNull);
    },
  );

  testWidgets('a short pull does not open a boundary', (tester) async {
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    bool send(ScrollNotification n) =>
        boundary.handle(n, hasPrevious: true, hasNext: true);
    send(ScrollStartNotification(metrics: metrics(1000), context: context));
    send(
      ScrollUpdateNotification(
        metrics: metrics(1020),
        context: context,
        scrollDelta: 20,
        dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
      ),
    );
    expect(
      send(ScrollEndNotification(metrics: metrics(1000), context: context)),
      false,
    );
    expect(boundary.shown.value, isNull);
  });

  test('continuous taps: past the edge shows the overlay, again proceeds or dismisses', () {
    final scroll = ScrollController();
    final pages = PageController();
    final proceeded = <bool>[];
    boundary.proceed = proceeded.add;
    expect(
      boundary.tap(
        100,
        continuous: true,
        scroll: scroll,
        pages: pages,
        hasPrevious: true,
        hasNext: true,
      ),
      false,
      reason: 'no clients attached',
    );
    boundary.shown.value = true;
    expect(
      boundary.tap(
        -100,
        continuous: true,
        scroll: scroll,
        pages: pages,
        hasPrevious: true,
        hasNext: true,
      ),
      true,
    );
    expect(boundary.shown.value, isNull, reason: 'moving back dismisses');
    boundary.shown.value = true;
    expect(
      boundary.tap(
        100,
        continuous: true,
        scroll: scroll,
        pages: pages,
        hasPrevious: true,
        hasNext: true,
      ),
      true,
    );
    expect(proceeded, [true]);
  });

  test('page modes: boundary pages are real pages around the content', () {
    final scroll = ScrollController();
    final pages = PageController();
    final proceeded = <bool>[];
    boundary.proceed = proceeded.add;
    bool tap(double value) => boundary.tap(
      value,
      continuous: false,
      scroll: scroll,
      pages: pages,
      hasPrevious: true,
      hasNext: true,
    );
    expect(boundary.pageCount(10, hasPrevious: false, hasNext: true), 11);
    expect(boundary.pageCount(10, hasPrevious: false, hasNext: false), 10);
    expect(boundary.lead, isFalse);
    expect(boundary.contentIndex(9, 10), 9);
    expect(boundary.contentIndex(10, 10), isNull, reason: 'trailing boundary');
    expect(boundary.pageChanged(10, 10), isNull);
    expect(boundary.shown.value, true);
    expect(tap(100), true);
    expect(proceeded, [true]);
    expect(
      tap(-100),
      false,
      reason: 'a backward step from the boundary is an ordinary page turn',
    );
    expect(boundary.pageChanged(9, 10), 9);
    expect(boundary.shown.value, isNull);
    expect(boundary.pageCount(10, hasPrevious: true, hasNext: true), 12);
    expect(boundary.lead, isTrue);
    final fresh = NovelChapterBoundaryGlitch()
      ..proceed = proceeded.add
      ..paged = true;
    expect(fresh.pageCount(10, hasPrevious: true, hasNext: true), 12);
    expect(
      fresh.tap(
        -100,
        continuous: false,
        scroll: scroll,
        pages: pages,
        hasPrevious: true,
        hasNext: true,
      ),
      false,
      reason: 'a fresh chapter opens on content, not on the lead page',
    );
    expect(proceeded, [true]);
    fresh.dispose();
    expect(boundary.contentIndex(0, 10), isNull);
    expect(boundary.contentIndex(1, 10), 0);
    expect(boundary.contentIndex(11, 10), isNull);
    expect(boundary.pageChanged(0, 10), isNull);
    expect(boundary.shown.value, false, reason: 'the leading page');
    expect(tap(100), false, reason: 'forward from the lead is a page turn');
    expect(tap(-100), true);
    expect(proceeded, [true, false]);
    expect(boundary.pageChanged(1, 10), 0);
    expect(boundary.shown.value, isNull);
    expect(boundary.pageChanged(11, 10), isNull);
    expect(boundary.shown.value, true);
  });

  group('with the chapter page skipped', () {
    setUp(
      () => NovelDefaultsGlitch.current = const NovelDefaultsConfigGlitch(
        skipChapterPage: true,
      ),
    );
    tearDown(
      () => NovelDefaultsGlitch.current = NovelDefaultsConfigGlitch.defaults,
    );

    test('page modes add no boundary pages and jump from the edges', () {
      final went = <bool>[];
      boundary.proceed = went.add;
      expect(boundary.pageCount(3, hasPrevious: true, hasNext: true), 3);
      expect(boundary.lead, isFalse);
      expect(boundary.contentIndex(0, 3), 0);
      bool tap(double value) => boundary.tap(
        value,
        continuous: false,
        scroll: ScrollController(),
        pages: PageController(),
        hasPrevious: true,
        hasNext: true,
      );
      expect(boundary.pageChanged(1, 3), 1);
      expect(tap(100), isFalse);
      expect(tap(-100), isFalse);
      expect(boundary.pageChanged(2, 3), 2);
      expect(tap(100), isTrue);
      expect(boundary.pageChanged(0, 3), 0);
      expect(tap(-100), isTrue);
      expect(went, [true, false]);
      expect(boundary.shown.value, isNull);
    });

    testWidgets('a pull past the end jumps without showing a page', (
      tester,
    ) async {
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      final went = <bool>[];
      boundary.proceed = went.add;
      bool send(ScrollNotification n) =>
          boundary.handle(n, hasPrevious: true, hasNext: true);
      send(ScrollStartNotification(metrics: metrics(900), context: context));
      send(
        ScrollUpdateNotification(
          metrics: metrics(1060),
          context: context,
          scrollDelta: 60,
          dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
        ),
      );
      expect(
        send(ScrollEndNotification(metrics: metrics(1000), context: context)),
        isTrue,
      );
      expect(went, [true]);
      expect(boundary.shown.value, isNull);
    });
  });

  test('the previous chapter opens at its end exactly once', () {
    final chapter = Chapter(
      id: 5,
      mangaId: 1,
      name: 'c5',
      lastPageRead: '0.25',
    );
    expect(NovelChapterBoundaryGlitch.initialProgress(chapter), '0.25');
    NovelChapterBoundaryGlitch.openAtBoundary(chapter, next: false);
    expect(
      NovelChapterBoundaryGlitch.initialProgress(
        Chapter(id: 6, mangaId: 1, name: 'c6'),
      ),
      isNot('1'),
    );
    expect(NovelChapterBoundaryGlitch.initialProgress(chapter), '1');
    expect(NovelChapterBoundaryGlitch.initialProgress(chapter), '0.25');
  });
}
