import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/manga/reader/page_curl_glitch.dart';
import 'package:mangayomi/glitch/modules/reader_common/page_physics_glitch.dart';

const _size = Size(800, 600);
final _captureDir = Platform.environment['PAGE_CURL_CAPTURE_DIR'];
final _pagesDir = Platform.environment['PAGE_CURL_PAGES_DIR'];

Widget _reader(
  PageController controller, {
  bool on = true,
  bool spread = false,
  bool reverse = false,
  List<ui.Image>? images,
}) {
  Widget page(int index) => images == null
      ? ColoredBox(
          color: Colors.primaries[index % Colors.primaries.length],
          child: Center(child: Text('page $index')),
        )
      : RawImage(image: images[index % images.length], fit: BoxFit.contain);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: ColoredBox(
      color: Colors.black,
      child: RepaintBoundary(
        key: const ValueKey('capture'),
        child: PageView.builder(
          controller: controller,
          reverse: reverse,
          pageSnapping: false,
          physics: GlitchSmoothPagePhysics(curl: on),
          itemCount: 6,
          itemBuilder: (context, index) => PageCurlItemGlitch(
            controller: controller,
            index: index,
            on: on,
            spread: spread,
            child: spread
                ? Row(
                    children: [
                      for (final i in reverse ? [1, 0] : [0, 1])
                        Expanded(child: page(index * 2 + i)),
                    ],
                  )
                : page(index),
          ),
        ),
      ),
    ),
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  final dir = _captureDir;
  if (dir == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  test('the fold starts at the free edge and ends at the spine', () {
    final start = curlFoldGlitch(_size, true, 0, 0.4, 300);
    expect(start.point.dx, 800);
    expect(start.radius, 0);
    final end = curlFoldGlitch(_size, true, 1, 0.4, 300);
    expect(end.point.dx, 400);
    expect(end.radius, 0);
    expect(end.normal, const Offset(1, 0));
    final single = curlFoldGlitch(_size, false, 1, 0.4, 300);
    expect(single.point.dx + single.radius, lessThan(0));
    expect(single.lift, 0);
  });

  test('a tilted fold never crosses the spine', () {
    for (var p = 0.05; p < 1; p += 0.05) {
      for (final tilt in [-0.78, 0.78]) {
        final fold = curlFoldGlitch(_size, true, p, tilt, 300);
        final axis = fold.point + fold.normal * (3.14159265 * fold.radius / 2);
        final slope = fold.normal.dy / fold.normal.dx;
        for (final y in [0.0, 600.0]) {
          expect(axis.dx - (y - axis.dy) * slope, greaterThanOrEqualTo(399.99));
        }
      }
    }
  });

  testWidgets('a drag curls the page and a release finishes the turn', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(_size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(PageCurlGlitch.load);
    expect(PageCurlGlitch.program, isNotNull);
    final controller = PageController();
    await tester.pumpWidget(_reader(controller));
    final curl = PageCurlGlitch.of(controller);
    expect(curl.pair, isNull);

    final gesture = await tester.startGesture(const Offset(780, 560));
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-400, -60));
    await tester.pump();
    await tester.pump();
    expect(curl.pair!.$1, 0);
    expect(curl.composited, 0);
    expect(curl.images.keys, containsAll([0, 1]));
    expect(curl.tilt(_size, false, curl.pair!.$2).$1, greaterThan(0));
    expect(tester.takeException(), isNull);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page, 1);
    expect(curl.pair, isNull);
    expect(curl.images, isEmpty);
    expect(curl.composited, isNull);
  });

  testWidgets('a tap turn runs for the curl duration', (tester) async {
    await tester.binding.setSurfaceSize(_size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = PageController();
    await tester.pumpWidget(_reader(controller));
    expect(PageCurlGlitch.turn(controller, 1), true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(controller.page, closeTo(0.5, 0.05));
    await tester.pumpAndSettle();
    expect(controller.page, 1);
  });

  testWidgets('the settle slows down once the option has loaded', (
    tester,
  ) async {
    final controller = PageController();
    await tester.pumpWidget(_reader(controller, on: false));
    await tester.pumpWidget(_reader(controller));
    final physics =
        controller.position.physics.parent! as GlitchSmoothPagePhysics;
    expect(physics.curl, true);
  });

  testWidgets('off leaves the page view as it was', (tester) async {
    final controller = PageController();
    await tester.pumpWidget(_reader(controller, on: false));
    expect(PageCurlGlitch.turn(controller, 1), false);
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pump();
    expect(PageCurlGlitch.of(controller).pair, isNull);
    expect(PageCurlGlitch.of(controller).images, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('capture', skip: _captureDir == null, (tester) async {
    await tester.binding.setSurfaceSize(_size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(PageCurlGlitch.load);
    final images = await tester.runAsync(() async {
      final files = Directory(_pagesDir!).listSync().whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      return [
        for (final file in files)
          (await (await ui.instantiateImageCodec(
            file.readAsBytesSync(),
          )).getNextFrame()).image,
      ];
    });
    for (final (name, spread, reverse) in [
      ('single_ltr', false, false),
      ('single_rtl', false, true),
      ('spread_ltr', true, false),
      ('spread_rtl', true, true),
    ]) {
      final controller = PageController();
      await tester.pumpWidget(
        _reader(controller, spread: spread, reverse: reverse, images: images),
      );
      final from = reverse ? const Offset(20, 560) : const Offset(780, 560);
      final gesture = await tester.startGesture(from);
      final step = Offset(reverse ? 80 : -80, -12);
      await gesture.moveBy(Offset(step.dx / 4, 0));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(step);
        await tester.pump();
        await tester.pump();
        await _capture(tester, '${name}_drag_$i');
      }
      await gesture.up();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        await _capture(tester, '${name}_settle_$i');
      }
      await tester.pumpAndSettle();
      PageCurlGlitch.turn(controller, 2);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        await _capture(tester, '${name}_tap_$i');
      }
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });
}
