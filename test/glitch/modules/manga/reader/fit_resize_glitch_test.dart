import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/manga/reader/fit_resize_glitch.dart';

void main() {
  test('fit decode size shrinks to the drawn physical pixels, never grows', () {
    expect(
      fitDecodeSizeGlitch(
        decodedWidth: 2400,
        decodedHeight: 3600,
        drawnLogicalWidth: 400,
        drawnLogicalHeight: 600,
        devicePixelRatio: 2.5,
      ),
      (width: 1000, height: 1500),
    );
    expect(
      fitDecodeSizeGlitch(
        decodedWidth: 800,
        decodedHeight: 1200,
        drawnLogicalWidth: 400,
        drawnLogicalHeight: 600,
        devicePixelRatio: 2,
      ),
      isNull,
    );
    expect(
      fitDecodeSizeGlitch(
        decodedWidth: 800,
        decodedHeight: 1200,
        drawnLogicalWidth: 0,
        drawnLogicalHeight: 0,
        devicePixelRatio: 2,
      ),
      isNull,
    );
  });

  test('the option is off by default and survives a restart', () async {
    final dir = Directory.systemTemp.createTempSync('fit-resize');
    addTearDown(() => dir.deleteSync(recursive: true));
    FitResizeGlitch.file = () async => File('${dir.path}/glitch_fit_resize');
    expect(await FitResizeGlitch.read(), false);
    await FitResizeGlitch.save(true);
    expect(FitResizeGlitch.current, true);
    expect(await FitResizeGlitch.read(), true);
    await FitResizeGlitch.save(false);
    expect(await FitResizeGlitch.read(), false);
  });
}
