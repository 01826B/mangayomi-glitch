import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/side_swipe_detector.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a short pull past the last bouncing page turns the media', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SideSwipeDetector(
          onNext: () => next++,
          child: PageView(
            controller: PageController(initialPage: 1),
            physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
            children: const [SizedBox.expand(), SizedBox.expand()],
          ),
        ),
      ),
    );
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-120, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(next, 1);
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-40, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(next, 1);
  });
}
