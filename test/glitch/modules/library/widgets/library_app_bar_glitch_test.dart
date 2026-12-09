import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/widgets/library_app_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the library app bar takes the themed toolbar height', (
    tester,
  ) async {
    final bar = LibraryAppBar(
      itemType: ItemType.manga,
      isNotFiltering: true,
      showNumbersOfItems: false,
      numberOfItems: 0,
      entries: const [],
      libraryEntries: const [],
      isCategory: false,
      categoryId: null,
      settings: Settings(),
      isSearch: false,
      ignoreFiltersOnSearch: false,
      textEditingController: TextEditingController(),
      onSearchToggle: () {},
      onSearchClear: () {},
      onIgnoreFiltersChanged: (_) {},
      vsync: const TestVSync(),
    );
    double? height;
    await tester.pumpWidget(
      Theme(
        data: ThemeData(appBarTheme: const AppBarTheme(toolbarHeight: 94)),
        child: Builder(
          builder: (context) {
            height = AppBar.preferredHeightFor(context, bar.preferredSize);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(height, 94);
  });
}
