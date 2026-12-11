import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/library_update_concurrency_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

class LibraryUpdateConcurrencyTileGlitch extends ConsumerWidget {
  const LibraryUpdateConcurrencyTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final config = ref.watch(libraryUpdateConfigGlitchProvider);
    final notifier = ref.read(libraryUpdateConfigGlitchProvider.notifier);
    Future<void> save({
      int? concurrency,
      int? perSource,
      bool? hideToast,
    }) async {
      try {
        await notifier.updateValues(
          concurrency: concurrency,
          perSource: perSource,
          hideToast: hideToast,
        );
      } catch (_) {
        if (context.mounted) {
          toastSaveFailedGlitch(context);
        }
      }
    }

    return Column(
      children: [
        ShioriValueRow<int>(
          icon: Symbols.sync_rounded,
          title: ko ? '보관함 동시 갱신' : 'Parallel library updates',
          value: config.concurrency,
          options: [
            for (final n in libraryUpdateConcurrencyChoicesGlitch)
              ShioriChoice(n, '$n'),
          ],
          onChanged: (v) => save(concurrency: v),
        ),
        ShioriValueRow<int>(
          icon: Symbols.language_rounded,
          title: ko ? '소스당 동시 갱신' : 'Parallel updates per source',
          value: config.perSource,
          options: [
            for (final n in libraryUpdatePerSourceChoicesGlitch)
              ShioriChoice(n, '$n'),
          ],
          onChanged: (v) => save(perSource: v),
        ),
        ShioriSwitchRow(
          title: ko ? '보관함 갱신 알림 끄기' : 'Hide library update toast',
          value: config.hideToast,
          onChanged: (v) => save(hideToast: v),
        ),
      ],
    );
  }
}
