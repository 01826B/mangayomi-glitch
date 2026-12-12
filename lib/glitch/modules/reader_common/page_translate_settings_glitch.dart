import 'dart:convert';
import 'dart:io';

import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:mangayomi/glitch/services/apple_intelligence_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/reader_common/novel_translation_cache_tile_glitch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/translate/ai_api_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';

Future<void> showTranslationSettingsGlitch(BuildContext context, Manga manga) =>
    showShioriSheet<void>(
      context,
      title: context.koGlitch ? '번역 설정' : 'Translation settings',
      builder: (_) => PageTranslateTilesGlitch(
        mangaId: manga.id,
        novel: manga.itemType == ItemType.novel,
      ),
    );

/// The name of a translator that can still be picked, or null.
String? translatorLabelGlitch(String translator, bool ko) =>
    switch (translator) {
      PageTranslateSettingGlitch.translatorPlatform => ko ? '기본' : 'Default',
      PageTranslateSettingGlitch.translatorAssistant =>
        ko ? '글리치 어시스턴트' : 'Glitch Assistant',
      'openai' => 'OpenAI',
      'claude' => 'Claude',
      aiApiCompatibleGlitch => ko ? 'OpenAI 호환' : 'OpenAI compatible',
      _ => null,
    };

/// The model an AI service translates with on this device, or null when
/// [translator] isn't one or no model is set.
String? translatorModelGlitch(WidgetRef ref, String translator) {
  if (!aiApiProvidersGlitch.contains(translator)) return null;
  final model = ref.watch(aiApiProviderGlitch).value?.model(translator) ?? '';
  return model.isEmpty ? null : model;
}

/// The rows of the global translation setting, by the Glitch › Translation
/// group they belong to.
enum PageTranslatePartGlitch {
  /// 번역 수단 and 번역 일관성 요약. Glitch › Translation puts the chosen
  /// translator's own settings right under them.
  translator,

  /// 원문 언어 and 번역 언어.
  languages,

  /// 글자 인식 (or the Glitch Assistant switch where there is no device OCR).
  recognition,

  /// 호환번역 요청.
  compatible,
}

/// Translation setting rows.
///
/// With [mangaId] these are one series' override: its switch, translator,
/// recognition, languages and summary, a row that drops the override, and a
/// link to Glitch › Translation, where the setting for every series lives.
/// Without it they edit that global setting; [PageTranslateTilesGlitch.parts]
/// gives the global rows of some groups, as bare rows, for the
/// Glitch › Translation page to place in its own groups.
///
/// [summary] is a row about the current chapter's summary (the reader's
/// "View current summary"); it goes right under 번역 일관성 요약, inside the
/// group, so the group's footer and link stay last.
class PageTranslateTilesGlitch extends ConsumerWidget {
  const PageTranslateTilesGlitch({
    super.key,
    this.mangaId,
    this.novel = false,
    this.summary,
  }) : parts = PageTranslatePartGlitch.values,
       _bare = false;
  const PageTranslateTilesGlitch.parts(this.parts, {super.key})
    : mangaId = null,
      novel = false,
      summary = null,
      _bare = true;
  final bool novel;
  final int? mangaId;
  final Widget? summary;
  final List<PageTranslatePartGlitch> parts;
  final bool _bare;

