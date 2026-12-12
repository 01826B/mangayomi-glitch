import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';

/// Short guidance shown beneath manga model names in selection sheets.
String mangaUpscaleModelSubtitleGlitch(
  MangaUpscaleModeGlitch mode,
  bool ko,
) => switch (mode) {
  MangaUpscaleModeGlitch.off => ko ? '원본 이미지로 보기' : 'View original images',
  MangaUpscaleModeGlitch.anime4k =>
    ko ? '외곽선이 뚜렷한 애니풍 그림' : 'Anime-style art with distinct outlines',
  MangaUpscaleModeGlitch.waifu2x =>
    ko ? '선과 색면이 단순한 일러스트' : 'Illustrations with simple lines and flat colors',
  MangaUpscaleModeGlitch.realcugan =>
    ko
        ? '만화와 삽화의 선을 보수적으로 보정'
        : 'Gentle line enhancement for comics and illustrations',
  MangaUpscaleModeGlitch.realesrgan =>
    ko ? '흐릿한 애니풍 이미지와 컬러 그림' : 'Blurry anime-style images and color art',
  MangaUpscaleModeGlitch.mangajanai =>
    ko ? '흑백 만화 페이지와 말풍선 글자' : 'Black-and-white manga pages and speech bubbles',
  MangaUpscaleModeGlitch.metalfx =>
    ko ? 'Apple 기기의 기본 화면 확대' : 'Built-in image scaling on Apple devices',
  MangaUpscaleModeGlitch.remote =>
    ko
        ? '글리치 어시스턴트에 지정된 모델 사용'
        : 'Use the model configured on Glitch Assistant',
  MangaUpscaleModeGlitch.janaiSpan =>
    ko
        ? '컬러 표지와 삽화 · 비상업적 사용 (CC BY-NC 4.0)'
        : 'Color covers and illustrations · non-commercial use (CC BY-NC 4.0)',
  MangaUpscaleModeGlitch.openComicFast =>
    ko ? '대부분의 만화와 웹툰에 잘 맞는 균형 잡힌 기본 선택' : 'A balanced starting point for most manga and webtoon pages',
  MangaUpscaleModeGlitch.artCnn =>
    ko ? '흑백 페이지와 섬세한 선화를 또렷하게' : 'Choose for crisp black-and-white pages and fine line art',
  MangaUpscaleModeGlitch.fallinSoft =>
    ko ? '압축으로 뭉개진 컬러 이미지를 부드럽게 정리' : 'Choose for compressed color art that needs gentle cleanup',
};
