import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_glitch.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_tiles_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/neural_engine_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/translate_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_screen_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/model_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/reader_settings_reset_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_screen_glitch.dart';
import 'package:mangayomi/glitch/providers/download_translate_setting_glitch.dart';
import 'package:mangayomi/glitch/providers/ocr_preload_setting_glitch.dart';
import 'package:mangayomi/glitch/services/translate/ai_api_glitch.dart';
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:shiori/shiori.dart';

/// Upscaling on this device, so the page shows this device's rows.
class _SavedManga extends MangaUpscaleSettingGlitch {
  @override
  Future<MangaUpscaleModeGlitch> build() async =>
      MangaUpscaleModeGlitch.waifu2x;
}

class _SavedVideo extends VideoModeSettingGlitch<VideoUpscaleModeGlitch> {
  _SavedVideo()
    : super(VideoUpscaleModeGlitch.file, VideoUpscaleModeGlitch.choices);

  @override
  Future<VideoUpscaleModeGlitch> build() async => VideoUpscaleModeGlitch.artcnn;
}

class _Translate extends PageTranslateNotifierGlitch {
  _Translate([this.translator = PageTranslateSettingGlitch.translatorPlatform]);
  final String translator;
  @override
  Future<PageTranslateSettingGlitch> build() async =>
      PageTranslateSettingGlitch(enabled: true, translator: translator);
}

class _AiApi extends AiApiNotifierGlitch {
  @override
  Future<AiApiSettingGlitch> build() async =>
      const AiApiSettingGlitch(models: {'openai': 'my-model'});
}

class _Prefetch extends TranslatePrefetchAmountGlitch {
  @override
  Future<int> build() async => 2;
}

class _OcrPreload extends OcrPreloadSettingNotifierGlitch {
  @override
  Future<bool> build() async => false;
}

class _DownloadTranslate extends DownloadTranslateSettingNotifierGlitch {
  @override
  Future<bool> build() async => false;
}

