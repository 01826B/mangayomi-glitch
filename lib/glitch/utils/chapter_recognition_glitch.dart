import 'package:mangayomi/utils/chapter_recognition.dart';

final _recognitionGlitch = ChapterRecognition();
final _chapterNumbersGlitch = <(String, String), (int, double?)>{};

(int, double?) chapterNumberGlitch(String manga, String chapter) {
  final key = (manga, chapter);
  final value =
      _chapterNumbersGlitch.remove(key) ??
      _recognitionGlitch.rawSeasonAndNumber(manga, chapter);
  _chapterNumbersGlitch[key] = value;
  if (_chapterNumbersGlitch.length > 4096) {
    _chapterNumbersGlitch.remove(_chapterNumbersGlitch.keys.first);
  }
  return value;
}
