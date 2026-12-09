import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/anime/widgets/tv_player_focusable.dart';

void main() {
  testWidgets('direction repeats still reach seek shortcuts', (tester) async {
    var seeks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => seeks++,
          },
          child: TvFocusable(
            autofocus: true,
            accent: Colors.blue,
            onPressed: () {},
            child: const Icon(Icons.play_arrow),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(seeks, 2);
  });

  testWidgets('Space repeats stay with the focused TV control', (tester) async {
    var control = 0;
    var player = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () => player++,
          },
          child: TvFocusable(
            autofocus: true,
            accent: Colors.blue,
            onPressed: () => control++,
            child: const Icon(Icons.play_arrow),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(control, 1);
    expect(player, 0);
  });
}
