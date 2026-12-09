import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/modules/library/providers/library_counts_glitch.dart';

Widget? libraryEmptyPendingGlitch(WidgetRef ref) {
  const ready = SizedBox.shrink();
  final state = libraryEmptyStateGlitch(ref, ready);
  return identical(state, ready) ? null : state;
}
