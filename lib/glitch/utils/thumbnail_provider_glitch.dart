import 'package:flutter/painting.dart';

const thumbnailWidthGlitch = 400;
const thumbnailHeightGlitch = 600;

ImageProvider thumbnailProviderGlitch(ImageProvider provider) => ResizeImage(
  provider,
  width: thumbnailWidthGlitch,
  height: thumbnailHeightGlitch,
  policy: ResizeImagePolicy.fit,
  allowUpscaling: false,
);
