import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';

class ChapterMergeIdentityGlitch {
  ChapterMergeIdentityGlitch(List<Chapter> chapters, Set<String> liveUrls) {
    for (final chapter in chapters) {
      final url = chapter.url?.trim().getUrlWithoutDomain;
      if (url != null && liveUrls.contains(url)) _owners[chapter.id!] = url;
    }
  }

  final _owners = <int, String>{};

  bool merge(int from, int into) {
    if (from == into) return true;
    final a = _owners[from], b = _owners[into];
    if (a != null && b != null && a != b) return false;
    _owners.remove(from);
    if (b == null && a != null) _owners[into] = a;
    return true;
  }
}
