import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> closeToastsGlitch(WidgetTester tester) async {
  await tester.pump();
  BotToast.cleanAll();
  await tester.pumpAndSettle();
}
