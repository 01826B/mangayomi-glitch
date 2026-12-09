import 'package:material_ui/material_ui.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as parser;
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/glitch/modules/novel/widgets/novel_page_text_scale_glitch.dart';

void main() {
  testWidgets(
    'scaled pagination fits every page without vertical scrolling or lost text',
    (tester) async {
      final source = List.generate(
        20,
        (i) =>
            '<p data-tts-index="$i">문단 $i 이것은 소설 내용입니다. 아래쪽 내용이 사라지는지 확인하는 긴 문장입니다.</p>',
      ).join();
      for (final width in [200.0, 400.0]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          final scaler = TextScaler.linear(scale);
          final result = NovelPaginator.paginate(
            htmlContent: source,
            pageWidth: width,
            pageHeight: 600,
            fontSize: 18,
            lineHeight: 1.6,
            textScaler: scaler,
          );
          expect(
            result.pages
                .map((p) => parser.parse(p).body!.text)
                .join()
                .replaceAll(RegExp(r'\s'), ''),
            parser.parse(source).body!.text.replaceAll(RegExp(r'\s'), ''),
          );
          expect(result.blockToPageMap.length, 20);
          for (final page in result.pages) {
            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(textScaler: scaler),
                  child: Center(
                    child: SizedBox(
                      width: width,
                      height: 600,
                      child: Builder(
                        builder: (context) => novelPageTextScaleGlitch(
                          context: context,
                          fontSize: 18,
                          paged: true,
                          builder: (fontSize) => SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Html(
                              data: page,
                              style: {
                                'body': Style(
                                  fontSize: FontSize(fontSize),
                                  margin: Margins.zero,
                                  padding: HtmlPaddings.all(16),
                                  lineHeight: LineHeight(1.6),
                                ),
                                'p': Style(
                                  margin: Margins.only(bottom: 8),
                                  fontSize: FontSize(fontSize),
                                  lineHeight: LineHeight(1.6),
                                ),
                                'div': Style(
                                  fontSize: FontSize(fontSize),
                                  lineHeight: LineHeight(1.6),
                                ),
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(
              tester.getSize(find.byType(Html)).height,
              lessThanOrEqualTo(600),
              reason: 'width=$width scale=$scale',
            );
            final position = tester
                .state<ScrollableState>(find.byType(Scrollable))
                .position;
            expect(position.maxScrollExtent, 0);
            expect(position.physics.shouldAcceptUserOffset(position), isFalse);
          }
        }
      }
    },
  );
  testWidgets('continuous mode retains its original text scaling', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Builder(
            builder: (context) => novelPageTextScaleGlitch(
              context: context,
              fontSize: 18,
              paged: false,
              builder: (size) {
                expect(size, 18);
                return Builder(
                  builder: (context) {
                    expect(
                      MediaQuery.textScalerOf(context).scale(18),
                      closeTo(23.4, .001),
                    );
                    return const SizedBox();
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  });
}
