import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/providers/page_curl_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:material_ui/material_ui.dart';

class PageCurlTileGlitch extends ConsumerWidget {
  const PageCurlTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ShioriSwitchRow(
      key: const ValueKey('glitch-manga-page-curl'),
      title: context.koGlitch ? '플립북 스타일 페이지 넘김' : 'Flipbook-style page turn',
      value: ref.watch(pageCurlProviderGlitch).asData?.value ?? false,
      onChanged: (value) async {
        try {
          await ref.read(pageCurlProviderGlitch.notifier).set(value);
        } catch (_) {
          if (context.mounted) toastSaveFailedGlitch(context);
        }
      },
    );
  }
}
