import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'close_toasts_glitch.dart';

void main() {
  testWidgets(
    'real IO toast timers are disposed before the restore shell leaves',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(builder: BotToastInit(), home: const SizedBox()),
      );
      await tester.runAsync(() async {
        BotToast.showText(
          text: 'restored',
          duration: const Duration(milliseconds: 100),
        );
      });
      await closeToastsGlitch(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
