import 'package:mangayomi/l10n/l10n_delegates.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/manga/reader/widgets/reader_settings_modal.dart';
import 'package:mangayomi/glitch/modules/manga/reader/widgets/reader_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/translate_prefetch_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_options_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_limit_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_cache_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  late Isar db;
  late Directory directory;
  late PathProviderPlatform oldPaths;
  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('reader-tabs-glitch-');
    db = await StorageProvider().initDB(directory.path);
    app.isar = db;
    db.writeTxnSync(() => db.settings.putSync(Settings()));
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
  });
  tearDown(() async {
    PathProviderPlatform.instance = oldPaths;
    await db.close(deleteFromDisk: true);
    await directory.delete(recursive: true);
  });
  testWidgets('reader presents four tabs and keeps upscale in Glitch', (
    tester,
  ) async {
    final autoPage = ValueNotifier(false);
    final autoScroll = ValueNotifier(false);
    final offset = ValueNotifier(1.0);
    addTearDown(autoPage.dispose);
    addTearDown(autoScroll.dispose);
    addTearDown(offset.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ko'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ReaderSettingsModal.show(
                  context: context,
                  vsync: tester,
                  currentReaderModeProvider: Provider<ReaderMode?>(
                    (ref) => ReaderMode.ltr,
                  ),
                  autoScrollPage: autoPage,
                  autoScroll: autoScroll,
                  pageOffset: offset,
                  onReaderModeChanged: (_, _) {},
                  onAutoScrollSave: (_, _) {},
                  onFullScreenToggle: () {},
                  onAutoPageScroll: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.widgetList<Tab>(find.byType(Tab)).map((t) => t.text), [
      '읽기 모드',
      '리더',
      '사용자 정의 필터',
      '글리치',
    ]);
    await tester.tap(find.text('글리치').first);
    await tester.pumpAndSettle();
    expect(find.byType(MangaReaderSettingsGlitch), findsWidgets);
    expect(find.byType(MangaUpscaleTileGlitch), findsWidgets);
    final link = tester.widget<GlitchSettingsLinkRowGlitch>(
      find.byType(GlitchSettingsLinkRowGlitch).first,
    );
    expect(link.section, 'upscale-manga');
    expect(link.title, '업스케일 설정');
    expect(find.text('업스케일 설정'), findsWidgets);
    for (final removed in [
      UpscalePrefetchAmountTileGlitch,
      UpscaleMaxPixelsTileGlitch,
      UpscaleOptionTileGlitch,
      UpscaleCacheTileGlitch,
      TranslatePrefetchAmountTileGlitch,
    ]) {
      expect(find.byType(removed), findsNothing, reason: '$removed');
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
