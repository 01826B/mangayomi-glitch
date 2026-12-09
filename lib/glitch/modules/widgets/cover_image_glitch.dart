import 'package:shiori/shiori.dart';
import 'package:extended_image/extended_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/utils/thumbnail_provider_glitch.dart';
import 'package:mangayomi/utils/cached_network.dart';

Widget cachedCoverImageGlitch({
  Map<String, String>? headers,
  required String imageUrl,
  required double? width,
  required double? height,
  required BoxFit? fit,
  bool useCustomNetworkImage = true,
  Widget errorWidget = const Icon(Symbols.error_rounded, size: 50),
}) {
  if (imageUrl.trim().isEmpty) return SizedBox(width: width, height: height);
  return Image(
    image: useCustomNetworkImage
        ? coverProvider(imageUrl, headers: headers)
        : thumbnailProviderGlitch(
            ExtendedNetworkImageProvider(imageUrl, headers: headers),
          ),
    width: width,
    height: height,
    fit: fit,
    gaplessPlayback: true,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, _, _) => SizedBox(
      width: width,
      height: height,
      child: Center(child: errorWidget),
    ),
  );
}
