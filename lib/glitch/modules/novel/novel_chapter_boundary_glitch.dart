import 'widgets/novel_boundary_theme_glitch.dart';

import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/glitch/services/novel_defaults_glitch.dart';
import 'package:mangayomi/modules/manga/reader/widgets/chapter_transition_page.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

class NovelNeighboursGlitch {
  (Chapter?, Chapter?)? _value;

  void reset() => _value = null;

  (Chapter?, Chapter?) read(ChapterControllerMixin controller) =>
      _value ??= _find(controller);

  static (Chapter?, Chapter?) _find(ChapterControllerMixin controller) {
    final list = controller.getManga().getChapterListForReading(
      current: controller.chapter,
    );
    final index = list.indexWhere((c) => c.id == controller.chapter.id);
    if (index < 0) {
      return (
        controller.hasPreviousChapter ? controller.getPrevChapter() : null,
        controller.hasNextChapter ? controller.getNextChapter() : null,
      );
    }
    return (
      index > 0 ? list[index - 1] : null,
      index < list.length - 1 ? list[index + 1] : null,
    );
  }
}

class NovelChapterBoundaryGlitch {
  static const _threshold = 40.0;

  final shown = ValueNotifier<bool?>(null);
  bool paged = false, hasPrevious = false, _counted = false;
  int _raw = 0, _total = 0;

  bool get skip => NovelDefaultsGlitch.current.skipChapterPage;
  double _pastStart = 0, _pastEnd = 0;
  void Function(bool next)? proceed;

  static (int?, String)? _entry;

  static String? initialProgress(Chapter chapter) {
    if (_entry case (final id, final progress) when id == chapter.id) {
      _entry = null;
      return progress;
    }
    return chapter.lastPageRead;
  }

  static void openAtBoundary(Chapter chapter, {required bool next}) =>
      _entry = (chapter.id, next ? '0' : '1');

  void dispose() => shown.dispose();

  bool get lead => paged && hasPrevious && !skip;

  int pageCount(int total, {required bool hasPrevious, required bool hasNext}) {
    if (!_counted) {
      _counted = true;
      _raw = hasPrevious && !skip ? 1 : 0;
    }
    paged = true;
    _total = total;
    this.hasPrevious = hasPrevious;
    return total + (hasNext && !skip ? 1 : 0) + (lead ? 1 : 0);
  }

  int? contentIndex(int raw, int total) {
    final index = raw - (lead ? 1 : 0);
    return index < 0 || index >= total ? null : index;
  }

  int? pageChanged(int raw, int total) {
    _raw = raw;
    final index = contentIndex(raw, total);
    if (index == null) {
      shown.value = !(lead && raw == 0);
      return null;
    }
    if (shown.value != null) shown.value = null;
    return index;
  }

