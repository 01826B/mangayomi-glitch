import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mangayomi/glitch/providers/tts_engine_glitch.dart';

class FlutterTtsGlitch extends FlutterTts {
  bool _spokeGlitch = false;

  @override
  Future<dynamic> speak(String text, {bool focus = false}) {
    _spokeGlitch = true;
    return super.speak(text, focus: focus);
  }

  @override
  Future<dynamic> stop() async => _spokeGlitch ? await super.stop() : 1;

  static String appliedEngineGlitch = '';
  static Future<void> _engineQueueGlitch = Future.value();

  Future<void> useEngineGlitch() =>
      _engineQueueGlitch = _engineQueueGlitch.then((_) async {
        if (!ttsEnginePlatformGlitch) return;
        final wanted = await TtsEngineGlitch.store.read();
        if (wanted == appliedEngineGlitch) return;
        try {
          final engine = wanted.isEmpty ? await getDefaultEngine : wanted;
          if (engine is! String || engine.isEmpty) return;
          await setEngine(engine).timeout(const Duration(seconds: 10));
          appliedEngineGlitch = wanted;
        } on PlatformException {
          return;
        } on TimeoutException {
          return;
        }
      });
}
