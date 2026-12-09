import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/providers/prefetch_amount_glitch.dart';
export 'package:mangayomi/glitch/providers/prefetch_amount_glitch.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mangayomi/glitch/utils/toast_glitch.dart';

class PrefetchAmountTileGlitch extends ConsumerWidget {
  const PrefetchAmountTileGlitch({
    required this.provider,
    required this.title,
    required this.fallback,
    super.key,
  });
  final AsyncNotifierProvider<PrefetchAmountNotifierGlitch, int> provider;
  final String title;
  final int fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setting = ref.watch(provider);
    return ShioriSettingRow(
      title: title,
      trailing: Text('${setting.asData?.value ?? fallback}'),
      onTap: !setting.hasValue
          ? null
          : () async {
              final value = await showShioriChoice<int>(
                context,
                title: title,
                selected: setting.asData?.value ?? fallback,
                options: [for (var i = 0; i <= 10; i++) ShioriChoice(i, '$i')],
              );
              if (value == null || !context.mounted) return;
              try {
                await ref.read(provider.notifier).set(value);
              } catch (_) {
                if (context.mounted) {
                  toastSaveFailedGlitch(context);
                }
              }
            },
    );
  }
}
