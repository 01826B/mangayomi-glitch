import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/min_subsampling_image_view.dart';

import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_painter.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/tiling_engine.dart';

Future<ui.Image> solid(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
      .drawRect(const Rect.fromLTWH(0, 0, 16, 16), Paint()..color = color);
  final picture = recorder.endRecording();
  final result = await picture.toImage(16, 16);
  picture.dispose();
  return result;
}

class _Background extends BackgroundColorState {
  @override
  BackgroundColor build() => BackgroundColor.black;
}

void main() {
  testWidgets('webtoon keeps old pixels while the enhanced image loads', (
    tester,
  ) async {
    final red = (await tester.runAsync(() => solid(Colors.red)))!;
    final original = UChapDataPreload(null, null, null, true, null, 0, null, 0)
      ..decodedImage = red;
    final enhanced = UChapDataPreload(
      null,
      null,
      null,
      true,
      null,
      0,
      null,
      0,
      localImagePath: '/pending-enhancement.png',
    );
    Widget view(UChapDataPreload data) => ProviderScope(
      overrides: [backgroundColorStateProvider.overrideWith(_Background.new)],
      child: MaterialApp(
        home: MinSubsamplingImage(
          data: data,
          imageIdentityGlitch: original,
          fit: BoxFit.contain,
          cropBorders: false,
          isHorizontal: false,
          failedToLoadImage: (_) {},
          loadStateChanged: (_) => const Text('blank loading screen'),
        ),
      ),
    );
    await tester.pumpWidget(view(original));
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpWidget(view(enhanced));
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('blank loading screen'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    red.dispose();
  });
  testWidgets('new tile pixels repaint without zoom or transform changes', (
    tester,
  ) async {
    final red = (await tester.runAsync(() => solid(Colors.red)))!;
    final blue = (await tester.runAsync(() => solid(Colors.blue)))!;
    final engine = TilingEngine();
    final tile = Tile(sRect: const Rect.fromLTWH(0, 0, 16, 16), sampleSize: 1)
      ..visible = true
      ..image = red;
    engine.tileMap = {
      1: [tile],
    };
    engine.sortedKeys = [1];
    final key = GlobalKey();
    Widget view() => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          key: key,
          child: SubsamplingImageRenderWidget(
            tilingEngine: engine,
            scale: 1,
            vTranslate: Offset.zero,
            rotation: 0,
            sWidth: 16,
            sHeight: 16,
            showDebug: false,
            filterQuality: FilterQuality.none,
            preferredSize: const Size(16, 16),
          ),
        ),
      ),
    );
    Future<List<int>> pixel() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = (await image.toByteData())!.buffer.asUint8List();
      image.dispose();
      return bytes.take(4).toList();
    }

    await tester.pumpWidget(view());
    expect(await tester.runAsync(pixel), [244, 67, 54, 255]);
    tile.image = blue;
    await tester.pumpWidget(view());
    expect(await tester.runAsync(pixel), [33, 150, 243, 255]);
    await tester.pumpWidget(const SizedBox());
    engine.dispose();
    red.dispose();
  });
}
