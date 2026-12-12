import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/manga/reader/translate_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/ai_api_screen_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_server_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/general/widgets/download_translate_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/general/widgets/ocr_compute_units_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/general/widgets/ocr_preload_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:mangayomi/glitch/modules/reader_common/novel_translation_cache_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/reader_common/page_translate_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/reader_common/translation_cache_manager_glitch.dart';
import 'package:mangayomi/glitch/services/translate/ai_api_glitch.dart';
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';

/// Glitch › Translation: the only place translation is configured for every
/// series. Turning translation on, and per-series overrides, stay in the
/// reader and series sheets and link here.
///
/// The chosen translator's own settings come right under it: the AI
/// service's key and model when this device connects to one, or the Glitch
/// Assistant server's translation settings. The Assistant's text
/// recognition settings follow the Manga group when it reads the text.
class TranslateSettingsGlitch extends ConsumerWidget {
  const TranslateSettingsGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final value =
        ref.watch(pageTranslateProviderGlitch).value ??
        const PageTranslateSettingGlitch();
    final translator = value.translator;
    final assistant =
        translator == PageTranslateSettingGlitch.translatorAssistant;
    final assistantOcr = PageTranslateSettingGlitch.isAssistant(value.ocr);
    final connected =
        (ref.watch(remoteUpscaleConfigProviderGlitch).value?.url.trim() ?? '')
            .isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ShioriSettingsGroup(
          title: ko ? '번역 엔진' : 'Translator',
          footer: ko ? '번역은 작품마다 켭니다. 뷰어 설정이나 작품 메뉴 › 번역 설정에서 켜세요.' : 'Translation is turned on per series, from the reader settings or the series menu › Translation settings.',
          children: [
            const PageTranslateTilesGlitch.parts([
              PageTranslatePartGlitch.translator,
            ]),
            if ((assistant || assistantOcr) && !connected)
              GlitchSettingsLinkRowGlitch(
                route: '/glitchAssistant',
                title: ko ? '글리치 어시스턴트 연결' : 'Connect Glitch Assistant',
                subtitle: ko ? '연결된 서버가 없습니다' : 'No server is connected',
                icon: Symbols.link_rounded,
              ),
          ],
        ),
        if (aiApiProvidersGlitch.contains(translator))
          AiApiSettingsGlitch(provider: translator),
        if (assistant)
          const AssistantServerSettingsGlitch(
            AssistantServerFeatureGlitch.translate,
          ),
        ShioriSettingsGroup(
          title: ko ? '언어' : 'Languages',
          children: const [
            PageTranslateTilesGlitch.parts([PageTranslatePartGlitch.languages]),
          ],
        ),
        ShioriSettingsGroup(
          title: ko ? '만화' : 'Manga',
          children: [
            const PageTranslateTilesGlitch.parts([
              PageTranslatePartGlitch.recognition,
            ]),
            if (deviceOcrPlatformGlitch) const OcrComputeUnitsTileGlitch(),
            if (deviceOcrPlatformGlitch)
              const OcrComputeUnitsTileGlitch(decode: true),
            if (deviceOcrPlatformGlitch) const OcrPreloadTileGlitch(),
            const PageTranslateTilesGlitch.parts([
              PageTranslatePartGlitch.compatible,
            ]),
            if (deviceOcrPlatformGlitch)
              GlitchSettingsLinkRowGlitch(
                route: '/glitchModels',
                title: ko ? '모델 설정' : 'Model settings',
                icon: Symbols.deployed_code_rounded,
              ),
          ],
        ),
        if (assistantOcr)
          const AssistantServerSettingsGlitch(
            AssistantServerFeatureGlitch.recognition,
          ),
        ShioriSettingsGroup(
          title: ko ? '미리 처리' : 'Ahead of reading',
          children: const [
            TranslatePrefetchAmountTileGlitch(),
            DownloadTranslateTileGlitch(),
          ],
        ),
        ShioriSettingsGroup(
          title: ko ? '저장공간' : 'Storage',
          children: const [
            TranslationCacheManagerTileGlitch(),
            NovelTranslationCacheTileGlitch(),
          ],
        ),
      ],
    );
  }
}
