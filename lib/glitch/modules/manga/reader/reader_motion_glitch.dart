// shiori-file: reader gesture settling and boundary transitions use physical page timings

import 'package:flutter/widgets.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/reader_common/page_physics_glitch.dart';

export 'package:mangayomi/glitch/modules/reader_common/page_physics_glitch.dart';

class GlitchReaderMotion {
  GlitchReaderMotion._();

  static const Duration pageTurnDuration = ShioriMotion.readerTurn;
  static const Curve pageTurnCurve = ShioriMotion.readerCurve;

  static ScrollPhysics pagePhysics({required bool zoomed, bool curl = false}) {
    if (zoomed) return const NeverScrollableScrollPhysics();
    return GlitchSmoothPagePhysics(curl: curl);
  }
}
