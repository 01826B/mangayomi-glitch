import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/novel/novel_chapter_boundary_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/novel_page_controller_glitch.dart';

void main() {
  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets(
      'a pull past the end of a ${physics.runtimeType} list opens the next boundary',
      (tester) async {
        final boundary = NovelChapterBoundaryGlitch();
        addTearDown(boundary.dispose);
        final controller = ScrollController();
        await tester.pumpWidget(
          MaterialApp(
            home: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                boundary.handle(n, hasPrevious: true, hasNext: true);
                return true;
              },
              child: ListView.builder(
                controller: controller,
                physics: physics,
                itemCount: 20,
                itemBuilder: (_, i) => SizedBox(height: 100, child: Text('$i')),
              ),
            ),
          ),
        );
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -150));
        await tester.pumpAndSettle();
        expect(boundary.shown.value, true, reason: 'pulled past the end');
        boundary.shown.value = null;
        controller.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, 150));
        await tester.pumpAndSettle();
        expect(boundary.shown.value, false, reason: 'pulled past the start');
        boundary.shown.value = null;
        await tester.drag(find.byType(ListView), const Offset(0, 20));
        await tester.pumpAndSettle();
        expect(boundary.shown.value, isNull, reason: 'a short pull is ignored');
      },
    );
  }

  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets(
      'LTR swipes preserve direction across both boundaries with ${physics.runtimeType}',
      (tester) async {
        final boundary = NovelChapterBoundaryGlitch();
        final controller = NovelPageControllerGlitch()..lead = 1;
        addTearDown(boundary.dispose);
        addTearDown(controller.dispose);
        final proceeded = <bool>[];
        boundary.proceed = proceeded.add;
        await tester.pumpWidget(
          MaterialApp(
            home: NotificationListener<ScrollNotification>(
              onNotification: (n) =>
                  boundary.handle(n, hasPrevious: true, hasNext: true),
              child: PageView.builder(
                controller: controller,
                physics: physics,
                itemCount: boundary.pageCount(
                  2,
                  hasPrevious: true,
                  hasNext: true,
                ),
                onPageChanged: (raw) => boundary.pageChanged(raw, 2),
                itemBuilder: (_, raw) =>
                    SizedBox.expand(key: ValueKey(raw), child: Text('$raw')),
              ),
            ),
          ),
        );
        final view = find.byType(PageView);
        expect(controller.page, 0);
        for (var i = 0; i < 2; i++) {
          await tester.drag(view, const Offset(-600, 0));
          await tester.pumpAndSettle();
        }
        expect(controller.page, 2);
        expect(boundary.shown.value, true);
        await tester.drag(view, const Offset(-150, 0));
        await tester.pumpAndSettle();
        expect(proceeded, [true]);
        for (var i = 0; i < 3; i++) {
          await tester.drag(view, const Offset(600, 0));
          await tester.pumpAndSettle();
        }
        expect(controller.page, -1);
        expect(boundary.shown.value, false);
        await tester.drag(view, const Offset(150, 0));
        await tester.pumpAndSettle();
        expect(proceeded, [true, false]);
      },
    );
  }

  testWidgets(
    'a vertical PageView turns onto the trailing boundary page and past it',
    (tester) async {
      final boundary = NovelChapterBoundaryGlitch();
      addTearDown(boundary.dispose);
      final proceeded = <bool>[];
      boundary.proceed = proceeded.add;
      final controller = PageController();
      const total = 3;
      await tester.pumpWidget(
        MaterialApp(
          home: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              boundary.handle(n, hasPrevious: true, hasNext: true);
              return true;
            },
            child: PageView.builder(
              controller: controller,
              scrollDirection: Axis.vertical,
              itemCount: boundary.pageCount(
                total,
                hasPrevious: false,
                hasNext: true,
              ),
              onPageChanged: (raw) => boundary.pageChanged(raw, total),
              itemBuilder: (_, raw) => Text(
                boundary.contentIndex(raw, total)?.toString() ?? 'boundary',
              ),
            ),
          ),
        ),
      );
      controller.jumpToPage(total - 1);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(PageView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('boundary'), findsOneWidget);
      expect(boundary.shown.value, true);
      await tester.drag(find.byType(PageView), const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(proceeded, [
        true,
      ], reason: 'pulling past the boundary page goes on');
    },
  );
}
