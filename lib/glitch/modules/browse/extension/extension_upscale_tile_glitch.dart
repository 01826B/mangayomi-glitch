import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/extension_upscale_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_model_choice_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';

class ExtensionUpscaleTileGlitch<T extends Enum> extends ConsumerWidget {
  const ExtensionUpscaleTileGlitch({
    super.key,
    required this.sourceId,
    required this.provider,
    required this.choices,
    required this.label,
  });

  final int sourceId;
  final AsyncNotifierProvider<ExtensionUpscaleSettingGlitch<T>, Map<int, T>>
  provider;
  final List<T> choices;
  final String Function(T mode, bool ko) label;

  String? subtitle(T mode, bool ko) => mode is MangaUpscaleModeGlitch
      ? mangaUpscaleModelSubtitleGlitch(mode, ko)
      : null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(provider);
    final mode = setting.asData?.value[sourceId];
    final supported = choices.contains(mode);
    return ShioriValueRow<String>(
      title: ko ? '확장 기본 업스케일' : 'Extension default upscale',
      value: mode?.name ?? 'default',
      options: [
        ShioriChoice('default', ko ? '글리치 기본값 사용' : 'Use Glitch default'),
        if (mode != null && !supported)
          ShioriChoice(
            mode.name,
            '${label(mode, ko)} (${ko ? '저장된 설정' : 'Saved setting'})',
          ),
        for (final option in choices)
          ShioriChoice(
            option.name,
            label(option, ko),
            subtitle: subtitle(option, ko),
          ),
      ],
      onChanged: !setting.hasValue
          ? null
          : (value) async {
              try {
                await ref
                    .read(provider.notifier)
                    .setMode(
                      sourceId,
                      choices
                          .where((option) => option.name == value)
                          .firstOrNull,
                    );
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}
