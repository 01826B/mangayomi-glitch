import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/novel/utils/novel_scroll_chunks_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/widgets/novel_continuous_view_glitch.dart';

void main() {
  test('default chunker splits off the main isolate with the same result', () async {
    final html =
        '<html><head><style>p{margin:0}</style></head><body>${List.generate(400, (i) => '<p data-tts-index="$i">[$i] ${'소설 문장입니다. ' * 20}</p>').join()}</body></html>';
    expect(
      await NovelContinuousViewGlitch.chunk(html),
      novelScrollChunksGlitch(html),
    );
  });
}
