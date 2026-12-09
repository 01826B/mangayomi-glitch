import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/glitch/modules/history/providers/history_data_glitch.dart';
import 'package:mangayomi/glitch/modules/library/providers/library_counts_glitch.dart';

import '../../../../modules/library/widgets/continue_shelf.dart';

final continueShelfEntriesGlitchProvider = FutureProvider.autoDispose
    .family<List<ContinueEntry>, ItemType>((ref, itemType) async {
      final history = ref.watch(
        historyDataGlitchProvider((itemType, '')).future,
      );
      final counts = ref.watch(libraryCountsGlitchProvider.future);
      return continueEntriesGlitch(await history, await counts);
    });

List<ContinueEntry> continueEntriesGlitch(
  HistoryDataGlitch data,
  LibraryCountsGlitch counts, {
  int limit = 12,
}) {
  if (limit <= 0) return const [];
  final sorted = [
    for (final row in data.entries) (row, int.tryParse(row.date ?? '') ?? 0),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final seen = <int>{};
  final entries = <ContinueEntry>[];
  for (final (row, _) in sorted) {
    final chapter = data.chapters[row.chapterId];
    final manga = data.mangas[chapter?.mangaId ?? row.mangaId];
    if (chapter == null ||
        manga?.id == null ||
        manga!.favorite != true ||
        !seen.add(manga.id!)) {
      continue;
    }
    final aggregate = counts.of(manga.id);
    entries.add(
      ContinueEntry(
        manga: manga,
        chapter: chapter,
        progress: aggregate.total == 0
            ? 0
            : (aggregate.total - aggregate.unreadTotal) / aggregate.total,
      ),
    );
    if (entries.length == limit) break;
  }
  return entries;
}

class ContinueShelfGlitch extends ConsumerWidget {
  const ContinueShelfGlitch({super.key, required this.itemType});
  final ItemType itemType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(continueShelfProvider)) return const SizedBox.shrink();
    final entries = ref.watch(continueShelfEntriesGlitchProvider(itemType));
    return ContinueShelf(
      itemType: itemType,
      entriesGlitch: entries.value ?? const [],
    );
  }
}
