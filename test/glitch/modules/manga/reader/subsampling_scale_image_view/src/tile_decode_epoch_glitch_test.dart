import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/tiling_engine.dart';

void main() {
  test('reusing a tile after zoom cancellation rejects the old decode', () {
    final engine = TilingEngine();
    engine.initialiseTileMap(
      sWidth: 2000,
      sHeight: 3000,
      maxTileWidth: 1000,
      maxTileHeight: 1000,
      baseSampleSize: 2,
      viewWidth: 1000,
      viewHeight: 1500,
    );
    final requests = <int>[];
    final tile = engine.tileMap[1]!.first;
    void zoom(int sample) => engine.refreshRequiredTiles(
      scale: 1,
      vTranslate: Offset.zero,
      viewSize: const Size(1000, 1500),
      rotation: 0,
      sWidth: 2000,
      sHeight: 3000,
      targetSampleSize: sample,
      loadTileCallback: (value) {
        if (value == tile) {
          value.loading = true;
          requests.add(value.beginDecodeGlitch());
        }
      },
    );
    zoom(1);
    final cancelled = requests.single;
    zoom(2);
    expect(tile.isCurrentDecodeGlitch(cancelled), isFalse);
    zoom(1);
    expect(requests, hasLength(2));
    expect(tile.isCurrentDecodeGlitch(cancelled), isFalse);
    expect(tile.isCurrentDecodeGlitch(requests.last), isTrue);
    tile.invalidateDecodeGlitch();
    expect(tile.isCurrentDecodeGlitch(requests.last), isFalse);
    final finalRequest = tile.beginDecodeGlitch();
    engine.dispose();
    expect(tile.isCurrentDecodeGlitch(finalRequest), isFalse);
  });
}