  static String languageLabel(String code, bool ko) => switch (code) {
    'ko' => ko ? '한국어' : 'Korean',
    'en' => ko ? '영어' : 'English',
    'ja' => ko ? '일본어' : 'Japanese',
    'zh' => ko ? '중국어' : 'Chinese',
    'es' => ko ? '스페인어' : 'Spanish',
    'fr' => ko ? '프랑스어' : 'French',
    'de' => ko ? '독일어' : 'German',
    'pt' => ko ? '포르투갈어' : 'Portuguese',
    'ru' => ko ? '러시아어' : 'Russian',
    'id' => ko ? '인도네시아어' : 'Indonesian',
    'vi' => ko ? '베트남어' : 'Vietnamese',
    'th' => ko ? '태국어' : 'Thai',
    'ar' => ko ? '아랍어' : 'Arabic',
    _ => code,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final series = mangaId != null;
    final setting = ref.watch(effectivePageTranslateProviderGlitch(mangaId));
    final value = setting.asData?.value ?? const PageTranslateSettingGlitch();
    // A series override stores the whole setting, its on/off switch
    // included, so "reset" copies the global values and keeps the switch.
    final override = series
        ? ref.watch(pageTranslateOverrideProviderGlitch(mangaId!)).asData?.value
        : null;
    final global = ref.watch(pageTranslateProviderGlitch).asData?.value;
    String values(PageTranslateSettingGlitch s) =>
        jsonEncode(s.copyWith(enabled: true).toFileJson());
    final canReset =
        override != null &&
        global != null &&
        values(override) != values(global);
    final summarySupported = novel
        ? value.translator != PageTranslateSettingGlitch.translatorPlatform
        : value.summarySupported;
    Future<void> save(PageTranslateSettingGlitch? next) async {
      try {
        if (!series) {
          await ref.read(pageTranslateProviderGlitch.notifier).set(next!);
        } else {
          await ref
              .read(pageTranslateOverrideProviderGlitch(mangaId!).notifier)
              .set(next);
        }
      } catch (_) {
        if (context.mounted) toastSaveFailedGlitch(context);
      }
    }

    final translator = parts.contains(PageTranslatePartGlitch.translator);
    final languages = parts.contains(PageTranslatePartGlitch.languages);
    final recognition =
        !novel && parts.contains(PageTranslatePartGlitch.recognition);
    final compatible =
        !novel && parts.contains(PageTranslatePartGlitch.compatible);
    final appLanguage = ko ? '앱 언어' : 'App language';
    final summaryRow = ShioriSwitchRow(
      title: ko ? '번역 일관성 요약' : 'Translation consistency summary',
      value: value.consistencySummary && summarySupported,
      onChanged: !setting.hasValue || !summarySupported
          ? null
          : (enabled) => save(value.copyWith(consistencySummary: enabled)),
    );
    final rows = <Widget>[
      if (series)
        ShioriSwitchRow(
          icon: Symbols.translate_rounded,
          title: novel
              ? (ko ? '번역' : 'Translation')
              : (ko ? '오버레이 번역' : 'Overlay translation'),
          value:
              value.enabled &&
              (!novel ||
                  value.translator !=
                      PageTranslateSettingGlitch.translatorPlatform),
          onChanged: !setting.hasValue
              ? null
              : (enabled) => save(
                  value.copyWith(
                    enabled: enabled,
                    translator:
                        novel &&
                            value.translator ==
                                PageTranslateSettingGlitch.translatorPlatform
                        ? PageTranslateSettingGlitch.translatorAssistant
                        : value.translator,
                  ),
                ),
        ),
      if (recognition && deviceOcrPlatformGlitch)
        _choiceTile(
          context,
          title: ko ? '글자 인식' : 'Text recognition',
          icon: Symbols.document_scanner_rounded,
          current: value.ocr,
          enabled: setting.hasValue,
          options: [
            ShioriChoice(
              PageTranslateSettingGlitch.ocrPlatform,
              ko ? '기본' : 'Default',
            ),
            ShioriChoice(
              PageTranslateSettingGlitch.assistant('nova'),
              ko ? '글리치 어시스턴트' : 'Glitch Assistant',
            ),
            ShioriChoice(
              PageTranslateSettingGlitch.ocrDevice,
              ko ? '기기 (Nova)' : 'On device (Nova)',
            ),
          ],
          onPicked: (ocr) => save(value.copyWith(ocr: ocr)),
        ),
      if (recognition && !deviceOcrPlatformGlitch)
        ShioriSwitchRow(
          title: ko ? '글리치 어시스턴트' : 'Glitch Assistant',
          value: PageTranslateSettingGlitch.isAssistant(value.ocr),
          onChanged: !setting.hasValue
              ? null
              : (enabled) => save(
                  value.copyWith(
                    ocr: enabled
                        ? PageTranslateSettingGlitch.assistant('nova')
                        : PageTranslateSettingGlitch.ocrPlatform,
                  ),
                ),
        ),
      if (compatible)
        ShioriSwitchRow(
          title: ko ? '호환번역 요청' : 'Compatible translation requests',
          value: value.compatible,
          onChanged: !setting.hasValue
              ? null
              : (enabled) => save(value.copyWith(compatible: enabled)),
        ),
      if (translator && series) summaryRow,
      if (translator && series && summary != null) summary!,
      if (translator)
        _choiceTile(
          context,
          title: ko ? '번역 수단' : 'Translator',
          // The global page has the model in the group under this row.
          subtitle: series
              ? translatorModelGlitch(ref, value.translator)
              : null,
          icon: Symbols.smart_toy_rounded,
          current: value.translator,
          enabled: setting.hasValue,
          options: [
            for (final translator in [
              if (!novel) PageTranslateSettingGlitch.translatorPlatform,
              PageTranslateSettingGlitch.translatorAssistant,
              ...aiApiProvidersGlitch,
            ])
              ShioriChoice(translator, translatorLabelGlitch(translator, ko)!),
          ],
          onPicked: (translator) =>
              save(value.copyWith(translator: translator)),
        ),
      if (translator && !series) summaryRow,
      if (languages)
        _languageTile(
          context,
          title: ko ? '원문 언어' : 'Source language',
          current: value.source,
          auto: ko ? '소스 언어' : 'Source setting',
          codes: PageTranslateSettingGlitch.sources,
          enabled: setting.hasValue,
          onPicked: (code) => save(
            PageTranslateSettingGlitch(
              enabled: value.enabled,
              source: code,
              target: value.target,
              ocr: value.ocr,
              translator: value.translator,
              compatible: value.compatible,
              consistencySummary: value.consistencySummary,
            ),
          ),
        ),
      if (languages)
        _languageTile(
          context,
          title: ko ? '번역 언어' : 'Translation language',
          current: value.target,
          auto: appLanguage,
          codes: PageTranslateSettingGlitch.targets,
          enabled: setting.hasValue,
          onPicked: (code) => save(
            PageTranslateSettingGlitch(
              enabled: value.enabled,
              source: value.source,
              target: code,
              ocr: value.ocr,
              translator: value.translator,
              compatible: value.compatible,
              consistencySummary: value.consistencySummary,
            ),
          ),
        ),
      if (novel && series) NovelTranslationCacheTileGlitch(mangaId: mangaId),
      if (canReset)
        ShioriSettingRow(
          title: ko ? '모든 작품 설정으로 되돌리기' : 'Reset to settings for every series',
          icon: Symbols.restart_alt_rounded,
          onTap: () =>
              save(override.enabled ? global.copyWith(enabled: true) : null),
        ),
      if (series)
        GlitchSettingsLinkRowGlitch(
          section: 'translate',
          title: ko ? '번역 설정' : 'Translation settings',
          subtitle: ko ? '모든 작품에 적용' : 'For every series',
          icon: Symbols.tune_rounded,
        ),
    ];
    if (_bare) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: rows,
      );
    }
    final seriesOnly = ko ? '이 작품에만 적용됩니다.' : 'Applies to this series only.';
    return ShioriSettingsGroup(
      footer: !series
          ? null
          : novel
          ? (ko
                ? '$seriesOnly 번역은 자동 저장되며, 다운로드한 회차도 이어서 번역합니다.'
                : '$seriesOnly Translations are saved automatically, including downloaded chapters.')
          : seriesOnly,
      children: rows,
    );
  }

  Widget _choiceTile(
    BuildContext context, {
    required String title,
    String? subtitle,
    required IconData icon,
    required String current,
    required bool enabled,
    required List<ShioriChoice<String>> options,
    required Future<void> Function(String value) onPicked,
  }) => ShioriSettingRow(
    title: title,
    subtitle: subtitle,
    icon: icon,
    enabled: enabled,
    trailing: Text(
      current == appleIntelligenceGlitch
          ? aiApiErrorTextGlitch(
              const AppleIntelligenceErrorGlitch('unavailable'),
              ko: context.koGlitch,
            )!
          : retiredTranslatorsGlitch.containsKey(current)
          ? aiApiErrorTextGlitch(
              const HttpException('device_translation_unavailable'),
              ko: context.koGlitch,
            )!
          : options
                .firstWhere(
                  (o) => o.value == current,
                  orElse: () => options.first,
                )
                .label,
    ),
    onTap: !enabled
        ? null
        : () async {
            final picked = await showShioriChoice<String>(
              context,
              title: title,
              selected: current,
              options: options,
            );
            if (picked == null || !context.mounted) return;
            await onPicked(picked);
          },
  );

  Widget _languageTile(
    BuildContext context, {
    required String title,
    required String? current,
    required String auto,
    required List<String> codes,
    required bool enabled,
    required Future<void> Function(String? code) onPicked,
  }) {
    final ko = context.koGlitch;
    return ShioriSettingRow(
      title: title,
      icon: Symbols.language_rounded,
      enabled: enabled,
      trailing: Text(current == null ? auto : languageLabel(current, ko)),
      onTap: !enabled
          ? null
          : () async {
              final picked = await showShioriChoice<String>(
                context,
                title: title,
                selected: current ?? '',
                options: [
                  ShioriChoice('', auto),
                  for (final code in codes)
                    ShioriChoice(code, languageLabel(code, ko)),
                ],
              );
              if (picked == null || !context.mounted) return;
              await onPicked(picked.isEmpty ? null : picked);
            },
    );
  }
}
