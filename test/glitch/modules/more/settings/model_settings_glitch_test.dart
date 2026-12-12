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
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:shiori/shiori.dart';

import 'assistant_fake_glitch.dart';

class _Stored extends MangaUpscaleSettingGlitch {
  _Stored([this.mode = MangaUpscaleModeGlitch.janaiSpan]);
  final MangaUpscaleModeGlitch mode;
  @override
  Future<MangaUpscaleModeGlitch> build() async => mode;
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
            mangaUpscaleProviderGlitch.overrideWith(
              () => _Stored(MangaUpscaleModeGlitch.waifu2x),
            ),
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
      expect(find.text('Manage upscale models'), findsOneWidget);
      expect(find.textContaining('OCR'), findsNothing);
      expect(find.text('Translation models'), findsNothing);
      expect(find.text('Gemma 4 E2B'), findsNothing);
      expect(find.text('Gemma 4 E4B'), findsNothing);
      expect(find.byTooltip('Delete'), findsOneWidget);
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
      final downloads = find.byWidgetPredicate(
        (widget) =>
            widget is ShioriSettingsGroup &&
            widget.title == 'Available to download',
      );
      await tester.scrollUntilVisible(downloads, 150);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: downloads, matching: find.byTooltip('Download')),
        findsNWidgets(4),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, mode, remote, selected) in [
    (
      'the model this device uses',
      MangaUpscaleModeGlitch.waifu2x,
      const RemoteUpscaleConfigGlitch(),
      true,
    ),
    (
      'no model while upscaling is off',
      MangaUpscaleModeGlitch.off,
      const RemoteUpscaleConfigGlitch(),
      false,
    ),
    (
      'no model while the Glitch Assistant upscales',
      MangaUpscaleModeGlitch.waifu2x,
      const RemoteUpscaleConfigGlitch(enabled: true, url: 'http://s'),
      false,
    ),
  ]) {
    testWidgets('model management shows installed files with $name', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mangaUpscaleProviderGlitch.overrideWith(() => _Stored(mode)),
            remoteUpscaleConfigProviderGlitch.overrideWith(
              () => AssistantConfigGlitch(remote),
            ),
            installedUpscaleModelsProviderGlitch.overrideWith(
              (ref) async => {1},
            ),
          ],
          child: const MaterialApp(home: ModelSettingsScreenGlitch()),
        ),
      );
      await tester.pumpAndSettle();
      final found = tester
          .widgetList<ShioriSettingsGroup>(find.byType(ShioriSettingsGroup))
          .toList();
      final bundled =
          Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows;
      expect(
        found.map((g) => g.title),
        unorderedEquals([
          'Installed models',
          if (bundled) 'Included models',
          'Available to download',
        ]),
      );
      expect(
        find.byType(ModelDownloadRowGlitch),
        findsNWidgets(bundled ? 8 : 5),
      );
      final installed = find.byWidget(
        found.singleWhere((group) => group.title == 'Installed models'),
      );
      expect(
        find.descendant(of: installed, matching: find.text('waifu2x')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: installed,
          matching: find.textContaining('Selected ·'),
        ),
        selected ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('the recognition model says when it is in use', (tester) async {
    for (final selected in [true, false]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installedUpscaleModelsProviderGlitch.overrideWith(
              (ref) async => {deviceOcrModelModeGlitch},
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: OcrModelRowGlitch(selected: selected)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('On-device recognition model'), findsOneWidget);
      expect(find.textContaining('PP-OCRv5 + Hayai OCR Nova'), findsOneWidget);
      expect(
        find.textContaining('In use'),
        selected ? findsOneWidget : findsNothing,
      );
      expect(find.byTooltip('Delete'), findsOneWidget);
    }
    // Only platforms with device text recognition have this model.
  }, skip: !deviceOcrPlatformGlitch);

  testWidgets('a model row names the model, its use and its state', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          installedUpscaleModelsProviderGlitch.overrideWith((ref) async => {1}),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ModelDownloadRowGlitch(
                  id: 1,
                  title: 'Recognition',
                  label: 'Nova',
                  license: 'Apache-2.0',
                  selectionStatus: 'In use',
                ),
                ModelDownloadRowGlitch(id: 3, label: 'Real-CUGAN', npu: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Recognition'), findsOneWidget);
    expect(
      find.textContaining(
        RegExp(r'^Nova \(Apache-2\.0\)\nIn use · .*Downloaded$'),
      ),
      findsOneWidget,
    );
    expect(find.text('Real-CUGAN'), findsOneWidget);
    expect(find.textContaining('no download needed'), findsOneWidget);
  });

  testWidgets('uninstalled saved selection is explained but cannot be picked', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mangaUpscaleProviderGlitch.overrideWith(_Stored.new),
          installedUpscaleModelsProviderGlitch.overrideWith((ref) async => {1}),
        ],
        child: const MaterialApp(
          home: Scaffold(body: MangaUpscaleTileGlitch()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Download this model in Upscale'),
      findsOneWidget,
    );
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();
    expect(find.text('waifu2x'), findsOneWidget);
    expect(find.text('Real-CUGAN'), findsNothing);
    expect(find.text('JaNai (SPAN)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
