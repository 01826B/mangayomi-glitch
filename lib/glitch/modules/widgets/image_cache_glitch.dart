import 'package:flutter/painting.dart';
import 'package:mangayomi/utils/platform_utils.dart';

const int imageCacheMobileMaxBytesGlitch = 96 << 20;

void configureImageCacheGlitch([ImageCache? cache, bool? mobile]) {
  if (!(mobile ?? isMobile)) return;
  final target = cache ?? PaintingBinding.instance.imageCache;
  if (target.maximumSizeBytes < imageCacheMobileMaxBytesGlitch) {
    target.maximumSizeBytes = imageCacheMobileMaxBytesGlitch;
  }
}
