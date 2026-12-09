import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/reader_common/scroll_stop_tap_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/utils/novel_scroll_chunks_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/widgets/novel_continuous_view_glitch.dart';

void main() {
  NovelContinuousViewGlitch.chunk = (html) async =>
      novelScrollChunksGlitch(html);
  for (final longContent in [false, true]) {
    for (final overlay in [false, true]) {
      testWidgets(
        'stop tap is not a menu tap: long=$longContent overlay=$overlay',
        (tester) async {
          final scroll = ScrollController();
          final guard = ReaderScrollTapIntentGlitch();
          var taps = 0;
          var ready = !longContent;
          void tap() => guard.run(() => taps++, continuous: true);
          await tester.pumpWidget(
            MaterialApp(
              home: guard.wrap(
                continuous: true,
                controller: scroll,
                child: Stack(
                  children: [
                    if (longContent)
                      NovelContinuousViewGlitch(
                        html: '<p>${'reading ' * 7000}</p>',
                        revision: 1,
                        controller: scroll,
                        builder: (_) => const SizedBox(height: 1000),
                        onTap: tap,
                        onReady: () => ready = true,
                        initialProgress: 0,
                        padding: 0,
                      )
                    else
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: tap,
                        child: CustomScrollView(
                          controller: scroll,
                          physics: const BouncingScrollPhysics(),
                          slivers: [
                            SliverFixedExtentList.builder(
                              itemExtent: 80,
                              itemCount: 200,
                              itemBuilder: (_, i) => Text('Paragraph $i'),
                            ),
                          ],
                        ),
                      ),
                    if (overlay)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: tap,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
          for (var i = 0; !ready && i < 200; i++) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(ready, isTrue);
          await tester.pump();
          final target = find.byType(CustomScrollView);
          final center = tester.getCenter(target);
          await tester.fling(target, const Offset(0, -300), 2000);
          await tester.pump(const Duration(milliseconds: 30));
          expect(scroll.position.isScrollingNotifier.value, isTrue);
          final pointer = await tester.startGesture(center);
          final stopped = scroll.offset;
          await tester.pump(const Duration(milliseconds: 50));
          await pointer.up();
          await tester.pump();
          expect(taps, 0);
          expect(scroll.offset, closeTo(stopped, .01));
          await tester.tapAt(center);
          await tester.pump();
          expect(taps, 1, reason: 'The next stationary tap must open the menu');

          await tester.fling(target, const Offset(0, -250), 1500);
          await tester.pumpAndSettle();
          await tester.tapAt(center);
          await tester.pump();
          expect(taps, 2);
          await tester.pumpWidget(const SizedBox());
          scroll.dispose();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'cancelled stop touch does not suppress the next tap or paged actions',
    (tester) async {
      final scroll = ScrollController();
      final guard = ReaderScrollTapIntentGlitch();
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: guard.wrap(
            continuous: true,
            controller: scroll,
            child: GestureDetector(
              onTap: () => guard.run(() => taps++, continuous: true),
              child: ListView.builder(
                controller: scroll,
                itemExtent: 80,
                itemCount: 200,
                itemBuilder: (_, i) => Text('Paragraph $i'),
              ),
            ),
          ),
        ),
      );
      final target = find.byType(ListView);
      final center = tester.getCenter(target);
      await tester.fling(target, const Offset(0, -300), 2000);
      await tester.pump(const Duration(milliseconds: 30));
      final pointer = await tester.startGesture(center);
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(taps, 0);
      guard.run(() => taps++, continuous: false);
      expect(taps, 1);
      await tester.tapAt(center);
      await tester.pump();
      expect(taps, 2);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );
}
