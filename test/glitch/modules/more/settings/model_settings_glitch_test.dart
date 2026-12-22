import 'package:flutter/services.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/more/settings/model_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';
import 'package:shiori/shiori.dart';

class _Stored extends MangaUpscaleSettingGlitch {
  @override
  Future<MangaUpscaleModeGlitch> build() async =>
      MangaUpscaleModeGlitch.janaiSpan;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('OpenDyslexic')
      ..addFont(
        rootBundle.load('assets/fonts/OpenDyslexic/OpenDyslexic-Regular.otf'),
      );
    await loader.load();
    final icons =
        FontLoader(
          'packages/${Symbols.download_rounded.fontPackage}/${Symbols.download_rounded.fontFamily}',
        )..addFont(
          rootBundle.load(
            'packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf',
          ),
        );
    await icons.load();
  });
  for (final brightness in Brightness.values) {
    testWidgets('model settings render at 200 percent in ${brightness.name}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = buildShioriTheme(
        brightness: brightness,
        colors: brightness == Brightness.dark
            ? FlexColor.schemesList[2].dark
            : FlexColor.schemesList[2].light,
        fontFamily: 'OpenDyslexic',
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      );
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installedUpscaleModelsProviderGlitch.overrideWith(
              (ref) async => {1},
            ),
          ],
          child: MaterialApp(
            theme: theme,
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: RepaintBoundary(
                key: key,
                child: const ModelSettingsScreenGlitch(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Model settings'), findsOneWidget);
      expect(find.text('Translation models'), findsNothing);
      expect(find.text('Gemma 4 E2B'), findsNothing);
      expect(find.text('Gemma 4 E4B'), findsNothing);
      expect(find.byTooltip('Delete'), findsOneWidget);
      expect(find.byTooltip('Download'), findsNWidgets(4));
      expect(tester.takeException(), isNull);
      if (Platform.environment['GLITCH_UI_CAPTURE'] case final String path) {
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$path/model-settings-${brightness.name}.png')
              .writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
    });
  }

  testWidgets(
    'uninstalled saved selection shows its state but cannot be picked',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mangaUpscaleProviderGlitch.overrideWith(_Stored.new),
            installedUpscaleModelsProviderGlitch.overrideWith(
              (ref) async => {1},
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: MangaUpscaleTileGlitch()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Not downloaded'), findsOneWidget);
      await tester.tap(find.text('Manga upscale'));
      await tester.pumpAndSettle();
      expect(find.text('waifu2x'), findsOneWidget);
      expect(find.text('Real-CUGAN'), findsNothing);
      expect(find.text('JaNai (SPAN)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
