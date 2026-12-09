import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/up_next_prefetch_glitch.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/services/get_video_list.dart';

void main() {
  testWidgets(
    'prefetch starts the next episode once and retries after errors',
    (tester) async {
      final episode = Chapter(id: 7, mangaId: 1, name: 'ep');
      var calls = 0;
      var fail = true;
      final prefetch = UpNextPrefetchGlitch();
      final container = ProviderContainer(
        overrides: [
          getVideoListProvider(episode: episode).overrideWith((ref) async {
            calls++;
            if (fail) throw StateError('offline');
            return (<Video>[], false, <String>[], null);
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) {
              prefetch.prefetch(ref, () => episode);
              prefetch.prefetch(ref, () => episode);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pump();
      expect(calls, 1);
      fail = false;
      await tester.pump();
      final value = await container.read(
        getVideoListProvider(episode: episode).future,
      );
      expect(value.$1, isEmpty);
      expect(calls, 2);
      prefetch.close();
    },
  );
}
