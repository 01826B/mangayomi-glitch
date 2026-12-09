import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';

bool librarySelectedGlitch(WidgetRef ref, int? id) => ref.watch(
  mangasListStateProvider.select((selected) => selected.contains(id)),
);
