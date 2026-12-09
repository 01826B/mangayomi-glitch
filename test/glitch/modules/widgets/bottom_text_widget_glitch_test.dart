import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/bottom_text_widget.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(body: Stack(children: [child])),
  );

  Iterable<Shadow> shadowsOf(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .expand((t) => t.style?.shadows ?? const <Shadow>[]);

  testWidgets('upstream title remains present with the shadow patch', (
    tester,
  ) async {
    await tester.pumpWidget(host(const BottomTextWidget(text: 'Title')));
    expect(find.text('Title'), findsOneWidget);
  });

  testWidgets('overlay title has no blurred shadow', (tester) async {
    await tester.pumpWidget(host(const BottomTextWidget(text: 'Title')));
    final shadows = shadowsOf(tester).toList();
    expect(shadows, isNotEmpty, reason: 'keeps a crisp shadow for contrast');
    expect(shadows.every((s) => s.blurRadius == 0), isTrue);
  });

  testWidgets('loading variant has no blurred shadow either', (tester) async {
    await tester.pumpWidget(
      host(const BottomTextWidget(text: 'Title', isLoading: true)),
    );
    expect(shadowsOf(tester).every((s) => s.blurRadius == 0), isTrue);
  });

  testWidgets('comfortable grid label is unchanged (no overlay, no shadow)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BottomTextWidget(text: 'Title', isComfortableGrid: true),
        ),
      ),
    );
    expect(find.text('Title'), findsOneWidget);
    expect(shadowsOf(tester), isEmpty);
  });
}
