import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../../../../modules/manga/reader/subsampling_scale_image_view/src/coordinate_transformer.dart';
import '../../../../../../modules/manga/reader/subsampling_scale_image_view/src/tiling_engine.dart';

const maxTileSizeGlitch = 2048.0;

List<Tile> tileGridGlitch(
  int sWidth,
  int sHeight,
  double maxTileWidth,
  double maxTileHeight,
  int sampleSize,
) {
  final tileWidth = math.min(maxTileWidth, maxTileSizeGlitch);
  final tileHeight = math.min(maxTileHeight, maxTileSizeGlitch);
  final columns = math.max(1, (sWidth / (tileWidth * sampleSize)).ceil());
  final rows = math.max(1, (sHeight / (tileHeight * sampleSize)).ceil());
  return [
    for (var row = 0; row < rows; row++)
      for (var column = 0; column < columns; column++)
        Tile(
          sRect: ui.Rect.fromLTRB(
            (column * sWidth / columns).floorToDouble(),
            (row * sHeight / rows).floorToDouble(),
            ((column + 1) * sWidth / columns).floorToDouble(),
            ((row + 1) * sHeight / rows).floorToDouble(),
          ),
          sampleSize: sampleSize,
        ),
  ];
}

extension TilingEngineGlitch on TilingEngine {
  void refreshRequiredTilesGlitch({
    required double scale,
    required ui.Offset vTranslate,
    required ui.Size viewSize,
    required int rotation,
    required int sWidth,
    required int sHeight,
    required int targetSampleSize,
    required Function(Tile tile) loadTileCallback,
  }) {
    final transformer = CoordinateTransformer(
      scale: scale,
      vTranslate: vTranslate,
      rotation: rotation,
      sWidth: sWidth,
      sHeight: sHeight,
    );
    final visible = transformer.fileSRect(
      ui.Rect.fromPoints(
        transformer.viewToSource(ui.Offset.zero),
        transformer.viewToSource(ui.Offset(viewSize.width, viewSize.height)),
      ),
    );
    for (final tiles in tileMap.values) {
      for (final tile in tiles) {
        if ((tile.sampleSize == targetSampleSize ||
                tile.sampleSize == fullImageSampleSize) &&
            tile.sRect.overlaps(visible)) {
          tile.visible = true;
          if (!tile.loading && tile.image == null) {
            loadTileCallback(tile);
          }
        } else {
          tile.visible = false;
          tile.dispose();
        }
      }
    }
  }

  bool isBaseLayerReadyGlitch() {
    final baseGrid = tileMap[fullImageSampleSize];
    if (baseGrid == null || baseGrid.isEmpty) return false;
    var hasVisibleTile = false;
    for (final tile in baseGrid) {
      if (!tile.visible) continue;
      hasVisibleTile = true;
      if (tile.image == null) return false;
    }
    return hasVisibleTile;
  }
}
