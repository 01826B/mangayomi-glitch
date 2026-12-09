import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as parser;
import 'package:mangayomi/glitch/modules/novel/utils/novel_scroll_chunks_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/widgets/novel_continuous_view_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/widgets/novel_retained_html_glitch.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';

void main() {
  NovelContinuousViewGlitch.chunk = (html) async =>
      novelScrollChunksGlitch(html);
  test('positional CSS retains its original sibling layout', () {
    final html =
        '<style>p:nth-child(2n) { color:red }</style><div>${'<p>본문</p>' * 1000}</div>';
    expect(novelScrollChunksGlitch(html), [html]);
  });

  test('TTS offsets follow the original paragraph across chunks', () {
    final text = '  한글 단어 문장 ' * 1000;
    final indexed = NovelTtsService.instance
        .highlightHtml('<p>$text</p>', -1)
        .$1;
    final parts = novelScrollChunksGlitch(indexed, limit: 500);
    final block = parser.parse(parts[3]).querySelector('[data-tts-index="0"]')!;
    final offset = int.parse(block.attributes['data-tts-offset']!);
    final leading = text.length - text.trimLeft().length;
    final local = block.text.indexOf('단어');
    final highlighted = NovelTtsService.instance.highlightPageGlitch(
      parts[3],
      0,
      offset + local - leading,
      offset + local - leading + 2,
    );
    expect(
      parser.parse(highlighted).querySelector('[data-tts-word]')!.text,
      '단어',
    );
  });
  test('chunks preserve text, nested markup, links, CSS and atomic tables', () {
    final html =
        '<html><head><style>.book em {color:red}</style></head>'
        '<body><div class="book">${List.generate(120, (i) => '<p data-tts-index="$i">문단 $i <em>강조🙂</em> '
            '<a href="https://example.com/$i">링크</a> ${'본문 ' * 40}</p>').join()}'
        '<table><tr><td>표 보존</td></tr></table></div></body></html>';
    final parts = novelScrollChunksGlitch(html, limit: 1200);
    expect(parts.length, greaterThan(10));
    expect(
      parts.map((p) => parser.parse(p).body!.text).join(),
      parser.parse(html).body!.text,
    );
    expect(
      parts.every((p) => p.contains('.book em') && p.contains('class="book"')),
      true,
    );
    expect(
      parts.expand((p) => parser.parse(p).querySelectorAll('a')).length,
      120,
    );
    expect(
      parts.expand((p) => parser.parse(p).querySelectorAll('table')).length,
      1,
    );
    expect(
      parts
          .expand((p) => parser.parse(p).querySelectorAll('[data-tts-index]'))
          .length,
      120,
    );
  });

  test('one giant paragraph is bounded without losing graphemes', () {
    final text = '👨‍👩‍👧‍👦 한글 e\u0301 ' * 5000;
    final parts = novelScrollChunksGlitch('<p>$text</p>', limit: 500);
    expect(parts.length, greaterThan(10));
    expect(parts.map((p) => parser.parse(p).body!.text).join(), text);
    expect(parts.any((p) => p.contains('\uFFFD')), false);
  });

  testWidgets('menu rebuild retains Html element and key; settings update it', (
    tester,
  ) async {
    var builds = 0;
    Widget screen(double size, {bool menu = false, double scale = 1}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Stack(
              children: [
                NovelRetainedHtmlGlitch(
                  revision: size,
                  builder: (_) {
                    builds++;
                    return Html(
                      data: '<p>본문</p>',
                      style: {'body': Style(fontSize: FontSize(size))},
                    );
                  },
                ),
                if (menu) const Text('메뉴'),
              ],
            ),
          ),
        );
    await tester.pumpWidget(screen(16));
    final html = tester.widget<Html>(find.byType(Html));
    final parserElement = tester.element(find.byType(HtmlParser));
    for (var i = 0; i < 10; i++) {
      await tester.pumpWidget(screen(16, menu: i.isEven));
      expect(identical(tester.widget(find.byType(Html)), html), true);
      expect(
        identical(tester.element(find.byType(HtmlParser)), parserElement),
        true,
      );
    }
    expect(builds, 1);
    await tester.pumpWidget(screen(20));
    expect(builds, 2);
    await tester.pumpWidget(screen(20, scale: 1.5));
    expect(builds, 3);
  });

  testWidgets(
    '100+ screens keep bounded Html trees and stable extent across jumps/menu',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final html =
          '<div>${List.generate(1000, (i) => '<p>[$i] ${'소설 문장입니다. ' * 30}</p>').join()}</div>';
      var ready = 0;
      Widget screen({bool menu = false, double fontSize = 16}) => MaterialApp(
        home: Stack(
          children: [
            NovelContinuousViewGlitch(
              html: html,
              revision: fontSize,
              controller: controller,
              onTap: () {},
              onReady: () => ready++,
              initialProgress: 0.6,
              padding: 10,
              builder: (part) => NovelRetainedHtmlGlitch(
                revision: (part, fontSize),
                builder: (_) => Html(
                  data: part,
                  style: {
                    'body': Style(
                      margin: Margins.zero,
                      padding: HtmlPaddings.zero,
                      fontSize: FontSize(fontSize),
                    ),
                  },
                ),
              ),
            ),
            if (menu) const Positioned(top: 0, child: Text('메뉴')),
          ],
        ),
      );
      Future<void> finish(int expected) async {
        for (var i = 0; i < 300 && ready < expected; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(ready, expected);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(screen());
      await finish(1);
      final extent = controller.position.maxScrollExtent;
      expect(extent, greaterThan(600 * 100));
      expect(controller.offset / extent, closeTo(0.6, 0.001));
      expect(find.byType(Html).evaluate().length, lessThan(5));
      final old = tester.widgetList<Html>(find.byType(Html)).toList();
      await tester.pumpWidget(screen(menu: true));
      expect(ready, 1);
      expect(controller.offset / extent, closeTo(0.6, 0.001));
      expect(tester.widgetList<Html>(find.byType(Html)).toList(), old);
      for (final fraction in [0.1, 0.95, 0.5]) {
        controller.jumpTo(extent * fraction);
        await tester.pump();
        expect(controller.position.maxScrollExtent, closeTo(extent, 0.01));
        expect(find.byType(Html).evaluate().length, lessThan(5));
      }
      await tester.pumpWidget(screen(fontSize: 20));
      await finish(2);
      expect(
        controller.offset / controller.position.maxScrollExtent,
        closeTo(0.5, 0.001),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'measurement failure reveals fallback without marking progress restored',
    (tester) async {
      final controller = ScrollController();
      var builds = 0;
      var fallbackReady = false;
      await tester.pumpWidget(
        MaterialApp(
          home: NovelContinuousViewGlitch(
            html: '<p>body</p>',
            revision: 1,
            controller: controller,
            builder: (_) {
              if (builds++ == 0) throw StateError('measurement failed');
              return const Text('fallback');
            },
            onTap: () {},
            onReady: () => fail('fallback did not restore reading progress'),
            onFallbackReady: () => fallbackReady = true,
            initialProgress: 0.8,
            padding: 0,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));
      expect(tester.takeException(), isA<StateError>());
      await tester.pump();
      expect(fallbackReady, isTrue);
      expect(find.text('fallback'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('closing during chunk measurement discards pending work', (
    tester,
  ) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: NovelContinuousViewGlitch(
          html: '<p>${'문장 ' * 10000}</p>',
          revision: 1,
          controller: controller,
          builder: (_) => const SizedBox(height: 100),
          onTap: () {},
          onReady: () => fail('disposed reader completed'),
          initialProgress: 0,
          padding: 0,
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    controller.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'TTS paint updates do not remeasure or move the reading position',
    (tester) async {
      final controller = ScrollController();
      var measurements = 0;
      var ready = 0;
      final html = '<p>${'문장 ' * 10000}</p>';
      Widget screen(int word) => MaterialApp(
        home: NovelContinuousViewGlitch(
          html: html,
          revision: 1,
          controller: controller,
          padding: 0,
          initialProgress: 0.4,
          onTap: () {},
          onReady: () => ready++,
          builder: (_) {
            measurements++;
            return const SizedBox(height: 600);
          },
          paintBuilder: (_) => SizedBox(height: 600, child: Text('word $word')),
        ),
      );
      await tester.pumpWidget(screen(0));
      for (var i = 0; i < 100 && ready == 0; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump();
      expect(ready, 1);
      final count = measurements;
      final offset = controller.offset;
      for (var word = 1; word <= 5; word++) {
        await tester.pumpWidget(screen(word));
        expect(find.text('word $word'), findsWidgets);
        expect(measurements, count);
        expect(ready, 1);
        expect(controller.offset, offset);
      }
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/system',
        SystemChannels.system.codec.encodeMessage({'type': 'fontsChange'}),
        (_) {},
      );
      for (var i = 0; i < 100 && ready < 2; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(ready, 2);
      expect(measurements, greaterThan(count));
      expect(controller.offset, offset);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
