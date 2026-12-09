import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/extension_detail.dart';

void main() {
  late Directory directory;
  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    directory = await Directory.systemTemp.createTemp('extension-detail-');
    app.isar = await Isar.open([SourceSchema], directory: directory.path);
  });
  tearDownAll(() async {
    await app.isar.close(deleteFromDisk: true);
    await directory.delete(recursive: true);
  });

  for (final id in <int?>[null, 42]) {
    testWidgets('missing extension ($id) shows an explanation', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ExtensionDetail(
              source: Source(id: id, name: 'Deleted'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final l10n = AppLocalizations.of(
        tester.element(find.byType(ExtensionDetail)),
      )!;
      expect(find.text(l10n.source_not_added), findsOneWidget);
    });
  }
}