void main() {
  testWidgets('translation keeps shared rows above the Manga group', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pageTranslateProviderGlitch.overrideWith(_Translate.new),
          translatePrefetchAmountProviderGlitch.overrideWith(_Prefetch.new),
          ocrPreloadSettingProviderGlitch.overrideWith(_OcrPreload.new),
          downloadTranslateSettingProviderGlitch.overrideWith(
            _DownloadTranslate.new,
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const GlitchSectionScreenGlitch('translate'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final titles = [
      'Translator',
      'Translation consistency summary',
      'Source language',
      'Translation language',
      'MANGA',
      if (deviceOcrPlatformGlitch) 'Text recognition',
      if (!deviceOcrPlatformGlitch) 'Glitch Assistant',
      if (deviceOcrPlatformGlitch) ...[
        'On-device recognition model',
        'Text recognition compute unit',
        'Load device text recognition model at startup',
      ],
      'Compatible translation requests',
      'Translate ahead',
      'Translate downloads ahead',
      'Manage translation cache',
      'Reset translation cache',
    ];
    final tops = [
      for (final title in titles) tester.getTopLeft(find.text(title)).dy,
    ];
    expect(tops, [...tops]..sort(), reason: titles.join(' > '));
    expect(find.text('Assistant translation'), findsNothing);
    expect(find.text('Overlay translation'), findsNothing);
    expect(find.byType(ShioriSwitchRow), findsNWidgets(4));
  });

  for (final language in ['ko', 'en']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'upscale navigation in $language/$brightness at 200 percent',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(320, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final router = GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const GlitchSettingsScreen(),
              ),
              GoRoute(
                path: '/glitchSection',
                builder: (_, state) =>
                    GlitchSectionScreenGlitch(state.extra! as String),
              ),
              GoRoute(
                path: '/glitchModels',
                builder: (_, _) => const ModelSettingsScreenGlitch(),
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                videoUpscaleModeProviderGlitch.overrideWith(_SavedVideo.new),
                mangaUpscaleProviderGlitch.overrideWith(_SavedManga.new),
                installedUpscaleModelsProviderGlitch.overrideWith(
                  (ref) async => {1},
                ),
              ],
              child: MaterialApp.router(
                routerConfig: router,
                locale: Locale(language),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: appLocalizationsDelegates,
                theme: ThemeData(brightness: brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final ko = language == 'ko';
          final models = ko ? '업스케일 모델 관리' : 'Manage upscale models';
          final now = ko ? '이 기기 · waifu2x' : 'This device · waifu2x';
          // Models are on their feature's page; the feature says which one
          // it uses.
          expect(find.text(ko ? '모델 설정' : 'Model settings'), findsNothing);
          expect(find.text(models), findsNothing);
          expect(find.text('${ko ? '만화' : 'Manga'} · $now'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('glitch-section-upscale')),
            200,
          );
          await tester.tap(
            find.byKey(const ValueKey('glitch-section-upscale')),
          );
          await tester.pumpAndSettle();
          expect(find.text(language == 'ko' ? '만화' : 'Manga'), findsOneWidget);
          expect(find.text(now), findsOneWidget);
          expect(find.text(language == 'ko' ? '애니' : 'Anime'), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('glitch-section-upscale-anime')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(VideoUpscaleTilesGlitch), findsOneWidget);
          expect(find.text('ArtCNN'), findsOneWidget);
          expect(find.byType(VideoEnhanceTileGlitch), findsNothing);
          expect(find.text(models), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('glitch-section-upscale-manga')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(NpuPrepareTileGlitch), findsNothing);
          expect(find.byType(VideoUpscaleTilesGlitch), findsNothing);
          await tester.scrollUntilVisible(find.text(models), 200);
          await tester.tap(find.text(models));
          await tester.pumpAndSettle();
          expect(find.byType(ModelSettingsScreenGlitch), findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.text(language == 'ko' ? '애니' : 'Anime'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  test(
    'player keeps overlay and controls without duplicate enhancement menus',
    () {
      final player = GlitchSectionGlitch.of('player')!.children();
      expect(
        player.whereType<VideoEnhanceTileGlitch>().single.option,
        VideoEnhanceGlitch.overlay,
      );
      expect(player.whereType<VideoEnhanceSectionGlitch>(), isEmpty);
      expect(player.whereType<VideoUpscaleTilesGlitch>(), isEmpty);
      expect(
        GlitchSectionGlitch.all.map((s) => s.id),
        isNot(contains('upscale-anime')),
      );
    },
  );

  testWidgets('Glitch screen groups Features, Connections and App', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const GlitchSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final groups = tester
        .widgetList<ShioriSettingsGroup>(find.byType(ShioriSettingsGroup))
        .toList();
    expect(groups.map((g) => g.title), ['Features', 'Connections', 'App']);
    double top(String key) =>
        tester.getTopLeft(find.byKey(ValueKey('glitch-section-$key'))).dy;
    final assistant = tester.getTopLeft(find.byType(GlitchAssistantTile)).dy;
    final liveSync = tester.getTopLeft(find.text('Live Sync')).dy;
    final app = [
      for (final s in GlitchSectionGlitch.all)
        if (!GlitchSettingsScreen.features.contains(s.id)) top(s.id),
    ];
    final reset = tester
        .getTopLeft(find.byType(ReaderSettingsResetTileGlitch))
        .dy;
    final order = [
      top('upscale'),
      top('translate'),
      assistant,
      liveSync,
      ...app,
      reset,
    ];
    expect(order, [...order]..sort());
    expect(find.text('AI API'), findsNothing);
    expect(find.text('Model settings'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Glitch screen says what translates and with which model', (
    tester,
  ) async {
    for (final (translator, label) in [
      (PageTranslateSettingGlitch.translatorPlatform, 'Default'),
      (PageTranslateSettingGlitch.translatorAssistant, 'Glitch Assistant'),
      ('openai', 'OpenAI · my-model'),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(translator),
          overrides: [
            pageTranslateProviderGlitch.overrideWith(
              () => _Translate(translator),
            ),
            aiApiProviderGlitch.overrideWith(_AiApi.new),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationsDelegates,
            home: const GlitchSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('glitch-section-translate')),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: translator,
      );
    }
  });
}
