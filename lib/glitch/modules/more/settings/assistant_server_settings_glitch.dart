import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import 'assistant_settings_controller_glitch.dart';

/// Glitch Assistant server settings, by the feature page that shows them
/// (they are not in Server management).
enum AssistantServerFeatureGlitch {
  /// Upscale › Server settings: concurrency and maximum pixels.
  upscale,

  /// Translation, when the translator is the Glitch Assistant: its models,
  /// instructions and stored translations.
  translate,

  /// Translation › Manga, when text recognition is the Glitch Assistant.
  recognition,

  /// Translation › Server AI API: the OpenAI and Claude keys and models the
  /// server uses.
  translateApi,
}

/// The Glitch Assistant server's settings for one feature, as groups to put
/// on that feature's settings page. Shows nothing while no Assistant address
/// is set, and one row to retry when the Assistant cannot be reached. On a
/// [page] of their own a bar shows while they load.
class AssistantServerSettingsGlitch extends ConsumerStatefulWidget {
  const AssistantServerSettingsGlitch(
    this.feature, {
    super.key,
    this.page = false,
  });

  final AssistantServerFeatureGlitch feature;
  final bool page;

  @override
  ConsumerState<AssistantServerSettingsGlitch> createState() => _State();
}

class _State extends ConsumerState<AssistantServerSettingsGlitch>
    with AssistantSettingsControllerGlitch {
  String _url = '';

  @override
  void initState() {
    super.initState();
    ref.listenManual(remoteUpscaleConfigProviderGlitch, (_, next) {
      final url = next.value?.url ?? '';
      if (url.isEmpty || url == _url) return;
      _url = url;
      unawaited(Future.microtask(load));
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    final url = ref.watch(remoteUpscaleConfigProviderGlitch).value?.url ?? '';
    if (url.isEmpty) return const SizedBox.shrink();
    final settings = assistantSettings;
    final server = label('어시스턴트 서버', 'Assistant server');
    final serverFooter = label(
      '어시스턴트 서버에 저장되며, 이 서버를 쓰는 모든 기기에 적용됩니다.',
      'Saved on the Assistant server, for every device that uses it.',
    );
    if (settings == null) {
      if (error == null) {
        return widget.page
            ? const ShioriProgressBar(height: 2)
            : const SizedBox.shrink();
      }
      return ShioriSettingsGroup(
        children: [
          ShioriSettingRow(
            key: const ValueKey('assistant-retry'),
            title: widget.feature == AssistantServerFeatureGlitch.recognition
                ? label('어시스턴트 글자 인식', 'Assistant OCR')
                : server,
            subtitle: error,
            enabled: !busy,
            onTap: load,
          ),
        ],
      );
    }
    final instructionDefaults =
        assistant?['translationInstructionDefaults'] as Map?;
    final groups = switch (widget.feature) {
      AssistantServerFeatureGlitch.upscale => [
        ShioriSettingsGroup(
          title: server,
          footer: serverFooter,
          children: [
            field(
              'Concurrency',
              '서버 동시 처리 수',
              'Server concurrency',
              number: true,
              minimum: 1,
              maximum: 100,
            ),
            field(
              'MaxPixels',
              '서버 최대 픽셀(0=제한 없음)',
              'Server maximum pixels (0 = no limit)',
              number: true,
              minimum: 0,
            ),
          ],
        ),
      ],
      AssistantServerFeatureGlitch.translate => [
        ShioriSettingsGroup(
          title: server,
          footer: serverFooter,
          children: [
            if (settings.containsKey('TranslateModel'))
              field(
                'TranslateModel',
                '번역 모델 (만화·소설)',
                'Translation model (manga and novel)',
                model: true,
              )
            else ...[
              field('TranslateManga', '만화 번역 모델', 'Manga model', model: true),
              field('TranslateNovel', '소설 번역 모델', 'Novel model', model: true),
            ],
            if (settings.containsKey('LocalApiModel'))
              field(
                'LocalApiModel',
                '로컬 API 모델',
                'Local API model',
                model: true,
              ),
            if (settings.containsKey('LlmContext'))
              field(
                'LlmContext',
                '로컬 모델 컨텍스트(토큰)',
                'Local model context (tokens)',
                number: true,
                minimum: 1024,
                maximum: 262144,
              ),
            if (settings.containsKey('TranslateModel'))
              toggle(
                'TranslateWarm',
                '마지막 사용 로컬 모델 미리 적재',
                'Preload last used local model',
              )
            else
              toggle('TranslateWarm', '번역 모델 미리 적재', 'Preload translation'),
            if (settings.containsKey('LocalApi'))
              toggle(
                'LocalApi',
                '로컬 모델 OpenAI 호환 API',
                'Local model OpenAI-compatible API',
              ),
            AssistantServerSettingsLinkGlitch(
              AssistantServerFeatureGlitch.translateApi,
              title: label('서버 AI API', 'Server AI API'),
              subtitle: label(
                'OpenAI · Claude 키와 모델',
                'OpenAI and Claude keys and models',
              ),
            ),
          ],
        ),
        if (settings.containsKey('TranslateMangaInstructions'))
          ShioriSettingsGroup(
            title: label('번역 지침', 'Translation instructions'),
            children: [
              for (final (key, korean, english) in [
                ('TranslateMangaInstructions', '만화 지침', 'Manga instructions'),
                ('TranslateNovelInstructions', '소설 지침', 'Novel instructions'),
              ])
                field(
                  key,
                  korean,
                  english,
                  multiline: true,
                  reset: instructionDefaults?[key] as String?,
                  empty: label('추가 지침 없음', 'No extra instructions'),
                ),
            ],
          ),
        ShioriSettingsGroup(
          title: label('어시스턴트 번역 저장소', 'Assistant stored translations'),
          children: storedTranslationRows(),
        ),
      ],
      AssistantServerFeatureGlitch.recognition => [
        ShioriSettingsGroup(
          title: label('어시스턴트 글자 인식', 'Assistant OCR'),
          footer: serverFooter,
          children: [
            field(
              'OCRConcurrency',
              '글자 인식 동시 처리 수',
              'OCR concurrency',
              number: true,
              minimum: 1,
              maximum: 100,
            ),
            toggle('OCRWarm', '글자 인식 미리 적재', 'Preload OCR'),
          ],
        ),
      ],
      AssistantServerFeatureGlitch.translateApi => [
        ShioriSettingsGroup(
          title: label('서버 AI API', 'Server AI API'),
          footer: serverFooter,
          children: [
            field(
              'OpenaiApiKey',
              'OpenAI API 키',
              'OpenAI API key',
              secret: true,
            ),
            field(
              'OpenaiModel',
              'OpenAI 번역 모델',
              'OpenAI translation model',
              model: true,
              provider: 'openai',
            ),
            field(
              'ClaudeApiKey',
              'Claude API 키',
              'Claude API key',
              secret: true,
            ),
            field(
              'ClaudeModel',
              'Claude 번역 모델',
              'Claude translation model',
              model: true,
              provider: 'claude',
            ),
          ],
        ),
      ],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy) const ShioriProgressBar(height: 2),
        if (error != null)
          ShioriSettingsGroup(children: [ShioriSettingRow(title: error!)]),
        ...groups,
      ],
    );
  }
}

/// A row that opens [feature]'s Glitch Assistant server settings on a page
/// of their own, so server values do not sit beside this device's.
class AssistantServerSettingsLinkGlitch extends StatelessWidget {
  const AssistantServerSettingsLinkGlitch(
    this.feature, {
    super.key,
    required this.title,
    this.subtitle,
  });

  final AssistantServerFeatureGlitch feature;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => ShioriSettingRow(
    title: title,
    subtitle: subtitle,
    icon: Symbols.dns_rounded,
    trailing: const Icon(Symbols.chevron_right_rounded),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SingleChildScrollView(
            padding: pageInsets(context),
            child: AssistantServerSettingsGlitch(feature, page: true),
          ),
        ),
      ),
    ),
  );
}
