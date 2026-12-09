import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/novel/novel_chapter_host_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/novel_route_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/glitch/modules/novel/novel_chapter_boundary_glitch.dart';

class _Page extends StatelessWidget {
  const _Page(this.id);
  final int id;
  @override
  Widget build(BuildContext context) {
    novelChapterReadyGlitch(context, id);
    return TextButton(
      key: ValueKey('page-$id'),
      onPressed: () => novelChapterHostGlitch(
        context,
        Chapter(id: id + 1, mangaId: 1, name: 'c${id + 1}'),
        true,
      ),
      child: Text('chapter $id'),
    );
  }
}

void main() {
  testWidgets('next slides in from the right, previous from the left', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NovelChapterHostGlitch(chapterId: 1, builder: _Page.new),
      ),
    );
    expect(find.text('chapter 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('chapter 1'), findsOneWidget);
    expect(find.text('chapter 2'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('chapter 2')).dx,
      greaterThan(tester.getTopLeft(find.text('chapter 1')).dx),
    );
    await tester.pumpAndSettle();
    expect(find.text('chapter 1'), findsNothing);
    expect(find.text('chapter 2'), findsOneWidget);
    final context = tester.element(find.byKey(const ValueKey('page-2')));
    expect(
      novelChapterHostGlitch(
        context,
        Chapter(id: 1, mangaId: 1, name: 'c1'),
        false,
      ),
      isTrue,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester.getTopLeft(find.text('chapter 1')).dx,
      lessThan(tester.getTopLeft(find.text('chapter 2')).dx),
    );
    await tester.pumpAndSettle();
    expect(find.text('chapter 1'), findsOneWidget);
    expect(find.text('chapter 2'), findsNothing);
  });

  testWidgets('waits for layout and retains both readers through the slide', (
    tester,
  ) async {
    final keys = {
      for (final id in [1, 2, 3]) id: GlobalKey<_PreparedPageState>(),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: NovelChapterHostGlitch(
          chapterId: 1,
          builder: (id) => _PreparedPage(key: keys[id], id: id),
        ),
      ),
    );
    final first = keys[1]!.currentState!;
    novelChapterHostGlitch(
      first.context,
      Chapter(id: 2, mangaId: 1, name: 'c2'),
      true,
    );
    await tester.pump();
    final second = keys[2]!.currentState!;
    expect(keys[1]!.currentState, same(first));
    expect(find.text('chapter 1'), findsOneWidget);
    expect(find.text('loading 2'), findsNothing);
    expect(novelChapterInteractiveGlitch(first.context, 1), isFalse);
    expect(novelChapterInteractiveGlitch(second.context, 2), isFalse);
    novelChapterHostGlitch(
      first.context,
      Chapter(id: 3, mangaId: 1, name: 'c3'),
      true,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(keys[3]!.currentState, isNull);
    expect(find.text('chapter 1'), findsOneWidget);
    second.finish();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(keys[1]!.currentState, same(first));
    expect(keys[2]!.currentState, same(second));
    expect(find.text('chapter 2'), findsOneWidget);
    expect(find.text('loading 2'), findsNothing);
    expect(tester.getTopLeft(find.text('chapter 2')).dx, greaterThan(0));
    await tester.pumpAndSettle();
    expect(keys[1]!.currentState, isNull);
    expect(keys[2]!.currentState, same(second));
    expect(novelChapterInteractiveGlitch(second.context, 2), isTrue);
    expect(find.text('chapter 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a prepared error is visible and closing while pending is safe', (
    tester,
  ) async {
    final keys = {
      for (final id in [1, 2]) id: GlobalKey<_PreparedPageState>(),
    };
    Widget host() => MaterialApp(
      home: NovelChapterHostGlitch(
        chapterId: 1,
        builder: (id) => _PreparedPage(key: keys[id], id: id),
      ),
    );
    await tester.pumpWidget(host());
    novelChapterHostGlitch(
      keys[1]!.currentContext!,
      Chapter(id: 2, mangaId: 1, name: 'c2'),
      true,
    );
    await tester.pump();
    keys[2]!.currentState!.finish(error: true);
    await tester.pumpAndSettle();
    expect(find.text('retry 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host());
    novelChapterHostGlitch(
      keys[1]!.currentContext!,
      Chapter(id: 2, mangaId: 1, name: 'c2'),
      true,
    );
    await tester.pump();
    novelChapterReadyGlitch(keys[2]!.currentContext!, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restored page is laid out before the incoming reader is visible',
    (tester) async {
      final keys = {
        for (final id in [1, 2]) id: GlobalKey<_PositionedPageState>(),
      };
      await tester.pumpWidget(
        MaterialApp(
          home: NovelChapterHostGlitch(
            chapterId: 1,
            builder: (id) => _PositionedPage(key: keys[id], id: id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      novelChapterHostGlitch(
        keys[1]!.currentContext!,
        Chapter(id: 2, mangaId: 1, name: 'c2'),
        false,
      );
      await tester.pump();
      final second = keys[2]!.currentState!;
      expect(find.text('2:0'), findsNothing);
      expect(find.text('2:3'), findsNothing);
      await tester.pump();
      expect(second.pages.page, 3);
      await tester.pump();
      expect(find.text('2:0'), findsNothing);
      expect(find.text('2:3'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(keys[2]!.currentState, same(second));
      expect(second.pages.page, 3);
      expect(find.text('2:3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LTR boundary round trips follow requested directions and open chapter edges',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NovelChapterHostGlitch(chapterId: 1, builder: _Page.new),
        ),
      );
      var current = 1;
      for (final next in [true, false, true, false]) {
        final targetId = next ? 2 : 1;
        final target = Chapter(
          id: targetId,
          mangaId: 1,
          name: 'c$targetId',
          lastPageRead: '0.6',
        );
        final context = tester.element(find.byKey(ValueKey('page-$current')));
        expect(novelChapterHostGlitch(context, target, next), isTrue);
        final ignored = Chapter(
          id: 3,
          mangaId: 1,
          name: 'c3',
          lastPageRead: '0.4',
        );
        novelChapterHostGlitch(context, ignored, !next);
        expect(NovelChapterBoundaryGlitch.initialProgress(ignored), '0.4');
        expect(
          NovelChapterBoundaryGlitch.initialProgress(target),
          next ? '0' : '1',
        );
        expect(NovelChapterBoundaryGlitch.initialProgress(target), '0.6');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.getTopLeft(find.text('chapter $targetId')).dx,
          next
              ? greaterThan(tester.getTopLeft(find.text('chapter $current')).dx)
              : lessThan(tester.getTopLeft(find.text('chapter $current')).dx),
        );
        final incomingX = tester.getTopLeft(find.text('chapter $targetId')).dx;
        final outgoingX = tester.getTopLeft(find.text('chapter $current')).dx;
        await tester.pump(const Duration(milliseconds: 30));
        expect(
          tester.getTopLeft(find.text('chapter $targetId')).dx,
          next ? lessThan(incomingX) : greaterThan(incomingX),
        );
        expect(
          tester.getTopLeft(find.text('chapter $current')).dx,
          next ? lessThan(outgoingX) : greaterThan(outgoingX),
        );
        await tester.pumpAndSettle();
        expect(find.text('chapter $targetId'), findsOneWidget);
        expect(find.text('chapter $current'), findsNothing);
        current = targetId;
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sliding prepared chapters reuses their painted content', (
    tester,
  ) async {
    final paints = <int, int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: NovelChapterHostGlitch(
          chapterId: 1,
          builder: (id) => Builder(
            builder: (context) {
              novelChapterReadyGlitch(context, id);
              return CustomPaint(
                key: ValueKey('paint-$id'),
                painter: _PaintCounter(
                  () => paints.update(id, (n) => n + 1, ifAbsent: () => 1),
                ),
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );
    novelChapterHostGlitch(
      tester.element(find.byKey(const ValueKey('paint-1'))),
      Chapter(id: 2, mangaId: 1, name: 'c2'),
      true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final firstPaints = Map<int, int>.of(paints);
    expect(firstPaints.keys, containsAll([1, 2]));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(paints, firstPaints);
    await tester.pumpAndSettle();
  });

  testWidgets('without a host the reader falls back to route replacement', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Page(5)));
    final context = tester.element(find.byKey(const ValueKey('page-5')));
    expect(
      novelChapterHostGlitch(
        context,
        Chapter(id: 6, mangaId: 1, name: 'c6'),
        true,
      ),
      isFalse,
    );
  });

  testWidgets('the novel route stays a theme page so edge swipe back works', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('list')),
        novelReaderRouteGlitch(_Page.new),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.push('/novelReaderView', extra: 3);
    await tester.pumpAndSettle();
    expect(find.text('chapter 3'), findsOneWidget);
    expect(find.byType(NovelChapterHostGlitch), findsOneWidget);
    final route = ModalRoute.of(
      tester.element(find.byKey(const ValueKey('page-3'))),
    );
    expect(route!.settings, isA<MaterialPage>());
    await tester.tap(find.byKey(const ValueKey('page-3')));
    await tester.pumpAndSettle();
    expect(find.text('chapter 4'), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.byKey(const ValueKey('page-4'))))!
          .settings,
      isA<MaterialPage>(),
    );
  });
}

class _PreparedPage extends StatefulWidget {
  const _PreparedPage({super.key, required this.id});
  final int id;
  @override
  State<_PreparedPage> createState() => _PreparedPageState();
}

class _PreparedPageState extends State<_PreparedPage> {
  late bool ready = widget.id == 1;
  bool error = false;

  void finish({bool error = false}) => setState(() {
    ready = true;
    this.error = error;
  });

  @override
  Widget build(BuildContext context) {
    if (ready) novelChapterReadyGlitch(context, widget.id);
    return Text(
      '${ready ? (error ? 'retry' : 'chapter') : 'loading'} ${widget.id}',
    );
  }
}

class _PositionedPage extends StatefulWidget {
  const _PositionedPage({super.key, required this.id});
  final int id;
  @override
  State<_PositionedPage> createState() => _PositionedPageState();
}

class _PositionedPageState extends State<_PositionedPage> {
  final pages = PageController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      pages.jumpToPage(3);
      novelChapterReadyGlitch(context, widget.id);
    });
  }

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: pages,
    itemCount: 4,
    itemBuilder: (_, i) => Text('${widget.id}:$i'),
  );
}

class _PaintCounter extends CustomPainter {
  _PaintCounter(this.onPaint);
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff292832),
    );
  }

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => false;
}
