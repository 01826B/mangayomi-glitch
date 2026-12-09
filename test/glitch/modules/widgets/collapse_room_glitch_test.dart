import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/collapsing_header.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (extra, expected) in [(40.0, false), (2000.0, true)]) {
    testWidgets('a list $extra past the screen ${expected ? 'folds' : 'keeps'} '
        'the header', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final collapsed = ValueNotifier(false);
      addTearDown(collapsed.dispose);
      var changes = 0;
      collapsed.addListener(() => changes++);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollapseOnScroll(
              collapsed: collapsed,
              child: Column(
                children: [
                  ValueListenableBuilder(
                    valueListenable: collapsed,
                    builder: (context, value, _) => CollapsibleHeaderPart(
                      collapsed: value,
                      child: const SizedBox(height: 60),
                    ),
                  ),
                  Expanded(
                    child: ListView(children: [SizedBox(height: 740 + extra)]),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(collapsed.value, expected);
      expect(changes, expected ? 1 : 0);
    });
  }
}
