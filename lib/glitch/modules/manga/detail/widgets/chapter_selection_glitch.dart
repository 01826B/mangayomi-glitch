import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';

bool watchChapterSelectedGlitch(WidgetRef ref, Chapter chapter) => ref.watch(
  chaptersListStateProvider.select(
    (selected) => selected.any((c) => c.id == chapter.id),
  ),
);
