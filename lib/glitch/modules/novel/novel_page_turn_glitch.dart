import 'package:flutter/widgets.dart';
import 'package:mangayomi/glitch/modules/reader_common/page_physics_glitch.dart';
import 'package:mangayomi/glitch/modules/novel/novel_page_controller_glitch.dart';
import 'package:mangayomi/glitch/services/page_turn_glitch.dart';
import 'package:mangayomi/models/settings.dart';

ScrollPhysics? novelPagePhysicsGlitch(ReaderMode mode) =>
    pageTurnAnimatedGlitch(mode)
    ? null
    : const GlitchSmoothPagePhysics(instant: true);

void turnNovelPageGlitch(
  PageController controller, {
  required bool forward,
  required ReaderMode mode,
  required Duration duration,
  required Curve curve,
}) {
  if (!controller.hasClients) return;
  if (pageTurnAnimatedGlitch(mode)) {
    if (forward) {
      controller.nextPage(duration: duration, curve: curve);
    } else {
      controller.previousPage(duration: duration, curve: curve);
    }
    return;
  }
  final lead = controller is NovelPageControllerGlitch ? controller.lead : 0;
  final page = (controller.page ?? 0).round() + (forward ? 1 : -1);
  controller.jumpToPage(page < -lead ? -lead : page);
}
