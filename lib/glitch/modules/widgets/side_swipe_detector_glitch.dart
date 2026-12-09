import 'package:material_ui/material_ui.dart';

double bounceOverscrollGlitch(double current, ScrollUpdateNotification n) {
  final m = n.metrics;
  if (m.pixels >= m.minScrollExtent && m.pixels <= m.maxScrollExtent) {
    return current;
  }
  return current + (n.dragDetails?.primaryDelta ?? 0);
}
