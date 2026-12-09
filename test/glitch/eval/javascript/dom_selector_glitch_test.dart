import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/source.dart';

void main() {
  test(
    'Element.hasAttr, xpath and xpathFirst reach their Dart handlers',
    () async {
      final service = JsExtensionService(
        Source(id: 39, name: 'dom')
          ..sourceCode = '''
      class DefaultExtension extends MProvider {
        getPopular(page) {
          const doc = new Document('<div id="r"><a class="next" href="/p2">n</a><img src="/a.jpg"><img src="/b.jpg"></div>');
          const root = doc.selectFirst("#r");
          return {list: [{name: JSON.stringify({
            has: doc.selectFirst("a.next")?.hasAttr("href"),
            missing: doc.selectFirst("a.next").hasAttr("title"),
            xpath: root.xpath("//img/@src"),
            xpathFirst: root.xpathFirst("//a/@href"),
            missingXpath: doc.selectFirst("p").xpath("//a"),
          })}], hasNextPage: doc.selectFirst("a.next")?.hasAttr("href") || false};
        }
      }
    ''',
      );
      try {
        final popular = await service.getPopular(1);
        expect(popular.hasNextPage, true);
        expect(jsonDecode(popular.list.single.name!), {
          'has': true,
          'missing': false,
          'xpath': ['/a.jpg', '/b.jpg'],
          'xpathFirst': '/p2',
          'missingXpath': [],
        });
      } finally {
        service.dispose();
      }
      await Future<void>.delayed(Duration.zero);
    },
  );
}
