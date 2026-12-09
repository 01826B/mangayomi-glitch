import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/library/providers/library_counts_glitch.dart';
import 'package:mangayomi/glitch/modules/library/widgets/continue_unread_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';

void main() {
  testWidgets('continue button reads unread from the library counts', (
    tester,
  ) async {
    final manga = Manga(
      id: 7,
      source: 's',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'ko',
      link: '/x',
      name: 'x',
      status: Status.ongoing,
      description: '',
      sourceId: 1,
    );
    final seen = <int>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryCountsGlitchProvider.overrideWith(
            (ref) => Stream.value(
              const LibraryCountsGlitch({
                7: LibraryEntryCountsGlitch(total: 5, unreadTotal: 3),
              }, 1),
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            seen.add(continueUnreadGlitch(ref, manga, Settings()));
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    expect(seen.first, 0);
    expect(seen.last, 3);
  });
}
