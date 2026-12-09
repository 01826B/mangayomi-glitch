import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/widgets/tv_menu.dart';

class _Detail extends StatelessWidget {
  const _Detail();
  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.goBack ||
              event.logicalKey == LogicalKeyboardKey.escape)) {
        Navigator.maybePop(context);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Scaffold(
      body: Center(
        child: Builder(
          builder: (ctx) => ElevatedButton(
            autofocus: true,
            onPressed: () => showTvMenu(
              ctx,
              title: 'menu',
              options: const [TvMenuOption('a'), TvMenuOption('b')],
            ),
            child: const Text('detail'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final key in [LogicalKeyboardKey.goBack, LogicalKeyboardKey.escape]) {
    testWidgets('back closes only the TV menu: $key', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => Navigator.of(ctx)
                    .push(MaterialPageRoute(builder: (_) => const _Detail())),
                child: const Text('list'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('detail'));
      await tester.pumpAndSettle();
      expect(find.text('menu'), findsOneWidget);
      await tester.sendKeyEvent(key, physicalKey: PhysicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('menu'), findsNothing);
      expect(find.text('detail'), findsOneWidget, reason: 'detail must stay');
    });
  }
  testWidgets('system back closes only the TV menu', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () =>
                  Navigator.of(ctx)
                      .push(MaterialPageRoute(builder: (_) => const _Detail())),
              child: const Text('list'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('detail'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('menu'), findsNothing);
    expect(find.text('detail'), findsOneWidget);
  });
}
