import 'dart:io';

Iterable<FileSystemEntity> glitchDirectoryEntries(String directory) {
  final mirror = Directory(directory.replaceFirst('lib/', 'lib/glitch/'));
  return mirror.existsSync() ? mirror.listSync(recursive: true) : const [];
}

String architectureUriGlitch(String uri) =>
    uri.replaceFirst('package:mangayomi/glitch/', 'package:mangayomi/');
