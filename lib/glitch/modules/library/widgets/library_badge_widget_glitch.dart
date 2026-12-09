import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/glitch/modules/library/providers/library_counts_glitch.dart';
import 'package:mangayomi/modules/library/widgets/library_entry_utils.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

final Map<int, ({int unread, int downloaded})> _badgeCountCache = {};

@visibleForTesting
void clearLibraryBadgeCountCache() {
  _badgeCountCache.clear();
}

class LibraryBadgeWidgetGlitch extends ConsumerWidget {
  final Manga entry;
  final bool showLocal;
  final bool showDownloaded;
  final Settings settings;

  const LibraryBadgeWidgetGlitch({
    super.key,
    required this.entry,
    required this.showLocal,
    required this.showDownloaded,
    required this.settings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasLocal = showLocal && (entry.isLocalArchive ?? false);
    final id = entry.id;
    final selected = ref.watch(
      libraryCountsGlitchProvider.select((value) {
        final counts = value.asData?.value;
        if (counts == null) return null;
        final entryCounts = counts.of(id);
        return (
          unread: entryCounts.unread(scanlatorFilterGlitch(settings, id)),
          downloaded: showDownloaded ? entryCounts.downloaded : 0,
        );
      }),
    );
    int unread, downloaded;
    if (selected == null) {
      final cached = id == null ? null : _badgeCountCache[id];
      unread = cached?.unread ?? 0;
      downloaded = cached?.downloaded ?? 0;
    } else {
      unread = selected.unread;
      downloaded = selected.downloaded;
      if (id != null) {
        _badgeCountCache[id] = (unread: unread, downloaded: downloaded);
        if (_badgeCountCache.length > 512) {
          _badgeCountCache.remove(_badgeCountCache.keys.first);
        }
      }
    }
    if (!showDownloaded) downloaded = 0;
    if (!hasLocal && downloaded == 0 && unread == 0) {
      return const SizedBox.shrink();
    }
    final c = context.shiori.color;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        if (hasLocal) EntryBadgeChip(label: context.l10n.local),
        if (downloaded > 0)
          EntryBadgeChip(label: downloaded.toString(), tone: c.downloaded),
        if (unread > 0)
          EntryBadgeChip(label: unread.toString(), tone: c.unread),
      ],
    );
  }
}
