import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';

/// Short guidance shown beneath manga model names in selection sheets.
String mangaUpscaleModelSubtitleGlitch(MangaUpscaleModeGlitch mode, bool ko) =>
    switch (mode.name) {
      'anime4k' =>
        ko
            ? '선화·애니풍에 적합 · 질감 복원은 제한적'
            : 'For line art and anime style · limited texture recovery',
      'waifu2x' =>
        ko
            ? '일러스트 노이즈 감소용 · 사진에는 덜 적합'
            : 'For denoising illustrations · less suited to photos',
      'realcugan' =>
        ko
            ? '만화·일러스트 확대용 · 결과는 원본에 따라 다름'
            : 'For manga and illustration enlargement · results vary by source',
      'realesrgan' =>
        ko
            ? '다양한 이미지 확대용 · 원본 질감이 달라질 수 있음'
            : 'For varied image enlargement · source texture may change',
      'janaiSpan' =>
        ko
            ? '일러스트용 · 비상업적 사용 (CC BY-NC 4.0)'
            : 'For illustrations · non-commercial use (CC BY-NC 4.0)',
      'openComicFast' => ko ? '일반 만화·웹툰용' : 'For general manga and webtoons',
      'artCnn' => ko ? '깨끗한 흑백 선화용 (C4F32) · 컬러 일러스트에는 적합하지 않음' : 'For clean black-and-white line art (C4F32) · not for color illustrations',
      'fallinSoft' => ko ? '압축된 컬러 이미지용' : 'For compressed color images',
      _ => '',
    };
