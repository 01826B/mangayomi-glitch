import 'package:flutter/widgets.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'reader_motion_glitch.dart';

Future<bool> revealPreviousBoundaryGlitch({
  required ScrollController controller,
  required int current,
  required int boundary,
  ListController? list,
  bool reduceMotion = false,
  double currentPixel = 0,
  double boundaryPixel = 0,
}) async {
  if (!controller.hasClients || (list != null && !list.isAttached)) {
    return false;
  }
  Future<void> jump(int index, double pixel) async {
    if (list != null) {
      list.jumpToItem(index: index, scrollController: controller, alignment: 0);
      if (pixel != 0) {
        await WidgetsBinding.instance.endOfFrame;
        if (!controller.hasClients || !list.isAttached) return;
        controller.jumpTo(
          (controller.offset + pixel).clamp(
            controller.position.minScrollExtent,
            controller.position.maxScrollExtent,
          ),
        );
      }
    } else {
      (controller as PageController).jumpToPage(index);
    }
  }

  if (reduceMotion) {
    await jump(boundary, boundaryPixel);
    return true;
  }
  await jump(current, currentPixel);
  await WidgetsBinding.instance.endOfFrame;
  if (!controller.hasClients || (list != null && !list.isAttached)) {
    return false;
  }
  await jump(boundary, boundaryPixel);
  if (!controller.hasClients) return false;
  final destination = controller.position.pixels;
  await jump(current, currentPixel);
  if (!controller.hasClients) return false;
  final position = controller.position;
  await controller.animateTo(
    destination,
    duration: GlitchReaderMotion.pageTurnDuration,
    curve: GlitchReaderMotion.pageTurnCurve,
  );
  return controller.hasClients &&
      identical(controller.position, position) &&
      (position.pixels - destination).abs() < 1;
}
