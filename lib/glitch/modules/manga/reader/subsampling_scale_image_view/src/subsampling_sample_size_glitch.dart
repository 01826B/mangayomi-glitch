import 'dart:math' as math;

int sampleSizeForWidthGlitch({
  required int effWidth,
  required double drawnLogicalWidth,
  required double devicePixelRatio,
}) {
  final needed =
      drawnLogicalWidth * (devicePixelRatio > 0 ? devicePixelRatio : 1);
  if (needed <= 0 || effWidth <= needed) return 1;
  final ratio = effWidth / needed;
  var sample = 1;
  while (sample * 2 <= ratio) {
    sample *= 2;
  }
  return sample;
}

int baseSampleSizeGlitch({
  required int effWidth,
  required double fitScale,
  required double parentScale,
  required double devicePixelRatio,
}) => sampleSizeForWidthGlitch(
  effWidth: effWidth,
  drawnLogicalWidth: effWidth * fitScale * parentScale,
  devicePixelRatio: devicePixelRatio,
);

int webtoonDecodeWidthCapGlitch({
  required double viewportLogicalWidth,
  required double devicePixelRatio,
}) {
  final physical =
      viewportLogicalWidth * (devicePixelRatio > 0 ? devicePixelRatio : 1);
  return math.max(1, (physical * 2).round());
}

int boundedPageSampleGlitch(int width, int height, int sample) {
  if (width <= 0 || height <= 0 || sample <= 0) {
    throw ArgumentError('Image dimensions and sample must be positive');
  }
  while ((width ~/ sample) * (height ~/ sample) > 8 * 1024 * 1024 ||
      width ~/ sample > 8192 ||
      height ~/ sample > 8192) {
    sample *= 2;
  }
  return sample;
}
