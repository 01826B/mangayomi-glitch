import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:mangayomi/glitch/providers/chrome_options_glitch.dart';

const _side = 32;
const _tolerance = 24;

final _edges = Expando<Object>();
final readerEdgesGlitch = ValueNotifier<int>(0);

bool _near(Color a, Color b) =>
    ((a.r - b.r).abs() * 255 <= _tolerance) &&
    ((a.g - b.g).abs() * 255 <= _tolerance) &&
    ((a.b - b.b).abs() * 255 <= _tolerance);

Color? edgeColorGlitch(Uint8List rgba) {
  final samples = <int>[
    for (var i = 0; i < _side; i++) ...[
      i,
      (_side - 1) * _side + i,
      if (i > 0 && i < _side - 1) ...[i * _side, i * _side + _side - 1],
    ],
  ];
  int median(int channel) {
    final values = [for (final at in samples) rgba[at * 4 + channel]]..sort();
    return values[values.length ~/ 2];
  }

  final color = Color.fromARGB(255, median(0), median(1), median(2));
  var solid = 0;
  for (final at in samples) {
    if (rgba[at * 4 + 3] >= 250 &&
        _near(
          color,
          Color.fromARGB(255, rgba[at * 4], rgba[at * 4 + 1], rgba[at * 4 + 2]),
        )) {
      solid++;
    }
  }
  return solid * 10 >= samples.length * 9 ? color : null;
}

Future<Color?> sampleEdgeColorGlitch(
  Iterable<(ui.Image, Rect)> parts,
  Size size,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()
    ..isAntiAlias = false
    ..filterQuality = FilterQuality.low;
  final thick = math.max(1.0, size.shortestSide / 100);
  const side = _side + 0.0;
  for (final (strip, cell) in [
    (
      Rect.fromLTWH(0, 0, size.width, thick),
      const Rect.fromLTWH(0, 0, side, 1),
    ),
    (
      Rect.fromLTWH(0, size.height - thick, size.width, thick),
      const Rect.fromLTWH(0, side - 1, side, 1),
    ),
    (
      Rect.fromLTWH(0, 0, thick, size.height),
      const Rect.fromLTWH(0, 1, 1, side - 2),
    ),
    (
      Rect.fromLTWH(size.width - thick, 0, thick, size.height),
      const Rect.fromLTWH(side - 1, 1, 1, side - 2),
    ),
  ]) {
    for (final (image, placed) in parts) {
      final shown = strip.intersect(placed);
      if (shown.width <= 0 || shown.height <= 0) continue;
      final kx = image.width / placed.width;
      final ky = image.height / placed.height;
      final sx = cell.width / strip.width;
      final sy = cell.height / strip.height;
      canvas.drawImageRect(
        image,
        Rect.fromLTRB(
          (shown.left - placed.left) * kx,
          (shown.top - placed.top) * ky,
          (shown.right - placed.left) * kx,
          (shown.bottom - placed.top) * ky,
        ),
        Rect.fromLTRB(
          cell.left + (shown.left - strip.left) * sx,
          cell.top + (shown.top - strip.top) * sy,
          cell.left + (shown.right - strip.left) * sx,
          cell.top + (shown.bottom - strip.top) * sy,
        ),
        paint,
      );
    }
  }
  final picture = recorder.endRecording();
  final small = picture.toImageSync(_side, _side);
  picture.dispose();
  try {
    final bytes = await small.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    return bytes == null ? null : edgeColorGlitch(bytes.buffer.asUint8List());
  } finally {
    small.dispose();
  }
}

void sampleReaderEdgeGlitch(
  Object? page,
  Iterable<(ui.Image, Rect)> parts,
  Size size,
) {
  if (page == null || _edges[page] != null || size.isEmpty) return;
  _edges[page] = false;
  sampleEdgeColorGlitch(parts, size).then((color) {
    if (color == null) return;
    _edges[page] = color;
    readerEdgesGlitch.value++;
  }, onError: (_) {});
}

Color? adaptiveGroundGlitch(Iterable<Object> unit) {
  Color? ground;
  for (final page in unit) {
    final color = _edges[page];
    if (color is! Color || (ground != null && !_near(color, ground))) {
      return null;
    }
    ground ??= color;
  }
  return ground;
}

class AdaptiveGroundGlitch extends InheritedWidget {
  const AdaptiveGroundGlitch({super.key, this.color, required super.child});

  final Color? color;

  static Color? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdaptiveGroundGlitch>()?.color;

  @override
  bool updateShouldNotify(AdaptiveGroundGlitch old) => color != old.color;
}

class AdaptiveGroundScopeGlitch extends StatelessWidget {
  const AdaptiveGroundScopeGlitch({
    super.key,
    required this.listenable,
    required this.unit,
    required this.child,
  });

  final Listenable listenable;
  final Iterable<Object> Function() unit;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      listenable,
      readerEdgesGlitch,
      ChromeOptionGlitch.changes,
    ]),
    builder: (context, child) => AdaptiveGroundGlitch(
      color: ChromeOptionGlitch.adaptiveGround.current
          ? adaptiveGroundGlitch(unit())
          : null,
      child: child!,
    ),
    child: child,
  );
}
