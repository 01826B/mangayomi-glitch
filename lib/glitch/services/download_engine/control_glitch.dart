import 'engine_glitch.dart';

class DownloadControlGlitch {
  static DownloadEngineGlitch? engine;

  static void Function(int id)? onCancel;

  static void cancel(int id) {
    engine?.cancel(id);
    onCancel?.call(id);
  }

  static void reordered() => engine?.wake();
}
