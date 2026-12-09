import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/runtime_glitch.dart';

class ReaderRemoteProgressGlitch {
  ReaderRemoteProgressGlitch({
    required this.ref,
    required this.chapter,
    required this.currentPage,
    required this.jumpToPage,
    required this.save,
    required this.finish,
  });

  final WidgetRef ref;
  final Chapter Function() chapter;
  final int? Function() currentPage;
  final void Function(int page) jumpToPage;
  final void Function(int page) save;
  final void Function() finish;
  Timer? _debounce;
  bool _checking = false;

  bool get _syncing => ref.read(liveSyncAccountProviderGlitch).session != null;

  void pageShown(int page) {
    if (!_syncing) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => save(page));
  }

  Future<void> resumed() async {
    if (!_syncing || _checking) return;
    _checking = true;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final target = chapter();
      final remote = await ref
          .read(liveSyncRuntimeProviderGlitch.notifier)
          .chapterProgressGlitch(target.id!);
      if (remote == null || !identical(target, chapter())) return;
      switch (remote.decide(currentPage(), localRead: target.isRead == true)) {
        case 'finish':
          await chapterRepository.writeTransaction(() {
            target
              ..isRead = true
              ..lastPageRead = '1'
              ..updatedAt = DateTime.now().millisecondsSinceEpoch;
            chapterRepository.putSync(target);
          });
          finish();
        case final int page:
          jumpToPage(page);
          save(page);
      }
    } finally {
      _checking = false;
    }
  }

  void dispose() => _debounce?.cancel();
}
