import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/eval/mihon/runtime_glitch.dart';

void main() {
  test('only chapter and episode list calls get the long limit', () {
    for (final method in ['getChapterList', 'getEpisodeList']) {
      expect(mihonCallLimitGlitch(method), const Duration(seconds: 120));
    }
    for (final method in [
      'getDetailsManga',
      'getDetailsAnime',
      'getPageList',
      'getVideoList',
      'getPopular',
      'getImageUrl',
      null,
    ]) {
      expect(mihonCallLimitGlitch(method), const Duration(seconds: 40));
    }
  });
}
