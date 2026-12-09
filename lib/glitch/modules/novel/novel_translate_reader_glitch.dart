part of '../../../modules/novel/novel_reader_view.dart';

extension _NovelTranslationReaderGlitch on _NovelWebViewState {
  void _novelTranslationChangedGlitch(NovelWebView oldWidget) {
    if (oldWidget.result.asData?.value.$1 == widget.result.asData?.value.$1) {
      return;
    }
    NovelTtsService.instance.stop();
    chapterMinutes = null;
  }
}
