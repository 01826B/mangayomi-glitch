import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/models/source.dart';

void main() {
  test(
    'captured source properties invalidate a runtime without a code bump',
    () {
      Source source() =>
          Source(id: 1, name: 'Example', baseUrl: 'https://one.example');
      final initial = extensionCacheFingerprintGlitch(source());
      for (final change in <void Function(Source)>[
        (s) => s.baseUrl = 'https://two.example',
        (s) => s.additionalParams = '{"mirror":2}',
        (s) => s.sourceCodeLanguage = SourceCodeLanguage.javascript,
        (s) => s.preferenceList = '[]',
        (s) => s.lang = 'ko',
      ]) {
        final changed = source();
        change(changed);
        expect(extensionCacheFingerprintGlitch(changed), isNot(initial));
      }
      final pinned = source()..isPinned = true;
      expect(extensionCacheFingerprintGlitch(pinned), initial);
    },
  );
}
