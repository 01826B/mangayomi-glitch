import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;
import 'package:mangayomi/glitch/modules/novel/utils/novel_html_measure_glitch.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';

Future<NovelPaginationResult> paginateNovelMeasuredGlitch({
  required BuildContext context,
  required String html,
  required double width,
  required double height,
  required Widget Function(String) pageBuilder,
  bool Function()? cancelled,
}) async {
  final (document, ranges, text, textOffsets, length) = await compute(
    _prepareNovelGlitch,
    html,
  );
  if (cancelled?.call() ?? false) throw StateError('Pagination cancelled');
  final body = document.body!;
  if (length == 0) {
    return NovelPaginationResult(
      pages: [html],
      blockToPageMap: {},
      totalBlocks: 0,
    );
  }

  dom.Node? slice(dom.Node node, int start, int end) {
    final (from, to) = ranges[node]!;
    if (from == to) return node.clone(true);
    if (to <= start || from >= end) return null;
    if (node is dom.Text) {
      return dom.Text(
        text[node]!
            .sublist(math.max(0, start - from), math.min(to, end) - from)
            .join(),
      );
    }
    final copy = node.clone(false);
    if (node is dom.Element &&
        copy is dom.Element &&
        node.attributes.containsKey('data-tts-index')) {
      copy.attributes['data-tts-offset'] =
          '${textOffsets[start.clamp(from, to)] - textOffsets[from]}';
      copy.attributes['data-tts-leading'] =
          '${node.text.length - node.text.trimLeft().length}';
    }
    for (final child in node.nodes) {
      final part = slice(child, start, end);
      if (part != null) copy.append(part);
    }
    return copy;
  }

  final pages = <String>[];
  final blockMap = <int, int>{};
  var totalBlocks = 0;
  final measurer = NovelHtmlMeasureGlitch(context, width);
  final limit = height - 1 / MediaQuery.devicePixelRatioOf(context);
  final budget = Stopwatch()..start();
  try {
    var start = 0;
    while (start < length) {
      if (cancelled?.call() ?? false) throw StateError('Pagination cancelled');
      final fragments = <int, String>{};
      String fragment(int end) => fragments.putIfAbsent(end, () {
        final pageBody = slice(body, start, end) as dom.Element;
        return '<html>${document.head?.outerHtml ?? ''}${pageBody.outerHtml}</html>';
      });
      Future<bool> fits(int end) async {
        if (budget.elapsedMilliseconds >= 4) {
          await Future<void>.delayed(Duration.zero);
          budget.reset();
        }
        if (cancelled?.call() ?? false) {
          throw StateError('Pagination cancelled');
        }
        return measurer.measure(pageBuilder(fragment(end))) <= limit;
      }

      var low = start;
      var high = math.min(length, start + 128);
      while (await fits(high)) {
        low = high;
        if (high == length) break;
        high = math.min(length, start + (high - start) * 2);
      }
      while (high - low > 1) {
        final mid = low + (high - low) ~/ 2;
        if (await fits(mid)) {
          low = mid;
        } else {
          high = mid;
        }
      }
      final end = math.max(start + 1, low);
      final page = fragment(end);
      final pageBody = slice(body, start, end) as dom.Element;
      for (final element in pageBody.querySelectorAll('[data-tts-index]')) {
        final block = int.tryParse(element.attributes['data-tts-index'] ?? '');
        if (block != null) {
          blockMap.putIfAbsent(block, () => pages.length);
          totalBlocks = math.max(totalBlocks, block + 1);
        }
      }
      pages.add(page);
      start = end;
      await Future<void>.delayed(Duration.zero);
    }
  } finally {
    measurer.dispose();
  }
  return NovelPaginationResult(
    pages: pages,
    blockToPageMap: blockMap,
    totalBlocks: totalBlocks,
  );
}

(
  dom.Document,
  Map<dom.Node, (int, int)>,
  Map<dom.Text, List<String>>,
  List<int>,
  int,
)
_prepareNovelGlitch(String html) {
  final document = parser.parse(html);
  final body = document.body!;
  final ranges = <dom.Node, (int, int)>{};
  final text = <dom.Text, List<String>>{};
  var length = 0;
  final textOffsets = <int>[0];
  void index(dom.Node node) {
    final start = length;
    if (node is dom.Text) {
      final units = node.data.characters.toList();
      text[node] = units;
      length += units.length;
      for (final unit in units) {
        textOffsets.add(textOffsets.last + unit.length);
      }
    } else if (node is dom.Element &&
        const {'style', 'script', 'link', 'meta'}.contains(node.localName)) {
    } else if (node.nodes.isEmpty) {
      if (node is dom.Element) {
        length++;
        textOffsets.add(textOffsets.last);
      }
    } else {
      for (final child in node.nodes) {
        index(child);
      }
    }
    ranges[node] = (start, length);
  }

  index(body);
  return (document, ranges, text, textOffsets, length);
}
