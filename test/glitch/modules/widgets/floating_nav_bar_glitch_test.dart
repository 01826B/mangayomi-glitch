import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/floating_nav_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the dark bar is opaque enough without a backdrop blur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 360,
              child: FloatingNavBar(
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.collections_bookmark_outlined),
                    label: 'Manga',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.explore_outlined),
                    label: 'Browse',
                  ),
                ],
                currentIndex: 1,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fill = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.descendant(
              of: find.byType(FloatingNavBar),
              matching: find.byType(ClipRRect),
            ),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((decoration) => decoration.color != null)
        .color!;
    expect(
      fill.a,
      greaterThan(0.9),
      reason: 'without a blur the bar must not let covers show through',
    );
  });
}
