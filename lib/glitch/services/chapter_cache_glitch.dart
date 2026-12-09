import 'dart:io';

DateTime? _lastTrim;
String? _lastDirectory;

bool chapterCacheTrimThrottledGlitch(Directory directory, {DateTime? now}) {
  final at = now ?? DateTime.now();
  if (_lastDirectory == directory.path &&
      _lastTrim != null &&
      at.difference(_lastTrim!) < const Duration(minutes: 1)) {
    return true;
  }
  _lastDirectory = directory.path;
  _lastTrim = at;
  return false;
}
