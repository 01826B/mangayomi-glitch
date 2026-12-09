import 'package:flutter/widgets.dart';

class PreviousChapterGestureGlitch {
  double _distance = 0;

  bool handle(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _distance = 0;
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _distance -= notification.overscroll;
    } else if (notification is ScrollUpdateNotification &&
        notification.metrics.pixels > notification.metrics.minScrollExtent) {
      _distance = 0;
    } else if (notification is ScrollEndNotification) {
      final open = _distance >= 32;
      _distance = 0;
      return open;
    }
    return false;
  }
}
