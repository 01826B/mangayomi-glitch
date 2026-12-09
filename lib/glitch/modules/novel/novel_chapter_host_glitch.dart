import 'package:flutter/widgets.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/more/download_queue/download_ahead_glitch.dart';

import 'novel_chapter_boundary_glitch.dart';

bool novelChapterHostGlitch(BuildContext context, Chapter chapter, bool next) {
  final host = context.findAncestorStateOfType<_NovelChapterHostGlitchState>();
  if (host == null) return false;
  if (host.show(chapter.id!, next)) {
    NovelChapterBoundaryGlitch.openAtBoundary(chapter, next: next);
  }
  return true;
}

void novelChapterReadyGlitch(BuildContext context, int chapterId) {
  context.findAncestorStateOfType<_NovelChapterHostGlitchState>()?.ready(
    chapterId,
  );
}

bool novelChapterInteractiveGlitch(BuildContext context, int chapterId) {
  final host = context.findAncestorStateOfType<_NovelChapterHostGlitchState>();
  return host == null ||
      (host._current == chapterId &&
          host._pending == null &&
          host._leaving == null);
}

class NovelChapterHostGlitch extends StatefulWidget {
  const NovelChapterHostGlitch({
    super.key,
    required this.chapterId,
    required this.builder,
  });

  final int chapterId;
  final Widget Function(int chapterId) builder;

  @override
  State<NovelChapterHostGlitch> createState() => _NovelChapterHostGlitchState();
}

class _NovelChapterHostGlitchState extends State<NovelChapterHostGlitch>
    with SingleTickerProviderStateMixin {
  late int _current = widget.chapterId;
  int? _leaving;
  int? _pending;
  int? _readyScheduled;
  double _direction = 1;
  late final _controller = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        setState(() => _leaving = null);
      }
    });
  late final _slide = CurvedAnimation(
    parent: _controller,
    curve: ShioriMotion.enterCurve,
  );

  @override
  void initState() {
    super.initState();
    downloadAheadGlitch(context, widget.chapterId);
  }

  bool show(int chapterId, bool forward) {
    if (chapterId == _current || _pending != null || _leaving != null) {
      return false;
    }
    setState(() {
      _pending = chapterId;
      _direction = forward ? 1 : -1;
    });
    return true;
  }

  void ready(int chapterId) {
    if (_pending != chapterId || _readyScheduled == chapterId) return;
    _readyScheduled = chapterId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pending != chapterId) return;
      setState(() {
        _leaving = _current;
        _current = chapterId;
        _pending = _readyScheduled = null;
      });
      downloadAheadGlitch(context, chapterId);
      _controller.duration = ShioriMotion.of(context, ShioriMotion.enter);
      _controller.forward(from: 0);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _slide.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (final id in [?_leaving, _current, ?_pending])
        SlideTransition(
          key: ValueKey('novel-host-$id'),
          position: _leaving == null
              ? const AlwaysStoppedAnimation(Offset.zero)
              : Tween<Offset>(
                  begin: id == _leaving ? Offset.zero : Offset(_direction, 0),
                  end: id == _leaving ? Offset(-_direction, 0) : Offset.zero,
                ).animate(_slide),
          child: IgnorePointer(
            ignoring: id != _current || _leaving != null,
            child: ExcludeFocus(
              excluding: id != _current,
              child: Offstage(
                offstage: id == _pending,
                child: RepaintBoundary(child: widget.builder(id)),
              ),
            ),
          ),
        ),
    ],
  );
}
