import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/page_turn_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:material_ui/material_ui.dart';

class PageTurnTileGlitch extends ConsumerWidget {
  const PageTurnTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    return ShioriSwitchRow(
      key: const ValueKey('glitch-page-turn-skip-ltr'),
      title: ko
          ? '왼쪽에서 오른쪽으로 보기 넘김 애니메이션 생략'
          : 'Skip turn animation in left to right',
      value: ref.watch(pageTurnGlitchProvider),
      onChanged: (value) async {
        try {
          await ref.read(pageTurnGlitchProvider.notifier).setSkipLtr(value);
        } catch (_) {
          if (context.mounted) toastSaveFailedGlitch(context);
        }
      },
    );
  }
}
