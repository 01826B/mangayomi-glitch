import 'package:flutter/widgets.dart';

extension WidgetWrapGlitch<T extends Widget> on T {
  Widget wrapGlitch(Widget Function(T child) wrap) => wrap(this);
}
