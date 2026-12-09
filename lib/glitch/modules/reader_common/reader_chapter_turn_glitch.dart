import 'package:flutter/widgets.dart';
import 'package:mangayomi/models/chapter.dart';

class ReaderChapterTurnGlitch extends InheritedWidget {
  const ReaderChapterTurnGlitch({
    super.key,
    required this.turn,
    required this.select,
    this.boundary,
    required super.child,
  });

  final Widget? Function(Chapter current, Chapter? next)? boundary;
  final void Function(bool next) turn;
  final void Function(Chapter chapter) select;

  static ReaderChapterTurnGlitch? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReaderChapterTurnGlitch>();

  @override
  bool updateShouldNotify(ReaderChapterTurnGlitch oldWidget) =>
      turn != oldWidget.turn ||
      select != oldWidget.select ||
      boundary != oldWidget.boundary;
}
