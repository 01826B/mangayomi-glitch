import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/manga/reader/translate_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/model_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/translate_settings_glitch.dart';
import 'package:mangayomi/glitch/providers/download_translate_setting_glitch.dart';
import 'package:mangayomi/glitch/providers/ocr_preload_setting_glitch.dart';
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:shiori/shiori.dart';

import 'assistant_fake_glitch.dart';

class _Translate extends PageTranslateNotifierGlitch {
  _Translate([this.translator]);
  final String? translator;
  @override
  Future<PageTranslateSettingGlitch> build() async => translator == null
      ? const PageTranslateSettingGlitch(enabled: true)
      : PageTranslateSettingGlitch(enabled: true, translator: translator!);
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
  for (final language in ['en', 'ko']) {
    testWidgets('translation page groups every global row once ($language)', (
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
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationsDelegates,
            home: const Scaffold(
              body: SingleChildScrollView(child: TranslateSettingsGlitch()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ko = language == 'ko';
      final groups = [
        ko ? '번역 엔진' : 'Translator',
        ko ? '언어' : 'Languages',
        ko ? '만화' : 'Manga',
        ko ? '미리 처리' : 'Ahead of reading',
        ko ? '저장공간' : 'Storage',
      ];
      final labels = tester
          .widgetList<ShioriSettingsGroup>(find.byType(ShioriSettingsGroup))
          .map((group) => group.title)
          .whereType<String>()
          .toList();
      expect(labels, groups);
      final rows = [
        ko ? '번역 수단' : 'Translator',
        ko ? '번역 일관성 요약' : 'Translation consistency summary',
        ko ? '원문 언어' : 'Source language',
        ko ? '번역 언어' : 'Translation language',
        if (deviceOcrPlatformGlitch) ko ? '글자 인식' : 'Text recognition',
        if (deviceOcrPlatformGlitch)
          ko ? '기기 글자 인식 모델' : 'On-device recognition model',
        ko ? '호환번역 요청' : 'Compatible translation requests',
        ko ? '번역 캐시 관리' : 'Manage translation cache',
        ko ? '번역 캐시 초기화' : 'Reset translation cache',
      ];
      for (final row in rows) {
        expect(
          find.byWidgetPredicate(
            (w) =>
                (w is ShioriSettingRow && w.title == row) ||
                (w is ShioriSwitchRow && w.title == row),
          ),
          findsOneWidget,
          reason: row,
        );
      }
      final tops = [
        for (final row in rows)
          tester
              .getTopLeft(
                find.byWidgetPredicate(
                  (w) =>
                      (w is ShioriSettingRow && w.title == row) ||
                      (w is ShioriSwitchRow && w.title == row),
                ),
              )
              .dy,
      ];
      expect(tops, [...tops]..sort(), reason: rows.join(' > '));
      expect(find.byType(GlitchSettingsLinkRowGlitch), findsNothing);
      expect(find.text(ko ? '오버레이 번역' : 'Overlay translation'), findsNothing);
      expect(
        find.text(
          ko ? '번역은 작품마다 켭니다. 뷰어 설정이나 작품 메뉴 › 번역 설정에서 켜세요.' : 'Translation is turned on per series, from the reader settings or the series menu › Translation settings.',
        ),
        findsOneWidget,
      );
    });
  }

  Widget page(String translator) => ProviderScope(
    overrides: [
      pageTranslateProviderGlitch.overrideWith(() => _Translate(translator)),
      translatePrefetchAmountProviderGlitch.overrideWith(_Prefetch.new),
      ocrPreloadSettingProviderGlitch.overrideWith(_OcrPreload.new),
      downloadTranslateSettingProviderGlitch.overrideWith(
        _DownloadTranslate.new,
      ),
      remoteUpscaleConfigProviderGlitch.overrideWith(
        () => AssistantConfigGlitch(const RemoteUpscaleConfigGlitch()),
      ),
    ],
    child: MaterialApp(
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: const Scaffold(
        body: SingleChildScrollView(child: TranslateSettingsGlitch()),
      ),
    ),
  );

  testWidgets(
    'an AI service shows only its own settings under the translator',
    (tester) async {
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(page('openai'));
      await tester.pumpAndSettle();
      final titles = tester
          .widgetList<ShioriSettingsGroup>(find.byType(ShioriSettingsGroup))
          .map((group) => group.title)
          .toList();
      expect(titles.take(3), ['Translator', 'OpenAI', 'Languages']);
      expect(titles, isNot(contains('Claude')));
      for (final row in ['API key', 'Model', 'Output limit']) {
        expect(find.text(row), findsOneWidget, reason: row);
      }
      expect(find.text('AI API'), findsNothing);
      expect(find.textContaining('Saved on this device'), findsOneWidget);
    },
  );

  testWidgets('the recognition model is here, upscale models are not', (
    tester,
  ) async {
    await tester.pumpWidget(
      page(PageTranslateSettingGlitch.translatorPlatform),
    );
    await tester.pumpAndSettle();
    final models = tester.widgetList<ModelDownloadRowGlitch>(
      find.byType(ModelDownloadRowGlitch),
    );
    expect(models.map((m) => m.id), [deviceOcrModelModeGlitch]);
    expect(models.single.selected, isFalse);
    expect(
      tester.getTopLeft(find.byType(OcrModelRowGlitch)).dy,
      greaterThan(tester.getTopLeft(find.text('Text recognition')).dy),
    );
    // Only platforms with device text recognition have this model.
  }, skip: !deviceOcrPlatformGlitch);

  testWidgets('the Glitch Assistant translator asks for a connection', (
    tester,
  ) async {
    await tester.pumpWidget(
      page(PageTranslateSettingGlitch.translatorAssistant),
    );
    await tester.pumpAndSettle();
    expect(find.text('Connect Glitch Assistant'), findsOneWidget);
    expect(find.text('OpenAI'), findsNothing);
    expect(find.text('API key'), findsNothing);
  });
}
