import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/manga/reader/previous_chapter_motion_glitch.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

void main() {
  for (final continuous in [false, true]) {
    for (final reverse in [false, true]) {
      for (final axis in Axis.values) {
        for (final reduceMotion in [false, true]) {
          testWidgets(
            'boundary continuous=$continuous reverse=$reverse reduced=$reduceMotion axis=$axis',
            (tester) async {
              final controller = continuous
                  ? ScrollController()
                  : PageController();
              final list = ListController();
              await tester.pumpWidget(
                MaterialApp(
                  home: Scaffold(
                    body: continuous
                        ? SuperListView.builder(
                            listController: list,
                            controller: controller,
                            reverse: reverse,
                            scrollDirection: axis,
                            itemCount: 4,
                            itemBuilder: (_, i) => SizedBox(
                              height: i == 0 ? 930 : 600,
                              width: i == 0 ? 930 : 800,
                              child: Text('$i'),
                            ),
                          )
                        : PageView.builder(
                            controller: controller as PageController,
                            reverse: reverse,
                            scrollDirection: axis,
                            itemCount: 4,
                            itemBuilder: (_, i) => Text('$i'),
                          ),
                  ),
                ),
              );
              var finished = false;
              final motion =
                  revealPreviousBoundaryGlitch(
                    controller: controller,
                    list: continuous ? list : null,
                    current: 2,
                    currentPixel: continuous ? 80 : 0,
                    boundaryPixel: continuous ? 128 : 0,
                    boundary: 1,
                    reduceMotion: reduceMotion,
                  ).then((arrived) {
                    finished = true;
                    return arrived;
                  });
              for (var frame = 0; frame < 6; frame++) {
                await tester.pump();
              }
              final start = controller.offset;
              await tester.pump(const Duration(milliseconds: 90));
              if (!reduceMotion) {
                expect(finished, false);
                expect(controller.offset, lessThan(start));
              }
              await tester.pumpAndSettle();
              expect(await motion, true);
              expect(
                controller.offset,
                closeTo(
                  continuous ? 1058 : (axis == Axis.vertical ? 600 : 800),
                  1,
                ),
              );
              await tester.pumpWidget(const SizedBox());
              controller.dispose();
              list.dispose();
            },
          );
        }
      }
    }
  }
  testWidgets('interrupted motion does not claim the boundary anchor', (
    tester,
  ) async {
    final controller = PageController();
    await tester.pumpWidget(
      MaterialApp(
        home: PageView(
          controller: controller,
          children: const [Text('previous'), Text('boundary'), Text('current')],
        ),
      ),
    );
    final motion = revealPreviousBoundaryGlitch(
      controller: controller,
      current: 2,
      boundary: 1,
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    controller.jumpToPage(2);
    await tester.pumpAndSettle();
    expect(await motion, false);
    expect(controller.page, 2);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
