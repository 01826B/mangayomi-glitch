import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';

import '../utils/novel_html_measure_glitch.dart';
import '../utils/novel_scroll_chunks_glitch.dart';

class NovelContinuousViewGlitch extends StatefulWidget {
  const NovelContinuousViewGlitch({
    super.key,
    required this.html,
    required this.revision,
    required this.controller,
    required this.builder,
    this.paintBuilder,
    required this.onTap,
    required this.onReady,
    this.onFallbackReady,
    required this.initialProgress,
    required this.padding,
  });

  static Future<List<String>> Function(String html) chunk = (html) =>
      compute(novelScrollChunksGlitch, html);
  final String html;
  final Object revision;
  final ScrollController controller;
  final Widget Function(String) builder;
  final Widget Function(String)? paintBuilder;
  final VoidCallback onTap, onReady;
  final VoidCallback? onFallbackReady;
  final double initialProgress, padding;
  @override
  State<NovelContinuousViewGlitch> createState() => _ContinuousState();
}

class _ContinuousState extends State<NovelContinuousViewGlitch> {
  Object? _requested;
  Object? _prepared;
  int _generation = 0;
  int _fontGeneration = 0;
  List<String>? _parts;
  String? _chunkHtml;
  List<String>? _chunks;
  List<double> _heights = [];
  Widget Function(String)? _builder;
  bool _images = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() {
    if (mounted) setState(() => _fontGeneration++);
  }

  void _prepare(Object request, double width) {
    _requested = request;
    final generation = ++_generation;
    final html = widget.html;
    final builder = widget.builder;
    Future<void>(() async {
      if (!mounted || generation != _generation) return;
      NovelHtmlMeasureGlitch? measure;
      try {
        if (_chunkHtml != html) {
          _chunks = await NovelContinuousViewGlitch.chunk(html);
          _chunkHtml = html;
        }
        if (!mounted || generation != _generation) return;
        final parts = _chunks!;
        final heights = <double>[];
        measure = NovelHtmlMeasureGlitch(context, width);
        for (final part in parts) {
          if (!mounted || generation != _generation) return;
          heights.add(math.max(1, measure.measure(builder(part))));
          await Future<void>.delayed(Duration.zero);
        }
        if (!mounted || generation != _generation) return;
        final controller = widget.controller;
        final progress =
            _parts != null &&
                controller.hasClients &&
                controller.position.maxScrollExtent > 0
            ? controller.offset / controller.position.maxScrollExtent
            : widget.initialProgress;
        setState(() {
          _prepared = request;
          _parts = parts;
          _heights = heights;
          _builder = builder;
          _images = RegExp(
            r'<(?:img|source)\b',
            caseSensitive: false,
          ).hasMatch(html);
          _error = null;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || generation != _generation || !controller.hasClients) {
            return;
          }
          controller.jumpTo(
            progress.clamp(0, 1) * controller.position.maxScrollExtent,
          );
          widget.onReady();
        });
      } catch (error, stack) {
        if (!mounted || generation != _generation) return;
        setState(() => _error = error);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && generation == _generation) {
            widget.onFallbackReady?.call();
          }
        });
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      } finally {
        measure?.dispose();
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final request = (
        widget.html,
        widget.revision,
        constraints.maxWidth,
        MediaQuery.textScalerOf(context),
        Theme.of(context),
        Directionality.of(context),
        _fontGeneration,
      );
      if (request != _requested) _prepare(request, constraints.maxWidth);
      if (_error != null && _parts == null) {
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap,
          child: SingleChildScrollView(
            controller: widget.controller,
            child: widget.builder(widget.html),
          ),
        );
      }
      if (_parts == null) {
        return const ShioriLoading();
      }
      final parts = _parts!;
      final renderer = _prepared == request
          ? (widget.paintBuilder ?? _builder!)
          : _builder!;
      Widget item(BuildContext context, int i) => renderer(parts[i]);
      return Scrollbar(
        controller: widget.controller,
        interactive: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap,
          child: CustomScrollView(
            controller: widget.controller,
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.symmetric(vertical: widget.padding),
                sliver: _images
                    ? SliverList.builder(
                        itemBuilder: item,
                        itemCount: parts.length,
                        addAutomaticKeepAlives: false,
                      )
                    : SliverVariedExtentList.builder(
                        itemBuilder: item,
                        itemCount: parts.length,
                        addAutomaticKeepAlives: false,
                        itemExtentBuilder: (i, _) =>
                            i < _heights.length ? _heights[i] : null,
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
