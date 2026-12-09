import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/novel/novel_page_controller_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/novel_page_turn_glitch.dart';
import 'package:mangayomi/glitch/services/page_turn_glitch.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/novel/widgets/novel_tap_zones.dart';

void main() {
  tearDown(() => PageTurnGlitch.skipLtr = false);

  testWidgets(
    'right tap advances to the page on the right and left tap returns',
    (tester) async {
      final controller = NovelPageControllerGlitch()..lead = 1;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              PageView(
                controller: controller,
                children: [
                  for (var i = 0; i < 4; i++) SizedBox.expand(key: ValueKey(i)),
                ],
              ),
              NovelTapZones(
                usePageTapZones: true,
                isContinuousMode: false,
                onToggleUi: () {},
                onPageStep: (step) => turnNovelPageGlitch(
                  controller,
                  forward: step > 0,
                  mode: ReaderMode.ltr,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.linear,
                ),
              ),
            ],
          ),
        ),
      );
      final bounds = tester.getRect(find.byType(PageView));
      await tester.tapAt(Offset(bounds.right - 20, bounds.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey(1))).dx,
        lessThan(bounds.left),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey(2))).dx,
        greaterThan(bounds.left),
      );
      await tester.pumpAndSettle();
      expect(controller.page, 1);
      await tester.tapAt(Offset(bounds.left + 20, bounds.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey(2))).dx,
        greaterThan(bounds.left),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey(1))).dx,
        lessThan(bounds.left),
      );
      await tester.pumpAndSettle();
      expect(controller.page, 0);
    },
  );

  testWidgets('content indexes hide the leading boundary page', (tester) async {
    final controller = NovelPageControllerGlitch()..lead = 1;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PageView(
          controller: controller,
          children: [
            for (var i = 0; i < 4; i++) SizedBox.expand(key: ValueKey(i)),
          ],
        ),
      ),
    );
    expect(controller.initialPage, 1);
    expect(controller.page, 0);
    expect(find.byKey(const ValueKey(1)), findsOneWidget);
    controller.jumpToPage(2);
    await tester.pump();
    expect(controller.page, 2);
    expect(find.byKey(const ValueKey(3)), findsOneWidget);
    PageTurnGlitch.skipLtr = true;
    for (var i = 0; i < 3; i++) {
      turnNovelPageGlitch(
        controller,
        forward: false,
        mode: ReaderMode.ltr,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      await tester.pump();
    }
    expect(controller.page, -1, reason: 'the lead page is one step before 0');
    expect(find.byKey(const ValueKey(0)), findsOneWidget);
    turnNovelPageGlitch(
      controller,
      forward: false,
      mode: ReaderMode.ltr,
      duration: const Duration(milliseconds: 200),
      curve: Curves.linear,
    );
    await tester.pump();
    expect(controller.page, -1);
    unawaited(
      controller.animateToPage(
        1,
        duration: const Duration(milliseconds: 50),
        curve: Curves.linear,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(2)), findsOneWidget);
  });
}
