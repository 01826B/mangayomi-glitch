import 'package:flutter_riverpod/flutter_riverpod.dart';

class LibraryActivityGlitch extends Notifier<bool> {
  @override
  bool build() => true;

  void setLocation(String location) {
    state = const {
      '/MangaLibrary',
      '/AnimeLibrary',
      '/NovelLibrary',
    }.contains(Uri.parse(location).path);
  }
}

final libraryActivityGlitchProvider =
    NotifierProvider<LibraryActivityGlitch, bool>(LibraryActivityGlitch.new);
