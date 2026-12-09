import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/providers/fit_resize_glitch.dart';
export 'package:mangayomi/glitch/providers/fit_resize_glitch.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mangayomi/glitch/utils/toast_glitch.dart';

class FitResizeTileGlitch extends ConsumerWidget {
  const FitResizeTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(fitResizeProviderGlitch);
    return ShioriSwitchRow(
      title: ko ? '뷰포트 맞춤 리사이즈' : 'Fit-to-viewport resize',
      value: setting.asData?.value ?? false,
      onChanged: !setting.hasValue
          ? null
          : (value) async {
              try {
                await ref.read(fitResizeProviderGlitch.notifier).set(value);
              } catch (_) {
                if (context.mounted) {
                  toastSaveFailedGlitch(context);
                }
              }
            },
    );
  }
}
