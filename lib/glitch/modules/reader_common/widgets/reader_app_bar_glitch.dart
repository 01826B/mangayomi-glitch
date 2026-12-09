import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/utils/duo_glitch.dart';
import 'package:mangayomi/glitch/utils/duo_reserved_regions_glitch.dart';

EdgeInsets? _shownInsetsGlitch;

Color readerChromeColorGlitch(BuildContext context) => DuoGlitch.current
    ? context.shiori.color.ink1
    : context.shiori.color.ink1.withValues(alpha: Alphas.chrome);

EdgeInsets readerBarInsetsGlitch(
  BuildContext context, {
  required bool isVisible,
  required bool fullScreen,
}) {
  final padding = MediaQuery.paddingOf(context);
  if (!DuoGlitch.current) {
    return _keepGlitch(
      EdgeInsets.only(top: fullScreen ? padding.top : 0),
      isVisible,
    );
  }
  final size = MediaQuery.sizeOf(context);
  final right = math.max(padding.right, duoStatusRightGlitch(size));
  final top = duoBarHeightGlitch(size) != null
      ? 0.0
      : duoExpandedPortraitGlitch(size) ||
            (fullScreen && DuoReservedRegionsGlitch.regions.value.isEmpty)
      ? padding.top
      : 0.0;
  return _keepGlitch(EdgeInsets.only(top: top, right: right), isVisible);
}

EdgeInsets _keepGlitch(EdgeInsets insets, bool isVisible) {
  if (isVisible) return _shownInsetsGlitch = insets;
  return _shownInsetsGlitch ?? insets;
}

double readerBarHeightGlitch(BuildContext context) =>
    duoBarHeightGlitch(MediaQuery.sizeOf(context)) ?? kToolbarHeight;

class ReaderBarPaddingGlitch extends StatelessWidget {
  const ReaderBarPaddingGlitch({
    super.key,
    required this.isVisible,
    required this.fullScreen,
    required this.child,
  });

  final bool isVisible, fullScreen;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Rect>>(
    valueListenable: DuoReservedRegionsGlitch.regions,
    child: child,
    builder: (context, _, child) => Padding(
      padding: readerBarInsetsGlitch(
        context,
        isVisible: isVisible,
        fullScreen: fullScreen,
      ),
      child: child,
    ),
  );
}
