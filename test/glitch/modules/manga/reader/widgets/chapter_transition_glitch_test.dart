import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/reader_common/providers/chapter_display.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/reader/widgets/chapter_transition_page.dart';

class _ByTitle extends ChapterNumberDisplay {
  @override
  Set<int> build() => {};
}

void main() {
  for (final language in ['ko', 'en']) {
    for (final mode in [ReaderMode.vertical, ReaderMode.ltr, ReaderMode.rtl]) {
      testWidgets('$language $mode shows a neutral previous-chapter boundary', (
        tester,
      ) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chapterNumberDisplayProvider.overrideWith(_ByTitle.new),
            ],
            child: MaterialApp(
              locale: Locale(language),
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ChapterTransitionPage(
                  currentChapter: Chapter(id: 1, mangaId: 1, name: 'Chapter A'),
                  nextChapter: Chapter(id: 2, mangaId: 1, name: 'Chapter B'),
                  mangaName: 'Series',
                  readerMode: mode,
                ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byType(ChapterTransitionPage));
        final l10n = AppLocalizations.of(context)!;
        expect(find.text(l10n.end_of_chapter), findsNothing);
        expect(find.text(l10n.chapter_completed), findsNothing);
        expect(
          find.text(language == 'ko' ? '이전 화' : 'PREVIOUS CHAPTER'),
          findsOneWidget,
        );
        expect(find.text('Chapter A'), findsOneWidget);
        expect(find.text('Chapter B'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
