import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/services/get_video_list.dart';

class UpNextPrefetchGlitch {
  ProviderSubscription<AsyncValue<Object?>>? _sub;

  void prefetch(WidgetRef ref, Chapter Function() episode) {
    if (_sub != null) return;
    final provider = getVideoListProvider(episode: episode());
    _sub ??= ref.listenManual(provider, (_, next) {
      if (!next.hasError) return;
      close();
      ref.invalidate(provider);
    });
  }

  void close() {
    _sub?.close();
    _sub = null;
  }
}