  bool handle(
    ScrollNotification notification, {
    required bool hasPrevious,
    required bool hasNext,
  }) {
    if (notification.depth != 0) return false;
    if (!paged && shown.value != null) return false;
    final metrics = notification.metrics;
    if (notification is ScrollStartNotification) {
      _pastStart = _pastEnd = 0;
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null) {
      if (notification.overscroll < 0) _pastStart -= notification.overscroll;
      if (notification.overscroll > 0) _pastEnd += notification.overscroll;
    } else if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails == null) return false;
      if (metrics.pixels < metrics.minScrollExtent) {
        _pastStart = metrics.minScrollExtent - metrics.pixels;
      } else if (metrics.pixels > metrics.maxScrollExtent) {
        _pastEnd = metrics.pixels - metrics.maxScrollExtent;
      } else {
        _pastStart = _pastEnd = 0;
      }
    } else if (notification is ScrollEndNotification) {
      final start = _pastStart, end = _pastEnd;
      _pastStart = _pastEnd = 0;
      if (end >= _threshold && hasNext) {
        if (skip) {
          proceed?.call(true);
          return true;
        }
        if (paged) {
          if (shown.value == true) proceed?.call(true);
          return shown.value == true;
        }
        shown.value = true;
        return true;
      }
      if (start >= _threshold && hasPrevious) {
        if (skip) {
          proceed?.call(false);
          return true;
        }
        if (paged) {
          if (lead && _raw == 0) proceed?.call(false);
          return lead && _raw == 0;
        }
        shown.value = false;
        return true;
      }
    }
    return false;
  }

  bool tap(
    double value, {
    required bool continuous,
    required ScrollController scroll,
    required PageController pages,
    required bool hasPrevious,
    required bool hasNext,
  }) {
    if (!continuous) {
      if (skip) {
        final go = value > 0
            ? hasNext && _raw >= _total - 1
            : value < 0 && hasPrevious && _raw <= 0;
        if (go) proceed?.call(value > 0);
        return go;
      }
      if (lead && _raw == 0) {
        if (value < 0) proceed?.call(false);
        return value < 0;
      }
      if (shown.value == true) {
        if (value > 0) proceed?.call(true);
        return value > 0;
      }
      return false;
    }
    if (shown.value != null) {
      if ((value > 0) == shown.value!) {
        proceed?.call(shown.value!);
      } else {
        shown.value = null;
      }
      return true;
    }
    if (!scroll.hasClients) return false;
    final position = scroll.position;
    if (value > 0 && position.pixels >= position.maxScrollExtent - 1) {
      if (!hasNext) return false;
      skip ? proceed?.call(true) : shown.value = true;
      return true;
    }
    if (value < 0 && position.pixels <= position.minScrollExtent + 1) {
      if (!hasPrevious) return false;
      skip ? proceed?.call(false) : shown.value = false;
      return true;
    }
    return false;
  }
}

class NovelChapterBoundaryPageGlitch extends StatelessWidget {
  const NovelChapterBoundaryPageGlitch({
    super.key,
    required this.leading,
    required this.chapter,
    required this.previous,
    required this.next,
    required this.mangaName,
    required this.readerMode,
    required this.onProceed,
  });

  final bool leading;
  final Chapter chapter;
  final Chapter? previous, next;
  final String mangaName;
  final ReaderMode readerMode;
  final void Function(bool next) onProceed;

  @override
  Widget build(BuildContext context) {
    if (leading && previous == null) return const SizedBox.shrink();
    return NovelBoundaryThemeGlitch(
      child: ChapterTransitionPage(
        onPreviousGlitch: leading ? () => onProceed(false) : null,
        onNextGlitch: leading ? null : () => onProceed(true),
        currentChapter: leading ? previous! : chapter,
        nextChapter: leading ? chapter : next,
        mangaName: mangaName,
        readerMode: readerMode,
      ),
    );
  }
}

class NovelChapterBoundaryViewGlitch extends StatelessWidget {
  const NovelChapterBoundaryViewGlitch({
    super.key,
    required this.boundary,
    required this.chapter,
    required this.previous,
    required this.next,
    required this.mangaName,
    required this.readerMode,
    required this.onProceed,
  });

  final NovelChapterBoundaryGlitch boundary;
  final Chapter chapter;
  final Chapter? previous, next;
  final String mangaName;
  final ReaderMode readerMode;
  final void Function(bool next) onProceed;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool?>(
    valueListenable: boundary.shown,
    builder: (context, shown, _) {
      if (shown == null || boundary.paged) return const SizedBox.shrink();
      final toNext = shown;
      if (!toNext && previous == null) return const SizedBox.shrink();
      void drag(DragEndDetails details) {
        final velocity = details.velocity.pixelsPerSecond.dy;
        if (velocity.abs() < 200) return;
        final forward = velocity < 0;
        if (forward == toNext) {
          onProceed(toNext);
        } else {
          boundary.shown.value = null;
        }
      }

      return Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onProceed(toNext),
          onVerticalDragEnd: drag,
          child: NovelChapterBoundaryPageGlitch(
            leading: !toNext,
            chapter: chapter,
            previous: previous,
            next: next,
            mangaName: mangaName,
            readerMode: readerMode,
            onProceed: onProceed,
          ),
        ),
      );
    },
  );
}
