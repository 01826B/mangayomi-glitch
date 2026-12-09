part of '../../../../modules/novel/tts/novel_tts_service.dart';

extension NovelPageTtsGlitch on NovelTtsService {
  String highlightPageGlitch(String html, int paragraph, int start, int end) {
    if (paragraph < 0) return html;
    final doc = html_parser.parse(html);
    for (final block in doc.querySelectorAll('[data-tts-index="$paragraph"]')) {
      block.attributes['data-tts-active'] = 'true';
      if (start >= 0 && end > start) {
        final offset =
            int.tryParse(block.attributes['data-tts-offset'] ?? '') ?? 0;
        final leading =
            int.tryParse(block.attributes['data-tts-leading'] ?? '') ?? 0;
        final localLeading = block.text.length - block.text.trimLeft().length;
        final adjustment = leading - offset - localLeading;
        _highlightWordInElement(block, start + adjustment, end + adjustment);
      }
    }
    return doc.outerHtml;
  }

  Future<void> engineChangedGlitch() async {
    final tts = _flutterTts;
    if (tts is! FlutterTtsGlitch) return;
    await _stopCurrentUtterance();
    _setState(TtsState.stopped);
    await tts.useEngineGlitch();
  }
}
