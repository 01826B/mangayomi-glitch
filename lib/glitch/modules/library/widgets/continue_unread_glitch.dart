import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/modules/library/providers/library_counts_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

int continueUnreadGlitch(WidgetRef ref, Manga entry, Settings settings) {
  final id = entry.id;
  final unread = ref.watch(
    libraryCountsGlitchProvider.select(
      (value) => value.asData?.value
          .of(id)
          .unread(scanlatorFilterGlitch(settings, id)),
    ),
  );
  return unread ?? entry.unreadChaptersCount(settings);
}
