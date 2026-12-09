import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/file_setting_glitch.dart';

class FitResizeGlitch {
  FitResizeGlitch._();

  static final store = FileSettingGlitch<bool>(
    'glitch_fit_resize',
    false,
    decodeBoolFileGlitch,
  );

  static bool get current => store.current;
  static set file(Future<File> Function() value) => store.file = value;
  static Future<bool> read() => store.read();
  static Future<void> load() => store.load();
  static Future<void> save(bool value) => store.save(value);
}

({int width, int height})? fitDecodeSizeGlitch({
  required int decodedWidth,
  required int decodedHeight,
  required double drawnLogicalWidth,
  required double drawnLogicalHeight,
  required double devicePixelRatio,
}) {
  final dpr = devicePixelRatio > 0 ? devicePixelRatio : 1;
  final width = (drawnLogicalWidth * dpr).round();
  final height = (drawnLogicalHeight * dpr).round();
  if (width <= 0 || height <= 0) return null;
  if (width >= decodedWidth || height >= decodedHeight) return null;
  return (width: width, height: height);
}

final fitResizeProviderGlitch =
    AsyncNotifierProvider<FitResizeNotifierGlitch, bool>(
      FitResizeNotifierGlitch.new,
    );

class FitResizeNotifierGlitch extends AsyncNotifier<bool>
    with SerialWritesGlitch<bool> {
  @override
  Future<bool> build() async {
    await FitResizeGlitch.load();
    return FitResizeGlitch.current;
  }

  Future<void> set(bool value) =>
      writeGlitch(() => FitResizeGlitch.store.save(value));
}
