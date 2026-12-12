import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/manga/reader/neural_engine_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_cache_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_limit_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_options_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_server_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:mangayomi/glitch/providers/neural_engine_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';

/// Where manga is upscaled and with which model, for the rows that open this
/// page: "This device · waifu2x".
String? upscaleSummaryGlitch(WidgetRef ref, bool ko) {
  final global = ref.watch(mangaUpscaleProviderGlitch).value;
  if (global == null) return null;
  final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
  final processor = upscaleProcessorGlitch(global, remote);
  return [
    upscaleProcessorLabelGlitch(processor, ko),
    if (processor != UpscaleProcessorGlitch.off)
      globalUpscaleModelGlitch(global, remote).label(ko),
  ].join(' · ');
}

/// Glitch › Upscale › Manga: the only place manga upscale is configured
/// for every series. Per-series and per-extension choices stay in context
/// and link here.
///
/// The first group picks where pages are upscaled and with which model;
/// the group after it holds only what that processor uses, so this device's
/// options and the Glitch Assistant's never show side by side.
///
/// While upscaling is off this device's options stay, unless the Glitch
/// Assistant was the last processor: a series can still turn upscaling on,
/// and its model has to be downloaded somewhere.
class UpscaleMangaSettingsGlitch extends ConsumerWidget {
  const UpscaleMangaSettingsGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final global =
        ref.watch(mangaUpscaleProviderGlitch).value ??
        MangaUpscaleModeGlitch.off;
    final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
    final processor = upscaleProcessorGlitch(global, remote);
    final connected = (remote?.url.trim() ?? '').isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ShioriSettingsGroup(
          footer: ko
              ? '모델은 작품별 설정, 확장 기본값, 이 설정 순서로 적용됩니다. 처리 장치는 모든 작품에 같습니다.'
              : 'A series model comes first, then the extension default, '
                    'then this one. Every series uses the same processor.',
          children: [
            const MangaUpscaleTileGlitch(),
            if (processor == UpscaleProcessorGlitch.assistant && !connected)
              GlitchSettingsLinkRowGlitch(
                route: '/glitchAssistant',
                title: ko ? '글리치 어시스턴트 연결' : 'Connect Glitch Assistant',
                subtitle: ko ? '연결된 서버가 없습니다' : 'No server is connected',
                icon: Symbols.link_rounded,
              ),
            if (processor != UpscaleProcessorGlitch.off)
              const UpscaleMaxPixelsTileGlitch(),
          ],
        ),
        if (!upscaleOnAssistantGlitch(global, remote))
          ShioriSettingsGroup(
            title: ko ? '이 기기' : 'This device',
            children: [
              const NeuralEngineTileGlitch(),
              // Without an NPU the files are for text recognition only, so
              // the row is on the Translation page.
              if (NeuralEngineGlitch.platform) const NpuPrepareTileGlitch(),
              GlitchSettingsLinkRowGlitch(
                route: '/glitchModels',
                title: ko ? '모델 다운로드' : 'Model downloads',
                icon: Symbols.deployed_code_rounded,
              ),
            ],
          ),
        if (processor == UpscaleProcessorGlitch.assistant && connected)
          ShioriSettingsGroup(
            title: ko ? '글리치 어시스턴트' : 'Glitch Assistant',
            footer: ko
                ? '서버 연결은 글리치 어시스턴트 화면에서 바꿉니다.'
                : 'Change the server connection in Glitch Assistant.',
            children: [
              const RemoteUpscaleOptionTilesGlitch(),
              AssistantServerSettingsLinkGlitch(
                AssistantServerFeatureGlitch.upscale,
                title: ko ? '서버 설정' : 'Server settings',
                subtitle: ko
                    ? '서버 동시 처리 수 · 서버 최대 픽셀'
                    : 'Server concurrency and maximum pixels',
              ),
            ],
          ),
        ShioriSettingsGroup(
          title: ko ? '미리 처리' : 'Ahead of reading',
          children: const [
            UpscalePrefetchAmountTileGlitch(),
            DownloadUpscaleTileGlitch(),
          ],
        ),
        ShioriSettingsGroup(
          title: ko ? '표시' : 'Display',
          children: const [
            UpscaleOptionTileGlitch(UpscaleOptionGlitch.label),
            UpscaleOptionTileGlitch(UpscaleOptionGlitch.downloadLabel),
            UpscaleOptionTileGlitch(UpscaleOptionGlitch.queue),
          ],
        ),
        ShioriSettingsGroup(
          title: ko ? '저장공간' : 'Storage',
          children: const [UpscaleCacheTileGlitch()],
        ),
      ],
    );
  }
}
